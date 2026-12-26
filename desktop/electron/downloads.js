const fs = require('fs');
const path = require('path');
const http = require('http');
const https = require('https');
const { spawn, execFileSync } = require('child_process');

let cachedFfmpegPath = undefined;

function findFfmpeg() {
  if (cachedFfmpegPath !== undefined) return cachedFfmpegPath;
  const binName = process.platform === 'win32' ? 'ffmpeg.exe' : 'ffmpeg';
  const devName = process.platform === 'win32' ? 'ffmpeg-win32-x64.exe' : 'ffmpeg-darwin-arm64';
  const bundledCandidates = [
    process.resourcesPath ? path.join(process.resourcesPath, 'bin', binName) : null,
    path.join(__dirname, '..', 'build-cache', devName),
  ].filter(Boolean);
  const systemCandidates = process.platform === 'darwin'
    ? ['/opt/homebrew/bin/ffmpeg', '/usr/local/bin/ffmpeg', '/opt/local/bin/ffmpeg', 'ffmpeg']
    : (process.platform === 'win32'
      ? ['ffmpeg', 'C:\\ffmpeg\\bin\\ffmpeg.exe']
      : ['ffmpeg']);
  const candidates = [...bundledCandidates, ...systemCandidates];
  for (const cand of candidates) {
    try {
      execFileSync(cand, ['-version'], { stdio: 'ignore', timeout: 2500, windowsHide: true });
      cachedFfmpegPath = cand;
      return cand;
    } catch (_) {
    }
  }
  cachedFfmpegPath = null;
  return null;
}

const HLS_CONCURRENCY = 3;         // 3 parallel keep-alive IPv4 workers (fast & avoids CDN 429)
const CONNECT_TIMEOUT_MS = 12000;  // Hard wall-clock timeout for DNS/TCP/TLS/headers
const STALL_TIMEOUT_MS = 18000;    // Per-segment / stream data inactivity timeout
const MAX_SEG_RETRIES = 10;
const MAX_GLOBAL_FAILURES = 30;
const MAX_URL_REFRESHES = 5;

function sanitizeName(name) {
  return String(name || 'Video')
    .replace(/[<>:"/\\|?*\x00-\x1F]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 90) || 'Video';
}

function pad2(n) {
  return String(Number(n || 0)).padStart(2, '0');
}

function pad5(n) {
  return String(Number(n || 0)).padStart(5, '0');
}

function convertToVtt(text) {
  let out = String(text || '').replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  if (!out.trimStart().startsWith('WEBVTT')) {
    out = out
      .replace(/(\d{1,2}:\d{2}:\d{2}),(\d{3})/g, '$1.$2')
      .replace(/(\d{1,2}:\d{2}),(\d{3})/g, '00:$1.$2');
    out = 'WEBVTT\n\n' + out;
  }
  return out;
}

function parseAttrs(str) {
  const attrs = {};
  const re = /([A-Z0-9-]+)=("([^"]*)"|([^,]*))/gi;
  let m;
  while ((m = re.exec(str)) !== null) {
    attrs[m[1].toUpperCase()] = m[3] !== undefined ? m[3] : m[4];
  }
  return attrs;
}

function targetHeightFromQuality(quality) {
  const q = String(quality || '').toLowerCase();
  if (q.includes('4k') || q.includes('2160')) return 2160;
  if (q.includes('1080')) return 1080;
  if (q.includes('720')) return 720;
  if (q.includes('480')) return 480;
  if (q.includes('360')) return 360;
  return 1080;
}

function parseMasterPlaylist(text, baseUrl) {
  const lines = String(text || '').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  const audios = [];
  const variants = [];

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (line.startsWith('#EXT-X-MEDIA:')) {
      const attrs = parseAttrs(line.slice('#EXT-X-MEDIA:'.length));
      if (attrs.TYPE === 'AUDIO' && attrs.URI) {
        audios.push({
          groupId: attrs['GROUP-ID'] || '',
          name: attrs.NAME || attrs.LANGUAGE || `Audio ${audios.length + 1}`,
          lang: attrs.LANGUAGE || '',
          isDefault: attrs.DEFAULT === 'YES',
          uri: new URL(attrs.URI, baseUrl).toString(),
          rawLine: line,
        });
      }
    } else if (line.startsWith('#EXT-X-STREAM-INF:')) {
      const attrs = parseAttrs(line.slice('#EXT-X-STREAM-INF:'.length));
      let nextUri = '';
      for (let j = i + 1; j < lines.length; j++) {
        if (!lines[j].startsWith('#')) {
          nextUri = lines[j];
          i = j;
          break;
        }
      }
      if (nextUri) {
        let height = 0;
        if (attrs.RESOLUTION) {
          const parts = attrs.RESOLUTION.split('x');
          height = Number(parts[1] || parts[0] || 0);
        }
        variants.push({
          bandwidth: Number(attrs.BANDWIDTH || 0),
          height,
          audioGroup: attrs.AUDIO || '',
          uri: new URL(nextUri, baseUrl).toString(),
          rawInf: line,
        });
      }
    }
  }
  return { variants, audios, isMediaPlaylist: variants.length === 0 && lines.some((l) => l.startsWith('#EXTINF:')) };
}

function parseMediaPlaylist(text, baseUrl) {
  const rawLines = String(text || '').split(/\r?\n/);
  const segments = [];
  let mapUri = null;
  let segIndex = 0;

  const templateLines = [];
  for (let i = 0; i < rawLines.length; i++) {
    const trimmed = rawLines[i].trim();
    if (!trimmed) continue;
    if (trimmed.startsWith('#EXT-X-MAP:')) {
      const attrs = parseAttrs(trimmed.slice('#EXT-X-MAP:'.length));
      if (attrs.URI) {
        mapUri = new URL(attrs.URI, baseUrl).toString();
        templateLines.push({ type: 'map', raw: trimmed });
        continue;
      }
    }
    if (trimmed.startsWith('#')) {
      templateLines.push({ type: 'tag', raw: trimmed });
      continue;
    }
    const segUrl = new URL(trimmed, baseUrl).toString();
    const ext = (() => {
      try {
        const p = new URL(segUrl).pathname;
        const m = p.match(/\.([a-z0-9]{2,5})$/i);
        return m ? `.${m[1].toLowerCase()}` : '.ts';
      } catch (_) {
        return '.ts';
      }
    })();
    segments.push({ idx: segIndex, url: segUrl, ext });
    templateLines.push({ type: 'seg', idx: segIndex });
    segIndex++;
  }
  return { segments, mapUri, templateLines };
}

