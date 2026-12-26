const fs = require('fs');
const http = require('http');
const path = require('path');
const { app, BrowserWindow, ipcMain, nativeTheme, shell, clipboard, session, Menu, dialog } = require('electron');
const { KinoApi } = require('./api');
const { DownloadManager } = require('./downloads');

const isMac = process.platform === 'darwin';
const isCodecCheck = process.argv.includes('--check-codecs');

// Enable HTML5 video.audioTracks so downloaded multi-audio MP4s can switch tracks inside KinoWatch
app.commandLine.appendSwitch('enable-blink-features', 'AudioVideoTracks');

// Fix Windows DWM hardware video overlay hiding player controls in fullscreen until subtitles repaint
if (process.platform === 'win32') {
  app.commandLine.appendSwitch('disable-direct-composition-video-overlays');
}

let mainWin = null;
let api = null;
let downloads = null;
let offlineServer = null;
let offlineServerPort = 0;

function writeStartupLog(line) {
  try {
    const logPath = path.join(app.getPath('userData'), 'startup.log');
    fs.mkdirSync(path.dirname(logPath), { recursive: true });
    fs.appendFileSync(logPath, `[${new Date().toISOString()}] ${line}\n`, 'utf8');
  } catch (_) {
  }
}

function ensureUserDataMigrated(userDataDir) {
  try {
    const targetConfig = path.join(userDataDir, 'config.json');
    if (fs.existsSync(targetConfig)) {
      const parsed = JSON.parse(fs.readFileSync(targetConfig, 'utf8'));
      if (parsed && parsed.accessToken) return;
    }

    const appDataDir = app.getPath('appData');
    const candidates = ['kino-watch-win', 'KinoWatch', 'Electron'];
    for (const folder of candidates) {
      const candDir = path.join(appDataDir, folder);
      if (path.resolve(candDir) === path.resolve(userDataDir)) continue;
      const candConfig = path.join(candDir, 'config.json');
      if (!fs.existsSync(candConfig)) continue;
      try {
        const parsed = JSON.parse(fs.readFileSync(candConfig, 'utf8'));
        if (!parsed || !parsed.accessToken) continue;
        fs.mkdirSync(userDataDir, { recursive: true });
        fs.copyFileSync(candConfig, targetConfig);
        const candDl = path.join(candDir, 'downloads.json');
        const targetDl = path.join(userDataDir, 'downloads.json');
        if (fs.existsSync(candDl) && !fs.existsSync(targetDl)) {
          fs.copyFileSync(candDl, targetDl);
        }
        writeStartupLog(`Migrated userData config from ${candDir}`);
        return;
      } catch (_) {
      }
    }
  } catch (_) {
  }
}

async function resolveFreshDownloadUrl(rec) {
  if (!api || !rec || !rec.itemId) return null;
  try {
    const res = await api.getItem(rec.itemId);
    const item = res?.item || res;
    if (!item) return null;

    let ep = null;
    if (rec.season && rec.episode && Array.isArray(item.seasons)) {
      const season = item.seasons.find((s) => Number(s.number) === Number(rec.season));
      ep = season?.episodes?.find((e) => Number(e.number) === Number(rec.episode));
    } else if (Array.isArray(item.videos) && item.videos.length) {
      ep = item.videos[0];
    }
    const files = (ep?.files || []).filter((f) => f?.url?.hls4 || f?.url?.hls2 || f?.url?.hls || f?.url?.http);
    if (!files.length) return null;
    const picked = files.find((f) => f.quality === rec.quality) || files[0];
    return {
      hlsUrl: picked?.url?.hls4 || picked?.url?.hls2 || picked?.url?.hls || '',
      url: picked?.url?.http || '',
    };
  } catch (_) {
    return null;
  }
}

function getOfflineMime(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  if (ext === '.m3u8') return 'application/vnd.apple.mpegurl; charset=utf-8';
  if (ext === '.ts') return 'video/mp2t';
  if (ext === '.mp4' || ext === '.m4s' || ext === '.m4v') return 'video/mp4';
  if (ext === '.vtt') return 'text/vtt; charset=utf-8';
  return 'application/octet-stream';
}

