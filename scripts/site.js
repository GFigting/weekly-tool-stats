(function () {
  const grid = document.getElementById('tool-grid');
  const input = document.getElementById('tool-search');
  const clear = document.getElementById('clear-search');
  const count = document.getElementById('result-count');
  const empty = document.getElementById('empty-state');
  const filters = [...document.querySelectorAll('.category-option')];
  const sort = document.getElementById('sort-select');
  const views = [...document.querySelectorAll('.view-toggle')];
  if (!grid || !input || !sort) return;

  const PAGE_SIZE = 60;
  const MAX_RETRIES = 2;
  const RETRY_DELAY = 700;

  // 复用生成站点时写入的版本号，让预加载与脚本请求命中同一份缓存
  const scriptTag = document.querySelector('script[src*="site.js"]');
  const scriptQuery = scriptTag ? String(scriptTag.src || '').split('?')[1] || '' : '';
  const catalogUrl = scriptQuery
    ? `catalog.json?${/^[^=]+=/.test(scriptQuery) ? scriptQuery : `v=${scriptQuery}`}`
    : 'catalog.json';

  const state = {
    rows: [],
    icons: {},
    todayIcon: '',
    weekIcon: '',
    ready: false,
    pending: null,
    attempts: 0,
    category: '*',
    query: '',
    sort: sort.value,
    view: 'list',
    page: 1,
    results: []
  };

  const norm = value => String(value || '').toLocaleLowerCase('zh-CN').replace(/[\u3000\s]+/g, ' ').trim();
  const terms = value => norm(value).split(/[\s,，。；;、|/]+/).filter(Boolean);
  const esc = value => String(value || '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));

  // ═════════ 收藏 / 已读：本机优先，可同步到私有 Gist ═════════
  const MARKS_KEY = 'weekly-tool-stats:marks:v2';
  const SYNC_KEY = 'weekly-tool-stats:sync:v1';
  const GIST_FILE = 'weekly-tool-stats-marks.json';

  // fav / read 存成 { issue号: 时间戳 }；0 表示取消（墓碑），合并时按时间戳取新。
  const marks = loadMarks();
  function loadMarks() {
    const empty = { fav: {}, read: {} };
    try {
      const v2 = JSON.parse(localStorage.getItem(MARKS_KEY) || 'null');
      if (v2 && v2.fav && v2.read) return { fav: { ...v2.fav }, read: { ...v2.read } };
      // 兼容上一版数组格式
      const v1 = JSON.parse(localStorage.getItem('weekly-tool-stats:marks:v1') || 'null');
      if (v1) {
        const now = Date.now();
        const out = { fav: {}, read: {} };
        (v1.fav || []).forEach(num => { out.fav[String(num)] = now; });
        (v1.read || []).forEach(num => { out.read[String(num)] = now; });
        return out;
      }
    } catch (error) {}
    return empty;
  }
  function saveMarks() {
    try { localStorage.setItem(MARKS_KEY, JSON.stringify(marks)); } catch (error) {}
  }
  const hasFav = num => (marks.fav[String(num)] || 0) > 0;
  const hasRead = num => (marks.read[String(num)] || 0) > 0;
  function setMark(kind, num, on) {
    const key = String(num);
    // 正数时间戳 = 选中；负数时间戳 = 取消（墓碑，绝对值参与新旧比较）
    marks[kind][key] = on ? Date.now() : -Date.now();
    saveMarks();
    scheduleSync();
  }
  function mergeMarks(remote) {
    let changed = false;
    ['fav', 'read'].forEach(kind => {
      const other = (remote && remote[kind]) || {};
      Object.keys(other).forEach(key => {
        const mine = Number(marks[kind][key]) || 0;
        const theirs = Number(other[key]) || 0;
        if (Math.abs(theirs) > Math.abs(mine)) { marks[kind][key] = theirs; changed = true; }
      });
    });
    if (changed) saveMarks();
    return changed;
  }
  function marksPayload() {
    return { fav: marks.fav, read: marks.read, updatedAt: new Date().toISOString(), source: location.host };
  }

  function syncMarkCounts() {
    const readCount = state.rows.filter(row => hasRead(row.num)).length;
    const favCount = state.rows.filter(row => hasFav(row.num)).length;
    document.querySelectorAll('[data-mark-count="fav"]').forEach(el => { el.textContent = String(favCount); });
    document.querySelectorAll('[data-mark-count="read"]').forEach(el => { el.textContent = String(readCount); });
    document.querySelectorAll('[data-mark-count="unread"]').forEach(el => { el.textContent = String(state.rows.length - readCount); });
  }

  // ── 同步配置与 Gist 通道
  const sync = (() => {
    try { return JSON.parse(localStorage.getItem(SYNC_KEY) || '{}') || {}; }
    catch (error) { return {}; }
  })();
  function saveSync() {
    try { localStorage.setItem(SYNC_KEY, JSON.stringify(sync)); } catch (error) {}
  }
  const gh = (path, init) => fetch(`https://api.github.com${path}`, {
    ...init,
    headers: {
      Accept: 'application/vnd.github+json',
      Authorization: `Bearer ${sync.token}`,
      'Content-Type': 'application/json',
      ...(init && init.headers)
    }
  });

  let syncTimer = null;
  let syncing = false;
  function setSyncStatus(text, kind) {
    const el = document.getElementById('sync-status');
    if (!el) return;
    el.textContent = text;
    el.dataset.state = kind || '';
  }
  function scheduleSync() {
    if (!sync.token) return;
    clearTimeout(syncTimer);
    syncTimer = setTimeout(() => { runSync({ silent: true }); }, 1500);
  }

  async function pullRemote() {
    if (!sync.gistId) return false;
    const res = await gh(`/gists/${sync.gistId}`);
    if (res.status === 404) throw new Error('Gist 不存在或无权访问');
    if (!res.ok) throw new Error(`读取失败 HTTP ${res.status}`);
    const data = await res.json();
    const file = data.files && data.files[GIST_FILE];
    if (!file) return false;
    let content = file.content;
    if (!content && file.raw_url) content = await (await fetch(file.raw_url)).text();
    if (!content) return false;
    return mergeMarks(JSON.parse(content));
  }

  async function pushRemote() {
    const body = JSON.stringify({
      description: 'ruanyf/weekly 工具库收藏与已读（自动同步）',
      public: false,
      files: { [GIST_FILE]: { content: JSON.stringify(marksPayload(), null, 2) } }
    });
    if (!sync.gistId) {
      const res = await gh('/gists', { method: 'POST', body });
      if (!res.ok) throw new Error(`创建 Gist 失败 HTTP ${res.status}`);
      const data = await res.json();
      sync.gistId = data.id;
      saveSync();
      return;
    }
    const res = await gh(`/gists/${sync.gistId}`, { method: 'PATCH', body });
    if (!res.ok) throw new Error(`写入 Gist 失败 HTTP ${res.status}`);
  }

  async function runSync(options) {
    const opts = options || {};
    if (syncing) return;
    if (!sync.token) { setSyncStatus('仅保存在本机', 'local'); return; }
    syncing = true;
    setSyncStatus('同步中…', 'busy');
    try {
      const pulled = await pullRemote();
      await pushRemote();
      const now = new Date();
      sync.lastSyncAt = now.toISOString();
      saveSync();
      setSyncStatus(`已同步 ${now.toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit' })}`, 'ok');
      if (pulled) { query(false); }
    } catch (error) {
      console.warn('同步失败', error);
      setSyncStatus(`同步失败：${error.message}`, 'error');
    } finally {
      syncing = false;
    }
  }

  function toCode() {
    const json = JSON.stringify({ fav: marks.fav, read: marks.read });
    return btoa(unescape(encodeURIComponent(json))).replace(/=+$/, '');
  }
  function fromCode(code) {
    const padded = String(code || '').trim().replace(/\s+/g, '');
    if (!padded) throw new Error('同步码为空');
    return JSON.parse(decodeURIComponent(escape(atob(padded))));
  }

  function buildSyncPanel() {
    const rail = document.querySelector('.category-rail');
    if (!rail || document.getElementById('sync-panel')) return;
    const panel = document.createElement('div');
    panel.id = 'sync-panel';
    panel.className = 'sync-panel';
    panel.innerHTML =
      '<div class="rail-title">我的同步</div>' +
      '<p class="sync-status" id="sync-status" data-state="local">仅保存在本机</p>' +
      '<details class="sync-config"><summary>连接 GitHub 同步</summary>' +
      '<label>Personal Token<input id="sync-token" type="password" placeholder="ghp_… 仅需 gist 权限" autocomplete="off"></label>' +
      '<label>Gist ID<input id="sync-gist" placeholder="留空自动创建"></label>' +
      '<button type="button" id="sync-connect" class="sync-btn">连接并同步</button>' +
      '<button type="button" id="sync-disconnect" class="sync-btn ghost">断开</button>' +
      '<p class="sync-hint">Token 只存在本机浏览器，用于读写你自己的私有 Gist。</p>' +
      '</details>' +
      '<div class="sync-actions"><button type="button" id="sync-now" class="sync-btn">立即同步</button>' +
      '<button type="button" id="sync-export" class="sync-btn ghost">导出</button>' +
      '<button type="button" id="sync-import-btn" class="sync-btn ghost">导入</button></div>' +
      '<input id="sync-import" type="file" accept="application/json" hidden>' +
      '<button type="button" id="sync-code-copy" class="sync-btn ghost wide">复制同步码</button>' +
      '<button type="button" id="sync-code-paste" class="sync-btn ghost wide">粘贴同步码</button>' +
      '<p class="sync-hint" id="sync-hint">跨设备：连接同一个 Gist，或复制同步码到另一台设备导入。</p>';
    rail.appendChild(panel);

    const tokenInput = panel.querySelector('#sync-token');
    const gistInput = panel.querySelector('#sync-gist');
    tokenInput.value = sync.token || '';
    gistInput.value = sync.gistId || '';

    panel.querySelector('#sync-connect').addEventListener('click', () => {
      const token = tokenInput.value.trim();
      if (!token) { setSyncStatus('请先填写 Token', 'error'); return; }
      sync.token = token;
      sync.gistId = gistInput.value.trim() || '';
      saveSync();
      runSync();
    });
    panel.querySelector('#sync-disconnect').addEventListener('click', () => {
      sync.token = '';
      sync.gistId = '';
      saveSync();
      tokenInput.value = '';
      gistInput.value = '';
      setSyncStatus('仅保存在本机', 'local');
    });
    panel.querySelector('#sync-now').addEventListener('click', () => runSync());
    panel.querySelector('#sync-export').addEventListener('click', () => {
      const blob = new Blob([JSON.stringify(marksPayload(), null, 2)], { type: 'application/json' });
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = `weekly-tool-marks-${new Date().toISOString().slice(0, 10)}.json`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 1000);
    });
    panel.querySelector('#sync-import-btn').addEventListener('click', () => panel.querySelector('#sync-import').click());
    panel.querySelector('#sync-import').addEventListener('change', async event => {
      const file = event.target.files && event.target.files[0];
      if (!file) return;
      try {
        const merged = mergeMarks(JSON.parse(await file.text()));
        scheduleSync();
        query(false);
        setSyncStatus(merged ? '已导入并合并' : '导入完成，无新记录', 'ok');
      } catch (error) { setSyncStatus('导入失败：文件格式不正确', 'error'); }
      event.target.value = '';
    });
    panel.querySelector('#sync-code-copy').addEventListener('click', async () => {
      const code = toCode();
      try {
        await navigator.clipboard.writeText(code);
        setSyncStatus('同步码已复制，可在另一台设备粘贴导入', 'ok');
      } catch (error) {
        window.prompt('复制下面的同步码：', code);
      }
    });
    panel.querySelector('#sync-code-paste').addEventListener('click', () => {
      const code = window.prompt('粘贴另一台设备复制的同步码：');
      if (!code) return;
      try {
        const merged = mergeMarks(fromCode(code));
        query(false);
        scheduleSync();
        setSyncStatus(merged ? '已合并同步码' : '同步码没有新的记录', 'ok');
      } catch (error) { setSyncStatus('同步码无效', 'error'); }
    });

    if (sync.token) {
      setSyncStatus(sync.lastSyncAt ? `已连接 · 上次 ${new Date(sync.lastSyncAt).toLocaleString('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' })}` : '已连接', 'ok');
    }
  }

  // ═════════ 卡片与列表 ═════════
  function cardHtml(row) {
    const badge = row.td
      ? `<span class="new-badge new-badge-today">${state.todayIcon}<span>今日新增</span></span>`
      : row.nw ? `<span class="new-badge">${state.weekIcon}<span>本周新增</span></span>` : '';
    const icon = state.icons[row.c] || '';
    const num = String(row.num);
    const isFav = hasFav(num);
    const isRead = hasRead(num);
    return `<article class="tool-card${isRead ? ' is-read' : ''}" data-category="${esc(row.c)}" data-new="${row.nw}" data-today="${row.td}" data-name="${esc(row.n)}" data-created="${esc(row.d)}" data-num="${esc(num)}">` +
      `<div class="card-top"><span class="tool-category">${icon}<span>${esc(row.k)}</span></span>` +
      `<a class="issue-link" href="${esc(row.i)}" target="_blank" rel="noopener" aria-label="查看 Issue ${esc(row.num)}">ISSUE #${esc(row.num)} ↗</a></div>` +
      `${badge}<h3>${esc(row.n)}</h3><div class="full-body">${row.b}</div>${row.l}` +
      `<div class="card-footer"><span class="tool-date">${esc(row.dl)}</span><span class="card-ops">` +
      `<button type="button" class="mark-btn fav-btn" data-act="fav" data-num="${esc(num)}" aria-pressed="${isFav}" title="收藏到本机">${isFav ? '★ 已收藏' : '☆ 收藏'}</button>` +
      `<button type="button" class="mark-btn read-btn" data-act="read" data-num="${esc(num)}" aria-pressed="${isRead}" title="标记为已读">${isRead ? '✓ 已读' : '标记已读'}</button>` +
      `<a class="card-action" href="${esc(row.i)}" target="_blank" rel="noopener" data-num="${esc(num)}">查看原始投稿 ↗</a></span></div></article>`;
  }

  function fetchCatalog() {
    state.attempts += 1;
    // credentials 与 <link rel=preload as=fetch> 的默认值对齐，避免预加载作废、二次下载。
    return fetch(catalogUrl, { credentials: 'include' })
      .then(res => { if (!res.ok) throw new Error(`catalog.json ${res.status}`); return res.json(); })
      .then(data => {
        state.icons = data.icons || {};
        state.todayIcon = data.todayIcon || '';
        state.weekIcon = data.weekIcon || '';
        state.rows = (data.rows || []).map(row => ({ ...row, s: norm(row.s) }));
        state.ready = true;
      });
  }

  function attemptLoad(retry) {
    return fetchCatalog().catch(error => {
      if (retry >= MAX_RETRIES) throw error;
      const next = retry + 1;
      if (count) count.textContent = `目录加载中…（重试 ${next}/${MAX_RETRIES}）`;
      console.warn('catalog.json 加载失败，准备重试', error);
      return new Promise(resolve => setTimeout(resolve, RETRY_DELAY * next)).then(() => attemptLoad(next));
    });
  }

  function load() {
    if (state.ready) return Promise.resolve();
    if (!state.pending) {
      state.pending = attemptLoad(0).catch(error => {
        // 终态失败后释放 pending，下一次交互可以重新发起加载
        state.pending = null;
        throw error;
      });
    }
    return state.pending;
  }

  function matches(row) {
    const q = terms(state.query);
    if (q.length && !q.every(term => row.s.includes(term))) return false;
    if (state.category === '*') return true;
    if (state.category === 'today') return !!row.td;
    if (state.category === 'new') return !!row.nw;
    if (state.category === 'fav') return hasFav(row.num);
    if (state.category === 'unread') return !hasRead(row.num);
    if (state.category === 'read') return hasRead(row.num);
    return row.c === state.category;
  }

  function compare(a, b) {
    if (state.sort === 'category') return a.c.localeCompare(b.c) || a.n.localeCompare(b.n, 'zh-CN');
    if (state.sort === 'newest') return String(b.d).localeCompare(String(a.d)) || a.n.localeCompare(b.n, 'zh-CN');
    return a.n.localeCompare(b.n, 'zh-CN') || String(b.d).localeCompare(String(a.d));
  }

  function pager() {
    let node = document.getElementById('catalog-pager');
    if (node) return node;
    node = document.createElement('nav');
    node.id = 'catalog-pager';
    node.className = 'catalog-pager';
    node.setAttribute('aria-label', '目录分页');
    node.innerHTML = '<button type="button" data-go="prev">上一页</button>' +
      '<label class="pager-jump">第 <input type="number" min="1" step="1" inputmode="numeric" aria-label="跳转页码"> 页</label>' +
      '<span data-role="info"></span>' +
      '<button type="button" data-go="next">下一页</button>';
    grid.after(node);
    node.addEventListener('click', event => {
      const button = event.target.closest('button[data-go]');
      if (!button || button.disabled) return;
      goPage(state.page + (button.dataset.go === 'next' ? 1 : -1));
    });
    const jump = node.querySelector('input');
    jump.addEventListener('change', event => {
      const value = parseInt(event.target.value, 10);
      if (Number.isFinite(value)) goPage(value);
    });
    jump.addEventListener('keydown', event => {
      if (event.key !== 'Enter') return;
      event.preventDefault();
      const value = parseInt(event.target.value, 10);
      if (Number.isFinite(value)) goPage(value);
    });
    return node;
  }

  function goPage(page) {
    state.page = page;
    paint();
    const top = document.getElementById('directory');
    if (top) window.scrollTo({ top: top.offsetTop, behavior: 'smooth' });
  }

  function paint() {
    const totalPages = Math.max(1, Math.ceil(state.results.length / PAGE_SIZE));
    state.page = Math.min(Math.max(1, state.page), totalPages);
    const start = (state.page - 1) * PAGE_SIZE;
    grid.innerHTML = state.results.slice(start, start + PAGE_SIZE).map(cardHtml).join('');
    grid.classList.toggle('list-view', state.view === 'list');

    const node = pager();
    const prev = node.querySelector('[data-go="prev"]');
    const next = node.querySelector('[data-go="next"]');
    const jump = node.querySelector('input');
    prev.disabled = state.page <= 1;
    next.disabled = state.page >= totalPages;
    jump.max = String(totalPages);
    jump.value = String(state.page);
    node.querySelector('[data-role="info"]').textContent = `${state.page} / ${totalPages} 页`;

    const filtered = state.query !== '' || state.category !== '*';
    count.textContent = filtered
      ? `筛选出 ${state.results.length} 个项目 · 第 ${state.page} 页`
      : `共 ${state.results.length} 个项目 · 第 ${state.page} 页`;
    clear.disabled = !filtered;
    empty.style.display = state.results.length ? 'none' : 'block';
    syncMarkCounts();
  }

  function query(resetPage) {
    if (resetPage) state.page = 1;
    if (!state.ready && count) count.textContent = '目录加载中…';
    load().then(() => {
      state.results = state.rows.filter(matches).sort(compare);
      paint();
    }).catch(error => {
      if (count) count.textContent = '目录数据加载失败，请打开年度完整目录';
      console.error(error);
    });
  }

  // 收藏 / 已读按钮（事件委托，重绘后仍有效）
  grid.addEventListener('click', event => {
    const button = event.target.closest('button.mark-btn');
    if (!button) {
      // 点「查看原始投稿」顺手记为已读
      const link = event.target.closest('a.card-action');
      if (link && link.dataset.num) { setMark('read', link.dataset.num, true); }
      return;
    }
    const kind = button.dataset.act;
    const num = button.dataset.num;
    const next = !(kind === 'fav' ? hasFav(num) : hasRead(num));
    setMark(kind, num, next);
    if (kind === 'fav') {
      button.setAttribute('aria-pressed', String(next));
      button.textContent = next ? '★ 已收藏' : '☆ 收藏';
    } else {
      button.setAttribute('aria-pressed', String(next));
      button.textContent = next ? '✓ 已读' : '标记已读';
      const card = button.closest('.tool-card');
      if (card) card.classList.toggle('is-read', next);
    }
    syncMarkCounts();
    if (state.category === 'fav' || state.category === 'read' || state.category === 'unread') query(false);
  });

  let timer;
  input.addEventListener('input', () => {
    clearTimeout(timer);
    timer = setTimeout(() => { state.query = input.value; query(true); }, 150);
  }, true);
  input.addEventListener('keydown', event => {
    if (event.key === 'Escape') { input.value = ''; state.query = ''; query(true); }
  }, true);
  clear.addEventListener('click', () => {
    input.value = '';
    state.query = '';
    state.category = '*';
    filters.forEach(button => button.setAttribute('aria-pressed', button.dataset.filter === '*' ? 'true' : 'false'));
    query(true);
    input.focus();
  }, true);
  sort.addEventListener('change', () => { state.sort = sort.value; query(true); }, true);
  filters.forEach(button => button.addEventListener('click', () => {
    state.category = button.dataset.filter;
    filters.forEach(item => item.setAttribute('aria-pressed', item === button ? 'true' : 'false'));
    query(true);
  }, true));
  views.forEach(button => button.addEventListener('click', () => {
    state.view = button.dataset.view;
    views.forEach(item => item.setAttribute('aria-pressed', item === button ? 'true' : 'false'));
    grid.classList.toggle('list-view', state.view === 'list');
  }, true));

  buildSyncPanel();
  query(false);
  if (sync.token) runSync({ silent: true });
  window.addEventListener('storage', event => {
    if (event.key !== MARKS_KEY || !event.newValue) return;
    try {
      const incoming = JSON.parse(event.newValue);
      if (mergeMarks(incoming)) { query(false); }
      else { query(false); }
    } catch (error) {}
  });
})();
