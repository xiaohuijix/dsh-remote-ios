// Run with Node and Playwright. Set CHAT_BROWSER=webkit to use Playwright WebKit.
const { chromium, webkit } = require('playwright');
const { mkdtempSync, cpSync, copyFileSync, rmSync } = require('node:fs');
const { join, resolve, dirname, basename } = require('node:path');
const { tmpdir } = require('node:os');
const { pathToFileURL } = require('node:url');
const assert = require('node:assert/strict');

async function check(page, width) {
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  const send = (changes, order, extra={}) => page.evaluate(data=>window.renderChat(data),
    {changes,order,font:17,running:false,sent:'',detail:false,...extra});
  const user = {id:'a',kind:'user',text:'再举一个例子'};
  const history = {id:'h',kind:'assistant',text:'已有的历史记录。\n\n'.repeat(18)};
  await send([history],['h']);
  await page.evaluate(()=>document.fonts.ready);
  assert.equal(await page.locator('.piece[hidden]').count(),0);
  assert.equal(await page.evaluate(()=>document.getAnimations().length),0);
  const event = {detail:false,sent:'a',local:true,running:true,origin:{x:26,y:452}};
  await send([user],['h','a'],event);
  const trace = await page.evaluate(()=>{
    const bubble=document.querySelector('.bubble');
    window.bubbleRef=bubble;
    const anim=bubble.getAnimations()[0];
    // Hold the same animation during a simulated keyboard resize. On a busy
    // runner the viewport round-trip can outlast the whole flight.
    anim.pause();
    anim.currentTime=45;
    window.flightRef=anim;
    const y=anim.effect.getKeyframes().map(frame=>new DOMMatrix(frame.transform).m42);
    return {start:y[0],peak:Math.min(...y),end:y.at(-1),target:bubble.parentElement.getBoundingClientRect().top};
  });
  assert.ok(trace.start>300 && trace.peak<-2 && trace.peak>=-3.21 && trace.end===0);
  await page.setViewportSize({width,height:715});
  await page.waitForTimeout(60);
  await send([user],['h','a'],{...event,local:false});
  assert.ok(await page.evaluate(()=>window.bubbleRef===document.querySelector('.bubble') &&
    window.flightRef===window.bubbleRef.getAnimations()[0]));
  const landing=await page.evaluate(()=>{
    window.flightRef.play();
    return window.bubbleRef.parentElement.getBoundingClientRect().top;
  });
  assert.ok(Math.abs(landing-trace.target)<1.1, JSON.stringify({trace,landing}));
  const think={id:'r',kind:'think',text:'检查输入内容',active:true};
  await send([think],['h','a','r'],event);
  await page.waitForTimeout(55);
  const shimmer = await page.evaluate(async data=>{
    const span=document.querySelector('.summary'), animation=span.getAnimations()[0];
    const initial=animation.startTime;
    const before=animation.currentTime;
    for (let i=0;i<24;++i) {
      data.changes[0].text='检查输入内容\n\n正在处理第 '+i+' 步';
      window.renderChat(data);
      await new Promise(done=>requestAnimationFrame(done));
    }
    const next=document.querySelector('.summary');
    return {same:next===span && animation===next.getAnimations()[0] && initial===animation.startTime,
      elapsed:animation.currentTime-before,text:next.textContent};
  },{changes:[think],order:['h','a','r'],font:17,...event});
  assert.ok(shimmer.same && shimmer.elapsed>0 && shimmer.text.endsWith('23 步'),JSON.stringify(shimmer));
  await page.waitForTimeout(220);
  const stable=await page.evaluate(()=>window.bubbleRef.getBoundingClientRect().top);
  assert.ok(Math.abs(stable-landing)<1.1);
  await send([{...think,active:false}],['h','a','r'],{...event,running:false,local:false});
  const stopped=await page.evaluate(()=>window.bubbleRef.getBoundingClientRect().top);
  assert.ok(Math.abs(stopped-stable)<1.1,JSON.stringify({stable,stopped}));
  const row={id:'m',kind:'assistant',text:'文字由系统按照屏幕宽度自动换行，这里有 **加粗文字** 和一个 [链接](https://example.org)，以及中英混排。'.repeat(2)+'\n\n下一段应该在第一段完成之后出现。'};
  await send([row],['h','a','r','m'],event);
  const info = await page.evaluate(()=>{
    const p=document.querySelector('#conversation article:last-child .piece');
    const times = [...new Set(p.getAnimations({subtree:true}).map(a=>a.startTime))].sort((a,b)=>a-b);
    const top=p.querySelector('.lineRun').getAnimations()[0].effect.getKeyframes().map(f=>parseFloat(f.top));
    const delays=p.getAnimations({subtree:true}).filter(a=>a.id==='line-0').map(a=>a.effect.getTiming().delay);
    return {times,delays, peak:Math.min(...top), start:top[0], end:top.at(-1),height:p.offsetHeight,pending:p.nextElementSibling.hidden};
  });
  assert.ok(info.times.length>2 && info.peak< -1 && info.peak> -1.7 && info.end===0 && info.start>0,JSON.stringify(info));
  assert.equal(Math.min(...info.delays),0);
  assert.ok(Math.max(...info.delays)>5 && Math.max(...info.delays)<52);
  for (let i=1;i<info.times.length;i++) assert.ok(Math.abs(info.times[i]-info.times[i-1]-7)<.01);
  await page.waitForFunction(()=>!document.querySelector('article:last-child .piece:last-child').hidden);
  const paragraph=await page.evaluate(async ()=>{
    const p=document.querySelector('article:last-child .piece');
    // The next paragraph now starts while the previous spring is settling.
    // Compare actual wrapped baselines after the transient y offsets are gone.
    await Promise.all(p.getAnimations({subtree:true}).map(a=>a.finished));
    await new Promise(done=>requestAnimationFrame(done));
    const y=new Set();
    const walk=document.createTreeWalker(p,NodeFilter.SHOW_TEXT);
    const range=document.createRange();
    while (walk.nextNode()) {
      if (!walk.currentNode.data.trim()) continue;
      range.selectNodeContents(walk.currentNode);
      for(const rect of range.getClientRects()) y.add(Math.round((rect.top+rect.height/2-p.getBoundingClientRect().top)/parseFloat(getComputedStyle(p).lineHeight)-.5));
    }
    return {gap:p.nextElementSibling.lineStarts[0]-p.lineStarts.at(-1)-7,lines:y.size,height:p.offsetHeight};
  });
  assert.ok(Math.abs(paragraph.gap-60)<.01,JSON.stringify(paragraph));
  assert.equal(paragraph.lines,info.times.length);
  assert.equal(paragraph.height,info.height);
  await page.waitForTimeout(380);
  assert.equal(await page.locator('.lineRun').count(),0);
  const partial={...row,id:'partial',text:'第一行\n第二行尚未完成',active:true};
  await send([partial],['partial']);
  const before=await page.evaluate(()=>document.querySelector('.piece').lineStarts[0]);
  await page.waitForTimeout(95);
  await send([{...partial,active:false}],['partial']);
  const after=await page.evaluate(()=>document.querySelector('.piece').lineStarts[0]);
  assert.equal(before,after);
  await page.emulateMedia({reducedMotion:'reduce'});
  await send([row],['m']);
  assert.equal(await page.locator('.piece[hidden],.lineRun').count(),0);
  assert.deepEqual(errors,[]);
  console.log(JSON.stringify({width,trace,landing,shimmer,lines:info.times.length,paragraph}));
}

