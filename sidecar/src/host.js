#!/usr/bin/env node
'use strict';

/**
 * Echo lx 边车宿主入口。
 *
 * 与 Flutter 主进程通过 stdio 上的换行分隔 JSON-RPC 2.0 通信：
 *   请求: {"jsonrpc":"2.0","id":1,"method":"ping","params":{}}
 *   响应: {"jsonrpc":"2.0","id":1,"result":{...}}
 * stdout 只走协议；日志写 stderr，并同步一份脱敏日志到
 * 数据目录 sidecar.log（超过上限轮转 sidecar.log.1）。
 *
 * 并发：请求并发处理、按 id 匹配响应，ping / platform.status /
 * platform.loginPoll 等不会被长请求堵住；只有 lx.importScript
 * 这类需要有序的方法串行加锁（导入含落盘与同名替换）。
 *
 * 方法：
 *   ping / health          健康检查
 *   lx.importScript        导入脚本 {url|filePath|code}（持久化，重启恢复）
 *   lx.validateScript      校验脚本 {scriptId}
 *   lx.listScripts         列出已导入脚本
 *   lx.resolvePlayUrl      解析播放 URL {song, quality}
 *   lx.resolveDownloadUrl  解析下载 URL {song, quality}
 *   platform.status        三家平台配置/可用/登录状态
 *   platform.search        搜索 {query, source?}（三家聚合，单家失败进 errors）
 *   platform.playlists     歌单 {source?}
 *   platform.charts       排行榜 {source?}
 *   platform.playlistDetail 歌单/榜单详情 {playlistId}
 *   platform.loginStart    登录 {source}（QQ 开浏览器 / 网易云·酷狗扫码）
 *   platform.loginPoll     登录轮询 {source, sessionId}
 *   platform.loginCancel   取消扫码登录 {source, sessionId}
 *   platform.saveCredentials 保存凭证 {source, apiKey?/appId?/privateKey?/cookie?}
 *   platform.logout        退出登录/清除凭证 {source}
 *   shutdown               先停酷狗本地服务等子进程，再优雅退出
 *
 * 安全边界（重要）：lx 脚本在 Node vm 上下文中执行，但 vm 不是
 * 安全边界——脚本与边车同进程、同权限，恶意脚本可逃逸并访问
 * 本机文件与网络。因此只能导入用户明确信任的脚本；本文件不把
 * vm 描述为隔离手段。脚本崩溃可能拖垮边车，Flutter 侧健康检查
 * 失败后自动重启边车，UI 不受影响。
 */

const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');
const readline = require('readline');
const vm = require('vm');
const { createLxApi, parseScriptMeta } = require('./lx-api');
const { createPlatformApi, sanitizeMessage } = require('./platform-api');
const { resolveDataDir } = require('./platform-store');

const dataDir = resolveDataDir();
const LOG_FILE = path.join(dataDir, 'sidecar.log');
const LOG_MAX_BYTES = 1024 * 1024;
const SCRIPT_MAX_BYTES = 2 * 1024 * 1024;
const SCRIPT_DOWNLOAD_TIMEOUT_MS = 15000;
const SCRIPT_DIR = path.join(dataDir, 'lx-scripts');
// handler 超时竞速（默认 20s；环境变量仅供测试调小）。
const RESOLVE_TIMEOUT_MS = (() => {
  const fromEnv = Number(process.env.ECHO_LX_RESOLVE_TIMEOUT_MS);
  return Number.isFinite(fromEnv) && fromEnv >= 100 && fromEnv <= 120000
    ? fromEnv
    : 20000;
})();

/** 输出脱敏：密钥类模式 + 本机路径（数据目录/home）一律抹掉。 */
function sanitizeForOutput(text, maxLength) {
  let out = String(text == null ? '' : text);
  for (const p of [dataDir, os.homedir()]) {
    if (p) out = out.split(p).join('***');
  }
  return sanitizeMessage(out, maxLength || 1000);
}

// ---------- 日志：stderr + 数据目录文件（脱敏、轮转） ----------

let logFileBytes = 0;
let logFileEnabled = false;
try {
  fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  try {
    logFileBytes = fs.statSync(LOG_FILE).size;
  } catch (_) {
    logFileBytes = 0;
  }
  logFileEnabled = true;
} catch (_) {
  logFileEnabled = false; // 数据目录不可写时只保留 stderr，不拖垮边车
}

