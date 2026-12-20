"""Inspect thin little-endian 64-bit Mach-O (including signed artifacts)."""
import hashlib
import struct
import sys
from pathlib import Path


def u(data, off, fmt='I'):
    return struct.unpack_from('<' + fmt, data, off)


def text(data, off=0):
    return data[off:data.index(b'\0', off)].decode('utf-8', 'backslashreplace')


class Mach:
    def __init__(self, data):
        self.data = data
        magic, self.cpu, self.sub, self.kind, n, size, self.flags, _ = u(data, 0, '8I')
        if magic != 0xfeedfacf:
            raise ValueError('Expected thin Mach-O 64, little endian')
        self.cmds, self.segments, self.sections, self.loads = {}, [], [], []
        off = 32
        for _ in range(n):
            k, length = u(data, off, '2I')
            if length < 8 or off+length > 32+size:
                raise ValueError('Bad load-command bounds')
            b = data[off:off+length]
            self.cmds[k] = b
            if k == 0x19:
                va, vs, fo, fs, _, _, ns, _ = u(b, 24, '4Q4I')
                name = text(b[8:24]+b'\0')
                self.segments.append(dict(name=name, vmaddr=va, vmsize=vs, fileoff=fo, filesize=fs))
                for i in range(ns):
                    p = 72+i*80
                    addr, size_, foff, _, roff, nr, flags = u(b, p+32, '2Q5I')
                    self.sections.append(dict(name=text(b[p:p+16]+b'\0'), seg=name, addr=addr, size=size_, offset=foff, reloff=roff, nreloc=nr, flags=flags))
            if k in (0xc, 0x80000018, 0x8000001f, 0x20, 0x80000023):
                self.loads.append(dict(name=text(b, u(b, 8)[0]), command=hex(k)))
            off += length
        if off != 32+size:
            raise ValueError('Bad load-command size')

    def nlists(self):
        if 2 not in self.cmds:
            return []
        off, n, strings, sl = u(self.cmds[2], 8, '4I')
        ss = self.data[strings:strings+sl]
        return [(text(ss, s), t, sect, desc, val) for s,t,sect,desc,val in (u(self.data, off+16*i, 'IBBHQ') for i in range(n))]

    def auth_relocs(self):
        return [dict(segment=s['seg'], section=s['name'], offset=a, symbol_index=w & 0xffffff)
                for s in self.sections for a,w in (u(self.data, s['reloff']+8*i, '2I') for i in range(s['nreloc'])) if w >> 28 == 11 and not a >> 31]

    def chained(self):
        if 0x80000034 not in self.cmds:
            return None
        off, size = u(self.cmds[0x80000034], 8, '2I')
        b = self.data[off:off+size]
        ver, start, imp, sym, n, fmt, symfmt = u(b, 0, '7I')
        if ver or symfmt or fmt not in (1, 2, 3):
            raise ValueError('Unsupported chained header')
        imports = []
        for i in range(n):
            if fmt == 3:
                w, add = u(b, imp+16*i, 'Qq')
                lib, bits, weak, name = w & 0xffff, 16, bool(w & 0x10000), w >> 32
            else:
                stride = 4 if fmt == 1 else 8
                w, = u(b, imp+stride*i)
                add = u(b, imp+stride*i+4, 'i')[0] if fmt == 2 else 0
                lib, bits, weak, name = w & 255, 8, bool(w & 256), w >> 9
            if lib >= (1 << bits)-15:
                lib -= 1 << bits
            imports.append(dict(symbol=text(b, sym+name), ordinal=lib, library=self.loads[lib-1]['name'] if 1 <= lib <= len(self.loads) else None, weak=weak, addend=add))
        segs = []
        ns, = u(b, start)
        base = next(s['vmaddr'] for s in self.segments if s['name'] == '__TEXT')
        for i in range(ns):
            pos, = u(b, start+4+4*i)
            if not pos:
                continue
            pos += start
            seg = self.segments[i]
            sz, page, pf, segoff, _, np = u(b, pos, 'IHHQIH')
            if sz < 22+2*np or segoff != seg['vmaddr']-base:
                raise ValueError('Invalid chained segment starts')
            row = dict(segment=seg['name'], pointer_format=pf, page_size=page, page_count=np, entries=0, auth_binds=0, auth_rebases=0, authenticated=[])
            segs.append(row)
            if pf not in (1, 9, 12):
                continue  # still report actual format for existing comparison binaries
            for k in range(np):
                first, = u(b, pos+22+2*k, 'H')
                if first == 65535:
                    continue
                starts = [first]
                if first & 0x8000:
                    starts, j = [], first & 0x7fff
                    while True:
                        if 22+2*j+2 > sz:
                            raise ValueError('Invalid MULTI start')
                        x, = u(b, pos+22+2*j, 'H')
                        starts.append(x & 0x7fff)
                        j += 1
                        if x & 0x8000:
                            break
                for p in starts:
                    while True:
                        delta = k*page+p
                        if p+8 > page or delta+8 > seg['filesize']:
                            raise ValueError('Chained pointer outside mapped page')
                        raw, = u(self.data, seg['fileoff']+delta, 'Q')
                        auth, bind = raw >> 63, (raw >> 62) & 1
                        row['entries'] += 1
                        if bind and (raw & (0xffffff if pf == 12 else 0xffff)) >= len(imports):
                            raise ValueError('Chained bind outside import table')
                        if auth:
                            row['auth_binds' if bind else 'auth_rebases'] += 1
                            row['authenticated'].append(dict(address=hex(seg['vmaddr']+delta), bind=bool(bind), target=None if bind else hex(base+(raw & 0xffffffff)), key=(raw>>49)&3, diversity=(raw>>32)&0xffff, addr_div=bool(raw & (1<<48))))
                        nxt = (raw >> 51) & 0x7ff
                        if not nxt:
                            break
                        p += 8*nxt
        return dict(imports_format=fmt, imports=imports, starts=segs)

    def signature(self):
        if 0x1d not in self.cmds:
            return None
        off, size = u(self.cmds[0x1d], 8, '2I')
        if off+size > len(self.data):
            raise ValueError('Signature extends past end of slice')
        b = self.data[off:off+size]
        magic, length, n = struct.unpack_from('>3I', b)
        if magic != 0xfade0cc0 or not 12+8*n <= length <= size:
            raise ValueError('Invalid CS SuperBlob')
        slots, cds = [], []
        for i in range(n):
            kind, pos = struct.unpack_from('>II', b, 12+i*8)
            blob_magic, blob_size = struct.unpack_from('>II', b, pos)
            if not 8 <= blob_size <= length-pos:
                raise ValueError('Invalid CS blob')
            slots.append(dict(slot=hex(kind), magic=hex(blob_magic), size=blob_size))
            if blob_magic != 0xfade0c02:
                continue
            cd = b[pos:pos+blob_size]
            _, _, ver, flags, h_off, ident, special, pages, limit, hs, ht, platform, exp = struct.unpack_from('>9I4B', cd)
            algo = {1:'sha1', 2:'sha256', 3:'sha256', 4:'sha384', 5:'sha512'}.get(ht)
            if ver >= 0x20300 and limit == 0:
                limit, = struct.unpack_from('>Q', cd, 56)
            count_ok = limit <= off and exp <= 30 and pages == ((limit+(1<<exp)-1)>>exp) and h_off+pages*hs <= len(cd)
            page_ok = bool(algo and count_ok and all(hashlib.new(algo, self.data[j<<exp:min((j+1)<<exp,limit)]).digest()[:hs] == cd[h_off+j*hs:h_off+(j+1)*hs] for j in range(pages)))
            cds.append(dict(slot=hex(kind), version=hex(ver), flags=hex(flags), identifier=text(cd, ident), platform=platform, algorithm=algo, hash_type=ht, hash_size=hs,
                            cdhash=hashlib.new(algo, cd).digest()[:20].hex() if algo else None, page_size=1<<exp, code_limit=limit, code_slots=pages,
                            special_slots=special, page_hashes_match=page_ok))
        return dict(offset=off, size=size, blobs=slots, directories=cds)


def slices(data):
    k = data[:4]
    if k not in (bytes.fromhex('cafebabe'), bytes.fromhex('cafebabf')):
        yield Mach(data)
        return
    n, = struct.unpack_from('>I', data, 4)
    is64 = k[-1] == 0xbf
    stride = 32 if is64 else 20
    for i in range(n):
        offset, size = struct.unpack_from('>QQ' if is64 else '>II', data, 16+i*stride)
        if data[offset:offset+4] == b'\xcf\xfa\xed\xfe':
            yield Mach(data[offset:offset+size])


if __name__ == '__main__':
    import json
    for name in sys.argv[1:]:
        data = Path(name).read_bytes()
        out = []
        for m in slices(data):
            try:
                chains = m.chained()
            except (ValueError, struct.error, IndexError) as e:
                chains = {'parse_error': str(e)}
            out.append(dict(cpu=hex(m.cpu), subtype=hex(m.sub), kind=m.kind, loads=m.loads, signature=m.signature(), chains=chains))
        print(json.dumps(dict(file=name, sha256=hashlib.sha256(data).hexdigest(), slices=out), ensure_ascii=False))