async function checkEdges(page) {
  await page.setViewportSize({width:393,height:690});
  await page.emulateMedia({reducedMotion:'reduce'});
  const measure=async (top,bottom)=>page.evaluate(async ([top,bottom])=>{
    window.chatInsets(top,bottom);
    await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
    const header=getComputedStyle(document.querySelector('.upper'),'::before');
    const footer=getComputedStyle(document.querySelector('.lower'),'::after');
    const rect=document.querySelector('.assistant').getBoundingClientRect();
    return {
      first:rect.top+window.scrollY,last:innerHeight-rect.bottom,
      top:document.querySelector('.upper').getBoundingClientRect().height,
      bottom:document.querySelector('.lower').getBoundingClientRect().height,
      mask:header.maskImage,blur:footer.backdropFilter||footer.webkitBackdropFilter,
      hit:footer.pointerEvents
    };
  },[top,bottom]);
  await page.evaluate(()=>{
    window.renderChat({changes:[{id:'body',kind:'assistant',text:'这一段用于检查滚动边缘。\n\n'.repeat(24)}],
                       order:['body'],font:17,running:false,detail:false,sent:''});
    window.chatJump();
  });
  for(const bottom of [96,158,74]) {
    const pos=await measure(102,bottom);
    assert.ok(pos.first>=102 && pos.last>=bottom && pos.last<bottom+52,JSON.stringify(pos));
    assert.ok(pos.top>102 && pos.bottom>bottom);
    assert.ok(pos.mask.includes('gradient') && pos.blur.includes('blur') && pos.hit==='none',JSON.stringify(pos));
  }
  await page.emulateMedia({reducedMotion:'no-preference'});
  await page.evaluate(()=>{
    window.renderChat({changes:[{id:'send',kind:'user',text:'新消息'}],order:['body','send'],
       font:17,running:false,detail:false,sent:'send',local:true,origin:{x:45,y:650}});
  });
  const resting=()=>page.locator('article.user').evaluate(el=>el.getBoundingClientRect().top);
  const y=await resting();
  assert.ok(y>138 && y<189, String(y));
  await page.setViewportSize({width:393,height:810});
  await measure(102,122);
  assert.ok(Math.abs((await resting())-y)<1.1);
  await page.evaluate(()=>window.chatInsets(0,0));
  console.log('PASS translucent scroll edges, keyboard and landing');
}

