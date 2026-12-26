(() => {
  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  const state = {
    settings: {
      themeMode: 'system',
      systemDark: true,
      accent: '#7CC4FA',
      startPage: 'home',
      quality: '4K',
      autoNext: true,
      volume: 1,
      muted: false,
      playbackRate: 1,
      prefAudioLang: 'RU',
      prefAudioName: '',
      prefSubLang: '',
      prefSubName: '',
      downloadDir: '',
      mirror: '',
      mirrors: [],
      recentSearches: [],
      isAuthenticated: false,
    },
    downloadsList: [],
    user: null,
    genres: null,
    countries: null,
    route: 'home',
    routeParams: {},
    renderSeq: 0,
    historyStack: [],
    forwardStack: [],
    itemCache: new Map(),
    heroIndex: 0,
    heroTimer: null,
    authPollTimer: null,
    authCodeData: null,
  };

  const ROUTE_CATALOG = {
    movies: { title: 'Фильмы', type: 'movie' },
    serials: { title: 'Сериалы', type: 'serial' },
    cartoons: { title: 'Мультфильмы', type: 'movie', genre: 23 },
    anime: { title: 'Аниме', type: 'serial', genre: 25 },
    '4k': { title: 'Фильмы 4K', type: '4k', quality: '4k' },
    doc: { title: 'Документальные фильмы', type: 'documovie' },
    docserials: { title: 'Документальные сериалы', type: 'docuserial' },
    tvshows: { title: 'ТВ-шоу', type: 'tvshow' },
    concerts: { title: 'Концерты', type: 'concert' },
  };

  // ---- Utilities ----
  function esc(str) {
    return String(str ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function toast(msg) {
    const box = $('#toast-container');
    if (!box) return;
    const el = document.createElement('div');
    el.className = 'toast';
    el.textContent = msg;
    box.appendChild(el);
    setTimeout(() => {
      el.style.opacity = '0';
      el.style.transition = 'opacity 0.25s ease';
      setTimeout(() => el.remove(), 260);
    }, 2600);
  }

  function fmtTime(sec) {
    sec = Math.max(0, Math.floor(sec || 0));
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    const s = sec % 60;
    const pad = (n) => String(n).padStart(2, '0');
    return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
  }

  function isDarkHex(hex) {
    const clean = (hex || '').replace('#', '');
    if (clean.length !== 6) return true;
    const r = parseInt(clean.slice(0, 2), 16);
    const g = parseInt(clean.slice(2, 4), 16);
    const b = parseInt(clean.slice(4, 6), 16);
    return (r * 299 + g * 587 + b * 114) < 138000;
  }

  function fmtBytes(bytes) {
    bytes = Number(bytes || 0);
    if (bytes < 1024) return `${bytes} Б`;
    const units = ['КБ', 'МБ', 'ГБ', 'ТБ'];
    let u = -1;
    do {
      bytes /= 1024;
      u += 1;
    } while (bytes >= 1024 && u < units.length - 1);
    return `${bytes.toFixed(u >= 2 ? 2 : 1)} ${units[u]}`;
  }

  function toFileUrl(p) {
    const norm = String(p || '').replace(/\\/g, '/');
    const encoded = norm.split('/').map((seg, i) => (i === 0 && /^[A-Za-z]:$/.test(seg) ? seg : encodeURIComponent(seg))).join('/');
    return norm.startsWith('/') ? `file://${encoded}` : `file:///${encoded}`;
  }

  function shortLang(lang, label) {
    const mapCode = {
      EN: 'EN', ENG: 'EN',
      RU: 'RU', RUS: 'RU',
      UK: 'UK', UKR: 'UK', UA: 'UK',
      DE: 'DE', DEU: 'DE', GER: 'DE',
      FR: 'FR', FRA: 'FR', FRE: 'FR',
      JA: 'JA', JPN: 'JA', JAP: 'JA',
      ES: 'ES', SPA: 'ES',
      IT: 'IT', ITA: 'IT',
      KO: 'KO', KOR: 'KO',
      ZH: 'ZH', CHI: 'ZH', ZHO: 'ZH',
      PL: 'PL', POL: 'PL',
      TR: 'TR', TUR: 'TR',
    };
    const low = (label || '').toLowerCase();
    // KinoPub HLS manifests often tag Original/English tracks with lang="ru", so trust explicit label markers first
    if (/(^|[\s(,./-])(ориг|orig|англ|eng|english)([\s),./-]|$)/i.test(low)) return 'EN';
    if (/(^|[\s(,./-])(укр|ukr)([\s),./-]|$)/i.test(low)) return 'UK';
    if (lang && lang !== 'und') {
      const raw = lang.split(/[-_]/)[0].trim().toUpperCase();
      if (mapCode[raw]) return mapCode[raw];
      if (raw.length >= 2 && raw.length <= 3) return raw;
    }
    if (/рус|rus|дубл|озвуч|проф|любит|lostfilm|hdrezka|кубик|rhs|tvshows|red head|jaskier|newstudio/.test(low)) return 'RU';
    if (/анг|eng|ориг|orig/.test(low)) return 'EN';
    if (/укр|ukr/.test(low)) return 'UK';
    if (/нем|ger|deu/.test(low)) return 'DE';
    if (/фра|fra|fre/.test(low)) return 'FR';
    if (/япо|jpn|jap/.test(low)) return 'JA';
    if (/исп|spa|esp/.test(low)) return 'ES';
    if (/кор|kor/.test(low)) return 'KO';
    return 'RU';
  }

  function isSerialType(item) {
    const t = item?.type || '';
    return Boolean(item?.seasons?.length || t === 'serial' || t === 'docuserial' || t === 'tvshow');
  }

  function copyTitleAndToast(text) {
    window.kino.copyText(text).then(() => toast('Скопировано в буфер обмена')).catch(() => {});
  }

  // ---- Custom Right-Click Context Menu ----
  function closeContextMenu() {
    const menu = $('#context-menu');
    if (menu) menu.classList.add('hidden');
  }

  function showContextMenu(x, y, entries, headerTitle = '') {
    const menu = $('#context-menu');
    if (!menu) return;
    const visible = entries.filter(Boolean);
    if (!visible.length) return;

    let html = headerTitle ? `<div class="ctx-header">${esc(headerTitle)}</div>` : '';
    visible.forEach((entry, idx) => {
      if (entry === 'sep') {
        html += '<div class="ctx-sep"></div>';
        return;
      }
      html += `
        <button class="ctx-item ${entry.danger ? 'danger' : ''}" data-ctx-idx="${idx}">
          <span class="ctx-ico">${esc(entry.icon || '•')}</span>
          <span class="ctx-lbl">${esc(entry.label)}</span>
          ${entry.hint ? `<span class="ctx-hint">${esc(entry.hint)}</span>` : ''}
        </button>
      `;
    });

    menu.innerHTML = html;
    menu.classList.remove('hidden');

    const mw = menu.offsetWidth || 240;
    const mh = menu.offsetHeight || 200;
    const left = Math.max(8, Math.min(x, window.innerWidth - mw - 10));
    const top = Math.max(8, Math.min(y, window.innerHeight - mh - 10));
    menu.style.left = `${left}px`;
    menu.style.top = `${top}px`;

    $$('[data-ctx-idx]', menu).forEach((btn) => {
      btn.addEventListener('click', async (ev) => {
        ev.stopPropagation();
        const item = visible[Number(btn.dataset.ctxIdx)];
        closeContextMenu();
        if (item && typeof item.action === 'function') {
          await item.action();
        }
      });
    });
  }

  // ---- Theme System ----
  function applyTheme() {
    const mode = state.settings.themeMode || 'system';
    const isLight = mode === 'light' || (mode === 'system' && !state.settings.systemDark);
    document.body.setAttribute('data-theme', isLight ? 'light' : 'dark');

    let acc = state.settings.accent || (isLight ? '#1D7BE8' : '#7CC4FA');
    if (isLight && (acc.toUpperCase() === '#7CC4FA' || acc.toUpperCase() === '#E2E6EC')) {
      acc = '#1D7BE8';
    } else if (!isLight && acc.toUpperCase() === '#1D7BE8') {
      acc = '#7CC4FA';
    }
    document.documentElement.style.setProperty('--accent', acc);
    document.documentElement.style.setProperty('--on-accent', isDarkHex(acc) ? '#FFFFFF' : '#0A0C10');
    document.documentElement.style.setProperty('--accent-soft', isLight ? `${acc}20` : `${acc}2A`);

    const iconEl = $('#theme-cycle-icon');
    const lblEl = $('#theme-cycle-label');
    if (mode === 'system') {
      iconEl.textContent = '◐';
      lblEl.textContent = 'Авто';
    } else if (mode === 'light') {
      iconEl.textContent = '☀';
      lblEl.textContent = 'Светлая';
    } else {
      iconEl.textContent = '☾';
      lblEl.textContent = 'Тёмная';
    }
  }

  async function cycleTheme() {
    const order = ['system', 'light', 'dark'];
    const cur = state.settings.themeMode || 'system';
    const next = order[(order.indexOf(cur) + 1) % order.length];
    state.settings = { ...state.settings, ...(await window.kino.saveSettings({ themeMode: next })) };
    applyTheme();
  }

  // ---- Navigation ----
  function updateNavButtons() {
    $('#btn-back')?.classList.toggle('hidden', state.historyStack.length === 0);
    $('#btn-forward')?.classList.toggle('hidden', state.forwardStack.length === 0);
  }

  function navigate(route, params = {}, pushHistory = true) {
    closeContextMenu();
    if (pushHistory && state.route) {
      state.historyStack.push({ route: state.route, params: state.routeParams || {} });
      if (state.historyStack.length > 40) state.historyStack.shift();
      state.forwardStack = [];
    }
    state.route = route;
    state.routeParams = params;
    if (state.heroTimer) {
      clearInterval(state.heroTimer);
      state.heroTimer = null;
    }

    $$('.nav-item').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.route === route);
    });
    updateNavButtons();

    const vp = $('#viewport');
    vp.scrollTop = 0;
    renderRoute(route, params);
  }

  function goBack() {
    if (!state.historyStack.length) return;
    state.forwardStack.push({ route: state.route, params: state.routeParams || {} });
    const prev = state.historyStack.pop();
    navigate(prev.route, prev.params, false);
    updateNavButtons();
  }

  function goForward() {
    if (!state.forwardStack.length) return;
    state.historyStack.push({ route: state.route, params: state.routeParams || {} });
    const next = state.forwardStack.pop();
    navigate(next.route, next.params, false);
    updateNavButtons();
  }

  function isStaleRender(seq) {
    return typeof seq === 'number' && seq !== state.renderSeq;
  }

  async function renderRoute(route, params) {
    const seq = ++state.renderSeq;
    const vp = $('#viewport');
    vp.innerHTML = '<div class="loader-center"><div class="loader-dot"></div><div>Загрузка…</div></div>';
    try {
      if (route === 'home') return await renderHome(vp, seq);
      if (route === 'watching') return await renderWatching(vp, seq);
      if (route === 'bookmarks') return await renderBookmarks(vp, seq);
      if (route === 'history') return await renderHistory(vp, seq);
      if (route === 'downloads') return await renderDownloads(vp, seq);
      if (route === 'collections') return await renderCollections(vp, seq);
      if (route === 'collection') return await renderCollectionDetail(vp, params, seq);
      if (route === 'search') return await renderSearch(vp, params, seq);
      if (route === 'detail') return await renderDetail(vp, params, seq);
      if (route === 'settings') return await renderSettings(vp);
      if (ROUTE_CATALOG[route]) return await renderCatalog(vp, { ...ROUTE_CATALOG[route], ...params }, seq);
      return await renderHome(vp, seq);
    } catch (err) {
      if (isStaleRender(seq)) return;
      if (err && String(err.message || err).includes('авторизац')) {
        showAuthOverlay();
        return;
      }
      vp.innerHTML = `<div class="loader-center"><div>Ошибка загрузки: ${esc(err?.message || err)}</div><button class="glass-pill" id="retry-route">Повторить</button></div>`;
      $('#retry-route')?.addEventListener('click', () => renderRoute(route, params));
    }
  }

  // ---- Card Factories & Rail Enhancement ----
  function cacheItems(items) {
    for (const it of (items || [])) {
      if (it && it.id) state.itemCache.set(Number(it.id), it);
    }
  }

  function posterCardHtml(item, extraAttrs = '', boxExtraHtml = '') {
    if (item?.id) state.itemCache.set(Number(item.id), item);
    const poster = item.posters?.medium || item.posters?.big || item.posters?.small || '';
    const is4k = Number(item.quality) >= 2160 || String(item.quality || '').toLowerCase().includes('4k');
    const kpBadge = item.kinopoisk_rating
      ? `<span class="r-kp">КП</span><span>${Number(item.kinopoisk_rating).toFixed(1)}</span>`
      : '';
    const imBadge = item.imdb_rating
      ? `<span class="r-im">IMDb</span><span>${Number(item.imdb_rating).toFixed(1)}</span>`
      : '';
    const ratingHtml = [kpBadge, imBadge].filter(Boolean).join('<span class="r-sep">·</span>');
    const subParts = [item.year, item.genres?.slice(0, 2).map((g) => g.title).join(', ')].filter(Boolean);
    return `
      <div class="poster-card" data-item-id="${item.id}" data-item-title="${esc(item.title)}" data-item-type="${esc(item.type || '')}" ${extraAttrs}>
        <div class="poster-box">
          ${poster ? `<img class="poster-img" loading="lazy" src="${esc(poster)}" alt="${esc(item.title)}" />` : ''}
          ${is4k ? '<span class="badge-4k">4K</span>' : ''}
          ${boxExtraHtml}
          ${ratingHtml ? `<div class="poster-rating-pill">${ratingHtml}</div>` : ''}
        </div>
        <div class="poster-title">${esc(item.title)}</div>
        <div class="poster-sub">${esc(subParts.join(' · '))}</div>
      </div>
    `;
  }

  function wrapRailHtml(innerCardsHtml) {
    return `
      <div class="rail-wrap">
        <button class="rail-arrow left" type="button" title="Прокрутить влево">‹</button>
        <div class="h-rail">${innerCardsHtml}</div>
        <button class="rail-arrow right" type="button" title="Прокрутить вправо">›</button>
      </div>
    `;
  }

  function bindRails(root) {
    $$('.rail-wrap', root).forEach((wrap) => {
      const rail = $('.h-rail', wrap);
      if (!rail) return;
      $('.rail-arrow.left', wrap)?.addEventListener('click', (e) => {
        e.stopPropagation();
        rail.scrollBy({ left: -Math.max(360, rail.clientWidth * 0.78), behavior: 'smooth' });
      });
      $('.rail-arrow.right', wrap)?.addEventListener('click', (e) => {
        e.stopPropagation();
        rail.scrollBy({ left: Math.max(360, rail.clientWidth * 0.78), behavior: 'smooth' });
      });
      rail.addEventListener('wheel', (e) => {
        if (e.shiftKey || Math.abs(e.deltaX) > 0) return;
      }, { passive: true });
    });
  }

  async function removeFromHistoryUi(itemId, cardEl, alsoUnwatch = false) {
    try {
      const cached = state.itemCache.get(itemId);
      const tasks = [window.kino.clearItemHistory(itemId)];
      if (alsoUnwatch && cached?.subscribed) {
        tasks.push(window.kino.toggleWatchlist(itemId));
      }
      await Promise.allSettled(tasks);
      if (cardEl) {
        const section = cardEl.closest('.shelf-section');
        cardEl.remove();
        if (section && !section.querySelector('[data-item-id]')) {
          section.remove();
        }
      }
      toast(alsoUnwatch ? 'Убрано из «Я смотрю»' : 'Убрано из истории и «Продолжить просмотр»');
    } catch (_) {
      toast('Не удалось убрать элемент');
    }
  }

  function buildItemContextMenu(el, itemId) {
    const cached = state.itemCache.get(itemId);
    const title = el.dataset.itemTitle || cached?.title || `Тайтл #${itemId}`;
    const itemType = el.dataset.itemType || cached?.type || '';
    const isSerial = itemType === 'serial' || itemType === 'docuserial' || itemType === 'tvshow' || isSerialType(cached);
    const cwSeason = el.dataset.cwSeason ? Number(el.dataset.cwSeason) : null;
    const cwEp = el.dataset.cwEp ? Number(el.dataset.cwEp) : null;
    const folderId = el.dataset.bmFolder ? Number(el.dataset.bmFolder) : null;
    const onRemoveBookmark = el._onRemoveBookmark || null;
    const isCwOrHistory = el.classList.contains('cw-card') || state.route === 'history';
    const isWatchingRoute = state.route === 'watching';

    const entries = [
      {
        icon: '▶',
        label: (cwSeason && cwEp) ? `Продолжить S${cwSeason}E${cwEp}` : 'Смотреть / Продолжить',
        action: () => quickPlayItem(itemId, cwSeason, cwEp),
      },
      (cwSeason && cwEp) ? {
        icon: '↺',
        label: `Смотреть S${cwSeason}E${cwEp} сначала`,
        action: () => quickPlayItem(itemId, cwSeason, cwEp, true),
      } : null,
      {
        icon: 'ℹ',
        label: 'Открыть страницу',
        action: () => navigate('detail', { id: itemId }),
      },
      'sep',
      {
        icon: '⚑',
        label: 'Добавить в закладки…',
        action: () => openBookmarkModal(itemId),
      },
      isSerial ? {
        icon: '◉',
        label: 'Добавить / убрать из «Я смотрю»',
        action: async () => {
          const r = await window.kino.toggleWatchlist(itemId);
          toast(r?.watching ? 'Добавлено в «Я смотрю»' : 'Удалено из «Я смотрю»');
          if (state.route === 'watching') renderRoute(state.route, state.routeParams);
        },
      } : {
        icon: '✓',
        label: 'Отметить / снять «Просмотрено»',
        action: async () => {
          await window.kino.toggleWatched({ id: itemId, video: 1 });
          toast('Статус просмотра обновлён');
          if (state.route === 'home' || state.route === 'history') renderRoute(state.route, state.routeParams);
        },
      },
      (cwSeason && cwEp) ? {
        icon: '✓',
        label: `Отметить S${cwSeason}E${cwEp} просмотренной`,
        action: async () => {
          await window.kino.toggleWatched({ id: itemId, season: cwSeason, video: cwEp, status: 1 });
          toast(`Серия S${cwSeason}E${cwEp} отмечена просмотренной`);
          if (state.route === 'home' || state.route === 'history') renderRoute(state.route, state.routeParams);
        },
      } : null,
      isCwOrHistory ? {
        icon: '✕',
        label: 'Убрать из «Продолжить просмотр» / Истории',
        danger: true,
        action: () => removeFromHistoryUi(itemId, el, Boolean(cached?.subscribed === false)),
      } : null,
      isWatchingRoute ? {
        icon: '✕',
        label: 'Убрать из «Я смотрю»',
        danger: true,
        action: async () => {
          await removeFromHistoryUi(itemId, el, true);
          renderRoute('watching', {});
        },
      } : null,
      folderId ? {
        icon: '✕',
        label: 'Убрать из этой папки',
        danger: true,
        action: async () => {
          await window.kino.removeBookmark(itemId, folderId);
          toast('Удалено из папки');
          if (onRemoveBookmark) onRemoveBookmark();
          else renderRoute(state.route, state.routeParams);
        },
      } : null,
      'sep',
      {
        icon: '⧉',
        label: 'Копировать название',
        action: () => copyTitleAndToast(title.split(' / ')[0]),
      },
    ];
    return { entries, header: title.split(' / ')[0] };
  }

  function bindCardClicks(root) {
    bindRails(root);
    $$('[data-item-id]', root).forEach((el) => {
      if (el.dataset.boundCard === '1') return;
      el.dataset.boundCard = '1';
      el.addEventListener('click', (e) => {
        if (e.target.closest('.cw-play-btn-only, .cw-remove-btn')) return;
        const id = Number(el.dataset.itemId);
        if (id) navigate('detail', { id });
      });
      el.addEventListener('contextmenu', (e) => {
        e.preventDefault();
        e.stopPropagation();
        const id = Number(el.dataset.itemId);
        if (!id) return;
        const { entries, header } = buildItemContextMenu(el, id);
        showContextMenu(e.clientX, e.clientY, entries, header);
      });
    });
  }

  // ---- Home Screen ----
  async function renderHome(vp, seq = state.renderSeq) {
    const data = await window.kino.home();
    if (isStaleRender(seq)) return;
    const badge = $('#watching-badge');
    if (data.watchingCount > 0) {
      badge.textContent = data.watchingCount > 99 ? '99+' : String(data.watchingCount);
      badge.classList.remove('hidden');
    } else {
      badge.classList.add('hidden');
    }

    const trending = data.trending || [];
    cacheItems(data.continueWatching);
    cacheItems(trending);
    state.heroIndex = 0;

    let html = '<div id="home-ambient" class="ambient-bg"></div>';

    if (data.continueWatching && data.continueWatching.length) {
      const cwCards = data.continueWatching.map((it) => {
        const c = it._continue || {};
        const pct = Math.round((c.progress || 0) * 100);
        return `
          <div class="cw-card" data-item-id="${it.id}" data-item-title="${esc(it.title)}" data-item-type="${esc(it.type || '')}" data-cw-season="${c.season || ''}" data-cw-ep="${c.episode || ''}">
            <div class="cw-thumb-wrap">
              ${c.thumb ? `<img class="cw-thumb" loading="lazy" src="${esc(c.thumb)}" alt="" />` : ''}
              ${c.badge ? `<span class="cw-badge">${esc(c.badge)}</span>` : ''}
              <button class="cw-remove-btn" data-cw-remove="${it.id}" title="Убрать из «Продолжить просмотр»">×</button>
              <div class="cw-play-chip cw-play-btn-only" data-quick-play="${it.id}" data-season="${c.season || ''}" data-ep="${c.episode || ''}" title="Продолжить">▶</div>
              ${pct > 0 ? `<div class="cw-prog-track"><div class="cw-prog-fill" style="width:${pct}%"></div></div>` : ''}
            </div>
            <div class="cw-body">
              <div class="cw-title">${esc(it.title)}</div>
              <div class="cw-sub">${esc(c.subtitle || 'Продолжить просмотр')}</div>
            </div>
          </div>
        `;
      }).join('');

      html += `
        <section class="shelf-section">
          <div class="section-header">
            <h2 class="section-title">Продолжить просмотр</h2>
            <button class="section-more" data-go-route="history">История ›</button>
          </div>
          ${wrapRailHtml(cwCards)}
        </section>
      `;
    }

    if (trending.length) {
      html += `<section class="shelf-section"><div class="section-header"><h2 class="section-title">Сейчас в тренде</h2></div><div id="hero-host"></div></section>`;
    }

    for (const shelf of (data.shelves || [])) {
      html += `
        <section class="shelf-section">
          <div class="section-header">
            <h2 class="section-title">${esc(shelf.title)}</h2>
            <button class="section-more" data-shelf-nav="${esc(shelf.action?.nav || 'movies')}" data-shelf-shortcut="${esc(shelf.action?.shortcut || '')}">Все ›</button>
          </div>
          ${wrapRailHtml(shelf.items.map((it) => posterCardHtml(it)).join(''))}
        </section>
      `;
    }

    vp.innerHTML = html;
    bindCardClicks(vp);

    $$('[data-go-route]', vp).forEach((b) => b.addEventListener('click', () => navigate(b.dataset.goRoute)));
    $$('[data-shelf-nav]', vp).forEach((b) => {
      b.addEventListener('click', () => navigate(b.dataset.shelfNav, { shortcut: b.dataset.shelfShortcut || undefined }));
    });
    $$('[data-cw-remove]', vp).forEach((b) => {
      b.addEventListener('click', async (e) => {
        e.stopPropagation();
        e.preventDefault();
        const id = Number(b.dataset.cwRemove);
        await removeFromHistoryUi(id, b.closest('.cw-card'), false);
      });
    });
    $$('[data-quick-play]', vp).forEach((b) => {
      b.addEventListener('click', async (e) => {
        e.stopPropagation();
        const id = Number(b.dataset.quickPlay);
        const s = b.dataset.season ? Number(b.dataset.season) : null;
        const ep = b.dataset.ep ? Number(b.dataset.ep) : null;
        await quickPlayItem(id, s, ep);
      });
    });

    if (trending.length) {
      const renderHero = () => {
        const it = trending[state.heroIndex % trending.length];
        const bg = it.posters?.wide || it.posters?.big || '';
        const amb = $('#home-ambient');
        if (amb && bg) amb.style.backgroundImage = `url("${bg}")`;

        const genres = (it.genres || []).slice(0, 3).map((g) => g.title).join(', ');
        const meta = [it.year, genres, it.imdb_rating ? `IMDb ${Number(it.imdb_rating).toFixed(1)}` : ''].filter(Boolean).join(' · ');
        const host = $('#hero-host');
        if (!host) return;
        host.innerHTML = `
          <div class="hero-banner">
            ${bg ? `<img class="hero-img" src="${esc(bg)}" alt="" />` : ''}
            <div class="hero-scrim"></div>
            <div class="hero-content">
              <div class="hero-kicker">В центре внимания</div>
              <div class="hero-title">${esc(it.title)}</div>
              <div class="hero-meta">${esc(meta)}</div>
              <div class="hero-plot">${esc(it.plot || '')}</div>
              <div class="hero-actions">
                <button class="primary-pill" id="hero-play-btn">▶ Смотреть</button>
                <button class="glass-pill" id="hero-info-btn" style="color:#fff;border-color:rgba(255,255,255,0.28);background:rgba(255,255,255,0.12);">Подробнее</button>
              </div>
            </div>
            <div class="hero-nav">
              <button class="hero-arrow" id="hero-prev">‹</button>
              <button class="hero-arrow" id="hero-next">›</button>
            </div>
          </div>
        `;
        $('#hero-info-btn')?.addEventListener('click', () => navigate('detail', { id: it.id }));
        $('#hero-play-btn')?.addEventListener('click', () => quickPlayItem(it.id));
        $('#hero-prev')?.addEventListener('click', () => {
          state.heroIndex = (state.heroIndex - 1 + trending.length) % trending.length;
          renderHero();
        });
        $('#hero-next')?.addEventListener('click', () => {
          state.heroIndex = (state.heroIndex + 1) % trending.length;
          renderHero();
        });
      };
      renderHero();
      state.heroTimer = setInterval(() => {
        if (document.hidden || !document.hasFocus() || state.route !== 'home' || !$('#player-overlay').classList.contains('hidden')) return;
        state.heroIndex = (state.heroIndex + 1) % trending.length;
        renderHero();
      }, 9000);
    }
  }

  // ---- Catalog Screen ----
  async function renderCatalog(vp, opts, seq = state.renderSeq) {
    if (!state.genres) {
      const [g, c] = await Promise.all([window.kino.genres().catch(() => ({ items: [] })), window.kino.countries().catch(() => ({ items: [] }))]);
      if (isStaleRender(seq)) return;
      state.genres = g?.items || [];
      state.countries = c?.items || [];
    }

    const filterState = {
      type: opts.type || 'movie',
      shortcut: opts.shortcut || '',
      sort: opts.sort || 'updated-',
      genre: opts.genre || '',
      country: opts.country || '',
      quality: opts.quality || '',
      page: 1,
    };

    vp.innerHTML = `
      <div class="section-header"><h2 class="section-title">${esc(opts.title || 'Каталог')}</h2></div>
      <div class="filter-bar">
        <select id="f-sort" class="glass-select">
          <option value="updated-">По дате обновления</option>
          <option value="rating-">По рейтингу kino.watch</option>
          <option value="imdb_rating-">По рейтингу IMDb</option>
          <option value="kinopoisk_rating-">По рейтингу Кинопоиска</option>
          <option value="views-">По просмотрам</option>
          <option value="year-">Сначала новые</option>
        </select>
        <select id="f-genre" class="glass-select">
          <option value="">Все жанры</option>
          ${state.genres.map((g) => `<option value="${g.id}">${esc(g.title)}</option>`).join('')}
        </select>
        <select id="f-country" class="glass-select">
          <option value="">Все страны</option>
          ${state.countries.map((c) => `<option value="${c.id}">${esc(c.title)}</option>`).join('')}
        </select>
        <button id="f-4k" class="toggle-chip ${filterState.quality === '4k' ? 'active' : ''}">Только 4K</button>
      </div>
      <div id="cat-grid" class="poster-grid"></div>
      <div style="display:flex;justify-content:center;margin-top:26px;">
        <button id="cat-more" class="glass-pill hidden">Загрузить ещё</button>
      </div>
    `;

    $('#f-sort').value = filterState.sort;
    $('#f-genre').value = String(filterState.genre || '');
    $('#f-country').value = String(filterState.country || '');

    const loadPage = async (append = false) => {
      const grid = $('#cat-grid');
      if (!append) grid.innerHTML = '<div class="loader-center"><div class="loader-dot"></div></div>';
      const req = {
        type: filterState.type === '4k' ? 'movie' : filterState.type,
        shortcut: filterState.shortcut || undefined,
        sort: filterState.shortcut ? undefined : filterState.sort,
        genre: filterState.genre || undefined,
        country: filterState.country || undefined,
        quality: filterState.quality || undefined,
        page: filterState.page,
      };
      const res = await window.kino.catalog(req);
      if (isStaleRender(seq)) return;
      const items = res?.items || [];
      const cardsHtml = items.map((it) => posterCardHtml(it)).join('');
      if (append) grid.insertAdjacentHTML('beforeend', cardsHtml);
      else grid.innerHTML = cardsHtml || '<div class="loader-center">Ничего не найдено</div>';
      bindCardClicks(grid);

      const pag = res?.pagination;
      const moreBtn = $('#cat-more');
      if (pag && pag.current < pag.total) moreBtn.classList.remove('hidden');
      else moreBtn.classList.add('hidden');
    };

    $('#f-sort').addEventListener('change', (e) => { filterState.shortcut = ''; filterState.sort = e.target.value; filterState.page = 1; loadPage(false); });
    $('#f-genre').addEventListener('change', (e) => { filterState.shortcut = ''; filterState.genre = e.target.value; filterState.page = 1; loadPage(false); });
    $('#f-country').addEventListener('change', (e) => { filterState.shortcut = ''; filterState.country = e.target.value; filterState.page = 1; loadPage(false); });
    $('#f-4k').addEventListener('click', (e) => {
      filterState.shortcut = '';
      filterState.quality = filterState.quality === '4k' ? '' : '4k';
      e.currentTarget.classList.toggle('active', filterState.quality === '4k');
      filterState.page = 1;
      loadPage(false);
    });
    $('#cat-more').addEventListener('click', () => { filterState.page += 1; loadPage(true); });

    await loadPage(false);
  }

  // ---- Search Screen ----
  async function renderSearch(vp, params = {}, seq = state.renderSeq) {
    const { q = '' } = params;
    const query = String(q || '').trim();
    const recent = state.settings.recentSearches || [];
    let html = `
      <div class="section-header"><h2 class="section-title">${query ? `Поиск: «${esc(query)}»` : 'Поиск'}</h2></div>
    `;
    if (recent.length) {
      html += `
        <div class="recent-box">
          <div class="section-header">
            <span class="muted">Недавние запросы</span>
            <button id="clear-all-search" class="section-more">Очистить</button>
          </div>
          <div class="recent-list">
            ${recent.map((term) => `
              <div class="recent-chip" data-term="${esc(term)}">
                <span>${esc(term)}</span>
                <button class="recent-del" data-del-term="${esc(term)}" title="Удалить">×</button>
              </div>
            `).join('')}
          </div>
        </div>
      `;
    }

    if (query) {
      const res = await window.kino.search(query, 1, params.saveHistory !== false);
      if (isStaleRender(seq)) return;
      state.settings = await window.kino.getSettings();
      if (isStaleRender(seq)) return;
      const items = res?.items || [];
      html += items.length
        ? `<div class="poster-grid">${items.map((it) => posterCardHtml(it)).join('')}</div>`
        : '<div class="loader-center">По вашему запросу ничего не найдено</div>';
    } else if (!recent.length) {
      html += '<div class="loader-center">Введите название фильма, сериала или имя актёра в строку поиска сверху</div>';
    }

    vp.innerHTML = html;
    bindCardClicks(vp);

    $$('[data-term]', vp).forEach((el) => {
      el.addEventListener('click', (e) => {
        if (e.target.closest('[data-del-term]')) return;
        const term = el.dataset.term;
        $('#global-search-input').value = term;
        $('#global-search-clear').classList.remove('hidden');
        navigate('search', { q: term }, false);
      });
    });
    $$('[data-del-term]', vp).forEach((btn) => {
      btn.addEventListener('click', async (e) => {
        e.stopPropagation();
        state.settings = { ...state.settings, ...(await window.kino.removeSearchHistory(btn.dataset.delTerm)) };
        renderSearch(vp, { q: query });
      });
    });
    $('#clear-all-search')?.addEventListener('click', async () => {
      state.settings = { ...state.settings, ...(await window.kino.clearSearchHistory()) };
      renderSearch(vp, { q: query });
    });
  }

  // ---- Watching / Bookmarks / History / Collections ----
  async function renderWatching(vp, seq = state.renderSeq) {
    const [serRes, movRes] = await Promise.all([window.kino.watching('serials'), window.kino.watching('movies')]);
    if (isStaleRender(seq)) return;
    const serials = serRes?.items || [];
    const movies = movRes?.items || [];
    const watchCardHtml = (it) => posterCardHtml(
      it,
      `data-subscribed="${it.subscribed ? '1' : '0'}"`,
      `<button class="cw-remove-btn" data-watch-remove="${it.id}" title="Убрать из «Я смотрю»">×</button>`
    );

    const bindWatchGrid = (list) => {
      const grid = $('#watching-grid');
      grid.innerHTML = list.map(watchCardHtml).join('') || '<div class="loader-center">Список пуст</div>';
      bindCardClicks(grid);
      $$('[data-watch-remove]', grid).forEach((b) => {
        b.addEventListener('click', async (e) => {
          e.stopPropagation();
          e.preventDefault();
          const id = Number(b.dataset.watchRemove);
          const idx = list.findIndex((x) => Number(x.id) === id);
          if (idx >= 0) list.splice(idx, 1);
          await removeFromHistoryUi(id, b.closest('.poster-card'), true);
          $('#w-tab-ser').textContent = `Сериалы (${serials.length})`;
          $('#w-tab-mov').textContent = `Фильмы (${movies.length})`;
          if (!list.length) grid.innerHTML = '<div class="loader-center">Список пуст</div>';
        });
      });
    };

    vp.innerHTML = `
      <div class="section-header"><h2 class="section-title">Я смотрю</h2></div>
      <div class="filter-bar">
        <button class="toggle-chip active" id="w-tab-ser">Сериалы (${serials.length})</button>
        <button class="toggle-chip" id="w-tab-mov">Фильмы (${movies.length})</button>
      </div>
      <div id="watching-grid" class="poster-grid"></div>
    `;
    bindWatchGrid(serials);

    $('#w-tab-ser').addEventListener('click', (e) => {
      e.currentTarget.classList.add('active');
      $('#w-tab-mov').classList.remove('active');
      bindWatchGrid(serials);
    });
    $('#w-tab-mov').addEventListener('click', (e) => {
      e.currentTarget.classList.add('active');
      $('#w-tab-ser').classList.remove('active');
      bindWatchGrid(movies);
    });
  }

  async function renderBookmarks(vp, seq = state.renderSeq) {
    const res = await window.kino.bookmarks();
    if (isStaleRender(seq)) return;
    const folders = res?.items || [];
    if (!folders.length) {
      vp.innerHTML = `
        <div class="section-header">
          <h2 class="section-title">Закладки</h2>
          <button id="btn-new-folder" class="glass-pill">+ Новая папка</button>
        </div>
        <div class="loader-center">Папок закладок пока нет</div>
      `;
      $('#btn-new-folder')?.addEventListener('click', () => {
        showPromptModal('Новая папка закладок', 'Название папки', async (title) => {
          if (!title.trim()) return;
          await window.kino.createBookmarkFolder(title.trim());
          renderBookmarks(vp);
        });
      });
      return;
    }
    let activeId = folders[0].id;
    vp.innerHTML = `
      <div class="section-header">
        <h2 class="section-title">Закладки</h2>
        <button id="btn-new-folder" class="glass-pill">+ Новая папка</button>
      </div>
      <div class="filter-bar" id="bm-tabs">
        ${folders.map((f, i) => `<button class="toggle-chip ${i === 0 ? 'active' : ''}" data-fid="${f.id}" data-ftitle="${esc(f.title)}">${esc(f.title)} (${f.count ?? 0})</button>`).join('')}
      </div>
      <div id="bm-grid" class="poster-grid"></div>
    `;

    const loadFolder = async (fid) => {
      const grid = $('#bm-grid');
      if (!grid) return;
      grid.innerHTML = '<div class="loader-center"><div class="loader-dot"></div></div>';
      const data = await window.kino.bookmarkItems(fid, 1);
      if (isStaleRender(seq)) return;
      const items = data?.items || [];
      grid.innerHTML = items.map((it) => posterCardHtml(it, `data-bm-folder="${fid}"`)).join('') || '<div class="loader-center">В этой папке пока пусто</div>';
      $$('[data-bm-folder]', grid).forEach((card) => {
        card._onRemoveBookmark = () => loadFolder(fid);
      });
      bindCardClicks(grid);
    };

    $$('[data-fid]', vp).forEach((btn) => {
      btn.addEventListener('click', () => {
        activeId = Number(btn.dataset.fid);
        $$('[data-fid]', vp).forEach((b) => b.classList.toggle('active', Number(b.dataset.fid) === activeId));
        loadFolder(activeId);
      });
      btn.addEventListener('contextmenu', (e) => {
        e.preventDefault();
        e.stopPropagation();
        const fid = Number(btn.dataset.fid);
        const ftitle = btn.dataset.ftitle || 'Папка';
        showContextMenu(e.clientX, e.clientY, [
          {
            icon: '✕',
            label: `Удалить папку «${ftitle}»`,
            danger: true,
            action: async () => {
              await window.kino.removeBookmarkFolder(fid);
              toast(`Папка «${ftitle}» удалена`);
              renderBookmarks(vp);
            },
          },
        ], ftitle);
      });
    });

    $('#btn-new-folder').addEventListener('click', () => {
      showPromptModal('Новая папка закладок', 'Название папки', async (title) => {
        if (!title.trim()) return;
        await window.kino.createBookmarkFolder(title.trim());
        renderBookmarks(vp);
      });
    });

    await loadFolder(activeId);
  }

  async function renderHistory(vp, seq = state.renderSeq) {
    const res = await window.kino.history(1);
    if (isStaleRender(seq)) return;
    const rows = res?.history || res?.items || [];
    const seen = new Set();
    const cards = [];
    for (const h of rows) {
      const it = h?.item;
      if (!it || !it.id || seen.has(it.id)) continue;
      seen.add(it.id);
      state.itemCache.set(Number(it.id), it);
      const media = h.media || {};
      const dur = Number(media.duration || 0);
      const t = Number(h.time || media.watching?.time || 0);
      const pct = dur > 0 ? Math.min(100, Math.round((t / dur) * 100)) : 0;
      const sNum = media.snumber ? Number(media.snumber) : '';
      const eNum = media.snumber ? Number(media.number) : '';
      const epTag = sNum ? `S${sNum}E${eNum}` : '';
      const thumb = media.thumbnail || it.posters?.wide || it.posters?.big || it.posters?.medium || '';
      cards.push(`
        <div class="cw-card" style="width:100%" data-item-id="${it.id}" data-item-title="${esc(it.title)}" data-item-type="${esc(it.type || '')}" data-cw-season="${sNum}" data-cw-ep="${eNum}">
          <div class="cw-thumb-wrap">
            ${thumb ? `<img class="cw-thumb" loading="lazy" src="${esc(thumb)}" alt="" />` : ''}
            ${epTag ? `<span class="cw-badge">${esc(epTag)}</span>` : ''}
            <button class="cw-remove-btn" data-cw-remove="${it.id}" title="Убрать из истории">×</button>
            <div class="cw-play-chip cw-play-btn-only" data-quick-play="${it.id}" data-season="${sNum}" data-ep="${eNum}" title="Продолжить">▶</div>
            ${pct > 0 ? `<div class="cw-prog-track"><div class="cw-prog-fill" style="width:${pct}%"></div></div>` : ''}
          </div>
          <div class="cw-body">
            <div class="cw-title">${esc(it.title)}</div>
            <div class="cw-sub">${esc(media.title || `${it.year || ''}`)}</div>
          </div>
        </div>
      `);
    }
    vp.innerHTML = `
      <div class="section-header"><h2 class="section-title">История просмотров</h2></div>
      <div class="poster-grid" style="grid-template-columns:repeat(auto-fill,minmax(250px,1fr));">
        ${cards.join('') || '<div class="loader-center">История пока пуста</div>'}
      </div>
    `;
    bindCardClicks(vp);
    $$('[data-cw-remove]', vp).forEach((b) => {
      b.addEventListener('click', async (e) => {
        e.stopPropagation();
        e.preventDefault();
        await removeFromHistoryUi(Number(b.dataset.cwRemove), b.closest('.cw-card'), false);
      });
    });
    $$('[data-quick-play]', vp).forEach((b) => {
      b.addEventListener('click', async (e) => {
        e.stopPropagation();
        await quickPlayItem(
          Number(b.dataset.quickPlay),
          b.dataset.season ? Number(b.dataset.season) : null,
          b.dataset.ep ? Number(b.dataset.ep) : null
        );
      });
    });
  }

  // ---- Offline Downloads & Modal ----
  function updateDownloadsBadge(list) {
    state.downloadsList = list || [];
    const activeCount = state.downloadsList.filter((d) => d.status === 'downloading').length;
    const badge = $('#downloads-badge');
    if (!badge) return;
    if (activeCount > 0) {
      badge.textContent = String(activeCount);
      badge.classList.remove('hidden');
    } else {
      badge.classList.add('hidden');
    }
  }

  async function playOfflineDownload(d) {
    let streamFile;
    if (d.isHls) {
      const hlsUrl = await window.kino.downloadOfflineUrl(d.id);
      if (!hlsUrl) {
        toast('Не удалось открыть оффлайн HLS-поток');
        return;
      }
      streamFile = { quality: d.quality || 'Offline', url: { hls4: hlsUrl } };
    } else {
      streamFile = { quality: d.quality || 'Offline', url: { http: toFileUrl(d.filePath) } };
    }
    const fakeItem = {
      id: d.itemId || 0,
      title: d.title || 'Видео',
      year: d.year || '',
      posters: d.poster ? { medium: d.poster, big: d.poster } : {},
      seasons: [],
    };
    const fakeEp = {
      id: 0,
      number: d.episode || 1,
      title: d.epTitle || (d.episode ? `Серия ${d.episode}` : ''),
      files: [streamFile],
      subtitles: (d.savedSubtitles || []).map((s) => ({
        lang: s.lang,
        shift: s.shift || 0,
        isLocal: true,
        url: toFileUrl(s.filePath),
      })),
      watching: { time: 0 },
    };
    openPlayer(fakeItem, d.season || null, fakeEp, false, true);
  }

  function getDownloadPct(d) {
    if (d.status === 'completed') return 100;
    if (typeof d.progressPct === 'number' && d.progressPct >= 0) {
      return Math.min(99, d.progressPct);
    }
    return d.totalBytes > 0 ? Math.min(99, Math.round((d.receivedBytes / d.totalBytes) * 100)) : 0;
  }

  function getDownloadStatusText(d, pct) {
    if (d.status === 'completed') {
      return `Готово · ${fmtBytes(d.totalBytes || d.receivedBytes)}`;
    }
    const segPart = d.totalSegments > 0 ? ` · ${d.doneSegments || 0}/${d.totalSegments}` : '';
    if (d.status === 'downloading') {
      if (d.retryNote) {
        return `${fmtBytes(d.receivedBytes)} (${pct}%${segPart}) · ${d.retryNote}`;
      }
      const spd = d.speedBps > 0 ? ` · ${fmtBytes(d.speedBps)}/с` : '';
      return `${fmtBytes(d.receivedBytes)} (${pct}%${segPart})${spd}`;
    }
    if (d.status === 'paused') {
      return `На паузе · ${fmtBytes(d.receivedBytes)} (${pct}%${segPart})`;
    }
    if (d.status === 'error') {
      return `Ошибка: ${d.error || 'сбой загрузки'}`;
    }
    return '';
  }

  function paintDownloadsList(list) {
    const box = $('#dl-list-host');
    if (!box) return;
    if (!list.length) {
      box.dataset.dlSig = '';
      box.innerHTML = '<div class="loader-center">Загрузок пока нет. Нажмите «⬇ Скачать» на странице фильма или серии.</div>';
      return;
    }

    const sig = list.map((d) => `${d.id}:${d.status}:${d.isHls ? 'h' : 'm'}`).join('|');
    if (box.dataset.dlSig === sig) {
      for (const d of list) {
        const card = box.querySelector(`.dl-card[data-dl-id="${CSS.escape(d.id)}"]`);
        if (!card) continue;
        const pct = getDownloadPct(d);
        const statusTxt = getDownloadStatusText(d, pct);
        const fmtTag = d.isHls ? 'HLS (KinoWatch)' : 'MP4';
        const metaEl = card.querySelector('.dl-meta');
        if (metaEl) metaEl.textContent = [d.quality, fmtTag, d.epTitle, statusTxt].filter(Boolean).join(' · ');
        const fillEl = card.querySelector('.dl-prog-fill');
        if (fillEl) {
          fillEl.style.width = `${pct}%`;
          fillEl.classList.toggle('done', d.status === 'completed');
        }
      }
      return;
    }

    box.dataset.dlSig = sig;
    box.innerHTML = list.map((d) => {
      const pct = getDownloadPct(d);
      const epTag = d.season && d.episode ? `S${String(d.season).padStart(2, '0')}E${String(d.episode).padStart(2, '0')}` : '';
      const statusTxt = getDownloadStatusText(d, pct);
      const fmtTag = d.isHls ? 'HLS (KinoWatch)' : 'MP4';
      return `
        <div class="dl-card" data-dl-id="${esc(d.id)}">
          ${d.poster ? `<img class="dl-thumb" src="${esc(d.poster)}" alt="" />` : '<div class="dl-thumb"></div>'}
          <div class="dl-info">
            <div class="dl-title">${esc(d.title)}${epTag ? ` · ${epTag}` : ''}</div>
            <div class="dl-meta">${esc([d.quality, fmtTag, d.epTitle, statusTxt].filter(Boolean).join(' · '))}</div>
            <div class="dl-prog-track"><div class="dl-prog-fill ${d.status === 'completed' ? 'done' : ''}" style="width:${d.status === 'completed' ? 100 : pct}%"></div></div>
          </div>
          <div class="dl-actions">
            ${d.status === 'completed' ? `<button class="primary-pill" style="height:34px;padding:0 14px;font-size:12.5px;" data-dl-play="${esc(d.id)}">▶ Смотреть</button>` : ''}
            ${d.status === 'downloading' ? `<button class="glass-pill" data-dl-pause="${esc(d.id)}">❚❚ Пауза</button>` : ''}
            ${(d.status === 'paused' || d.status === 'error') ? `<button class="glass-pill" data-dl-resume="${esc(d.id)}">▶ Продолжить</button>` : ''}
            <button class="glass-pill" data-dl-folder="${esc(d.id)}" title="Показать в папке">📁</button>
            <button class="glass-pill" style="color:#EF4444;" data-dl-del="${esc(d.id)}" title="Удалить файл и запись">✕</button>
          </div>
        </div>
      `;
    }).join('');

    $$('[data-dl-play]', box).forEach((b) => b.addEventListener('click', () => {
      const rec = state.downloadsList.find((x) => x.id === b.dataset.dlPlay);
      if (rec) playOfflineDownload(rec);
    }));
    $$('[data-dl-pause]', box).forEach((b) => b.addEventListener('click', async () => {
      updateDownloadsBadge(await window.kino.downloadPause(b.dataset.dlPause));
      paintDownloadsList(state.downloadsList);
    }));
    $$('[data-dl-resume]', box).forEach((b) => b.addEventListener('click', async () => {
      updateDownloadsBadge(await window.kino.downloadResume(b.dataset.dlResume));
      paintDownloadsList(state.downloadsList);
    }));
    $$('[data-dl-folder]', box).forEach((b) => b.addEventListener('click', () => {
      const rec = state.downloadsList.find((x) => x.id === b.dataset.dlFolder);
      window.kino.downloadShowInFolder(rec?.filePath || '');
    }));
    $$('[data-dl-del]', box).forEach((b) => b.addEventListener('click', async () => {
      updateDownloadsBadge(await window.kino.downloadRemove(b.dataset.dlDel, true));
      paintDownloadsList(state.downloadsList);
      toast('Загрузка удалена');
    }));
  }

  async function renderDownloads(vp, seq = state.renderSeq) {
    const list = await window.kino.downloadsList();
    if (isStaleRender(seq)) return;
    updateDownloadsBadge(list);
    vp.innerHTML = `
      <div class="section-header">
        <div>
          <h2 class="section-title">Загрузки</h2>
          <div class="muted" style="margin-top:2px;">Папка: ${esc(state.settings.downloadDir || '')}</div>
        </div>
        <div style="display:flex;gap:8px;">
          <button id="dl-open-dir" class="glass-pill">📁 Открыть папку</button>
          <button id="dl-pick-dir" class="glass-pill">Изменить папку</button>
        </div>
      </div>
      <div id="dl-list-host" class="downloads-list"></div>
    `;
    paintDownloadsList(list);
    $('#dl-open-dir')?.addEventListener('click', () => window.kino.downloadOpenDir());
    $('#dl-pick-dir')?.addEventListener('click', async () => {
      const dir = await window.kino.downloadPickDir();
      if (dir) {
        state.settings.downloadDir = dir;
        renderDownloads(vp);
        toast('Папка загрузок обновлена');
      }
    });
  }

  function openDownloadModal(item, seasonNum, episodesList) {
    const hasStream = (f) => Boolean(f?.url?.hls4 || f?.url?.hls2 || f?.url?.hls || f?.url?.http);
    const eps = (episodesList || []).filter((e) => (e?.files || []).some(hasStream));
    if (!eps.length) {
      toast('Ссылки для скачивания не найдены');
      return;
    }
    const sampleFiles = eps[0].files.filter(hasStream);
    let selectedFmt = state.settings.downloadFormat === 'hls' ? 'hls' : 'mp4';
    const descForFmt = (fmt) => fmt === 'mp4'
      ? 'Обычный .mp4 фильм со всеми озвучками (встроенный FFmpeg) — открывается в QuickTime, VLC, IINA, Finder, Windows и KinoWatch'
      : 'Все аудиодорожки и субтитры для офлайн-просмотра внутри KinoWatch';
    const titleLabel = eps.length > 1
      ? `Скачать сезон ${seasonNum} (${eps.length} сер.)`
      : (seasonNum ? `Скачать S${seasonNum}E${eps[0].number}` : `Скачать фильм`);

    const bd = $('#modal-backdrop');
    bd.classList.remove('hidden');
    bd.innerHTML = `
      <div class="modal-card">
        <h3 style="margin-bottom:6px;">${esc(titleLabel)}</h3>
        <div class="muted" style="margin-bottom:12px;">${esc(item.title.split(' / ')[0])}</div>
        <div style="margin-bottom:10px;">
          <div class="seg-group" id="dl-fmt-seg" style="display:flex;width:100%;">
            <button class="seg-btn ${selectedFmt === 'mp4' ? 'active' : ''}" data-fmt="mp4" style="flex:1;padding:7px 10px;">Видеофайл (.mp4)</button>
            <button class="seg-btn ${selectedFmt === 'hls' ? 'active' : ''}" data-fmt="hls" style="flex:1;padding:7px 10px;">Все озвучки (HLS)</button>
          </div>
        </div>
        <div id="dl-fmt-desc" class="muted" style="font-size:12px;opacity:0.86;margin-bottom:14px;">${esc(descForFmt(selectedFmt))}</div>
        <div style="display:flex;flex-direction:column;gap:8px;margin-bottom:16px;">
          ${sampleFiles.map((f) => `
            <button class="nav-item" data-pick-dl-q="${esc(f.quality)}">
              <span class="nav-ico">⬇</span>
              <span class="nav-lbl">Скачать в качестве <strong>${esc(f.quality)}</strong></span>
            </button>
          `).join('')}
        </div>
        <div style="display:flex;justify-content:flex-end;">
          <button id="dl-modal-close" class="glass-pill">Отмена</button>
        </div>
      </div>
    `;
    $$('#dl-fmt-seg .seg-btn', bd).forEach((segBtn) => {
      segBtn.addEventListener('click', () => {
        selectedFmt = segBtn.dataset.fmt === 'hls' ? 'hls' : 'mp4';
        $$('#dl-fmt-seg .seg-btn', bd).forEach((b) => b.classList.toggle('active', b === segBtn));
        const descEl = $('#dl-fmt-desc', bd);
        if (descEl) descEl.textContent = descForFmt(selectedFmt);
      });
    });
    $('#dl-modal-close').addEventListener('click', () => bd.classList.add('hidden'));
    $$('[data-pick-dl-q]', bd).forEach((btn) => {
      btn.addEventListener('click', async () => {
        const q = btn.dataset.pickDlQ;
        bd.classList.add('hidden');
        state.settings.downloadFormat = selectedFmt;
        window.kino.saveSettings({ downloadFormat: selectedFmt }).catch(() => {});
        let started = 0;
        for (const ep of eps) {
          const streamFiles = (ep.files || []).filter(hasStream);
          const picked = streamFiles.find((f) => f.quality === q) || streamFiles[0];
          if (!picked) continue;
          await window.kino.downloadStart({
            itemId: item.id,
            title: item.title,
            year: item.year || '',
            poster: item.posters?.medium || item.posters?.big || '',
            season: seasonNum || null,
            episode: seasonNum ? ep.number : null,
            epTitle: seasonNum ? (ep.title || `Серия ${ep.number}`) : '',
            quality: picked.quality || q,
            format: selectedFmt,
            hlsUrl: picked.url?.hls4 || picked.url?.hls2 || picked.url?.hls || '',
            url: picked.url?.http || '',
            subtitles: ep.subtitles || [],
          });
          started++;
        }
        if (started > 0) {
          const fmtLabel = selectedFmt === 'mp4' ? '.mp4' : 'HLS';
          toast(started > 1 ? `В загрузки добавлено серий (${fmtLabel}): ${started}` : `Добавлено в «Загрузки» (${fmtLabel})`);
        }
      });
    });
  }

  async function renderCollections(vp, seq = state.renderSeq) {
    const res = await window.kino.collections(1);
    if (isStaleRender(seq)) return;
    const cols = res?.items || [];
    vp.innerHTML = `
      <div class="section-header"><h2 class="section-title">Подборки</h2></div>
      <div class="poster-grid">
        ${cols.map((c) => `
          <div class="poster-card" data-col-id="${c.id}" data-col-title="${esc(c.title)}">
            <div class="poster-box">
              ${c.posters?.medium ? `<img class="poster-img" loading="lazy" src="${esc(c.posters.medium)}" alt="" />` : ''}
            </div>
            <div class="poster-title">${esc(c.title)}</div>
            <div class="poster-sub">Подборка kino.watch</div>
          </div>
        `).join('')}
      </div>
    `;
    $$('[data-col-id]', vp).forEach((el) => {
      el.addEventListener('click', () => navigate('collection', { id: Number(el.dataset.colId), title: el.dataset.colTitle }));
    });
  }

  async function renderCollectionDetail(vp, { id, title }, seq = state.renderSeq) {
    const res = await window.kino.collectionView(id);
    if (isStaleRender(seq)) return;
    const items = res?.items || [];
    vp.innerHTML = `
      <div class="section-header"><h2 class="section-title">${esc(title || 'Подборка')}</h2></div>
      <div class="poster-grid">${items.map((it) => posterCardHtml(it)).join('')}</div>
    `;
    bindCardClicks(vp);
  }

  // ---- Detail Screen (Always Dark Cinema) ----
  function isEpWatched(ep) {
    return Number(ep?.watched) === 1 || ep?.watching?.status === 1;
  }

  function setEpWatchedFlag(ep, val) {
    ep.watched = val ? 1 : 0;
    ep.watching = { ...(ep.watching || {}), status: val ? 1 : 0 };
  }

  async function toggleSingleEpisodeWatched(item, seasonNum, ep, forceStatus = null) {
    const next = forceStatus !== null ? forceStatus : (isEpWatched(ep) ? 0 : 1);
    await window.kino.toggleWatched({
      id: item.id,
      season: seasonNum,
      video: ep.number,
      status: next,
    });
    setEpWatchedFlag(ep, next === 1);
    return next;
  }

  async function toggleSeasonWatched(item, s, status) {
    await window.kino.toggleWatched({ id: item.id, season: s.number, status });
    for (const ep of (s.episodes || [])) {
      setEpWatchedFlag(ep, status === 1);
    }
  }

  async function renderDetail(vp, { id }, seq = state.renderSeq) {
    const [itemRes, simRes] = await Promise.all([
      window.kino.item(id),
      window.kino.similar(id).catch(() => ({ items: [] })),
    ]);
    if (isStaleRender(seq)) return;
    const item = itemRes?.item || itemRes;
    if (!item || !item.id) {
      vp.innerHTML = '<div class="loader-center">Не удалось загрузить информацию</div>';
      return;
    }
    state.itemCache.set(Number(item.id), item);

    const parts = item.title.split(' / ');
    const rusTitle = parts[0] || item.title;
    const origTitle = parts[1] || '';
    const bg = item.posters?.wide || item.posters?.big || '';
    const poster = item.posters?.big || item.posters?.medium || '';
    const seasons = item.seasons || [];
    const videos = item.videos || [];
    const isSerial = seasons.length > 0;

    let playTarget = null;
    if (isSerial) {
      outer: for (const s of seasons) {
        for (const ep of (s.episodes || [])) {
          if (!isEpWatched(ep)) {
            playTarget = { season: s.number, episode: ep };
            break outer;
          }
        }
      }
      if (!playTarget && seasons[0]?.episodes?.[0]) {
        playTarget = { season: seasons[0].number, episode: seasons[0].episodes[0] };
      }
    } else if (videos[0]) {
      playTarget = { season: null, episode: videos[0] };
    }

    const getPlayLabel = () => (isSerial && playTarget
      ? `▶ Смотреть S${playTarget.season} · Э${playTarget.episode.number}`
      : (playTarget?.episode?.watching?.time > 30
        ? `▶ Продолжить с ${fmtTime(playTarget.episode.watching.time)}`
        : '▶ Смотреть фильм'));

    const pills = [
      item.imdb_rating ? `IMDb ${Number(item.imdb_rating).toFixed(1)}` : '',
      item.kinopoisk_rating ? `КП ${Number(item.kinopoisk_rating).toFixed(1)}` : '',
      item.rating_percentage ? `kino.watch ${item.rating_percentage}%` : '',
      item.quality ? `${item.quality}p` : '',
      item.ac3 ? 'AC3' : '',
      item.subtitles ? 'CC' : '',
    ].filter(Boolean);

    const similar = simRes?.items || [];

    const directors = String(item.director || '').split(',').map((x) => x.trim()).filter(Boolean);
    const actors = String(item.cast || '').split(',').map((x) => x.trim()).filter(Boolean);

    vp.innerHTML = `
      <div class="detail-page">
        <div class="detail-hero">
          ${bg ? `<img class="detail-backdrop" src="${esc(bg)}" alt="" />` : ''}
          <div class="detail-fade"></div>
          <div class="detail-poster-card">${poster ? `<img src="${esc(poster)}" alt="" />` : ''}</div>
          <div class="detail-head">
            <h1 class="detail-title">${esc(rusTitle)}</h1>
            ${origTitle ? `<div class="detail-orig">${esc(origTitle)}</div>` : ''}
            <div class="detail-pills">${pills.map((p) => `<span class="d-pill">${esc(p)}</span>`).join('')}</div>
            <div class="detail-actions">
              ${playTarget ? `<button id="d-play" class="d-btn-primary">${esc(getPlayLabel())}</button>` : ''}
              ${!isSerial && playTarget?.episode ? `<button id="d-download" class="d-btn-glass">⬇ Скачать</button>` : ''}
              <button id="d-trailer" class="d-btn-glass">Трейлер</button>
              <button id="d-bookmark" class="d-btn-glass">В закладки</button>
              <button id="d-watch-toggle" class="d-btn-glass">${isSerial ? (item.subscribed ? '✓ В «Я смотрю»' : '+ В «Я смотрю»') : (isEpWatched(playTarget?.episode) ? '✓ Просмотрено' : 'Отметить просмотренным')}</button>
            </div>
          </div>
        </div>

        <div class="detail-body">
          ${item.plot ? `<p class="detail-plot">${esc(item.plot)}</p>` : ''}
          <div class="detail-specs">
            ${item.year ? `<div><div class="spec-k">Год</div><div class="spec-v">${esc(item.year)}</div></div>` : ''}
            ${item.countries?.length ? `<div><div class="spec-k">Страна</div><div class="spec-v">${esc(item.countries.map((c) => c.title).join(', '))}</div></div>` : ''}
            ${item.genres?.length ? `<div><div class="spec-k">Жанр</div><div class="spec-v">${item.genres.map((g) => `<button class="spec-link" data-genre-id="${g.id}">${esc(g.title)}</button>`).join(', ')}</div></div>` : ''}
            ${directors.length ? `<div><div class="spec-k">Режиссёр</div><div class="spec-v">${directors.map((d) => `<button class="spec-link" data-person="${esc(d)}">${esc(d)}</button>`).join(', ')}</div></div>` : ''}
            ${actors.length ? `<div><div class="spec-k">В ролях</div><div class="spec-v">${actors.map((a) => `<button class="spec-link" data-person="${esc(a)}">${esc(a)}</button>`).join(', ')}</div></div>` : ''}
            ${item.voice ? `<div><div class="spec-k">Озвучка</div><div class="spec-v">${esc(item.voice)}</div></div>` : ''}
          </div>

          ${isSerial ? `
            <div class="section-header"><h2 class="section-title" style="color:#fff">Сезоны и серии</h2></div>
            <div class="season-tabs" id="season-tabs">
              ${seasons.map((s, idx) => `<button class="season-tab ${idx === 0 ? 'active' : ''}" data-s-idx="${idx}">Сезон ${s.number}</button>`).join('')}
            </div>
            <div id="season-bar" class="season-bar"></div>
            <div id="episode-grid" class="episode-grid"></div>
          ` : ''}

          ${similar.length ? `
            <section class="shelf-section">
              <div class="section-header"><h2 class="section-title" style="color:#fff">Похожие</h2></div>
              ${wrapRailHtml(similar.map((it) => posterCardHtml(it)).join(''))}
            </section>
          ` : ''}

          <section id="detail-comments-sec" class="shelf-section hidden">
            <div class="section-header"><h2 class="section-title" style="color:#fff">Комментарии</h2></div>
            <div id="detail-comments-list" class="comments-list"></div>
          </section>
        </div>
      </div>
    `;

    bindCardClicks(vp);

    $$('[data-genre-id]', vp).forEach((b) => {
      b.addEventListener('click', () => {
        const route = isSerial ? 'serials' : 'movies';
        navigate(route, { genre: Number(b.dataset.genreId) });
      });
    });
    $$('[data-person]', vp).forEach((b) => {
      b.addEventListener('click', () => {
        const name = b.dataset.person;
        $('#global-search-input').value = name;
        $('#global-search-clear').classList.remove('hidden');
        navigate('search', { q: name });
      });
    });

    if (playTarget) {
      $('#d-play')?.addEventListener('click', () => {
        openPlayer(item, playTarget.season, playTarget.episode);
      });
    }

    $('#d-download')?.addEventListener('click', () => {
      if (playTarget?.episode) {
        openDownloadModal(item, null, [playTarget.episode]);
      }
    });

    $('#d-trailer')?.addEventListener('click', async () => {
      try {
        const tr = await window.kino.trailer(item.id);
        const files = tr?.trailer?.files || tr?.files;
        if (files && files.length) {
          openPlayer(item, null, { id: 0, number: 0, title: 'Трейлер', files, watching: { time: 0 } }, true);
        } else {
          toast('Трейлер для этого тайтла недоступен');
        }
      } catch (_) {
        toast('Не удалось загрузить трейлер');
      }
    });

    $('#d-bookmark')?.addEventListener('click', () => openBookmarkModal(item.id));

    $('#d-watch-toggle')?.addEventListener('click', async (e) => {
      try {
        if (isSerial) {
          const r = await window.kino.toggleWatchlist(item.id);
          const added = r?.watching;
          item.subscribed = added;
          e.currentTarget.textContent = added ? '✓ В «Я смотрю»' : '+ В «Я смотрю»';
          toast(added ? 'Добавлено в «Я смотрю»' : 'Удалено из «Я смотрю»');
        } else if (playTarget?.episode) {
          await window.kino.toggleWatched({ id: item.id, video: playTarget.episode.number });
          const next = isEpWatched(playTarget.episode) ? 0 : 1;
          setEpWatchedFlag(playTarget.episode, next === 1);
          e.currentTarget.textContent = next ? '✓ Просмотрено' : 'Отметить просмотренным';
        }
      } catch (_) {
        toast('Не удалось обновить статус');
      }
    });

    if (isSerial) {
      let currentSeasonIdx = playTarget?.season
        ? Math.max(0, seasons.findIndex((s) => Number(s.number) === Number(playTarget.season)))
        : 0;

      const renderSeason = (idx) => {
        currentSeasonIdx = idx;
        const s = seasons[idx];
        if (!s) return;
        $$('#season-tabs .season-tab').forEach((b) => b.classList.toggle('active', Number(b.dataset.sIdx) === idx));

        const eps = s.episodes || [];
        const watchedCount = eps.filter(isEpWatched).length;
        const allWatched = eps.length > 0 && watchedCount === eps.length;

        const sBar = $('#season-bar');
        sBar.innerHTML = `
          <div class="season-summary">Просмотрено ${watchedCount} из ${eps.length} серий</div>
          <div style="display:flex;gap:8px;flex-wrap:wrap;">
            <button id="season-dl-all" class="d-btn-glass" style="height:32px;padding:0 14px;font-size:12px;">⬇ Скачать сезон</button>
            <button id="season-toggle-all" class="d-btn-glass" style="height:32px;padding:0 14px;font-size:12px;">
              ${allWatched ? '✕ Снять отметку со всего сезона' : '✓ Отметить весь сезон просмотренным'}
            </button>
          </div>
        `;
        $('#season-dl-all')?.addEventListener('click', () => {
          openDownloadModal(item, s.number, eps);
        });
        $('#season-toggle-all')?.addEventListener('click', async () => {
          try {
            const targetStatus = allWatched ? 0 : 1;
            await toggleSeasonWatched(item, s, targetStatus);
            toast(targetStatus ? `Сезон ${s.number} отмечен просмотренным` : `Отметка с сезона ${s.number} снята`);
            renderSeason(idx);
          } catch (_) {
            toast('Не удалось обновить сезон');
          }
        });

        const grid = $('#episode-grid');
        grid.innerHTML = eps.map((ep) => {
          const dur = Number(ep.duration || 0);
          const wt = Number(ep.watching?.time || 0);
          const pct = dur > 0 ? Math.min(100, Math.round((wt / dur) * 100)) : 0;
          const watched = isEpWatched(ep);
          return `
            <div class="ep-card ${watched ? 'watched' : ''}" data-ep-num="${ep.number}">
              <div class="ep-thumb-wrap">
                ${ep.thumbnail ? `<img loading="lazy" src="${esc(ep.thumbnail)}" alt="" />` : ''}
                <span class="ep-num">Э${ep.number}</span>
                <button class="ep-check-btn ${watched ? 'is-watched' : ''}" data-ep-toggle="${ep.number}" title="${watched ? 'Снять отметку (ПКМ — еще действия)' : 'Отметить просмотренной (ПКМ — еще действия)'}">
                  ✓
                </button>
                <button class="ep-dl-btn" data-ep-dl="${ep.number}" title="Скачать серию">⬇</button>
                ${pct > 0 && !watched ? `<div class="cw-prog-track"><div class="cw-prog-fill" style="width:${pct}%"></div></div>` : ''}
              </div>
              <div class="ep-meta">
                <div class="ep-name">${esc(ep.title || `Серия ${ep.number}`)}</div>
                <div class="ep-dur">${dur ? `${Math.round(dur / 60)} м` : ''}</div>
              </div>
            </div>
          `;
        }).join('');

        $$('[data-ep-toggle]', grid).forEach((btn) => {
          btn.addEventListener('click', async (e) => {
            e.stopPropagation();
            const epNum = Number(btn.dataset.epToggle);
            const ep = eps.find((x) => Number(x.number) === epNum);
            if (!ep) return;
            try {
              const next = await toggleSingleEpisodeWatched(item, s.number, ep);
              toast(next ? `Серия ${ep.number} отмечена просмотренной` : `Отметка с серии ${ep.number} снята`);
              renderSeason(idx);
            } catch (_) {
              toast('Не удалось обновить статус серии');
            }
          });
        });

        $$('[data-ep-dl]', grid).forEach((btn) => {
          btn.addEventListener('click', (e) => {
            e.stopPropagation();
            const epNum = Number(btn.dataset.epDl);
            const ep = eps.find((x) => Number(x.number) === epNum);
            if (ep) openDownloadModal(item, s.number, [ep]);
          });
        });

        $$('[data-ep-num]', grid).forEach((card) => {
          const epNum = Number(card.dataset.epNum);
          const ep = eps.find((x) => Number(x.number) === epNum);
          if (!ep) return;

          card.addEventListener('click', (e) => {
            if (e.target.closest('[data-ep-toggle], [data-ep-dl]')) return;
            openPlayer(item, s.number, ep);
          });

          card.addEventListener('contextmenu', (e) => {
            e.preventDefault();
            e.stopPropagation();
            const watched = isEpWatched(ep);
            const epTitle = ep.title || `Серия ${ep.number}`;
            showContextMenu(e.clientX, e.clientY, [
              {
                icon: '▶',
                label: 'Смотреть серию',
                action: () => openPlayer(item, s.number, ep),
              },
              {
                icon: '↺',
                label: 'Смотреть сначала',
                action: () => openPlayer(item, s.number, ep, false, true),
              },
              {
                icon: '⬇',
                label: 'Скачать серию…',
                action: () => openDownloadModal(item, s.number, [ep]),
              },
              'sep',
              {
                icon: watched ? '✕' : '✓',
                label: watched ? 'Снять отметку «Просмотрено»' : 'Отметить просмотренной',
                action: async () => {
                  await toggleSingleEpisodeWatched(item, s.number, ep, watched ? 0 : 1);
                  toast(watched ? `Отметка с серии ${ep.number} снята` : `Серия ${ep.number} просмотрена`);
                  renderSeason(idx);
                },
              },
              {
                icon: '⇣',
                label: `Отметить все серии до Э${ep.number} (1–${ep.number})`,
                action: async () => {
                  toast('Обновление статусов…');
                  const targets = eps.filter((x) => Number(x.number) <= epNum && !isEpWatched(x));
                  await Promise.all(targets.map((x) => toggleSingleEpisodeWatched(item, s.number, x, 1)));
                  toast(`Серии 1–${ep.number} отмечены просмотренными`);
                  renderSeason(idx);
                },
              },
              {
                icon: allWatched ? '✕' : '✓',
                label: allWatched ? `Снять отметку с сезона ${s.number}` : `Отметить весь сезон ${s.number} просмотренным`,
                action: async () => {
                  await toggleSeasonWatched(item, s, allWatched ? 0 : 1);
                  toast(allWatched ? `Отметка с сезона ${s.number} снята` : `Сезон ${s.number} просмотрен`);
                  renderSeason(idx);
                },
              },
              'sep',
              {
                icon: '⧉',
                label: 'Копировать название серии',
                action: () => copyTitleAndToast(`${rusTitle} S${s.number}E${ep.number} — ${epTitle}`),
              },
            ], `S${s.number} · Э${ep.number}: ${epTitle}`);
          });
        });
      };

      renderSeason(currentSeasonIdx);

      $$('#season-tabs .season-tab').forEach((btn) => {
        const sIdx = Number(btn.dataset.sIdx);
        btn.addEventListener('click', () => renderSeason(sIdx));
        btn.addEventListener('contextmenu', (e) => {
          e.preventDefault();
          e.stopPropagation();
          const s = seasons[sIdx];
          if (!s) return;
          showContextMenu(e.clientX, e.clientY, [
            {
              icon: '⬇',
              label: `Скачать весь сезон ${s.number}…`,
              action: () => openDownloadModal(item, s.number, s.episodes || []),
            },
            {
              icon: '✓',
              label: `Отметить сезон ${s.number} просмотренным`,
              action: async () => {
                await toggleSeasonWatched(item, s, 1);
                toast(`Сезон ${s.number} отмечен просмотренным`);
                renderSeason(sIdx);
              },
            },
            {
              icon: '✕',
              label: `Снять отметку с сезона ${s.number}`,
              action: async () => {
                await toggleSeasonWatched(item, s, 0);
                toast(`Отметка с сезона ${s.number} снята`);
                renderSeason(sIdx);
              },
            },
          ], `Сезон ${s.number}`);
        });
      });
    }

    // Load comments asynchronously
    window.kino.comments(id).then((cRes) => {
      if (isStaleRender(seq)) return;
      const comments = cRes?.comments || cRes?.items || [];
      const sec = $('#detail-comments-sec');
      const list = $('#detail-comments-list');
      if (!sec || !list || !comments.length) return;
      list.innerHTML = comments.slice(0, 12).map((c) => {
        const dt = c.created ? new Date(c.created * 1000).toLocaleDateString('ru-RU') : '';
        return `
          <div class="comment-card">
            <div class="comment-head">
              <span class="comment-author">${esc(c.user?.name || 'Пользователь')}</span>
              <span class="comment-date">${esc(dt)}</span>
            </div>
            <div class="comment-body">${esc(String(c.message || '').replace(/<[^>]+>/g, ''))}</div>
          </div>
        `;
      }).join('');
      sec.classList.remove('hidden');
    }).catch(() => {});
  }

  async function quickPlayItem(itemId, prefSeason = null, prefEp = null, forceRestart = false) {
    try {
      toast('Загрузка видеопотока…');
      const res = await window.kino.item(itemId);
      const item = res?.item || res;
      if (!item) return;
      state.itemCache.set(Number(item.id), item);
      if (item.seasons?.length) {
        let seasonNum = prefSeason;
        let epObj = null;
        if (seasonNum && prefEp) {
          const s = item.seasons.find((x) => Number(x.number) === Number(seasonNum));
          epObj = s?.episodes?.find((x) => Number(x.number) === Number(prefEp));
        }
        if (!epObj) {
          outer: for (const s of item.seasons) {
            for (const ep of (s.episodes || [])) {
              if (!isEpWatched(ep)) {
                seasonNum = s.number;
                epObj = ep;
                break outer;
              }
            }
          }
        }
        if (!epObj) {
          seasonNum = item.seasons[0].number;
          epObj = item.seasons[0].episodes?.[0];
        }
        if (epObj) openPlayer(item, seasonNum, epObj, false, forceRestart);
      } else if (item.videos?.[0]) {
        openPlayer(item, null, item.videos[0], false, forceRestart);
      } else {
        navigate('detail', { id: itemId });
      }
    } catch (_) {
      toast('Не удалось запустить воспроизведение');
    }
  }

  // ---- Modals ----
  function showPromptModal(title, placeholder, onSubmit) {
    const bd = $('#modal-backdrop');
    bd.classList.remove('hidden');
    bd.innerHTML = `
      <div class="modal-card">
        <h3 style="margin-bottom:12px;">${esc(title)}</h3>
        <input id="modal-input" class="glass-select" style="width:100%;height:40px;margin-bottom:16px;user-select:text;" placeholder="${esc(placeholder)}" />
        <div style="display:flex;justify-content:flex-end;gap:10px;">
          <button id="modal-cancel" class="glass-pill">Отмена</button>
          <button id="modal-ok" class="primary-pill">Сохранить</button>
        </div>
      </div>
    `;
    const close = () => bd.classList.add('hidden');
    $('#modal-cancel').addEventListener('click', close);
    const submit = async () => {
      const val = $('#modal-input').value;
      close();
      await onSubmit(val);
    };
    $('#modal-ok').addEventListener('click', submit);
    $('#modal-input').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') submit();
      else if (e.key === 'Escape') close();
    });
    $('#modal-input').focus();
  }

  async function openBookmarkModal(itemId) {
    const bd = $('#modal-backdrop');
    bd.classList.remove('hidden');
    bd.innerHTML = '<div class="modal-card"><div class="loader-center"><div class="loader-dot"></div></div></div>';
    try {
      const res = await window.kino.bookmarks();
      const folders = res?.items || [];
      bd.innerHTML = `
        <div class="modal-card">
          <h3 style="margin-bottom:14px;">Добавить в закладки</h3>
          <div style="display:flex;gap:8px;margin-bottom:12px;">
            <input id="bm-new-name" class="glass-select" style="flex:1;height:36px;user-select:text;" placeholder="Новая папка…" />
            <button id="bm-new-create" class="glass-pill" style="height:36px;">+ Создать</button>
          </div>
          <div style="display:flex;flex-direction:column;gap:6px;max-height:260px;overflow-y:auto;margin-bottom:16px;">
            ${folders.map((f) => `<button class="nav-item" data-add-bm="${f.id}" data-bm-title="${esc(f.title)}"><span class="nav-ico">⚑</span><span class="nav-lbl">${esc(f.title)}</span><span class="muted">${f.count ?? 0}</span></button>`).join('') || '<div class="muted">Папок пока нет</div>'}
          </div>
          <div style="display:flex;justify-content:flex-end;">
            <button id="bm-close" class="glass-pill">Закрыть</button>
          </div>
        </div>
      `;
      $('#bm-close').addEventListener('click', () => bd.classList.add('hidden'));
      $('#bm-new-create').addEventListener('click', async () => {
        const name = $('#bm-new-name').value.trim();
        if (!name) return;
        const created = await window.kino.createBookmarkFolder(name);
        const newFid = created?.folder?.id || created?.id;
        if (newFid) {
          await window.kino.addBookmark(itemId, newFid);
          bd.classList.add('hidden');
          toast(`Добавлено в новую папку «${name}»`);
        } else {
          openBookmarkModal(itemId);
        }
      });
      $$('[data-add-bm]', bd).forEach((btn) => {
        btn.addEventListener('click', async () => {
          await window.kino.addBookmark(itemId, Number(btn.dataset.addBm));
          bd.classList.add('hidden');
          toast(`Добавлено в «${btn.dataset.bmTitle || 'закладки'}»`);
        });
      });
    } catch (_) {
      bd.classList.add('hidden');
      toast('Ошибка загрузки папок');
    }
  }

  // ---- Settings Screen ----
  async function renderSettings(vp) {
    const s = state.settings;
    const accents = ['#7CC4FA', '#1D7BE8', '#22C55E', '#A855F7', '#F59E0B', '#EF4444', '#E2E6EC'];
    const subEnd = state.user?.subscription?.end_time
      ? new Date(state.user.subscription.end_time * 1000).toLocaleDateString('ru-RU')
      : '—';

    vp.innerHTML = `
      <div class="section-header"><h2 class="section-title">Настройки</h2></div>
      <div class="settings-grid">
        <div class="settings-card">
          <h3>Внешний вид</h3>
          <div class="setting-row">
            <div>
              <div class="setting-label">Тема оформления</div>
              <div class="setting-desc">«Авто» автоматически повторяет тему ${window.kino.platform === 'darwin' ? 'macOS' : 'Windows'}</div>
            </div>
            <div class="seg-group" id="set-theme">
              <button class="seg-btn ${s.themeMode === 'system' ? 'active' : ''}" data-val="system">Авто</button>
              <button class="seg-btn ${s.themeMode === 'light' ? 'active' : ''}" data-val="light">Светлая</button>
              <button class="seg-btn ${s.themeMode === 'dark' ? 'active' : ''}" data-val="dark">Тёмная</button>
            </div>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">Акцентный цвет</div>
              <div class="setting-desc">Цвет кнопок и выделения</div>
            </div>
            <div class="swatch-row">
              ${accents.map((c) => `<button class="swatch ${(s.accent || '').toUpperCase() === c ? 'active' : ''}" data-accent="${c}" style="background:${c}"></button>`).join('')}
            </div>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">Стартовый экран</div>
              <div class="setting-desc">Открывается при запуске приложения</div>
            </div>
            <div class="seg-group" id="set-start">
              <button class="seg-btn ${s.startPage === 'home' ? 'active' : ''}" data-val="home">Главная</button>
              <button class="seg-btn ${s.startPage === 'movies' ? 'active' : ''}" data-val="movies">Фильмы</button>
            </div>
          </div>
        </div>

        <div class="settings-card">
          <h3>Воспроизведение</h3>
          <div class="setting-row">
            <div>
              <div class="setting-label">Качество по умолчанию</div>
              <div class="setting-desc">Автовыбор потока при запуске</div>
            </div>
            <select id="set-quality" class="glass-select">
              <option value="4K">4K (2160p)</option>
              <option value="1080p">Full HD (1080p)</option>
              <option value="720p">HD (720p)</option>
              <option value="480p">SD (480p)</option>
            </select>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">Автопереключение серий</div>
              <div class="setting-desc">Отсчёт 5 сек перед следующей серией</div>
            </div>
            <button id="set-autonext" class="toggle-chip ${s.autoNext !== false ? 'active' : ''}">${s.autoNext !== false ? 'Включено' : 'Выкл'}</button>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">Язык озвучки по умолчанию</div>
              <div class="setting-desc">Запоминается при выборе в плеере</div>
            </div>
            <select id="set-pref-audio" class="glass-select">
              <option value="RU">Русский (RU)</option>
              <option value="EN">Оригинал (EN)</option>
              <option value="UK">Украинский (UK)</option>
            </select>
          </div>
        </div>

        <div class="settings-card">
          <h3>Сеть и зеркала API</h3>
          <div class="setting-row">
            <div>
              <div class="setting-label">Текущее зеркало</div>
              <div class="setting-desc">Автоматический откат при недоступности</div>
            </div>
            <select id="set-mirror" class="glass-select">
              <option value="direct">Без зеркала (напрямую)</option>
              ${(s.mirrors || []).map((m) => `<option value="${esc(m)}">${esc(m.replace('https://', '').replace('/', ''))}</option>`).join('')}
            </select>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">Проверка доступности</div>
              <div class="setting-desc" id="ping-result">Нажмите для замера задержки</div>
            </div>
            <button id="btn-ping-mirrors" class="glass-pill">Проверить</button>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">Папка загрузок</div>
              <div class="setting-desc" id="set-dl-dir">${esc(s.downloadDir || 'По умолчанию (Загрузки/KinoWatch)')}</div>
            </div>
            <button id="btn-pick-dldir" class="glass-pill">Выбрать…</button>
          </div>
        </div>

        <div class="settings-card">
          <h3>Аккаунт и приложение</h3>
          <div class="setting-row">
            <div>
              <div class="setting-label">${esc(state.user?.username || 'Пользователь')}</div>
              <div class="setting-desc">Подписка активна до ${esc(subEnd)}</div>
            </div>
            <button id="btn-logout" class="glass-pill" style="color:#EF4444;">Выйти</button>
          </div>
          <div class="setting-row">
            <div>
              <div class="setting-label">KinoWatch Desktop</div>
              <div class="setting-desc">Версия 1.2.7 · Нативный клиент ${window.kino.platform === 'darwin' ? 'macOS' : 'Windows'} (H.264/HEVC/AAC)</div>
            </div>
          </div>
        </div>

        <div class="settings-card" style="grid-column: 1 / -1;">
          <h3>Горячие клавиши и управление</h3>
          <div class="hotkeys-grid">
            <div class="hotkey-row"><span>Пауза / Старт</span><span class="kbd">Space / K</span></div>
            <div class="hotkey-row"><span>Перемотка ±5 сек</span><span class="kbd">← / →</span></div>
            <div class="hotkey-row"><span>Перемотка ±30 сек</span><span class="kbd">Shift + ← / →</span></div>
            <div class="hotkey-row"><span>Громкость</span><span class="kbd">↑ / ↓ или Колёсико</span></div>
            <div class="hotkey-row"><span>Полный экран</span><span class="kbd">F / 2×Клик</span></div>
            <div class="hotkey-row"><span>Картинка в картинке</span><span class="kbd">P</span></div>
            <div class="hotkey-row"><span>Смена озвучки / CC</span><span class="kbd">A / C</span></div>
            <div class="hotkey-row"><span>Следующая серия</span><span class="kbd">N</span></div>
            <div class="hotkey-row"><span>Скорость</span><span class="kbd">[ / ]</span></div>
            <div class="hotkey-row"><span>Меню серии / карточки</span><span class="kbd">ПКМ</span></div>
            <div class="hotkey-row"><span>Свернуть из полного экрана</span><span class="kbd">Esc</span></div>
            <div class="hotkey-row"><span>Назад / Вперёд</span><span class="kbd">${window.kino.platform === 'darwin' ? '⌥+← / ⌥+→' : 'Alt+← / Alt+→'}</span></div>
            <div class="hotkey-row"><span>Поиск</span><span class="kbd">${window.kino.platform === 'darwin' ? '⌘ + K' : 'Ctrl + K'}</span></div>
          </div>
        </div>
      </div>
    `;

    $('#set-quality').value = s.quality || '4K';
    $('#set-mirror').value = s.mirror || '';
    $('#set-pref-audio').value = s.prefAudioLang || 'RU';

    $$('#set-theme .seg-btn').forEach((b) => b.addEventListener('click', async () => {
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ themeMode: b.dataset.val })) };
      applyTheme();
      renderSettings(vp);
    }));

    $$('[data-accent]', vp).forEach((b) => b.addEventListener('click', async () => {
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ accent: b.dataset.accent })) };
      applyTheme();
      renderSettings(vp);
    }));

    $$('#set-start .seg-btn').forEach((b) => b.addEventListener('click', async () => {
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ startPage: b.dataset.val })) };
      renderSettings(vp);
    }));

    $('#set-quality').addEventListener('change', async (e) => {
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ quality: e.target.value })) };
    });

    $('#set-pref-audio').addEventListener('change', async (e) => {
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ prefAudioLang: e.target.value, prefAudioName: '' })) };
      toast('Язык озвучки сохранён');
    });

    $('#btn-pick-dldir')?.addEventListener('click', async () => {
      const dir = await window.kino.downloadPickDir();
      if (dir) {
        state.settings.downloadDir = dir;
        $('#set-dl-dir').textContent = dir;
        toast('Папка загрузок обновлена');
      }
    });

    $('#set-autonext').addEventListener('click', async (e) => {
      const next = !(state.settings.autoNext !== false);
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ autoNext: next })) };
      e.currentTarget.classList.toggle('active', next);
      e.currentTarget.textContent = next ? 'Включено' : 'Выкл';
    });

    $('#set-mirror').addEventListener('change', async (e) => {
      state.settings = { ...state.settings, ...(await window.kino.saveSettings({ mirror: e.target.value })) };
      toast('Зеркало обновлено');
    });

    $('#btn-ping-mirrors').addEventListener('click', async (e) => {
      const btn = e.currentTarget;
      btn.textContent = 'Проверка…';
      const list = await window.kino.pingMirrors();
      $('#ping-result').textContent = list.map((r) => `${r.label || r.url.replace('https://', '').replace('/', '')}: ${r.ok ? r.ms + ' мс' : 'нет ответа'}`).join(' · ');
      btn.textContent = 'Проверить';
    });

    $('#btn-logout').addEventListener('click', async () => {
      await window.kino.logout();
      state.user = null;
      state.settings.isAuthenticated = false;
      showAuthOverlay();
    });
  }

  // ---- Auth Device Flow ----
  async function showAuthOverlay() {
    $('#auth-overlay').classList.remove('hidden');
    await startDeviceAuth();
  }

  async function startDeviceAuth() {
    if (state.authPollTimer) {
      clearInterval(state.authPollTimer);
      state.authPollTimer = null;
    }
    $('#auth-code').textContent = '……';
    $('#auth-status').textContent = 'Запрос кода у kino.watch…';
    try {
      const data = await window.kino.requestDeviceCode();
      state.authCodeData = data;
      $('#auth-code').textContent = data.user_code;
      $('#auth-status').textContent = 'Введите код на kino.watch/device (проверяем каждые 5 сек)…';

      const intervalMs = Math.max(4000, Number(data.interval || 5) * 1000);
      state.authPollTimer = setInterval(async () => {
        try {
          const res = await window.kino.pollDeviceToken(data.code);
          if (res.status === 'authorized') {
            clearInterval(state.authPollTimer);
            state.authPollTimer = null;
            $('#auth-overlay').classList.add('hidden');
            state.settings = await window.kino.getSettings();
            toast('Устройство успешно привязано!');
            await loadUserProfile();
            navigate(state.settings.startPage || 'home', {}, false);
          } else if (res.status === 'expired') {
            $('#auth-status').textContent = 'Срок кода истёк — нажмите «Новый код»';
            clearInterval(state.authPollTimer);
            state.authPollTimer = null;
          }
        } catch (_) {
        }
      }, intervalMs);
    } catch (err) {
      $('#auth-code').textContent = 'ОШИБКА';
      $('#auth-status').textContent = err?.message || 'Проверьте соединение или смените зеркало API';
    }
  }

  // ---- Always-Dark Cinema HLS/MP4 Player ----
  const pl = {
    hls: null,
    item: null,
    seasonNum: null,
    episode: null,
    isTrailer: false,
    files: [],
    currentFile: null,
    currentQuality: '',
    candidates: [],
    candIdx: 0,
    recoveredOnce: false,
    activeStreamUrl: '',
    subtitles: [],
    subCues: [],
    activeSubSource: '',
    activeSubKey: '',
    activeHlsTextTrack: null,
    audioTracks: [],
    activeAudioIdx: 0,
    audioPrefApplied: false,
    subPrefApplied: false,
    activePopoverAnchor: null,
    episodesSeasonIdx: 0,
    lastMouseX: -1,
    lastMouseY: -1,
    clickTimer: null,
    autoMarked: false,
    introDismissed: false,
    nextTimer: null,
    hideTimer: null,
    syncTimer: null,
    clockTimer: null,
    loadToken: 0,
    video: null,
  };

  function parseVttCues(vtt, shiftSec = 0) {
    const blocks = vtt.replace(/\r/g, '').split(/\n\n+/);
    const cues = [];
    const toSec = (t) => {
      const p = t.trim().split(':');
      if (p.length === 3) return Number(p[0]) * 3600 + Number(p[1]) * 60 + parseFloat(p[2]);
      if (p.length === 2) return Number(p[0]) * 60 + parseFloat(p[1]);
      return 0;
    };
    for (const blk of blocks) {
      const lines = blk.split('\n').filter(Boolean);
      const arrowIdx = lines.findIndex((l) => l.includes('-->'));
      if (arrowIdx === -1) continue;
      const [startS, endS] = lines[arrowIdx].split('-->');
      const start = Math.max(0, toSec(startS) + shiftSec);
      const end = Math.max(0, toSec(endS.split(' ')[0]) + shiftSec);
      const text = lines.slice(arrowIdx + 1).join('\n').replace(/<[^>]+>/g, '');
      if (text) cues.push({ start, end, text });
    }
    return cues;
  }

  function showPlayerToast(msg) {
    const t = $('#player-toast');
    t.textContent = msg;
    t.classList.remove('hidden');
    clearTimeout(t._tid);
    t._tid = setTimeout(() => t.classList.add('hidden'), 1800);
  }

  function cancelAutoNext() {
    clearInterval(pl.nextTimer);
    pl.nextTimer = null;
    $('#player-next-overlay')?.classList.add('hidden');
  }

  function hidePlayerError() {
    $('#player-error-overlay')?.classList.add('hidden');
  }

  function showPlayerError(msg) {
    $('#player-spinner')?.classList.add('hidden');
    const ov = $('#player-error-overlay');
    if (!ov) return;
    $('#pl-err-msg').textContent = msg || 'Поток недоступен или кодек не поддерживается.';
    ov.classList.remove('hidden');
  }

  function buildCandidates(fileObj) {
    const u = fileObj?.url || {};
    const raw = [
      u.hls4 ? { type: 'hls', url: u.hls4, label: 'HLS4' } : null,
      u.hls2 ? { type: 'hls', url: u.hls2, label: 'HLS2' } : null,
      u.hls ? { type: 'hls', url: u.hls, label: 'HLS' } : null,
      u.http ? { type: 'http', url: u.http, label: 'MP4' } : null,
    ].filter(Boolean);
    const seen = new Set();
    return raw.filter((c) => {
      if (seen.has(c.url)) return false;
      seen.add(c.url);
      return true;
    });
  }

  function openPlayer(item, seasonNum, episode, isTrailer = false, forceRestart = false) {
    const overlay = $('#player-overlay');
    const video = $('#video-el');
    cancelAutoNext();
    hidePlayerError();

    pl.video = video;
    pl.item = item;
    pl.seasonNum = seasonNum;
    pl.episode = episode;
    pl.isTrailer = isTrailer;
    pl.files = (episode.files || []).slice();
    pl.subtitles = Array.isArray(episode.subtitles) ? episode.subtitles : [];
    pl.subCues = [];
    pl.activeSubSource = '';
    pl.activeSubKey = '';
    pl.activeHlsTextTrack = null;
    pl.autoMarked = false;
    pl.introDismissed = false;
    $('#pl-skip-intro-wrap')?.classList.add('hidden');
    $('#player-sub-overlay').textContent = '';
    $('#pl-sub-btn').textContent = 'CC';
    $('#pl-sub-btn').classList.remove('active');
    $('#pl-popover').classList.add('hidden');
    $('#pl-progress-fill').style.width = '0%';
    $('#pl-progress-buf').style.width = '0%';
    $('#pl-progress-knob').style.left = '0%';
    $('#pl-elapsed').textContent = '00:00';
    $('#pl-remaining').textContent = '-00:00';
    if (video.textTracks) {
      for (const tt of Array.from(video.textTracks)) tt.mode = 'disabled';
    }

    // Restore persisted audio volume & speed
    video.volume = typeof state.settings.volume === 'number' ? state.settings.volume : 1;
    video.muted = Boolean(state.settings.muted);
    video.playbackRate = typeof state.settings.playbackRate === 'number' ? state.settings.playbackRate : 1;
    $('#pl-vol').value = video.volume;
    $('#pl-mute').textContent = (video.muted || video.volume === 0) ? '🔇' : '🔊';
    $('#pl-speed-btn').textContent = `${video.playbackRate}x`;

    const parts = (item.title || '').split(' / ');
    $('#pl-title').textContent = parts[0] || item.title || '';
    $('#pl-kicker').textContent = isTrailer
      ? 'ТРЕЙЛЕР'
      : (seasonNum ? `СЕЗОН ${seasonNum} · СЕРИЯ ${episode.number}${episode.title ? ' · ' + episode.title : ''}` : (item.year || 'ФИЛЬМ'));

    const hasSeasons = !isTrailer && (item.seasons?.length > 0);
    $('#pl-episodes-btn').classList.toggle('hidden', !hasSeasons);
    $('#pl-prev').classList.toggle('hidden', !hasSeasons);
    $('#pl-next').classList.toggle('hidden', !hasSeasons);

    const prefQ = state.settings.quality || '4K';
    const picked = pl.files.find((f) => String(f.quality).toUpperCase().includes(prefQ.replace('p', '').toUpperCase())) || pl.files[0];
    if (!picked) {
      toast('Нет доступных видеопотоков');
      return;
    }

    overlay.classList.remove('hidden');
    overlay.focus();

    const startTime = (!forceRestart && !isTrailer && episode.watching?.time > 5 && episode.watching?.status !== 1)
      ? Number(episode.watching.time)
      : 0;

    loadStreamFile(picked, startTime);
    startPlayerTimers();
    bumpPlayerIdle();
    requestAnimationFrame(updateSubtitleLayout);
  }

  function loadStreamFile(fileObj, seekSec = 0) {
    pl.currentFile = fileObj;
    pl.currentQuality = fileObj.quality || 'Auto';
    pl.candidates = buildCandidates(fileObj);
    pl.candIdx = 0;
    $('#pl-quality-btn').textContent = pl.currentQuality;
    hidePlayerError();
    loadCandidateAt(0, seekSec);
  }

  function loadCandidateAt(idx, seekSec = 0) {
    const token = ++pl.loadToken;
    const video = pl.video;
    if (pl.hls) {
      pl.hls.destroy();
      pl.hls = null;
    }
    video.pause();
    video.removeAttribute('src');
    video.load();

    if (idx >= pl.candidates.length) {
      showPlayerError('Не удалось открыть ни один поток (HLS / MP4). Попробуйте другое качество или зеркало API.');
      return;
    }

    const cand = pl.candidates[idx];
    pl.candIdx = idx;
    pl.recoveredOnce = false;
    pl.audioPrefApplied = false;
    pl.subPrefApplied = false;
    pl.activeStreamUrl = cand.url;
    $('#player-spinner').classList.remove('hidden');

    const tryNextCandidate = (reason) => {
      if (token !== pl.loadToken) return;
      if (pl.hls) {
        pl.hls.destroy();
        pl.hls = null;
      }
      if (idx + 1 < pl.candidates.length) {
        loadCandidateAt(idx + 1, seekSec);
      } else {
        showPlayerError(reason || 'Ошибка декодирования или загрузки потока');
      }
    };

    const startPlayback = () => {
      if (token !== pl.loadToken) return;
      $('#player-spinner').classList.add('hidden');
      if (seekSec > 0 && isFinite(video.duration || 0)) {
        video.currentTime = seekSec;
      }
      video.playbackRate = typeof state.settings.playbackRate === 'number' ? state.settings.playbackRate : 1;
      video.play().catch(() => {});
    };

    if (cand.type === 'hls' && window.Hls && window.Hls.isSupported()) {
      const hls = new window.Hls({
        enableWorker: true,
        maxBufferLength: 30,
        maxMaxBufferLength: 60,
        backBufferLength: 30,
        fragLoadingTimeOut: 15000,
        manifestLoadingTimeOut: 12000,
        renderTextTracksNatively: true,
      });
      pl.hls = hls;
      hls.loadSource(cand.url);
      hls.attachMedia(video);

      hls.on(window.Hls.Events.MANIFEST_PARSED, () => {
        if (token !== pl.loadToken) return;
        applyPreferredAudioTrack(hls);
        applyPreferredSubtitle();
        startPlayback();
        syncAudioLabel();
      });

      hls.on(window.Hls.Events.AUDIO_TRACKS_UPDATED, () => {
        if (token !== pl.loadToken) return;
        applyPreferredAudioTrack(hls);
        syncAudioLabel();
      });
      hls.on(window.Hls.Events.AUDIO_TRACK_SWITCHED, () => {
        if (token === pl.loadToken) syncAudioLabel();
      });
      hls.on(window.Hls.Events.SUBTITLE_TRACKS_UPDATED, () => {
        if (token !== pl.loadToken) return;
        pl.subPrefApplied = false;
        applyPreferredSubtitle();
        if (!pl.activeSubKey || pl.activeSubSource !== 'hls') {
          hls.subtitleTrack = -1;
          hls.subtitleDisplay = false;
        }
        syncHlsSubtitleCues();
      });
      hls.on(window.Hls.Events.SUBTITLE_TRACK_SWITCH, () => {
        if (token === pl.loadToken) syncHlsSubtitleCues();
      });
      if (window.Hls.Events.SUBTITLE_FRAG_PROCESSED) {
        hls.on(window.Hls.Events.SUBTITLE_FRAG_PROCESSED, () => {
          if (token === pl.loadToken) syncHlsSubtitleCues();
        });
      }

      hls.on(window.Hls.Events.ERROR, (_, data) => {
        if (token !== pl.loadToken || !data || !data.fatal) return;
        if (data.type === window.Hls.ErrorTypes.MEDIA_ERROR && !pl.recoveredOnce) {
          pl.recoveredOnce = true;
          hls.recoverMediaError();
          return;
        }
        tryNextCandidate(`Ошибка потока (${cand.label}: ${data.details || data.type})`);
      });
    } else {
      video.src = cand.url;
      const onLoaded = () => {
        video.removeEventListener('error', onErr);
        if (token !== pl.loadToken) return;
        applyPreferredAudioTrack(null);
        applyPreferredSubtitle();
        startPlayback();
        syncAudioLabel();
      };
      const onErr = () => {
        video.removeEventListener('loadedmetadata', onLoaded);
        if (token !== pl.loadToken) return;
        tryNextCandidate(`Ошибка загрузки ${cand.label}`);
      };
      video.addEventListener('loadedmetadata', onLoaded, { once: true });
      video.addEventListener('error', onErr, { once: true });
    }
  }

  function getPlayerAudioTracks() {
    if (pl.hls && pl.hls.audioTracks && pl.hls.audioTracks.length) {
      return {
        source: 'hls',
        activeIdx: pl.hls.audioTrack >= 0 ? pl.hls.audioTrack : 0,
        tracks: pl.hls.audioTracks.map((t, i) => ({
          idx: i,
          lang: t.lang || '',
          name: t.name || shortLang(t.lang, t.name),
        })),
      };
    }
    const nativeList = pl.video && pl.video.audioTracks ? Array.from(pl.video.audioTracks) : [];
    if (nativeList.length) {
      const activeIdx = Math.max(0, nativeList.findIndex((t) => t.enabled));
      return {
        source: 'native',
        activeIdx,
        tracks: nativeList.map((t, i) => ({
          idx: i,
          lang: t.language || '',
          name: t.label || shortLang(t.language, t.label) || `Дорожка ${i + 1}`,
        })),
      };
    }
    return { source: 'none', activeIdx: 0, tracks: [] };
  }

  function selectPlayerAudioTrack(idx, persist = true) {
    const info = getPlayerAudioTracks();
    const tr = info.tracks[idx];
    if (!tr) return null;
    if (info.source === 'hls' && pl.hls) {
      pl.hls.audioTrack = idx;
    } else if (info.source === 'native' && pl.video && pl.video.audioTracks) {
      const nativeList = Array.from(pl.video.audioTracks);
      nativeList.forEach((t, i) => { t.enabled = i === idx; });
      // Nudge currentTime slightly so Chromium flushes audio decoder to the newly selected track
      if (isFinite(pl.video.currentTime)) {
        const cur = pl.video.currentTime;
        pl.video.currentTime = cur;
      }
    }
    if (persist) {
      const code = shortLang(tr.lang, tr.name);
      const name = tr.name || '';
      state.settings.prefAudioLang = code;
      state.settings.prefAudioName = name;
      window.kino.saveSettings({ prefAudioLang: code, prefAudioName: name }).then((s) => { state.settings = { ...state.settings, ...s }; }).catch(() => {});
    }
    syncAudioLabel();
    return tr;
  }

  function applyPreferredAudioTrack(hls) {
    const info = hls
      ? (hls.audioTracks && hls.audioTracks.length
        ? { source: 'hls', activeIdx: hls.audioTrack, tracks: hls.audioTracks.map((t, i) => ({ idx: i, lang: t.lang || '', name: t.name || '' })) }
        : { source: 'none', activeIdx: 0, tracks: [] })
      : getPlayerAudioTracks();
    if (!info.tracks.length || pl.audioPrefApplied) return;
    pl.audioPrefApplied = true;
    const prefName = String(state.settings.prefAudioName || '').trim().toLowerCase();
    const prefCode = state.settings.prefAudioLang ? shortLang(state.settings.prefAudioLang, state.settings.prefAudioLang) : '';
    let idx = -1;
    if (prefName) {
      idx = info.tracks.findIndex((t) => (t.name || '').trim().toLowerCase() === prefName);
      if (idx < 0 && /(ориг|orig|англ|eng|english)/.test(prefName)) {
        idx = info.tracks.findIndex((t) => /(ориг|orig|англ|eng|english)/i.test(t.name || ''));
      }
      if (idx < 0) {
        const studios = ['lostfilm', 'hdrezka', 'red head', 'rhs', 'кубик', 'tvshows', 'jaskier', 'newstudio', 'alexfilm', 'baibako', 'amedia', 'дубляж'];
        const matchedStudio = studios.find((kw) => prefName.includes(kw));
        if (matchedStudio) {
          idx = info.tracks.findIndex((t) => (t.name || '').toLowerCase().includes(matchedStudio));
        }
      }
    }
    if (idx < 0 && prefCode) {
      idx = info.tracks.findIndex((t) => shortLang(t.lang, t.name) === prefCode);
    }
    if (idx >= 0 && idx !== info.activeIdx) {
      selectPlayerAudioTrack(idx, false);
    }
  }

  function syncAudioLabel() {
    const btn = $('#pl-audio-btn');
    const info = getPlayerAudioTracks();
    if (info.tracks.length) {
      pl.audioTracks = info.tracks;
      pl.activeAudioIdx = info.activeIdx;
      const tr = info.tracks[info.activeIdx];
      btn.textContent = shortLang(tr?.lang, tr?.name);
    } else if (pl.episode?.audios?.length) {
      const a = pl.episode.audios[0];
      btn.textContent = shortLang(a.lang, a.type?.title || a.author?.title);
    } else {
      btn.textContent = 'RU';
    }
  }

  function getSubtitleOptions() {
    const out = [];
    const hlsTracks = (pl.hls && pl.hls.subtitleTracks) || [];
    hlsTracks.forEach((t, i) => {
      const code = shortLang(t.lang, t.name);
      const rawName = (t.name || '').trim();
      const label = rawName ? `${rawName} (${code})` : code;
      out.push({ key: `hls:${i}`, source: 'hls', hlsIdx: i, lang: code, label });
    });
    (pl.subtitles || []).forEach((s, i) => {
      const code = shortLang(s.lang, s.lang);
      const label = (s.lang ? String(s.lang).toUpperCase() : code) + (s.forced ? ' (Forced)' : '') + (hlsTracks.length ? ' · SRT' : '');
      out.push({ key: `ext:${i}`, source: 'ext', extIdx: i, url: s.url, isLocal: Boolean(s.isLocal), shift: Number(s.shift || 0), lang: code, label });
    });
    return out;
  }

  function renderActiveHlsCueOverlay() {
    if (pl.activeSubSource !== 'hls' || !pl.video?.textTracks) return;
    const tt = pl.activeHlsTextTrack;
    if (tt && tt.mode === 'hidden') {
      const lines = Array.from(tt.activeCues || []).map((c) => c.text).filter(Boolean);
      $('#player-sub-overlay').textContent = lines.join('\n').replace(/<[^>]+>/g, '');
      return;
    }
    $('#player-sub-overlay').textContent = '';
  }

  function syncHlsSubtitleCues() {
    const video = pl.video;
    if (!video?.textTracks) return;
    const allTracks = Array.from(video.textTracks);
    const activeIdx = (pl.activeSubSource === 'hls' && pl.hls) ? pl.hls.subtitleTrack : -1;
    const hlsMeta = activeIdx >= 0 ? (pl.hls?.subtitleTracks?.[activeIdx] || null) : null;
    pl.activeHlsTextTrack = null;

    allTracks.forEach((tt, idx) => {
      if (!tt._kinoBound) {
        tt._kinoBound = true;
        tt.addEventListener('cuechange', renderActiveHlsCueOverlay);
      }
      const isMatch = activeIdx >= 0 && (
        (hlsMeta && tt.label && hlsMeta.name && tt.label === hlsMeta.name) ||
        (hlsMeta && !tt.label && tt.language && hlsMeta.lang && tt.language === hlsMeta.lang) ||
        idx === activeIdx
      );
      if (isMatch && !pl.activeHlsTextTrack) {
        pl.activeHlsTextTrack = tt;
        tt.mode = 'hidden';
      } else {
        tt.mode = 'disabled';
      }
    });
    renderActiveHlsCueOverlay();
  }

  function applyPreferredSubtitle() {
    if (pl.isTrailer || pl.subPrefApplied) return;
    const prefLang = String(state.settings.prefSubLang || '').trim().toUpperCase();
    const prefName = String(state.settings.prefSubName || '').trim().toLowerCase();
    if (!prefLang && !prefName) return;

    const opts = getSubtitleOptions();
    if (!opts.length) return;

    let match = null;
    if (prefName) {
      match = opts.find((o) => String(o.label || '').trim().toLowerCase() === prefName);
    }
    if (!match && prefLang) {
      match = opts.find((o) => o.lang.toUpperCase() === prefLang && !/forced/i.test(o.label || ''))
        || opts.find((o) => o.lang.toUpperCase() === prefLang);
    }
    if (match) {
      pl.subPrefApplied = true;
      selectSubtitle(match, true);
    }
  }

  async function selectSubtitle(optOrNull, silent = false) {
    const chip = $('#pl-sub-btn');
    if (!optOrNull) {
      pl.activeSubSource = '';
      pl.activeSubKey = '';
      pl.subCues = [];
      if (pl.hls) {
        pl.hls.subtitleTrack = -1;
        pl.hls.subtitleDisplay = false;
      }
      syncHlsSubtitleCues();
      $('#player-sub-overlay').textContent = '';
      chip.classList.remove('active');
      chip.textContent = 'CC';
      state.settings.prefSubLang = '';
      state.settings.prefSubName = '';
      window.kino.saveSettings({ prefSubLang: '', prefSubName: '' }).then((s) => { state.settings = { ...state.settings, ...s }; }).catch(() => {});
      if (!silent) showPlayerToast('Субтитры выключены');
      return;
    }

    pl.activeSubSource = optOrNull.source;
    pl.activeSubKey = optOrNull.key;
    const code = optOrNull.lang || 'CC';
    const subLabel = optOrNull.label || '';
    chip.classList.add('active');
    chip.textContent = code;
    state.settings.prefSubLang = code;
    state.settings.prefSubName = subLabel;
    window.kino.saveSettings({ prefSubLang: code, prefSubName: subLabel }).then((s) => { state.settings = { ...state.settings, ...s }; }).catch(() => {});

    if (optOrNull.source === 'hls') {
      pl.subCues = [];
      $('#player-sub-overlay').textContent = '';
      if (pl.hls) {
        pl.hls.subtitleDisplay = true;
        pl.hls.subtitleTrack = optOrNull.hlsIdx;
      }
      syncHlsSubtitleCues();
      setTimeout(syncHlsSubtitleCues, 150);
      if (!silent) showPlayerToast(`Субтитры: ${optOrNull.label}`);
      return;
    }

    // External SRT / VTT subtitle file
    const subToken = pl.loadToken;
    if (pl.hls) {
      pl.hls.subtitleTrack = -1;
      pl.hls.subtitleDisplay = false;
    }
    syncHlsSubtitleCues();
    try {
      const vtt = optOrNull.isLocal
        ? await fetch(optOrNull.url).then((r) => r.text())
        : await window.kino.subtitleVtt(optOrNull.url);
      if (subToken !== pl.loadToken) return;
      pl.subCues = parseVttCues(vtt, optOrNull.shift || 0);
      if (!silent) showPlayerToast(`Субтитры: ${optOrNull.label}`);
    } catch (_) {
      if (!silent) toast('Не удалось загрузить файл субтитров');
    }
  }

  function sendProgress() {
    if (pl.isTrailer || !pl.item?.id || !pl.episode || !pl.video) return;
    const t = Math.floor(pl.video.currentTime || 0);
    if (t <= 0) return;
    window.kino.markTime({
      id: pl.item.id,
      video: pl.episode.number,
      time: t,
      season: pl.seasonNum || undefined,
    }).catch(() => {});
  }

  function closePlayer() {
    pl.loadToken++;
    cancelAutoNext();
    hidePlayerError();
    sendProgress();
    clearInterval(pl.syncTimer);
    clearInterval(pl.clockTimer);
    clearTimeout(pl.hideTimer);
    if (document.pictureInPictureElement) {
      document.exitPictureInPicture().catch(() => {});
    }
    if (pl.hls) {
      pl.hls.destroy();
      pl.hls = null;
    }
    if (pl.video) {
      pl.video.pause();
      pl.video.removeAttribute('src');
      pl.video.load();
    }
    $('#player-overlay').classList.add('hidden');
    $('#pl-popover').classList.add('hidden');
    $('#pl-skip-intro')?.classList.add('hidden');
    window.kino.fullscreen(false).catch(() => {});
    if (state.route === 'home' || state.route === 'detail' || state.route === 'history' || state.route === 'watching') {
      renderRoute(state.route, state.routeParams);
    }
  }

  function getAdjacentEpisode(delta) {
    if (!pl.item?.seasons || !pl.seasonNum || !pl.episode) return null;
    const sIdx = pl.item.seasons.findIndex((s) => Number(s.number) === Number(pl.seasonNum));
    if (sIdx === -1) return null;
    const s = pl.item.seasons[sIdx];
    const eIdx = s.episodes.findIndex((e) => Number(e.number) === Number(pl.episode.number));
    if (eIdx === -1) return null;
    const nextEp = s.episodes[eIdx + delta];
    if (nextEp) return { seasonNum: s.number, episode: nextEp };
    const nextSeason = pl.item.seasons[sIdx + delta];
    if (nextSeason?.episodes?.length) {
      const targetEp = delta > 0 ? nextSeason.episodes[0] : nextSeason.episodes[nextSeason.episodes.length - 1];
      return { seasonNum: nextSeason.number, episode: targetEp };
    }
    return null;
  }

  function stepEpisode(delta) {
    const target = getAdjacentEpisode(delta);
    if (!target) {
      showPlayerToast(delta > 0 ? 'Это последняя серия' : 'Это первая серия');
      return;
    }
    sendProgress();
    openPlayer(pl.item, target.seasonNum, target.episode);
  }

  function startAutoNextCountdown() {
    const target = getAdjacentEpisode(1);
    if (!target) return;
    cancelAutoNext();
    let secLeft = 5;
    const ov = $('#player-next-overlay');
    const titleEl = $('#pl-next-title');
    const subEl = $('#pl-next-sub');
    titleEl.textContent = `S${target.seasonNum}E${target.episode.number} · ${target.episode.title || `Серия ${target.episode.number}`}`;
    subEl.textContent = `Запуск через ${secLeft} сек…`;
    ov.classList.remove('hidden');

    pl.nextTimer = setInterval(() => {
      secLeft -= 1;
      if (secLeft <= 0) {
        cancelAutoNext();
        openPlayer(pl.item, target.seasonNum, target.episode);
      } else {
        subEl.textContent = `Запуск через ${secLeft} сек…`;
      }
    }, 1000);
  }

  function updateClockUI() {
    const now = new Date();
    const hh = String(now.getHours()).padStart(2, '0');
    const mm = String(now.getMinutes()).padStart(2, '0');
    $('#pl-clock').textContent = `${hh}:${mm}`;
    const rem = (pl.video && isFinite(pl.video.duration)) ? Math.max(0, pl.video.duration - pl.video.currentTime) : 0;
    if (rem > 0) {
      const endDt = new Date(now.getTime() + rem * 1000);
      $('#pl-ends').textContent = `до ${String(endDt.getHours()).padStart(2, '0')}:${String(endDt.getMinutes()).padStart(2, '0')}`;
    } else {
      $('#pl-ends').textContent = '';
    }
  }

  function syncPlayerProgressUI() {
    const video = pl.video;
    if (!video) return;
    const dur = video.duration || 0;
    const cur = video.currentTime || 0;
    const pct = dur > 0 ? Math.min(100, (cur / dur) * 100) : 0;
    $('#pl-progress-fill').style.width = `${pct}%`;
    $('#pl-progress-knob').style.left = `${pct}%`;
    $('#pl-elapsed').textContent = fmtTime(cur);
    $('#pl-remaining').textContent = dur > 0 ? `-${fmtTime(dur - cur)}` : '-00:00';
    if (video.buffered.length > 0 && dur > 0) {
      const bufEnd = video.buffered.end(video.buffered.length - 1);
      $('#pl-progress-buf').style.width = `${Math.min(100, (bufEnd / dur) * 100)}%`;
    }
  }

  function startPlayerTimers() {
    clearInterval(pl.syncTimer);
    clearInterval(pl.clockTimer);
    updateClockUI();
    pl.clockTimer = setInterval(() => {
      if (document.hidden || $('#player-overlay').classList.contains('idle')) return;
      updateClockUI();
    }, 10000);
    pl.syncTimer = setInterval(sendProgress, 15000);
  }

  function updateSubtitleLayout() {
    const ov = $('#player-overlay');
    const video = pl.video || $('#video-el');
    const sub = $('#player-sub-overlay');
    if (!ov || !video || !sub || ov.classList.contains('hidden')) return;

    const cw = ov.clientWidth || window.innerWidth;
    const ch = ov.clientHeight || window.innerHeight;
    const vw = video.videoWidth || 16;
    const vh = video.videoHeight || 9;
    const isCover = video.classList.contains('cover');

    let renderedH = ch;
    let letterboxBottom = 0;
    if (!isCover && vh > 0 && cw > 0 && ch > 0) {
      const videoAR = vw / vh;
      const boxAR = cw / ch;
      if (videoAR > boxAR) {
        renderedH = cw / videoAR;
        letterboxBottom = Math.max(0, (ch - renderedH) / 2);
      } else {
        renderedH = ch;
      }
    }

    const fontSize = Math.round(Math.max(15, Math.min(34, renderedH * 0.042)));
    sub.style.fontSize = `${fontSize}px`;

    const baseBottom = Math.max(28, Math.round(letterboxBottom + renderedH * 0.055));
    const controlsVisible = !ov.classList.contains('idle');
    const bottomBarH = $('#player-bottom')?.offsetHeight || 110;
    const finalBottom = controlsVisible ? Math.max(baseBottom, bottomBarH + 30) : baseBottom;
    sub.style.bottom = `${finalBottom}px`;
  }

  function bumpPlayerIdle() {
    const ov = $('#player-overlay');
    const wasIdle = ov.classList.contains('idle');
    ov.classList.remove('idle');
    if (wasIdle) {
      syncPlayerProgressUI();
      updateClockUI();
    }
    updateSubtitleLayout();
    clearTimeout(pl.hideTimer);
    if (pl.video && !pl.video.paused && $('#pl-popover').classList.contains('hidden')) {
      pl.hideTimer = setTimeout(() => {
        ov.classList.add('idle');
        updateSubtitleLayout();
      }, 3200);
    }
  }

  function positionPlayerPopover(anchorEl) {
    const pop = $('#pl-popover');
    const ov = $('#player-overlay');
    if (!pop || !ov || !anchorEl || pop.classList.contains('hidden')) return;
    const ovRect = ov.getBoundingClientRect();
    const aRect = anchorEl.getBoundingClientRect();
    const popW = pop.offsetWidth || 240;
    const left = Math.max(14, Math.min(aRect.left - ovRect.left + (aRect.width - popW) / 2, ovRect.width - popW - 14));
    const bottom = Math.max(84, (ovRect.bottom - aRect.top) + 12);
    pop.style.left = `${Math.round(left)}px`;
    pop.style.right = 'auto';
    pop.style.bottom = `${Math.round(bottom)}px`;
  }

  function openPlayerPopover(title, itemsHtml, onBind, anchorEl = null) {
    const pop = $('#pl-popover');
    if (pop.dataset.title === title && !pop.classList.contains('hidden')) {
      pop.classList.add('hidden');
      pl.activePopoverAnchor = null;
      return;
    }
    pop.dataset.title = title;
    pop.innerHTML = `<div class="pl-pop-title">${esc(title)}</div>${itemsHtml}`;
    pop.classList.remove('hidden');
    pl.activePopoverAnchor = anchorEl;
    if (anchorEl) positionPlayerPopover(anchorEl);
    onBind(pop);
    bumpPlayerIdle();
  }

  async function togglePiP() {
    const video = pl.video;
    if (!video) return;
    try {
      if (document.pictureInPictureElement) {
        await document.exitPictureInPicture();
      } else if (document.pictureInPictureEnabled) {
        await video.requestPictureInPicture();
      }
    } catch (_) {
      showPlayerToast('PiP недоступен');
    }
  }

  function bindPlayerEvents() {
    const ov = $('#player-overlay');
    const video = $('#video-el');

    $('#pl-back').addEventListener('click', closePlayer);
    $('#pl-win-min')?.addEventListener('click', () => window.kino.minimize());
    $('#pl-win-max')?.addEventListener('click', () => window.kino.maximize());
    $('#pl-win-close')?.addEventListener('click', () => { sendProgress(); window.kino.close(); });
    ov.addEventListener('mousemove', (e) => {
      if (e.clientX === pl.lastMouseX && e.clientY === pl.lastMouseY) return;
      pl.lastMouseX = e.clientX;
      pl.lastMouseY = e.clientY;
      bumpPlayerIdle();
    });

    if (video.textTracks && !video.textTracks._kinoListBound) {
      video.textTracks._kinoListBound = true;
      video.textTracks.addEventListener('addtrack', syncHlsSubtitleCues);
      video.textTracks.addEventListener('change', syncHlsSubtitleCues);
    }

    $('#pl-skip-intro')?.addEventListener('click', () => {
      pl.introDismissed = true;
      video.currentTime = Math.min(video.duration || 0, (video.currentTime || 0) + 85);
      $('#pl-skip-intro-wrap')?.classList.add('hidden');
      showPlayerToast('Заставка пропущена (+85с)');
    });
    $('#pl-skip-intro-close')?.addEventListener('click', () => {
      pl.introDismissed = true;
      $('#pl-skip-intro-wrap')?.classList.add('hidden');
    });

    $('#pl-next-now').addEventListener('click', () => {
      cancelAutoNext();
      stepEpisode(1);
    });
    $('#pl-next-cancel').addEventListener('click', cancelAutoNext);
    $('#pl-err-retry').addEventListener('click', () => {
      hidePlayerError();
      if (pl.currentFile) loadStreamFile(pl.currentFile, video.currentTime || 0);
    });
    $('#pl-err-quality').addEventListener('click', () => $('#pl-quality-btn').click());
    $('#pl-err-close').addEventListener('click', closePlayer);

    video.addEventListener('waiting', () => $('#player-spinner').classList.remove('hidden'));
    video.addEventListener('playing', () => $('#player-spinner').classList.add('hidden'));
    video.addEventListener('loadedmetadata', updateSubtitleLayout);
    video.addEventListener('resize', updateSubtitleLayout);
    video.addEventListener('play', () => { $('#pl-play').textContent = '❚❚'; cancelAutoNext(); bumpPlayerIdle(); });
    video.addEventListener('pause', () => { $('#pl-play').textContent = '▶'; sendProgress(); ov.classList.remove('idle'); updateSubtitleLayout(); });
    video.addEventListener('ended', () => {
      sendProgress();
      if (!pl.isTrailer && pl.item && pl.episode && !isEpWatched(pl.episode)) {
        toggleSingleEpisodeWatched(pl.item, pl.seasonNum, pl.episode, 1).catch(() => {});
      }
      if (state.settings.autoNext !== false && pl.seasonNum) {
        startAutoNextCountdown();
      }
    });

    video.addEventListener('timeupdate', () => {
      const dur = video.duration || 0;
      const cur = video.currentTime || 0;
      if (!ov.classList.contains('idle')) {
        syncPlayerProgressUI();
      }
      if (pl.activeSubSource === 'ext' && pl.subCues.length) {
        const cue = pl.subCues.find((c) => cur >= c.start && cur <= c.end);
        $('#player-sub-overlay').textContent = cue ? cue.text : '';
      }
      const skipWrap = $('#pl-skip-intro-wrap');
      if (skipWrap) {
        const showSkip = !pl.introDismissed && !pl.isTrailer && Boolean(pl.seasonNum) && cur >= 10 && cur <= 180 && $('#player-next-overlay')?.classList.contains('hidden');
        skipWrap.classList.toggle('hidden', !showSkip);
      }
      if (!pl.autoMarked && !pl.isTrailer && dur > 30 && cur / dur >= 0.9 && pl.item && pl.episode) {
        pl.autoMarked = true;
        toggleSingleEpisodeWatched(pl.item, pl.seasonNum, pl.episode, 1).catch(() => {});
      }
    });

    ov.addEventListener('click', (e) => {
      if (e.target.closest('#pl-popover, #pl-quality-btn, #pl-speed-btn, #pl-audio-btn, #pl-sub-btn, #pl-episodes-btn, #pl-err-quality')) return;
      if (!$('#pl-popover').classList.contains('hidden')) {
        $('#pl-popover').classList.add('hidden');
        pl.activePopoverAnchor = null;
      }
    });

    const togglePlay = () => {
      if (video.paused) video.play().catch(() => {});
      else video.pause();
    };
    $('#pl-play').addEventListener('click', togglePlay);
    video.addEventListener('click', (e) => {
      if (!$('#pl-popover').classList.contains('hidden')) {
        $('#pl-popover').classList.add('hidden');
        pl.activePopoverAnchor = null;
        return;
      }
      clearTimeout(pl.clickTimer);
      pl.clickTimer = setTimeout(() => {
        togglePlay();
      }, 200);
    });
    video.addEventListener('dblclick', () => {
      clearTimeout(pl.clickTimer);
      window.kino.fullscreen();
    });

    // Mouse wheel volume over video
    ov.addEventListener('wheel', (e) => {
      if (e.target.closest('#pl-popover')) return;
      e.preventDefault();
      const delta = e.deltaY < 0 ? 0.05 : -0.05;
      video.volume = Math.max(0, Math.min(1, Number((video.volume + delta).toFixed(2))));
      video.muted = video.volume === 0;
      $('#pl-vol').value = video.volume;
      $('#pl-mute').textContent = video.muted ? '🔇' : '🔊';
      window.kino.saveSettings({ volume: video.volume, muted: video.muted }).catch(() => {});
      showPlayerToast(`Громкость ${Math.round(video.volume * 100)}%`);
    }, { passive: false });

    // Video right-click context menu
    video.addEventListener('contextmenu', (e) => {
      e.preventDefault();
      e.stopPropagation();
      const epWatched = pl.episode ? isEpWatched(pl.episode) : false;
      showContextMenu(e.clientX, e.clientY, [
        { icon: video.paused ? '▶' : '❚❚', label: video.paused ? 'Воспроизвести' : 'Пауза', hint: 'Space', action: togglePlay },
        'sep',
        { icon: '🎬', label: `Качество (${pl.currentQuality})`, action: () => $('#pl-quality-btn').click() },
        { icon: '🔊', label: `Озвучка (${$('#pl-audio-btn').textContent})`, hint: 'A', action: () => $('#pl-audio-btn').click() },
        { icon: 'CC', label: 'Субтитры', hint: 'C', action: () => $('#pl-sub-btn').click() },
        { icon: '⏱', label: `Скорость (${video.playbackRate}x)`, action: () => $('#pl-speed-btn').click() },
        pl.episode && !pl.isTrailer ? {
          icon: epWatched ? '✕' : '✓',
          label: epWatched ? 'Снять отметку «Просмотрено»' : 'Отметить просмотренной',
          action: async () => {
            const next = await toggleSingleEpisodeWatched(pl.item, pl.seasonNum, pl.episode);
            showPlayerToast(next ? 'Отмечено просмотренным' : 'Отметка снята');
          },
        } : null,
        'sep',
        { icon: '⧉', label: 'Картинка в картинке (PiP)', hint: 'P', action: togglePiP },
        { icon: '⛶', label: 'Полный экран', hint: 'F', action: () => window.kino.fullscreen() },
        pl.activeStreamUrl ? {
          icon: '🔗',
          label: 'Копировать ссылку на поток',
          action: () => copyTitleAndToast(pl.activeStreamUrl),
        } : null,
      ], $('#pl-title').textContent);
    });

    $('#pl-rew').addEventListener('click', (e) => { e.currentTarget.blur(); video.currentTime = Math.max(0, video.currentTime - 5); showPlayerToast('-5 сек'); });
    $('#pl-fwd').addEventListener('click', (e) => { e.currentTarget.blur(); video.currentTime = Math.min(video.duration || 0, video.currentTime + 5); showPlayerToast('+5 сек'); });
    $('#pl-prev').addEventListener('click', () => stepEpisode(-1));
    $('#pl-next').addEventListener('click', () => stepEpisode(1));
    $('#pl-pip').addEventListener('click', togglePiP);
    $('#pl-fs').addEventListener('click', () => window.kino.fullscreen());

    window.addEventListener('resize', () => {
      updateSubtitleLayout();
      if (pl.activePopoverAnchor) positionPlayerPopover(pl.activePopoverAnchor);
    });

    $('#pl-aspect-btn').addEventListener('click', (e) => {
      const cover = video.classList.toggle('cover');
      e.currentTarget.textContent = cover ? 'Fill' : 'Fit';
      showPlayerToast(cover ? 'Масштаб: Заполнение' : 'Масштаб: Вместить');
      updateSubtitleLayout();
    });

    $('#pl-vol').addEventListener('input', (e) => {
      video.volume = Number(e.target.value);
      video.muted = video.volume === 0;
      $('#pl-mute').textContent = video.muted ? '🔇' : '🔊';
      window.kino.saveSettings({ volume: video.volume, muted: video.muted }).catch(() => {});
    });
    $('#pl-mute').addEventListener('click', () => {
      video.muted = !video.muted;
      $('#pl-mute').textContent = video.muted ? '🔇' : '🔊';
      window.kino.saveSettings({ muted: video.muted }).catch(() => {});
    });

    // Drag-scrubbing seekbar + hover preview
    const wrap = $('#pl-progress-wrap');
    let scrubbing = false;
    const seekToEvent = (e) => {
      const rect = wrap.getBoundingClientRect();
      const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      if (video.duration) video.currentTime = ratio * video.duration;
    };
    wrap.addEventListener('mousedown', (e) => {
      scrubbing = true;
      seekToEvent(e);
    });
    window.addEventListener('mousemove', (e) => {
      if (scrubbing) seekToEvent(e);
    });
    window.addEventListener('mouseup', () => {
      scrubbing = false;
    });
    wrap.addEventListener('mousemove', (e) => {
      const rect = wrap.getBoundingClientRect();
      const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      const ht = $('#pl-hover-time');
      if (video.duration) {
        ht.textContent = fmtTime(ratio * video.duration);
        ht.style.left = `${ratio * 100}%`;
        ht.classList.remove('hidden');
      }
    });
    wrap.addEventListener('mouseleave', () => $('#pl-hover-time').classList.add('hidden'));

    // Popovers
    $('#pl-quality-btn').addEventListener('click', (e) => {
      openPlayerPopover('Качество видео', pl.files.map((f, i) => `
        <button class="pl-pop-item ${f.quality === pl.currentQuality ? 'active' : ''}" data-q-idx="${i}">
          <span>${esc(f.quality)}</span><span>${f.quality === pl.currentQuality ? '✓' : ''}</span>
        </button>
      `).join(''), (pop) => {
        $$('[data-q-idx]', pop).forEach((b) => b.addEventListener('click', () => {
          const cur = video.currentTime || 0;
          const picked = pl.files[Number(b.dataset.qIdx)];
          window.kino.saveSettings({ quality: picked.quality }).then((s) => { state.settings = { ...state.settings, ...s }; }).catch(() => {});
          loadStreamFile(picked, cur);
          pop.classList.add('hidden');
        }));
      }, e.currentTarget);
    });

    $('#pl-speed-btn').addEventListener('click', (e) => {
      const speeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
      openPlayerPopover('Скорость воспроизведения', speeds.map((sp) => `
        <button class="pl-pop-item ${video.playbackRate === sp ? 'active' : ''}" data-sp="${sp}">
          <span>${sp}x</span><span>${video.playbackRate === sp ? '✓' : ''}</span>
        </button>
      `).join(''), (pop) => {
        $$('[data-sp]', pop).forEach((b) => b.addEventListener('click', () => {
          const sp = Number(b.dataset.sp);
          video.playbackRate = sp;
          $('#pl-speed-btn').textContent = `${sp}x`;
          window.kino.saveSettings({ playbackRate: sp }).then((s) => { state.settings = { ...state.settings, ...s }; }).catch(() => {});
          pop.classList.add('hidden');
        }));
      }, e.currentTarget);
    });

    $('#pl-audio-btn').addEventListener('click', (e) => {
      const info = getPlayerAudioTracks();
      const tracks = info.tracks;
      const html = tracks.length
        ? tracks.map((t, i) => `<button class="pl-pop-item ${i === info.activeIdx ? 'active' : ''}" data-a-idx="${i}"><span>${esc(t.name || shortLang(t.lang, t.name))}</span><span>${i === info.activeIdx ? '✓' : ''}</span></button>`).join('')
        : '<div class="muted" style="padding:8px;">Доступна только основная дорожка</div>';
      openPlayerPopover('Аудиодорожка', html, (pop) => {
        $$('[data-a-idx]', pop).forEach((b) => b.addEventListener('click', () => {
          const idx = Number(b.dataset.aIdx);
          selectPlayerAudioTrack(idx, true);
          pop.classList.add('hidden');
          pl.activePopoverAnchor = null;
          ov.focus({ preventScroll: true });
        }));
      }, e.currentTarget);
    });

    $('#pl-sub-btn').addEventListener('click', (e) => {
      const subs = getSubtitleOptions();
      const html = `<button class="pl-pop-item ${!pl.activeSubKey ? 'active' : ''}" data-s-key=""><span>Выключены</span><span>${!pl.activeSubKey ? '✓' : ''}</span></button>`
        + (subs.length
          ? subs.map((s) => `<button class="pl-pop-item ${s.key === pl.activeSubKey ? 'active' : ''}" data-s-key="${esc(s.key)}"><span>${esc(s.label)}</span><span>${s.key === pl.activeSubKey ? '✓' : ''}</span></button>`).join('')
          : '<div class="muted" style="padding:8px;">Для этого видео субтитры не найдены</div>');
      openPlayerPopover('Субтитры', html, (pop) => {
        $$('[data-s-key]', pop).forEach((b) => b.addEventListener('click', () => {
          const key = b.dataset.sKey;
          const opt = key ? subs.find((x) => x.key === key) : null;
          selectSubtitle(opt || null);
          pop.classList.add('hidden');
          pl.activePopoverAnchor = null;
          ov.focus({ preventScroll: true });
        }));
      }, e.currentTarget);
    });

    $('#pl-episodes-btn').addEventListener('click', (e) => {
      const seasons = pl.item?.seasons || [];
      if (!seasons.length) return;
      const anchor = e.currentTarget;
      const initialIdx = Math.max(0, seasons.findIndex((x) => Number(x.number) === Number(pl.seasonNum)));
      pl.episodesSeasonIdx = initialIdx;

      const buildEpisodesPopover = (sIdx, reopen = false) => {
        const s = seasons[sIdx] || seasons[0];
        if (!s) return;
        const seasonTabs = seasons.length > 1
          ? `<div class="pl-season-pills">${seasons.map((se, i) => `<button class="pl-season-pill ${i === sIdx ? 'active' : ''}" data-pl-sidx="${i}">С${se.number}</button>`).join('')}</div>`
          : '';
        const listHtml = (s.episodes || []).map((ep) => {
          const cur = Number(s.number) === Number(pl.seasonNum) && Number(ep.number) === Number(pl.episode?.number);
          const w = isEpWatched(ep);
          return `
            <button class="pl-pop-item ${cur ? 'active' : ''}" data-pl-ep="${ep.number}">
              <span>${ep.number}. ${esc(ep.title || `Серия ${ep.number}`)}</span>
              <span>${cur ? '▶' : (w ? '✓' : '')}</span>
            </button>
          `;
        }).join('');

        const pop = $('#pl-popover');
        const bindInside = (pEl) => {
          $$('[data-pl-sidx]', pEl).forEach((sb) => sb.addEventListener('click', (ev) => {
            ev.stopPropagation();
            pl.episodesSeasonIdx = Number(sb.dataset.plSidx);
            buildEpisodesPopover(pl.episodesSeasonIdx, true);
          }));
          $$('[data-pl-ep]', pEl).forEach((b) => {
            const epNum = Number(b.dataset.plEp);
            const ep = s.episodes.find((x) => Number(x.number) === epNum);
            if (!ep) return;
            b.addEventListener('click', () => {
              sendProgress();
              openPlayer(pl.item, s.number, ep);
              pEl.classList.add('hidden');
            });
            b.addEventListener('contextmenu', (e2) => {
              e2.preventDefault();
              e2.stopPropagation();
              const watched = isEpWatched(ep);
              showContextMenu(e2.clientX, e2.clientY, [
                {
                  icon: watched ? '✕' : '✓',
                  label: watched ? 'Снять отметку «Просмотрено»' : 'Отметить просмотренной',
                  action: async () => {
                    const next = await toggleSingleEpisodeWatched(pl.item, s.number, ep);
                    showPlayerToast(next ? `Серия ${ep.number} просмотрена` : `Отметка с серии ${ep.number} снята`);
                    buildEpisodesPopover(sIdx, true);
                  },
                },
              ], `Серия ${ep.number}`);
            });
          });
        };

        if (reopen) {
          pop.innerHTML = `<div class="pl-pop-title">Сезон ${esc(s.number)} — серии</div>${seasonTabs}${listHtml}`;
          positionPlayerPopover(anchor);
          bindInside(pop);
        } else {
          openPlayerPopover(`Сезон ${s.number} — серии`, seasonTabs + listHtml, bindInside, anchor);
        }
      };

      buildEpisodesPopover(initialIdx, false);
    });

    // Blur any button/slider clicked inside player so arrows & Space keep controlling playback cleanly
    ov.addEventListener('click', (e) => {
      const btn = e.target.closest('button');
      if (btn) btn.blur();
    });

    const handlePlayerKeydown = (e) => {
      if (ov.classList.contains('hidden')) return;
      if (e.target && e.target.closest('input:not([type="range"]), textarea, select')) return;

      bumpPlayerIdle();
      const k = e.key.toLowerCase();
      if (e.code === 'Space' || k === 'k' || k === 'л') {
        e.preventDefault();
        if (document.activeElement && document.activeElement.tagName === 'BUTTON') {
          document.activeElement.blur();
        }
        togglePlay();
      } else if (e.code === 'ArrowLeft') {
        e.preventDefault();
        const sec = e.shiftKey ? 30 : 5;
        video.currentTime = Math.max(0, video.currentTime - sec);
        showPlayerToast(`-${sec} сек`);
      } else if (e.code === 'ArrowRight') {
        e.preventDefault();
        const sec = e.shiftKey ? 30 : 5;
        video.currentTime = Math.min(video.duration || 0, video.currentTime + sec);
        showPlayerToast(`+${sec} сек`);
      } else if (k === 'j' || k === 'о') {
        e.preventDefault();
        video.currentTime = Math.max(0, video.currentTime - 10);
        showPlayerToast('-10 сек');
      } else if (k === 'l' || k === 'д') {
        e.preventDefault();
        video.currentTime = Math.min(video.duration || 0, video.currentTime + 10);
        showPlayerToast('+10 сек');
      } else if (e.code === 'ArrowUp') {
        e.preventDefault();
        video.volume = Math.min(1, Number((video.volume + 0.05).toFixed(2)));
        video.muted = false;
        $('#pl-vol').value = video.volume;
        $('#pl-mute').textContent = '🔊';
        window.kino.saveSettings({ volume: video.volume, muted: false }).catch(() => {});
        showPlayerToast(`${Math.round(video.volume * 100)}%`);
      } else if (e.code === 'ArrowDown') {
        e.preventDefault();
        video.volume = Math.max(0, Number((video.volume - 0.05).toFixed(2)));
        video.muted = video.volume === 0;
        $('#pl-vol').value = video.volume;
        $('#pl-mute').textContent = video.muted ? '🔇' : '🔊';
        window.kino.saveSettings({ volume: video.volume, muted: video.muted }).catch(() => {});
        showPlayerToast(`${Math.round(video.volume * 100)}%`);
      } else if (k === 'f' || k === 'а') {
        window.kino.fullscreen();
      } else if (k === 'm' || k === 'ь') {
        $('#pl-mute').click();
      } else if (k === 'p' || k === 'з') {
        togglePiP();
      } else if (k === 'c' || k === 'с') {
        const subs = getSubtitleOptions();
        if (!subs.length) showPlayerToast('Субтитры отсутствуют');
        else {
          const curIdx = subs.findIndex((s) => s.key === pl.activeSubKey);
          const next = curIdx + 1 >= subs.length ? null : subs[curIdx + 1];
          selectSubtitle(next);
        }
      } else if (k === 'a' || k === 'ф') {
        const info = getPlayerAudioTracks();
        if (info.tracks.length > 1) {
          const next = (info.activeIdx + 1) % info.tracks.length;
          const tr = selectPlayerAudioTrack(next, true);
          showPlayerToast(`Озвучка: ${tr?.name || shortLang(tr?.lang, tr?.name)}`);
        }
      } else if (k === 'n' || k === 'т') {
        stepEpisode(1);
      } else if (e.key === '[' || e.key === ']') {
        const speeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
        const idx = speeds.indexOf(video.playbackRate);
        const curIdx = idx >= 0 ? idx : 2;
        const nextIdx = Math.max(0, Math.min(speeds.length - 1, curIdx + (e.key === ']' ? 1 : -1)));
        video.playbackRate = speeds[nextIdx];
        $('#pl-speed-btn').textContent = `${speeds[nextIdx]}x`;
        window.kino.saveSettings({ playbackRate: speeds[nextIdx] }).catch(() => {});
        showPlayerToast(`Скорость ${speeds[nextIdx]}x`);
      } else if (/^[0-9]$/.test(e.key) && isFinite(video.duration)) {
        video.currentTime = video.duration * (Number(e.key) * 0.1);
        showPlayerToast(`${Number(e.key) * 10}%`);
      } else if (e.key === 'Escape') {
        e.preventDefault();
        if (!$('#context-menu').classList.contains('hidden')) closeContextMenu();
        else if (!$('#pl-popover').classList.contains('hidden')) {
          $('#pl-popover').classList.add('hidden');
          pl.activePopoverAnchor = null;
        } else {
          window.kino.shrinkOrExitFullscreen().then(() => setTimeout(updateSubtitleLayout, 60)).catch(() => {});
        }
      }
    };
    document.addEventListener('keydown', handlePlayerKeydown);
  }

  // ---- Init ----
  async function loadUserProfile() {
    try {
      const res = await window.kino.user();
      const u = res?.user || res;
      state.user = u;
      $('#profile-name').textContent = u?.username || 'kino.watch';
      $('#profile-avatar').textContent = (u?.username || 'K')[0].toUpperCase();
      if (u?.subscription?.end_time) {
        $('#profile-sub').textContent = `Подписка до ${new Date(u.subscription.end_time * 1000).toLocaleDateString('ru-RU')}`;
      }
    } catch (_) {
    }
  }

  async function init() {
    document.body.dataset.platform = window.kino.platform || 'win32';
    const authTitle = $('#auth-title');
    if (authTitle) {
      authTitle.textContent = window.kino.platform === 'darwin' ? 'KinoWatch для macOS' : 'KinoWatch для Windows';
    }
    state.settings = await window.kino.getSettings();
    applyTheme();

    window.kino.windowState().then((st) => {
      document.body.classList.toggle('is-fullscreen', Boolean(st?.fullscreen));
    }).catch(() => {});
    window.kino.onSystemThemeChanged((isDark) => {
      state.settings.systemDark = isDark;
      applyTheme();
    });
    window.kino.onNavCommand((dir) => {
      if (!$('#player-overlay').classList.contains('hidden')) return;
      if (dir === 'back') goBack();
      else if (dir === 'forward') goForward();
    });
    window.kino.onWindowStateChanged((st) => {
      document.body.classList.toggle('is-fullscreen', Boolean(st?.fullscreen));
      if (!$('#player-overlay').classList.contains('hidden')) {
        bumpPlayerIdle();
      }
      setTimeout(() => {
        updateSubtitleLayout();
        if (pl.activePopoverAnchor) positionPlayerPopover(pl.activePopoverAnchor);
      }, 60);
    });
    window.kino.downloadsList().then(updateDownloadsBadge).catch(() => {});
    window.kino.onDownloadsUpdated((list) => {
      updateDownloadsBadge(list);
      if (state.route === 'downloads') paintDownloadsList(list);
    });

    // Global context menu & modal dismissal
    document.addEventListener('click', closeContextMenu);
    window.addEventListener('blur', closeContextMenu);
    $('#viewport')?.addEventListener('scroll', closeContextMenu);
    $('#modal-backdrop')?.addEventListener('click', (e) => {
      if (e.target === e.currentTarget) e.currentTarget.classList.add('hidden');
    });

    // Window controls
    $('#win-min').addEventListener('click', () => window.kino.minimize());
    $('#win-max').addEventListener('click', () => window.kino.maximize());
    $('#win-close').addEventListener('click', () => window.kino.close());

    $('#btn-sidebar-toggle').addEventListener('click', () => $('#sidebar').classList.toggle('collapsed'));
    $('#btn-brand-home').addEventListener('click', () => navigate('home'));
    $('#btn-back').addEventListener('click', goBack);
    $('#btn-forward').addEventListener('click', goForward);
    $('#btn-theme-cycle').addEventListener('click', cycleTheme);
    $('#profile-card').addEventListener('click', () => navigate('settings'));

    $$('.nav-item').forEach((btn) => {
      btn.addEventListener('click', () => navigate(btn.dataset.route));
    });

    // Global Search
    const searchInput = $('#global-search-input');
    if (window.kino.platform === 'darwin') {
      searchInput.placeholder = 'Поиск фильмов, сериалов, актёров… (⌘K)';
    }
    const searchClear = $('#global-search-clear');
    let searchDebounce = null;
    searchInput.addEventListener('input', () => {
      const val = searchInput.value;
      searchClear.classList.toggle('hidden', !val);
      clearTimeout(searchDebounce);
      const trimmed = val.trim();
      if (trimmed.length >= 2) {
        searchDebounce = setTimeout(() => {
          navigate('search', { q: trimmed, saveHistory: false }, state.route !== 'search');
        }, 350);
      } else if (!trimmed && state.route === 'search') {
        navigate('search', { q: '', saveHistory: false }, false);
      }
    });
    searchInput.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        clearTimeout(searchDebounce);
        navigate('search', { q: searchInput.value.trim(), saveHistory: true }, state.route !== 'search');
      }
    });
    searchClear.addEventListener('click', () => {
      clearTimeout(searchDebounce);
      searchInput.value = '';
      searchClear.classList.add('hidden');
      navigate('search', { q: '' }, false);
      searchInput.focus();
    });

    document.addEventListener('keydown', (e) => {
      if ((e.ctrlKey || e.metaKey) && (e.key.toLowerCase() === 'k' || e.key.toLowerCase() === 'л')) {
        e.preventDefault();
        searchInput.focus();
        searchInput.select();
      } else if (e.key === 'Escape') {
        closeContextMenu();
        $('#modal-backdrop')?.classList.add('hidden');
      } else if ($('#player-overlay').classList.contains('hidden')) {
        if (e.altKey && e.code === 'ArrowLeft') { e.preventDefault(); goBack(); }
        else if (e.altKey && e.code === 'ArrowRight') { e.preventDefault(); goForward(); }
        else if (e.key === 'F5' || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'r')) {
          e.preventDefault();
          renderRoute(state.route, state.routeParams);
        }
      }
    });

    // Auth overlay actions
    const openDeviceUrl = () => window.kino.openExternal('https://kino.watch/device');
    $('#auth-open-link').addEventListener('click', openDeviceUrl);
    $('#auth-open-btn').addEventListener('click', openDeviceUrl);
    $('#auth-refresh-btn').addEventListener('click', startDeviceAuth);
    $('#auth-mirror-btn').addEventListener('click', () => {
      const p = $('#auth-mirror-panel');
      p.classList.toggle('hidden');
      if (!p.classList.contains('hidden')) {
        p.innerHTML = `<button class="nav-item ${state.settings.mirror === 'direct' ? 'active' : ''}" data-pick-mirror="direct"><span>Без зеркала (напрямую)</span></button>`
          + (state.settings.mirrors || []).map((m) => `
          <button class="nav-item ${m === state.settings.mirror ? 'active' : ''}" data-pick-mirror="${esc(m)}">
            <span>${esc(m.replace('https://', '').replace('/', ''))}</span>
          </button>
        `).join('');
        $$('[data-pick-mirror]', p).forEach((b) => b.addEventListener('click', async () => {
          state.settings = { ...state.settings, ...(await window.kino.saveSettings({ mirror: b.dataset.pickMirror })) };
          p.classList.add('hidden');
          startDeviceAuth();
        }));
      }
    });

    bindPlayerEvents();

    if (!state.settings.isAuthenticated) {
      await showAuthOverlay();
    } else {
      await loadUserProfile();
      navigate(state.settings.startPage || 'home', {}, false);
    }
  }

  init();
})();
