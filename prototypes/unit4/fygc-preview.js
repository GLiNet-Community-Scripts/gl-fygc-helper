// SPDX-License-Identifier: GPL-3.0-or-later
// MT3000 UI trial only. State lives in this tab. No RPC, storage or external assets.
(() => {
  'use strict';
  const id = 'fygc-trial';
  if (document.getElementById(id)) return;

  const host = document.createElement('div');
  host.id = id;
  const root = host.attachShadow({mode: 'open'});
  const style = document.createElement('style');
  style.textContent = `
    :host { color-scheme:light; }
    * { box-sizing:border-box }
    dialog { --ink:#112f42; --muted:#516979; --edge:#dce6eb; --surface:white;
      --soft:#f2f7f9; --accent:#006c67; --tint:#def6ee; --red:#ae2c37;
      font:14px/1.5 system-ui,sans-serif; color:var(--ink); background:var(--surface);
      padding:0; width:min(510px,calc(100vw - 24px)); max-height:calc(100dvh - 24px);
      border:1px solid var(--edge); border-radius:16px; box-shadow:0 20px 65px #00273a36;
      overscroll-behavior:contain; text-align:left; }
    dialog::backdrop { background:#001b2b66 }
    dialog.quick { position:fixed; inset:auto; margin:0; width:min(340px,calc(100vw - 24px)) }
    .quick::backdrop { background:#001b2b18 }
    header,footer,.row { display:flex; align-items:center; gap:12px }
    header { border-bottom:1px solid var(--edge); padding:14px 22px }
    header strong { font-size:15px; flex:1 }
    main { padding:22px }
    footer { padding:15px 22px; gap:8px; justify-content:flex-end; flex-wrap:wrap;
      background:var(--soft); border-top:1px solid var(--edge) }
    h2 { font-size:21px; font-weight:650; letter-spacing:-.4px; line-height:1.3; margin:0 }
    p { color:var(--muted); margin:8px 0 0 }
    small { font-size:12px; color:var(--muted) }
    .badge { font-size:11px; text-transform:uppercase; font-weight:700; letter-spacing:1px;
      border:1px solid var(--edge); padding:3px 8px; border-radius:6px; color:var(--muted) }
    .glyph { display:grid; place-items:center; width:46px; height:46px; flex:none;
      background:var(--tint); color:var(--accent); border-radius:14px }
    button { cursor:pointer; border:1px solid var(--edge); border-radius:8px;
      padding:10px 14px; font:600 13px/1.4 system-ui,sans-serif;
      color:var(--ink); background:var(--surface); min-height:40px }
    button:hover { filter:brightness(.94); text-decoration:underline }
    button:focus-visible { outline:3px solid #268fda; outline-offset:2px }
    .close { font:24px/1 system-ui,sans-serif; padding:0; width:36px; min-height:36px;
      background:transparent; border:0; color:var(--muted) }
    .primary { background:#007871; color:white; border-color:transparent }
    .danger { background:#b42535; color:white; border-color:transparent }
    .delete { color:var(--red); background:none; border-color:transparent; margin-right:auto }
    ul { list-style:none; padding:0; margin:18px 0 0; border-block:1px solid var(--edge) }
    li { display:flex; align-items:center; justify-content:space-between; gap:8px;
      font-size:13px; padding:10px 0 }
    li+li { border-top:1px solid var(--edge) }
    li span { color:var(--accent); font-weight:600; font-size:12px }
    .note { font-size:12px; margin-top:16px }
    @media(max-width:460px) {
      header,footer,main { padding:15px }
      footer button { width:100% }
      .delete { order:1 }
      h2 { font-size:18px }
    }
    @media(prefers-color-scheme:dark) {
      dialog { --ink:#eef7f9; --muted:#b5c9d2; --edge:#385160; --surface:#122c3a;
        --soft:#0c2431; --accent:#82e6d3; --tint:#174945; --red:#ff9eaa }
    }`;
  const panel = document.createElement('dialog');
  panel.setAttribute('aria-labelledby', 'title');
  root.append(style, panel);
  document.body.append(host);

  function element(tag, text, cls) {
    const e = document.createElement(tag);
    if (text) e.textContent = text;
    if (cls) e.className = cls;
    return e;
  }

  function icon(removed) {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('viewBox','0 0 24 24');
    svg.setAttribute('width','23');
    svg.setAttribute('height','23');
    svg.setAttribute('aria-hidden','true');
    const path = document.createElementNS(ns,'path');
    path.setAttribute('d', removed
      ? 'M3 3l18 18M9 5a7 7 0 0 1 10 6 4 4 0 0 1 2 6M6 7a7 7 0 0 0-1 4 4 4 0 0 0 1 8h10'
      : 'M6 19a4 4 0 0 1-1-8 7 7 0 0 1 14 0 4 4 0 0 1-1 8Z');
    for (const [key,value] of Object.entries({fill:'none',stroke:'currentColor',
        'stroke-width':'1.8','stroke-linecap':'round','stroke-linejoin':'round'})) {
      path.setAttribute(key,value);
    }
    svg.append(path);
    return svg;
  }

  function button(label, action, cls) {
    const b = element('button', label, cls);
    b.type = 'button';
    b.addEventListener('click', action);
    return b;
  }

  let removed = true;
  let screen = '';
  const marker = button('', () => show('quick'));
  const menu = button('Cloud Services', () => show('manage'));
  const menuIcon = element('span');
  menuIcon.style.cssText = 'display:flex;width:18px;align-items:center';
  menu.prepend(menuIcon);
  for (const b of [marker,menu]) b.setAttribute('aria-haspopup','dialog');
  marker.style.cssText = 'display:grid;place-items:center;flex:none;width:36px;height:36px;' +
    'margin-right:8px;background:transparent;color:var(--icon,#176e78);border:0;cursor:pointer';
  menu.style.cssText = 'display:flex;align-items:center;gap:12px;width:100%;min-height:56px;' +
    'padding:10px 20px;background:transparent;color:var(--text-menu,#d7e7ed);' +
    'border:0;cursor:pointer;text-transform:uppercase;font-family:inherit;font-size:14px;font-weight:400';
  const entry = element('li');
  entry.setAttribute('role','none');
  entry.style.cssText = 'padding:0;list-style:none';
  entry.append(menu);
  marker.style.borderRight = '1px solid currentColor';
  marker.style.height = '18px';
  marker.style.padding = '0 16px 0 0';
  marker.style.marginRight = '16px';
  for (const b of [marker,menu]) {
    b.onmouseenter = () => { b.style.backgroundColor = 'rgba(31,171,165,.16)'; };
    b.onmouseleave = () => { b.style.backgroundColor = 'transparent'; };
  }
  function refresh() {
    menuIcon.replaceChildren(icon(removed));
    const cloud = icon(removed);
    cloud.setAttribute('height','18');
    cloud.setAttribute('width','18');
    marker.replaceChildren(cloud);
    marker.title = 'Cloud Services · GoodCloud ' + (removed ? 'removed' : 'restored') + ' · FYGC preview';
    marker.setAttribute('aria-label',marker.title);
  }
  refresh();

  function position() {
    if (!panel.open || screen !== 'quick') return;
    const box = marker.getBoundingClientRect();
    panel.style.left = Math.max(12,Math.min(box.right,innerWidth-12)-panel.offsetWidth)+'px';
    panel.style.top = Math.max(12,Math.min(box.bottom+9,innerHeight-panel.offsetHeight-12))+'px';
  }
  function show(next) {
    screen = next;
    panel.classList.toggle('quick',next === 'quick');
    panel.removeAttribute('style');
    const head = element('header');
    const close = button('×', () => panel.close(), 'close');
    close.setAttribute('aria-label','Close');
    head.append(element('strong','FYGC Helper'),element('span','Preview','badge'),close);
    const body = element('main');
    const footer = element('footer');
    const title = element('h2');
    title.id = 'title';
    const row = element('div','','row');
    const glyph = element('div','','glyph');
    glyph.append(icon(removed));
    row.append(glyph,title);
    body.append(row);
    const back = () => show('manage');
    if (next === 'manage' || next === 'quick') {
      title.textContent = removed ? 'GoodCloud removed' : 'GoodCloud restored';
      body.append(element('p', removed
        ? 'FYGC removed cloud management from this router. You can restore it from the local firmware.'
        : 'The firmware files are back. Restoring them does not turn on cloud services.'));
      if (next === 'quick') {
        footer.append(button('Manage GoodCloud',back,'primary'));
      } else {
        const list = element('ul');
        for (const name of ['GoodCloud & remote terminal','Site-to-Site','GoodPAS / AstroWarp']) {
          const li = element('li',name);
          li.append(element('span',removed ? 'Removed' : 'Restored'));
          list.append(li);
        }
        body.append(list,element('p','Dynamic DNS stays unchanged.'));
        footer.append(button('Delete plugin',() => show('delete'),'delete'));
        footer.append(button(removed ? 'Restore GoodCloud' : 'Remove GoodCloud',
          () => show(removed ? 'restore' : 'remove'),'primary'));
      }
    } else {
      const [heading,detail,label] = {
        restore:['Restore GoodCloud?', 'Put the files and saved settings back. You will still need to enable any services you want to use.', 'Preview restore'],
        remove:['Remove GoodCloud?', 'Remote management, terminal access, Site-to-Site and GoodPAS will be unavailable. Anyone using those connections could lose access.', 'Preview removal'],
        delete:['Delete FYGC Helper?', removed
          ? 'GoodCloud stays removed on this firmware. Deleting FYGC removes these controls and ends automatic removal. A firmware upgrade or reinstall can bring GoodCloud back, even with Keep Settings enabled. To restore it now, cancel and choose Restore GoodCloud first. After deletion, you lose the Restore button until you reinstall FYGC.'
          : 'GoodCloud stays installed. Deleting FYGC removes these controls and leaves your cloud service settings unchanged.', 'Preview deletion'],
        deleted:['Plugin deletion preview', 'The FYGC menu entry and top-bar icon would disappear. ' +
          (removed ? 'GoodCloud would remain removed on this firmware.' : 'GoodCloud would remain installed.'), 'Return to preview']
      }[next];
      title.textContent = heading;
      body.append(element('p',detail));
      if (next !== 'deleted') footer.append(button('Cancel',back));
      footer.append(button(label, () => {
        if (next === 'delete') return show('deleted');
        if (next === 'remove' || next === 'restore') removed = next === 'remove';
        refresh();
        back();
      },next === 'delete' ? 'danger' : 'primary'));
    }
    body.append(element('p','Simulation only. No router settings will change.','note'));
    panel.replaceChildren(head,body,footer);
    if (!panel.open) panel.showModal();
    position();
    close.focus({preventScroll:true});
  }

  panel.addEventListener('click', e => {
    if (e.target !== panel) return;
    const b = panel.getBoundingClientRect();
    if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom)
      panel.close();
  });
  window.addEventListener('resize',position);
  function mount() {
    const home = document.querySelector('#app .home-wrapper');
    const header = home?.querySelector('.header-container .hd-wrapper .hd-right');
    const nav = home?.querySelector('.menu-container .aside-wrapper > .el-menu');
    if (!nav || !header) {
      panel.close();
      marker.remove();
      entry.remove();
      removed = true;
      refresh();
      return;
    }
    if (marker.parentNode !== header) header.prepend(marker);
    const items = [...nav.children].filter(item => item !== entry);
    const vpn = items.find(item => item.querySelector('.icon-vpn') ||
      (item.querySelector('.menu-title') || item).textContent.trim().toUpperCase() === 'VPN');
    const clients = items.find(item => item.textContent.trim().toUpperCase() === 'CLIENTS');
    const anchor = vpn || (clients ? items[items.indexOf(clients)+1] : null) || null;
    if (entry.parentNode !== nav || entry.nextElementSibling !== anchor) {
      const ref = nav.querySelector('.el-submenu__title, .el-menu-item');
      if (ref) {
        const css = getComputedStyle(ref);
        for (const key of ['fontFamily','fontSize','fontWeight','letterSpacing']) {
          menu.style[key] = css[key];
        }

      }
      nav.insertBefore(entry,anchor);
    }
  }
  // The router can replace the whole app element during startup or logout.
  new MutationObserver(mount).observe(document.body,{childList:true,subtree:true});
  mount();
})();
