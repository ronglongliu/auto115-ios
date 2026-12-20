const {JSDOM}=require('jsdom'),fs=require('node:fs'),path=require('node:path');
const js=fs.readFileSync(path.join(__dirname,'../src/auto.js'),'utf8');
const html=fs.readFileSync(path.join(__dirname,'fixture.html'),'utf8');
const base='magnet:?xt=urn:btih:'+'A'.repeat(40)+'&dn=demo',other=base.replace('demo','other');
const rows=[];let id=0;
async function test(name,expect,opt={}) {
 const dom=new JSDOM(html,{url:opt.url||'https://115.com/lx/?page=1',runScripts:'outside-only',pretendToBeVisual:true});
 const w=dom.window,d=w.document,$=s=>d.querySelector(s);
 const add=$('#js_add_box'),dlg=$('#js_alert_box'),p=$('p[rel=url]'),paste=$('.dcfa-confirm'),go=$('[btn=confirm]'),field=$('textarea'),busy=$('#js_loader_box');
 let clicks=[0,0],unsafe=0;
 const magnet=opt.magnet===undefined?base:opt.magnet;
 w.fetch=w.XMLHttpRequest=()=>{unsafe++;throw Error('network');};
 Object.defineProperty(w.navigator,'clipboard',{get(){unsafe++;throw Error('clipboard');}});
 const shown=x=>{for(let e=x;e;e=e.parentElement)if(e.hidden||e.style.display==='none')return false;return true;};
 w.Element.prototype.getBoundingClientRect=()=>({x:10,y:10,left:10,top:10,width:100,height:44});
 w.Element.prototype.getClientRects=function(){return shown(this)?[this.getBoundingClientRect()]:[];};
 d.elementFromPoint=()=>opt.cover || opt.coverGo&&clicks[0]?d.body:shown(dlg)?paste:go;
 if(opt.hidden)Object.defineProperty(d,'visibilityState',{get:()=> 'hidden'});
 function show(){dlg.style.display='block';p.textContent=magnet;}
 function hint(c){$('.popup-hint-container').style.display='block';$('.hint-txt').className='hint-txt '+c;}
 if(!opt.none&&!opt.late)show();else if(opt.late)w.setTimeout(show,90);
 if(opt.initial!==undefined)field.value=opt.initial;
 opt.setup?.({d,w,$,add,dlg,p,paste,go,field,busy,hint});
 paste.addEventListener('click',e=>{
  e.preventDefault();clicks[0]++;
  if(opt.stuck)return;
  dlg.style.display='none';
  const fill=()=>{field.value=opt.injected===undefined?magnet:opt.injected;};
  if(opt.lag)w.setTimeout(fill,100);else fill();
  opt.after?.({d,w,$,add,dlg,p,paste,go,field,busy,hint});
 });
 go.addEventListener('click',e=>{
  e.preventDefault();clicks[1]++;if(field.value!==magnet)unsafe++;
  add.classList.remove('ui-show');busy.classList.add('ui-show');
  if(opt.leave){w.dispatchEvent(new w.Event('pagehide'));return;}
  if(!opt.noFeedback)w.setTimeout(()=>{busy.classList.remove('ui-show');hint(opt.feedback||'pht-success');},100);
 });
 const run=w.eval('('+js+'\n)');
 const tk={id:'auto115-navigation-test-'+(++id),autoStart:true,host:'PersonalCloud',expiresAtMs:Date.now()+(opt.ttl||3000),...opt.args};
 const pr=run(tk);
 let dup=null,concurrent=null;
 if(opt.duplicate){dup=(await run(tk)).code;concurrent=(await run({...tk,id:tk.id+'-other'})).code;}
 const result=await pr;
 const second=opt.duplicate?(await run(tk)).code:null;
 if(opt.checkLate)await new Promise(r=>setTimeout(r,100));
 const expected=opt.clicks||[0,0];
 const ok=result.code===expect&&clicks.join()==expected.join()&&!unsafe&&
  (!opt.duplicate||(dup==='duplicate'&&concurrent==='in_progress'&&second==='duplicate'))&&
  !JSON.stringify(result).match(/magnet:|ed2k:/i)&&Object.keys(result).sort().join()==='busy,code,paste,start'&&
  (opt.initial===undefined||field.value===opt.initial);
 rows.push({name,ok,code:result.code,clicks,unsafe,...(ok?{}:{expect,dup,concurrent,second})});
 w.close();
}
(async()=>{
 const yes={clicks:[1,1]},paste={clicks:[1,0]};
 await test('独立入口触发，不依赖外部票据','page_ok',{...yes,duplicate:true});
 await test('不同的合法候选无需匹配来源票据','page_ok',{...yes,magnet:other});
 await test('异步显示弹窗及无 input 回填','page_ok',{...yes,late:true,lag:true});
 await test('Base32 磁链','page_ok',{...yes,magnet:'magnet:?xt=urn:btih:'+'B'.repeat(32)});
 await test('百分号参数原样保留','page_ok',{...yes,magnet:base+'&tr=https%3A%2F%2Ftracker.invalid%2Fa'});
 await test('失败时仅点一次开始','page_failed',{...yes,feedback:'pht-failing',checkLate:true});
 await test('网页警告不重试','page_warning',{...yes,feedback:'pht-warning'});
 await test('开始后跳转不当作成功','start_unconfirmed',{...yes,leave:true});
 await test('无反馈到期不重试','start_unconfirmed',{...yes,noFeedback:true,ttl:800});
 for(const args of [{autoStart:false},{host:'com.115.app'},{id:'bad'},{expiresAtMs:'4'}])await test('配置或参数拒绝 '+JSON.stringify(args),'not_armed',{args});
 for(const n of [-1,12500])await test('过期或过长窗口 '+n,'expired',{ttl:n});
 const ed2k='ed2k://|file|Ramayana (2026) 1080P.mkv|1234567890|'+'A'.repeat(32)+'|/';
 await test('ed2k 文件链接正常粘贴并开始','page_ok',{...yes,magnet:ed2k});
 await test('ed2k 带 sources 字段','page_ok',{...yes,magnet:ed2k+'|sources,1.2.3.4:4662,5.6.7.8:4662|/'});
 await test('ed2k 带 AICH 字段','page_ok',{...yes,magnet:ed2k.replace('|/','|h='+'B'.repeat(32)+'|/')});
 await test('ed2k 入口 URL 页面','page_ok',{...yes,magnet:ed2k,url:'https://115.com/lx/?taskdg=1&url='+encodeURIComponent(ed2k)});
 await test('ed2k mag 入口 URL 页面','page_ok',{...yes,magnet:ed2k,url:'https://115.com/lx/?mag='+encodeURIComponent(ed2k)});
 for(const [i,s] of ['ed2k://|file|name|123|'+'A'.repeat(32),'ed2k://|file|name|123|'+'A'.repeat(31)+'|/','ed2k://|file|name|abc|'+'A'.repeat(32)+'|/','ed2k://|file||123|'+'A'.repeat(32)+'|/',ed2k+'\n'+ed2k,ed2k+'|extra|/','ed2k://server|1.2.3.4|4661'].entries()){
  await test('非单条有效 ed2k 链接 '+i,'invalid_link',{magnet:s,ttl:250});
 }
 for(const [i,s] of ['',null,'https://example.invalid/','magnet:?dn=demo','magnet:?xt=urn:btih:abc',base+'\n'+base,base+'#tag',base+'%0d',base+'%00',base+'%zz',' '+base,base+'&xt=urn:btih:'+'B'.repeat(32),base+'x'.repeat(8192)].entries()){
  const txt=s===null?'':s;
  await test('非单条有效磁链 '+i,txt?'invalid_link':'prompt_timeout',{magnet:txt,ttl:250});
 }
 for(const url of ['http://115.com/lx/','https://www.115.com/lx/','https://115.com.other/lx/','https://115.com:444/lx/','https://115.com/other','https://115.com/lx/?url=','https://115.com/lx/?taskdg=2&url=','https://115.com/lx/?taskdg=1&url=x','https://115.com/lx/?taskdg=1&url=&url='])await test('JS限域 '+url,'wrong_page',{url});
 await test('隐藏页面','not_visible',{hidden:true});
 await test('已有输入不覆盖','input_not_empty',{initial:'manual'});
 await test('已预填同一磁链也不盲发','input_not_empty',{initial:base});
 await test('焦点输入让行','input_unavailable',{setup:({field})=>field.focus()});
 await test('只读输入','input_unavailable',{setup:({field})=>field.readOnly=true});
 await test('正在添加','already_busy',{setup:({busy})=>busy.classList.add('ui-show')});
 await test('旧反馈不判为本次结果','other_notice',{setup:({hint})=>hint('pht-success')});
 await test('没有弹窗不读系统剪贴板','prompt_timeout',{none:true,ttl:250});
 await test('原生或网页遮挡','prompt_timeout',{cover:true,ttl:250});
 await test('禁用开始按钮','prompt_timeout',{setup:({go})=>go.disabled=true,ttl:250});
 await test('重复弹窗按钮不猜','prompt_timeout',{setup:({paste})=>paste.after(paste.cloneNode(true)),ttl:250});
 await test('重复添加框不猜','prompt_timeout',{setup:({add})=>add.after(add.cloneNode(true)),ttl:250});
 await test('贴入内容被调换','value_mismatch',{...paste,injected:other});
 await test('贴入多条不发','value_mismatch',{...paste,injected:base+'\n'+base});
 await test('贴入后输入框重建','structure_changed',{...paste,after:({field})=>field.replaceWith(field.cloneNode(true))});
 await test('贴入后提示被替换','prompt_changed',{...paste,after:({p})=>p.textContent=other});
 await test('用户取消优先','manual_override',{...paste,after:({$})=>$('[btn=cancel]').click()});
 await test('贴入后离页','left_page',{...paste,after:({w})=>w.dispatchEvent(new w.Event('pagehide'))});
 await test('原生取消可停止','cancelled',{...paste,after:({w})=>w[Symbol.for('local.auto115.task.100')].cancel()});
 await test('粘贴不生效不点开始','paste_timeout',{...paste,stuck:true,ttl:400});
 await test('粘贴后空值不发','paste_timeout',{...paste,injected:'',ttl:400});
 await test('开始按钮遮挡不发','paste_timeout',{...paste,coverGo:true,ttl:400});
 const failures=rows.filter(r=>!r.ok);
 console.log(JSON.stringify({platform:'Node/jsdom; synthetic URL, layout, hit test and server hints; no external resources',total:rows.length,passed:rows.length-failures.length,failures,rows},null,2));
 process.exitCode=+!!failures.length;
})().catch(e=>{console.error(e.name,e.message);process.exitCode=2;});
