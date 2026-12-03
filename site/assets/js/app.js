/* =========================================================
   RemindSync 官网 · 交互
   语言切换 / 导航 / 滚动进场 / 数字滚动 / 解析演示 /
   强提醒拖拽 / 截图画廊 + 灯箱 / 购买卡摇摆 / 统计接口
   ========================================================= */
(function () {
  'use strict';

  var I18N = window.SITE_I18N || { zh: {}, en: {} };
  var doc = document;
  var root = doc.documentElement;
  var STORE_KEY = 'rs-site-lang';

  /* ---------- 语言 ---------- */
  function currentLang() {
    return root.getAttribute('data-lang') === 'en' ? 'en' : 'zh';
  }

  function t(key) {
    var table = I18N[currentLang()] || {};
    return table[key] != null ? table[key] : (I18N.zh[key] || key);
  }

  function applyLocale(lang) {
    root.setAttribute('data-lang', lang);
    root.setAttribute('lang', t('html.lang'));

    doc.querySelectorAll('[data-i18n]').forEach(function (el) {
      var key = el.getAttribute('data-i18n');
      if (!key) return;
      var value = t(key);
      if (value !== undefined && value !== null && value !== '') el.textContent = value;
    });
    doc.querySelectorAll('[data-i18n-aria]').forEach(function (el) {
      var key = el.getAttribute('data-i18n-aria');
      if (key) el.setAttribute('aria-label', t(key));
    });

    // 截图：中英各一套；电脑端只有一份，两种语言共用。
    doc.querySelectorAll('[data-shot]').forEach(function (img) {
      var key = img.getAttribute('data-shot');
      if (key === 'desktopToday') return;
      img.src = 'assets/img/shot-' + key + '-' + lang + '.jpg';
    });

    var afdian = doc.getElementById('afdianImg');
    if (afdian) afdian.src = 'assets/img/afdian-' + lang + '.png';

    var langBtn = doc.getElementById('langBtn');
    if (langBtn) langBtn.textContent = t('nav.lang');

    renderSamples();
    renderParse();
    renderTabs();
  }

  function setLang(lang) {
    try { localStorage.setItem(STORE_KEY, lang); } catch (e) {}
    applyLocale(lang);
  }

  // ?lang=en 可直接打开英文版（也方便分享与验收）。
  var fromQuery = /[?&]lang=(zh|en)\b/.exec(location.search);
  try {
    var saved = fromQuery ? fromQuery[1] : localStorage.getItem(STORE_KEY);
    if (saved === 'en' || saved === 'zh') {
      applyLocale(saved);
    } else {
      var nav = (navigator.language || 'zh').toLowerCase();
      applyLocale(nav.indexOf('zh') === 0 ? 'zh' : 'en');
    }
  } catch (e) {
    applyLocale(fromQuery ? fromQuery[1] : 'zh');
  }

  var langBtnEl = doc.getElementById('langBtn');
  if (langBtnEl) {
    langBtnEl.addEventListener('click', function () {
      setLang(currentLang() === 'zh' ? 'en' : 'zh');
    });
  }

  /* ---------- 顶栏 / 汉堡 ---------- */
  var nav = doc.getElementById('nav');
  function onScroll() {
    if (!nav) return;
    if (window.scrollY > 8) nav.classList.add('is-scrolled');
    else nav.classList.remove('is-scrolled');

    var dock = doc.getElementById('dockbar');
    if (dock) {
      var hero = doc.querySelector('.hero');
      var past = hero ? window.scrollY > hero.offsetHeight * 0.8 : window.scrollY > 400;
      var atEnd = (window.innerHeight + window.scrollY) > (doc.body.offsetHeight - 260);
      if (past && !atEnd) dock.classList.add('is-on');
      else dock.classList.remove('is-on');
    }
  }
  onScroll();
  window.addEventListener('scroll', onScroll, { passive: true });

  var burger = doc.getElementById('burger');
  var links = doc.getElementById('navLinks');
  if (burger && links) {
    burger.addEventListener('click', function () {
      var open = links.classList.toggle('is-open');
      burger.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
    links.addEventListener('click', function (e) {
      if (e.target.tagName === 'A') {
        links.classList.remove('is-open');
        burger.setAttribute('aria-expanded', 'false');
      }
    });
  }

  /* ---------- 滚动进场 ---------- */
  var reveals = Array.prototype.slice.call(doc.querySelectorAll('.reveal'));
  var reduced = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var canObserve = 'IntersectionObserver' in window && !reduced;
  // 先确认「能观察」，再让 CSS 把元素藏起来——顺序反了就会白屏。
  if (canObserve) root.classList.add('reveal-on');
  if (canObserve) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        entry.target.classList.add('is-in');
        io.unobserve(entry.target);
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
    reveals.forEach(function (el) { io.observe(el); });
    // 兜底：预渲染、后台标签页、老 WebView 里观察器可能一次都不回调。
    // 800ms 后把还没进场的直接显示——宁可少一段动画，也不要空白。
    setTimeout(function () {
      reveals.forEach(function (el) { el.classList.add('is-in'); });
    }, 800);
  } else {
    reveals.forEach(function (el) { el.classList.add('is-in'); });
  }

  /* ---------- 数字滚动 ---------- */
  function animateNumber(el) {
    var target = parseInt(el.getAttribute('data-value') || el.textContent, 10);
    if (!isFinite(target) || target <= 0) return;
    var start = performance.now();
    var dur = 900;
    function step(now) {
      var p = Math.min(1, (now - start) / dur);
      var eased = 1 - Math.pow(1 - p, 3);
      el.textContent = String(Math.round(target * eased));
      if (p < 1) requestAnimationFrame(step);
      else el.textContent = String(target);
    }
    requestAnimationFrame(step);
  }

  var counters = Array.prototype.slice.call(doc.querySelectorAll('[data-count]'));
  counters.forEach(function (el) {
    var raw = el.textContent.trim();
    if (/^\d+$/.test(raw)) el.setAttribute('data-value', raw);
  });
  if ('IntersectionObserver' in window) {
    var cio = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        animateNumber(entry.target);
        cio.unobserve(entry.target);
      });
    }, { threshold: 0.4 });
    counters.forEach(function (el) { cio.observe(el); });
  }

  /* ---------- 实时统计（尽力而为） ---------- */
  function withTimeout(url, ms) {
    var ctrl = new AbortController();
    var timer = setTimeout(function () { ctrl.abort(); }, ms);
    return fetch(url, { signal: ctrl.signal, headers: { Accept: 'application/json' } })
      .then(function (r) { clearTimeout(timer); return r.ok ? r.json() : null; })
      .catch(function () { clearTimeout(timer); return null; });
  }

  function setStat(name, value) {
    var el = doc.querySelector('[data-stat="' + name + '"]');
    if (!el || value == null) return false;
    el.setAttribute('data-value', String(value));
    el.textContent = String(value);
    return true;
  }

  // 星标 / 复刻：Gitee 公开接口（拿不到就保留页面里写死的兜底值）。
  withTimeout('https://gitee.com/api/v5/repos/warisablimit/RemindSync', 6000).then(function (repo) {
    if (!repo) return;
    setStat('stars', repo.stargazers_count);
    setStat('forks', repo.forks_count);
  });

  // 安装包下载数：只有 GitHub 的 release 接口会给出 download_count。
  // Gitee 不暴露这个数字，所以镜像到 GitHub 之后这里才会亮起来。
  withTimeout('https://api.github.com/repos/reaiwaris/RemindSync/releases?per_page=30', 6000).then(function (list) {
    if (!Array.isArray(list)) {
      var tile = doc.querySelector('[data-stat="downloads"]');
      if (tile && tile.closest('.stat')) tile.closest('.stat').style.display = 'none';
      return;
    }
    var total = 0;
    list.forEach(function (rel) {
      (rel.assets || []).forEach(function (asset) {
        if (/\.(apk|001|002|bat|zip)$/i.test(asset.name || '')) total += (asset.download_count || 0);
      });
    });
    setStat('downloads', total);
  });

  /* ---------- 一句话解析演示 ---------- */
  var FIELD_LABEL = {
    zh: { due: '到期', repeat: '重复', tag: '标签', priority: '优先级', lead: '提前提醒' },
    en: { due: 'Due', repeat: 'Repeats', tag: 'Tag', priority: 'Priority', lead: 'Alert' }
  };

  var SAMPLES = {
    zh: ['f1.s1', 'f1.s2', 'f1.s3', 'f1.s4', 'f1.s5', 'f1.s6'],
    en: ['f1.s1', 'f1.s2', 'f1.s3', 'f1.s4', 'f1.s5', 'f1.s6']
  };

  function pad(n) { return n < 10 ? '0' + n : '' + n; }

  function fmtDateTime(d) {
    var now = new Date();
    var same = d.toDateString() === now.toDateString();
    var tom = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
    var isTom = d.toDateString() === tom.toDateString();
    var time = pad(d.getHours()) + ':' + pad(d.getMinutes());
    if (same) return (currentLang() === 'zh' ? '今天 ' : 'Today ') + time;
    if (isTom) return (currentLang() === 'zh' ? '明天 ' : 'Tomorrow ') + time;
    return (d.getMonth() + 1) + '/' + d.getDate() + ' ' + time;
  }

  var CN = { '零': 0, '〇': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9, '十': 10 };
  function cnNum(s) {
    if (!s) return null;
    if (/^\d+$/.test(s)) return parseInt(s, 10);
    if (s.indexOf('十') < 0) return CN[s] != null ? CN[s] : null;
    var parts = s.split('十');
    var head = parts[0] === '' ? 1 : CN[parts[0]];
    var tail = parts[1] === '' ? 0 : CN[parts[1]];
    if (head == null || tail == null) return null;
    return head * 10 + tail;
  }

  var EN_DAYS = { sunday: 0, monday: 1, tuesday: 2, wednesday: 3, thursday: 4, friday: 5, saturday: 6 };
  var CN_DAYS = { '一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '日': 0, '天': 0 };

  function parseSentence(text, lang) {
    var src = String(text || '').trim();
    if (!src) return null;
    var rest = src;
    var hits = [];
    var fields = [];

    function take(re, fn, kind) {
      var m = rest.match(re);
      if (!m) return;
      var res = fn(m, m[0]);
      if (!res) return;
      rest = rest.replace(m[0], ' ');
      if (res.also) {
        res.also.forEach(function (a) { if (a) rest = rest.replace(a, ' '); });
      }
      if (res.hit) hits.push({ text: res.hit, kind: kind || 'meta' });
      if (res.also) {
        res.also.forEach(function (a) {
          if (a) hits.push({ text: a, kind: kind || 'meta' });
        });
      }
      if (res.field) fields.push(res.field);
    }

    if (lang === 'zh') {
      take(/提前\s*(\d+|[一二两三四五六七八九十]+)\s*(分钟|分|小时|钟头|天)/, function (m) {
        var n = cnNum(m[1]);
        if (n == null) return null;
        var mins = m[2] === '天' ? n * 1440 : (m[2] === '小时' || m[2] === '钟头') ? n * 60 : n;
        return { hit: m[0], field: { k: 'lead', v: mins >= 60 ? (mins / 60) + (lang === 'zh' ? ' 小时' : ' h') : mins + (lang === 'zh' ? ' 分钟' : ' min'), kind: 'time' } };
      }, 'time');

      take(/(紧急|重要|急事|别忘|一定要)/, function (m) {
        return { hit: m[0], field: { k: 'priority', v: lang === 'zh' ? '高' : 'High', kind: 'pri' } };
      }, 'pri');
      take(/(不急|慢慢看|有空再|随便)/, function (m) {
        return { hit: m[0], field: { k: 'priority', v: lang === 'zh' ? '低' : 'Low', kind: 'low' } };
      }, 'low');

      var tags = [];
      var tm;
      var tagRe = /#([^\s#，。！？,!?;；]+)/g;
      while ((tm = tagRe.exec(rest)) !== null) tags.push(tm[1]);
      if (tags.length) {
        rest = rest.replace(/#([^\s#，。！？,!?;；]+)/g, ' ');
        tags.forEach(function (tag) {
          hits.push({ text: '#' + tag, kind: 'tag' });
          fields.push({ k: 'tag', v: tag, kind: 'tag' });
        });
      }

      take(/(每天|每日|每周一至周五|工作日|每个工作日|每周[一二三四五六日天]|每周|每月|每年)/, function (m) {
        return { hit: m[0], field: { k: 'repeat', v: m[0], kind: 'meta' } };
      }, 'meta');

      take(/(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?/, function (m) {
        var mo = parseInt(m[1], 10), day = parseInt(m[2], 10);
        if (mo < 1 || mo > 12 || day < 1 || day > 31) return null;
        return { hit: m[0], field: { k: 'date', v: mo + '月' + day + '日', kind: 'meta' } };
      }, 'meta');

      take(/月底|月末/, function (m) {
        var now = new Date();
        var last = new Date(now.getFullYear(), now.getMonth() + 1, 0);
        return { hit: m[0], field: { k: 'date', v: lang === 'zh' ? ('月底（' + (last.getMonth() + 1) + '月' + last.getDate() + '日）') : ('End of month'), kind: 'meta' } };
      }, 'meta');

      take(/(\d+|[一二两三四五六七八九十]+)?\s*(个)?\s*(半小时|一刻钟|小时|钟头|分钟|分)(后|以后)?/, function (m) {
        var atStart = m.index === 0;
        if (!atStart && !m[4]) return null;
        var unit = m[3];
        var n = m[1] == null ? 1 : cnNum(m[1]);
        if (n == null) return null;
        var mins = unit === '半小时' ? (m[2] === '个' ? n * 60 + 30 : 30)
          : unit === '一刻钟' ? 15 * n
          : (unit === '小时' || unit === '钟头') ? n * 60 : n;
        var d = new Date(Date.now() + mins * 60000);
        return { hit: m[0].trim(), field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');

      take(/一会儿|稍后|待会|等会儿/, function (m) {
        var d = new Date(Date.now() + 30 * 60000);
        return { hit: m[0], field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');

      take(new RegExp('(凌晨|早上|早晨|中午|下午|午后|傍晚|晚上)?\\s*(\\d{1,2}|[一二两三四五六七八九十]+)\\s*点\\s*(?!后)(半|一刻|三刻|\\d{1,2}分)?'), function (m) {
        var period = m[1];
        var hh = cnNum(m[2]);
        if (hh == null || hh > 24) return null;
        var mm = m[4] === '半' ? 30 : m[4] === '一刻' ? 15 : m[4] === '三刻' ? 45 : 0;
        if (period) {
          if (/下午|午后|傍晚|晚上|中午/.test(period) && hh < 12) hh += 12;
        } else if (hh <= 6) hh += 12;
        var now = new Date();
        var d = new Date(now.getFullYear(), now.getMonth(), now.getDate(), hh, mm);
        var also = [];
        var dayMatch = rest.match(/(大后天|后天|明天|明日|今天|今日)/);
        if (dayMatch) {
          also.push(dayMatch[0]);
          var off = dayMatch[0] === '大后天' ? 3 : dayMatch[0] === '后天' ? 2 : dayMatch[0] === '明天' || dayMatch[0] === '明日' ? 1 : 0;
          d.setDate(d.getDate() + off);
        } else if (d <= new Date()) {
          d.setDate(d.getDate() + 1);
        }
        return { hit: m[0].trim(), also: also, field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');
    } else {
      take(/remind me\s+(\d+|[a-z]+)\s+(minutes?|hours?)\s+before/i, function (m) {
        var n = /^\d+$/.test(m[1]) ? parseInt(m[1], 10) : 1;
        var mins = /hour/i.test(m[2]) ? n * 60 : n;
        return { hit: m[0], field: { k: 'lead', v: mins + ' min', kind: 'time' } };
      }, 'time');

      take(/\b(urgent|asap|important)\b/i, function (m) {
        return { hit: m[0], field: { k: 'priority', v: 'High', kind: 'pri' } };
      }, 'pri');
      take(/\b(low priority|whenever|someday)\b/i, function (m) {
        return { hit: m[0], field: { k: 'priority', v: 'Low', kind: 'low' } };
      }, 'low');

      var etags = [];
      var etm;
      var etagRe = /#([^\s#,.!?;]+)/g;
      while ((etm = etagRe.exec(rest)) !== null) etags.push(etm[1]);
      if (etags.length) {
        rest = rest.replace(/#([^\s#,.!?;]+)/g, ' ');
        etags.forEach(function (tag) {
          hits.push({ text: '#' + tag, kind: 'tag' });
          fields.push({ k: 'tag', v: tag, kind: 'tag' });
        });
      }

      take(/\b(every day|daily|every week|weekly|every month|monthly|every year|yearly|every\s+(sunday|monday|tuesday|wednesday|thursday|friday|saturday))\b/i, function (m) {
        return { hit: m[0], field: { k: 'repeat', v: m[0], kind: 'meta' } };
      }, 'meta');

      // 「in two and a half hours」：先单独认，别让下面那条只认整数。
      take(/\bin\s+(\d+|one|two|three|four|five)\s+and\s+a\s+half\s+(hours?|minutes?)\b/i, function (m) {
        var base = /^\d+$/.test(m[1]) ? parseInt(m[1], 10) : (['one', 'two', 'three', 'four', 'five'].indexOf(m[1].toLowerCase()) + 1);
        if (!isFinite(base)) return null;
        var mins = /hour/i.test(m[2]) ? base * 60 + 30 : base + 0.5;
        var d = new Date(Date.now() + mins * 60000);
        return { hit: m[0], field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');

      take(/\bin\s+(\d+|an?|one|two|three|four|five|half an?)\s*(hours?|minutes?|mins?)\b/i, function (m) {
        var raw = m[1].toLowerCase();
        var n = /^\d+$/.test(raw) ? parseInt(raw, 10) : (raw === 'an' || raw === 'a') ? 1 : raw === 'half an' || raw === 'half a' ? 0.5 : (['one', 'two', 'three', 'four', 'five'].indexOf(raw) + 1);
        if (!isFinite(n)) return null;
        var mins = /hour/i.test(m[2]) ? n * 60 : n;
        var d = new Date(Date.now() + mins * 60000);
        return { hit: m[0], field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');

      take(/\btomorrow(?:\s+at\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?/i, function (m) {
        var now = new Date();
        var hh = m[1] ? parseInt(m[1], 10) : 9;
        var mm = m[2] ? parseInt(m[2], 10) : 0;
        if (/pm/i.test(m[3] || '') && hh < 12) hh += 12;
        var d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, hh, mm);
        return { hit: m[0], field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');

      take(/\b(today|tonight)(?:\s+at\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?/i, function (m) {
        var now = new Date();
        var hh = m[2] ? parseInt(m[2], 10) : 9;
        var mm = m[3] ? parseInt(m[3], 10) : 0;
        if (/pm/i.test(m[4] || '') && hh < 12) hh += 12;
        var d = new Date(now.getFullYear(), now.getMonth(), now.getDate(), hh, mm);
        if (d <= new Date()) d.setDate(d.getDate() + 1);
        return { hit: m[0], field: { k: 'due', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');
    }

    var title = rest.replace(/\s+/g, ' ').replace(/^[\s,，。.!！?？;；:：-]+|[\s,，。.!！?？;；:：-]+$/g, '');
    title = title.replace(/^(提醒我|提醒|记得|别忘了)\s*/, '').trim();
    if (!title) title = src;

    return { title: title, hits: hits, fields: fields };
  }

  var parseInput = doc.getElementById('parseInput');
  var parseOut = doc.getElementById('parseOut');
  var sampleBox = doc.getElementById('parseSamples');

  function renderSamples() {
    if (!sampleBox) return;
    var list = SAMPLES[currentLang()] || [];
    sampleBox.innerHTML = '';
    list.forEach(function (key) {
      var b = doc.createElement('button');
      b.type = 'button';
      b.className = 'chip';
      b.textContent = t(key);
      b.addEventListener('click', function () {
        if (parseInput) parseInput.value = t(key);
        renderParse();
      });
      sampleBox.appendChild(b);
    });
    if (parseInput && !parseInput.value) parseInput.value = t('f1.s1');
    if (parseInput) {
      parseInput.setAttribute('placeholder', t('f1.s1'));
      parseInput.setAttribute('aria-label', t('f1.hint'));
    }
  }

  function esc(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }

  function renderParse() {
    if (!parseOut) return;
    var text = parseInput ? parseInput.value : '';
    var lang = currentLang();
    var res = parseSentence(text, lang);

    if (!res) {
      parseOut.innerHTML = '<p class="parse__empty">' + esc(t('f1.empty')) + '</p>';
      return;
    }
    if (!res.hits.length && !res.fields.length) {
      parseOut.innerHTML = '<p class="parse__empty">' + esc(t('f1.empty')) + '</p>';
      return;
    }

    var raw = String(text);
    var pieces = [];
    res.hits.forEach(function (h) {
      if (!h.text) return;
      var from = 0;
      while (from <= raw.length) {
        var at = raw.indexOf(h.text, from);
        if (at < 0) break;
        var overlap = pieces.some(function (p) { return at < p.at + p.len && p.at < at + h.text.length; });
        if (!overlap) { pieces.push({ at: at, len: h.text.length, kind: h.kind }); break; }
        from = at + 1;
      }
    });
    pieces.sort(function (a, b) { return a.at - b.at; });

    var html = '';
    var cursor = 0;
    pieces.forEach(function (p) {
      if (p.at < cursor) return;
      html += esc(raw.slice(cursor, p.at));
      html += '<span class="hit hit--' + p.kind + '">' + esc(raw.slice(p.at, p.at + p.len)) + '</span>';
      cursor = p.at + p.len;
    });
    html += esc(raw.slice(cursor));

    var labels = FIELD_LABEL[lang];
    var chips = '';
    res.fields.forEach(function (f) {
      if (f.k === 'date') return;
      var label = labels[f.k] || f.k;
      chips += '<span class="outChip outChip--' + (f.kind || 'meta') + '">' +
        '<span class="k">' + esc(label) + '</span>' +
        '<span class="v">' + esc(f.v) + '</span></span>';
    });

    var titleRow = '<div class="outChip outChip--meta"><span class="k">' + esc(t('f1.outTitle')) + '</span>' +
      '<span class="v">' + esc(res.title) + '</span></div>';

    parseOut.innerHTML =
      '<p class="parse__title">' + html + '</p>' +
      '<div class="parse__chips">' + titleRow + chips + '</div>';
  }

  if (parseInput) {
    parseInput.addEventListener('input', renderParse);
    parseInput.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') { e.preventDefault(); renderParse(); }
    });
  }
  var parseRun = doc.getElementById('parseRun');
  if (parseRun) parseRun.addEventListener('click', renderParse);

  /* ---------- 强提醒拖拽 ---------- */
  var alarm = doc.getElementById('alarmCard');
  var alarmHint = doc.getElementById('alarmHint');
  var alarmReset = doc.getElementById('alarmReset');

  if (alarm) {
    var drag = null;

    function setHint(text) {
      if (alarmHint) alarmHint.textContent = text;
    }

    alarm.addEventListener('pointerdown', function (e) {
      if (alarm.classList.contains('is-done') || alarm.classList.contains('is-dismissed')) return;
      drag = { x: e.clientX, y: e.clientY, dx: 0, dy: 0 };
      alarm.setPointerCapture(e.pointerId);
      alarm.style.transition = 'none';
    });

    alarm.addEventListener('pointermove', function (e) {
      if (!drag) return;
      drag.dx = e.clientX - drag.x;
      drag.dy = e.clientY - drag.y;
      var dx = drag.dx;
      var dy = Math.min(0, drag.dy);
      alarm.style.transform = 'translate(' + dx + 'px,' + dy + 'px) rotate(' + (dx / 30) + 'deg)';
      alarm.style.borderColor = dx > 40 ? 'rgba(95,184,101,.55)' : dy < -40 ? 'var(--border)' : 'var(--border)';
    });

    function endDrag() {
      if (!drag) return;
      var dx = drag.dx, dy = drag.dy;
      drag = null;
      alarm.style.transition = 'transform .28s cubic-bezier(.22,.61,.36,1), border-color .2s, background .25s, opacity .25s';
      alarm.style.transform = '';
      alarm.style.borderColor = '';
      if (dx > 90) {
        alarm.classList.add('is-done');
        setHint(t('f3.done'));
      } else if (dy < -90) {
        alarm.classList.add('is-dismissed');
        setHint(t('f3.dismissed'));
      } else {
        setHint(t('f3.idle'));
      }
    }

    alarm.addEventListener('pointerup', endDrag);
    alarm.addEventListener('pointercancel', endDrag);
    alarm.addEventListener('pointerleave', function () { if (drag) endDrag(); });

    if (alarmReset) {
      alarmReset.addEventListener('click', function () {
        alarm.classList.remove('is-done', 'is-dismissed');
        alarm.style.transform = '';
        setHint(t('f3.idle'));
      });
    }
  }

  /* ---------- 截图画廊 ---------- */
  var GALLERY = ['today', 'calendar', 'search', 'add', 'sync', 'settings', 'strong', 'perms', 'desktop'];
  var stageShot = doc.getElementById('stageShot');
  var stageDesktop = doc.getElementById('stageDesktop');
  var tabsBox = doc.getElementById('screenTabs');
  var activeShot = 'today';

  function shotLabel(key) {
    return t('screens.' + (key === 'desktop' ? 'desktop' : key));
  }

  function renderTabs() {
    if (!tabsBox) return;
    tabsBox.innerHTML = '';
    GALLERY.forEach(function (key) {
      var b = doc.createElement('button');
      b.type = 'button';
      b.className = 'tab' + (key === activeShot ? ' is-on' : '');
      b.textContent = shotLabel(key);
      b.setAttribute('role', 'tab');
      b.setAttribute('aria-selected', key === activeShot ? 'true' : 'false');
      b.addEventListener('click', function () { selectShot(key); });
      tabsBox.appendChild(b);
    });
  }

  function selectShot(key) {
    activeShot = key;
    renderTabs();
    var stage = doc.querySelector('.stage');
    // 用容器上的类切换：手机壳和电脑截图互斥，别让空容器把手机挤到左边。
    if (stage) stage.classList.toggle('is-desktop', key === 'desktop');
    if (key === 'desktop') return;
    if (stageShot) {
      stageShot.style.opacity = '0';
      setTimeout(function () {
        stageShot.src = 'assets/img/shot-' + key + '-' + currentLang() + '.jpg';
        stageShot.style.opacity = '1';
      }, 120);
    }
  }

  /* ---------- 灯箱 ---------- */
  var lightbox = doc.getElementById('lightbox');
  var lbImg = doc.getElementById('lbImg');
  var lbClose = doc.getElementById('lbClose');

  function openLightbox(src, wide) {
    if (!lightbox || !lbImg) return;
    lbImg.src = src;
    lbImg.classList.toggle('is-wide', !!wide);
    lightbox.hidden = false;
    doc.body.style.overflow = 'hidden';
  }
  function closeLightbox() {
    if (!lightbox) return;
    lightbox.hidden = true;
    doc.body.style.overflow = '';
  }

  if (lbClose) lbClose.addEventListener('click', closeLightbox);
  if (lightbox) {
    lightbox.addEventListener('click', function (e) {
      if (e.target === lightbox) closeLightbox();
    });
  }
  doc.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') closeLightbox();
  });

  var stagePhoneEl = doc.querySelector('.phone--stage');
  if (stagePhoneEl) {
    stagePhoneEl.addEventListener('click', function () {
      var src = stageShot ? stageShot.src : '';
      if (src) openLightbox(src, false);
    });
  }
  if (stageDesktop) {
    stageDesktop.addEventListener('click', function () { openLightbox(stageDesktop.src, true); });
  }

  var buyCard = doc.getElementById('buyCard');
  if (buyCard) {
    buyCard.addEventListener('click', function () {
      var img = doc.getElementById('afdianImg');
      if (img) openLightbox(img.src, true);
    });
  }

  /* ---------- 购买卡：跟随鼠标微微摇摆 ---------- */
  var canHover = window.matchMedia && window.matchMedia('(hover: hover)').matches;
  if (buyCard && canHover) {
    var MAX = 7;
    buyCard.addEventListener('pointermove', function (e) {
      var r = buyCard.getBoundingClientRect();
      var px = (e.clientX - r.left) / r.width - 0.5;
      var py = (e.clientY - r.top) / r.height - 0.5;
      buyCard.style.transform =
        'perspective(900px) rotateY(' + (px * MAX * 2).toFixed(2) + 'deg) rotateX(' +
        (-py * MAX * 2).toFixed(2) + 'deg) translateZ(6px) scale(1.012)';
    });
    buyCard.addEventListener('pointerleave', function () {
      buyCard.style.transform = '';
    });
  }

  /* ---------- 首屏光晕跟随鼠标 ---------- */
  var glow = doc.getElementById('heroGlow');
  var hero = doc.querySelector('.hero');
  if (glow && hero && canHover) {
    hero.addEventListener('pointermove', function (e) {
      var r = hero.getBoundingClientRect();
      var px = (e.clientX - r.left) / r.width - 0.5;
      var py = (e.clientY - r.top) / r.height - 0.5;
      glow.style.transform = 'translate(' + (px * 26).toFixed(1) + 'px,' + (py * 18).toFixed(1) + 'px)';
    });
    hero.addEventListener('pointerleave', function () { glow.style.transform = ''; });
  }

  /* ---------- 手机视差 ---------- */
  var heroVisual = doc.getElementById('heroVisual');
  if (heroVisual && canHover) {
    heroVisual.addEventListener('pointermove', function (e) {
      var phone = heroVisual.querySelector('.phone--hero');
      if (!phone) return;
      var r = heroVisual.getBoundingClientRect();
      var px = (e.clientX - r.left) / r.width - 0.5;
      var py = (e.clientY - r.top) / r.height - 0.5;
      phone.style.transform = 'perspective(1000px) rotateY(' + (px * 9).toFixed(2) + 'deg) rotateX(' + (-py * 7).toFixed(2) + 'deg)';
    });
    heroVisual.addEventListener('pointerleave', function () {
      var phone = heroVisual.querySelector('.phone--hero');
      if (phone) phone.style.transform = '';
    });
  }

  /* ---------- 首次进入补一次渲染 ---------- */
  renderSamples();
  renderParse();
  renderTabs();
})();
