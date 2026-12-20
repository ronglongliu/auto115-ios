"""SDK TBD readers and data-only MH_DYLIB_STUB writer; no code or lld."""
import hashlib
import re
import struct
from pathlib import Path
import yaml

P = struct.pack


def sha(path):
    return hashlib.file_digest(Path(path).open('rb'), 'sha256').hexdigest()


def version(s):
    a, b, c = (list(map(int, str(s).split('.'))) + [0, 0])[:3]
    return (a << 16) | (b << 8) | c


def tbd_path(sdk, install):
    return sdk / (install[1:-6] + '.tbd' if install.endswith('.dylib') else install[1:] + '.tbd')


class Loader(getattr(yaml, 'CSafeLoader', yaml.SafeLoader)):
    pass


Loader.add_constructor('!tapi-tbd', lambda loader, node: loader.construct_mapping(node, deep=True))


def resolve(sdk, frameworks, objc, needed, min_ios, arch='arm64e'):
    if arch not in ('arm64', 'arm64e'):
        raise ValueError('unsupported architecture')
    target = arch + '-ios'
    paths = [sdk/'usr/lib/libSystem.tbd']
    if objc:
        paths += [sdk/'usr/lib/libobjc.A.tbd']
    paths += [tbd_path(sdk, f'/System/Library/Frameworks/{f}.framework/{f}') for f in frameworks]
    docs, sources, edges, exports = {}, {}, {}, {}

    def load(path):
        path = path.resolve(strict=True)
        for d in yaml.load_all(path.read_bytes(), Loader=Loader):
            if d is None:
                continue
            assert d['tbd-version'] == 4, path
            name = d['install-name']
            if name in docs or target not in d['targets']:
                continue
            docs[name], sources[name] = d, path
            edges[name] = [x for g in d.get('reexported-libraries', []) if target in g['targets'] for x in g['libraries']]
            sym = {}
            for g in d.get('exports', []) + d.get('reexports', []):
                if target not in g['targets']:
                    continue
                for key, flags in [('symbols', 0), ('weak-symbols', 4), ('thread-local-symbols', 1)]:
                    sym.update((s, flags) for s in g.get(key, []))
                for key, prefixes in [('objc-classes', ('CLASS', 'METACLASS')), ('objc-eh-types', ('EHTYPE',)), ('objc-ivars', ('IVAR',))]:
                    sym.update((f'_OBJC_{prefix}_$_{s}', 0) for s in g.get(key, []) for prefix in prefixes)
            for s in list(sym):
                if s.startswith('$ld$') and s.rsplit('$', 1)[-1] in needed:
                    parts = s.split('$', 4)
                    if len(parts) == 5 and parts[3].startswith('os') and version(parts[3][2:]) == version(min_ios):
                        if parts[2] == 'hide':
                            sym.pop(parts[4], None)
                        elif parts[2] == 'add':
                            sym[parts[4]] = 0
                        else:
                            raise ValueError(f'Unhandled linker directive {s} in {path}')
            exports[name] = sym
        return next(dn for dn, p in sources.items() if p == path)

    roots = list(dict.fromkeys(load(p) for p in paths))

    def reexport(name, sym, seen):
        if name in seen:
            return None
        seen.add(name)
        if name not in docs:
            p = tbd_path(sdk, name)
            if not p.exists():
                return None
            load(p)
        if name not in docs:
            return None
        if sym in exports[name]:
            return name
        for dep in edges[name]:
            found = reexport(dep, sym, seen)
            if found:
                return found
        return None

    selected = {n: {} for n in roots}
    bindings = {}
    for sym in sorted(needed):
        choices = [(n, n) for n in roots if sym in exports[n]]
        if not choices:
            choices = [(n, p) for n in roots if (p := reexport(n, sym, set()))]
        if not choices:
            raise ValueError(f'No SDK {target} export for {sym}; add its owning --framework or --objc-runtime')
        if len(choices) != 1:
            # libobjc/Foundation and other umbrellas sometimes also list a reexport explicitly.
            leaves = [c for c in choices if not any(o != c and o[0] in edges[c[0]] for o in choices)]
            if len(leaves) != 1:
                raise ValueError(f'Ambiguous SDK binding for {sym}: {choices}')
            choices = leaves
        owner, provider = choices[0]
        flags = exports[provider][sym]
        selected[owner][sym] = flags
        bindings[sym] = {'load': owner, 'provider': provider, 'tbd': str(sources[provider]), 'export_flags': flags}
    inputs = {str(sources[n]) for n in roots} | {x['tbd'] for x in bindings.values()}
    return [(docs[n], selected[n]) for n in roots], bindings, {p: sha(p) for p in sorted(inputs)}


def uleb(n):
    if n < 128:
        return bytes([n])
    return bytes([0x80 | (n & 127)]) + uleb(n >> 7)


def trie(symbols):
    nodes = [[None, {}]]
    for s, flags in sorted(symbols.items()):
        i = 0
        for b in s.encode('ascii'):
            k = nodes[i][1]
            if b not in k:
                k[b] = len(nodes)
                nodes.append([None, {}])
            i = k[b]
        nodes[i][0] = flags
    offsets = [0]*len(nodes)
    while True:
        blocks, new, pos = [], [], 0
        for flags, edges in nodes:
            terminal = b'' if flags is None else uleb(flags) + b'\0'
            data = uleb(len(terminal)) + terminal + bytes([len(edges)])
            data += b''.join(bytes([b, 0]) + uleb(offsets[j]) for b, j in edges.items())
            new.append(pos)
            pos += len(data)
            blocks.append(data)
        if new == offsets:
            return b''.join(blocks)
        offsets = new


def make(path, doc, symbols, minimum, sdk_version, arch='arm64e'):
    if arch not in ('arm64', 'arm64e'):
        raise ValueError('unsupported architecture')
    subtype = 0 if arch == 'arm64' else 0x80000002
    name = doc['install-name'].encode() + b'\0'
    name += b'\0'*(-len(name) % 8)
    id_cmd = P('<6I', 0xd, 24+len(name), 24, 0, version(doc.get('current-version', '1.0')), version(doc.get('compatibility-version', '1.0'))) + name
    build = P('<6I', 0x32, 24, 2, version(minimum), version(sdk_version), 0)
    data = trie(symbols)
    offset = 32 + len(id_cmd) + len(build) + 48 + 72
    linkedit = P('<II16s4Q4I', 0x19, 72, b'__LINKEDIT', 0, len(data), offset, len(data), 1, 1, 0, 0)
    dyld = P('<12I', 0x80000022, 48, *([0]*8), offset, len(data))
    header = P('<8I', 0xfeedfacf, 0x100000c, subtype, 9, 4, offset-32, 0x100084 | (0x8000 if any(v & 4 for v in symbols.values()) else 0), 0)
    path.write_bytes(header + id_cmd + build + linkedit + dyld + data)