function rotateLogIfNeeded(incomingBytes) {
  if (logFileBytes + incomingBytes <= LOG_MAX_BYTES) return;
  try {
    fs.rmSync(LOG_FILE + '.1', { force: true });
    fs.renameSync(LOG_FILE, LOG_FILE + '.1');
  } catch (_) {
    try {
      fs.truncateSync(LOG_FILE, 0);
    } catch (_) {}
  }
  logFileBytes = 0;
}

function log(...args) {
  const line =
    '[lx-sidecar] ' + sanitizeForOutput(args.map(String).join(' ')) + '\n';
  process.stderr.write(line);
  if (!logFileEnabled) return;
  try {
    const stamped = new Date().toISOString() + ' ' + line;
    rotateLogIfNeeded(Buffer.byteLength(stamped));
    fs.appendFileSync(LOG_FILE, stamped, { encoding: 'utf8', mode: 0o600 });
    logFileBytes += Buffer.byteLength(stamped);
  } catch (_) {
    logFileEnabled = false;
  }
}

// ---------- lx 脚本：导入 / 持久化 / 恢复 / 解析 ----------

/** @type {Map<string, {info: object, handler: Function|null, code: string, codeHash: string}>} */
const scripts = new Map();
let nextScriptId = 1;

// UI 音质 -> lx 脚本音质标识；已是脚本标识时原样透传。
const QUALITY_MAP = {
  standard: '128k',
  high: '320k',
  lossless: 'flac',
};
const KNOWN_SCRIPT_QUALITIES = new Set([
  '128k',
  '320k',
  'flac',
  'flac24bit',
  'hires',
  'atmos',
  'master',
]);

function mapQuality(quality) {
  const q = String(quality || 'high').trim();
  if (QUALITY_MAP[q]) return QUALITY_MAP[q];
  if (KNOWN_SCRIPT_QUALITIES.has(q)) return q;
  return '320k';
}

// 音源代码别名：UI/平台名与 lx 约定代码互认（tx=QQ、wy=网易云、kg=酷狗）。
const SOURCE_ALIASES = {
  qq: 'tx',
  tx: 'tx',
  netease: 'wy',
  wy: 'wy',
  kugou: 'kg',
  kg: 'kg',
};

function normalizeSource(source) {
  const s = String(source || '').trim().toLowerCase();
  return SOURCE_ALIASES[s] || s;
}

function assertScriptSize(byteLength) {
  if (byteLength > SCRIPT_MAX_BYTES) {
    throw new Error(
      '脚本超过大小上限（' +
        Math.round(SCRIPT_MAX_BYTES / 1024 / 1024) +
        'MB），已拒绝导入',
    );
  }
}

async function loadScriptCode(params) {
  if (params.code) {
    const code = String(params.code);
    assertScriptSize(Buffer.byteLength(code, 'utf8'));
    return code;
  }
  if (params.filePath) {
    const stat = fs.statSync(params.filePath);
    assertScriptSize(stat.size);
    return fs.readFileSync(params.filePath, 'utf8');
  }
  if (params.url) {
    const url = String(params.url);
    if (!/^https?:\/\//i.test(url)) {
      throw new Error('脚本 URL 只支持 http/https');
    }
    let res;
    try {
      res = await fetch(url, {
        signal: AbortSignal.timeout(SCRIPT_DOWNLOAD_TIMEOUT_MS),
      });
    } catch (err) {
      if (err && (err.name === 'TimeoutError' || err.name === 'AbortError')) {
        throw new Error(
          '下载脚本超时（' +
            Math.round(SCRIPT_DOWNLOAD_TIMEOUT_MS / 1000) +
            ' 秒），请检查网络后重试',
        );
      }
      throw new Error('下载脚本失败: ' + sanitizeForOutput(err.message));
    }
    if (!res.ok) throw new Error('下载脚本失败: HTTP ' + res.status);
    const declared = Number(res.headers.get('content-length'));
    if (Number.isFinite(declared)) assertScriptSize(declared);
    // 流式读取并累计大小，超限立即中止，不把超大响应全量读进内存。
    if (res.body && typeof res.body.getReader === 'function') {
      const reader = res.body.getReader();
      const chunks = [];
      let total = 0;
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        total += value.byteLength;
        if (total > SCRIPT_MAX_BYTES) {
          try {
            await reader.cancel();
          } catch (_) {}
          assertScriptSize(total);
        }
        chunks.push(Buffer.from(value));
      }
      return Buffer.concat(chunks).toString('utf8');
    }
    const text = await res.text();
    assertScriptSize(Buffer.byteLength(text, 'utf8'));
    return text;
  }
  throw new Error('importScript 需要 url / filePath / code 之一');
}

