/* ============================================================================
   fresh-tech.js: all the motion a "fresh tech" page has. Vanilla, no
   dependencies, native scrolling (no smooth-scroll hijack). SPEC.md section 8.
   Bluegrass Digital's turnkey template, unchanged (copied from
   fresh-tech-demo.turnkey-redesign.workers.dev/reference/fresh-tech.js).

     <script src="fresh-tech.js" defer></script>

   Hooks (each skipped when its markup is absent):
     .ft-header                         .is-pinned when scrollY > 0
     [data-mega="id"] + #id.ft-mega     hover-intent mega menu (>= 1200)
     .ft-burger + .ft-sheet             mobile drill-down sheet (< 1200)
       .ft-panel#id, [data-panel="id"], [data-back]
     .ft-animate .reveal (.d-1..d-10)   fade up 120px once (>= 1200, motion OK)
     .ft-stat                           .is-in grows the stat bar
     .ft-marquee > .ft-marquee-track    duplicated so the -50% loop is seamless
     .ft-slider + [data-slider-prev/next="id"]  scroll-snap slider buttons
     [role=tablist].ft-tabs             segmented tabs
     .ft-acc                            accordion rows
     .ft-awards                         active award card (click / drag)
     [data-feature]                     feature carousel (centre slide grows)
   ========================================================================== */