async function checkTuning(page) {
  await page.setViewportSize({width:358,height:182});
  await page.emulateMedia({reducedMotion:'no-preference'});
  const times={firstRise:540,firstReturn:260,followRise:660,followReturn:380,history:580,lineRise:240,lineReturn:260,
    lineGap:45,paragraphGap:170,tableDuration:680,shimmer:3100,disclosure:370,status:410};
  const sample=async (scene,overrides={})=>page.evaluate(([name,values])=>{
    window.previewChat(name,values);
    const durations={};
    for(const a of document.getAnimations()) {
      const key=a.id || a.animationName;
      if (key) durations[key]=Math.round(a.effect.getTiming().duration);
    }
    return {...durations,starts:document.querySelector('.piece')?.lineStarts};
  },[scene,{...times,...overrides}]);
  const first=await sample('first');
  assert.equal(first.outgoing,800);
  const inspect=async selector=>page.locator(selector).first().evaluate(el=>{
    const a=el.getAnimations()[0], duration=a.effect.getTiming().duration;
    const pts=a.effect.getKeyframes().map(f=>{
      const m=f.transform ? new DOMMatrix(f.transform) : null;
      return {t:Math.round(f.offset*duration+1e-4),x:m?.m41,y:m?.m42??parseFloat(f.top),alpha:+f.opacity};
    });
    const peak=pts.findIndex(p=>p.y===Math.min(...pts.map(q=>q.y)));
    const tail=pts.slice(peak);
    const left=tail.map(p=>p.y/tail[0].y);
    return {early:left[Math.round((left.length-1)*.25)],late:left[Math.round((left.length-1)*.75)],
      pts:pts.slice(0,peak+1),back:duration-pts[peak].t,at:pts[peak].t,
      settled:pts.at(-1).y===0 && pts.slice(peak).every((p,i)=>p.y>=pts[peak+Math.max(i-1,0)].y)};
  });
  const arc=await inspect('.bubble');
  assert.ok(arc.at===540 && arc.back===260 && arc.settled);
  const mid=arc.pts.find(p=>p.y<arc.pts[0].y*.55);
  const progressX=1-mid.x/arc.pts[0].x, progressY=1-mid.y/arc.pts[0].y;
  const halfway=arc.pts.find(p=>1-p.x/arc.pts[0].x>=.5);
  assert.ok(1-halfway.y/arc.pts[0].y<.42);
  assert.ok(progressX>.55 && progressX>progressY+.08,JSON.stringify({progressX,progressY}));
  await sample('first',{firstReturn:970});
  const longer=await inspect('.bubble');
  assert.deepEqual(longer.pts,arc.pts);
  assert.equal(longer.back,970);
  const follow=await sample('follow');
  assert.equal(follow.outgoing,1040);
  assert.equal(follow.history,580);
  const chase=await inspect('.bubble');
  assert.ok(chase.at===660 && chase.back===380 && chase.settled);
  await sample('follow',{followReturn:150});
  const faster=await inspect('.bubble');
  assert.deepEqual(faster.pts,chase.pts);
  assert.equal(faster.back,150);
  await sample('reply',{lineReturn:800});
  const letters=await inspect('.lineRun');
  assert.ok(letters.at===240 && letters.back===800 && letters.settled);
  for(const trace of [arc,chase,letters]) {
    assert.ok(trace.early<.50 && trace.late<.04,JSON.stringify([trace.early,trace.late]));
  }
  const reply=await sample('reply');
  assert.deepEqual((await inspect('.lineRun')).pts,letters.pts);
  assert.equal(reply['line-0'],500);
  assert.equal(reply.starts[1]-reply.starts[0],45);
  await page.waitForFunction(()=>document.querySelector('.piece:last-child')?.lineStarts);
  const gap=await page.evaluate(()=>{
    const [a,b]=document.querySelectorAll('.piece');
    return b.lineStarts[0]-a.lineStarts.at(-1)-45;
  });
  assert.ok(Math.abs(gap-170)<.01);
  const table=await sample('table');
  assert.equal(table.table,680);
  const thinking=await sample('thinking');
  assert.equal(thinking.glow,3100);
  assert.equal(thinking.disclosure,370);
  assert.equal(thinking.status,410);
  await sample('thinking',{status:900});
  const current=await page.evaluate(()=>document.getAnimations().filter(a=>a.id==='status').map(a=>a.effect.getTiming().duration));
  assert.deepEqual(current,[900]);
  const simultaneous=await sample('reply',{lineGap:0,paragraphGap:0});
  assert.equal(new Set(simultaneous.starts).size,1);
  for (const pause of [0,260,0]) {
    await sample('paragraph',{lineGap:12,paragraphGap:pause});
    await page.waitForFunction(()=>document.querySelector('.piece:last-child')?.lineStarts);
    const actual=await page.evaluate(()=>Array.from(document.querySelectorAll('.piece'),p=>p.lineStarts[0]));
    assert.equal(actual.length,3);
    for(let i=1;i<3;i++) assert.ok(Math.abs(actual[i]-actual[i-1]-12-pause)<.01);
  }
  const rich='晚风轻轻吹过，**闭上眼睛**，a\u0301 👨‍👩‍👧‍👦 [我去散步](https://example.org) $\\alpha$';
  await page.evaluate(([text,timings])=>window.renderChat({changes:[{id:'x',kind:'assistant',text}],
      order:['x'],font:15,detail:false,sent:'',running:false,timings}),[rich,times]);
  const result=await page.evaluate(()=>{
    const runs=[...document.querySelectorAll('.lineRun')];
    return {emoji:runs.some(n=>n.textContent.includes('👨‍👩‍👧‍👦')),combining:runs.some(n=>n.textContent.includes('a\u0301')),
            link:document.querySelector('a')?.textContent,katex:!!document.querySelector('.katex')};
  });
  assert.deepEqual(result,{emoji:true,combining:true,link:'我去散步',katex:true});
  await sample('first',{firstRise:1400,firstReturn:300});
  await page.waitForTimeout(600);
  assert.equal(await page.locator('.piece').count(),0);
  assert.equal(await page.locator('.bubble').count(),1);
  console.log('PASS ease-out return clocks, horizontal then upward arc, isolated replay',JSON.stringify({progressX,progressY}));
}

