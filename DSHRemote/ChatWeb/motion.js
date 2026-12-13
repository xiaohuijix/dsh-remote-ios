'use strict';
// All times are on the document animation timeline (ms). No JS frame loop.
window.ChatMotion = (() => {
  // Native sends effective milliseconds. Fallbacks match the original 0.8.1 timing.
  const base=Object.freeze({
    firstFlight:502,followFlight:558,history:360,lineGap:10,paragraphGap:50,
    lineDuration:320,tableDuration:265,shimmer:2100,disclosure:245,status:220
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
    const peak = initial ? 295 : 328;
    // Scale the playback clock only. Preserve the shape and overshoot at every speed.
    const duration = peak * 1.7;
    const playback = initial ? times.firstFlight : times.followFlight;
    const amount = Math.min(.075, Math.max(.012, 8 / y));
    const frames = [];
    // Sample once, then let WebKit compose the motion. Horizontal motion
    // settles before the vertical spring so the bubble curves into its lane.
    for (let i = 0; i <= 72; ++i) {
      const p = i / 72, t = duration * p;
      const yLeft = residual(t,peak,amount,duration);
      const q = t / (initial ? 37 : 43);
      const xLeft = i === 72 ? 0 : (1 + q) * Math.exp(-q);
      const opacity = 1 - Math.pow(Math.max(0, 1 - t / 95), 2);
      frames.push({
        transform: 'translate3d(' + x * xLeft + 'px,' + y * yLeft + 'px,0) scale(' + (1 - .055 * xLeft) + ')',
        opacity, offset:p
      });
    }
    bubble.animate(frames,{duration:playback,easing:'linear',id:'outgoing'});
    if (delta > 0) {
      const slide = [{transform:'translate3d(0,'+delta+'px,0)'},{transform:'translate3d(0,0,0)'}];
      for (const item of history) item.animate(slide,{
        duration:times.history,easing:'cubic-bezier(.2,.02,.19,1)',id:'history'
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

  function riseFrames(inline) {
    return Array.from({length:33},(_,i) => {
      const p = i/32;
      const y = 10 * residual(p,.53,.17,1);
      const alpha = Math.min(1,p/.64);
      return {offset:p,opacity:alpha*alpha*(3-2*alpha),
        ...(inline ? {top:y+'px'} : {transform:'translate3d(0,'+y+'px,0)'})};
    });
  }
  const rise = riseFrames(false), inlineRise = riseFrames(true);
  const fade = [{opacity:0},{opacity:1}];

  function play(target, start, frames, duration, id) {
    const a = target.animate(frames,{duration,fill:'backwards',easing:'linear',id});
    a.startTime = start;
    return a;
  }

  function reveal(part, start, previous) {
    const atomic = part.matches(':has(> .table),:has(> pre),:has(> hr)');
    const table = part.firstElementChild?.classList.contains('table');
    const duration = table ? times.tableDuration : times.lineDuration;
    const lines = atomic ? [] : linesOf(part);
    const time = now();
    const starts = [];
    for (let n=0; n<Math.max(1,lines.length); ++n) {
      const old = previous?.[n];
      starts.push(old ?? Math.max(start, (starts[n-1] ?? -Infinity) + times.lineGap));
    }
    part.lineStarts = starts;
    part.finishAt = starts.at(-1) + duration;
    if (lines.length < 2) {
      if (starts[0]+duration>time) play(part,starts[0],table ? fade : rise,duration,table?'table':'line-0');
      return;
    }

    // Inline positioning preserves shaping, selectable text and live links. Reverse
    // traversal keeps each remaining text range valid as the tail is split off.
    for (let i=lines.length-1; i>=0; --i) {
      if (starts[i]+duration<=time) continue;
      for (const {node,start,end} of lines[i].fragments.slice().reverse()) {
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
        const animation=play(target,starts[i],inline ? inlineRise : rise,duration,'line-'+i);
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
      const earliest = (part.previousElementSibling?.finishAt ?? -Infinity) + times.paragraphGap;
      const due = Math.max(earliest, part.arrival);
      const wait = due - performance.now();
      if (wait > 36) {
        article.timer=setTimeout(()=>{
          article.timer=0;
          if (!article.isConnected) return;
          drain(article,layout);
          layout();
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