function startOfflineServer() {
  return new Promise((resolve) => {
    const srv = http.createServer((req, res) => {
      res.setHeader('Access-Control-Allow-Origin', '*');
      if (req.method !== 'GET' && req.method !== 'HEAD') {
        res.writeHead(405);
        return res.end();
      }
      const reqPath = (req.url || '').split('?')[0];
      if (!reqPath.startsWith('/offline/')) {
        res.writeHead(404);
        return res.end();
      }
      const rest = reqPath.slice('/offline/'.length);
      const slashIdx = rest.indexOf('/');
      if (slashIdx <= 0) {
        res.writeHead(404);
        return res.end();
      }
      const id = decodeURIComponent(rest.slice(0, slashIdx));
      const rel = decodeURIComponent(rest.slice(slashIdx + 1));
      const rec = downloads?.getById(id);
      if (!rec || !rec.dirPath) {
        res.writeHead(404);
        return res.end();
      }
      const rootDir = path.resolve(rec.dirPath);
      const absPath = path.resolve(rootDir, rel);
      if (!absPath.startsWith(rootDir + path.sep) && absPath !== rootDir) {
        res.writeHead(403);
        return res.end();
      }
      fs.stat(absPath, (err, st) => {
        if (err || !st.isFile()) {
          res.writeHead(404);
          return res.end();
        }
        res.writeHead(200, {
          'Content-Type': getOfflineMime(absPath),
          'Content-Length': st.size,
          'Cache-Control': 'no-cache',
        });
        if (req.method === 'HEAD') return res.end();
        fs.createReadStream(absPath).pipe(res);
      });
    });
    srv.listen(0, '127.0.0.1', () => {
      offlineServer = srv;
      offlineServerPort = srv.address()?.port || 0;
      resolve(offlineServerPort);
    });
    srv.on('error', () => resolve(0));
  });
}

process.on('uncaughtException', (err) => {
  writeStartupLog(`uncaughtException: ${err && err.stack ? err.stack : err}`);
});
process.on('unhandledRejection', (err) => {
  writeStartupLog(`unhandledRejection: ${err && err.stack ? err.stack : err}`);
});

if (!isCodecCheck) {
  const gotLock = app.requestSingleInstanceLock();
  if (!gotLock) {
    app.quit();
  } else {
    app.on('second-instance', () => {
      if (mainWin && !mainWin.isDestroyed()) {
        if (mainWin.isMinimized()) mainWin.restore();
        if (!mainWin.isVisible()) mainWin.show();
        mainWin.focus();
      }
    });
  }
}

function applyNativeThemeSource(mode) {
  if (mode === 'light' || mode === 'dark' || mode === 'system') {
    nativeTheme.themeSource = mode;
  }
}

function configureNetworkHeaders() {
  session.defaultSession.webRequest.onBeforeSendHeaders(
    { urls: ['https://*/*', 'http://*/*'] },
    (details, callback) => {
      const headers = { ...details.requestHeaders };
      const originVal = headers.Origin || headers.origin || '';
      if (originVal === 'null' || String(originVal).startsWith('file://')) {
        delete headers.Origin;
        delete headers.origin;
      }
      if (!headers['User-Agent']) {
        headers['User-Agent'] = 'KinoWatch-Desktop/1.2.7';
      }
      callback({ requestHeaders: headers });
    }
  );
}

