const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const yauzl = require('yauzl');

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[i] = c >>> 0;
  }
  return t;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function patchInfoPlist(xml, ver) {
  const replaceKey = (str, key, value) => {
    const re = new RegExp(`(<key>${key}</key>\\s*<string>)[^<]*(</string>)`, 'g');
    return str.replace(re, `$1${value}$2`);
  };
  let out = xml;
  out = replaceKey(out, 'CFBundleDisplayName', 'KinoWatch');
  out = replaceKey(out, 'CFBundleName', 'KinoWatch');
  out = replaceKey(out, 'CFBundleIdentifier', 'watch.kino.desktop');
  out = replaceKey(out, 'CFBundleShortVersionString', ver);
  out = replaceKey(out, 'CFBundleVersion', ver);
  return out;
}

class ZipWriter {
  constructor(outPath) {
    this.fd = fs.openSync(outPath, 'w');
    this.offset = 0;
    this.centralRecords = [];
  }

  writeBuffer(buf) {
    fs.writeSync(this.fd, buf, 0, buf.length, this.offset);
    this.offset += buf.length;
  }

  writeRawEntry(name, payload, {
    method,
    crc,
    uncompSize,
    versionMadeBy = 0x031e,
    externalFileAttributes = (0o100644 << 16),
    modTime = 0,
    modDate = 0x5421,
  }) {
    const nameBuf = Buffer.from(name, 'utf8');
    const flags = 0x0800; // UTF-8 filename flag
    const compSize = payload.length;
    const localHeaderOffset = this.offset;

    const lfh = Buffer.alloc(30);
    lfh.writeUInt32LE(0x04034b50, 0);
    lfh.writeUInt16LE(20, 4);
    lfh.writeUInt16LE(flags, 6);
    lfh.writeUInt16LE(method, 8);
    lfh.writeUInt16LE(modTime, 10);
    lfh.writeUInt16LE(modDate, 12);
    lfh.writeUInt32LE(crc >>> 0, 14);
    lfh.writeUInt32LE(compSize >>> 0, 18);
    lfh.writeUInt32LE(uncompSize >>> 0, 22);
    lfh.writeUInt16LE(nameBuf.length, 26);
    lfh.writeUInt16LE(0, 28);

    this.writeBuffer(lfh);
    this.writeBuffer(nameBuf);
    if (payload.length > 0) this.writeBuffer(payload);

    const cdh = Buffer.alloc(46);
    cdh.writeUInt32LE(0x02014b50, 0);
    cdh.writeUInt16LE(versionMadeBy, 4);
    cdh.writeUInt16LE(20, 6);
    cdh.writeUInt16LE(flags, 8);
    cdh.writeUInt16LE(method, 10);
    cdh.writeUInt16LE(modTime, 12);
    cdh.writeUInt16LE(modDate, 14);
    cdh.writeUInt32LE(crc >>> 0, 16);
    cdh.writeUInt32LE(compSize >>> 0, 20);
    cdh.writeUInt32LE(uncompSize >>> 0, 24);
    cdh.writeUInt16LE(nameBuf.length, 28);
    cdh.writeUInt16LE(0, 30);
    cdh.writeUInt16LE(0, 32);
    cdh.writeUInt16LE(0, 34);
    cdh.writeUInt16LE(0, 36);
    cdh.writeUInt32LE(externalFileAttributes >>> 0, 38);
    cdh.writeUInt32LE(localHeaderOffset >>> 0, 42);

    this.centralRecords.push(cdh, nameBuf);
  }

  addUncompressedEntry(name, rawBuf, opts = {}) {
    const isDir = name.endsWith('/');
    const uncompSize = rawBuf.length;
    const crc = isDir ? 0 : crc32(rawBuf);
    let method = 0;
    let payload = rawBuf;
    if (!isDir && !opts.forceStore && uncompSize > 64) {
      const def = zlib.deflateRawSync(rawBuf, { level: 6 });
      if (def.length < rawBuf.length) {
        method = 8;
        payload = def;
      }
    }
    this.writeRawEntry(name, payload, { ...opts, method, crc, uncompSize });
  }

