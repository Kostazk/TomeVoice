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
    const kind = row.tagName + '>' + mark.tagName;
    if (!kinds.has(kind)) kinds.set(kind, []);
    kinds.get(kind).push({ row, time, at: seconds(time), words, known: !!row.closest(tvRow) });
  }

  // The run of rising times with the most said in it. A list of other videos,
  // or of a video's parts, goes up too: but in minutes, with few words to each.
  let best = null;
  const weigh = (run) => {
    if (!run.length) return;
    const count = run.reduce((n, r) => n + r.words.split(' ').length, 0);
    if (!run[0].known) {
      const steps = run.slice(1).map((r, i) => r.at - run[i].at).sort((a, b) => a - b);
      const minutes = (run[run.length - 1].at - run[0].at) / 60;
      if (run.length < 8 || steps[steps.length >> 1] > 30 || count / Math.max(1, minutes) < 20) return;
    }
    if (!best || count > best.count) best = { run, count };
  };
  for (const all of kinds.values()) {
    let run = [];
    for (const r of all) {
      if (run.length && r.at < run[run.length - 1].at) {
        weigh(run);
        run = [];
      }
      run.push(r);
    }
    weigh(run);
  }
  if (!best) return null;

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
      if (name && name.length <= 200) out.push([true, '', name]);
    }
  };
  go(list);
  return out;
}

// The button that shows it: by the name of what holds it now, or by what it
// says, in the languages YouTube speaks.
function tvTranscriptButton() {
  const now = document.querySelector('ytd-video-description-transcript-section-renderer button');
  if (now) return now;
  const says = new RegExp('trans{1,2}[ck]r[iy]|trascri|μεταγραφ|p[rř]epis|prijepis|препис|átirat|текст видео|текстов|' +
    'транскри|إظهار النص|תמליל|ترانویسی|ट्रांसक्रिप्ट|文字起こし|스크립트|转文字|轉錄|chép lời', 'i');
  return [...document.querySelectorAll('button, [role="button"]')].find((b) => {
    const label = (b.getAttribute('aria-label') || '') + ' ' + (b.textContent || '');
    return label.length < 120 && says.test(label);
  }) || null;
}

// The page as the app takes it, once all of the transcript is on it: the same
// rows as when it was last looked at. Until then, whether its button is there;
// it is pressed once for each [asking], as pressing it again would close it,
// and not at all without one.
function tvLook(asking) {
  const found = tvTranscript(document.body);
  if (!found || window.tvRows !== found.length) {
    window.tvRows = found ? found.length : 0;
    const button = found ? null : tvTranscriptButton();
    if (button && asking && window.tvAsking !== asking) {
      window.tvAsking = asking;
      button.click();
    }
    return JSON.stringify({ asked: !!(found || button) });
  }
  document.querySelectorAll('video').forEach((v) => v.pause());
  const out = document.implementation.createHTMLDocument(document.title);
  const body = out.createElement('article');
  body.setAttribute('data-tv-transcript', '');
  for (const [heading, time, words] of found) {
    const p = out.createElement(heading ? 'h2' : 'p');
    p.setAttribute('data-at', time);
    p.textContent = words;
    body.appendChild(p);
  }
  out.body.appendChild(body);
  return JSON.stringify({ url: location.href, html: out.documentElement.outerHTML });
}