function closeWriteStream(ws) {
  return new Promise((resolve) => {
    if (!ws || ws.destroyed || ws.closed) return resolve();
    let doneFlag = false;
    const finish = () => {
      if (doneFlag) return;
      doneFlag = true;
      clearTimeout(guard);
      resolve();
    };
    const guard = setTimeout(finish, 1500);
    ws.once('close', finish);
    try { ws.destroy(); } catch (_) { finish(); }
  });
}

function parseContentRange(headerVal) {
  if (!headerVal) return null;
  const m = String(headerVal).match(/^bytes\s+(\d+)-(\d+)\/(\d+|\*)/i);
  if (!m) return null;
  return {
    start: Number(m[1]),
    end: Number(m[2]),
    total: m[3] === '*' ? null : Number(m[3]),
  };
}

class DownloadManager {
  constructor(userDataDir, defaultDir, onChange, refreshUrl = null, opts = {}) {
    this.metaPath = path.join(userDataDir, 'downloads.json');
    this.downloadDir = defaultDir;
    this.onChange = typeof onChange === 'function' ? onChange : () => {};
    this.refreshUrl = typeof refreshUrl === 'function' ? refreshUrl : null;
    this.hlsConcurrency = opts.hlsConcurrency || HLS_CONCURRENCY;
    this.connectTimeoutMs = opts.connectTimeoutMs || CONNECT_TIMEOUT_MS;
    this.stallTimeoutMs = opts.stallTimeoutMs || STALL_TIMEOUT_MS;
    this.activeControllers = new Map();
    this.items = this.loadMeta();
  }

  getDownloadDir() {
    return this.downloadDir;
  }

  setDownloadDir(dir) {
    if (dir && typeof dir === 'string') {
      this.downloadDir = dir;
    }
    return this.downloadDir;
  }

  getById(id) {
    return this.items.find((x) => x.id === id) || null;
  }

  loadMeta() {
    try {
      if (fs.existsSync(this.metaPath)) {
        const parsed = JSON.parse(fs.readFileSync(this.metaPath, 'utf8'));
        if (Array.isArray(parsed)) {
          return parsed.map((d) => ({
            ...d,
            speedBps: 0,
            retryNote: '',
            status: d.status === 'downloading' ? 'paused' : d.status,
          }));
        }
      }
    } catch (_) {
    }
    return [];
  }

  saveMeta() {
    try {
      fs.mkdirSync(path.dirname(this.metaPath), { recursive: true });
      fs.writeFileSync(this.metaPath, JSON.stringify(this.items, null, 2), 'utf8');
    } catch (_) {
    }
  }

  list() {
    return this.items
      .slice()
      .sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
  }

  emit() {
    this.saveMeta();
    this.onChange(this.list());
  }

  buildTargetLocations({ title, year, season, episode, quality, isHls }) {
    const cleanTitle = sanitizeName(String(title || '').split(' / ')[0]);
    const cleanQ = sanitizeName(quality || 'HD');
    if (isHls) {
      if (season && episode) {
        const dirPath = path.join(
          this.downloadDir,
          cleanTitle,
          `Season ${Number(season)}`,
          `${cleanTitle} S${pad2(season)}E${pad2(episode)} [${cleanQ}]`
        );
        return { dirPath, filePath: path.join(dirPath, 'master.m3u8') };
      }
      const yearTag = year ? ` (${year})` : '';
      const dirPath = path.join(this.downloadDir, `${cleanTitle}${yearTag} [${cleanQ}]`);
      return { dirPath, filePath: path.join(dirPath, 'master.m3u8') };
    }
    if (season && episode) {
      const dir = path.join(this.downloadDir, cleanTitle, `Season ${Number(season)}`);
      const file = `${cleanTitle} S${pad2(season)}E${pad2(episode)} [${cleanQ}].mp4`;
      return { dirPath: '', filePath: path.join(dir, file) };
    }
    const yearTag = year ? ` (${year})` : '';
    const file = `${cleanTitle}${yearTag} [${cleanQ}].mp4`;
    return { dirPath: '', filePath: path.join(this.downloadDir, file) };
  }

  createController() {
    const httpAgent = new http.Agent({ keepAlive: true, maxSockets: 6 });
    const httpsAgent = new https.Agent({ keepAlive: true, maxSockets: 6 });
    return {
      aborted: false,
      httpAgent,
      httpsAgent,
      activeReqs: new Set(),
      activeResponses: new Set(),
      activeTimers: new Set(),
      activeChildren: new Set(),
      retryResolvers: new Set(),
      cleanupAgents() {
        try { httpAgent.destroy(); } catch (_) {}
        try { httpsAgent.destroy(); } catch (_) {}
      },
      abort() {
        if (this.aborted) return;
        this.aborted = true;
        for (const t of this.activeTimers) clearTimeout(t);
        this.activeTimers.clear();
        for (const child of this.activeChildren) {
          try { child.kill('SIGTERM'); } catch (_) {}
        }
        this.activeChildren.clear();
        for (const resolve of this.retryResolvers) {
          try { resolve(); } catch (_) {}
        }
        this.retryResolvers.clear();
        for (const res of this.activeResponses) {
          try { res.destroy(); } catch (_) {}
        }
        this.activeResponses.clear();
        for (const req of this.activeReqs) {
          try { req.destroy(); } catch (_) {}
        }
        this.activeReqs.clear();
        this.cleanupAgents();
      },
    };
  }

  sleepWithController(ms, controller) {
    return new Promise((resolve) => {
      if (controller.aborted) return resolve();
      const done = () => {
        controller.activeTimers.delete(timer);
        controller.retryResolvers.delete(done);
        resolve();
      };
      const timer = setTimeout(done, ms);
      controller.activeTimers.add(timer);
      controller.retryResolvers.add(done);
    });
  }

