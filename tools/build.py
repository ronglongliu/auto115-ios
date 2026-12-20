#!/usr/bin/env python3
import json,os,subprocess,tempfile,hashlib,struct,plistlib,shutil
from pathlib import Path
from macho import Mach
ROOT=Path(__file__).resolve().parents[1];TC=Path(os.environ.get('AUTO_TC','tools/toolchain')).resolve();SDK=Path(os.environ.get('AUTO_SDK',TC/'SDK'));OUT=ROOT/'dist';OUT.mkdir(exist_ok=True)
ARCH=[('arm64',0),('arm64e',0x80000002)];VERSION='1.0.3';sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
log={'version':VERSION,'SDK':plistlib.loads((SDK/'SDKSettings.plist').read_bytes())['Version'],'toolsha':{t:sha(TC/t) for t in ('clang-21','ld64','ldid')},'inputs':{},'slices':[],'build':'Minis / Alpine aarch64 local','deployed':False}
for f in ('src/Auto115.m','src/WakeState.h','src/auto.js','tools/build.py','tools/macho.py','tools/sdk_stubs_arch.py'):
 log['inputs'][f]=sha(ROOT/f)
BUILD=Path(tempfile.mkdtemp(prefix='auto115-build-'))
def run(argv,arch=None,lib=None):
 env=dict(os.environ,LC_ALL='C');
 if argv[0]==TC/'clang-21':env['LD_LIBRARY_PATH']=str(TC)
 if argv[0]==TC/'ld64':
  for n in range(1,5):
   a=list(argv);dst=BUILD/f'{arch}-try{n}.dylib';a[a.index('-o')+1]=dst
   if (arch=='arm64e')==(n%2==1):a[a.index('-dead_strip')]='-no_deduplicate'
   rc=subprocess.run([str(x) for x in a],env=env,cwd=BUILD,timeout=45).returncode;log.setdefault('link_attempts',[]).append([arch,n,rc])
   if rc==0:dst.rename(lib);return
   if rc!=-5:raise RuntimeError('link failed')
  raise RuntimeError('link retry budget exhausted')
 subprocess.run([str(x) for x in argv],env=env,check=True,cwd=BUILD,timeout=180)
script=(ROOT/'src/auto.js').read_bytes()+b'\nreturn await Auto115Run(ticket);\n';wake=(ROOT/'src/WakeState.h').read_bytes();
with (BUILD/'Payload.h').open('w') as f:f.write('static const unsigned char Auto115Program[] = {'+','.join(map(str,script))+',0};\n')
fat=bytearray(16384);struct.pack_into('>II',fat,0,0xcafebabe,len(ARCH))
for ix,(arch,sub) in enumerate(ARCH):
 obj=BUILD/(arch+'.o');lib=BUILD/(arch+'.dylib');flags=['-I',BUILD,'-resource-dir',TC/'res','-isysroot',SDK,'-target',arch+'-apple-ios16.0','-fPIC','-fvisibility=hidden','-fblocks','-O1','-fobjc-arc','-fobjc-exceptions','-Wall','-Wextra','-Werror','-ferror-limit=5']
 if sub:flags+=['-fptrauth-calls','-fptrauth-returns','-fptrauth-intrinsics','-fno-ptrauth-init-fini']
 run([TC/'clang-21',*flags,'-c',ROOT/'src/Auto115.m','-o',obj],arch,lib);m=Mach(obj.read_bytes());auth=len(m.auth_relocs());assert m.kind==1 and m.cpu==0x100000c and m.sub==sub and (not sub or auth)
 needed={s for s,t,sec,desc,v in m.nlists() if not t&0xe0 and not t&0xe and not v and not desc&0x40};roots,_,_=__import__('sdk_stubs_arch').resolve(SDK,['Foundation','UIKit','CoreGraphics','WebKit'],True,needed,'16.0',arch);libs=[]
 for n,(doc,sym) in enumerate(roots):
  if sym:
   stub=BUILD/f'{arch}-{n}.stub';__import__('sdk_stubs_arch').make(stub,doc,sym,'16.0','16.4',arch);libs+=['-needed_library',stub]
 run([TC/'ld64','-Z','-arch',arch,'-platform_version','ios','16.0','16.4','-twolevel_namespace','-fixup_chains','-undefined','error','-no_adhoc_codesign','-dead_strip','-dylib','-install_name','@rpath/Auto115.dylib','-o',lib,obj,*libs],arch,lib);run([TC/'ldid','-S','-Icom.auto115.inject',lib],arch,lib);raw=lib.read_bytes();m=Mach(raw);assert m.kind==6 and 0x1d in m.cmds and m.chained();log['slices'].append({'arch':arch,'sha256':sha(lib),'auth_relocs':auth,'loads':m.loads});fat.extend(b'\0'*(-len(fat)%16384));struct.pack_into('>IIIII',fat,8+20*ix,0x100000c,sub,len(fat),len(raw),14);fat.extend(raw)
fatfile=OUT/'Auto115.fat.dylib';fatfile.write_bytes(fat);fatfile.chmod(0o755)
# Extract the arm64 slice for tools that prefer a thin library; retain its embedded signature.
cpu0,sub0,off0,size0,align0=struct.unpack_from('>IIIII',fat,8)
assert cpu0==0x100000c and sub0==0
thin=OUT/'Auto115.dylib';thin.write_bytes(fat[off0:off0+size0]);thin.chmod(0o755)
log.update(dylib_sha256=sha(thin),fat_sha256=sha(fatfile),thin_size=thin.stat().st_size,size=fatfile.stat().st_size);(OUT/'BUILD.json').write_text(json.dumps(log,indent=2)+'\n');print('built',fatfile,sha(fatfile));print('built',thin,sha(thin))