(() => {
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const desk = matchMedia('(min-width: 1200px)');
  const motionOK = matchMedia('(prefers-reduced-motion: no-preference)');

  /* ----------------------------------------------------- header pin ---- */
  const header = $('.ft-header');
  if (header) {
    const pin = () => header.classList.toggle('is-pinned', scrollY > 0);
    addEventListener('scroll', pin, { passive: true }); pin();
  }

  /* ------------------------------------------------------ mega menu ---- */
  // opens on hover intent (pointer slower than .35px/ms, or 150ms dwell),
  // closes 150ms after leaving, and closes on any scroll
  let openMega = null, closeT = 0;
  const setMega = (btn, panel) => {
    if (openMega && openMega.panel !== panel) { openMega.panel.classList.remove('is-open'); openMega.btn.setAttribute('aria-expanded', 'false'); }
    openMega = panel ? { btn, panel } : null;
    if (panel) { panel.classList.add('is-open'); btn.setAttribute('aria-expanded', 'true'); }
    header && header.classList.toggle('is-mega', !!panel);
  };
  const closeMega = () => { if (!openMega) return; openMega.panel.classList.remove('is-open'); openMega.btn.setAttribute('aria-expanded', 'false'); openMega = null; header && header.classList.remove('is-mega'); };
  $$('[data-mega]').forEach(btn => {
    const panel = document.getElementById(btn.dataset.mega); if (!panel) return;
    btn.setAttribute('aria-expanded', 'false'); btn.setAttribute('aria-controls', panel.id);
    let dwell = 0, lx = 0, ly = 0, lt = 0;
    const open = () => { clearTimeout(closeT); setMega(btn, panel); };
    btn.addEventListener('pointerenter', e => { if (!desk.matches) return; clearTimeout(closeT); lx = e.clientX; ly = e.clientY; lt = e.timeStamp; dwell = setTimeout(open, 150); });
    btn.addEventListener('pointermove', e => {
      if (!desk.matches || openMega?.panel === panel) return;
      const dt = e.timeStamp - lt; if (dt <= 0) return;
      const v = Math.hypot(e.clientX - lx, e.clientY - ly) / dt;
      lx = e.clientX; ly = e.clientY; lt = e.timeStamp;
      if (v < 0.35) { clearTimeout(dwell); open(); }
    });
    const leave = () => { clearTimeout(dwell); closeT = setTimeout(closeMega, 150); };
    btn.addEventListener('pointerleave', leave);
    panel.addEventListener('pointerenter', () => clearTimeout(closeT));
    panel.addEventListener('pointerleave', leave);
    btn.addEventListener('click', () => (openMega?.panel === panel ? closeMega() : open()));
    // services layout: the left rows switch the right-hand link group
    $$('[data-group]', panel).forEach(row => row.addEventListener('pointerenter', () => {
      $$('[data-group]', panel).forEach(r => r.classList.toggle('is-active', r === row));
      $$('.ft-mega-links', panel).forEach(g => { g.hidden = g.id !== row.dataset.group; });
    }));
  });
  addEventListener('scroll', closeMega, { passive: true });
  addEventListener('keydown', e => { if (e.key === 'Escape') { closeMega(); closeSheet(); } });

  /* ------------------------------------------------- mobile sheet ------ */
  const burger = $('.ft-burger'), sheet = $('.ft-sheet');
  const closeSheet = () => {
    if (!sheet || !sheet.classList.contains('is-open')) return;
    sheet.classList.remove('is-open'); header && header.classList.remove('is-menu');
    document.body.classList.remove('ft-locked'); burger && burger.setAttribute('aria-expanded', 'false');
    $$('.ft-panel', sheet).forEach(p => p.classList.remove('is-in', 'is-under'));
  };
  if (burger && sheet) {
    burger.setAttribute('aria-expanded', 'false');
    burger.addEventListener('click', () => {
      if (sheet.classList.contains('is-open')) return closeSheet();
      sheet.classList.add('is-open'); header && header.classList.add('is-menu');
      document.body.classList.add('ft-locked'); burger.setAttribute('aria-expanded', 'true');
    });
    const stack = [];
    sheet.addEventListener('click', e => {
      const fwd = e.target.closest('[data-panel]'), back = e.target.closest('[data-back]');
      if (fwd) {
        const next = document.getElementById(fwd.dataset.panel); if (!next) return;
        const cur = fwd.closest('.ft-panel'); cur.classList.add('is-under'); next.classList.add('is-in'); stack.push(cur);
      } else if (back) {
        const cur = back.closest('.ft-panel'), prev = stack.pop();
        cur.classList.remove('is-in'); prev && prev.classList.remove('is-under');
      } else if (e.target.closest('a')) closeSheet();
    });
    desk.addEventListener('change', () => desk.matches && closeSheet());
  }

  /* ---------------------------------------------------------- reveal --- */
  if (desk.matches && motionOK.matches && 'IntersectionObserver' in window) {
    const io = new IntersectionObserver(es => es.forEach(e => {
      if (e.isIntersecting) { e.target.classList.add('is-in'); io.unobserve(e.target); }
    }), { threshold: 0.2 });
    $$('.ft-animate').forEach(s => io.observe(s));
  } else document.documentElement.classList.add('no-reveal');

  /* -------------------------------------------------------- stat bars -- */
  {
    const stats = $$('.ft-stat');
    if (!('IntersectionObserver' in window)) stats.forEach(s => s.classList.add('is-in'));
    else { const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.add('is-in'); io.unobserve(e.target); } }), { threshold: 0.4 }); stats.forEach(s => io.observe(s)); }
  }

  /* --------------------------------------------------------- marquee --- */
  $$('.ft-marquee-track').forEach(t => {
    // the track animates to -50%, so it must hold two identical halves,
    // each at least as wide as the screen
    const kids = [...t.children];
    for (let g = 0; t.scrollWidth < (screen.width || 1920) && g < 10; g++) kids.forEach(k => t.appendChild(k.cloneNode(true)));
    [...t.children].forEach(k => { const c = k.cloneNode(true); c.setAttribute('aria-hidden', 'true'); t.appendChild(c); });
  });

  /* ---------------------------------------------------------- sliders -- */
  $$('.ft-slider[id]').forEach(s => {
    const prev = $(`[data-slider-prev="${s.id}"]`), next = $(`[data-slider-next="${s.id}"]`);
    const step = () => (s.firstElementChild ? s.firstElementChild.getBoundingClientRect().width + 24 : 300);
    const sync = () => { if (prev) prev.disabled = s.scrollLeft <= 2; if (next) next.disabled = s.scrollLeft + s.clientWidth >= s.scrollWidth - 2; };
    prev && prev.addEventListener('click', () => s.scrollBy({ left: -step(), behavior: 'smooth' }));
    next && next.addEventListener('click', () => s.scrollBy({ left: step(), behavior: 'smooth' }));
    s.addEventListener('scroll', sync, { passive: true }); sync();
  });

  /* ------------------------------------------------------------ tabs --- */
  $$('[role="tablist"].ft-tabs').forEach(list => {
    const tabs = $$('[role="tab"]', list);
    const pick = t => tabs.forEach(x => {
      const on = x === t; x.setAttribute('aria-selected', String(on)); x.tabIndex = on ? 0 : -1;
      const p = document.getElementById(x.getAttribute('aria-controls')); if (p) p.hidden = !on;
    });
    tabs.forEach((t, i) => {
      t.addEventListener('click', () => pick(t));
      t.addEventListener('keydown', e => { const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0; if (d) { const n = tabs[(i + d + tabs.length) % tabs.length]; pick(n); n.focus(); } });
    });
  });

  /* ------------------------------------------------------- accordion --- */
  $$('.ft-acc').forEach(row => {
    const btn = $('.ft-acc-btn', row); if (!btn) return;
    btn.setAttribute('aria-expanded', String(row.classList.contains('is-open')));
    btn.addEventListener('click', () => { const open = row.classList.toggle('is-open'); btn.setAttribute('aria-expanded', String(open)); });
  });

  /* ---------------------------------------------------------- awards --- */
  $$('.ft-awards').forEach(strip => {
    const cards = $$('.ft-award', strip);
    const activate = c => cards.forEach(x => x.classList.toggle('is-active', x === c));
    cards.forEach(c => c.addEventListener('click', () => activate(c)));
    let down = false, sx = 0, sl = 0, moved = false;
    strip.addEventListener('pointerdown', e => { if (e.pointerType !== 'mouse') return; down = true; moved = false; sx = e.clientX; sl = strip.scrollLeft; });
    addEventListener('pointermove', e => { if (!down) return; const dx = e.clientX - sx; if (Math.abs(dx) > 4) moved = true; strip.scrollLeft = sl - dx; });
    addEventListener('pointerup', () => { down = false; });
    strip.addEventListener('click', e => { if (moved) { e.stopPropagation(); e.preventDefault(); } }, true);
  });

  /* ------------------------------------------------ feature carousel --- */
  $$('[data-feature]').forEach(root => {
    const track = $('.ft-feature-track', root), slides = $$('.ft-feature-slide', root), vp = $('.ft-feature-viewport', root);
    if (!track || !slides.length) return;
    let i = 0;
    const go = n => {
      i = Math.max(0, Math.min(slides.length - 1, n));
      slides.forEach((s, k) => s.classList.toggle('is-active', k === i));
      const s = slides[i], offset = s.offsetLeft + s.offsetWidth / 2 - vp.clientWidth / 2;
      track.style.transform = `translateX(${-offset}px)`;
      const prev = $('[data-feature-prev]', root), next = $('[data-feature-next]', root);
      if (prev) prev.disabled = i === 0; if (next) next.disabled = i === slides.length - 1;
    };
    $('[data-feature-prev]', root)?.addEventListener('click', () => go(i - 1));
    $('[data-feature-next]', root)?.addEventListener('click', () => go(i + 1));
    slides.forEach((s, k) => s.addEventListener('click', e => { if (k !== i) { e.preventDefault(); go(k); } }));
    addEventListener('resize', () => go(i));
    go(Math.floor(slides.length / 2));
  });
})();
