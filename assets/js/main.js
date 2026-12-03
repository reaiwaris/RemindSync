/* =========================================================
   RemindSync 官网 · 主脚本
   主题切换 / 导航 / 一句话识别演示
   ========================================================= */

(function () {
  'use strict';

  /* ---------- 主题 ---------- */
  var root = document.documentElement;
  var THEME_KEY = 'rs-theme';

  function applyTheme(t) {
    root.setAttribute('data-theme', t);
    try { localStorage.setItem(THEME_KEY, t); } catch (e) {}
  }

  try {
    var saved = localStorage.getItem(THEME_KEY);
    if (saved === 'light' || saved === 'dark') {
      applyTheme(saved);
    } else if (window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches) {
      applyTheme('light');
    } else {
      applyTheme('dark');
    }
  } catch (e) {
    applyTheme('dark');
  }

  var themeBtn = document.getElementById('themeBtn');
  if (themeBtn) {
    themeBtn.addEventListener('click', function () {
      applyTheme(root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark');
    });
  }

  /* ---------- 顶栏滚动阴影 ---------- */
  var topbar = document.getElementById('topbar');
  if (topbar) {
    var onScroll = function () {
      if (window.scrollY > 8) topbar.classList.add('scrolled');
      else topbar.classList.remove('scrolled');
    };
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
  }

  /* ---------- 移动端导航 ---------- */
  var nav = document.getElementById('nav');
  var navToggle = document.getElementById('navToggle');
  if (nav && navToggle) {
    navToggle.addEventListener('click', function () {
      var open = nav.classList.toggle('open');
      navToggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
    nav.addEventListener('click', function (e) {
      if (e.target.tagName === 'A') {
        nav.classList.remove('open');
        navToggle.setAttribute('aria-expanded', 'false');
      }
    });
  }

  /* ---------- 一句话识别演示 ---------- */
  var pdText = document.getElementById('pdText');
  var pdOut = document.getElementById('pdOut');
  var pdRun = document.getElementById('pdRun');
  var pdSamples = document.getElementById('pdSamples');

  function esc(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }

  function render(text) {
    if (!pdOut) return;
    var res = window.RemindParse ? window.RemindParse.parse(text) : null;

    if (!res || (!res.hits.length && !res.fields.length)) {
      pdOut.innerHTML =
        '<p class="pd-empty">这句话里没有认出时间。<br>' +
        '识别只在有把握时才出手——猜错一个截止时间，比没有时间更糟。</p>';
      return;
    }

    // 原句：把被认出的片段画成灰底圆角（跟 App 输入框里的表现一致）
    var raw = String(text);
    var pieces = [];
    res.hits.forEach(function (h) {
      if (!h.text) return;
      var from = 0;
      while (from <= raw.length) {
        var at = raw.indexOf(h.text, from);
        if (at < 0) break;
        var overlap = pieces.some(function (p) {
          return at < p.at + p.len && p.at < at + h.text.length;
        });
        if (!overlap) { pieces.push({ at: at, len: h.text.length, kind: h.kind }); break; }
        from = at + 1;
      }
    });
    pieces.sort(function (a, b) { return a.at - b.at; });

    var rawHtml = '';
    var cursor = 0;
    pieces.forEach(function (p) {
      if (p.at < cursor) return;
      var cls = p.kind === 'time' ? 'hit hit-time'
              : p.kind === 'pri' ? 'hit hit-pri'
              : p.kind === 'low' ? 'hit hit-low'
              : 'hit';
      rawHtml += esc(raw.slice(cursor, p.at));
      rawHtml += '<span class="' + cls + '">' + esc(raw.slice(p.at, p.at + p.len)) + '</span>';
      cursor = p.at + p.len;
    });
    rawHtml += esc(raw.slice(cursor));

    var chipHtml = '';
    res.fields.forEach(function (f) {
      var cls = f.kind === 'time' ? 'is-time' : f.kind === 'pri' ? 'is-pri' : f.kind === 'low' ? 'is-low' : '';
      chipHtml += '<span class="pd-chip-out ' + cls + '"><span class="k">' + esc(f.k) + '</span>' +
                  '<span class="v">' + esc(f.v) + '</span></span>';
    });

    var html = '<div class="pd-title-line"><span class="pd-title">' + rawHtml + '</span></div>';
    html += '<div class="pd-rows"><div class="pd-row"><span class="k">标题</span>' +
            '<span class="v">' + esc(res.title) + '</span></div></div>';
    if (chipHtml) html += '<div class="pd-chips">' + chipHtml + '</div>';
    html += '<p class="pd-note">演示说明：这一页用的是与 App 同一思路的简化规则（本地正则 + 日期算术）。' +
            '真实 App 还会处理更长的句子、英文时间与更多单位；认不准的部分同样会原样留在标题里。</p>';

    pdOut.innerHTML = html;
  }

  if (pdRun && pdText) {
    pdRun.addEventListener('click', function () { render(pdText.value); });
    pdText.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') { e.preventDefault(); render(pdText.value); }
    });
  }

  if (pdSamples) {
    pdSamples.addEventListener('click', function (e) {
      var btn = e.target.closest('.pd-chip');
      if (!btn) return;
      if (pdText) pdText.value = btn.textContent.trim();
      render(btn.textContent.trim());
    });
  }

  // 首屏就把默认示例跑一遍
  if (pdText && pdText.value) render(pdText.value);
})();