function runScript(code, info) {
  let handler = null;
  const lx = createLxApi(info, (h) => {
    handler = h;
  });
  // 注意：这只是给脚本准备的全局对象集合，不是安全隔离
  // （见文件头）；不要据此放行不可信脚本。
  const contextGlobals = {
    lx,
    console: {
      log: (...a) => log('[script]', ...a.map(String)),
      error: (...a) => log('[script:error]', ...a.map(String)),
      warn: (...a) => log('[script:warn]', ...a.map(String)),
    },
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    Buffer,
    // 不放行 require；脚本需要的宿主能力走 lx API 注入。
  };
  vm.createContext(contextGlobals);
  new vm.Script(code, { filename: info.name || 'lx-script.js' }).runInContext(
    contextGlobals,
    { timeout: 5000 },
  );
  return handler;
}

function scriptFilePaths(id) {
  // id 由本进程生成（script-<n>），仍做白名单校验防路径穿越。
  if (!/^script-\d+$/.test(id)) throw new Error('脚本 ID 不合法');
  return {
    code: path.join(SCRIPT_DIR, id + '.js'),
    meta: path.join(SCRIPT_DIR, id + '.json'),
  };
}

function atomicWriteFile(filePath, content) {
  const tmpPath =
    filePath + '.tmp-' + process.pid + '-' + crypto.randomBytes(6).toString('hex');
  const fd = fs.openSync(tmpPath, 'wx', 0o600);
  try {
    fs.writeFileSync(fd, content, 'utf8');
    fs.closeSync(fd);
    fs.renameSync(tmpPath, filePath);
  } catch (err) {
    try {
      fs.closeSync(fd);
    } catch (_) {}
    try {
      fs.rmSync(tmpPath, { force: true });
    } catch (_) {}
    throw err;
  }
}

/** 持久化到 <dataDir>/lx-scripts/<id>.js + <id>.json，重启恢复。 */
function persistScript(entry) {
  fs.mkdirSync(SCRIPT_DIR, { recursive: true, mode: 0o700 });
  const paths = scriptFilePaths(entry.info.id);
  atomicWriteFile(paths.code, entry.code);
  atomicWriteFile(
    paths.meta,
    JSON.stringify(
      {
        id: entry.info.id,
        name: entry.info.name,
        version: entry.info.version,
        author: entry.info.author,
        sources: entry.info.sources,
        codeHash: entry.codeHash,
        importedAt: new Date().toISOString(),
      },
      null,
      2,
    ) + '\n',
  );
}

function removePersistedScript(id) {
  try {
    const paths = scriptFilePaths(id);
    fs.rmSync(paths.code, { force: true });
    fs.rmSync(paths.meta, { force: true });
  } catch (_) {}
}

/** 边车启动时恢复已持久化脚本；单个损坏/超限只跳过并记录，不拖垮启动。 */
function restoreScripts() {
  let names;
  try {
    names = fs.readdirSync(SCRIPT_DIR);
  } catch (_) {
    return;
  }
  const metaFiles = names
    .filter((n) => /^script-\d+\.json$/.test(n))
    .sort(
      (a, b) =>
        Number(a.slice(7, -5)) - Number(b.slice(7, -5)),
    );
  for (const metaFile of metaFiles) {
    const id = metaFile.slice(0, -5);
    const numeric = Number(id.slice('script-'.length));
    if (Number.isFinite(numeric) && numeric >= nextScriptId) {
      nextScriptId = numeric + 1;
    }
    try {
      const paths = scriptFilePaths(id);
      const meta = JSON.parse(fs.readFileSync(paths.meta, 'utf8'));
      const stat = fs.statSync(paths.code);
      assertScriptSize(stat.size);
      const code = fs.readFileSync(paths.code, 'utf8');
      const info = {
        id,
        name: String(meta.name || '未命名脚本'),
        version: String(meta.version || ''),
        author: String(meta.author || ''),
        sources: [],
      };
      const handler = runScript(code, info);
      // 恢复时脚本通常会重新 send inited 声明 sources；
      // 没声明则回退到持久化的 sources。
      if (!info.sources.length && Array.isArray(meta.sources)) {
        info.sources = meta.sources.map(String);
      }
      scripts.set(id, {
        info,
        handler,
        code,
        codeHash: crypto.createHash('sha256').update(code).digest('hex'),
      });
      log('已恢复脚本', id, info.name, 'sources=', info.sources.join(','));
    } catch (err) {
      log(
        '恢复脚本失败，已跳过',
        id + ':',
        sanitizeForOutput((err && err.message) || String(err)),
      );
    }
  }
}