async function checkScroll(page) {
  await page.setViewportSize({width:358,height:182});
  const series=await page.evaluate(async()=>{
    const options={replyScroll:540,lineGap:0};
    window.previewChat('scroll',options);
    const end=()=>document.documentElement.scrollHeight-innerHeight;
    const y=scrollY, d=end()-y;
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    const at=[];
    // Compare equal windows around the velocity maximum and in the tail.
    // The first frame can precede the first visible line by a display tick.
    for(const ms of [135,135,135,230]) {await wait(ms);at.push((scrollY-y)/d)}
    return {y,d,at,remaining:end()-scrollY};
  });
  assert.ok(series.d>30 && series.at[0]>.13 && series.at[0]<.62,JSON.stringify(series));
  assert.ok(series.at[1]>.65 && series.at[1]<1 && series.at[1]>series.at[0],JSON.stringify(series));
  const [first,half,late,final]=series.at;
  assert.ok(late>half && late-half<half-first && final-late<late-half,JSON.stringify(series));
  assert.ok(Math.abs(series.remaining)<=1,JSON.stringify(series));
  const manual=await page.evaluate(async()=>{
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    window.previewChat('scroll',{replyScroll:900,lineGap:150});
    await wait(85);
    const pending=document.documentElement.scrollHeight-innerHeight-scrollY;
    document.dispatchEvent(new Event('touchmove'));
    scrollTo(0,0);
    await wait(400);
    const y=scrollY;
    window.chatJump();
    await wait(1050);
    return {pending,y,remaining:document.documentElement.scrollHeight-innerHeight-scrollY};
  });
  assert.ok(manual.pending>36 && manual.y===0 && Math.abs(manual.remaining)<1,JSON.stringify(manual));
  const long=await page.evaluate(async()=>{
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    window.previewChat('first',{firstRise:60,firstReturn:40});
    const frame=(n)=>window.renderChat({font:15,detail:false,sent:'',running:false,
      changes:[{id:'streaming',kind:'assistant',text:Array(n).fill('先看到这一行，再接着往下读。').join('\n')}],
      order:['streaming'],timings:{replyScroll:360,lineGap:52}});
    frame(16);
    const before=scrollY;
    await wait(210);
    const early=scrollY;
    await wait(280);
    const mid=scrollY;
    frame(19);
    const after=scrollY;
    await wait(1150);
    return {before,early,mid,after,end:scrollY,remaining:document.documentElement.scrollHeight-innerHeight-scrollY};
  });
  assert.ok(long.before===0 && long.early<15 && long.mid>0 && long.after===long.mid &&
    long.end>long.mid+80 && Math.abs(long.remaining)<1,JSON.stringify(long));
  await page.emulateMedia({reducedMotion:'reduce'});
  const distance=await page.evaluate(()=>{
    window.previewChat('scroll',{replyScroll:900});
    return document.documentElement.scrollHeight-innerHeight-scrollY;
  });
  assert.ok(Math.abs(distance)<1);
  console.log('PASS smooth follow, interrupted follow, staggered tall paragraph and reduced motion',JSON.stringify({series,manual,long}));
}

