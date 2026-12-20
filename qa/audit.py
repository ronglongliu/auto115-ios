#!/usr/bin/env python3
"""Offline checks for the standalone dylib. Does not sign/install an IPA."""
from pathlib import Path
from macho import slices
import hashlib
root=Path(__file__).resolve().parents[1];dist=root/'dist';js=(root/'src/auto.js').read_bytes()
expected_deps={'/usr/lib/libSystem.B.dylib','/usr/lib/libobjc.A.dylib','/System/Library/Frameworks/Foundation.framework/Foundation','/System/Library/Frameworks/UIKit.framework/UIKit','/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics','/System/Library/Frameworks/WebKit.framework/WebKit'}
physx=0
for p in sorted(dist.glob('*dylib')):
    raw=p.read_bytes();parts=list(slices(raw));want={0,0x80000002} if p.name.endswith('.fat.dylib') else {0}
    assert len(parts)==len(want) and {m.sub for m in parts}==want
    for m in parts:
        sig=m.signature();assert sig and all(d['page_hashes_match'] for d in sig['directories'])
        assert m.kind==6 and m.cpu==0x100000c and m.sub==(0 if p.name=='Auto115.dylib' else m.sub)
        data=m.data
        assert {d['name'] for d in m.loads}==expected_deps
        assert js in data and b'function Auto115Run(' in data and data.count(b'function Auto115Run(')==1
        # No extra page-modification feature or privileged imports.
        assert b'UIPasteboard' not in data and b'/var/jb' not in data and b'local.auto115.task.100' in data
        imports=[i['symbol'] for i in m.chained()['imports']]
        assert not any(any(blocked in s for blocked in ['UIPasteboard','NSURLSession','MSHook','dlopen']) for s in imports)
        assert len(sig['directories'])==1 and sig['directories'][0]['page_hashes_match']
    print('[PASS]',p.name,'arches',[hex(m.sub) for m in parts],'sha256',hashlib.sha256(raw).hexdigest())
for p in ('auto-dom.json','wake-state-result.txt'):
    assert (root/'qa'/p).is_file()
print('[PASS] no jailbreak framework imports; no extra page-modification feature; script and signatures checked')
