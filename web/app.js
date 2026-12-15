const $ = (selector) => document.querySelector(selector);
const text = $('#text'),
  model = $('#model'),
  result = $('#result');
const icons = {
  code: 'm7 6-6 6 6 6m10-12 6 6-6 6M14 4l-4 16',
  github:
    'M9 22v-3.7c-3.2.8-4.5-1.3-4.5-1.3-.6-1.3-1.4-1.6-1.4-1.6 1.2-.4 2.2.9 2.2.9.9 1.4 2.4 1.1 3.7.6.1-.8.4-1.4.8-1.8C6.4 14.7 3 13.7 3 8.3c0-1.4.5-2.5 1.4-3.5-.2-.4-.6-1.9.1-3.5 0 0 1.1-.3 3.8 1.4a13.6 13.6 0 0 1 7.4 0c2.7-1.7 3.8-1.4 3.8-1.4.7 1.6.3 3.1.1 3.5.9 1 1.4 2.1 1.4 3.5 0 5.4-3.4 6.4-6.8 6.8.5.5.9 1.2.9 2.3V22',
  external: 'M6 18 18 6M6 6h12v12',
  trash: 'M3 6h18m-15 0 1 14a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1l1-14M9 6V3h6v3m-5 4v7m4-7v7',
  layers: 'm2 7 10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5',
  down: 'm6 9 6 6 6-6',
  right: 'm9 6 6 6-6 6',
  left: 'm15 6-6 6 6 6',
  close: 'm6 6 12 12M6 18 18 6',
  play: 'M6 4a1 1 0 0 1 1.5-.9l13 8a1 1 0 0 1 0 1.8l-13 8A1 1 0 0 1 6 20z',
  book: 'M12 6Q8 3 2 5v15q6-2 10 1 4-3 10-1V5q-6-2-10 1v15',
  wave: 'M2 12h3l3-8 4 16 4-13 2 5h4',
  table: 'M5 4h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V6q0-2 2-2ZM3 9h18M3 14.5h18M10 9v11',
  compare: 'M3 4h7v16H3zM14 4h7v16h-7z',
  braces: 'M9 3H7a2 2 0 0 0-2 2v5l-2 2 2 2v5a2 2 0 0 0 2 2h2m6-18h2a2 2 0 0 1 2 2v5l2 2-2 2v5a2 2 0 0 1-2 2h-2',
  copy: 'M10 8h9q2 0 2 2v9q0 2-2 2h-9q-2 0-2-2v-9q0-2 2-2ZM15 5V4q0-1-1-1H5Q3 3 3 5v9q0 1 1 1h1',
  info: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 11v5m0-9v.3',
  chat: 'M21.5 11.5c0 4.7-4.2 8.5-9.5 8.5-1.4 0-2.7-.3-3.8-.7L3 21l1.5-5C-1 7 8-1 17 4.3q4.5 2.4 4.5 7.2ZM8 11h.1m3.9 0h.1m3.9 0h.1',
  calendar: 'M5 5h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V7q0-2 2-2ZM7 3v4m10-4v4M3 10h18M8 14h2m4 0h2m-8 3h2',
  money: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM8 7l4 5 4-5m-4 5v5m-3-5h6m-6 3h6',
  hash: 'M5 9h16M3 15h16M11 4 7 20M17 4l-4 16',
  globe: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM2 12h20M12 2q-8 10 0 20 8-10 0-20Z',
  type: 'M3 7V4h18v3M12 4v16m-4 0h8',
  clock: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 6v6l4 2',
  train: 'M5 6q0-3 7-3t7 3v10q0 3-3 3H8q-3 0-3-3ZM5 7h14M5 12h14M8 16h1m6 0h1m-8 3-2 3m10-3 2 3',
  link: 'M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1m2 7a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1',
  check: 'm4 12 5 5L20 6',
};
function icon(name) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(svg.namespaceURI, 'path');
  path.setAttribute('d', icons[name]);
  svg.append(path);
  svg.classList.add('icon', name);
  return svg;
}
document.querySelectorAll('[data-icon]').forEach((i) => i.replaceWith(icon(i.dataset.icon)));
function el(tag, cls, ...content) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...content);
  return node;
}
function ja(tag, cls, ...content) {
  const node = el(tag, cls, ...content);
  node.lang = 'ja';
  return node;
}