async function runCodecCheck() {
  const w = new BrowserWindow({
    show: false,
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  try {
    await w.loadURL('data:text/html,<html><body></body></html>');
    const res = await w.webContents.executeJavaScript(`(() => {
      const v = document.createElement('video');
      const mse = typeof MediaSource !== 'undefined';
      return {
        h264: mse && MediaSource.isTypeSupported('video/mp4; codecs="avc1.640028"'),
        aac: mse && MediaSource.isTypeSupported('audio/mp4; codecs="mp4a.40.2"'),
        hevc: mse && MediaSource.isTypeSupported('video/mp4; codecs="hvc1.1.6.L120.90"'),
        canPlayH264: v.canPlayType('video/mp4; codecs="avc1.640028, mp4a.40.2"')
      };
    })()`);
    console.log('CODEC_CHECK=' + JSON.stringify(res));
  } catch (err) {
    console.error('CODEC_CHECK_ERROR=' + (err?.message || err));
  } finally {
    w.destroy();
    app.quit();
  }
}

function setupAppMenu() {
  if (!isMac) return;
  const template = [
    {
      label: app.name,
      submenu: [
        { role: 'about' },
        { type: 'separator' },
        { role: 'hide' },
        { role: 'hideOthers' },
        { role: 'unhide' },
        { type: 'separator' },
        { role: 'quit' },
      ],
    },
    {
      label: 'Правка',
      submenu: [
        { role: 'undo' },
        { role: 'redo' },
        { type: 'separator' },
        { role: 'cut' },
        { role: 'copy' },
        { role: 'paste' },
        { role: 'selectAll' },
      ],
    },
    {
      label: 'Окно',
      submenu: [
        { role: 'minimize' },
        { role: 'zoom' },
        { role: 'close' },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

function createWindow() {
  const bounds = api.config.windowBounds || { width: 1360, height: 860 };
  applyNativeThemeSource(api.config.themeMode || 'system');

  mainWin = new BrowserWindow({
    width: bounds.width || 1360,
    height: bounds.height || 860,
    minWidth: 960,
    minHeight: 620,
    frame: isMac,
    ...(isMac ? {
      titleBarStyle: 'hiddenInset',
      trafficLightPosition: { x: 14, y: 18 },
    } : {}),
    show: false,
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#0B0D11' : '#F3F5F9',
    icon: path.join(__dirname, '..', 'assets', isMac ? 'icon.png' : 'icon.ico'),
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      webSecurity: false,
      backgroundThrottling: true,
    },
  });

  mainWin.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));

  mainWin.once('ready-to-show', () => {
    if (mainWin && !mainWin.isDestroyed()) mainWin.show();
  });

  // Fallback show in case ready-to-show is delayed on GPU init
  setTimeout(() => {
    if (mainWin && !mainWin.isDestroyed() && !mainWin.isVisible()) {
      mainWin.show();
    }
  }, 3500);

  const emitWindowState = () => {
    if (!mainWin || mainWin.isDestroyed()) return;
    mainWin.webContents.send('window:state-changed', {
      maximized: mainWin.isMaximized(),
      fullscreen: mainWin.isFullScreen(),
      alwaysOnTop: mainWin.isAlwaysOnTop(),
    });
  };

  mainWin.on('maximize', emitWindowState);
  mainWin.on('unmaximize', emitWindowState);
  mainWin.on('enter-full-screen', emitWindowState);
  mainWin.on('leave-full-screen', emitWindowState);

  mainWin.on('app-command', (e, cmd) => {
    if (!mainWin || mainWin.isDestroyed()) return;
    if (cmd === 'browser-backward') {
      e.preventDefault();
      mainWin.webContents.send('window:nav-command', 'back');
    } else if (cmd === 'browser-forward') {
      e.preventDefault();
      mainWin.webContents.send('window:nav-command', 'forward');
    }
  });

  mainWin.on('close', () => {
    if (mainWin && !mainWin.isMaximized() && !mainWin.isFullScreen()) {
      const b = mainWin.getBounds();
      api.saveConfig({ windowBounds: { width: b.width, height: b.height } });
    }
  });
}

function registerIpc() {
  ipcMain.handle('window:minimize', () => mainWin?.minimize());
  ipcMain.handle('window:maximize', () => {
    if (!mainWin) return false;
    if (mainWin.isMaximized()) mainWin.unmaximize();
    else mainWin.maximize();
    return mainWin.isMaximized();
  });
  ipcMain.handle('window:close', () => mainWin?.close());
  ipcMain.handle('window:fullscreen', (_, flag) => {
    if (!mainWin) return false;
    const next = typeof flag === 'boolean' ? flag : !mainWin.isFullScreen();
    mainWin.setFullScreen(next);
    return next;
  });
  ipcMain.handle('window:shrinkOrExitFullscreen', () => {
    if (!mainWin) return { fullscreen: false, maximized: false };
    if (mainWin.isFullScreen()) {
      mainWin.setFullScreen(false);
    } else if (mainWin.isMaximized()) {
      mainWin.unmaximize();
    }
    return {
      fullscreen: Boolean(mainWin.isFullScreen()),
      maximized: Boolean(mainWin.isMaximized()),
    };
  });
  ipcMain.handle('window:alwaysOnTop', (_, flag) => {
    if (!mainWin) return false;
    const next = typeof flag === 'boolean' ? flag : !mainWin.isAlwaysOnTop();
    mainWin.setAlwaysOnTop(next, 'screen-saver');
    return mainWin.isAlwaysOnTop();
  });
  ipcMain.handle('window:state', () => ({
    maximized: Boolean(mainWin?.isMaximized()),
    fullscreen: Boolean(mainWin?.isFullScreen()),
    alwaysOnTop: Boolean(mainWin?.isAlwaysOnTop()),
    systemDark: nativeTheme.shouldUseDarkColors,
  }));
  ipcMain.handle('shell:openExternal', (_, url) => {
    if (typeof url === 'string' && (url.startsWith('https://') || url.startsWith('http://'))) {
      return shell.openExternal(url);
    }
  });
  ipcMain.handle('clipboard:write', (_, text) => {
    clipboard.writeText(String(text ?? ''));
    return true;
  });

  // Settings & Theme
  ipcMain.handle('settings:get', () => ({
    ...api.getPublicSettings(),
    downloadDir: downloads.getDownloadDir(),
    systemDark: nativeTheme.shouldUseDarkColors,
  }));
  ipcMain.handle('settings:save', (_, patch) => {
    if (patch && patch.themeMode) {
      applyNativeThemeSource(patch.themeMode);
    }
    if (patch && patch.downloadDir) {
      downloads.setDownloadDir(patch.downloadDir);
    }
    const next = api.saveConfig(patch || {});
    return { ...next, downloadDir: downloads.getDownloadDir(), systemDark: nativeTheme.shouldUseDarkColors };
  });

  // Auth
  ipcMain.handle('auth:deviceCode', () => api.requestDeviceCode());
  ipcMain.handle('auth:pollToken', (_, code) => api.pollDeviceToken(code));
  ipcMain.handle('auth:logout', () => {
    api.logout();
    return api.getPublicSettings();
  });
  ipcMain.handle('net:pingMirrors', () => api.pingMirrors());

  // KinoPub API
  ipcMain.handle('api:user', () => api.getUser());
  ipcMain.handle('api:home', () => api.getHomeData());
  ipcMain.handle('api:catalog', (_, opts) => api.getCatalog(opts || {}));
  ipcMain.handle('api:collections', (_, page) => api.getCollections(page));
  ipcMain.handle('api:collectionView', (_, id) => api.getCollectionView(id));
  ipcMain.handle('api:watching', (_, type) => api.getWatching(type));
  ipcMain.handle('api:bookmarks', () => api.getBookmarks());
  ipcMain.handle('api:bookmarkItems', (_, { folderId, page }) => api.getBookmarkItems(folderId, page));
  ipcMain.handle('api:addBookmark', (_, { item, folder }) => api.addBookmark(item, folder));
  ipcMain.handle('api:removeBookmark', (_, { item, folder }) => api.removeBookmark(item, folder));
  ipcMain.handle('api:createBookmarkFolder', (_, title) => api.createBookmarkFolder(title));
  ipcMain.handle('api:removeBookmarkFolder', (_, folder) => api.removeBookmarkFolder(folder));
  ipcMain.handle('api:history', (_, page) => api.getHistory(page));
  ipcMain.handle('api:clearItemHistory', (_, id) => api.clearItemHistory(id));
  ipcMain.handle('api:clearMediaHistory', (_, id) => api.clearMediaHistory(id));
  ipcMain.handle('api:search', (_, { q, page, saveHistory }) => api.search(q, page, saveHistory !== false));
  ipcMain.handle('api:removeSearchHistory', (_, term) => api.removeSearchHistory(term));
  ipcMain.handle('api:clearSearchHistory', () => api.clearSearchHistory());
  ipcMain.handle('api:item', (_, id) => api.getItem(id));
  ipcMain.handle('api:similar', (_, id) => api.getSimilar(id));
  ipcMain.handle('api:trailer', (_, id) => api.getTrailer(id));
  ipcMain.handle('api:comments', (_, id) => api.getComments(id));
  ipcMain.handle('api:genres', () => api.getGenres());
  ipcMain.handle('api:countries', () => api.getCountries());
  ipcMain.handle('api:markTime', (_, args) => api.markTime(args));
  ipcMain.handle('api:toggleWatched', (_, args) => api.toggleWatched(args));
  ipcMain.handle('api:toggleWatchlist', (_, id) => api.toggleWatchlist(id));
  ipcMain.handle('api:subtitleVtt', (_, url) => api.fetchSubtitleVtt(url));

  // Downloads Manager
  ipcMain.handle('downloads:list', () => downloads.list());
  ipcMain.handle('downloads:start', (_, job) => downloads.start(job));
  ipcMain.handle('downloads:pause', (_, id) => downloads.pause(id));
  ipcMain.handle('downloads:resume', (_, id) => downloads.resume(id));
  ipcMain.handle('downloads:remove', (_, { id, deleteFile }) => downloads.remove(id, deleteFile !== false));
  ipcMain.handle('downloads:offlineUrl', (_, id) => {
    const rec = downloads?.getById(id);
    if (!rec || !rec.isHls || !offlineServerPort) return null;
    return `http://127.0.0.1:${offlineServerPort}/offline/${encodeURIComponent(rec.id)}/master.m3u8`;
  });
  ipcMain.handle('downloads:showInFolder', (_, filePath) => {
    if (filePath && fs.existsSync(filePath)) shell.showItemInFolder(filePath);
    else shell.openPath(downloads.getDownloadDir());
  });
  ipcMain.handle('downloads:openDir', () => shell.openPath(downloads.getDownloadDir()));
  ipcMain.handle('downloads:pickDir', async () => {
    const res = await dialog.showOpenDialog(mainWin, {
      title: 'Папка для загрузок KinoWatch',
      defaultPath: downloads.getDownloadDir(),
      properties: ['openDirectory', 'createDirectory'],
    });
    if (!res.canceled && res.filePaths && res.filePaths[0]) {
      const dir = res.filePaths[0];
      downloads.setDownloadDir(dir);
      api.saveConfig({ downloadDir: dir });
      return dir;
    }
    return null;
  });
}

app.whenReady().then(async () => {
  app.setAppUserModelId('watch.kino.desktop');
  if (isCodecCheck) {
    return runCodecCheck();
  }
  await startOfflineServer();
  configureNetworkHeaders();
  setupAppMenu();
  const userDataDir = app.getPath('userData');
  ensureUserDataMigrated(userDataDir);
  api = new KinoApi(userDataDir);
  const defaultDlDir = api.config.downloadDir || path.join(app.getPath('downloads'), 'KinoWatch');
  downloads = new DownloadManager(userDataDir, defaultDlDir, (list) => {
    if (mainWin && !mainWin.isDestroyed()) {
      mainWin.webContents.send('downloads:updated', list);
    }
  }, resolveFreshDownloadUrl);
  registerIpc();
  createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) {
      createWindow();
    } else if (mainWin && !mainWin.isDestroyed()) {
      mainWin.show();
    }
  });

  nativeTheme.on('updated', () => {
    if (mainWin && !mainWin.isDestroyed()) {
      mainWin.setBackgroundColor(nativeTheme.shouldUseDarkColors ? '#0B0D11' : '#F3F5F9');
      mainWin.webContents.send('theme:system-changed', nativeTheme.shouldUseDarkColors);
    }
  });
});

app.on('before-quit', () => {
  if (downloads) downloads.pauseAll();
  if (offlineServer) {
    try { offlineServer.close(); } catch (_) {}
  }
});

app.on('window-all-closed', () => {
  const hasActiveDl = Boolean(downloads && downloads.list().some((d) => d.status === 'downloading'));
  if (!isMac || !hasActiveDl) {
    app.quit();
  }
});