async function checkReturn(page) {
  await page.setViewportSize({width:393,height:746});
  await page.emulateMedia({reducedMotion:'no-preference'});
  const start=await page.evaluate(async()=>{
    window.chatInsets(88,126,false);
    window.renderChat({changes:[],order:[],sent:'',running:false,font:17});
    await document.fonts.ready;
    window.renderChat({changes:[{id:'new',kind:'user',text:'第一条消息'}],order:['new'],
      sent:'new',running:true,local:true,font:17,origin:{x:39,y:662}});
    const bubble=document.querySelector('.bubble');
    const flight=bubble.getAnimations()[0];
    flight.pause();
    flight.currentTime=30;
    const box=bubble.getBoundingClientRect();
    return {edge:document.querySelector('#stream').getBoundingClientRect().bottom,
      top:box.top,bottom:box.bottom,pad:document.querySelector('#space').offsetHeight};
  });
  assert.ok(start.edge>=start.bottom && start.top>490 && start.pad===0,JSON.stringify(start));
  await page.reload();
  const browse=await page.evaluate(async()=>{
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    const frame=(changes,order,sent='',running=false)=>window.renderChat({
      changes,order,sent,running,local:true,detail:false,font:17,timings:{replyScroll:520}
    });
    const pad=()=>document.querySelector('#space').offsetHeight;
    const send=id=>({id,kind:'user',text:'测试气泡'});
    const short=id=>({id,kind:'assistant',text:'简短的回复。'});
    window.webkit={messageHandlers:{chat:{postMessage:m=>window.delivered.push(m)}}};
    window.delivered=[];
    window.chatInsets(88,100);
    frame([{id:'old',kind:'assistant',text:'更早的对话。\n\n'.repeat(36)}],['old']);
    await document.fonts.ready;
    frame([send('u')],['old','u'],'u',true);
    frame([short('a')],['old','u','a'],'u');
    await wait(650);
    const before=scrollY, gap=pad();
    document.dispatchEvent(new Event('touchstart'));
    document.dispatchEvent(new Event('touchmove'));
    scrollTo(0,before-55);
    await wait(55);
    const first=scrollY;
    scrollTo(0,before-gap);
    await wait(55);
    scrollTo(0,before-gap-350);
    document.dispatchEvent(new Event('touchend'));
    await wait(100);
    return {before,first,gap,after:pad(),visible:window.delivered.filter(m=>Object.hasOwn(m,'showJump')).at(-1)?.showJump};
  });
  assert.ok(browse.gap>180 && Math.abs(browse.before-browse.first-55)<2 &&
    browse.after===0 && browse.visible,JSON.stringify(browse));

  const result=await page.evaluate(async()=>{
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    const start=scrollY;
    const end=()=>document.documentElement.scrollHeight-innerHeight;
    window.chatJump();
    const same=scrollY;
    await wait(135);
    const mid=scrollY;
    await wait(530);
    const last=document.querySelector('article:last-child').getBoundingClientRect();
    return {start,same,mid,y:scrollY,remaining:end()-scrollY,pad:document.querySelector('#space').offsetHeight,
      visibleGap:innerHeight-last.bottom-100, arrow:window.delivered.at(-1)?.showJump};
  });
  assert.ok(result.same===result.start && result.mid>result.start+10 && result.mid<result.y-10 &&
    Math.abs(result.remaining)<=1 && result.pad===0 && result.visibleGap<45 && result.arrow===false,JSON.stringify(result));
  const small=await page.evaluate(async()=>{
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    window.renderChat({changes:[{id:'b',kind:'user',text:'短距离拖动'}],order:['old','u','a','b'],
      local:true,sent:'b',running:false,font:17,timings:{replyScroll:340}});
    await wait(650);
    const before=scrollY;
    document.dispatchEvent(new Event('touchstart'));
    document.dispatchEvent(new Event('touchmove'));
    scrollTo(0,before-40);
    document.dispatchEvent(new Event('touchend'));
    await wait(235);
    const mid=scrollY;
    await wait(450);
    return {before,mid,end:scrollY,pad:document.querySelector('#space').offsetHeight};
  });
  assert.ok(small.before-small.mid>42 && small.mid>small.end && !small.pad,JSON.stringify(small));
  console.log('PASS retiring landing pad, animated native jump bridge and short drag',JSON.stringify({browse,result,small}));
}

