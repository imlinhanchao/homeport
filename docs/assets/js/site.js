/* ==========================================================================
   Homeport · 母港 — Site interactions
   主题、滚动导航、双模 Tab、平台推荐、GitHub Release、复制与揭示。
   ========================================================================== */
(function () {
  'use strict';

  var root = document.documentElement;
  var reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var $ = function (sel, ctx) { return (ctx || document).querySelector(sel); };
  var $$ = function (sel, ctx) { return Array.prototype.slice.call((ctx || document).querySelectorAll(sel)); };

  /* ---------- 主题 ---------- */
  var themeToggle = $('[data-theme-toggle]');
  var themeMeta = $('meta[name="theme-color"]');

  function applyTheme(theme) {
    root.dataset.theme = theme;
    if (themeMeta) {
      themeMeta.setAttribute('content', theme === 'light' ? '#f4f5f7' : '#0a0d12');
    }
    if (themeToggle) {
      var next = theme === 'dark' ? '羊皮纸浅色' : '暖墨黑深色';
      themeToggle.setAttribute('aria-label', '切换为' + next + '主题');
      themeToggle.setAttribute('title', '切换为' + next + '主题');
    }
  }

  applyTheme(root.dataset.theme === 'light' ? 'light' : 'dark');

  if (themeToggle) {
    themeToggle.addEventListener('click', function () {
      var next = root.dataset.theme === 'dark' ? 'light' : 'dark';
      applyTheme(next);
      try { localStorage.setItem('homeport-site-theme', next); } catch (e) {}
    });
  }

  /* ---------- Header / 导航高亮 ---------- */
  var header = $('[data-header]');
  var navLinks = $$('.site-nav a[href^="#"]');
  var navSections = navLinks.map(function (link) {
    return { link: link, section: document.querySelector(link.getAttribute('href')) };
  }).filter(function (item) { return !!item.section; });
  var ticking = false;

  function syncScrollState() {
    var y = window.scrollY || window.pageYOffset;
    if (header) { header.classList.toggle('is-scrolled', y > 8); }

    var current = null;
    var probe = (header ? header.offsetHeight : 64) + 96;
    for (var i = 0; i < navSections.length; i += 1) {
      var rect = navSections[i].section.getBoundingClientRect();
      if (rect.top <= probe && rect.bottom > probe) { current = navSections[i].link; break; }
    }
    navLinks.forEach(function (link) { link.classList.toggle('is-active', link === current); });
    ticking = false;
  }

  function requestScrollSync() {
    if (!ticking) {
      ticking = true;
      window.requestAnimationFrame(syncScrollState);
    }
  }

  window.addEventListener('scroll', requestScrollSync, { passive: true });
  window.addEventListener('resize', requestScrollSync);
  syncScrollState();

  /* ---------- 双模 Tabs ---------- */
  $$('[data-tabs]').forEach(function (group) {
    var tabs = $$('[role="tab"]', group);
    var panels = $$('[role="tabpanel"]', group);
    if (!tabs.length) { return; }

    function select(tab, focus) {
      tabs.forEach(function (item) {
        var active = item === tab;
        item.setAttribute('aria-selected', active ? 'true' : 'false');
        item.setAttribute('tabindex', active ? '0' : '-1');
        if (active && focus) { item.focus(); }
      });
      panels.forEach(function (panel) {
        var active = panel.id === tab.getAttribute('aria-controls');
        if (active) { panel.removeAttribute('hidden'); } else { panel.setAttribute('hidden', ''); }
      });
    }

    tabs.forEach(function (tab, index) {
      tab.addEventListener('click', function () { select(tab, false); });
      tab.addEventListener('keydown', function (event) {
        var next = null;
        if (event.key === 'ArrowRight' || event.key === 'ArrowDown') { next = (index + 1) % tabs.length; }
        else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') { next = (index - 1 + tabs.length) % tabs.length; }
        else if (event.key === 'Home') { next = 0; }
        else if (event.key === 'End') { next = tabs.length - 1; }
        if (next !== null) {
          event.preventDefault();
          select(tabs[next], true);
        }
      });
    });
  });

  /* ---------- 下载：系统识别 / Release 资产 / 镜像 ---------- */
  var DOWNLOAD = {
    repo: 'imlinhanchao/homeport',
    api: 'https://api.github.com/repos/imlinhanchao/homeport/releases/latest',
    releases: 'https://github.com/imlinhanchao/homeport/releases',
    mirrorPrefix: 'https://ghfast.top/',
    cacheKey: 'homeport-latest-release-v1',
    cacheTtl: 5 * 60 * 1000,
    mirrorKey: 'homeport-download-mirror'
  };

  var downloadState = {
    platform: detectPlatform(),
    mirror: readMirror(),
    assets: null,
    release: null
  };

  function formatBytes(bytes) {
    if (typeof bytes !== 'number' || !isFinite(bytes) || bytes <= 0) { return ''; }
    var mb = bytes / (1024 * 1024);
    if (mb >= 1024) { return (mb / 1024).toFixed(2) + ' GB'; }
    if (mb >= 1) { return mb.toFixed(1) + ' MB'; }
    return Math.max(1, Math.round(bytes / 1024)) + ' KB';
  }

  function formatDate(iso) {
    if (!iso || typeof iso !== 'string') { return ''; }
    var d = new Date(iso);
    if (isNaN(d.getTime())) { return ''; }
    return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
  }

  function detectPlatform() {
    var ua = (navigator.userAgent || '').toLowerCase();
    var platform = (navigator.platform || '').toLowerCase();
    var touches = navigator.maxTouchPoints || 0;
    if (/harmonyos|openharmony/.test(ua)) { return 'harmonyos'; }
    if (/android/.test(ua)) { return 'android'; }
    if (/iphone|ipad|ipod/.test(ua) || (/mac/.test(platform) && touches > 1)) { return 'ios'; }
    if (/windows|win32|win64|wow64/.test(ua) || /^win/.test(platform)) { return 'windows'; }
    if (/macintosh|mac os x/.test(ua) || /^mac/.test(platform)) { return 'macos'; }
    if (/linux|x11/.test(ua) || /^linux/.test(platform)) { return 'linux'; }
    return 'unknown';
  }

  function readMirror() {
    try { return localStorage.getItem(DOWNLOAD.mirrorKey) === 'mirror'; } catch (e) { return false; }
  }

  function detectedText(platform) {
    return {
      android: '检测到 Android',
      ios: '检测到 iOS',
      harmonyos: '检测到 HarmonyOS',
      windows: '检测到 Windows x64',
      macos: '检测到 macOS',
      linux: '检测到 Linux x64'
    }[platform] || '';
  }

  function pickAsset(assets, patterns, exclude) {
    for (var i = 0; i < patterns.length; i += 1) {
      var re = patterns[i];
      for (var j = 0; j < assets.length; j += 1) {
        var item = assets[j];
        if (!item || !item.name || !item.browser_download_url) { continue; }
        if (exclude && item === exclude) { continue; }
        if (re.test(item.name)) { return item; }
      }
    }
    return null;
  }

  function buildAssetMap(assets) {
    var list = Array.isArray(assets) ? assets : [];
    return {
      android: pickAsset(list, [/^homeport-android.*\.apk$/i, /android.*\.apk$/i]),
      harmony: pickAsset(list, [/^homeport-harmony.*\.hap$/i, /harmony.*\.hap$/i, /\.hap$/i]),
      windows: pickAsset(list, [/^homeport-windows.*\.zip$/i, /windows-x64.*\.zip$/i]),
      macos: pickAsset(list, [/^homeport-macos.*\.zip$/i, /macos.*\.zip$/i, /macos.*\.dmg$/i]),
      linux: pickAsset(list, [/^homeport-linux-x64.*\.tar\.gz$/i, /linux-x64.*\.tar\.gz$/i, /\.AppImage$/i]),
      serverLinux: pickAsset(list, [/^homeport-server.*linux-amd64.*\.tar\.gz$/i, /linux-amd64.*\.tar\.gz$/i]),
      serverMac: pickAsset(list, [/^homeport-server.*darwin-arm64.*\.tar\.gz$/i, /^homeport-server.*darwin-amd64.*\.tar\.gz$/i]),
      serverWindows: pickAsset(list, [/^homeport-server.*windows-amd64.*\.zip$/i]),
      checksums: pickAsset(list, [/^sha256sums\.txt$/i, /sha256.*\.txt$/i, /checksums.*\.txt$/i])
    };
  }

  function serverAssetFor(platform, map) {
    if (!map) { return null; }
    if (platform === 'windows') { return map.serverWindows; }
    if (platform === 'macos') { return map.serverMac; }
    return map.serverLinux;
  }

  function resolveDownloadUrl(url) {
    if (!url) { return DOWNLOAD.releases; }
    if (
      downloadState.mirror &&
      url.indexOf('https://github.com/') === 0 &&
      url.indexOf('/releases/download/') !== -1 &&
      url.indexOf(DOWNLOAD.mirrorPrefix) !== 0
    ) {
      return DOWNLOAD.mirrorPrefix + url;
    }
    return url;
  }

  function recommendedCard(platform) {
    if (platform === 'ios' || platform === 'harmonyos') { return 'ios'; }
    if (platform === 'android') { return 'android'; }
    if (platform === 'windows' || platform === 'macos' || platform === 'linux') { return platform; }
    return 'server';
  }

  function applyRecommendation() {
    var key = recommendedCard(downloadState.platform);
    $$('[data-platform-card]').forEach(function (card) {
      var active = card.getAttribute('data-platform-card') === key;
      card.classList.toggle('is-recommended', active);
      var badge = $('[data-rec-badge]', card);
      if (badge) {
        badge.hidden = !active;
        if (active) {
          badge.textContent = key === 'server'
            ? '推荐 · 自托管'
            : (key === 'android' || key === 'ios' ? '推荐 · 当前设备' : '推荐 · 当前系统');
        }
      }
    });
    var detected = $('[data-detected]');
    if (detected) {
      var text = detectedText(downloadState.platform);
      detected.hidden = !text;
      detected.textContent = text;
    }
  }

  function heroDownload() {
    var p = downloadState.platform;
    var a = downloadState.assets || {};
    function make(asset, label) {
      if (asset) {
        return { label: label, meta: asset.name + ' · ' + formatBytes(asset.size), url: asset.browser_download_url };
      }
      return { label: '前往 GitHub Releases', meta: '在 Releases 中选择对应资产', url: DOWNLOAD.releases };
    }
    if (p === 'android') { return make(a.android, '下载 Android APK'); }
    if (p === 'harmonyos') { return make(a.harmony, '下载 HarmonyOS HAP'); }
    if (p === 'windows') { return make(a.windows, '下载 Windows x64'); }
    if (p === 'macos') { return make(a.macos, '下载 macOS 版'); }
    if (p === 'linux') { return make(a.linux, '下载 Linux x64'); }
    if (p === 'ios') {
      return { label: '查看 iOS 安装方式', meta: 'iOS 暂未随 Release 分发', url: DOWNLOAD.releases };
    }
    return { label: '下载 Homeport App', meta: 'Android · iOS · HarmonyOS · Web', url: '#download' };
  }

  function applyDownloadLinks() {
    var hero = $('[data-hero-download]');
    var heroLabel = $('[data-hero-label]');
    var heroMeta = $('[data-hero-meta]');
    var info = heroDownload();
    if (heroLabel) { heroLabel.textContent = info.label; }
    if (heroMeta) { heroMeta.textContent = info.meta; }
    if (hero) {
      var internal = info.url.charAt(0) === '#';
      hero.href = internal ? info.url : resolveDownloadUrl(info.url);
      if (internal) {
        hero.removeAttribute('target');
        hero.removeAttribute('rel');
      } else {
        hero.setAttribute('target', '_blank');
        hero.setAttribute('rel', 'noopener noreferrer');
      }
    }

    $$('[data-download]').forEach(function (link) {
      var key = link.getAttribute('data-download');
      var asset = key === 'server'
        ? serverAssetFor(downloadState.platform, downloadState.assets)
        : (downloadState.assets || {})[key];
      var size = $('[data-size="' + key + '"]', link);
      var text = $('span', link);
      if (key === 'harmony' && downloadState.platform === 'ios') {
        link.href = DOWNLOAD.releases;
        if (text) { text.textContent = '查看 iOS 安装方式'; }
        if (size) { size.textContent = ''; }
        return;
      }
      if (asset) {
        link.href = resolveDownloadUrl(asset.browser_download_url);
        if (size) { size.textContent = formatBytes(asset.size); }
      } else {
        link.href = DOWNLOAD.releases;
        if (size) { size.textContent = ''; }
      }
    });

    ['android', 'harmony', 'windows', 'macos', 'linux'].forEach(function (key) {
      var meta = $('[data-asset-meta="' + key + '"]');
      if (!meta) { return; }
      var asset = (downloadState.assets || {})[key];
      meta.textContent = asset ? asset.name : 'GitHub Releases';
    });
    if (downloadState.platform === 'ios') {
      var harmonyMeta = $('[data-asset-meta="harmony"]');
      if (harmonyMeta) { harmonyMeta.textContent = 'iOS 暂未随 Release 分发'; }
    }
    var serverMeta = $('[data-asset-meta="server"]');
    if (serverMeta) {
      var server = serverAssetFor(downloadState.platform, downloadState.assets);
      serverMeta.textContent = server ? server.name : 'Docker · Go 单二进制';
    }

    var checksums = $('[data-checksums]');
    if (checksums) {
      var checksumAsset = downloadState.assets && downloadState.assets.checksums;
      checksums.hidden = !checksumAsset;
      if (checksumAsset) {
        checksums.href = resolveDownloadUrl(checksumAsset.browser_download_url);
      }
    }
  }

  function applyMirrorUI() {
    var button = $('[data-mirror-toggle]');
    var label = $('[data-mirror-label]');
    if (!button) { return; }
    button.classList.toggle('is-mirror', downloadState.mirror);
    button.setAttribute('aria-pressed', downloadState.mirror ? 'true' : 'false');
    button.setAttribute('title', downloadState.mirror
      ? '当前为 ghfast.top 加速镜像，点击切回 GitHub 直连'
      : '当前为 GitHub 直连，点击切换到 ghfast.top 加速镜像');
    if (label) {
      label.textContent = downloadState.mirror ? '线路：加速镜像（ghfast.top）' : '线路：GitHub 直连';
    }
  }

  function applyRelease(release) {
    if (!release) { return; }
    downloadState.release = release;
    downloadState.assets = buildAssetMap(release.assets);
    var tag = $('[data-release-tag]');
    var date = $('[data-release-date]');
    var link = $('[data-release-link]');
    if (tag) { tag.textContent = release.tag_name || '最新 Release'; }
    if (date) {
      var d = formatDate(release.published_at);
      date.textContent = d ? '发布于 ' + d : '来自 GitHub Releases';
    }
    if (link && release.html_url) { link.href = release.html_url; }
    applyRecommendation();
    applyDownloadLinks();
  }

  function loadRelease() {
    var cached = null;
    try { cached = JSON.parse(localStorage.getItem(DOWNLOAD.cacheKey) || 'null'); } catch (e) {}
    if (cached && cached.expires > Date.now() && cached.release) {
      applyRelease(cached.release);
    }

    fetch(DOWNLOAD.api, { headers: { Accept: 'application/vnd.github+json' } })
      .then(function (res) {
        if (!res.ok) { throw new Error('HTTP ' + res.status); }
        return res.json();
      })
      .then(function (release) {
        applyRelease(release);
        try {
          localStorage.setItem(DOWNLOAD.cacheKey, JSON.stringify({
            release: {
              tag_name: release.tag_name,
              published_at: release.published_at,
              html_url: release.html_url,
              assets: (release.assets || []).map(function (a) {
                return { name: a.name, size: a.size, browser_download_url: a.browser_download_url };
              })
            },
            expires: Date.now() + DOWNLOAD.cacheTtl
          }));
        } catch (e) {}
      })
      .catch(function () {
        /* 离线或限流时保留静态兜底链接 */
      });
  }

  var mirrorButton = $('[data-mirror-toggle]');
  if (mirrorButton) {
    mirrorButton.addEventListener('click', function () {
      downloadState.mirror = !downloadState.mirror;
      try {
        localStorage.setItem(DOWNLOAD.mirrorKey, downloadState.mirror ? 'mirror' : 'github');
      } catch (e) {}
      applyMirrorUI();
      applyDownloadLinks();
    });
  }

  applyMirrorUI();
  applyRecommendation();
  applyDownloadLinks();
  loadRelease();

  /* ---------- 复制 ---------- */
  $$('[data-copy-target]').forEach(function (button) {
    var label = $('[data-copy-label]', button);
    var timer = null;
    button.addEventListener('click', function () {
      var target = document.querySelector(button.getAttribute('data-copy-target'));
      if (!target) { return; }
      var text = target.textContent.replace(/\r/g, '');
      function done() {
        button.classList.add('is-copied');
        if (label) { label.textContent = '已复制'; }
        if (timer) { clearTimeout(timer); }
        timer = setTimeout(function () {
          button.classList.remove('is-copied');
          if (label) { label.textContent = '复制'; }
        }, 1800);
      }
      function fallback() {
        try {
          var area = document.createElement('textarea');
          area.value = text;
          area.setAttribute('readonly', '');
          area.style.cssText = 'position:fixed;left:-9999px;top:0';
          document.body.appendChild(area);
          area.select();
          document.execCommand('copy');
          document.body.removeChild(area);
          done();
        } catch (e) {}
      }
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(fallback);
      } else {
        fallback();
      }
    });
  });

  /* ---------- 滚动揭示 ---------- */
  var revealItems = $$('.reveal');
  if (reduceMotion || !('IntersectionObserver' in window)) {
    revealItems.forEach(function (el) { el.classList.add('is-in'); });
  } else {
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-in');
          observer.unobserve(entry.target);
        }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
    revealItems.forEach(function (el) { observer.observe(el); });
  }
})();
