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
  const pageSize = 120;
  let all = [];
  let category = '*';
  let view = 'list';
  let page = 1;
  let loaded = false;

  function matches(row, query) {
    const catOk = category === '*' || (category === 'today' ? row.isToday === 'true' : category === 'new' ? row.isNew === 'true' : row.categoryId === category);
    return catOk && (!query || row.search.toLocaleLowerCase().includes(query));
  }
  function sorted(rows) {
    const mode = sort.value;
    return rows.sort((a, b) => mode === 'category'
      ? a.categoryId.localeCompare(b.categoryId) || a.name.localeCompare(b.name, 'zh-CN')
      : mode === 'newest'
        ? (b.created || '').localeCompare(a.created || '') || a.name.localeCompare(b.name, 'zh-CN')
        : a.name.localeCompare(b.name, 'zh-CN'));
  }
  let loading = null;
  function ensureData() {
    if (loaded) return Promise.resolve();
    if (!loading) loading = fetch('catalog.json').then(response => response.json()).then(rows => { all = rows; loaded = true; });
    return loading;
  }
  async function renderAfterData() { await ensureData(); render(); }
  function render() {
    const query = input.value.trim().toLocaleLowerCase();
    const matched = sorted(all.filter(row => matches(row, query)));
    const pages = Math.max(1, Math.ceil(matched.length / pageSize));
    page = Math.min(page, pages);
    const visible = matched.slice(0, page * pageSize);
    grid.innerHTML = visible.map(row => row.html).join('');
    grid.classList.toggle('list-view', view === 'list');
    count.textContent = query || category !== '*' ? `显示 ${visible.length} / ${matched.length} 个项目` : `共 ${all.length} 个项目 · 已加载 ${visible.length}`;
    clear.disabled = !query && category === '*';
    empty.style.display = matched.length ? 'none' : 'block';
    let more = document.getElementById('load-more');
    if (!more) {
      more = document.createElement('button');
      more.id = 'load-more';
      more.type = 'button';
      more.className = 'load-more';
      grid.after(more);
    }
    if (visible.length < matched.length) {
      more.hidden = false;
      more.textContent = `加载更多（剩余 ${matched.length - visible.length} 项）`;
    } else {
      more.hidden = true;
    }
    more.onclick = () => { page += 1; render(); };
  }
  function reset() {
    input.value = '';
    category = '*';
    page = 1;
    filters.forEach(button => button.setAttribute('aria-pressed', button.dataset.filter === '*' ? 'true' : 'false'));
    if (loaded) render();
  }
  input.addEventListener('input', () => { page = 1; renderAfterData().catch(() => { count.textContent = '目录数据加载失败，请打开年度完整目录'; }); }, true);
  clear.addEventListener('click', () => { reset(); input.focus(); }, true);
  sort.addEventListener('change', () => { page = 1; renderAfterData().catch(() => {}); }, true);
  filters.forEach(button => button.addEventListener('click', () => {
    category = button.dataset.filter;
    page = 1;
    filters.forEach(x => x.setAttribute('aria-pressed', x === button ? 'true' : 'false'));
    renderAfterData().catch(() => {});
  }, true));
  views.forEach(button => button.addEventListener('click', () => {
    view = button.dataset.view;
    views.forEach(x => x.setAttribute('aria-pressed', x === button ? 'true' : 'false'));
    grid.classList.toggle('list-view', view === 'list');
  }, true));
})();