async function checkOverlap(page) {
  const result=await page.evaluate(async()=>{
    const wait=ms=>new Promise(r=>setTimeout(r,ms));
    const history={id:'past',kind:'assistant',text:'历史内容。\n\n'.repeat(40)};
    const timings={replyScroll:610,lineGap:65,paragraphGap:20};
    const frame=(rows,running=true)=>window.renderChat({changes:rows,order:rows.map(r=>r.id),
      font:17,sent:'',running,detail:false,timings});
    const answer={id:'live',kind:'assistant',text:Array(12).fill('有节奏地继续向上移动。').join('\n')};
    const extra={id:'later',kind:'assistant',text:'接下来的内容同步到达。'};
    frame([history]);
    await document.fonts.ready;
    await wait(90);
    const y=scrollY;
    frame([history,answer]);
    await wait(170);
    const before=scrollY;
    frame([history,answer,extra]);
    const after=scrollY;
    dispatchEvent(new Event('resize'));
    await wait(90);
    const early=scrollY;
    const end=()=>document.documentElement.scrollHeight-innerHeight;
    const distance=end()-y;
    await wait(175);
    const middle=scrollY;
    frame([history,answer,{...extra,text:extra.text+'\n再换一行。'}],false);
    const patched=scrollY;
    await wait(1120);
    return {distance,y,before,after,early,middle,patched,last:scrollY,remaining:end()-scrollY};
  });
  assert.ok(result.distance>300 && result.before>result.y && result.before===result.after &&
    result.early>result.after && result.early-result.y<result.distance*.4 &&
    result.middle>result.early && result.patched===result.middle &&
    result.last>result.middle+80 && Math.abs(result.remaining)<=1,JSON.stringify(result));
  console.log('PASS overlapping replies preserve pending rows and scroll progress',JSON.stringify(result));
}