  close() {
    const cdOffset = this.offset;
    let cdSize = 0;
    for (const b of this.centralRecords) {
      this.writeBuffer(b);
      cdSize += b.length;
    }
    const count = this.centralRecords.length / 2;
    const eocd = Buffer.alloc(22);
    eocd.writeUInt32LE(0x06054b50, 0);
    eocd.writeUInt16LE(0, 4);
    eocd.writeUInt16LE(0, 6);
    eocd.writeUInt16LE(count, 8);
    eocd.writeUInt16LE(count, 10);
    eocd.writeUInt32LE(cdSize >>> 0, 12);
    eocd.writeUInt32LE(cdOffset >>> 0, 16);
    eocd.writeUInt16LE(0, 20);
    this.writeBuffer(eocd);
    fs.closeSync(this.fd);
  }
}

function readRawZipPayload(fd, entry) {
  if (entry.compressedSize === 0) return Buffer.alloc(0);
  const lfh = Buffer.alloc(30);
  fs.readSync(fd, lfh, 0, 30, entry.relativeOffsetOfLocalHeader);
  if (lfh.readUInt32LE(0) !== 0x04034b50) {
    throw new Error(`Invalid LFH signature at ${entry.relativeOffsetOfLocalHeader} for ${entry.fileName}`);
  }
  const fnameLen = lfh.readUInt16LE(26);
  const extraLen = lfh.readUInt16LE(28);
  const dataOffset = entry.relativeOffsetOfLocalHeader + 30 + fnameLen + extraLen;
  const buf = Buffer.allocUnsafe(entry.compressedSize);
  let total = 0;
  while (total < entry.compressedSize) {
    const n = fs.readSync(fd, buf, total, entry.compressedSize - total, dataOffset + total);
    if (n <= 0) throw new Error(`Unexpected EOF reading ${entry.fileName}`);
    total += n;
  }
  return buf;
}

async function listEntries(zipPath) {
  return new Promise((resolve, reject) => {
    yauzl.open(zipPath, { lazyEntries: true }, (err, zipfile) => {
      if (err) return reject(err);
      const entries = [];
      zipfile.on('error', reject);
      zipfile.on('end', () => resolve(entries));
      zipfile.on('entry', (entry) => {
        entries.push(entry);
        zipfile.readEntry();
      });
      zipfile.readEntry();
    });
  });
}

