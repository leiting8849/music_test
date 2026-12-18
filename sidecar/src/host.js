#!/usr/bin/env node
'use strict';

/**
 * Echo lx 边车宿主入口。
 *
 * 与 Flutter 主进程通过 stdio 上的换行分隔 JSON-RPC 2.0 通信：
 *   请求: {"jsonrpc":"2.0","id":1,"method":"ping","params":{}}
 *   响应: {"jsonrpc":"2.0","id":1,"result":{...}}
 * 日志一律写 stderr，stdout 只走协议，避免污染通道。
 *
 * 方法：
 *   ping / health          健康检查
 *   lx.importScript        导入脚本 {url|filePath|code}
 *   lx.validateScript      校验脚本 {scriptId}
 *   lx.listScripts         列出已导入脚本
 *   lx.resolvePlayUrl      解析播放 URL {song, quality}
 *   lx.resolveDownloadUrl  解析下载 URL {song, quality}
 *   shutdown               优雅退出
 *
 * 脚本在 vm 沙箱中执行；脚本崩溃只影响本进程，
 * Flutter 侧健康检查失败后自动重启边车，UI 不受影响。
 */

const fs = require('fs');
const readline = require('readline');
const vm = require('vm');
const { createLxApi, parseScriptMeta } = require('./lx-api');

function log(...args) {
  process.stderr.write('[lx-sidecar] ' + args.join(' ') + '\n');
}

/** @type {Map<string, {info: object, handler: Function|null, code: string}>} */
const scripts = new Map();
let nextScriptId = 1;

async function loadScriptCode(params) {
  if (params.code) return params.code;
  if (params.filePath) return fs.readFileSync(params.filePath, 'utf8');
  if (params.url) {
    const res = await fetch(params.url);
    if (!res.ok) throw new Error('下载脚本失败: HTTP ' + res.status);
    return res.text();
  }
  throw new Error('importScript 需要 url / filePath / code 之一');
}

function runScript(code, info) {
  let handler = null;
  const lx = createLxApi(info, (h) => {
    handler = h;
  });
  const sandbox = {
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
    // 注意：骨架阶段不放行 require，真实脚本需要时
    // 按白名单（crypto/http/https/zlib 等）逐步开放。
  };
  vm.createContext(sandbox);
  new vm.Script(code, { filename: info.name || 'lx-script.js' }).runInContext(
    sandbox,
    { timeout: 5000 },
  );
  return handler;
}

async function importScript(params) {
  const code = await loadScriptCode(params);
  const meta = parseScriptMeta(code);
  const info = {
    id: 'script-' + nextScriptId++,
    name: meta.name || params.url || params.filePath || '未命名脚本',
    version: meta.version || '',
    author: meta.author || '',
    sources: [],
  };
  const handler = runScript(code, info);
  scripts.set(info.id, { info, handler, code });
  log('已导入脚本', info.id, info.name, 'sources=', info.sources.join(','));
  return info;
}

function validateScript(params) {
  const entry = scripts.get(params.scriptId);
  if (!entry) return { ok: false, message: '脚本不存在: ' + params.scriptId };
  try {
    new vm.Script(entry.code); // 语法校验
  } catch (err) {
    return { ok: false, message: '语法错误: ' + err.message };
  }
  if (!entry.handler) {
    return { ok: false, message: '脚本未注册 request 处理器' };
  }
  return { ok: true, message: '校验通过' };
}

async function resolveUrl(params, action) {
  const song = params.song || {};
  const quality = params.quality || 'high';
  // 找第一个注册了 handler 的脚本来解析。
  for (const entry of scripts.values()) {
    if (!entry.handler) continue;
    const url = await entry.handler({
      source: song.source,
      action, // 'musicUrl'
      info: {
        type: quality,
        musicInfo: {
          id: song.platformSongId || song.id,
          name: song.title,
          singer: song.artist,
          albumName: song.album,
          source: song.source,
          interval: song.durationSeconds,
        },
      },
    });
    if (typeof url === 'string' && url) {
      return { url, quality, headers: {} };
    }
    if (url && typeof url.url === 'string') {
      return { url: url.url, quality, headers: url.headers || {} };
    }
  }
  throw new Error('没有可用的 lx 脚本解析该歌曲，请先导入脚本');
}

const methods = {
  ping: async () => ({
    ok: true,
    scriptCount: scripts.size,
    message: 'lx sidecar alive',
  }),
  health: async () => methods.ping(),
  'lx.importScript': importScript,
  'lx.validateScript': async (params) => validateScript(params),
  'lx.listScripts': async () => ({
    scripts: [...scripts.values()].map((e) => e.info),
  }),
  'lx.resolvePlayUrl': (params) => resolveUrl(params, 'musicUrl'),
  'lx.resolveDownloadUrl': (params) => resolveUrl(params, 'musicUrl'),
  shutdown: async () => {
    setTimeout(() => process.exit(0), 10);
    return { ok: true };
  },
};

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
      error: { code: -32601, message: '未知方法: ' + method },
    });
    return;
  }
  try {
    const result = await fn(params || {});
    send({ jsonrpc: '2.0', id, result });
  } catch (err) {
    send({
      jsonrpc: '2.0',
      id,
      error: { code: -32000, message: String((err && err.message) || err) },
    });
  }
}

const rl = readline.createInterface({ input: process.stdin });
// 串行处理请求：导入脚本未完成时，后续校验/解析不能抢先执行。
let queue = Promise.resolve();
rl.on('line', (line) => {
  queue = queue
      .then(() => handleLine(line))
      .catch((err) => log('处理请求失败', String(err)));
});
rl.on('close', () => process.exit(0));

log('lx sidecar started, pid=' + process.pid);
