// What is said in a video, read off the page that shows it. Sites rename the
// parts of their pages, and whatever goes by those names stops working: so a
// transcript is known here by its shape. It is a list whose rows each begin
// with a time, the times going up, with the words said then beside them; and
// what stands in the list without a time is the name of the part it is over.

// The rows as they are called now: only a help, for a transcript too short to
// tell by its shape.
const tvRow = 'transcript-segment-view-model, ytd-transcript-segment-renderer';

// The transcript in [root], as [heading, time, words] of each row, or null.
function tvTranscript(root) {
  const clock = /^(?:(\d{1,2}):)?(\d{1,3}):([0-5]\d)$/;
  const seconds = (t) => {
    const m = clock.exec(t);
    return (m[1] || 0) * 3600 + m[2] * 60 + +m[3];
  };
  const textOf = (e) => (e.textContent || '').replace(/\s+/g, ' ').trim();
  // "9 minutes, 23 seconds" beside 9:23, for those who cannot see it: the same
  // numbers, in words.
  const spelled = (t, time) => {
    const said = (t.match(/\d+/g) || []).map(Number);
    if (!said.length || t.length > 60) return false;
    const parts = time.split(':').map(Number);
    const same = (a) => a.length === said.length && a.every((n, i) => n === said[i]);
    return same(parts) || same(parts.filter((n) => n > 0)) || (seconds(time) === 0 && same([0]));
  };
  // What [row] says beside [mark], its time. The first of it may be the time
  // in words: left out when something else is said.
  const wordsOf = (row, mark, time) => {
    const parts = [];
    let label = null;
    const go = (e) => {
      for (const c of e.childNodes) {
        if (c === mark) continue;
        if (c.nodeType === 3) {
          if (c.nodeValue.trim()) parts.push(c.nodeValue);
        } else if (c.nodeType === 1) {
          if (label === null && !parts.length && spelled(textOf(c), time)) label = textOf(c);
          else go(c);
        }
      }
    };
    go(row);
    return (parts.length ? parts.join('') : label || '').replace(/\s+/g, ' ').trim();
  };

  // Every time on the page with words beside it, by what holds it.
  const kinds = new Map();
  const times = new Map();
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  for (let n = walk.nextNode(); n; n = walk.nextNode()) {
    const time = n.nodeValue.trim();
    if (!clock.test(time)) continue;
    let mark = n.parentElement;
    while (mark.parentElement && textOf(mark.parentElement) === time) mark = mark.parentElement;
    let row = mark.parentElement;
    if (!row || row === root) continue;
    let words = wordsOf(row, mark, time);
    for (let up = 0; !words && up < 3 && row.parentElement && row.parentElement !== root; up++) {
      row = row.parentElement;
      words = wordsOf(row, mark, time);
    }
    if (!words) continue;
    times.set(row, (times.get(row) || 0) + 1);
    const kind = row.tagName + '>' + mark.tagName;
    if (!kinds.has(kind)) kinds.set(kind, []);
    kinds.get(kind).push({ row, time, at: seconds(time), words, known: !!row.closest(tvRow) });
  }

  // The run of rising times with the most said in it. A list of other videos,
  // or of a video's parts, goes up too: but in minutes, with few words to each.
  // And a comment may name many moments: but all in the one row.
  let best = null;
  const weigh = (run) => {
    if (!run.length) return;
    const count = run.reduce((n, r) => n + r.words.split(' ').length, 0);
    if (!run[0].known) {
      const steps = run.slice(1).map((r, i) => r.at - run[i].at).sort((a, b) => a - b);
      const minutes = (run[run.length - 1].at - run[0].at) / 60;
      if (run.length < 8 || steps[steps.length >> 1] > 30 || count / Math.max(1, minutes) < 40) return;
    }
    if (!best || count > best.count) best = { run, count };
  };
  for (const all of kinds.values()) {
    let run = [];
    for (const r of all) {
      if (times.get(r.row) > 1) continue;
      if (run.length && r.at < run[run.length - 1].at) {
        weigh(run);
        run = [];
      }
      run.push(r);
    }
    weigh(run);
  }
  if (!best) return null;
  // The same words before each, for those who cannot see it ("Current
  // transcript segment: ").
  const lead = (/^[^:]{3,60}:\s+/.exec(best.run[0].words) || [''])[0];
  if (lead && best.run.length > 2 && best.run.every((r) => r.words.startsWith(lead))) {
    for (const r of best.run) r.words = r.words.slice(lead.length);
  }

  // The list the rows are in, and what else is in it.
  const rows = new Map(best.run.map((r) => [r.row, r]));
  const last = best.run[best.run.length - 1].row;
  let list = best.run[0].row.parentElement;
  while (list.parentElement && !list.contains(last)) list = list.parentElement;
  const over = new Set([list]);
  for (const r of rows.keys()) {
    for (let e = r; e && !over.has(e); e = e.parentElement) over.add(e);
  }
  const out = [];
  const go = (e) => {
    if (rows.has(e)) {
      const r = rows.get(e);
      out.push([false, r.time, r.words]);
    } else if (over.has(e)) {
      for (const c of e.children) go(c);
    } else {
      const name = textOf(e);
      // A picture of a site's own type is a letter of no language.
      if (name.length <= 200 && /[\p{L}\p{N}]/u.test(name)) out.push([true, '', name]);
    }
  };
  go(list);
  return out;
}