  start(job) {
    const id = job.season && job.episode
      ? `${job.itemId}_S${job.season}E${job.episode}`
      : `${job.itemId}_movie`;

    if (this.activeControllers.has(id)) {
      return this.items.find((x) => x.id === id);
    }

    const existingIdx = this.items.findIndex((x) => x.id === id);
    const requestedFormat = job.format === 'hls' ? 'hls' : 'mp4';
    let useHls = Boolean(job.hlsUrl);
    let dirPath = '';
    let filePath = '';
    let remuxToMp4Path = '';
    let resolvedFormat = requestedFormat;

    if (requestedFormat === 'mp4') {
      const ffmpegPath = findFfmpeg();
      if (ffmpegPath && job.hlsUrl) {
        const mp4Target = this.buildTargetLocations({ ...job, isHls: false }).filePath;
        const tmpDir = path.join(
          path.dirname(mp4Target),
          '.' + path.basename(mp4Target, '.mp4') + '.hls-tmp'
        );
        useHls = true;
        dirPath = tmpDir;
        filePath = path.join(tmpDir, 'master.m3u8');
        remuxToMp4Path = mp4Target;
        resolvedFormat = 'mp4';
      } else if (job.url) {
        const mp4Target = this.buildTargetLocations({ ...job, isHls: false }).filePath;
        useHls = false;
        dirPath = '';
        filePath = mp4Target;
        remuxToMp4Path = '';
        resolvedFormat = 'mp4';
      } else {
        const hlsTarget = this.buildTargetLocations({ ...job, isHls: true });
        useHls = true;
        dirPath = hlsTarget.dirPath;
        filePath = hlsTarget.filePath;
        remuxToMp4Path = '';
        resolvedFormat = 'hls';
      }
    } else {
      const hlsTarget = this.buildTargetLocations({ ...job, isHls: useHls });
      dirPath = hlsTarget.dirPath;
      filePath = hlsTarget.filePath;
      remuxToMp4Path = '';
      resolvedFormat = useHls ? 'hls' : 'mp4';
    }

    if (existingIdx >= 0) {
      const prev = this.items[existingIdx];
      try {
        if (prev.remuxToMp4Path && prev.remuxToMp4Path !== remuxToMp4Path && fs.existsSync(prev.remuxToMp4Path)) {
          fs.unlinkSync(prev.remuxToMp4Path);
        }
        if (prev.dirPath && prev.dirPath !== dirPath && fs.existsSync(prev.dirPath)) {
          fs.rmSync(prev.dirPath, { recursive: true, force: true });
        } else if (!prev.dirPath && prev.filePath && prev.filePath !== filePath && fs.existsSync(prev.filePath)) {
          fs.unlinkSync(prev.filePath);
        }
      } catch (_) {
      }
    }

    const record = {
      id,
      itemId: Number(job.itemId),
      title: String(job.title || 'Видео'),
      year: job.year || '',
      poster: job.poster || '',
      season: job.season ? Number(job.season) : null,
      episode: job.episode ? Number(job.episode) : null,
      epTitle: job.epTitle || '',
      quality: job.quality || 'HD',
      url: job.url || '',
      hlsUrl: job.hlsUrl || '',
      isHls: useHls,
      format: resolvedFormat,
      remuxToMp4Path,
      dirPath,
      filePath,
      subtitles: Array.isArray(job.subtitles) ? job.subtitles : [],
      savedSubtitles: [],
      receivedBytes: 0,
      totalBytes: 0,
      progressPct: 0,
      doneSegments: 0,
      totalSegments: 0,
      speedBps: 0,
      retryNote: '',
      status: 'downloading',
      error: '',
      createdAt: Date.now(),
    };

    if (existingIdx >= 0) this.items[existingIdx] = record;
    else this.items.unshift(record);

    this.emit();
    this.runWorker(record, false);
    return record;
  }

  pause(id) {
    const rec = this.items.find((x) => x.id === id);
    if (!rec) return this.list();
    const ctrl = this.activeControllers.get(id);
    if (ctrl) {
      rec.status = 'paused';
      rec.speedBps = 0;
      rec.retryNote = '';
      ctrl.abort();
      this.activeControllers.delete(id);
    } else if (rec.status === 'downloading') {
      rec.status = 'paused';
      rec.speedBps = 0;
      rec.retryNote = '';
    }
    this.emit();
    return this.list();
  }

  pauseAll() {
    let changed = false;
    for (const [id, ctrl] of this.activeControllers.entries()) {
      const rec = this.items.find((x) => x.id === id);
      if (rec) {
        rec.status = 'paused';
        rec.speedBps = 0;
        rec.retryNote = '';
        changed = true;
      }
      try { ctrl.abort(); } catch (_) {}
    }
    this.activeControllers.clear();
    if (changed) {
      this.saveMeta();
    }
  }

  resume(id) {
    const rec = this.items.find((x) => x.id === id);
    if (!rec || this.activeControllers.has(id)) return this.list();
    rec.status = 'downloading';
    rec.error = '';
    rec.retryNote = '';
    rec.speedBps = 0;
    this.emit();
    this.runWorker(rec, true);
    return this.list();
  }

  remove(id, deleteFile = true) {
    const ctrl = this.activeControllers.get(id);
    if (ctrl) {
      ctrl.abort();
      this.activeControllers.delete(id);
    }
    const idx = this.items.findIndex((x) => x.id === id);
    if (idx >= 0) {
      const rec = this.items[idx];
      this.items.splice(idx, 1);
      if (deleteFile) {
        try {
          if (rec.remuxToMp4Path && fs.existsSync(rec.remuxToMp4Path)) {
            fs.unlinkSync(rec.remuxToMp4Path);
          }
          if (rec.dirPath && fs.existsSync(rec.dirPath)) {
            fs.rmSync(rec.dirPath, { recursive: true, force: true });
          } else {
            if (rec.filePath && fs.existsSync(rec.filePath)) fs.unlinkSync(rec.filePath);
            for (const s of (rec.savedSubtitles || [])) {
              if (s.filePath && fs.existsSync(s.filePath)) fs.unlinkSync(s.filePath);
            }
          }
        } catch (_) {
        }
      }
      this.emit();
    }
    return this.list();
  }

