const fs = require('fs');
const path = require('path');
const os = require('os');

const CLIENT_ID = 'android';
const CLIENT_SECRET = 'rcaqh7wodackn9ll1uggvqkx2iib6umh';

const DIRECT_API = 'https://api.service-kp.com/';

const MIRRORS = [
  'https://api.srvkp.com/',
  'https://api.boramoraboom.ru/',
  'https://api.teleos.club/',
  'https://api.alador.space/',
];

const DEFAULT_CONFIG = {
  accessToken: '',
  refreshToken: '',
  expiresAt: 0,
  mirror: MIRRORS[0],
  themeMode: 'system', // 'system' | 'light' | 'dark'
  accent: '#7CC4FA',
  startPage: 'home',   // 'home' | 'movies'
  quality: '4K',
  autoNext: true,
  volume: 1,
  muted: false,
  playbackRate: 1,
  prefAudioLang: 'RU',
  prefAudioName: '',
  prefSubLang: '',
  prefSubName: '',
  subSize: 'md',
  downloadDir: '',
  downloadFormat: 'mp4',
  recentSearches: [],
  windowBounds: { width: 1360, height: 860 },
};

class KinoApi {
  constructor(userDataDir) {
    this.configPath = path.join(userDataDir, 'config.json');
    this.config = this.loadConfig();
    this.refreshPromise = null;
  }

  loadConfig() {
    try {
      if (fs.existsSync(this.configPath)) {
        const raw = JSON.parse(fs.readFileSync(this.configPath, 'utf8'));
        return { ...DEFAULT_CONFIG, ...raw };
      }
    } catch (_) {
    }
    return { ...DEFAULT_CONFIG };
  }

  saveConfig(patch = {}) {
    this.config = { ...this.config, ...patch };
    try {
      fs.mkdirSync(path.dirname(this.configPath), { recursive: true });
      fs.writeFileSync(this.configPath, JSON.stringify(this.config, null, 2), 'utf8');
    } catch (_) {
    }
    return this.getPublicSettings();
  }

  getPublicSettings() {
    return {
      isAuthenticated: Boolean(this.config.accessToken),
      mirror: this.config.mirror || MIRRORS[0],
      mirrors: MIRRORS,
      themeMode: this.config.themeMode || 'system',
      accent: this.config.accent || '#7CC4FA',
      startPage: this.config.startPage || 'home',
      quality: this.config.quality || '4K',
      autoNext: this.config.autoNext !== false,
      volume: typeof this.config.volume === 'number' ? this.config.volume : 1,
      muted: Boolean(this.config.muted),
      playbackRate: typeof this.config.playbackRate === 'number' ? this.config.playbackRate : 1,
      prefAudioLang: this.config.prefAudioLang ?? 'RU',
      prefAudioName: this.config.prefAudioName ?? '',
      prefSubLang: this.config.prefSubLang ?? '',
      prefSubName: this.config.prefSubName ?? '',
      subSize: this.config.subSize || 'md',
      downloadDir: this.config.downloadDir || '',
      downloadFormat: this.config.downloadFormat === 'hls' ? 'hls' : 'mp4',
      recentSearches: Array.isArray(this.config.recentSearches) ? this.config.recentSearches : [],
    };
  }

  getMirrorOrder() {
    const cur = this.config.mirror;
    if (cur === 'direct') {
      return [DIRECT_API];
    }
    const list = [cur, ...MIRRORS.filter((m) => m !== cur), DIRECT_API].filter(Boolean);
    return Array.from(new Set(list));
  }