// The first of [all] that is on the page to be seen, or null.
const tvSeen = (all) => [...all].find((e) => e.getClientRects().length > 0) || null;

// The button that shows it: by the name of what holds it now, or by what it
// says, in the languages YouTube speaks. There are two, and one to be seen is
// better than one folded away.
function tvTranscriptButton() {
  const now = document.querySelectorAll('ytd-video-description-transcript-section-renderer button');
  if (now.length) return tvSeen(now) || now[0];
  const says = new RegExp('trans{1,2}[ck]r[iy]|trascri|μεταγραφ|p[rř]epis|prijepis|препис|átirat|текст видео|текстов|' +
    'транскри|إظهار النص|תמליל|ترانویسی|ट्रांसक्रिप्ट|文字起こし|스크립트|转文字|轉錄|chép lời', 'i');
  const said = [...document.querySelectorAll('button, [role="button"]')].filter((b) => {
    const label = (b.getAttribute('aria-label') || '') + ' ' + (b.textContent || '');
    return label.length < 120 && says.test(label);
  });
  return tvSeen(said) || said[0] || null;
}

// The captions the page's own video has, in the web's own way: a file for each
// language, named beside it. Read once for a video, and kept in window.tvFile.
// It is the one in the language that is spoken, as far as the page tells: what
// a machine heard is in it, and so are captions, where subtitles are for those
// who speak another.
function tvAskFile() {
  if (window.tvFile !== undefined) return;
  const base = (t) => (t.srclang || '').split('-')[0].toLowerCase();
  const all = [...document.querySelectorAll('video track')]
    .filter((t) => /^(captions|subtitles)$/.test(t.kind) && /^(https?|blob):/.test(t.src));
  if (!all.length) return;
  window.tvFile = '';
  const machine = (t) => /\bauto/i.test(t.srclang + ' ' + t.label);
  const heard = all.find(machine);
  const written = all.filter((t) => !machine(t));
  const page = (document.documentElement.lang || '').split('-')[0].toLowerCase();
  const track = (heard && (written.find((t) => base(t) === base(heard)) || heard)) ||
    all.find((t) => t.kind === 'captions') || all.find((t) => base(t) === page) || all.find((t) => t.default) || all[0];
  const video = window.tvVideo;
  fetch(track.src).then((r) => (r.ok ? r.text() : '')).then((said) => {
    if (window.tvVideo === video && /\d\s*-->\s*\d/.test(said)) window.tvFile = said;
  }).catch(() => {});
}

// What the app is given: a page of one [tag], known by its [mark], that [fill]
// puts the words in.
function tvPage(tag, mark, fill) {
  document.querySelectorAll('video').forEach((v) => v.pause());
  const out = document.implementation.createHTMLDocument(document.title);
  const body = out.createElement(tag);
  body.setAttribute(mark, '');
  fill(out, body);
  out.body.appendChild(body);
  return JSON.stringify({ url: location.href, html: out.documentElement.outerHTML });
}

// The page as the app takes it, once all of the transcript is on it: the same
// as when it was last looked at. Until then, whether its button is there; it is
// pressed once for each [asking], as pressing it again would close it. When it
// is [late], that is left to the reader, and the button brought where it is seen.
function tvLook(asking, late) {
  const found = tvTranscript(document.body);
  const all = found ? JSON.stringify(found) : '';
  // YouTube goes from one video to the next on the same page, and shows what is
  // said in the last one a while longer.
  const video = new URLSearchParams(location.search).get('v') || location.pathname;
  if (window.tvVideo !== video) {
    window.tvLeft = window.tvVideo ? window.tvAll : '';
    window.tvVideo = video;
    window.tvAll = '';
    window.tvAsking = window.tvShown = null;
    window.tvFile = undefined;
    window.tvLooks = 0;
  }
  tvAskFile();
  window.tvLooks++;
  if (!all || all === window.tvLeft || all !== window.tvAll) {
    window.tvAll = all;
    const button = found ? null : tvTranscriptButton();
    // With no transcript to show, or none shown after a few looks, its
    // captions are what is said.
    if (!found && window.tvFile && (!button || window.tvLooks > 6)) {
      return tvPage('pre', 'data-tv-captions', (out, body) => (body.textContent = window.tvFile));
    }
    if (button && window.tvAsking !== asking) {
      window.tvAsking = asking;
      button.click();
    }
    if (!found && late && !window.tvShown) {
      window.tvShown = true;
      // It is under what is written of the video, which is folded up.
      const more = tvSeen(document.querySelectorAll('#description #expand'));
      if (more) more.click();
      setTimeout(() => {
        const at = tvTranscriptButton();
        if (at) at.scrollIntoView({ block: 'center' });
      }, 600);
    }
    return JSON.stringify({ asked: !!(found || button) });
  }
  return tvPage('article', 'data-tv-transcript', (out, body) => {
    for (const [heading, time, words] of found) {
      const p = out.createElement(heading ? 'h2' : 'p');
      p.setAttribute('data-at', time);
      p.textContent = words;
      body.appendChild(p);
    }
  });
}