  openHttpStream(urlStr, rangeHeader, controller, useKeepAlive = true, redirectsLeft = 6) {
    return new Promise((resolve, reject) => {
      if (controller.aborted) {
        return reject(Object.assign(new Error('Загрузка отменена'), { aborted: true }));
      }
      let urlObj;
      try {
        urlObj = new URL(urlStr);
      } catch (e) {
        e.fatal = true;
        return reject(e);
      }

      const isHttp = urlObj.protocol === 'http:';
      const mod = isHttp ? http : https;
      const agent = useKeepAlive ? (isHttp ? controller.httpAgent : controller.httpsAgent) : false;
      const headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) KinoWatch/1.2.7',
        'Accept': '*/*',
        'Accept-Encoding': 'identity',
        'Connection': useKeepAlive ? 'keep-alive' : 'close',
      };
      if (rangeHeader) headers.Range = rangeHeader;

      let settled = false;
      let req = null;

      const clearConnectTimer = () => {
        if (connectTimer) {
          clearTimeout(connectTimer);
          controller.activeTimers.delete(connectTimer);
          connectTimer = null;
        }
      };

      const fail = (err) => {
        if (settled) return;
        settled = true;
        clearConnectTimer();
        if (req) {
          controller.activeReqs.delete(req);
          try { req.destroy(); } catch (_) {}
        }
        reject(err);
      };

      let connectTimer = setTimeout(() => {
        const err = new Error('Таймаут подключения к серверу');
        err.code = 'ETIMEDOUT';
        err.retryable = true;
        fail(err);
      }, this.connectTimeoutMs);
      controller.activeTimers.add(connectTimer);

      req = mod.request(urlObj, { method: 'GET', headers, agent, family: 4 }, (res) => {
        if (settled) {
          try { res.destroy(); } catch (_) {}
          return;
        }
        clearConnectTimer();
        controller.activeReqs.delete(req);

        const status = res.statusCode || 0;
        if ([301, 302, 303, 307, 308].includes(status) && res.headers.location && redirectsLeft > 0) {
          settled = true;
          const nextUrl = new URL(res.headers.location, urlStr).toString();
          res.resume();
          try { res.destroy(); } catch (_) {}
          this.openHttpStream(nextUrl, rangeHeader, controller, useKeepAlive, redirectsLeft - 1).then(resolve, reject);
          return;
        }

        settled = true;
        controller.activeResponses.add(res);
        resolve({ res, finalUrl: urlStr });
      });

      controller.activeReqs.add(req);
      req.on('error', (err) => {
        err.retryable = true;
        fail(err);
      });
      req.end();
    });
  }

  fetchBuffer(urlStr, controller, onChunkBytes = null) {
    return this.openHttpStream(urlStr, null, controller, true).then(({ res, finalUrl }) => {
      return new Promise((resolve, reject) => {
        const status = res.statusCode || 0;
        if (status < 200 || status >= 300) {
          controller.activeResponses.delete(res);
          res.resume();
          try { res.destroy(); } catch (_) {}
          const err = new Error(`HTTP ${status}`);
          err.status = status;
          err.retryable = status >= 500 || status === 429 || status === 408 || status === 403 || status === 404 || status === 410;
          return reject(err);
        }

        const chunks = [];
        let finished = false;
        let stallTimer = null;

        const clearStall = () => {
          if (stallTimer) {
            clearTimeout(stallTimer);
            controller.activeTimers.delete(stallTimer);
            stallTimer = null;
          }
        };

        const cleanup = () => {
          clearStall();
          controller.activeResponses.delete(res);
          res.removeAllListeners('data');
          res.removeAllListeners('end');
          res.removeAllListeners('error');
          res.removeAllListeners('close');
        };

        const fail = (err) => {
          if (finished) return;
          finished = true;
          cleanup();
          try { res.destroy(); } catch (_) {}
          reject(err);
        };

        const resetStall = () => {
          clearStall();
          stallTimer = setTimeout(() => {
            const err = new Error('Таймаут загрузки сегмента');
            err.code = 'ETIMEDOUT';
            err.retryable = true;
            fail(err);
          }, this.stallTimeoutMs);
          controller.activeTimers.add(stallTimer);
        };

        resetStall();

        res.on('data', (c) => {
          if (finished || controller.aborted) return;
          resetStall();
          const buf = Buffer.isBuffer(c) ? c : Buffer.from(c);
          chunks.push(buf);
          if (onChunkBytes) onChunkBytes(buf.length);
        });

        res.on('end', () => {
          if (finished) return;
          finished = true;
          cleanup();
          if (controller.aborted) {
            return reject(Object.assign(new Error('Загрузка отменена'), { aborted: true }));
          }
          if (!res.complete) {
            return reject(Object.assign(new Error('Неполный ответ сегмента'), { retryable: true }));
          }
          resolve({ buf: Buffer.concat(chunks), finalUrl });
        });

        res.on('error', (err) => {
          err.retryable = true;
          fail(err);
        });

        res.on('close', () => {
          if (finished) return;
          if (controller.aborted) {
            return fail(Object.assign(new Error('Загрузка отменена'), { aborted: true }));
          }
          fail(Object.assign(new Error('Соединение прервано'), { code: 'ECONNRESET', retryable: true }));
        });
      });
    });
  }

  async downloadSubtitles(rec, controller) {
    if (!Array.isArray(rec.subtitles) || !rec.subtitles.length) return;
    const baseDir = rec.dirPath || path.dirname(rec.filePath);
    const baseNoExt = rec.dirPath
      ? path.join(rec.dirPath, 'sub')
      : rec.filePath.replace(/\.mp4$/i, '');
    const saved = [];
    for (let i = 0; i < rec.subtitles.length; i++) {
      if (controller && controller.aborted) break;
      const s = rec.subtitles[i];
      if (!s || !s.url) continue;
      try {
        const { buf } = await this.fetchBuffer(s.url, controller);
        let decodedSub;
        try {
          decodedSub = new TextDecoder('utf-8', { fatal: true }).decode(buf);
        } catch (_) {
          decodedSub = new TextDecoder('windows-1251').decode(buf);
        }
        const vtt = convertToVtt(decodedSub);
        const code = sanitizeName(s.lang || `sub${i + 1}`).toLowerCase();
        const subPath = `${baseNoExt}.${code}.${i + 1}.vtt`;
        fs.mkdirSync(baseDir, { recursive: true });
        fs.writeFileSync(subPath, vtt, 'utf8');
        saved.push({ lang: String(s.lang || 'CC').toUpperCase(), shift: Number(s.shift || 0), filePath: subPath });
      } catch (_) {
      }
    }
    rec.savedSubtitles = saved;
  }

  async loadHlsPlan(rec, controller) {
    const masterRes = await this.fetchBuffer(rec.hlsUrl, controller);
    const masterText = masterRes.buf.toString('utf8');
    const master = parseMasterPlaylist(masterText, masterRes.finalUrl);

    let videoMedia;
    let selectedVariant = null;
    const audioTracks = [];

    if (master.isMediaPlaylist) {
      videoMedia = parseMediaPlaylist(masterText, masterRes.finalUrl);
    } else if (master.variants.length) {
      const targetH = targetHeightFromQuality(rec.quality);
      const sorted = master.variants.slice().sort((a, b) => {
        const da = Math.abs((a.height || 0) - targetH);
        const db = Math.abs((b.height || 0) - targetH);
        if (da !== db) return da - db;
        return b.bandwidth - a.bandwidth;
      });
      selectedVariant = sorted[0];
      const vRes = await this.fetchBuffer(selectedVariant.uri, controller);
      videoMedia = parseMediaPlaylist(vRes.buf.toString('utf8'), vRes.finalUrl);

      const groupAudios = selectedVariant.audioGroup
        ? master.audios.filter((a) => a.groupId === selectedVariant.audioGroup)
        : master.audios;

      const audioResults = await Promise.all(groupAudios.map(async (a, i) => {
        try {
          const aRes = await this.fetchBuffer(a.uri, controller);
          const aMedia = parseMediaPlaylist(aRes.buf.toString('utf8'), aRes.finalUrl);
          return aMedia.segments.length ? { idx: i, meta: a, media: aMedia } : null;
        } catch (_) {
          return null;
        }
      }));
      for (const r of audioResults) {
        if (r) audioTracks.push(r);
      }
    } else {
      throw Object.assign(new Error('Пустой HLS-плейлист'), { fatal: true });
    }

    const tasks = [];
    const registerTrack = (prefix, media) => {
      const relMap = media.mapUri ? `${prefix}/init.mp4` : null;
      if (media.mapUri) {
        tasks.push({ key: `${prefix}:map`, url: media.mapUri, relPath: relMap });
      }
      for (const seg of media.segments) {
        const relPath = `${prefix}/${pad5(seg.idx)}${seg.ext}`;
        tasks.push({ key: `${prefix}:${seg.idx}`, url: seg.url, relPath });
      }
      return { relMap };
    };

    const videoInfo = registerTrack('v', videoMedia);
    const audioInfos = audioTracks.map((at) => ({
      ...at,
      ...registerTrack(`a${at.idx}`, at.media),
    }));

    return { selectedVariant, videoMedia, videoInfo, audioInfos, tasks };
  }

  writeLocalHlsPlaylists(dirPath, plan) {
    const buildMediaM3u8 = (media, prefix, relMap) => {
      const out = [];
      for (const entry of media.templateLines) {
        if (entry.type === 'map' && relMap) {
          out.push(entry.raw.replace(/URI="[^"]*"/i, `URI="${relMap}"`));
        } else if (entry.type === 'seg') {
          const seg = media.segments[entry.idx];
          out.push(`${prefix}/${pad5(seg.idx)}${seg.ext}`);
        } else {
          out.push(entry.raw);
        }
      }
      if (!out.some((l) => l.startsWith('#EXT-X-ENDLIST'))) {
        out.push('#EXT-X-ENDLIST');
      }
      return out.join('\n') + '\n';
    };

    fs.writeFileSync(
      path.join(dirPath, 'video.m3u8'),
      buildMediaM3u8(plan.videoMedia, 'v', plan.videoInfo.relMap),
      'utf8'
    );

    const masterLines = ['#EXTM3U', '#EXT-X-VERSION:4', '#EXT-X-INDEPENDENT-SEGMENTS'];
    const hasAudio = plan.audioInfos.length > 0;

    for (const at of plan.audioInfos) {
      const playlistName = `audio_${at.idx}.m3u8`;
      fs.writeFileSync(
        path.join(dirPath, playlistName),
        buildMediaM3u8(at.media, `a${at.idx}`, at.relMap),
        'utf8'
      );
      const safeName = String(at.meta.name || `Track ${at.idx + 1}`).replace(/"/g, "'");
      const safeLang = String(at.meta.lang || 'rus').replace(/"/g, '');
      const def = at.idx === 0 || at.meta.isDefault ? 'YES' : 'NO';
      masterLines.push(
        `#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="${safeName}",LANGUAGE="${safeLang}",DEFAULT=${def},AUTOSELECT=YES,URI="${playlistName}"`
      );
    }

    let infLine = plan.selectedVariant?.rawInf || '#EXT-X-STREAM-INF:BANDWIDTH=4000000';
    infLine = infLine.replace(/,?SUBTITLES="[^"]*"/gi, '');
    if (hasAudio) {
      if (/AUDIO="[^"]*"/i.test(infLine)) {
        infLine = infLine.replace(/AUDIO="[^"]*"/i, 'AUDIO="audio"');
      } else {
        infLine += ',AUDIO="audio"';
      }
    } else {
      infLine = infLine.replace(/,?AUDIO="[^"]*"/gi, '');
    }
    masterLines.push(infLine);
    masterLines.push('video.m3u8');

    fs.writeFileSync(path.join(dirPath, 'master.m3u8'), masterLines.join('\n') + '\n', 'utf8');
  }

  async runHlsDownload(rec, resume, controller) {
    fs.mkdirSync(rec.dirPath, { recursive: true });
    if (!resume) {
      try {
        fs.rmSync(rec.dirPath, { recursive: true, force: true });
        fs.mkdirSync(rec.dirPath, { recursive: true });
      } catch (_) {
      }
    }

    let plan = null;
    let urlRefreshes = 0;
    rec.retryNote = 'Подготовка…';
    this.onChange(this.list());

    for (let attempt = 1; attempt <= 5 && !controller.aborted; attempt++) {
      try {
        plan = await this.loadHlsPlan(rec, controller);
        break;
      } catch (err) {
        if (controller.aborted || err?.aborted) return { completed: false, aborted: true };
        if ((err?.status === 403 || err?.status === 404 || err?.status === 410) && this.refreshUrl && urlRefreshes < MAX_URL_REFRESHES) {
          urlRefreshes++;
          rec.retryNote = 'Обновление ссылки…';
          this.onChange(this.list());
          const fresh = await this.refreshUrl(rec);
          if (fresh && fresh.hlsUrl) {
            rec.hlsUrl = fresh.hlsUrl;
            if (fresh.url) rec.url = fresh.url;
            rec.retryNote = '';
            continue;
          }
        }
        if (err?.fatal || attempt >= 5) throw err;
        rec.retryNote = `Подключение (${attempt}/5)…`;
        this.onChange(this.list());
        await this.sleepWithController(Math.min(3000, 600 * attempt), controller);
      }
    }

    if (!plan || controller.aborted) {
      return { completed: false, aborted: controller.aborted };
    }

    fs.mkdirSync(path.join(rec.dirPath, 'v'), { recursive: true });
    for (const at of plan.audioInfos) {
      fs.mkdirSync(path.join(rec.dirPath, `a${at.idx}`), { recursive: true });
    }

    let completedBytes = 0;
    let doneCount = 0;
    const pending = [];
    const urlByKey = new Map();

    for (const task of plan.tasks) {
      urlByKey.set(task.key, task.url);
      const absPath = path.join(rec.dirPath, task.relPath);
      if (resume && fs.existsSync(absPath)) {
        const st = fs.statSync(absPath);
        if (st.size > 0) {
          completedBytes += st.size;
          doneCount++;
          continue;
        }
      }
      pending.push(task);
    }

    const totalCount = plan.tasks.length;
    rec.totalSegments = totalCount;
    rec.doneSegments = doneCount;
    rec.receivedBytes = completedBytes;
    rec.progressPct = totalCount > 0 ? Math.min(99, Math.round((doneCount / totalCount) * 100)) : 0;
    rec.retryNote = '';
    this.emit();

    let inFlightBytes = 0;
    let windowBytes = 0;
    let windowStart = Date.now();
    let lastEmit = 0;
    let lastMetaSave = 0;
    let consecutiveFailures = 0;
    let refreshPromise = null;
    let fatalError = null;
    const retriesByKey = new Map();

    const updateProgress = (deltaBytes = 0, forceEmit = false) => {
      if (deltaBytes > 0) windowBytes += deltaBytes;
      rec.receivedBytes = completedBytes + inFlightBytes;
      rec.doneSegments = doneCount;
      rec.progressPct = totalCount > 0
        ? (doneCount >= totalCount ? 100 : Math.min(99, Math.round((doneCount / totalCount) * 100)))
        : 0;
      if (doneCount > 0 && totalCount > 0) {
        rec.totalBytes = Math.max(rec.receivedBytes, Math.round((completedBytes / doneCount) * totalCount));
      }

      const now = Date.now();
      const dt = (now - windowStart) / 1000;
      if (dt >= 0.45) {
        rec.speedBps = Math.round(windowBytes / dt);
        windowBytes = 0;
        windowStart = now;
      }

      if (now - lastMetaSave >= 2500) {
        lastMetaSave = now;
        this.saveMeta();
      }

      if (forceEmit || now - lastEmit >= 240) {
        lastEmit = now;
        this.onChange(this.list());
      }
    };

    const triggerRefresh = async () => {
      if (!this.refreshUrl || urlRefreshes >= MAX_URL_REFRESHES) return false;
      if (!refreshPromise) {
        refreshPromise = (async () => {
          urlRefreshes++;
          rec.retryNote = 'Обновление ссылки…';
          this.onChange(this.list());
          try {
            const fresh = await this.refreshUrl(rec);
            if (!fresh || !fresh.hlsUrl) return false;
            rec.hlsUrl = fresh.hlsUrl;
            if (fresh.url) rec.url = fresh.url;
            const newPlan = await this.loadHlsPlan(rec, controller);
            for (const t of newPlan.tasks) {
              urlByKey.set(t.key, t.url);
            }
            rec.retryNote = '';
            return true;
          } catch (_) {
            return false;
          } finally {
            refreshPromise = null;
          }
        })();
      }
      return refreshPromise;
    };

    const workerCount = Math.min(this.hlsConcurrency, Math.max(1, pending.length));
    const worker = async () => {
      while (!controller.aborted && !fatalError) {
        const task = pending.shift();
        if (!task) return;

        const segUrl = urlByKey.get(task.key) || task.url;
        const absPath = path.join(rec.dirPath, task.relPath);
        const tmpPath = `${absPath}.part`;
        let segBytes = 0;

        try {
          const { buf } = await this.fetchBuffer(segUrl, controller, (n) => {
            segBytes += n;
            inFlightBytes += n;
            updateProgress(n, false);
          });

          fs.writeFileSync(tmpPath, buf);
          fs.renameSync(tmpPath, absPath);

          inFlightBytes = Math.max(0, inFlightBytes - segBytes);
          completedBytes += buf.length;
          doneCount++;
          consecutiveFailures = 0;
          rec.retryNote = '';
          updateProgress(0, false);
        } catch (err) {
          inFlightBytes = Math.max(0, inFlightBytes - segBytes);
          try { if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath); } catch (_) {}

          if (controller.aborted || err?.aborted) return;

          if (err && (err.status === 403 || err.status === 404 || err.status === 410)) {
            const ok = await triggerRefresh();
            if (ok) {
              pending.unshift(task);
              continue;
            }
            fatalError = new Error(`HTTP ${err.status}`);
            controller.abort();
            return;
          }

          const tries = (retriesByKey.get(task.key) || 0) + 1;
          retriesByKey.set(task.key, tries);
          consecutiveFailures++;

          if (err?.retryable !== false && tries <= MAX_SEG_RETRIES && consecutiveFailures <= MAX_GLOBAL_FAILURES) {
            pending.push(task);
            const delayMs = err?.status === 429
              ? Math.min(4000, 1500 * tries)
              : Math.min(3000, 450 * tries);
            if (consecutiveFailures >= workerCount) {
              rec.retryNote = `Повтор сегмента (${consecutiveFailures}/${MAX_GLOBAL_FAILURES})…`;
              this.onChange(this.list());
            }
            await this.sleepWithController(delayMs, controller);
            continue;
          }

          fatalError = err || new Error('Ошибка загрузки сегмента');
          controller.abort();
          return;
        }
      }
    };

    await Promise.all(Array.from({ length: workerCount }, () => worker()));

    if (fatalError) throw fatalError;
    if (controller.aborted) return { completed: false, aborted: true };

    if (doneCount === totalCount) {
      this.writeLocalHlsPlaylists(rec.dirPath, plan);
      rec.receivedBytes = completedBytes;
      rec.totalBytes = completedBytes;
      rec.progressPct = 100;
      rec.doneSegments = totalCount;
      return { completed: true, aborted: false };
    }

    throw new Error('Загружены не все сегменты видео');
  }

  streamMp4Attempt(res, rec, isAppend, controller) {
    return new Promise((resolve, reject) => {
      let ws = null;
      let stallTimer = null;
      let finished = false;
      let windowBytes = 0;
      let windowStart = Date.now();
      let lastEmit = 0;
      let draining = false;
      let streamEnded = false;

      const clearStall = () => {
        if (stallTimer) {
          clearTimeout(stallTimer);
          controller.activeTimers.delete(stallTimer);
          stallTimer = null;
        }
      };

      const failAndCleanup = async (err) => {
        if (finished) return;
        finished = true;
        clearStall();
        controller.activeResponses.delete(res);
        res.removeAllListeners('data');
        res.removeAllListeners('end');
        res.removeAllListeners('error');
        res.removeAllListeners('close');
        try { res.destroy(); } catch (_) {}
        await closeWriteStream(ws);
        reject(err);
      };

      const resetStall = () => {
        clearStall();
        stallTimer = setTimeout(() => {
          const err = new Error('Превышено время ожидания данных');
          err.code = 'ETIMEDOUT';
          err.retryable = true;
          failAndCleanup(err);
        }, this.stallTimeoutMs);
        controller.activeTimers.add(stallTimer);
      };

      try {
        ws = fs.createWriteStream(rec.filePath, { flags: isAppend ? 'a' : 'w' });
      } catch (err) {
        err.retryable = true;
        return failAndCleanup(err);
      }

      ws.on('error', (err) => {
        err.retryable = false;
        failAndCleanup(err);
      });

      resetStall();

      res.on('data', (chunk) => {
        if (finished || controller.aborted) return;
        resetStall();
        const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
        rec.receivedBytes += buf.length;
        windowBytes += buf.length;
        if (rec.totalBytes > 0) {
          rec.progressPct = Math.min(99, Math.round((rec.receivedBytes / rec.totalBytes) * 100));
        }

        const now = Date.now();
        const dt = (now - windowStart) / 1000;
        if (dt >= 0.45) {
          rec.speedBps = Math.round(windowBytes / dt);
          windowBytes = 0;
          windowStart = now;
        }
        if (now - lastEmit >= 250) {
          lastEmit = now;
          this.onChange(this.list());
        }

        if (!ws.write(buf) && !draining) {
          draining = true;
          res.pause();
          ws.once('drain', () => {
            draining = false;
            if (!finished && !controller.aborted && !streamEnded) {
              res.resume();
            }
          });
        }
      });

      res.on('end', () => {
        streamEnded = true;
        if (finished) return;
        clearStall();
        ws.end((err) => {
          if (finished) return;
          finished = true;
          controller.activeResponses.delete(res);
          if (err) return reject(err);
          if (controller.aborted) return resolve({ completed: false, aborted: true });
          const ok = Boolean(res.complete) && (!rec.totalBytes || rec.receivedBytes >= rec.totalBytes);
          resolve({ completed: ok, aborted: false });
        });
      });

      res.on('error', (err) => {
        err.retryable = true;
        failAndCleanup(err);
      });

      res.on('close', () => {
        if (finished || streamEnded) return;
        if (controller.aborted) {
          return failAndCleanup(Object.assign(new Error('Загрузка отменена'), { aborted: true }));
        }
        failAndCleanup(Object.assign(new Error('Соединение прервано сервером'), { code: 'ECONNRESET', retryable: true }));
      });
    });
  }

  async runMp4Fallback(rec, resume, controller) {
    fs.mkdirSync(path.dirname(rec.filePath), { recursive: true });
    if (!resume && fs.existsSync(rec.filePath)) {
      try { fs.unlinkSync(rec.filePath); } catch (_) {}
    }

    let urlRefreshes = 0;
    for (let attempt = 1; attempt <= 20 && !controller.aborted; attempt++) {
      let offset = fs.existsSync(rec.filePath) ? fs.statSync(rec.filePath).size : 0;
      if (rec.totalBytes > 0 && offset >= rec.totalBytes) {
        rec.receivedBytes = offset;
        rec.progressPct = 100;
        return { completed: true, aborted: false };
      }

      try {
        const rangeHeader = offset > 0 ? `bytes=${offset}-` : null;
        const { res } = await this.openHttpStream(rec.url, rangeHeader, controller, false);
        const status = res.statusCode || 0;

        if (status === 416 && offset > 0) {
          controller.activeResponses.delete(res);
          try { res.destroy(); } catch (_) {}
          rec.receivedBytes = offset;
          rec.totalBytes = offset;
          rec.progressPct = 100;
          return { completed: true, aborted: false };
        }

        if ((status === 403 || status === 404 || status === 410) && this.refreshUrl && urlRefreshes < MAX_URL_REFRESHES) {
          controller.activeResponses.delete(res);
          try { res.destroy(); } catch (_) {}
          urlRefreshes++;
          const fresh = await this.refreshUrl(rec);
          if (fresh && fresh.url) {
            rec.url = fresh.url;
            continue;
          }
          throw Object.assign(new Error(`HTTP ${status}`), { fatal: true });
        }

        if (status !== 200 && status !== 206) {
          controller.activeResponses.delete(res);
          try { res.destroy(); } catch (_) {}
          throw Object.assign(new Error(`HTTP ${status}`), { retryable: status >= 500 || status === 429 || status === 408 });
        }

        const cr = parseContentRange(res.headers['content-range']);
        const cl = Number(res.headers['content-length'] || 0);
        const canAppend = status === 206 && offset > 0 && (!cr || cr.start === offset);
        if (!canAppend) offset = 0;

        rec.receivedBytes = offset;
        if (canAppend && cr && cr.total) rec.totalBytes = cr.total;
        else if (cl > 0) rec.totalBytes = offset + cl;
        rec.retryNote = '';

        const out = await this.streamMp4Attempt(res, rec, canAppend, controller);
        if (out.aborted || out.completed) return out;
        throw Object.assign(new Error('Соединение прервано'), { retryable: true });
      } catch (err) {
        if (controller.aborted || err?.aborted || err?.fatal || attempt >= 20) throw err;
        rec.speedBps = 0;
        rec.retryNote = `Переподключение (${attempt}/20)…`;
        this.emit();
        await this.sleepWithController(Math.min(4000, 1000 * attempt), controller);
      }
    }
    return { completed: false, aborted: controller.aborted };
  }

  remuxHlsToMp4(ffmpegPath, masterPath, outMp4Path, controller) {
    return new Promise((resolve) => {
      if (controller.aborted) return resolve(false);
      fs.mkdirSync(path.dirname(outMp4Path), { recursive: true });
      const args = [
        '-y',
        '-allowed_extensions', 'ALL',
        '-i', masterPath,
        '-map', '0:v:0',
        '-map', '0:a?',
        '-c', 'copy',
        '-movflags', '+faststart',
        outMp4Path,
      ];
      let settled = false;
      const done = (ok) => {
        if (settled) return;
        settled = true;
        resolve(ok);
      };
      let child;
      try {
        child = spawn(ffmpegPath, args, { stdio: 'ignore', windowsHide: true });
      } catch (_) {
        return done(false);
      }
      controller.activeChildren.add(child);
      child.once('error', () => {
        controller.activeChildren.delete(child);
        done(false);
      });
      child.once('close', (code) => {
        controller.activeChildren.delete(child);
        if (controller.aborted || code !== 0) return done(false);
        try {
          const st = fs.statSync(outMp4Path);
          done(st.size > 0);
        } catch (_) {
          done(false);
        }
      });
    });
  }

  async runWorker(rec, resume) {
    const controller = this.createController();
    this.activeControllers.set(rec.id, controller);

    try {
      let result;
      if (rec.isHls && rec.hlsUrl) {
        result = await this.runHlsDownload(rec, resume, controller);
      } else {
        result = await this.runMp4Fallback(rec, resume, controller);
      }

      if (result.aborted || controller.aborted || rec.status === 'paused') {
        rec.speedBps = 0;
        rec.retryNote = '';
        this.emit();
        return;
      }

      if (result.completed) {
        if (rec.isHls && rec.remuxToMp4Path) {
          const ffmpegPath = findFfmpeg();
          const tmpDir = rec.dirPath;
          const outMp4 = rec.remuxToMp4Path;
          if (ffmpegPath) {
            rec.speedBps = 0;
            rec.retryNote = 'Сборка .mp4 файла…';
            this.onChange(this.list());
            const ok = await this.remuxHlsToMp4(ffmpegPath, rec.filePath, outMp4, controller);
            if (controller.aborted || rec.status === 'paused') {
              rec.speedBps = 0;
              rec.retryNote = '';
              this.emit();
              return;
            }
            if (ok) {
              try {
                if (tmpDir && fs.existsSync(tmpDir)) {
                  fs.rmSync(tmpDir, { recursive: true, force: true });
                }
              } catch (_) {}
              const finalSize = fs.statSync(outMp4).size;
              rec.isHls = false;
              rec.format = 'mp4';
              rec.dirPath = '';
              rec.filePath = outMp4;
              rec.remuxToMp4Path = '';
              rec.receivedBytes = finalSize;
              rec.totalBytes = finalSize;
            } else {
              try {
                if (fs.existsSync(outMp4)) fs.unlinkSync(outMp4);
              } catch (_) {}
              const fallbackTarget = this.buildTargetLocations({
                title: rec.title,
                year: rec.year,
                season: rec.season,
                episode: rec.episode,
                quality: rec.quality,
                isHls: true,
              });
              try {
                if (tmpDir && tmpDir !== fallbackTarget.dirPath && fs.existsSync(tmpDir)) {
                  fs.mkdirSync(path.dirname(fallbackTarget.dirPath), { recursive: true });
                  if (fs.existsSync(fallbackTarget.dirPath)) {
                    fs.rmSync(fallbackTarget.dirPath, { recursive: true, force: true });
                  }
                  fs.renameSync(tmpDir, fallbackTarget.dirPath);
                  rec.dirPath = fallbackTarget.dirPath;
                  rec.filePath = fallbackTarget.filePath;
                }
              } catch (_) {}
              rec.remuxToMp4Path = '';
              rec.format = 'hls';
            }
          }
        }
        rec.totalBytes = rec.receivedBytes;
        rec.progressPct = 100;
        rec.status = 'completed';
        rec.speedBps = 0;
        rec.retryNote = '';
        rec.error = '';
        await this.downloadSubtitles(rec, controller);
        this.emit();
      }
    } catch (err) {
      if (controller.aborted || rec.status === 'paused' || err?.aborted) {
        rec.speedBps = 0;
        rec.retryNote = '';
        this.emit();
        return;
      }
      rec.status = 'error';
      rec.speedBps = 0;
      rec.retryNote = '';
      rec.error = err?.message || 'Ошибка скачивания';
      this.emit();
    } finally {
      controller.cleanupAgents();
      if (this.activeControllers.get(rec.id) === controller) {
        this.activeControllers.delete(rec.id);
      }
    }
  }
}

module.exports = { DownloadManager, findFfmpeg };