const names = {
  readings_pitch: '假名读音 + 音调',
  prons_pitch: '实际发音 + 音调',
  readings: '假名读音',
  prons: '实际发音',
  tenji: '盲文用读音',
};
const types = ['日常日语', '时间日期', '数字量词', '外语与网址', '文本规范化', '读音对比'];
const examples = [
  [0, 'chat', '日常会话', '明日は東京に行きます。'],
  [1, 'calendar', '日期与时间', '2026/03/15 9:30に集合。'],
  [2, 'money', '金额与货币', 'この本は1,280円です。'],
  [2, 'hash', '数字与量词', 'りんごを2個、鉛筆を3本買った。'],
  [3, 'globe', '外来语与英文', 'GoogleでAIについて調べる。'],
  [4, 'type', '文本规范化', 'Ｔｏｋｙｏで　ｺｰﾋｰを飲む。'],
  [0, 'wave', '同音词与音调', '橋の端で箸を拾った。'],
  [5, 'train', '长音与助词', '東京へ旅行に行こう。'],
  [1, 'clock', '时间与时区', '会議は12:30 JSTに始まります。'],
  [2, 'hash', '分数与比例', '水の1/3を使い、比率は2:1です。'],
  [3, 'link', '网址与路径', 'https://example.com/2026/'],
  [5, 'book', '盲文用读音', '平成生まれの私は東京へ行く。'],
  [1, 'calendar', '日本年号', '令和6年4月1日に入社しました。'],
  [2, 'money', '外币与辅币', '£1.01'],
  [4, 'type', '圈号与半角假名', '①　ﾊﾟﾝ　　②　ｽｰﾌﾟ'],
  [3, 'globe', '多语种转写', 'Café、Москва、Αθήνα'],
  [5, 'wave', '拗音与促音', 'きょう、切手を買った。'],
  [0, 'train', '地名与路线', '新幹線で京都から大阪へ。'],
  [0, 'chat', '问句与停顿', 'こんにちは、元気ですか？'],
  [2, 'hash', '十六进制', '色の値は0xFFです。'],
  [1, 'calendar', '闰日与年月日', '2024-02-29は木曜日。'],
  [2, 'money', '小数与大额单位', '売上は2.5兆円を超えた。'],
  [4, 'type', '空白与全角字符', 'ＡＢＣ　　１２３　カタカナ'],
  [3, 'globe', '罗马字与缩写', 'MecariとNLPの勉強をします。'],
];
const category = $('#category');
types.forEach((type, i) => category.add(new Option(type, i)));
let page = 0;
function showExamples() {
  const list = examples.filter(([type]) => !category.value || type === Number(category.value));
  const pages = Math.ceil(list.length / 6);
  const buttons = list.slice(page * 6, page * 6 + 6).map(([type, symbol, title, sentence]) => {
    const label = el('span', 'sample-label', el('strong', '', title), ja('span', '', sentence));
    const item = el(
      'button',
      'sample type-' + type,
      el('span', 'sample-icon', icon(symbol)),
      label,
      icon('right'),
    );
    item.setAttribute('aria-pressed', text.value === sentence);
    item.onclick = () => {
      text.value = sentence;
      run();
      if (matchMedia('(max-width: 890px)').matches) $('#editor').scrollIntoView({ block: 'start' });
    };
    return item;
  });
  $('#examples').replaceChildren(...buttons);
  $('#prev').disabled = page === 0;
  $('#next').disabled = page >= pages - 1;
  $('#pages').replaceChildren(
    ...Array.from({ length: pages }, (_, i) => {
      const btn = el('button', '', String(i + 1));
      btn.setAttribute('aria-label', '第 ' + (i + 1) + ' 页示例');
      if (i === page) btn.setAttribute('aria-current', 'page');
      btn.onclick = () => {
        page = i;
        showExamples();
      };
      return btn;
    }),
  );
  $('.pagination').hidden = pages === 1;
}
category.onchange = () => {
  page = 0;
  showExamples();
};
$('#prev').onclick = () => {
  page--;
  showExamples();
};
$('#next').onclick = () => {
  page++;
  showExamples();
};
$('#browse').onclick = () => $('#library').scrollIntoView({ block: 'start' });