async function build() {
  const root = path.join(__dirname, '..');
  const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
  const ver = pkg.version || '1.1.2';
  const cacheDir = path.join(root, 'build-cache');
  fs.mkdirSync(cacheDir, { recursive: true });
  const srcZipPath = path.join(cacheDir, 'electron-darwin-arm64.zip');
  const outZipPath = path.join(root, 'dist', `KinoWatch-${ver}-arm64-mac.zip`);
  const asarPath = path.join(root, 'dist', 'win-unpacked', 'resources', 'app.asar');
  const icnsPath = path.join(root, 'assets', 'icon.icns');
  const ffmpegMacPath = path.join(cacheDir, 'ffmpeg-darwin-arm64');

  if (!fs.existsSync(srcZipPath)) throw new Error(`Missing ${srcZipPath}`);
  if (!fs.existsSync(asarPath)) throw new Error(`Missing ${asarPath}`);
  if (!fs.existsSync(icnsPath)) throw new Error(`Missing ${icnsPath}`);
  if (!fs.existsSync(ffmpegMacPath)) throw new Error(`Missing ${ffmpegMacPath}`);

  const entries = await listEntries(srcZipPath);
  const srcFd = fs.openSync(srcZipPath, 'r');
  const icnsBuf = fs.readFileSync(icnsPath);
  const asarBuf = fs.readFileSync(asarPath);
  const ffmpegMacBuf = fs.readFileSync(ffmpegMacPath);

  const writer = new ZipWriter(outZipPath);
  let srcSymlinks = 0;
  let copiedCount = 0;

  try {
    for (const entry of entries) {
      const name = entry.fileName;
      if (
        !name.startsWith('Electron.app/')
        || name === 'Electron.app/Contents/Resources/default_app.asar'
        || name.startsWith('Electron.app/Contents/_CodeSignature/')
      ) {
        continue;
      }
      const newName = 'KinoWatch.app/' + name.slice('Electron.app/'.length);
      const mode = (entry.externalFileAttributes >>> 16) & 0o170000;
      const isSymlink = mode === 0o120000;
      if (isSymlink) srcSymlinks++;

      if (name === 'Electron.app/Contents/Resources/electron.icns') {
        writer.addUncompressedEntry(newName, icnsBuf, {
          versionMadeBy: entry.versionMadeBy || 0x031e,
          externalFileAttributes: entry.externalFileAttributes,
        });
      } else if (name === 'Electron.app/Contents/Info.plist') {
        const compPayload = readRawZipPayload(srcFd, entry);
        const xmlBuf = entry.compressionMethod === 8 ? zlib.inflateRawSync(compPayload) : compPayload;
        const patched = Buffer.from(patchInfoPlist(xmlBuf.toString('utf8'), ver), 'utf8');
        writer.addUncompressedEntry(newName, patched, {
          versionMadeBy: entry.versionMadeBy || 0x031e,
          externalFileAttributes: entry.externalFileAttributes,
        });
      } else {
        const rawPayload = readRawZipPayload(srcFd, entry);
        writer.writeRawEntry(newName, rawPayload, {
          method: entry.compressionMethod,
          crc: entry.crc32,
          uncompSize: entry.uncompressedSize,
          versionMadeBy: entry.versionMadeBy || 0x031e,
          externalFileAttributes: entry.externalFileAttributes,
          modTime: entry.lastModFileTime || 0,
          modDate: entry.lastModFileDate || 0x5421,
        });
      }
      copiedCount++;
    }

    writer.addUncompressedEntry('KinoWatch.app/Contents/Resources/app.asar', asarBuf, {
      versionMadeBy: 0x031e,
      externalFileAttributes: (0o100644 << 16),
    });

    writer.addUncompressedEntry('KinoWatch.app/Contents/Resources/bin/ffmpeg', ffmpegMacBuf, {
      versionMadeBy: 0x031e,
      externalFileAttributes: (0o100755 << 16),
    });

    const installCmd = [
      '#!/bin/bash',
      'set -e',
      'cd "$(dirname "$0")"',
      'if pgrep -f "/Applications/KinoWatch.app/Contents/MacOS/Electron" >/dev/null 2>&1; then',
      '  echo "Закрываю запущенный KinoWatch..."',
      '  osascript -e \'quit app "KinoWatch"\' 2>/dev/null || true',
      '  sleep 1',
      '  pkill -f "/Applications/KinoWatch.app/Contents/MacOS/Electron" 2>/dev/null || true',
      '  sleep 1',
      'fi',
      'echo "Обновление / установка KinoWatch в Программы (аккаунт, настройки и загрузки сохранятся)..."',
      'rm -rf "/Applications/KinoWatch.app"',
      'ditto "KinoWatch.app" "/Applications/KinoWatch.app"',
      'xattr -cr "/Applications/KinoWatch.app" 2>/dev/null || true',
      'if [ -f "/Applications/KinoWatch.app/Contents/Resources/bin/ffmpeg" ]; then',
      '  chmod +x "/Applications/KinoWatch.app/Contents/Resources/bin/ffmpeg"',
      '  codesign --force --sign - "/Applications/KinoWatch.app/Contents/Resources/bin/ffmpeg" 2>/dev/null || true',
      'fi',
      'codesign --force --deep --sign - "/Applications/KinoWatch.app"',
      'echo "Готово! Все данные и авторизация сохранены. Запускаю KinoWatch..."',
      'open "/Applications/KinoWatch.app"',
      '',
    ].join('\n');
    writer.addUncompressedEntry('Установить KinoWatch.command', Buffer.from(installCmd, 'utf8'), {
      versionMadeBy: 0x031e,
      externalFileAttributes: (0o100755 << 16),
    });

    writer.close();
  } finally {
    fs.closeSync(srcFd);
  }

  console.log(`MAC_ZIP_BUILT entries=${copiedCount + 3} symlinks=${srcSymlinks} size=${fs.statSync(outZipPath).size}`);
}

build().catch((err) => {
  console.error(err);
  process.exit(1);
});