async function importScript(rawParams) {
  const params = rawParams || {};
  const code = await loadScriptCode(params);
  const codeHash = crypto.createHash('sha256').update(code).digest('hex');
  // 完全相同的脚本重复导入：直接返回已有条目，避免无限堆积。
  for (const entry of scripts.values()) {
    if (entry.codeHash === codeHash) return entry.info;
  }
  const meta = parseScriptMeta(code);
  const info = {
    id: 'script-' + nextScriptId++,
    name: meta.name || params.url || params.filePath || '未命名脚本',
    version: meta.version || '',
    author: meta.author || '',
    sources: [],
  };
  const handler = runScript(code, info);
  const entry = { info, handler, code, codeHash };
  // 同名脚本视为更新：替换旧条目（含持久化文件），避免旧版抢先解析。
  if (meta.name) {
    for (const [oldId, old] of [...scripts.entries()]) {
      if (old.info.name === meta.name) {
        scripts.delete(oldId);
        removePersistedScript(oldId);
      }
    }
  }
  scripts.set(info.id, entry);
  try {
    persistScript(entry);
  } catch (err) {
    // 落盘失败不回滚内存导入，但明确告知重启后会丢失。
    info.warning =
      '脚本已导入但持久化失败，重启应用后需要重新导入：' +
      sanitizeForOutput((err && err.message) || String(err));
    log('脚本持久化失败', info.id + ':', info.warning);
  }
  log('已导入脚本', info.id, info.name, 'sources=', info.sources.join(','));
  return info;
}

function validateScript(params) {
  const entry = scripts.get(params.scriptId);
  if (!entry) return { ok: false, message: '脚本不存在: ' + params.scriptId };
  try {
    new vm.Script(entry.code); // 语法校验
  } catch (err) {
    return {
      ok: false,
      message: '语法错误: ' + sanitizeForOutput(err.message),
    };
  }
  if (!entry.handler) {
    return { ok: false, message: '脚本未注册 request 处理器' };
  }
  return { ok: true, message: '校验通过' };
}

