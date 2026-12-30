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
    const inline = (parent, text, bold = true) => {
      // Keep code inside emphasis legible. File references are selectable
      // labels with the full target on hover, never navigable links.
      const pattern = /\x60([^\x60\n]+)\x60|\*\*([^*\n]+)\*\*|\[([^\]\n]+)\]\((file:\/\/[^)\n]+)\)/g;
      let cursor = 0;
      for (const m of text.matchAll(pattern)) {
        parent.append(text.slice(cursor,m.index));
        if (m[1]) make(parent,'code',m[1]);
        else if (m[2] && bold) inline(make(parent,'strong'),m[2],false);
        else if (m[3]) {
          const file = make(parent,'code',m[3]);
          file.title = m[4];
          file.setAttribute('data-lf-select','');
        } else parent.append(m[0]);
        cursor = m.index + m[0].length;
      }
      parent.append(text.slice(cursor));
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
        '.lf-thread details[open]>summary::after{content:"−"}',
        '.lf-thread summary span{color:var(--accent);font:600 12px ui-monospace,Menlo}',
        '.lf-thread details:not([open])>summary b{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;opacity:.75}',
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
        '.lf-thread .lf-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px;margin:12px 0}',
        '@media(max-width:570px){.lf-thread .lf-grid{grid-template-columns:minmax(0,1fr)}}',
        '.lf-thread .lf-tile{display:flex;flex-direction:column;min-width:0;border:1px solid var(--line);border-radius:13px;background:var(--wash);padding:13px 15px 10px}',
        '.lf-thread .lf-tile:has(details[open]){border-color:var(--tone)}',
        '.lf-thread .lf-step{padding:0;border:0}',
        '.lf-thread .lf-step>summary{display:block;padding:0;border-radius:6px;line-height:1.5;font-size:15px;font-weight:600}',
        '.lf-thread .lf-step>summary::after{display:none}',
        '.lf-thread .lf-step>summary>small{color:var(--tone);display:flex;align-items:center;gap:6px;margin-bottom:7px;font:600 12px Menlo}',
        '.lf-thread .lf-step>summary>small::before{content:"";width:15px;height:3px;border-radius:2px;background:currentColor}',
        '.lf-thread .lf-step>summary>small::after{content:"展开 ＋";margin-left:auto;font:500 12px -apple-system,PingFang SC}',
        '.lf-thread .lf-step[open]>summary>small::after{content:"收起 −"}',
        '.lf-thread .lf-step>summary>em{font:13px/1.6 -apple-system,PingFang SC;opacity:.78;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;margin-top:6px}',
        '.lf-thread .lf-step[open]>summary>em{display:none}',
        '.lf-thread .lf-detail{font-size:14px;padding-top:9px}',
        '.lf-thread .lf-tile>span[data-lf-ask]{align-self:flex-start;margin-top:auto;border:0;background:none;padding:10px 0 0;font-size:12px;color:var(--tone)}',
        '.lf-thread .lf-tile>span[data-lf-ask]:hover{text-decoration:underline}',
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
    // Numbered proposals with explanatory bullets are a group. Standalone
    // steps, fenced code, tables and surrounding paragraphs stay in order.
    const proposal = /^(\d{1,3})[.)、]\s+(.{1,140})$/;
    const plansAt = start => {
      let i = start;
      const entries = [];
      while (i < lines.length) {
        const m = proposal.exec(lines[i]);
        if (!m) break;
        const parts = [];
        for (i++; i<lines.length; i++) {
          const line = lines[i];
          if (!line.trim()) continue;
          if (/^\s*(?:\x60{3}|#|\|)/.test(line)) break;
          if (!/^(?:\s+|[-*•]\s+)/.test(line)) break;
          parts.push(line.trim().replace(/^[-*•]\s+/, ''));
        }
        entries.push({num:m[1],title:m[2],parts});
      }
      if (entries.length < 2 || !entries.every(entry=>entry.parts.length)) return start;
      const grid = make(body,'section');
      grid.className = 'lf-grid';
      const colors = dark ? ['#91c3ff','#7ce5cd','#d0b7ff','#f7cf94'] : ['#205d9e','#006b60','#65449e','#925115'];
      globalThis.__lfTopics ??= new WeakMap();
      for (const [idx,entry] of entries.entries()) {
        const tile = make(grid,'section');
        tile.className = 'lf-tile';
        tile.style.setProperty('--tone',colors[idx%colors.length]);
        const fold = make(tile,'details');
        fold.className = 'lf-step';
        const label = make(fold,'summary');
        make(label,'small',entry.num.padStart(2,'0'));
        const title = make(label,'div');
        inline(title,entry.title);
        const detail = make(fold,'section');
        detail.className = 'lf-detail';
        for (const part of entry.parts) inline(make(detail,'p'),part);
        make(label,'em',detail.firstChild.textContent);
        const ask = make(tile,'span','追问此项');
        ask.setAttribute('data-lf-ask','');
        globalThis.__lfTopics.set(ask,title);
      }
      return i;
    };
    let list = null;
    for (let i=0; i<lines.length; i++) {
      const line = lines[i];
      if (!list && proposal.test(line)) {
        const next = plansAt(i);
        if (next>i) { i=next-1; continue; }
      }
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
