// Executed in WebKit's isolated client world. The only inputs are typed
// callAsyncJavaScript arguments. Model text is always inserted as text nodes.
enum TurnLayout {
    static let append = #"""
    const make = (parent, tag, text) => {
      const el = document.createElement(tag);
      if (text !== undefined) el.textContent = text;
      parent.append(el);
      return el;
    };
    const inline = (parent, text) => {
      const pattern = /(\x60[^\x60\n]+\x60|\*\*[^*\n]+\*\*)/g;
      for (const part of text.split(pattern)) {
        if (part.length > 2 && part.startsWith('\x60') && part.endsWith('\x60'))
          make(parent,'code',part.slice(1,-1));
        else if (part.length > 4 && part.startsWith('**') && part.endsWith('**'))
          make(parent,'strong',part.slice(2,-2));
        else parent.append(part);
      }
    };
    let thread = globalThis.__lfThread;
    if (!(thread instanceof HTMLElement) || thread.parentNode !== document.body) {
      const style = make(document.head,'style');
      style.textContent = [
        '.lf-thread{font:15px/1.65 -apple-system,PingFang SC,sans-serif;overflow-wrap:anywhere}',
        '.lf-thread details{border-top:1px solid var(--line);padding:0 clamp(14px,3.5vw,28px)}',
        '.lf-thread summary{display:flex;align-items:baseline;gap:10px;padding:12px 0;font-size:14px;list-style:none}',
        '.lf-thread summary::-webkit-details-marker{display:none}',
        '.lf-thread summary::after{content:"＋";margin-left:auto;color:var(--accent)}',
        '.lf-thread details[open] summary::after{content:"−"}',
        '.lf-thread summary span{color:var(--accent);font:600 12px ui-monospace,Menlo}',
        '.lf-thread details:not([open]) summary b{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;opacity:.75}',
        '.lf-thread article{padding:0 0 16px}',
        '.lf-thread p,.lf-thread h3{margin:0 0 6px}',
        '.lf-thread h3{font-size:17px;line-height:1.45;margin-top:10px}',
        '.lf-thread ul,.lf-thread ol{padding-left:23px;margin:6px 0 10px}',
        '.lf-thread li{padding:2px 0 2px 3px}',
        '.lf-thread li::marker{font-weight:600;color:var(--accent)}',
        '.lf-thread pre,.lf-thread code{background:var(--wash);font:13px/1.6 ui-monospace,Menlo,monospace;border-radius:5px;padding:2px 4px}',
        '.lf-thread pre{padding:12px;overflow:auto;max-height:250px;white-space:pre;margin:8px 0}',
        '.lf-thread article>div{overflow:auto;margin:8px 0;border-radius:9px;border:1px solid var(--line)}',
        '.lf-thread table{width:100%;border-collapse:collapse;font-size:14px;font-variant-numeric:tabular-nums}',
        '.lf-thread td,.lf-thread th{text-align:left;padding:7px 11px;min-width:70px;max-width:34em}',
        '.lf-thread th{background:var(--wash);font-size:12px}',
        '.lf-thread td{border-top:1px solid var(--line)}',
        '.lf-thread td i{display:block;height:3px;background:var(--accent);border-radius:3px;margin-top:4px}'
      ].join('\n');
      thread = make(document.body,'section');
      thread.className = 'lf-thread';
      thread.style.background = 'rgb('+rgb.join(',')+')';
      thread.style.color = dark ? '#eef5fa' : '#172431';
      thread.style.setProperty('--accent',dark ? '#78dfcf' : '#006b60');
      thread.style.setProperty('--line',dark ? '#ffffff24' : '#12263829');
      thread.style.setProperty('--wash',dark ? '#ffffff10' : '#1226380c');
      globalThis.__lfThread = thread;
    }
    const block = document.createElement('details');
    const prompt = make(block,'summary');
    make(prompt,'span',String(thread.childElementCount+1).padStart(2,'0'));
    make(prompt,'b',question);
    const body = make(block,'article');
    const lines = answer.replace(/\r\n?/g,'\n').split('\n');
    const cells = line => {
      if (!line || !line.includes('|') || line.includes('\\|')) return [];
      return line.trim().replace(/^\||\x7c$/g,'').split('|').map(v=>v.trim());
    };
    const drawTable = (headers, rows) => {
      const table = make(make(body,'div'),'table');
      const header = make(make(table,'thead'),'tr');
      headers.forEach(h=>inline(make(header,'th'),h));
      const content = make(table,'tbody');
      for (const row of rows) {
        const tr = make(content,'tr');
        for (const cell of row) inline(make(tr,'td'),cell);
      }
      // A zero-based scale only for unambiguous quantities in the same unit.
      if (rows.length < 2) return;
      for (let col=1; col<headers.length; col++) {
        const values = rows.map(row=>/^(\d+(?:\.\d+)?)\s*(%|ms|s|秒|分钟|小时|MB|GB|次|个)$/.exec(row[col]));
        if (!values.every(v=>v && v[2]===values[0][2] && Number.isFinite(+v[1]))) continue;
        const max = Math.max(...values.map(v=>+v[1]));
        const scale = values[0][2]==='%' ? 100 : max;
        if (!max || max > scale) continue;
        values.forEach((v,i)=>{
          const bar = make(content.rows[i].cells[col],'i');
          bar.style.width = (+v[1]/scale*100)+'%';
          bar.setAttribute('aria-hidden','true');
        });
      }
    };
    let list = null;
    for (let i=0; i<lines.length; i++) {
      const line = lines[i];
      const item = /^(\d+[.)、]|[-*•])\s+(.+)$/.exec(line);
      if (item) {
        const tag = /^\d/.test(item[1]) ? 'ol' : 'ul';
        if (!list || list.localName!==tag) list = make(body,tag);
        const li = make(list,'li');
        if (tag==='ol') li.value = parseInt(item[1],10);
        inline(li,item[2]);
        continue;
      }
      list = null;
      if (!line.trim()) continue;
      if (/^\s*\x60{3}/.test(line)) {
        const start = ++i;
        while (i<lines.length && !/^\s*\x60{3}\s*$/.test(lines[i])) i++;
        make(body,'pre',lines.slice(i===lines.length ? start-1 : start,i).join('\n'));
        continue;
      }
      const header = cells(line), rule = cells(lines[i+1]);
      if (header.length>1 && header.length<=12 && rule.length===header.length &&
          rule.every(cell=>/^:?-{3,}:?$/.test(cell))) {
        const rows = [];
        for (let j=i+2;j<lines.length;j++) {
          const row = cells(lines[j]);
          if (row.length!==header.length) break;
          rows.push(row);
        }
        if (rows.length) {
          drawTable(header,rows);
          i += rows.length+1;
          continue;
        }
      }
      const heading = /^#{1,4}\s+(.+)$/.exec(line);
      const text = make(body,heading ? 'h3' : 'p');
      text.style.whiteSpace = 'pre-wrap';
      inline(text,heading ? heading[1] : line);
    }
    // Optional art arrives as a validated tree. Rebuild it in a clipped,
    // isolated region. Never execute answer markup or alter the original page.
    if (visual.length) {
      const panel = document.createElement('section');
      panel.style.cssText = 'contain:content;isolation:isolate;overflow:auto;max-height:70vh;border-radius:12px;margin-top:10px';
      const mount = (parent, node, svg) => {
        if (typeof node==='string') { parent.append(node); return; }
        const [tag,attrs,children] = node;
        svg = svg || tag==='svg';
        const el = svg ? document.createElementNS('http://www.w3.org/2000/svg',tag) : document.createElement(tag);
        for (const [key,value] of Object.entries(attrs)) {
          if (key==='style') {
            el.style.cssText = value;
            el.style.removeProperty('position');
          } else el.setAttribute(key,value);
        }
        if (tag==='svg') el.style.maxWidth='100%';
        for (const child of children) mount(el,child,svg);
        parent.append(el);
      };
      try {
        mount(panel,visual,false);
        body.append(panel);
      } catch (_) { /* Keep the independently readable answer. */ }
    }
    // Keep manually reopened history intact. Fold only the last automatic turn.
    const previous = thread.lastElementChild;
    if (previous && !previous.hasAttribute('data-revisited') && !previous.contains(getSelection().anchorNode))
      previous.open = false;
    prompt.addEventListener('click',()=>block.setAttribute('data-revisited',''));
    block.open = true;
    thread.append(block);
    block.scrollIntoView({block:'start'});
    if (!matchMedia('(prefers-reduced-motion: reduce)').matches)
      body.animate([{opacity:.5,transform:'translateY(3px)'},{}],{duration:160});
    return document.body.scrollHeight;
    """#
}