// The model supplies phrase starts and local downsteps, not acoustic F0.
// Derive a two-level drawing across all parts of each phrase.
function pitchContour(tokens) {
  let phrase = 0,
    offset = 0,
    drop = 0;
  return tokens.map((t) =>
    t.parts.flatMap((part) => {
      const a = part.accent;
      if (!a) {
        offset = 0;
        drop = 0;
        return part.moras.map((kana) => ({ kana }));
      }
      if (a.phrase_start || !offset) {
        phrase++;
        offset = 0;
        drop = 0;
      }
      if (a.downstep) drop = offset + a.downstep;
      return part.moras.map((kana) => {
        offset++;
        const high = offset === 1 ? drop === 1 : !drop || offset <= drop;
        return { kana, high, phrase };
      });
    }),
  );
}

const ns = 'http://www.w3.org/2000/svg';
function shape(tag, attrs) {
  const node = document.createElementNS(ns, tag);
  for (const [name, value] of Object.entries(attrs)) node.setAttribute(name, value);
  return node;
}
// Lay out the Japanese text first so the nodes also align after line wrapping.
function drawChart() {
  const chart = $('.chart'),
    svg = $('.pitch');
  if (!chart || !svg) return;
  const bounds = chart.getBoundingClientRect();
  const lines = [],
    dots = [];
  let prev;
  for (const label of chart.querySelectorAll('[data-phrase]')) {
    const box = label.getBoundingClientRect();
    const x = box.left - bounds.left + box.width / 2;
    const y = box.top - bounds.top;
    const high = label.classList.contains('high'),
      level = y + (high ? 8 : 36);
    const phrase = label.dataset.phrase;
    if (prev && Math.abs(y - prev.y) < 1) {
      if (prev.phrase === phrase) {
        lines.push(shape('line', { x1: prev.x, y1: prev.level, x2: x, y2: level }));
      } else {
        const split = (prev.x + x) / 2;
        lines.push(shape('line', { class: 'boundary', x1: split, y1: y + 1, x2: split, y2: y + 41 }));
      }
    }
    dots.push(shape('circle', { cx: x, cy: level, r: 4.4, class: high ? 'filled' : 'open' }));
    prev = { x, y, level, phrase };
  }
  svg.replaceChildren(...lines, ...dots);
}
const observer = new ResizeObserver(drawChart);
let katakana = false;
function kana(s) {
  return katakana ? s.replace(/[ぁ-ゖ]/g, (c) => String.fromCharCode(c.charCodeAt(0) + 96)) : s;
}
function plainReading(data) {
  return data.tokens.map((t) => (/^sil-|^∅$/.test(t.pronunciation) ? t.surface : t.pronunciation)).join('');
}
function mark(p) {
  return p.accent ? (p.accent.phrase_start ? '^' : '>') + p.accent.downstep : '';
}
function partText(t) {
  return t.parts.map((p) => p.pronunciation + mark(p)).join(' ');
}
function note(...content) {
  return el('p', 'note', icon('info'), el('span', '', ...content));
}
function renderReading(data) {
  const { tokens, has_pitch: pitch } = data;
  const mode = el('button', 'switch', '片假名', el('span', 'toggle'));
  mode.setAttribute('role', 'switch');
  mode.setAttribute('aria-checked', katakana);
  mode.onclick = () => {
    katakana = !katakana;
    render();
    $('.switch')?.focus({ preventScroll: true });
  };
  const legend = el('div', 'legend');
  if (pitch) {
    legend.append(
      el('span', 'high-key', '高音'),
      el('span', 'low-key', '低音'),
      el('span', 'split-key', '短语边界'),
    );
    const info = el('button', 'hint', icon('info'));
    const hint = '根据短语起点和下降位置绘制的高低音示意，不代表实测音高。点击词元可查看模型原始标记。';
    info.setAttribute('aria-label', hint);
    info.append(el('span', 'tip', hint));
    legend.append(info);
  } else {
    legend.append(el('span', '', data.output === 'tenji' ? '盲文转换前的假名读音' : '当前模型不预测音调'));
  }
  const chart = el('div', 'chart' + (pitch ? '' : ' flat'));
  if (pitch) chart.append(shape('svg', { class: 'pitch', 'aria-hidden': 'true' }));
  const contour = pitchContour(tokens);
  let total = 0;
  tokens.forEach((token, i) => {
    const row = ja('span', 'moras');
    total += contour[i].length;
    for (const { kana: s, high, phrase } of contour[i]) {
      const mora = el('span', 'mora' + (high ? ' high' : ''), kana(s));
      if (phrase) mora.dataset.phrase = phrase;
      row.append(mora);
    }
    if (!contour[i].length && !/^sil-|^∅$/.test(token.pronunciation)) row.append(token.pronunciation);
    const word = el('button', 'word', row, ja('span', 'surface', token.surface));
    word.title = token.surface + ' · ' + partText(token);
    word.setAttribute('aria-label', word.title + '，查看详情');
    word.onclick = () => {
      const active = word.classList.contains('selected');
      chart.querySelector('.selected')?.classList.remove('selected');
      if (!active) word.classList.add('selected');
      const box = $('#word-info');
      box.hidden = active;
      if (!active) box.replaceChildren(details(token));
    };
    chart.append(word);
  });
  const info = el('div', '');
  info.id = 'word-info';
  info.hidden = true;
  const attrs = el('div', 'attrs');
  attrs.append(el('div', 'attr', el('span', '', '完整读音'), ja('span', '', kana(plainReading(data)))));
  attrs.append(el('div', 'attr', el('span', '', '规范化'), ja('span', '', data.normalized)));
  const card = el('div', 'reading', el('div', 'line', legend, mode), chart, info, attrs);
  result.append(card);
  observer.observe(chart);
  drawChart();
  const count = el('span', 'stats', tokens.length + ' 个词元 · ' + total + ' 个音拍');
  attrs.lastChild.append(count);
}
function details(t) {
  const box = el('div', 'detail');
  const title = el(
    'div',
    'detail-title',
    ja('b', '', t.surface),
    ja('span', '', t.pronunciation),
    el('span', 'range', '字节 [' + t.start + ', ' + t.end + ')'),
  );
  if (t.kind) title.append(el('code', 'kind', t.kind));
  box.append(title);
  t.parts.forEach((p, i) => {
    const desc = el(
      'div',
      'part',
      el('span', '', '片段 ' + (i + 1)),
      ja('b', '', p.spelling || '—'),
      ja('span', '', p.moras.join(' · ') || p.pronunciation),
    );
    if (p.accent) {
      desc.append(
        el('code', 'mark', mark(p)),
        el(
          'span',
          '',
          (p.accent.phrase_start ? '新短语' : '延续') +
            ' · ' +
            (p.accent.downstep ? '第 ' + p.accent.downstep + ' 拍后下降' : '无下降'),
        ),
      );
    }
    box.append(desc);
  });
  return box;
}
function renderTokens(data) {
  const normalized = el('div', 'norm', el('span', '', '规范化'), ja('span', '', current.text));
  if (current.text !== data.normalized)
    normalized.append(icon('right'), ja('span', 'changed', data.normalized));
  else normalized.append(el('small', '', '无变化'));
  const rows = el('div', 'token-list', normalized);
  for (const t of data.tokens) rows.append(details(t));
  rows.append(note('字节范围以规范化后的 UTF-8 文本为准。^ 表示新短语，> 表示延续，数字表示片段内下降位置。'));
  result.append(rows);
}
function renderCompare() {
  const box = el('div', 'comparison');
  for (const m of models) {
    const data = cache.get(m.id);
    const row = el('div', 'comparison-row');
    const button = el('button', 'model-link', names[m.id], icon('right'));
    button.title = '查看该模型的分析结果';
    button.onclick = () => {
      model.value = m.id;
      view = 'reading';
      run();
    };
    row.append(button);
    if (data?.error) row.append(el('p', 'failure', data.error));
    else if (data) {
      const reading = ja('div', '', plainReading(data) || '无可达路径');
      if (m.has_pitch) reading.append(ja('small', '', data.tokens.map(partText).join('　')));
      row.append(reading);
    } else row.append(el('span', 'muted', '分析中…'));
    box.append(row);
  }
  box.append(
    note('读音保留假名拼写，发音反映长音和助词的实际读法，盲文模型输出转换前的读音。点击模型名可切换。'),
  );
  result.append(box);
}

