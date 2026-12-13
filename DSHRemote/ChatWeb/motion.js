'use strict';
// All times are on the document animation timeline (ms). No JS frame loop.
window.ChatMotion = (() => {
  // Native sends effective milliseconds. Each phase has an independent clock.
  const base=Object.freeze({
    firstRise:276, firstReturn:226, followRise:307, followReturn:251,
    history:360, lineGap:10, paragraphGap:50, lineRise:162, lineReturn:158,
    replyScroll:390, tableDuration:265, shimmer:2100, disclosure:245, status:220
  });
  const times={...base};
  function configure(values) {
    if (!values) return;
    for (const name of Object.keys(base)) {
      const minimum=(name==='lineGap' || name==='paragraphGap') ? 0 : 1;
      const n=values[name];
      const next=Number.isFinite(n) ? Math.max(minimum,Math.min(n,24000)) : base[name];
      if (times[name]===next) continue;
      times[name]=next;
      if (name==='shimmer') document.documentElement.style.setProperty('--shimmer', next+'ms');
    }
  }
  const now = () => document.timeline.currentTime ?? performance.now();

  // Residual distance of an underdamped spring with zero initial velocity.
  // Its first turning point occurs at "peak", overshoot is a fraction of the trip.
  function residual(t, peak, overshoot, duration) {
    if (t>=peak) {
      // Settle once; do not snap to zero mid-cycle or keep oscillating.
      const u=Math.min(1,(t-peak)/(duration-peak));
      return -overshoot * (1-u)**3 * (1+3*u);
    }
    const phase = t / peak, a = -Math.log(overshoot);
    return Math.exp(-a * phase) * (Math.cos(Math.PI * phase) + a/Math.PI * Math.sin(Math.PI * phase));
  }

  function flight(bubble, origin, initial, history, delta) {
    const rect = bubble.getBoundingClientRect();
    const x = (origin?.x || 50) - rect.left - 14;
    const y = Math.max(18, (origin?.y || innerHeight + 15) - rect.top - Math.min(22,rect.height/2));
    const up=initial ? times.firstRise : times.followRise;
    const back=initial ? times.firstReturn : times.followReturn;
    const amount=Math.min(initial ? .019 : .015,(initial ? 6.4 : 5.2)/y);
    // Move up first. The lateral component trails the rise so the arc bows
    // above the straight path, then comes to rest directly over its target.
    const frames=phases(up,back,48,24,(u,returning)=>{
      const offsetY=returning ? residual(1+u,1,amount,2) : residual(u,1,amount,2);
      const progress=returning ? 1 : (1-offsetY)/(1+amount);
      const left=(1-progress)*(1+.48*progress);
      const opacity=returning ? 1 : 1-Math.max(0,1-u/.32)**2;
      return {
        transform:'translate3d('+x*left+'px,'+y*offsetY+'px,0) scale('+(1-.045*left)+')',
        opacity
      };
    });
    bubble.animate(frames,{duration:up+back,easing:'linear',id:'outgoing'});
    if (delta > 0) {
      const slide = [{transform:'translate3d(0,'+delta+'px,0)'},{transform:'translate3d(0,0,0)'}];
      for (const item of history) item.animate(slide,{
        duration:times.history,easing:'cubic-bezier(.18,.76,.26,1)',id:'history'
      });
    }
  }

  // Measure laid-out text, including soft wraps, without probing every character.
  // A Range can report several fragments on one line for bidi text or rich spans.
  function linesOf(part) {
    const lines = [], range = document.createRange();
    function add(node,start,end,box) {
      if (!box || !box.height) return;
      const middle = (box.top+box.bottom)/2;
      let line = lines.at(-1);
      if (!line || middle > line.middle + Math.max(5,box.height*.57)) {
        line = {middle,fragments:[]};
        lines.push(line);
      }
      line.bottom=Math.max(line.bottom??-Infinity,box.bottom);
      line.fragments.push({node,start,end});
    }
    function text(node) {
      const len = node.length;
      if (!len || !node.data.trim()) return;
      range.selectNodeContents(node);
      const rects = [...range.getClientRects()].filter(r => r.height && r.width);
      if (!rects.length) return;
      let start = 0, first = rects[0];
      for (const rect of rects) {
        if (rect.top < first.bottom - 1) continue;
        const split = (rect.top+first.bottom)/2;
        let lo = start, hi = len;
        while (lo < hi) {
          const mid = (lo+hi) >>> 1;
          range.setStart(node,mid);
          range.setEnd(node,mid+1);
          const box = range.getBoundingClientRect();
          if ((box.top+box.bottom)/2 < split) lo = mid+1;
          else hi = mid;
        }
        if (lo > start && lo < len) {
          add(node,start,lo,first);
          start = lo;
          first = rect;
        }
      }
      add(node,start,len,first);
    }
    function walk(node) {
      if (node.nodeType === Node.TEXT_NODE) text(node);
      else if (node.nodeType === Node.ELEMENT_NODE) {
        if (node.matches('.katex,.katex-display,pre,hr,.table')) {
          add(node,0,0,node.getBoundingClientRect());
        } else node.childNodes.forEach(walk);
      }
    }
    walk(part);
    return lines;
  }

  // Sample the peak exactly even if one of the clocks is much shorter.
  function phases(up,back,n,m,frame) {
    const frames=[];
    for(let i=0;i<=n+m;i++){
      const returning=i>n;
      const u=returning ? (i-n)/m : i/n;
      const offset=returning ? (up+back*u)/(up+back) : up*u/(up+back);
      frames.push({...frame(u,returning),offset});
    }
    return frames;
  }

  let cachedRise;
  function riseFrames() {
    const up=times.lineRise, back=times.lineReturn;
    if (cachedRise?.up===up && cachedRise.back===back) return cachedRise;
    function make(inline) {
      return phases(up,back,20,14,(u,returning)=>{
        const y=13.5*residual(returning ? 1+u : u,1,.108,2);
        // The fade and the left-to-right stagger have no dependence on the
        // return speed. A long return never leaves a line half transparent.
        const opacity=returning ? 1 : (1-(1+5*u)*Math.exp(-5*u))/(1-6*Math.exp(-5));
        return {opacity,...(inline ? {top:y+'px'} : {transform:'translate3d(0,'+y+'px,0)'})};
      });
    }
    cachedRise={up,back,rise:make(false),inlineRise:make(true)};
    return cachedRise;
  }
  const fade = [{opacity:0},{opacity:1}];

  function play(target, start, frames, duration, id, delay=0) {
    const a = target.animate(frames,{duration,delay,fill:'backwards',easing:'linear',id});
    a.startTime = start;
    return a;
  }

  // Keep words, emoji and combining sequences intact. Split only temporary
  // inline runs, without per-character layout reads or a timer per character.
  const words = typeof Intl.Segmenter==='function' ? new Intl.Segmenter(undefined,{granularity:'word'}) : null;
  function runs(line, limit) {
    const units=[];
    const budget=line.fragments.reduce((n,f)=>n+Math.max(1,f.end-f.start),0);
    const size=Math.max(1,Math.ceil(budget/limit));
    for (const f of line.fragments) {
      if (!words || f.node.nodeType!==Node.TEXT_NODE || f.end-f.start<=size ||
          f.node.parentElement.closest('code,pre') || budget>800) {
        units.push(f);
        continue;
      }
      const value=f.node.data.slice(f.start,f.end);
      let start=f.start;
      for (const word of words.segment(value)) {
        const end=f.start+word.index+word.segment.length;
        if (end-start<size || !word.segment.trim()) continue;
        units.push({node:f.node,start,end});
        start=end;
      }
      if (start<f.end) {
        if (start>f.start && !f.node.data.slice(start,f.end).trim()) units.at(-1).end=f.end;
        else units.push({node:f.node,start,end:f.end});
      }
    }
    return units;
  }

  function reveal(part, start, previous) {
    const atomic = part.matches(':has(> .table),:has(> pre),:has(> hr)');
    const table = part.firstElementChild?.classList.contains('table');
    const {rise,inlineRise}=riseFrames();
    const duration = table ? times.tableDuration : times.lineRise+times.lineReturn;
    const lines = atomic ? [] : linesOf(part);
    const time = now();
    const starts = [];
    for (let n=0; n<Math.max(1,lines.length); ++n) {
      const old = previous?.[n];
      starts.push(old ?? Math.max(start, (starts[n-1] ?? -Infinity) + times.lineGap));
    }
    part.lineStarts = starts;
    // Measure once before inserting animated spans. The scroll target only
    // includes lines that have begun appearing, not the whole future answer.
    if (lines.length>1 && starts.at(-1)>time) {
      const last=lines.at(-1).bottom;
      part.revealTail=lines.map(line=>Math.max(0,last-line.bottom));
    }
    // Paragraph pause is extra silence on the normal line cadence.
    // Never block the next paragraph on the spring's settling tail.
    part.nextAt = starts.at(-1) + (atomic ? duration : times.lineGap);
    if (!lines.length) {
      if (starts[0]+duration>time) play(part,starts[0],table ? fade : rise,duration,table?'table':'line-0');
      return;
    }

    // Inline positioning preserves shaping, selectable text and live links. Reverse
    // traversal keeps each remaining text range valid as the tail is split off.
    for (let i=lines.length-1; i>=0; --i) {
      if (starts[i]+duration+times.lineRise*.18<=time) continue;
      // A short phase difference across a visual line is enough to be seen.
      // Bound active spans for pasted long replies and preserve existing layout.
      const units=runs(lines[i],Math.max(1,Math.min(24,Math.floor(180/lines.length))));
      const phase=times.lineRise*Math.min(.18,.016*(units.length-1))/Math.max(1,units.length-1);
      for (let j=units.length-1; j>=0; --j) {
        const {node,start,end}=units[j];
        let target=node;
        if (node.nodeType===Node.TEXT_NODE) {
          if (end<node.length) node.splitText(end);
          const tail = start ? node.splitText(start) : node;
          target = document.createElement('span');
          target.className = 'lineRun';
          tail.replaceWith(target);
          target.append(tail);
        }
        const inline=target.classList.contains('lineRun') || target.classList.contains('katex');
        const animation=play(target,starts[i],inline ? inlineRise : rise,duration,'line-'+i,j*phase);
        if (target.classList.contains('lineRun')) {
          animation.onfinish=()=>{ if (target.isConnected) target.replaceWith(...target.childNodes); };
        }
      }
    }
  }

  // Delayed blocks occupy no space until they start, otherwise auto-scroll
  // would advance through invisible paragraphs on a long answer.
  function drain(article, layout) {
    if (!article.isConnected || article.timer) return;
    for (const part of article.children) {
      if (!part.pending) continue;
      // Reserve an absolute start time. Timer jitter must never add a frame
      // to the gap between every pair of paragraphs.
      const earliest = (part.previousElementSibling?.nextAt ?? -Infinity) + times.paragraphGap;
      const due = Math.max(earliest, part.arrival);
      const wait = due - performance.now();
      if (wait > 36) {
        article.timer=setTimeout(()=>{
          article.timer=0;
          if (!article.isConnected) return;
          drain(article,layout);
          layout(true);
        },wait-32);
        return;
      }
      part.hidden=false;
      part.pending=false;
      reveal(part,due,part.lineStarts);
    }
  }

  return {flight,drain,configure,times};
})();
