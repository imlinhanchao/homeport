/* ==========================================================================
   母港 Homeport — 交互与动效
   渐进增强：无 JS 时内容完整可读；所有动效尊重 prefers-reduced-motion。
   ========================================================================== */
(function () {
  'use strict';

  var reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var $ = function (sel, ctx) { return (ctx || document).querySelector(sel); };
  var $$ = function (sel, ctx) { return Array.prototype.slice.call((ctx || document).querySelectorAll(sel)); };

  /* ---------- 主题 ---------- */
  var root = document.documentElement;
  var metaTheme = document.querySelector('meta[name="theme-color"]');
  var themeButtons = $$('[data-theme-toggle]');
  var themeLabels = $$('[data-theme-label]');

  function syncThemeUI() {
    var dark = root.dataset.theme === 'dark';
    themeButtons.forEach(function (btn) {
      btn.setAttribute('aria-pressed', dark ? 'true' : 'false');
      btn.setAttribute('aria-label', dark ? '切换为日间模式' : '切换为夜间模式');
      btn.setAttribute('title', dark ? '切换为日间模式' : '切换为夜间模式');
    });
    themeLabels.forEach(function (el) { el.textContent = dark ? '日间' : '夜间'; });
    if (metaTheme) { metaTheme.setAttribute('content', dark ? '#0b111e' : '#f3eee4'); }
  }

  function setTheme(mode, persist) {
    root.dataset.theme = mode;
    if (persist) {
      try { localStorage.setItem('homeport-theme', mode); } catch (e) {}
    }
    syncThemeUI();
  }

  themeButtons.forEach(function (btn) {
    btn.addEventListener('click', function () {
      setTheme(root.dataset.theme === 'dark' ? 'light' : 'dark', true);
    });
  });
  syncThemeUI();

  /* ---------- 页头 / 进度 / 视差 ---------- */
  var header = $('[data-header]');
  var progress = $('.progress span');
  var gate = $('[data-gate]');
  var gateArt = gate ? $('.gate__art', gate) : null;
  var darkChapter = $('.chapter--night');
  var ticking = false;

  function onScrollFrame() {
    var y = window.scrollY || window.pageYOffset;
    if (header) { header.classList.toggle('is-scrolled', y > 24); }
    if (header && darkChapter) {
      var probe = header.offsetHeight * 0.55;
      var rect = darkChapter.getBoundingClientRect();
      header.classList.toggle('is-dark', rect.top <= probe && rect.bottom > probe);
    }
    if (progress) {
      var max = document.documentElement.scrollHeight - window.innerHeight;
      var ratio = max > 0 ? Math.min(1, Math.max(0, y / max)) : 0;
      progress.style.transform = 'scaleX(' + ratio + ')';
    }
    if (gateArt && !reduceMotion && window.innerWidth > 1024) {
      var rect = gate.getBoundingClientRect();
      var offset = (window.innerHeight * 0.5 - (rect.top + rect.height * 0.5)) * 0.045;
      offset = Math.max(-18, Math.min(18, offset));
      gateArt.style.setProperty('--gate-y', offset.toFixed(1) + 'px');
    }
    ticking = false;
  }

  function requestScrollFrame() {
    if (!ticking) {
      ticking = true;
      window.requestAnimationFrame(onScrollFrame);
    }
  }

  window.addEventListener('scroll', requestScrollFrame, { passive: true });
  window.addEventListener('resize', requestScrollFrame);
  onScrollFrame();

  /* ---------- Hero 标题置入 ---------- */
  var heroTitle = $('.hero__title');
  if (heroTitle) {
    window.requestAnimationFrame(function () {
      window.requestAnimationFrame(function () { heroTitle.classList.add('is-ready'); });
    });
  }

  /* ---------- 滚动揭示 ---------- */
  var revealEls = $$('.reveal');
  var gateEl = $('.gate');

  if ('IntersectionObserver' in window && !reduceMotion) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-in');
          io.unobserve(entry.target);
        }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });

    revealEls.forEach(function (el) { io.observe(el); });
    if (gateEl) { io.observe(gateEl); }
  } else {
    revealEls.forEach(function (el) { el.classList.add('is-in'); });
    if (gateEl) { gateEl.classList.add('is-in'); }
  }

  /* ---------- 宣言逐行点亮 ---------- */
  var mlines = $$('.mline');

  function updateManifesto() {
    if (!mlines.length) { return; }
    var focal = window.innerHeight * 0.72;
    mlines.forEach(function (line) {
      var rect = line.getBoundingClientRect();
      line.classList.toggle('is-lit', rect.top < focal);
    });
  }

  if (mlines.length && !reduceMotion) {
    var mTicking = false;
    window.addEventListener('scroll', function () {
      if (mTicking) { return; }
      mTicking = true;
      window.requestAnimationFrame(function () {
        updateManifesto();
        mTicking = false;
      });
    }, { passive: true });
    updateManifesto();
  }

  /* ---------- 数字滚动 ---------- */
  function animateCount(el) {
    var target = parseInt(el.getAttribute('data-count'), 10) || 0;
    if (reduceMotion) { el.textContent = String(target); return; }
    var start = null;
    var duration = 1500;
    function step(ts) {
      if (start === null) { start = ts; }
      var p = Math.min(1, (ts - start) / duration);
      var eased = 1 - Math.pow(1 - p, 3);
      el.textContent = String(Math.round(target * eased));
      if (p < 1) { window.requestAnimationFrame(step); }
    }
    window.requestAnimationFrame(step);
  }

  var counters = $$('[data-count]');
  if (counters.length) {
    if ('IntersectionObserver' in window && !reduceMotion) {
      var countIO = new IntersectionObserver(function (entries) {
        entries.forEach(function (entry) {
          if (entry.isIntersecting) {
            animateCount(entry.target);
            countIO.unobserve(entry.target);
          }
        });
      }, { threshold: 0.5 });
      counters.forEach(function (el) { countIO.observe(el); });
    } else {
      counters.forEach(function (el) { el.textContent = el.getAttribute('data-count'); });
    }
  }

  /* ---------- 移动端菜单 ---------- */
  var menuOpen = $('[data-menu-open]');
  var mobileNav = $('[data-mobile-nav]');
  var menuClose = $('[data-menu-close]');
  var lastFocused = null;

  function getFocusable(container) {
    return $$('a[href], button:not([disabled]), [tabindex]:not([tabindex="-1"])', container)
      .filter(function (el) { return el.offsetParent !== null; });
  }

  function openMenu() {
    if (!mobileNav) { return; }
    lastFocused = document.activeElement;
    mobileNav.classList.add('is-open');
    mobileNav.setAttribute('aria-hidden', 'false');
    if (menuOpen) { menuOpen.setAttribute('aria-expanded', 'true'); }
    document.body.classList.add('is-locked');
    var focusables = getFocusable(mobileNav);
    if (menuClose) { menuClose.focus(); } else if (focusables[0]) { focusables[0].focus(); }
  }

  function closeMenu(restore) {
    if (!mobileNav || !mobileNav.classList.contains('is-open')) { return; }
    mobileNav.classList.remove('is-open');
    mobileNav.setAttribute('aria-hidden', 'true');
    if (menuOpen) { menuOpen.setAttribute('aria-expanded', 'false'); }
    document.body.classList.remove('is-locked');
    if (restore) {
      if (menuOpen) { menuOpen.focus(); }
      else if (lastFocused && lastFocused.focus) { lastFocused.focus(); }
    }
  }

  if (menuOpen) { menuOpen.addEventListener('click', openMenu); }
  if (menuClose) { menuClose.addEventListener('click', function () { closeMenu(true); }); }

  if (mobileNav) {
    $$('a', mobileNav).forEach(function (link) {
      link.addEventListener('click', function () {
        var href = link.getAttribute('href') || '';
        closeMenu(false);
        if (href.charAt(0) === '#' && href.length > 1) {
          var target = document.querySelector(href);
          if (target) {
            window.setTimeout(function () {
              if (!target.hasAttribute('tabindex')) { target.setAttribute('tabindex', '-1'); }
              target.focus({ preventScroll: true });
            }, 320);
          }
        }
      });
    });

    document.addEventListener('keydown', function (event) {
      if (!mobileNav.classList.contains('is-open')) { return; }
      if (event.key === 'Escape') {
        event.preventDefault();
        closeMenu(true);
        return;
      }
      if (event.key !== 'Tab') { return; }
      var focusables = getFocusable(mobileNav);
      if (!focusables.length) { return; }
      var first = focusables[0];
      var last = focusables[focusables.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    });
  }

  var desktopQuery = window.matchMedia('(min-width: 1181px)');
  var onDesktop = function (e) { if (e.matches) { closeMenu(false); } };
  if (desktopQuery.addEventListener) { desktopQuery.addEventListener('change', onDesktop); }
  else if (desktopQuery.addListener) { desktopQuery.addListener(onDesktop); }

  /* ---------- 双模切换 ---------- */
  var tabs = $$('[data-mode-tab]');
  var panels = $$('[data-mode-panel]');
  var plates = $$('[data-mode-plate]');

  function selectMode(name, focusTab) {
    tabs.forEach(function (tab) {
      var active = tab.getAttribute('data-mode-tab') === name;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
      tab.setAttribute('tabindex', active ? '0' : '-1');
      if (active && focusTab) { tab.focus(); }
    });
    panels.forEach(function (panel) {
      var active = panel.getAttribute('data-mode-panel') === name;
      panel.classList.toggle('is-active', active);
      if (active) { panel.removeAttribute('hidden'); }
      else { panel.setAttribute('hidden', ''); }
    });
    plates.forEach(function (plate) {
      plate.classList.toggle('is-active', plate.getAttribute('data-mode-plate') === name);
    });
  }

  if (tabs.length) {
    tabs.forEach(function (tab, index) {
      tab.addEventListener('click', function () {
        selectMode(tab.getAttribute('data-mode-tab'), false);
      });
      tab.addEventListener('keydown', function (event) {
        var next = null;
        if (event.key === 'ArrowRight' || event.key === 'ArrowDown') { next = (index + 1) % tabs.length; }
        else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') { next = (index - 1 + tabs.length) % tabs.length; }
        else if (event.key === 'Home') { next = 0; }
        else if (event.key === 'End') { next = tabs.length - 1; }
        if (next !== null) {
          event.preventDefault();
          selectMode(tabs[next].getAttribute('data-mode-tab'), true);
        }
      });
    });
    selectMode(tabs[0].getAttribute('data-mode-tab'), false);
  }

  /* ---------- 横向时刻 ---------- */
  var rail = $('[data-rail]');
  if (rail) {
    var prevBtn = $('[data-rail-prev]');
    var nextBtn = $('[data-rail-next]');

    function railStep() {
      var card = $('.moment', rail);
      if (!card) { return 320; }
      var gap = parseFloat(window.getComputedStyle(rail).columnGap || '24') || 24;
      return card.getBoundingClientRect().width + gap;
    }

    function updateRailButtons() {
      if (!prevBtn || !nextBtn) { return; }
      var max = rail.scrollWidth - rail.clientWidth;
      prevBtn.disabled = rail.scrollLeft <= 2;
      nextBtn.disabled = rail.scrollLeft >= max - 2;
    }

    function scrollRail(dir) {
      rail.scrollBy({ left: dir * railStep(), behavior: reduceMotion ? 'auto' : 'smooth' });
    }

    if (prevBtn) { prevBtn.addEventListener('click', function () { scrollRail(-1); }); }
    if (nextBtn) { nextBtn.addEventListener('click', function () { scrollRail(1); }); }
    rail.addEventListener('scroll', function () { window.requestAnimationFrame(updateRailButtons); }, { passive: true });
    window.addEventListener('resize', updateRailButtons);
    updateRailButtons();

    rail.addEventListener('keydown', function (event) {
      if (event.key === 'ArrowRight') { event.preventDefault(); scrollRail(1); }
      else if (event.key === 'ArrowLeft') { event.preventDefault(); scrollRail(-1); }
    });
  }

  /* ---------- 复制部署命令 ---------- */
  var copyBtn = $('[data-copy]');
  if (copyBtn) {
    var copyLabel = $('[data-copy-label]', copyBtn);
    var copyTimer = null;

    copyBtn.addEventListener('click', function () {
      var text = copyBtn.getAttribute('data-copy') || '';
      function done() {
        copyBtn.classList.add('is-copied');
        if (copyLabel) { copyLabel.textContent = '已复制'; }
        if (copyTimer) { window.clearTimeout(copyTimer); }
        copyTimer = window.setTimeout(function () {
          copyBtn.classList.remove('is-copied');
          if (copyLabel) { copyLabel.textContent = '复制'; }
        }, 2200);
      }
      function fail() {
        if (copyLabel) { copyLabel.textContent = '请手动复制'; }
      }
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(fallback);
      } else {
        fallback();
      }
      function fallback() {
        try {
          var area = document.createElement('textarea');
          area.value = text;
          area.setAttribute('readonly', '');
          area.style.cssText = 'position:fixed;left:-9999px;top:0';
          document.body.appendChild(area);
          area.select();
          var ok = document.execCommand('copy');
          document.body.removeChild(area);
          ok ? done() : fail();
        } catch (err) {
          fail();
        }
      }
    });
  }
})();
