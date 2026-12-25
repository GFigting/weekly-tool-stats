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

  function cardHtml(row) {
    const badge = row.td
      ? `<span class="new-badge new-badge-today">${state.todayIcon}<span>今日新增</span></span>`
      : row.nw ? `<span class="new-badge">${state.weekIcon}<span>本周新增</span></span>` : '';
    const icon = state.icons[row.c] || '';
    return `<article class="tool-card" data-category="${esc(row.c)}" data-new="${row.nw}" data-today="${row.td}" data-name="${esc(row.n)}" data-created="${esc(row.d)}">` +
      `<div class="card-top"><span class="tool-category">${icon}<span>${esc(row.k)}</span></span>` +
      `<a class="issue-link" href="${esc(row.i)}" target="_blank" rel="noopener" aria-label="查看 Issue ${esc(row.num)}">ISSUE #${esc(row.num)} ↗</a></div>` +
      `${badge}<h3>${esc(row.n)}</h3><div class="full-body">${row.b}</div>${row.l}` +
      `<div class="card-footer"><span class="tool-date">${esc(row.dl)}</span>` +
      `<a class="card-action" href="${esc(row.i)}" target="_blank" rel="noopener">查看原始投稿 ↗</a></div></article>`;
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
    if (state.category === 'today' && !row.td) return false;
    if (state.category === 'new' && !row.nw) return false;
    if (state.category !== '*' && state.category !== 'today' && state.category !== 'new' && row.c !== state.category) return false;
    const q = terms(state.query);
    return q.length === 0 || q.every(term => row.s.includes(term));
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

  query(false);
})();