async function checkStreamingPatch(page) {
  const result=await page.evaluate(async()=>{
    const data={font:17,sent:'',running:true,detail:false,order:['answer'],
      timings:{lineRise:900,lineReturn:300,lineGap:50}};
    const answer=text=>({id:'answer',kind:'assistant',active:true,text});
    window.renderChat({...data,order:[],changes:[]});
    await document.fonts.ready;
    window.renderChat({...data,changes:[answer('第一行有 **粗体**。\n')]});
    const piece=document.querySelector('.piece');
    const run=piece.querySelector('.lineRun');
    const animation=run.getAnimations()[0];
    let renders=0;
    const render=window.renderChat;
    window.renderChat=payload=>{renders++;render(payload);};
    const status={id:'prune',kind:'status',text:'上下文已压缩'};
    window.enqueueChat({...data,order:['prune','answer'],changes:[status,answer('第一行有 **粗体**。\n第二行。\n')]});
    window.enqueueChat({...data,order:['prune','answer'],changes:[answer('第一行有 **粗体**。\n第二行。\n第三行。\n')]});
    await new Promise(resolve=>requestAnimationFrame(resolve));
    const stable=piece===document.querySelector('.piece') && run.isConnected &&
      animation===run.getAnimations()[0];
    window.renderChat=render;
    return {renders,stable,lines:piece.lineStarts.length,text:piece.textContent.replace(/\s/g,''),
      notice:document.querySelector('article.status').textContent};
  });
  assert.deepEqual(result,{renders:1,stable:true,lines:3,text:'第一行有粗体。第二行。第三行。',notice:'上下文已压缩'});
  console.log('PASS one patch per frame, existing line preserved and compaction notice');
}

(async()=>{
  const webKit=process.env.CHAT_BROWSER==='webkit';
  const browser=webKit ? await webkit.launch() : await chromium.launch({
    channel:process.env.CHAT_BROWSER || 'chrome',args:['--disable-background-networking','--disable-gpu']
  });
  const folder=mkdtempSync(join(tmpdir(),'dsh-render-'));
  try {
    const ios=join(__dirname,'..','DSHRemote');
    cpSync(join(ios,'ChatWeb'),join(folder,'ChatWeb'),{recursive:true});
    const font='AnthropicSerifWebText-Full.ttf';
    copyFileSync(join(ios,'Resources',font),join(folder,font));
    for(const width of [320,393,440]) {
      const page=await browser.newPage({viewport:{width,height:425},locale:'zh-CN',reducedMotion:'no-preference'});
      await page.goto(pathToFileURL(join(folder,'ChatWeb','index.html')).href);
      await check(page,width);
      if (width===393) {
        await checkEdges(page);
        await page.reload();
        await checkReturn(page);
        await page.reload();
        await checkOverlap(page);
        await page.reload();
        await checkStreamingPatch(page);
        await page.reload();
        await checkTuning(page);
        await checkScroll(page);
      }
      await page.close();
    }
  } finally {
    await browser.close();
    if (dirname(resolve(folder))===resolve(tmpdir()) && basename(folder).startsWith('dsh-render-')) {
      rmSync(folder,{recursive:true,force:true});
    }
  }
})().catch(e=>{console.error(e);process.exitCode=1;});
