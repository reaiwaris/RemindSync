/* =========================================================
   RemindSync 官网 · 一句话识别（简化演示）
   规则思路与应用内一致：本地正则 + 日期算术，不联网。
   这里只做「读出时间 / 标签 / 优先级 / 重复规则 / 提前量」，
   并且只在有把握时才出手，认不准宁可留白。
   ========================================================= */

(function (global) {
  'use strict';

  var CN_NUM = {
    '零': 0, '〇': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
    '六': 6, '七': 7, '八': 8, '九': 9, '十': 10
  };

  // 中文数字转阿拉伯数字（0-99）
  function cnToNum(s) {
    if (!s) return null;
    if (/^\d+$/.test(s)) return parseInt(s, 10);
    if (s.indexOf('十') === -1) {
      if (s.length > 1 && /^[零〇一二两三四五六七八九]+$/.test(s)) {
        var v = 0;
        for (var i = 0; i < s.length; i++) {
          if (CN_NUM[s.charAt(i)] == null) return null;
          v = v * 10 + CN_NUM[s.charAt(i)];
        }
        return v;
      }
      return CN_NUM[s] != null ? CN_NUM[s] : null;
    }
    var parts = s.split('十');
    var head = parts[0] === '' ? 1 : CN_NUM[parts[0]];
    var tail = parts[1] === '' ? 0 : CN_NUM[parts[1]];
    if (head == null || tail == null) return null;
    return head * 10 + tail;
  }

  function pad(n) { return n < 10 ? '0' + n : '' + n; }

  function fmtDateTime(d) {
    var now = new Date();
    var sameDay = d.getFullYear() === now.getFullYear() &&
                  d.getMonth() === now.getMonth() &&
                  d.getDate() === now.getDate();
    var tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
    var isTomorrow = d.getFullYear() === tomorrow.getFullYear() &&
                     d.getMonth() === tomorrow.getMonth() &&
                     d.getDate() === tomorrow.getDate();
    var time = pad(d.getHours()) + ':' + pad(d.getMinutes());
    if (sameDay) return '今天 ' + time;
    if (isTomorrow) return '明天 ' + time;
    return (d.getMonth() + 1) + '月' + d.getDate() + '日 ' + time;
  }

  var DATE_WORDS = [
    { re: /大后天/, days: 3 },
    { re: /后天/, days: 2 },
    { re: /明天|明日/, days: 1 },
    { re: /今天|今日/, days: 0 },
    { re: /昨天|昨日/, days: -1 }
  ];

  var PERIOD_RE = /(凌晨|早上|早晨|清晨|中午|下午|午后|傍晚|晚上|夜里|夜晚|深夜)/;

  var UNIT_MIN = {
    '分钟': 1, '分': 1, '钟头': 1,
    '小时': 60, '时': 60,
    '天': 1440
  };

  var WEEK_IDX = { '一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '日': 0, '天': 0 };

  function cleanTitle(s) {
    var t = s.replace(/\s+/g, ' ').trim();
    // 反复剥掉开头/结尾的虚词与标点
    var prev;
    do {
      prev = t;
      t = t.replace(/^[ \t,，。.、:：;；!！?？的]+/, '');
      t = t.replace(/[ \t,，。.、:：;；!！?？的]+$/, '');
      t = t.replace(/^(提醒我|提醒|记得|别忘了)/, '');
    } while (t !== prev && t.length);
    return t.trim();
  }

  function parse(text) {
    var src = String(text || '').trim();
    if (!src) return null;

    var fields = [];
    var hits = [];
    var rest = src;

    /**
     * 取出一个片段：从 rest 里摘掉它，并把结果登记成字段 / 高亮。
     * fn 返回 false 表示「没把握」，这一段保持原样留在标题里。
     */
    function take(re, fn, kind) {
      var m = rest.match(re);
      if (!m) return false;
      var token = m[0];
      var res = fn(m, token);
      if (!res) return false;
      rest = rest.replace(token, ' ');
      var k = kind || res.kind || 'meta';
      if (res.hit) hits.push({ text: res.hit, kind: k });
      if (res.also) {
        for (var i = 0; i < res.also.length; i++) {
          if (!res.also[i]) continue;
          rest = rest.replace(res.also[i], ' ');
          hits.push({ text: res.also[i], kind: k });
        }
      }
      if (res.field) fields.push(res.field);
      return true;
    }

    /* ---- 1. 提前量（先抽，免得「提前 10 分钟」被当成时间本体）---- */
    take(/提前\s*(\d+|[一二两三四五六七八九十]+)\s*(分钟|分|小时|钟头|天)/, function (m) {
      var n = cnToNum(m[1]);
      var unit = UNIT_MIN[m[2]];
      if (n == null || unit == null) return false;
      var mins = n * unit;
      return {
        hit: m[0],
        field: {
          k: '提醒提前',
          v: mins >= 60 ? fmtLead(mins / 60, '小时') : fmtLead(mins, '分钟'),
          kind: 'time'
        }
      };
    }, 'time');

    /* ---- 2. 优先级 ---- */
    take(/(紧急|重要|急事|别忘|一定要)/, function (m) {
      return { hit: m[0], field: { k: '优先级', v: '高', kind: 'pri' } };
    }, 'pri');
    take(/(不急|慢慢看|有空再|随便|低优先)/, function (m) {
      return { hit: m[0], field: { k: '优先级', v: '低', kind: 'low' } };
    }, 'low');

    /* ---- 3. 标签 ---- */
    var tagRe = /#([^\s#，。！？,!?;；]+)/g;
    var tags = [];
    var tm;
    while ((tm = tagRe.exec(rest)) !== null) tags.push(tm[1]);
    if (tags.length) {
      rest = rest.replace(/#([^\s#，。！？,!?;；]+)/g, ' ');
      tags.forEach(function (t) {
        hits.push({ text: '#' + t, kind: 'tag' });
        fields.push({ k: '标签', v: t, kind: 'tag' });
      });
    }

    /* ---- 4. 重复规则 ---- */
    take(/(每天|每日|每周一至周五|工作日|每个工作日|每周[一二三四五六日天]|每周|每月|每年)/, function (m) {
      var token = m[1];
      var text = token;
      var wm = token.match(/每周([一二三四五六日天])/);
      if (wm) text = '每周' + wm[1];
      else if (/工作日|周一至周五/.test(token)) text = '周一至周五';
      return { hit: token, field: { k: '重复', v: text, kind: 'meta' } };
    }, 'meta');

    /* ---- 5. 绝对日期（11月9日 / 11 月 9 日）---- */
    take(/(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?/, function (m) {
      var mo = parseInt(m[1], 10), day = parseInt(m[2], 10);
      if (mo < 1 || mo > 12 || day < 1 || day > 31) return false;
      var now = new Date();
      var d = new Date(now.getFullYear(), mo - 1, day);
      if (d < new Date(now.getFullYear(), now.getMonth(), now.getDate())) {
        d = new Date(now.getFullYear() + 1, mo - 1, day);
      }
      return { hit: m[0], field: { k: '日期', v: mo + '月' + day + '日', kind: 'meta' } };
    }, 'meta');

    /* ---- 6. 月底 ---- */
    take(/月底|月末/, function (m) {
      var now = new Date();
      var d = new Date(now.getFullYear(), now.getMonth() + 1, 0);
      return { hit: m[0], field: { k: '日期', v: '月底（' + (d.getMonth() + 1) + '月' + d.getDate() + '日）', kind: 'meta' } };
    }, 'meta');

    /* ---- 7. 钟点后 = 时长（两点后取件 → 现在 + 2 小时）---- */
    take(/(\d+|[一二两三四五六七八九十]+)\s*点\s*(后|以后)/, function (m) {
      // 「下午三点后」有明确的时段词，交给下面的钟点规则处理
      var before = rest.slice(0, m.index);
      if (PERIOD_RE.test(before.slice(-2))) return false;
      var n = cnToNum(m[1]);
      if (n == null || n > 24) return false;
      var d = new Date(Date.now() + n * 60 * 60000);
      return { hit: m[0], field: { k: '到期', v: fmtDateTime(d), kind: 'time' } };
    }, 'time');

    /* ---- 8. 相对时长 ----
       只在「句首」或「后面跟着后」时才敢认：
       中文习惯把时长写在动作后面（「拉伸 20分钟」），那是做事要多久，
       不是什么时候做——猜错一个截止时间比没有时间更糟。 */
    var relDone = false;
    take(/(\d+|[一二两三四五六七八九十]+)?\s*(个)?\s*(半小时|一刻钟|钟头|小时|分钟|分)(后|以后)?/, function (m, token) {
      var atStart = m.index === 0 || /^\s*$/.test(rest.slice(0, m.index));
      var hasAfter = !!m[4];
      if (!atStart && !hasAfter) return false;

      var unit = m[3];
      var n = m[1] == null ? 1 : cnToNum(m[1]);
      if (n == null) return false;

      var mins;
      if (unit === '半小时') {
        mins = m[2] === '个' ? n * 60 + 30 : 30;
      } else if (unit === '一刻钟') {
        mins = 15 * (m[1] == null ? 1 : n);
      } else if (unit === '小时' || unit === '钟头') {
        mins = n * 60;
      } else {
        mins = n;
      }
      var d = new Date(Date.now() + mins * 60000);
      return { hit: token.trim(), field: { k: '到期', v: fmtDateTime(d), kind: 'time' } };
    }, 'time');

    /* ---- 9. 「一会儿 / 稍后 / 待会」---- */
    if (!fields.some(function (f) { return f.k === '到期'; })) {
      take(/一会儿|稍后|待会|等会儿/, function (m) {
        var d = new Date(Date.now() + 30 * 60000);
        return { hit: m[0], field: { k: '到期', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');
    }

    /* ---- 10. 钟点（明天九点 / 下午三点半 / 三点一刻）---- */
    if (!fields.some(function (f) { return f.k === '到期'; })) {
      var clockRe = new RegExp(
        '(凌晨|早上|早晨|清晨|中午|下午|午后|傍晚|晚上|夜里|夜晚|深夜)?\\s*' +
        '(\\d{1,2}|[一二两三四五六七八九十]+)\\s*(点|时)\\s*(?!后)' +
        '(半|一刻|三刻|\\d{1,2}分|\\d{1,2}钟)?'
      );
      take(clockRe, function (m, token) {
        var period = m[1];
        var hh = cnToNum(m[2]);
        if (hh == null || hh > 24) return false;

        var mm = 0;
        var tail = m[4];
        if (tail === '半') mm = 30;
        else if (tail === '一刻') mm = 15;
        else if (tail === '三刻') mm = 45;
        else if (tail) {
          var n2 = cnToNum(tail.replace(/[分钟钟]$/, ''));
          if (n2 == null || n2 > 59) return false;
          mm = n2;
        }

        if (period) {
          if (/下午|午后|傍晚|晚上|夜里|夜晚|深夜|中午/.test(period) && hh < 12) hh += 12;
          else if (/凌晨/.test(period) && hh === 12) hh = 0;
          else if (!/下午|午后|傍晚|晚上|夜里|夜晚|深夜|中午|凌晨/.test(period) && hh <= 6) hh += 12;
        } else if (hh <= 6) {
          hh += 12; // 「九点开会」这种：早上/上午的钟点
        }

        var now = new Date();
        var also = [];
        var hasDate = false;
        var dayOff = null;

        for (var j = 0; j < DATE_WORDS.length; j++) {
          var dw = DATE_WORDS[j];
          var dm = rest.match(dw.re);
          if (dm) {
            dayOff = dw.days;
            hasDate = true;
            also.push(dm[0]);
            break;
          }
        }

        var wk = rest.match(/([这本下])?(?:周|星期|礼拜)([一二三四五六日天])/);
        var targetDow = null;
        if (wk) {
          targetDow = WEEK_IDX[wk[2]];
          if (wk[1] === '下') targetDow = (targetDow + 7) % 7;
          also.push(wk[0]);
        }

        var d = new Date(now.getFullYear(), now.getMonth(), now.getDate(), hh, mm, 0, 0);
        if (hasDate) {
          d.setDate(d.getDate() + dayOff);
        } else if (targetDow != null) {
          var delta = (targetDow - d.getDay() + 7) % 7;
          if (delta === 0) delta = 7;
          d.setDate(d.getDate() + delta);
        } else if (d.getTime() <= Date.now()) {
          d.setDate(d.getDate() + 1); // 今天这个点已经过了 → 明天
        }

        return {
          hit: token.trim(),
          also: also,
          field: { k: '到期', v: fmtDateTime(d), kind: 'time' }
        };
      }, 'time');
    }

    /* ---- 11. 英文（tomorrow at 9am / in 2 hours）---- */
    if (!fields.some(function (f) { return f.k === '到期'; })) {
      take(/tomorrow(?:\s+at\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?/i, function (m) {
        var now = new Date();
        var d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, 9, 0);
        if (m[1]) {
          var hh = parseInt(m[1], 10);
          var mm = m[2] ? parseInt(m[2], 10) : 0;
          if (/pm/i.test(m[3] || '') && hh < 12) hh += 12;
          if (/am/i.test(m[3] || '') && hh === 12) hh = 0;
          d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, hh, mm);
        }
        return { hit: m[0], field: { k: '到期', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');
    }
    if (!fields.some(function (f) { return f.k === '到期'; })) {
      take(/in\s+(\d+|an?)\s*(hour|hours|hr|minute|minutes|min|mins)\b/i, function (m) {
        var n = /^\d+$/.test(m[1]) ? parseInt(m[1], 10) : 1;
        var mins = /^(min|mins|minute|minutes)$/i.test(m[2]) ? n : n * 60;
        var d = new Date(Date.now() + mins * 60000);
        return { hit: m[0], field: { k: '到期', v: fmtDateTime(d), kind: 'time' } };
      }, 'time');
    }

    /* ---- 12. 清理标题 ---- */
    var title = cleanTitle(rest);
    if (!title) title = src;

    return { title: title, hits: hits, fields: fields };
  }

  function fmtLead(n, unit) {
    var v = n;
    if (unit === '小时' && v >= 60) v = Math.round(v / 60 * 10) / 10;
    var s = (v % 1 === 0) ? '' + v : '' + (Math.round(v * 10) / 10);
    return s + unit;
  }

  global.RemindParse = { parse: parse, cnToNum: cnToNum, fmtDateTime: fmtDateTime };
})(typeof window !== 'undefined' ? window : globalThis);
