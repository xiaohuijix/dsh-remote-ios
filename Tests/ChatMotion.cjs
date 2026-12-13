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
    window.flightRef=anim;
    const y=anim.effect.getKeyframes().map(frame=>new DOMMatrix(frame.transform).m42);
    return {start:y[0],peak:Math.min(...y),end:y.at(-1),target:bubble.parentElement.getBoundingClientRect().top};
  });
  assert.ok(trace.start>300 && trace.peak<-5 && trace.peak>-12 && trace.end===0);
  await page.setViewportSize({width,height:715});
  await page.waitForTimeout(60);
  await send([user],['h','a'],{...event,local:false});
  assert.ok(await page.evaluate(()=>window.bubbleRef===document.querySelector('.bubble') &&
    window.flightRef===window.bubbleRef.getAnimations()[0]));
  const landing=await page.evaluate(()=>window.bubbleRef.parentElement.getBoundingClientRect().top);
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
    return {times, peak:Math.min(...top), start:top[0], end:top.at(-1),height:p.offsetHeight,pending:p.nextElementSibling.hidden};
  });
  assert.ok(info.pending && info.times.length>2 && info.peak<0 && info.end===0 && info.start>0);
  for (let i=1;i<info.times.length;i++) assert.ok(Math.abs(info.times[i]-info.times[i-1]-10)<.01);
  await page.waitForFunction(()=>!document.querySelector('article:last-child .piece:last-child').hidden);
  const paragraph=await page.evaluate(()=>{
    const p=document.querySelector('article:last-child .piece');
    const y=new Set();
    const walk=document.createTreeWalker(p,NodeFilter.SHOW_TEXT);
    const range=document.createRange();
    while (walk.nextNode()) {
      if (!walk.currentNode.data.trim()) continue;
      range.selectNodeContents(walk.currentNode);
      for(const rect of range.getClientRects()) y.add(Math.round((rect.top+rect.height/2-p.getBoundingClientRect().top)/parseFloat(getComputedStyle(p).lineHeight)-.5));
    }
    return {gap:p.nextElementSibling.lineStarts[0]-p.finishAt,lines:y.size,height:p.offsetHeight};
  });
  assert.ok(Math.abs(paragraph.gap-50)<.01,JSON.stringify(paragraph));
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

async function checkTuning(page) {
  await page.setViewportSize({width:358,height:182});
  await page.emulateMedia({reducedMotion:'no-preference'});
  const times={firstFlight:800,followFlight:1040,history:580,lineDuration:500,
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
  const follow=await sample('follow');
  assert.equal(follow.outgoing,1040);
  assert.equal(follow.history,580);
  const reply=await sample('reply');
  assert.equal(reply['line-0'],500);
  assert.equal(reply.starts[1]-reply.starts[0],45);
  await page.waitForFunction(()=>document.querySelector('.piece:last-child')?.lineStarts);
  const gap=await page.evaluate(()=>{
    const [a,b]=document.querySelectorAll('.piece');
    return b.lineStarts[0]-a.finishAt;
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
  await sample('first',{firstFlight:1700});
  await page.waitForTimeout(600);
  assert.equal(await page.locator('.piece').count(),0);
  assert.equal(await page.locator('.bubble').count(),1);
  console.log('PASS motion tuning and isolated replay',JSON.stringify(times));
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
      if (width===393) await checkTuning(page);
      await page.close();
    }
  } finally {
    await browser.close();
    if (dirname(resolve(folder))===resolve(tmpdir()) && basename(folder).startsWith('dsh-render-')) {
      rmSync(folder,{recursive:true,force:true});
    }
  }
})().catch(e=>{console.error(e);process.exitCode=1;});
