'use strict';
(() => {
  const root = document.querySelector('main');
  const running = document.querySelector('#running');
  const bottom = document.querySelector('#bottom');
  const space = document.querySelector('#space');
  const reduced = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
  const post = data => window.webkit?.messageHandlers?.chat?.postMessage(data);
  const nodes = new Map();
  const make = (name, cls, value) => {
    const el = document.createElement(name);
    if (cls) el.className = cls;
    if (value != null) el.textContent = value;
    return el;
  };
  const md = window.markdownit({
    html:false, breaks:true, linkify:true,
    highlight(code, language) {
      const grammar = Object.hasOwn(Prism.languages,language) && Prism.languages[language];
      if (grammar && typeof grammar === 'object' && code.length < 30000) {
        try { return Prism.highlight(code,grammar,language); } catch {}
      }
      return '';
    }
  });
  md.renderer.rules.image = (tokens,i) => md.utils.escapeHtml(tokens[i].content || '图片');
  md.renderer.rules.table_open = () => '<div class="table"><table>';
  md.renderer.rules.table_close = () => '</table></div>';
  const formula = (tex,displayMode) => {
    try {
      return katex.renderToString(tex.trim(), {
        displayMode, throwOnError:true, strict:'ignore', trust:false,
        maxExpand:500, maxSize:20, output:'htmlAndMathml'
      });
    } catch { return md.utils.escapeHtml(tex); }
  };
  // Parse delimiters as tokens so inline code, escaped dollars and fenced code stay literal.
  md.inline.ruler.before('escape','math',(state,silent) => {
    const start = state.pos;
    const pair = [['$$','$$'],['\\[','\\]'],['\\(','\\)'],['$','$']]
      .find(([left])=>state.src.startsWith(left,start));
    if (!pair) return false;
    const [left,right] = pair;
    const from = start+left.length;
    if (left==='$' && /\s/.test(state.src[from])) return false;
    let end = state.src.indexOf(right,from);
    while (end!==-1 && state.src[end-1]==='\\') end=state.src.indexOf(right,end+1);
    if (end<=from || end>=state.posMax) return false;
    if (left==='$' && (/\s/.test(state.src[end-1]) || /\d/.test(state.src[end+1]))) return false;
    if (!silent) {
      const t = state.push('math','',0);
      t.content=state.src.slice(from,end);
      t.block=left==='$$'||left==='\\[';
    }
    state.pos=end+right.length;
    return true;
  });
  md.renderer.rules.math = (tokens,i) => formula(tokens[i].content,tokens[i].block);

  function clean(source) {
    let fence = '';
    return source.split('\n').map(line => {
      const mark = line.match(/^ {0,3}(\x60{3,}|~{3,})/);
      if (mark) {
        if (!fence) fence = mark[1];
        else if (mark[1].startsWith(fence)) fence = '';
        return line;
      }
      return fence ? line : line.replace(/<!--\s*¶\s*-->/g,'\n\n');
    }).join('\n');
  }

  // A block is a whole paragraph, list, table or code fence. Never split a table into lines.
  function blocks(source,active) {
    const text = clean(source);
    const env = {};
    const tokens = md.parse(text,env);
    const groups = [];
    let first = 0;
    tokens.forEach((token,index) => {
      if (token.level !== 0 || token.nesting === 1) return;
      const chunk = tokens.slice(first,index+1);
      first=index+1;
      const type=chunk[0].type;
      const tail=index===tokens.length-1;
      if (active && tail && !/\n\s*\n\s*$/.test(text)) {
        if (type==='table_open' || (type==='paragraph_open' && /^\s*\|/.test(chunk[1]?.content))) return;
        if (type==='paragraph_open' && !text.endsWith('\n')) {
          // A newline seals the preceding line. Never flash half-written markup.
          const line = chunk[1]?.content || '';
          const sealed=line.slice(0,Math.max(0,line.lastIndexOf('\n')));
          if (sealed) groups.push({type,html:md.render(sealed)});
          return;
        }
      }
      groups.push({type,html:md.renderer.render(chunk,md.options,env)});
    });
    return groups;
  }

  function enter(el,index,table=false) {
    if (reduced()) return;
    const options = {duration:table?310:395, delay:Math.min(index,7)*92,fill:'backwards',easing:'linear'};
    el.animate(table ? [{opacity:0},{opacity:1}] : [
      {opacity:0,transform:'translateY(14px)',offset:0},
      {opacity:.76,transform:'translateY(2px)',offset:.36},
      {opacity:1,transform:'translateY(-2.4px)',offset:.59},
      {opacity:1,transform:'translateY(.55px)',offset:.83},
      {opacity:1,transform:'translateY(0)',offset:1}
    ],options);
  }

  function response(el,row,animate) {
    const groups = blocks(row.text,row.active);
    let delay=0;
    groups.forEach(({html,type},i) => {
      const old = el.children[i];
      if (old?.html === html) return;
      const part=make('div','piece');
      part.html=html;
      part.innerHTML=html;
      if (old) old.replaceWith(part);
      else el.append(part);
      if (!animate) return;
      if (type==='bullet_list_open' || type==='ordered_list_open') {
        const count = old?.querySelectorAll(':scope > ul > li,:scope > ol > li').length || 0;
        [...part.firstElementChild.children].slice(count).forEach(li=>enter(li,delay++));
      } else if (!old) enter(part,delay++,type==='table_open');
      else if (type==='paragraph_open' && !reduced()) {
        const oldLength = old.textContent.trimEnd().length;
        const all=part.textContent.trimEnd().length;
        if (all>oldLength) {
          const offset=(100*oldLength/all).toFixed(1)+'%';
          part.animate([{clipPath:'inset(0 '+(100-parseFloat(offset))+'% 0 0)'},{clipPath:'inset(0 0% 0 0)'}],{duration:140});
        }
      }
    });
    while (el.children.length > groups.length) el.lastElementChild.remove();
  }

  function detail(el,row) {
    const top=scrollY;
    el.replaceChildren();
    const addProse = text => {
      const body = make('div','prose');
      body.innerHTML=md.render(clean(text));
      el.append(body);
    };
    const addCode = (text,language) => {
      const pre=make('pre','raw');
      const code=make('code',null,text);
      if (language && text.length<30000) code.innerHTML=Prism.highlight(text,Prism.languages[language],language);
      pre.append(code);
      el.append(pre);
    };
    if (row.kind==='think') addProse(row.text);
    else {
      if (row.input) {
        el.append(make('h5','caption','输入'));
        addCode(row.input,'json');
      }
      if (row.output) {
        el.append(make('h5','caption',row.error?'错误':'输出'));
        const out=row.output.replace(/\x1b\[[0-9;]*[a-zA-Z]/g,'');
        let json=null;
        if (/^\s*[\[{]/.test(out)) { try {json=JSON.parse(out)} catch {} }
        if (json) addCode(JSON.stringify(json,null,2),'json');
        else if (row.terminal && !/^(?:#{1,6} |\x60{3}|\|.+\|)|\$\$|\\\(/m.test(out)) addCode(out);
        else addProse(out);
      } else el.append(make('p','status',row.active?'工具正在运行…':'没有返回内容'));
    }
    scrollTo(0,top);
  }

  function paint(el,row,animate) {
    if (document.body.classList.contains('detail')) { detail(el,row); return; }
    el.className=row.kind;
    if (row.kind==='user') {
      const bubble = el.firstElementChild || make('div','bubble');
      const signature = JSON.stringify([row.files,row.text]);
      if (bubble.signature===signature) return;
      bubble.signature=signature;
      bubble.replaceChildren();
      for (const file of row.files || []) bubble.append(make('span','file','↳ '+file));
      bubble.append(document.createTextNode(row.text));
      if (!bubble.parentNode) el.append(bubble);
    } else if (row.kind==='assistant') {
      el.classList.add('prose');
      response(el,row,animate);
    } else if (row.kind==='think'||row.kind==='tool') {
      const thinking=row.kind==='think';
      const button=el.firstElementChild || make('button');
      button.className='disclosure'+(row.active?' active':'')+(row.error?' error':'');
      const label=thinking?'思考':row.title;
      const summary=thinking ? (row.active ? row.text.split(/\n\s*\n/).filter(Boolean).at(-1) : row.text)
        ?.split('\n')[0].replaceAll('**','').replace(/^#+\s*/,'') : row.summary;
      button.replaceChildren(make('i',thinking?'thoughtIcon':'toolIcon'),make('span','label',label),
                             make('span','summary',summary?.slice(0,140)));
      button.setAttribute('aria-haspopup','dialog');
      button.onclick=()=>post({open:row.id});
      if (!button.parentNode) {
        el.append(button);
        if (animate && !reduced()) button.animate([{opacity:0,clipPath:'inset(0 100% 0 0)'},{opacity:1,clipPath:'inset(0 0% 0 0)'}],{duration:340});
      }
    } else el.textContent=row.text;
  }

  let pinned=null, follow=true, started=null, timer, lastSent=null, first=true;
  const targetY=() => Math.min(76,innerHeight*.105);
  function layout() {
    if (!pinned?.isConnected) pinned=null;
    const pad = pinned ? Math.max(0, innerHeight-targetY()-(running.hidden?root:running).getBoundingClientRect().bottom
                          +pinned.getBoundingClientRect().top-18) : 0;
    space.style.height=pad+'px';
    if (follow) scrollTo(0,document.documentElement.scrollHeight);
    bottom.hidden=follow || document.documentElement.scrollHeight-scrollY-innerHeight < 60;
  }
  function fly(el,initial,oldY) {
    if (reduced()) return;
    const bubble=el.firstElementChild;
    const rect=bubble.getBoundingClientRect();
    const y=Math.max(30,innerHeight-rect.bottom+18);
    const x=Math.min(0, (initial?54:66)-rect.left);
    const frames=(dx,dy,scale,opacity,offset)=>({transform:'translate('+dx+'px,'+dy+'px) scale('+scale+')',opacity,offset});
    bubble.animate([
      frames(x,y,.86,.05,0),frames(x*.24,y*.88,.95,.94,.23),
      frames(2,y*.47,1,1,.49),frames(0,-4,1.015,1,.78),frames(0,0,1,1,1)
    ],{duration:initial?440:510, easing:'cubic-bezier(.24,.07,.21,1)',fill:'backwards'});
    const delta=scrollY-oldY;
    if (!initial && delta>0) {
      for (let prev=el.previousElementSibling;prev;prev=prev.previousElementSibling) {
        if (prev.getBoundingClientRect().bottom+delta<0) break;
        prev.animate([{transform:'translateY('+delta+'px)'},{transform:'none'}],{duration:385,easing:'cubic-bezier(.22,.6,.25,1)'});
      }
    }
  }
  function status(active) {
    running.hidden=!active;
    if (!active) { clearInterval(timer);started=null;return; }
    if (started!=null) return;
    started=Date.now();
    const tick=()=>running.lastElementChild.textContent='深度求索中，用时 '+Math.max(1,Math.floor((Date.now()-started)/1000))+' 秒 …';
    tick();timer=setInterval(tick,1000);
  }
  window.renderChat = data => {
    document.documentElement.style.fontSize=data.font+'px';
    document.body.classList.toggle('detail',data.detail);
    const ids=new Set(data.order);
    const oldY=scrollY;
    const changed=new Map(data.changes.map(row=>[row.id,row]));
    for (const [id,el] of nodes) if (!ids.has(id)) {el.remove();nodes.delete(id)}
    let cursor=root.firstElementChild;
    for (const id of data.order) {
      const row=changed.get(id);
      let el=nodes.get(id);
      if (!el) {
        el=make('article');
        nodes.set(id,el);
      }
      if (el!==cursor) root.insertBefore(el,cursor);
      cursor=el.nextElementSibling;
      if (row) paint(el,row,!first || id===data.sent);
    }
    status(!data.detail && data.running);
    if (data.detail) {first=false;return;}
    const sent=data.sent && nodes.get(data.sent);
    const launch=sent && lastSent!==data.sent && (!first || data.local);
    lastSent=data.sent;
    if (launch) { pinned=sent;follow=true; }
    layout();
    if (launch) fly(sent,!sent.previousElementSibling,oldY);
    first=false;
  };
  addEventListener('resize',layout);
  document.fonts.ready.then(layout);
  document.addEventListener('touchstart',()=>{follow=false},{passive:true});
  document.addEventListener('wheel',()=>{follow=false},{passive:true});
  document.addEventListener('scroll',()=>{
    if (!document.body.classList.contains('detail')) {
      follow=document.documentElement.scrollHeight-scrollY-innerHeight<44;
      bottom.hidden=follow;
    }
  },{passive:true});
  bottom.onclick=()=>{follow=true;layout()};
  document.addEventListener('click',event=>{
    if (!event.target.closest('button,a') && !getSelection()?.toString()) post({dismiss:true});
  });
})();