let models = [],
  limit = 500,
  view = 'reading',
  current,
  pending;
const copyLabels = {
  reading: '复制完整读音',
  tokens: '复制分词表格',
  compare: '复制五个模型的结果',
  json: '复制 JSON',
};
const cache = new Map();
const messages = {
  TextTooLong: '输入超过字数上限，请缩短文本。',
  InvalidDecimal: '无法解析这个小数，请检查数字和单位。',
  IcuUnavailable: '当前服务未安装 ICU，无法处理这段文本。',
  UnknownModel: '找不到所选模型。',
};
function status(online) {
  $('#status').textContent = online ? '服务在线' : '连接中断';
  $('#status').className = online ? 'online' : 'offline';
}
async function request(path, options = {}) {
  let response;
  try {
    response = await fetch(path, options);
  } catch (err) {
    if (options.signal?.aborted) throw err;
    status(false);
    throw new Error('无法连接本地分析服务，请检查服务后重试。');
  }
  status(true);
  const json = await response.json();
  if (!response.ok) throw new Error(messages[json.error] || '分析失败 · ' + json.error);
  return json;
}
function updateInput() {
  const n = Array.from(text.value).length;
  $('#count').textContent = n + ' / ' + limit;
  $('#count').classList.toggle('failure', n > limit);
  $('#clear').disabled = !n;
  $('#run').disabled = n > limit || !text.value.trim();
  const dirty = current && text.value !== current.text;
  $('#notice').hidden = !dirty && n <= limit;
  $('#notice').textContent =
    n > limit ? '输入超过字数上限，请缩短文本。' : '文本已修改，点击「开始分析」更新下方结果。';
  for (const item of document.querySelectorAll('.sample'))
    item.setAttribute('aria-pressed', item.querySelector('[lang]').textContent === text.value);
}
function render() {
  observer.disconnect();
  const data = cache.get(model.value);
  const busy = current && (!data || (view === 'compare' && models.some((m) => !cache.has(m.id))));
  result.setAttribute('aria-busy', !!busy);
  result.replaceChildren();
  for (const tab of document.querySelectorAll('[data-view]'))
    tab.setAttribute('aria-pressed', tab.dataset.view === view);
  $('#copy').disabled = !data || !!data.error || !!busy;
  $('#copy').title = copyLabels[view];
  $('#copy').setAttribute('aria-label', copyLabels[view]);
  if (!current) result.append(el('div', 'empty', '输入日语或点击示例，查看分析结果。'));
  else if (view === 'compare' && models.length) renderCompare();
  else if (busy) result.append(el('div', 'empty', '正在分析…'));
  else if (data.error) result.append(el('div', 'empty failure', data.error));
  else if (view === 'json') result.append(el('pre', 'json', JSON.stringify(data, null, 2)));
  else if (!data.tokens.length) result.append(el('div', 'empty', '模型未找到可用的分词路径。'));
  else if (view === 'tokens') renderTokens(data);
  else renderReading(data);
}
async function run() {
  pending?.abort();
  pending = new AbortController();
  const { signal } = pending;
  const sentence = text.value;
  if (!current || current.text !== sentence) cache.clear();
  if (!sentence.trim() || Array.from(sentence).length > limit) {
    current = null;
    render();
    updateInput();
    return;
  }
  current = { text: sentence };
  if (!models.length) {
    try {
      const catalog = await request('/api/models', { signal });
      if (signal.aborted) return;
      models = catalog.models;
      limit = catalog.max_chars;
      model.replaceChildren(...models.map((m) => new Option(names[m.id] || m.id, m.id)));
    } catch (err) {
      if (!signal.aborted) {
        cache.set(model.value, { error: err.message });
        render();
      }
      return;
    }
  }
  const ids = view === 'compare' ? models.map((m) => m.id) : [model.value];
  const needed = ids.filter((id) => !cache.has(id) || cache.get(id).error);
  needed.forEach((id) => cache.delete(id));
  updateInput();
  render();
  await Promise.all(
    needed.map(async (id) => {
      let data;
      try {
        data = await request('/api/analyze', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ text: sentence, model: id }),
          signal,
        });
      } catch (err) {
        data = { error: err.message };
      }
      if (!signal.aborted) cache.set(id, data);
    }),
  );
  if (needed.length && !signal.aborted) render();
}
$('#editor').onsubmit = (e) => {
  e.preventDefault();
  run();
};
$('#shortcut').textContent = /mac/i.test(navigator.platform) ? '⌘ + Enter' : 'Ctrl + Enter';
text.onkeydown = (e) => {
  if (e.key === 'Enter' && !e.isComposing && (e.ctrlKey || e.metaKey)) {
    e.preventDefault();
    run();
  }
};
text.oninput = () => {
  updateInput();
  if (!text.value.trim()) run();
};
model.onchange = run;
$('#clear').onclick = () => {
  text.value = '';
  run();
  text.focus();
};
for (const tab of document.querySelectorAll('[data-view]'))
  tab.onclick = () => {
    view = tab.dataset.view;
    run();
  };

