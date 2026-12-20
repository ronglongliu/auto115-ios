/* Auto115 1.0.3 — /lx entry (taskdg+url, mag, or clean), one candidate, one attempt.
 * Accepts one magnet:?… or ed2k://|file|… link from the page's own clipboard
 * prompt. Private WKContentWorld, foreground main frame. No direct clipboard
 * access, input writes, network requests or persistent logs.
 */
async function Auto115Run(ticket) {
  'use strict';
  const reply = (code, paste = false, start = false, busy = false) => ({code, paste, start, busy});
  function validMagnet(s) {
    if (typeof s !== 'string' || s.length > 8192 || !/^magnet:\?/i.test(s) ||
        /[\s\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069#]/u.test(s) ||
        /%(?:00|0a|0d)|%(?![0-9a-f]{2})/i.test(s) || /magnet:/i.test(s.slice(8))) return false;
    const xt = [];
    for (const [k,v] of new URLSearchParams(s.slice(8))) {
      if (k.toLowerCase() === 'xt') xt.push(v);
    }
    return xt.length === 1 && /^urn:btih:(?:[a-f0-9]{40}|[a-z2-7]{32})$/i.test(xt[0]);
  }
  function validEd2k(s) {
    if (typeof s !== 'string' || s.length > 8192 || s !== s.trim()) return false;
    if (/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069]/.test(s)) return false;
    if (!/^ed2k:\/\/\|file\|/i.test(s)) return false;
    const parts = s.slice(13).split('|');
    if (parts.length < 4) return false;
    const name = parts[0], size = parts[1], hash = parts[2];
    if (!name || name.length > 600) return false;
    if (!/^\d{1,16}$/.test(size) || !/^[0-9a-f]{32}$/i.test(hash)) return false;
    const tail = parts.slice(3);
    if (tail[tail.length - 1] !== '/') return false;
    let aich = false, sources = false;
    for (const raw of tail) {
      const p = raw.trim();
      if (!p || p === '/') continue;
      if (/^h=[0-9a-f]{32}$/i.test(p) && !aich) { aich = true; continue; }
      if (/^sources,/i.test(p) && !sources) {
        const list = p.slice(8).split(',');
        if (list.length < 1 || list.length > 64 ||
            !list.every(x => /^[0-9a-fA-F.:]{3,64}$/.test(x))) return false;
        sources = true; continue;
      }
      return false;
    }
    return true;
  }
  function validLink(s) {
    if (typeof s !== 'string') return false;
    if (/^magnet:/i.test(s)) return validMagnet(s);
    if (/^ed2k:/i.test(s)) return validEd2k(s);
    return false;
  }
  function pageOK() {
    if (window !== window.top) return false;
    const u = new URL(document.location.href);
    if (u.origin !== 'https://115.com' || u.username || u.password || u.hash ||
        !['/lx', '/lx/'].includes(u.pathname) || u.search.length > 8192) return false;
    const q = u.searchParams;
    for (const k of q.keys()) {
      if (!['taskdg', 'url', 'mag', 'page'].includes(k) || q.getAll(k).length !== 1) return false;
    }
    if (q.has('page') && !/^[1-9]\d{0,8}$/.test(q.get('page'))) return false;
    const task = q.get('taskdg'), direct = q.get('url'), mag = q.get('mag');
    if (!q.has('taskdg') && !q.has('url') && !q.has('mag')) return true;
    // 115 may rewrite the native empty entry into /lx?taskdg=1&url=<link>,
    // Direct /lx/?mag=<link> share links are also user-initiated submissions.
    if (q.has('taskdg') && task === '1' &&
        ((q.has('url') && direct === '' && /[?&]url=(?:&|$)/.test(u.search)) ||
         validLink(direct) || validLink(mag))) return true;
    if (!q.has('taskdg') && validLink(mag)) return true;
    return false;
  }
  if (!ticket || ticket.autoStart !== true || ticket.host !== 'PersonalCloud' ||
      typeof ticket.id !== 'string' || !/^[a-zA-Z0-9_-]{16,80}$/.test(ticket.id) ||
      !Number.isSafeInteger(ticket.expiresAtMs)) return reply('not_armed');
  const expires = ticket.expiresAtMs, remaining = expires - Date.now();
  if (remaining <= 0 || remaining > 12000) return reply('expired');
  let expected = '';
  if (!pageOK()) return reply('wrong_page');
  if (document.visibilityState !== 'visible') return reply('not_visible');
  // Native consumes the navigation BEFORE injection. In-document reentry is
  // blocked as well, but this does not identify the source of clipboard content.
  const key = Symbol.for('local.auto115.task.100');
  const gate = window[key] || (window[key] = {used:new Set(), active:false, cancel:null});
  if (gate.used.has(ticket.id)) return reply('duplicate');
  if (gate.active) return reply('in_progress');
  if (gate.used.size >= 32) return reply('document_limit');
  gate.used.add(ticket.id); gate.active = true;
  const monoEnd = performance.now() + remaining;
  const expired = () => Date.now() >= expires || performance.now() >= monoEnd;
  const one = (parent, sel) => {
    const found = parent.querySelectorAll(sel);
    return found.length === 1 ? found[0] : null;
  };
  const shown = el => {
    if (!el || !el.isConnected || !el.getClientRects().length ||
        el.closest('[hidden],[inert],[aria-hidden="true"]')) return false;
    for (let p=el; p; p=p.parentElement) {
      const s = getComputedStyle(p);
      if (s.display==='none' || s.visibility!=='visible' || Number(s.opacity || '1')<0.9) return false;
    }
    return true;
  };
  function clickable(el) {
    if (!shown(el) || el.matches(':disabled') || el.closest('[aria-disabled="true"]') ||
        getComputedStyle(el).pointerEvents==='none') return false;
    const b=el.getBoundingClientRect(), x=b.left+b.width/2, y=b.top+b.height/2;
    if (b.width<1 || b.height<1 || x<0 || x>=innerWidth || y<0 || y>=innerHeight) return false;
    const hit=document.elementFromPoint(x,y);
    return !!hit && (el===hit || el.contains(hit));
  }
  function nodes() {
    const add=one(document,'#js_add_box'), dlg=one(document,'#js_alert_box');
    const load=one(document,'#js_loader_box');
    if (!add || !dlg || !load) return null;
    const field=one(add,'textarea[rel="txt"]'), go=one(add,'[btn="confirm"]');
    const paste=one(dlg,'[rel="confirm"]'), candidate=one(dlg,'[rel="url"]');
    if (!field?.matches('.down-url-input > .input-container > textarea') ||
        !go?.matches('.down-url-input > .bottom-action > button[type="button"]') ||
        !paste?.matches('.dcf-action > a.dcfa-confirm') || !candidate?.matches('.dcf-content > p') ||
        !/^javascript:\s*;?$/i.test(paste.getAttribute('href') || '') ||
        !/^剪[切贴]板链接$/.test(one(dlg,'.dcf-content > h3')?.textContent.trim() || '') ||
        one(add,'.down-url-input > h3 > span')?.textContent.trim()!=='添加云下载' ||
        paste.textContent.trim()!=='粘贴' || go.textContent.trim()!=='开始下载') return null;
    return {add,dlg,load,field,go,paste,candidate};
  }
  return new Promise(resolve => {
    let done=false, pasted=false, started=false, busy=false, bound=null, own=null;
    let timer=0, hardStop=0, pasteEnd=0, resultEnd=0, stableSince=null;
    const events=['pointerdown','touchstart','keydown','beforeinput','input','paste','click'];
    function finish(code) {
      if (done) return;
      done=true; clearTimeout(timer); clearTimeout(hardStop);
      for(const type of events) document.removeEventListener(type,takeover,true);
      for(const type of ['pagehide','popstate','hashchange']) window.removeEventListener(type,leave,true);
      document.removeEventListener('visibilitychange',visibility,true);
      gate.active=false; gate.cancel=null;
      resolve(reply(code,pasted,started,busy));
    }
    function leave() {finish(started?'start_unconfirmed':'left_page');}
    function visibility() {if (document.visibilityState!=='visible') leave();}
    function takeover(e) {
      if (done || started) return;
      if (e.type==='click' && e.target===own && !e.isTrusted) return;
      if (e.isTrusted || (e.type==='click' && e.target?.closest?.('#js_alert_box a,#js_add_box button'))) {
        finish('manual_override');
      }
    }
    function hint() {
      const box=one(document,'.popup-hint-container'), label=box && one(box,'.hint-txt');
      if (shown(label)) {
        if (label.classList.contains('pht-success')) return 'page_ok';
        if (label.classList.contains('pht-failing')) return 'page_failed';
        if (label.classList.contains('pht-warning')) return 'page_warning';
        return 'page_notice';
      }
      if (shown(one(document,'.popup-container.ui-show .payentry-container'))) return 'vip_notice';
      return '';
    }
    function step() {
      if (done) return;
      if (!pageOK() || document.visibilityState!=='visible') return leave();
      if (expired()) return finish(started?'start_unconfirmed':pasted?'paste_timeout':'prompt_timeout');
      const now=performance.now();
      const status=hint();
      if (started) {
        if (bound.load.classList.contains('ui-show')) busy=true;
        if (status) return finish(status);
        if (now>=resultEnd) return finish('start_unconfirmed');
        return; // Never click again, even if the form reopens or the page reports failure.
      }
      if (status || shown(one(document,'#js_login_box'))) return finish('other_notice');
      const s=nodes();
      if (!s) { if (pasted) finish('structure_changed'); return; }
      const {add,dlg,load,field,go,paste,candidate}=s;
      if (load.classList.contains('ui-show')) return finish('already_busy');
      if (bound && Object.keys(bound).some(k=>bound[k]!==s[k])) return finish('structure_changed');
      if (!add.classList.contains('ui-show')) { if (pasted) finish('form_closed'); return; }
      if (field.disabled || field.readOnly || field===document.activeElement || field.isContentEditable) {
        return finish('input_unavailable');
      }
      if (!pasted) {
        if (field.value!=='') return finish('input_not_empty');
        if (!shown(dlg) || !shown(candidate)) return;
        if (!candidate.textContent) return;
        if (candidate.childNodes.length!==1 || candidate.firstChild.nodeType!==3 || !validLink(candidate.textContent)) {
          return finish('invalid_link');
        }
        expected=candidate.textContent;
        if (!shown(add) || !shown(field) || !clickable(paste) || !go.isConnected || go.matches(':disabled')) return;
        if (expired() || done) return finish('prompt_timeout');
        bound=s; pasted=true; pasteEnd=now+1300;
        // The site's click handler copies its own cached value via jQuery .val().
        // We intentionally never write the textarea or read the system clipboard.
        own=paste; try { paste.click(); } finally { own=null; }
        // jQuery .val() usually completes in the click dispatch. Take the first
        // read at its microtask checkpoint; still require a later stable read.
        queueMicrotask(()=>{try {step();} catch (_) {finish('script_error');}});
        return;
      }
      if (now>=pasteEnd) return finish('paste_timeout');
      if (field.value && field.value!==expected) return finish('value_mismatch');
      if (candidate.textContent && candidate.textContent!==expected) return finish('prompt_changed');
      if (getComputedStyle(dlg).display!=='none' || field.value==='') {
        if (stableSince!==null) return finish('changed_after_paste');
        return;
      }
      if (!shown(add) || !shown(field) || !clickable(go)) {stableSince=null;return;}
      if (stableSince===null) {stableSince=now;return;}
      if (now-stableSince<48) return;
      // Same nodes, same single link, dialog dismissed, two stable reads. Commit
      // before dispatch: neither reentry nor lost replies may cause a second click.
      if (done || expired() || field.value!==expected || !pageOK()) return finish('cancelled');
      started=true; resultEnd=now+2500;
      own=go; try { go.click(); } finally { own=null; }
    }
    function schedule(ms) {
      if (done || timer) return;
      timer=setTimeout(()=>{
        timer=0;
        try { step(); } catch (_) { finish(started?'start_unconfirmed':'script_error'); }
        if (!done) schedule(pasted && !started ? 24 : 80);
      },ms);
    }
    try {
      gate.cancel=()=>finish(started?'start_unconfirmed':'cancelled');
      for(const type of events) document.addEventListener(type,takeover,{capture:true,passive:true});
      for(const type of ['pagehide','popstate','hashchange']) window.addEventListener(type,leave,true);
      document.addEventListener('visibilitychange',visibility,true);
      hardStop=setTimeout(()=>finish(started?'start_unconfirmed':pasted?'paste_timeout':'prompt_timeout'), remaining);
      schedule(0);
    } catch (_) { finish('script_error'); }
  });
}