function withTimeout(promise, timeoutMs, label) {
  let timer = null;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(
      () =>
        reject(
          new Error(
            label +
              '超时（' +
              Math.round(timeoutMs / 1000) +
              ' 秒），已尝试下一个脚本',
          ),
        ),
      timeoutMs,
    );
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

async function resolveUrl(params, action) {
  const song = (params && params.song) || {};
  const requestedQuality = (params && params.quality) || 'high';
  const scriptQuality = mapQuality(requestedQuality);
  const songSource = normalizeSource(song.source);
  let lastError = null;
  let tried = 0;
  for (const entry of scripts.values()) {
    if (!entry.handler) continue;
    // 按脚本声明的 sources 过滤；未声明（空）时为兼容旧脚本仍尝试。
    const declared = (entry.info.sources || []).map(normalizeSource);
    if (declared.length && songSource && !declared.includes(songSource)) {
      continue;
    }
    tried += 1;
    try {
      const url = await withTimeout(
        // 包一层 async，确保同步抛错也走 catch 试下一个脚本。
        (async () =>
          entry.handler({
            source: song.source,
            action, // 'musicUrl'
            info: {
              type: scriptQuality,
              musicInfo: {
                id: song.platformSongId || song.id,
                name: song.title,
                singer: song.artist,
                albumName: song.album,
                source: song.source,
                interval: song.durationSeconds,
              },
            },
          }))(),
        RESOLVE_TIMEOUT_MS,
        '脚本解析',
      );
      const resolved =
        typeof url === 'string' && url
          ? { url, headers: {} }
          : url && typeof url.url === 'string'
            ? { url: url.url, headers: url.headers || {} }
            : null;
      if (resolved && /^https?:\/\//i.test(resolved.url)) {
        return { url: resolved.url, quality: requestedQuality, headers: resolved.headers };
      }
      lastError = new Error('脚本未返回可用直链');
    } catch (err) {
      // 一个脚本抛错/超时不放弃，继续试下一个。
      lastError = err;
      log(
        '脚本解析失败，尝试下一个',
        entry.info.id + ':',
        sanitizeForOutput((err && err.message) || String(err)),
      );
    }
  }
  if (!tried) {
    throw new Error(
      '没有支持该音源的 lx 脚本，请先导入支持此平台的脚本',
    );
  }
  throw new Error(
    'lx 脚本解析失败：' +
      sanitizeForOutput(
        (lastError && lastError.message) || '没有可用的 lx 脚本解析该歌曲',
      ),
  );
}

// ---------- 方法表与并发分发 ----------

const platformMethods = createPlatformApi({ log, dataDir });

const methods = {
  ping: async () => ({
    ok: true,
    scriptCount: scripts.size,
    message: 'lx sidecar alive',
  }),
  health: async () => methods.ping(),
  'lx.importScript': importScript,
  'lx.validateScript': async (params) => validateScript(params || {}),
  'lx.listScripts': async () => ({
    scripts: [...scripts.values()].map((e) => e.info),
  }),
  'lx.resolvePlayUrl': (params) => resolveUrl(params, 'musicUrl'),
  'lx.resolveDownloadUrl': (params) => resolveUrl(params, 'musicUrl'),
  // 平台 API（QQ/网易云/酷狗）：凭证存数据目录，酷狗本地服务由其内部管理。
  ...platformMethods,
  shutdown: async () => {
    // 先停酷狗等子进程再退出，避免孤儿进程占用端口；
    // 响应先发回，稍延迟退出确保 stdout 刷出。
    try {
      if (typeof platformMethods.shutdown === 'function') {
        platformMethods.shutdown();
      }
    } catch (err) {
      log('shutdown 清理失败:', sanitizeForOutput(err.message));
    }
    setTimeout(() => process.exit(0), 50);
    return { ok: true };
  },
};

// 仅导入脚本需要有序（落盘/同名替换/去重）；其余方法并发执行，
// ping、platform.status、platform.loginPoll 不会被长请求堵住。
const ORDERED_METHODS = new Set(['lx.importScript']);
let orderedChain = Promise.resolve();
function runOrdered(fn) {
  const run = orderedChain.then(fn, fn);
  orderedChain = run.catch(() => {});
  return run;
}

function send(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

async function handleLine(line) {
  if (!line.trim()) return;
  let req;
  try {
    req = JSON.parse(line);
  } catch (_) {
    return; // 非协议行直接忽略
  }
  const { id, method, params } = req;
  const fn = methods[method];
  if (!fn) {
    send({
      jsonrpc: '2.0',
      id,
      error: {
        code: -32601,
        message: '未知方法: ' + sanitizeForOutput(method),
      },
    });
    return;
  }
  try {
    const result = ORDERED_METHODS.has(method)
      ? await runOrdered(() => fn(params || {}))
      : await fn(params || {});
    send({ jsonrpc: '2.0', id, result });
  } catch (err) {
    // host 统一脱敏后返回，绝不把密钥/cookie/本机路径带回 UI。
    send({
      jsonrpc: '2.0',
      id,
      error: {
        code: -32000,
        message: sanitizeForOutput((err && err.message) || String(err), 500),
      },
    });
  }
}

restoreScripts();

const rl = readline.createInterface({ input: process.stdin });
rl.on('line', (line) => {
  // 并发分发：不 await 上一条请求完成。
  handleLine(line).catch((err) =>
    log('处理请求失败', sanitizeForOutput((err && err.message) || String(err))),
  );
});
rl.on('close', () => {
  try {
    if (typeof platformMethods.shutdown === 'function') {
      platformMethods.shutdown();
    }
  } catch (_) {}
  process.exit(0);
});

log('lx sidecar started, pid=' + process.pid);
