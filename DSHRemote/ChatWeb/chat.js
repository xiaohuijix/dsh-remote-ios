'use strict';
(() => {
  const root = document.querySelector('main');
  const running = document.querySelector('#running');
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

  function response(el,row,animate) {
    const groups = blocks(row.text,row.active);
    let changed=false;
    groups.forEach(({type,html},i) => {
      const old = el.children[i];
      if (old?.html === html) return;
      if (type==='paragraph_open' && old?.lineStarts && !old.pending && animate && !reduced() &&
          ChatMotion.extend(old,html)) {
        changed=true;
        return;
      }
      const part=make('div','piece');
      part.html=html;
      part.innerHTML=html;
      part.arrival=old?.pending ? old.arrival : performance.now();
      part.pending=animate && !reduced();
      part.hidden=part.pending;
      if (old) {
        // Keep the original timeline for the already displayed prefix, even
        // when another chunk arrived before its first line had finished.
        part.lineStarts=old.lineStarts;
        old.replaceWith(part);
      } else el.append(part);
      changed=true;
    });
    while (el.children.length > groups.length) {
      el.lastElementChild.remove();
      changed=true;
    }
    if (!changed) return false;
    if (el.timer) { clearTimeout(el.timer); el.timer=0; }
    ChatMotion.drain(el,scheduleFollowLayout);
    return true;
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
    if (!el.classList.contains(row.kind)) el.className=row.kind;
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
      return response(el,row,animate);
    } else if (row.kind==='think'||row.kind==='tool') {
      const thinking=row.kind==='think';
      let button=el.firstElementChild;
      const created=!button;
      if (created) {
        button=make('button','disclosure');
        button.append(make('i',thinking?'thoughtIcon':'toolIcon'),make('span','label'),make('span','summary'));
        button.setAttribute('aria-haspopup','dialog');
        button.onclick=()=>post({open:row.id});
        el.append(button);
        if (animate && !reduced()) button.animate([
          {opacity:0,transform:'translate3d(0,5px,0)'},
          {opacity:1,transform:'translate3d(0,0,0)'}
        ],{duration:ChatMotion.times.disclosure,id:'disclosure',easing:'cubic-bezier(.21,.69,.3,1)'});
      }
      // Retain the animated span AND its class across token updates.
      button.classList.toggle('active',!!row.active);
      button.classList.toggle('error',!!row.error);
      const label=thinking?'思考':row.title;
      const summary=thinking ? (row.active ? row.text.split(/\n\s*\n/).filter(Boolean).at(-1) : row.text)
        ?.split('\n')[0].replaceAll('**','').replace(/^#+\s*/,'') : row.summary;
      const preview=summary?.slice(0,140) || '';
      if (button.children[1].textContent!==label) button.children[1].textContent=label;
      if (button.lastElementChild.textContent!==preview) button.lastElementChild.textContent=preview;
      return created;
    } else el.textContent=row.text;
  }

  let pinned=null, follow=true, started=null, timer, lastSent=null, first=true;
  let landing=0, resizeFrame=0, topInset=0, bottomInset=0;
  let showsJump=false;
  function setJumpVisibility(visible) {
    if (visible===showsJump || document.body.classList.contains('preview')) return;
    showsJump=visible;
    post({showJump:visible});
  }
  window.chatInsets=(top,bottom)=>{
    const nextTop=Math.max(0,Number(top)||0), nextBottom=Math.max(0,Number(bottom)||0);
    if (nextTop===topInset && nextBottom===bottomInset) return;
    if (pinned) landing+=nextTop-topInset;
    topInset=nextTop;
    bottomInset=nextBottom;
    const body=document.body;
    body.style.setProperty('--header',topInset+'px');
    body.style.setProperty('--footer',bottomInset+'px');
    body.classList.toggle('hasHeader',topInset>0);
    body.classList.toggle('hasFooter',bottomInset>0);
    resize();
  };
  // The bottom of the conversation never includes the temporary landing pad.
  // A manual scroll retires the pin. Keep only enough pad to avoid WebKit
  // clamping the viewport while the reader is still inside that space.
  let rawEnd=0, floor=0, followFrame=0, journey=null, releaseTimer=0, touching=false;
  const realEnd=()=>Math.max(0,Math.round(rawEnd));
  function setSpace(y) {
    const height=(y>realEnd() ? y-rawEnd : 0)+'px';
    if (space.style.height!==height) space.style.height=height;
  }
  function trimSpace() {
    // Rubber-banding past the natural bottom must never create a new pad.
    const height=parseFloat(space.style.height);
    if (height>0) setSpace(Math.min(scrollY,rawEnd+height));
  }
  function stopJourney() {
    if (followFrame) cancelAnimationFrame(followFrame);
    clearTimeout(releaseTimer);
    followFrame=0;
    journey=null;
  }
  function advanceFollow(now) {
    followFrame=0;
    if (!follow || !journey) return;
    const j=journey;
    const hidden=ChatMotion.unrevealed(now);
    const target=Math.max(floor,Math.round(rawEnd-hidden),0);
    if (reduced()) {
      stopJourney();
      setSpace(floor);
      scrollTo(0,Math.max(floor,realEnd()));
      return;
    }
    // Each new line contributes only its own distance. Preserve the clock
    // and velocity of every earlier movement across streaming DOM patches.
    if (target!==j.goal) {
      j.steps.push({at:now,dist:target-j.goal,duration:ChatMotion.times.replyScroll});
      j.goal=target;
    }
    let remaining=0;
    j.steps=j.steps.filter(step=>{
      const p=Math.max(0,(now-step.at)/step.duration);
      if (p>=1) return false;
      // Zero speed at both ends and maximum speed at 1/4 duration. Overlap
      // becomes continuous travel, without a velocity spike on each arrival.
      remaining+=step.dist*(1-p)**4*(1+4*p);
      return true;
    });
    const next=Math.max(0,j.goal-remaining);
    if (j.holding) {
      setSpace(Math.max(floor,next));
      j.holding=next>Math.max(floor,realEnd());
    }
    if (Math.abs(next-scrollY)>=.35 || !j.steps.length) scrollTo(0,next);
    if (j.steps.length || hidden>0) followFrame=requestAnimationFrame(advanceFollow);
    else {
      journey=null;
      setSpace(floor);
    }
  }
  function layout(animate=false,previousY=scrollY) {
    if (document.body.classList.contains('detail')) return;
    if (!pinned?.isConnected) pinned=null;
    const padding=parseFloat(getComputedStyle(document.body).paddingBottom);
    rawEnd=space.getBoundingClientRect().top+scrollY+padding-innerHeight;
    floor=pinned ? Math.max(0,Math.round(pinned.getBoundingClientRect().top+scrollY-landing)) : 0;
    if (!follow) {
      ChatMotion.unrevealed(performance.now());
      trimSpace();
      setJumpVisibility(realEnd()-scrollY>=4);
      return;
    }
    setJumpVisibility(false);
    const end=Math.max(floor,realEnd());
    if ((!animate && !journey) || reduced()) {
      stopJourney();
      setSpace(floor);
      scrollTo(0,end);
      return;
    }
    // Keep the old viewport valid even when the running indicator disappears
    // or the keyboard is dismissed during a move.
    if (!journey) journey={goal:previousY,steps:[]};
    journey.holding=previousY>end;
    setSpace(journey.holding ? previousY : floor);
    if (journey.holding && scrollY<previousY) scrollTo(0,previousY);
    if (!followFrame) advanceFollow(document.timeline.currentTime??performance.now());
  }
  let contentChanged=false;
  function scheduleFollowLayout() { contentChanged=true; resize(); }
  function resize() {
    if (resizeFrame) return;
    resizeFrame=requestAnimationFrame(()=>{
      resizeFrame=0;
      const animate=contentChanged;
      contentChanged=false;
      layout(animate);
    });
  }
  function fly(el,origin,oldY) {
    if (reduced()) return;
    const delta=scrollY-oldY;
    const history=[];
    // Collect only rows visible before the jump. Finish layout reads before
    // starting any animation, avoiding repeated style/layout flushes.
    if (delta>0) {
      for (let prev=el.previousElementSibling;prev;prev=prev.previousElementSibling) {
        const box=prev.getBoundingClientRect();
        if (box.bottom+delta<topInset) break;
        // Only the rows the user saw before tapping Send need a FLIP
        // transform. Long jumps can skip dozens of offscreen articles.
        if (box.top+delta<innerHeight-bottomInset) history.push(prev);
      }
    }
    // The input itself is under glass and outside the clipped stream.
    // Bring the start just above its edge so the horizontal leg is visible.
    if (bottomInset>0) {
      const y=innerHeight-bottomInset-42;
      origin={x:origin?.x,y:Math.min(origin?.y || y,y)};
    }
    ChatMotion.flight(el.firstElementChild,origin,!el.previousElementSibling,history,delta);
  }
  function status(active) {
    running.hidden=!active;
    if (!active) {
      if (started!=null) {
        clearInterval(timer);
        started=null;
        for (const animation of running.getAnimations()) animation.cancel();
      }
      return;
    }
    if (started!=null) return;
    started=Date.now();
    if (!reduced() && !first) running.animate([
      {opacity:0,transform:'translate3d(0,5px,0)'},
      {opacity:1,transform:'translate3d(0,0,0)'}
    ],{delay:ChatMotion.times.status*150/220,duration:ChatMotion.times.status,id:'status',easing:'cubic-bezier(.21,.7,.31,1)',fill:'backwards'});
    const tick=()=>running.lastElementChild.textContent='深度求索中，用时 '+Math.max(1,Math.floor((Date.now()-started)/1000))+' 秒 …';
    tick();timer=setInterval(tick,1000);
  }
  window.renderChat = data => {
    ChatMotion.configure(data.timings);
    if (document.documentElement.style.fontSize!==data.font+'px') document.documentElement.style.fontSize=data.font+'px';
    document.body.classList.toggle('detail',!!data.detail);
    let dirty=first || running.hidden===data.running || nodes.size!==data.order.length;
    const ids=new Set(data.order);
    const oldY=scrollY;
    const changed=new Map(data.changes.map(row=>[row.id,row]));
    for (const [id,el] of nodes) if (!ids.has(id)) {clearTimeout(el.timer);el.remove();nodes.delete(id);dirty=true}
    let cursor=root.firstElementChild;
    for (const id of data.order) {
      const row=changed.get(id);
      let el=nodes.get(id);
      if (!el) {
        el=make('article');
        nodes.set(id,el);
      }
      if (el!==cursor) { root.insertBefore(el,cursor); dirty=true; }
      cursor=el.nextElementSibling;
      if (row && paint(el,row,!first || id===data.sent)!==false) dirty=true;
    }
    status(!data.detail && data.running);
    if (data.detail) {first=false;return;}
    const sent=data.sent && nodes.get(data.sent);
    const launch=sent && lastSent!==data.sent && (!first || data.local);
    lastSent=data.sent;
    if (launch || first) stopJourney();
    if (launch) {
      landing=topInset+Math.min(76,Math.max(52,(innerHeight-topInset-bottomInset)*.105));
      pinned=sent;
      follow=true;
    }
    if (dirty || launch) layout(!first && !launch,oldY);
    if (launch) fly(sent,data.origin,oldY);
    first=false;
  };
  // Apply at most one streaming patch per frame. Each payload contains
  // only changed rows; merge those by ID and use the newest order.
  let queuedChat, chatFrame=0;
  const queuedRows=new Map();
  function flushChat() {
    chatFrame=0;
    const data=queuedChat;
    queuedChat=null;
    if (!data) return;
    data.changes=Array.from(queuedRows.values());
    queuedRows.clear();
    window.renderChat(data);
  }
  window.enqueueChat=data=>{
    queuedChat=data;
    for (const row of data.changes) queuedRows.set(row.id,row);
    if (first || data.sent!==lastSent || data.detail) {
      if (chatFrame) cancelAnimationFrame(chatFrame);
      flushChat();
    } else if (!chatFrame) chatFrame=requestAnimationFrame(flushChat);
  };
  // An isolated WKWebView drives these scenes using the same renderer as chat.
  // No real session data, external calls, or synthetic messages in the live timeline.
  window.previewChat = (scene,timings) => {
    document.body.classList.add('preview');
    const frame=(rows,extra={})=>window.renderChat({
      changes:rows,order:rows.map(r=>r.id),font:15,running:false,detail:false,sent:'',timings,...extra
    });
    const text=(id,text)=>({id,kind:'assistant',text});
    pinned=null;
    lastSent=null;
    follow=true;
    first=true;
    frame([]);
    if (scene==='first' || scene==='follow') {
      const old=scene==='follow' ? [text('earlier','春天适合去哪里散步？\n\n沿湖边的小路走一走，傍晚的光线很柔和。\n\n也可以带上相机，等日落时拍几张照片。')] : [];
      if (old.length) {first=true;frame(old);}
      const bubble={id:'out',kind:'user',text:old.length?'日落是几点？':'今天适合散步吗？'};
      frame([...old,bubble],{local:true,sent:'out',origin:{x:24,y:innerHeight-18}});
    } else if (scene==='scroll') {
      const earlier=text('earlier','夕阳快落山了。\n从东边的入口出发，\n穿过两排高高的水杉。\n\n走过木桥，沿湖的小路一直通到山脚。\n\n水面上有一只小船，岸边是刚亮的路灯。\n\n再往前走一小段，就能看到湖心的小岛。');
      first=true;
      frame([earlier]);
      frame([earlier,text('next','风慢慢停了，\n湖面映出第一颗星星。\n我们在长椅上坐了一会儿。')]);
    } else if (scene==='thinking') {
      frame([{id:'r',kind:'think',active:true,text:'正在整理湖边的散步路线'},
             {id:'t',kind:'tool',title:'查询天气',summary:'傍晚'}],{running:true});
    } else if (scene==='paragraph') {
      frame([text('demo','晚风吹过湖面。\n\n岸边的灯，一盏接一盏亮起。\n\n远处，月亮升起来了。')]);
    } else if (scene==='table') {
      frame([text('demo','| 时间 | 地点 |\n| --- | --- |\n| 傍晚 | 湖边小径 |\n| 日落 | 观景台 |')]);
    } else {
      frame([text('demo','傍晚沿着湖边的小路散步，\n看风吹过树梢，\n看远处的灯一盏盏亮起来。\n\n回去时，刚好能看见月亮。')]);
    }
  };
  addEventListener('resize',resize);
  document.fonts.ready.then(()=>layout());
  let manualY=0;
  function returnToLatest() {
    stopJourney();
    pinned=null;
    follow=true;
    layout(true);
  }
  function releaseAfterScroll() {
    clearTimeout(releaseTimer);
    if (touching || follow || realEnd()-scrollY>=4) return;
    // A short drag can finish inside the old landing space. Let momentum
    // finish before easing back to the last real line.
    releaseTimer=setTimeout(returnToLatest,140);
  }
  function interruptFollow(event) {
    if (document.body.classList.contains('detail') || event.type==='wheel' && !event.deltaY) return;
    stopJourney();
    pinned=null;
    floor=0;
    follow=false;
    manualY=scrollY;
    setJumpVisibility(realEnd()-scrollY>=4);
    releaseAfterScroll();
  }
  document.addEventListener('touchstart',()=>{touching=true;clearTimeout(releaseTimer)},{passive:true});
  for (const type of ['touchend','touchcancel']) {
    document.addEventListener(type,()=>{touching=false;releaseAfterScroll()},{passive:true});
  }
  document.addEventListener('touchmove',interruptFollow,{passive:true});
  document.addEventListener('wheel',interruptFollow,{passive:true});
  document.addEventListener('scroll',()=>{
    if (follow || document.body.classList.contains('detail')) return;
    const distance=realEnd()-scrollY;
    trimSpace();
    // A fling toward older history may cross the real end on the way
    // through the spacer. Resume only when travelling toward newer messages.
    if (distance>=-1 && distance<4 && scrollY>manualY) follow=true;
    manualY=scrollY;
    setJumpVisibility(distance>=4);
    releaseAfterScroll();
  },{passive:true});
  window.chatJump=()=>{
    if (chatFrame) {
      cancelAnimationFrame(chatFrame);
      flushChat();
    }
    returnToLatest();
  };
  document.addEventListener('click',event=>{
    if (!event.target.closest('button,a') && !getSelection()?.toString()) post({dismiss:true});
  });
})();