let toastTimer;
async function copy(value) {
  let msg = '已复制到剪贴板';
  try {
    await navigator.clipboard.writeText(value);
  } catch {
    msg = '无法访问剪贴板，请手动复制。';
  }
  const toast = $('#toast');
  clearTimeout(toastTimer);
  ($('#docs').open ? $('#docs') : document.body).append(toast);
  toast.textContent = msg;
  toast.hidden = false;
  toastTimer = setTimeout(() => (toast.hidden = true), 1800);
}
$('#copy').onclick = () => {
  const data = cache.get(model.value);
  if (view === 'json') return copy(JSON.stringify(data, null, 2));
  if (view === 'compare')
    return copy(
      models.map((m) => [m.id, cache.get(m.id)?.tokens?.map(partText).join(' ') || '—'].join('\t')).join('\n'),
    );
  if (view === 'tokens')
    return copy(
      data.tokens
        .map((t) => [t.surface, t.pronunciation, t.kind || '', t.start, t.end, partText(t)].join('\t'))
        .join('\n'),
    );
  return copy(kana(plainReading(data)));
};
const quote = (s) => "'" + s.replaceAll("'", "'\\''") + "'";
function showMethod(method) {
  for (const tab of document.querySelectorAll('[data-method]'))
    tab.setAttribute('aria-pressed', tab.dataset.method === method);
  $('#http').hidden = method !== 'http';
  $('#native').hidden = method === 'http';
  if (method === 'http') return;
  const file = 'models/mecari_' + model.value + '.bin';
  if (method === 'cli') {
    $('#method-info').textContent =
      '在仓库根目录运行。首次使用前执行 bash tools/models.sh 下载模型。命令行按行分析，输出以 EOS 分隔。';
    $('#method-name').textContent = 'Shell';
    $('#snippet').textContent =
      "zig build -Doptimize=ReleaseFast\nprintf '%s\\n' " + quote(text.value) + ' | zig-out/bin/mecari ' + file;
    $('#method-foot').textContent =
      '每个词元占一行，包含表记和读音。音调模型还会输出带有 ^ 或 > 标记的读音片段。';
    return;
  }
  $('#method-info').textContent =
    '在 build.zig 中导入 mecari 模块。多个分析器可以共享一个模型，每个并发请求使用独立的 Analyzer。';
  $('#method-name').textContent = 'main.zig';
  const input = text.value.replace(
    /["\\\x00-\x1f]/g,
    (c) => '\\x' + c.charCodeAt(0).toString(16).padStart(2, '0'),
  );
  $('#snippet').textContent = [
    'const std = @import("std");',
    'const mecari = @import("mecari");',
    '',
    'pub fn main(init: std.process.Init) !void {',
    '    const a = std.heap.page_allocator;',
    '    var model = try mecari.Model.load(a, init.io, "' + file + '");',
    '    defer model.deinit();',
    '    var analyzer = mecari.Analyzer.init(a, &model);',
    '    defer analyzer.deinit();',
    '    const result = try analyzer.analyze("' + input + '");',
    '    for (result.tokens) |token| {',
    '        std.debug.print("{s}\\t{s}", .{token.surface, token.pronunciation});',
    '        for (token.parts) |part| {',
    '            var it = mecari.Moras.init(part.pronunciation);',
    '            while (it.next()) |m| std.debug.print(" {s}", .{m});',
    '            if (part.accent) |accent| std.debug.print("{f}", .{accent});',
    '        }',
    '        std.debug.print("\\n", .{});',
    '    }',
    '}',
  ].join('\n');
  $('#method-foot').textContent =
    '已有字节切片时可用 Model.init(a, bytes)，从指定目录加载时可用 Model.loadFromDir。结果只在下次分析或释放分析器之前有效。跨调用保留时用 var saved = try result.clone(a)，读取 saved.value 并用 defer saved.deinit() 释放。';
}
for (const tab of document.querySelectorAll('[data-method]'))
  tab.onclick = () => showMethod(tab.dataset.method);
$('#copy-code').onclick = () => copy($('#snippet').textContent);

$('#api').onclick = () => {
  showMethod('http');
  const dialog = $('#docs');
  const input = { text: text.value, model: model.value };
  const body = quote(JSON.stringify(input));
  $('#request').textContent =
    "curl '" + location.origin + "/api/analyze' \\\n  -H 'Content-Type: application/json' \\\n  -d " + body;
  const data = current?.text === text.value && cache.get(model.value);
  $('#response').textContent = data ? JSON.stringify(data, null, 2) : '请先分析当前输入。';
  $('#copy-json').disabled = !data;
  $('#model-doc').replaceChildren(...models.map((m) => el('div', '', el('code', '', m.id), names[m.id])));
  dialog.showModal();
  dialog.scrollTop = 0;
};
$('#copy-request').onclick = () => copy($('#request').textContent);
$('#copy-json').onclick = () => copy($('#response').textContent);
$('#close').onclick = () => $('#docs').close();
$('#docs').onclick = (e) => {
  if (e.target === $('#docs')) {
    const r = e.target.getBoundingClientRect();
    if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)
      e.target.close();
  }
};

showExamples();
updateInput();
await run();