  async rawFetch(base, relUrl, options = {}, timeoutMs = 12000) {
    const url = relUrl.startsWith('http') ? relUrl : base.replace(/\/+$/, '') + '/' + relUrl.replace(/^\/+/, '');
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const res = await fetch(url, {
        ...options,
        signal: controller.signal,
        headers: {
          'Accept': 'application/json',
          'User-Agent': 'KinoWatch-Desktop/1.2.7',
          ...(options.headers || {}),
        },
      });
      const text = await res.text();
      let data = null;
      try {
        data = text ? JSON.parse(text) : {};
      } catch (_) {
        data = { raw: text };
      }
      return { ok: res.ok, status: res.status, data };
    } finally {
      clearTimeout(timer);
    }
  }

  async requestUnauth(relUrl, options = {}) {
    const order = this.getMirrorOrder();
    let lastErr = null;
    for (const base of order) {
      try {
        const res = await this.rawFetch(base, relUrl, options, 10000);
        if (res.status < 500 && this.config.mirror !== 'direct' && base !== this.config.mirror) {
          this.saveConfig({ mirror: base });
        }
        return res;
      } catch (err) {
        lastErr = err;
      }
    }
    throw lastErr || new Error('Все зеркала недоступны');
  }

  async refreshToken() {
    if (!this.config.refreshToken) {
      return { ok: false, invalid: true };
    }
    if (this.refreshPromise) {
      return this.refreshPromise;
    }
    this.refreshPromise = (async () => {
      try {
        const qs = new URLSearchParams({
          grant_type: 'refresh_token',
          client_id: CLIENT_ID,
          client_secret: CLIENT_SECRET,
          refresh_token: this.config.refreshToken,
        });
        const res = await this.requestUnauth(`oauth2/device?${qs.toString()}`, { method: 'POST' });
        if (res.ok && res.data && res.data.access_token) {
          this.saveConfig({
            accessToken: res.data.access_token,
            refreshToken: res.data.refresh_token || this.config.refreshToken,
            expiresAt: Date.now() + ((res.data.expires_in || 3600) * 1000),
          });
          return { ok: true, invalid: false };
        }
        const errCode = res.data?.error || '';
        const explicitInvalid =
          res.status === 400
          || res.status === 401
          || errCode === 'invalid_grant'
          || errCode === 'invalid_token'
          || errCode === 'expired_token';
        return { ok: false, invalid: explicitInvalid };
      } catch (_) {
        return { ok: false, invalid: false };
      } finally {
        this.refreshPromise = null;
      }
    })();
    return this.refreshPromise;
  }

  async api(relUrl, { method = 'GET', query = null, form = null, allowRetry = true } = {}) {
    if (!this.config.accessToken) {
      const err = new Error('Требуется авторизация');
      err.code = 'UNAUTH';
      throw err;
    }
    if (this.config.expiresAt && Date.now() > this.config.expiresAt - 60000) {
      await this.refreshToken();
    }

    let finalUrl = relUrl;
    if (query) {
      const params = new URLSearchParams();
      for (const [k, v] of Object.entries(query)) {
        if (v !== undefined && v !== null && v !== '') {
          params.set(k, String(v));
        }
      }
      const qs = params.toString();
      if (qs) {
        finalUrl += (finalUrl.includes('?') ? '&' : '?') + qs;
      }
    }

    const reqOpts = {
      method,
      headers: {
        'Authorization': `Bearer ${this.config.accessToken}`,
      },
    };
    if (form) {
      const body = new URLSearchParams();
      for (const [k, v] of Object.entries(form)) {
        if (v !== undefined && v !== null) {
          body.set(k, String(v));
        }
      }
      reqOpts.headers['Content-Type'] = 'application/x-www-form-urlencoded';
      reqOpts.body = body.toString();
    }

    const order = this.getMirrorOrder();
    let lastErr = null;
    for (const base of order) {
      try {
        const res = await this.rawFetch(base, finalUrl, reqOpts, 14000);
        if (res.status === 401 && allowRetry) {
          const refreshed = await this.refreshToken();
          if (refreshed.ok) {
            return this.api(relUrl, { method, query, form, allowRetry: false });
          }
          if (refreshed.invalid) {
            this.logout();
            const e = new Error('Сессия истекла');
            e.code = 'UNAUTH';
            throw e;
          }
          throw new Error('Не удалось обновить сессию — проверьте сеть');
        }
        if (res.status >= 500) {
          lastErr = new Error(`HTTP ${res.status}`);
          continue;
        }
        if (this.config.mirror !== 'direct' && base !== this.config.mirror) {
          this.saveConfig({ mirror: base });
        }
        if (!res.ok) {
          throw new Error(res.data?.error_description || res.data?.message || `HTTP ${res.status}`);
        }
        return res.data;
      } catch (err) {
        if (err.code === 'UNAUTH') {
          throw err;
        }
        lastErr = err;
      }
    }
    throw lastErr || new Error('Нет ответа от API kino.watch');
  }

  // ---- OAuth2 Device Flow ----

  async requestDeviceCode() {
    const qs = new URLSearchParams({
      grant_type: 'device_code',
      client_id: CLIENT_ID,
      client_secret: CLIENT_SECRET,
    });
    const res = await this.requestUnauth(`oauth2/device?${qs.toString()}`, { method: 'POST' });
    if (!res.ok || !res.data || !res.data.code) {
      throw new Error(res.data?.error_description || 'Не удалось получить код активации');
    }
    return res.data;
  }

  async pollDeviceToken(code) {
    const qs = new URLSearchParams({
      grant_type: 'device_token',
      client_id: CLIENT_ID,
      client_secret: CLIENT_SECRET,
      code,
      username: os.hostname() || 'Windows',
      timestamp: String(Math.floor(Date.now() / 1000)),
    });
    const res = await this.requestUnauth(`oauth2/device?${qs.toString()}`, { method: 'POST' });
    if (res.ok && res.data && res.data.access_token) {
      this.saveConfig({
        accessToken: res.data.access_token,
        refreshToken: res.data.refresh_token || '',
        expiresAt: Date.now() + ((res.data.expires_in || 3600) * 1000),
      });
      this.updateDeviceInfo().catch(() => {});
      return { status: 'authorized' };
    }
    const err = res.data?.error || '';
    if (err === 'authorization_pending' || err === 'slow_down') {
      return { status: 'pending' };
    }
    if (err === 'expired_token') {
      return { status: 'expired' };
    }
    return { status: 'pending', detail: err };
  }

  async updateDeviceInfo() {
    try {
      await this.api('v1/device/info', {
        method: 'POST',
        form: {
          title: os.hostname() || 'Windows PC',
          hardware: `${os.platform()} ${os.arch()}`,
          software: 'KinoWatch 1.2.5',
        },
      });
    } catch (_) {
    }
  }

  logout() {
    this.saveConfig({
      accessToken: '',
      refreshToken: '',
      expiresAt: 0,
    });
  }

  async pingMirrors() {
    const targets = [
      { url: DIRECT_API, label: 'Без зеркала (api.service-kp.com)' },
      ...MIRRORS.map((m) => ({ url: m, label: m.replace('https://', '').replace('/', '') })),
    ];
    const results = [];
    for (const item of targets) {
      const start = Date.now();
      try {
        const res = await this.rawFetch(item.url, 'oauth2/device', { method: 'GET' }, 4500);
        results.push({ url: item.url, label: item.label, ok: res.status > 0 && res.status < 500, ms: Date.now() - start });
      } catch (_) {
        results.push({ url: item.url, label: item.label, ok: false, ms: -1 });
      }
    }
    return results;
  }

  // ---- KinoPub Endpoints ----

  async getUser() {
    return this.api('v1/user');
  }

  async getHomeData() {
    const settled = await Promise.allSettled([
      this.api('v1/watching/serials', { query: { subscribed: 1 } }),
      this.api('v1/watching/serials', { query: { subscribed: 0 } }),
      this.api('v1/watching/movies'),
      this.api('v1/history', { query: { perpage: 30, page: 1 } }),
      this.api('v1/items/hot', { query: { perpage: 12 } }),
      this.api('v1/items/fresh', { query: { type: 'movie', perpage: 20 } }),
      this.api('v1/items/popular', { query: { type: 'movie', perpage: 20 } }),
      this.api('v1/items/fresh', { query: { type: 'serial', perpage: 20 } }),
      this.api('v1/items', { query: { quality: '4k', sort: 'updated-', perpage: 20 } }),
    ]);

    const val = (i) => (settled[i].status === 'fulfilled' ? settled[i].value : null);
    const coreIndices = [3, 4, 5, 6, 7, 8];
    if (coreIndices.every((i) => settled[i].status === 'rejected')) {
      const firstErr = coreIndices.map((i) => settled[i].reason).find(Boolean);
      throw firstErr || new Error('Не удалось загрузить данные с kino.watch. Проверьте интернет или смените зеркало.');
    }
    const sub1 = (val(0)?.items || []).map((x) => ({ ...x, subscribed: true }));
    const sub0 = (val(1)?.items || []).map((x) => ({ ...x, subscribed: false }));
    const watchingSerialMap = new Map();
    for (const s of [...sub1, ...sub0]) {
      if (s?.id && !watchingSerialMap.has(s.id)) watchingSerialMap.set(s.id, s);
    }
    const watchingSerials = Array.from(watchingSerialMap.values());
    const watchingMovies = val(2)?.items || [];
    const historyRows = val(3)?.history || val(3)?.items || [];
    const hot = val(4)?.items || [];
    const freshMovies = val(5)?.items || [];
    const popularMovies = val(6)?.items || [];
    const freshSerials = val(7)?.items || [];
    const items4k = val(8)?.items || [];

    // Build Continue Watching matching kpapp.link & mobile HomeData semantics
    const continueMap = new Map();

    for (const h of historyRows) {
      const it = h?.item;
      if (!it || !it.id) continue;
      if (continueMap.has(it.id)) continue;
      const media = h.media || {};
      const duration = Number(media.duration || 0);
      const time = Number(h.time || media.watching?.time || 0);
      const isSerial = Boolean(media.snumber || it.type === 'serial' || it.type === 'docuserial' || it.type === 'tvshow');
      const sNum = Number(media.snumber || 1);
      const eNum = Number(media.number || 1);
      const badge = isSerial ? `S${sNum}E${eNum}` : '';
      let progress = 0;
      let subtitle = '';
      if (duration > 0 && time > 0) {
        progress = Math.max(0.03, Math.min(0.98, time / duration));
        const remMin = Math.max(1, Math.round((duration - time) / 60));
        subtitle = badge ? `${badge} · осталось ${remMin} мин` : `Осталось ${remMin} мин`;
      } else if (badge) {
        subtitle = media.title ? `${badge} · ${media.title}` : badge;
      }
      continueMap.set(it.id, {
        ...it,
        _fromHistory: true,
        _continue: {
          badge,
          subtitle,
          progress,
          time,
          season: isSerial ? sNum : null,
          episode: eNum,
          mediaId: media.id,
          thumb: media.thumbnail || it.posters?.wide || it.posters?.big || it.posters?.medium,
          lastSeen: h.last_seen || 0,
        },
      });
    }

    for (const wm of watchingMovies) {
      if (!wm || !wm.id || continueMap.has(wm.id)) continue;
      continueMap.set(wm.id, {
        ...wm,
        _continue: {
          badge: '',
          subtitle: 'Недосмотренный фильм',
          progress: 0.2,
          time: 0,
          thumb: wm.posters?.wide || wm.posters?.big || wm.posters?.medium,
          lastSeen: 0,
        },
      });
    }

    for (const ws of watchingSerials) {
      if (!ws || !ws.id) continue;
      if (continueMap.has(ws.id)) {
        const existing = continueMap.get(ws.id);
        existing.subscribed = Boolean(ws.subscribed);
        continue;
      }
      const total = Number(ws.total || 0);
      const watched = Number(ws.watched || 0);
      const progress = total > 0 ? Math.max(0.04, Math.min(0.96, watched / total)) : 0;
      const rem = Math.max(0, Number(ws.new || 0));
      continueMap.set(ws.id, {
        ...ws,
        _continue: {
          badge: rem > 0 ? `+${rem} сер.` : '',
          subtitle: rem > 0 ? `Новых серий: ${rem}` : `Просмотрено ${watched} из ${total}`,
          progress,
          time: 0,
          thumb: ws.posters?.wide || ws.posters?.big || ws.posters?.medium,
          lastSeen: 0,
        },
      });
    }

    return {
      continueWatching: Array.from(continueMap.values()).slice(0, 24),
      watchingCount: watchingSerials.reduce((acc, s) => acc + (Number(s.new) > 0 ? 1 : 0), 0),
      trending: hot,
      shelves: [
        { id: 'fresh-movies', title: 'Новые фильмы', items: freshMovies, action: { nav: 'movies', shortcut: 'fresh' } },
        { id: 'popular-movies', title: 'Популярные фильмы', items: popularMovies, action: { nav: 'movies', shortcut: 'popular' } },
        { id: 'fresh-serials', title: 'Новые сериалы', items: freshSerials, action: { nav: 'serials', shortcut: 'fresh' } },
        { id: '4k', title: 'В качестве 4K', items: items4k, action: { nav: '4k', quality: '4k' } },
      ].filter((s) => s.items.length > 0),
    };
  }

  async getCatalog({ type, shortcut, page = 1, sort = 'updated-', genre, country, year, quality, perpage = 30 }) {
    const endpoint = shortcut ? `v1/items/${shortcut}` : 'v1/items';
    return this.api(endpoint, {
      query: { type, page, sort, genre, country, year, quality, perpage },
    });
  }

  async getCollections(page = 1) {
    return this.api('v1/collections', { query: { sort: 'watchers-', page } });
  }

  async getCollectionView(id) {
    return this.api('v1/collections/view', { query: { id } });
  }

  async getWatching(type = 'serials') {
    if (type === 'serials') {
      const [r1, r0] = await Promise.allSettled([
        this.api('v1/watching/serials', { query: { subscribed: 1 } }),
        this.api('v1/watching/serials', { query: { subscribed: 0 } }),
      ]);
      const list1 = r1.status === 'fulfilled' ? (r1.value?.items || []).map((x) => ({ ...x, subscribed: true })) : [];
      const list0 = r0.status === 'fulfilled' ? (r0.value?.items || []).map((x) => ({ ...x, subscribed: false })) : [];
      const map = new Map();
      for (const it of [...list1, ...list0]) {
        if (it?.id && !map.has(it.id)) map.set(it.id, it);
      }
      return { items: Array.from(map.values()) };
    }
    return this.api(`v1/watching/${type}`);
  }

  async getBookmarks() {
    return this.api('v1/bookmarks');
  }

  async getBookmarkItems(folderId, page = 1) {
    return this.api(`v1/bookmarks/${folderId}`, { query: { page } });
  }

  async addBookmark(item, folder) {
    return this.api('v1/bookmarks/add', { method: 'POST', form: { item, folder } });
  }

  async removeBookmark(item, folder) {
    return this.api('v1/bookmarks/remove-item', { method: 'POST', form: { item, folder } });
  }

  async createBookmarkFolder(title) {
    return this.api('v1/bookmarks/create', { method: 'POST', form: { title } });
  }

  async removeBookmarkFolder(folder) {
    return this.api('v1/bookmarks/remove-folder', { method: 'POST', form: { folder } });
  }

  async getHistory(page = 1) {
    const res = await this.api('v1/history', { query: { perpage: 30, page } });
    const rows = res?.history || res?.items || [];
    return { ...res, history: rows, items: rows };
  }

  async clearItemHistory(id) {
    return this.api('v1/history/clear-for-item', { method: 'POST', query: { id } });
  }

  async clearMediaHistory(id) {
    return this.api('v1/history/clear-for-media', { method: 'POST', query: { id } });
  }

  async search(q, page = 1, saveHistory = true) {
    const queryStr = String(q || '').trim();
    if (queryStr && saveHistory) {
      const prev = Array.isArray(this.config.recentSearches) ? this.config.recentSearches : [];
      const updated = [queryStr, ...prev.filter((x) => x !== queryStr)].slice(0, 12);
      this.saveConfig({ recentSearches: updated });
    }
    return this.api('v1/items/search', { query: { q: queryStr, perpage: 36, page } });
  }

  removeSearchHistory(term) {
    const prev = Array.isArray(this.config.recentSearches) ? this.config.recentSearches : [];
    return this.saveConfig({ recentSearches: prev.filter((x) => x !== term) });
  }

  clearSearchHistory() {
    return this.saveConfig({ recentSearches: [] });
  }

  async getItem(id) {
    return this.api(`v1/items/${id}`);
  }

  async getSimilar(id) {
    return this.api('v1/items/similar', { query: { id } });
  }

  async getTrailer(id) {
    return this.api('v1/items/trailer', { query: { id } });
  }

  async getComments(id) {
    return this.api('v1/items/comments', { query: { id } });
  }

  async getGenres() {
    return this.api('v1/genres');
  }

  async getCountries() {
    return this.api('v1/countries');
  }

  async markTime({ id, video, time, season }) {
    const query = { id, video, time: Math.max(0, Math.floor(time)) };
    if (season !== undefined && season !== null) {
      query.season = season;
    }
    return this.api('v1/watching/marktime', { method: 'GET', query });
  }

  async toggleWatched({ id, video, season, status }) {
    const query = { id };
    if (season !== undefined && season !== null) query.season = season;
    if (video !== undefined && video !== null) query.video = video;
    if (status !== undefined && status !== null) query.status = status;
    return this.api('v1/watching/toggle', { method: 'GET', query });
  }

  async toggleWatchlist(id) {
    return this.api('v1/watching/togglewatchlist', { method: 'GET', query: { id } });
  }

  async fetchSubtitleVtt(url) {
    const res = await fetch(url, { headers: { 'User-Agent': 'KinoWatch-Desktop/1.2.5' } });
    if (!res.ok) {
      throw new Error(`HTTP ${res.status}`);
    }
    const ab = await res.arrayBuffer();
    let text;
    try {
      text = new TextDecoder('utf-8', { fatal: true }).decode(ab);
    } catch (_) {
      text = new TextDecoder('windows-1251').decode(ab);
    }
    text = text.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
    if (!text.trimStart().startsWith('WEBVTT')) {
      text = text
        .replace(/(\d{1,2}:\d{2}:\d{2}),(\d{3})/g, '$1.$2')
        .replace(/(\d{1,2}:\d{2}),(\d{3})/g, '00:$1.$2');
      text = 'WEBVTT\n\n' + text;
    }
    return text;
  }
}

module.exports = { KinoApi, MIRRORS };
