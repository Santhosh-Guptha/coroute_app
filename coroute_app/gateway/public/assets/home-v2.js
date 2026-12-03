/* CoRoute home v2: hero parallax, scroll reveals, the "how it works" scroll story with its pinned 3D phone and the safety story
   screen sequences. No inline script (MARKETING_CSP). Everything degrades: without JS the HTML shows each block's
   finished state; with prefers-reduced-motion nothing moves on its own and steps follow scroll only. */
(function () {
  'use strict';
  var doc = document, root = doc.documentElement, win = window;
  if (!doc.querySelector('.v2')) return;
  var reduce = win.matchMedia && win.matchMedia('(prefers-reduced-motion: reduce)').matches;
  root.classList.add('v2-js');

  /* ---- scroll reveals ---- */
  var revealEls = doc.querySelectorAll('.v2-rise, .v2-tilt-l, .v2-tilt-r, .v2-flip');
  if ('IntersectionObserver' in win && !reduce) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('is-in'); io.unobserve(e.target); } });
    }, { rootMargin: '0px 0px -12% 0px', threshold: 0.12 });
    revealEls.forEach(function (el) { io.observe(el); });
  } else {
    revealEls.forEach(function (el) { el.classList.add('is-in'); });
  }

  /* ---- hero parallax (CSS reads --sy) ---- */
  var hero = doc.querySelector('.v2-hero');
  var ticking = false;
  function onScrollFrame() {
    ticking = false;
    if (hero && !reduce) {
      var y = Math.max(0, Math.min(900, win.scrollY || win.pageYOffset || 0));
      hero.style.setProperty('--sy', String(Math.round(y)));
    }
    howFromScroll();
  }
  win.addEventListener('scroll', function () { if (!ticking) { ticking = true; win.requestAnimationFrame(onScrollFrame); } }, { passive: true });

  /* ---- how it works: 7 steps ---- */
  var how = doc.querySelector('.v2-how');
  var step = -1, joinTimer = null, clearTimer = null;
  var texts = how ? how.querySelectorAll('.v2-how__text') : [];
  var screens = how ? how.querySelectorAll('.v2-scr') : [];
  var dots = how ? how.querySelectorAll('.v2-how__dot') : [];
  var roster = how ? how.querySelectorAll('.v2-roster span') : [];
  var countEl = how ? how.querySelector('[data-v2-count]') : null;
  var clearCard = how ? how.querySelector('.v2-card--green') : null;

  function setJoined(n) {
    var total = Math.min(8, n + 1);
    if (countEl) countEl.textContent = total + ' of 8';
    for (var i = 0; i < roster.length; i++) roster[i].classList.toggle('is-in', i < total);
  }
  function mark(list, s) {
    for (var i = 0; i < list.length; i++) {
      list[i].classList.toggle('is-active', i === s);
      list[i].classList.toggle('is-past', i < s);
    }
  }
  function go(s) {
    if (!how || s === step) return;
    step = s;
    how.setAttribute('data-step', String(s));
    mark(texts, s); mark(screens, s);
    for (var i = 0; i < dots.length; i++) { if (i === s) dots[i].setAttribute('aria-current', 'step'); else dots[i].removeAttribute('aria-current'); }
    clearInterval(joinTimer); clearTimeout(clearTimer);
    if (clearCard) clearCard.classList.remove('is-in');
    if (s < 3) setJoined(0);
    else if (s > 3) setJoined(7);
    else if (reduce) setJoined(7);
    else { var n = 0; setJoined(0); joinTimer = setInterval(function () { n += 1; setJoined(n); if (n >= 7) clearInterval(joinTimer); }, 300); }
    if (s === 5 && clearCard) { if (reduce) clearCard.classList.add('is-in'); else clearTimer = setTimeout(function () { clearCard.classList.add('is-in'); }, 1600); }
  }
  /* v3.62 scroll story: the chapter nearest the middle of the free part of the screen is the step; --p fills the road. */
  var copy = how ? how.querySelector('.v2-how__copy') : null;
  var visual = how ? how.querySelector('.v2-how__visual') : null;
  var stacked = win.matchMedia ? win.matchMedia('(max-width: 900px)') : { matches: false };
  function howFromScroll() {
    if (!how || !copy || !texts.length) return;
    var vh = win.innerHeight, zoneTop = 64;
    if (stacked.matches && visual) zoneTop = Math.min(vh * 0.6, Math.max(64, visual.getBoundingClientRect().bottom));
    var focus = (zoneTop + vh) / 2, best = 0, bd = Infinity;
    for (var i = 0; i < texts.length; i++) {
      var r = texts[i].getBoundingClientRect(), dist = Math.abs((r.top + r.bottom) / 2 - focus);
      if (dist < bd) { bd = dist; best = i; }
    }
    var cr = copy.getBoundingClientRect();
    how.style.setProperty('--p', Math.min(1, Math.max(0, (focus - cr.top) / (cr.height || 1))).toFixed(3));
    go(best);
  }
  if (how) {
    for (var d = 0; d < dots.length; d++) {
      (function (i) { dots[i].addEventListener('click', function () { if (texts[i] && texts[i].scrollIntoView) texts[i].scrollIntoView({ behavior: reduce ? 'auto' : 'smooth', block: 'center' }); else go(i); }); })(d);
    }
    go(0);
    win.addEventListener('resize', function () { if (!ticking) { ticking = true; win.requestAnimationFrame(onScrollFrame); } }, { passive: true });
  }

  /* ---- safety story: one phone, four real screens, steps highlighted ---- */
  var seqs = doc.querySelectorAll('[data-v2-seq]');
  seqs.forEach(function (box) {
    var imgs = box.querySelectorAll('.v2-seq img');
    var lis = box.querySelectorAll('.v2-steps li');
    var seq = box.querySelector('.v2-seq');
    if (!imgs.length) return;
    if (seq) seq.setAttribute('data-ready', '');
    var k = 0;
    function show(i) { for (var j = 0; j < imgs.length; j++) imgs[j].classList.toggle('is-active', j === i); for (var m = 0; m < lis.length; m++) lis[m].classList.toggle('is-active', m === i); }
    show(0);
    if (reduce) return;
    setInterval(function () { var rr = box.getBoundingClientRect(); if (rr.bottom < 0 || rr.top > win.innerHeight) return; k = (k + 1) % imgs.length; show(k); }, 2800);
  });

  onScrollFrame();
})();
