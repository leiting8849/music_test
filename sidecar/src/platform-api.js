'use strict';

/**
 * 平台 API（v0.2）：QQ音乐 / 网易云音乐 / 酷狗音乐接入边车。
 *
 * 通道（均参考旧版 echo-music-desktop 的适配器实现）：
 * - QQ音乐：官方 Agent Gateway，POST https://a.y.qq.com{path}，
 *   Authorization: Bearer <API Key>，body {params, comm:{skill_version}}。
 *   API Key 由用户在浏览器登录开放平台页面获取后回填保存。
 * - 网易云：官方 @music163/ncm-cli（随边车依赖打包），appId/privateKey
 *   经 `config set` 写入隔离 HOME（<dataDir>/netease-home），扫码登录
 *   `login --background --output json` + 轮询 `login --check`。
 *   仅面向已通过网易云开放平台审核的用户，未审核只能手动兜底说明。
 * - 酷狗：非官方开源组件 MakcRe/KuGouMusicApi vendoring 在
 *   sidecar/vendor/kugou-api/app.js（ECHO_KUGOU_VENDOR 可覆盖），
 *   边车自动拉起为 127.0.0.1 随机端口本地服务，扫码登录拿 cookie。
 *
 * 统一模型（与 Flutter lib/domain/models.dart 对齐）：
 *   Song     {id:'qq:xxx', title, artist, album, durationSeconds,
 *             source:'qq'|'netease'|'kugou', coverUrl, platformSongId}
 *   Playlist {id:'qq:123', title, subtitle, source, coverUrl,
 *             songCount, description}（排行榜也用此形态）
 *
 * 约定：search/playlists/charts 未配置或单家失败时不抛错，
 * 在 errors 里按平台说明，其余平台结果照常返回；子请求部分
 * 成功时保留成功部分并以 warning 说明失败部分。
 * login/save/logout/playlistDetail 可抛错（host 转 JSON-RPC error）。
 * 业务请求确认登录过期（酷狗 error_code 152、网易云登录失效
 * 文案、QQ HTTP 401/403）时回写 loggedIn=false 并提示重新登录；
 * 普通网络/超时错误不误判为过期。
 * 所有网络请求带超时，错误信息脱敏，绝不回显/打印 key 与 cookie；
 * 子进程环境只透传白名单变量，不整表透传 process.env。
 */

const { spawn } = require('child_process');
const crypto = require('crypto');
const fs = require('fs');
const net = require('net');
const path = require('path');
const { createPlatformStore, PLATFORMS } = require('./platform-store');

const QQ_BASE_URL = 'https://a.y.qq.com';
const QQ_SKILL_VERSION = '0.0.4';
const QQ_LOGIN_URL = 'https://y.qq.com/n/ryqq_v2/qqmusic_skills';
const NETEASE_CONSOLE_URL = 'https://music.163.com/st/developer/console';
const HTTP_TIMEOUT_MS = 15000;
const CLI_TIMEOUT_MS = 30000;

const SOURCE_LABEL = { qq: 'QQ音乐', netease: '网易云音乐', kugou: '酷狗音乐' };

// ---------- 通用小工具（防御式解析 + 脱敏，移植自旧版 adapter-core） ----------

class PlatformError extends Error {
  constructor(message, code) {
    super(message);
    this.name = 'PlatformError';
    this.code = code;
  }
}

/** 脱敏：去掉疑似密钥长串、Bearer token、key/token/cookie 等键值，截断长度。 */
function sanitizeMessage(text, maxLength) {
  return String(text == null ? '' : text)
    .replace(
      /-----BEGIN [^-]*PRIVATE KEY-----[\s\S]*?(?:-----END [^-]*PRIVATE KEY-----|$)/g,
      '***',
    )
    .replace(/Bearer\s+[A-Za-z0-9._\-+/=]+/gi, 'Bearer ***')
    .replace(/qmk-[A-Za-z0-9\-_]+/g, 'qmk-***')
    .replace(
      /((?:key|token|secret|privateKey|appSecret|apiKey|cookie|userid|dfid|password|passwd|authorization|auth|session)\s*[:=]\s*)[^\s"',&;]+/gi,
      '$1***',
    )
    .replace(
      /([?&](?:key|token|secret|apiKey|cookie|password|auth|session)=)[^&\s"']+/gi,
      '$1***',
    )
    .replace(/[A-Za-z0-9+/=_-]{48,}/g, '***')
    .slice(0, maxLength || 300);
}

function asRecord(value) {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value
    : {};
}
function asArray(value) {
  return Array.isArray(value) ? value : [];
}
function asString(value) {
  if (typeof value === 'string') return value;
  if (typeof value === 'number' && Number.isFinite(value)) return String(value);
  return '';
}
function asNumber(value) {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string') {
    const n = Number(value);
    if (Number.isFinite(n)) return n;
  }
  return 0;
}
function firstString(record, keys) {
  for (const key of keys) {
    const v = asString(record[key]);
    if (v) return v;
  }
  return '';
}
function firstNumber(record, keys) {
  for (const key of keys) {
    const v = asNumber(record[key]);
    if (v) return v;
  }
  return 0;
}
function stripHtml(text) {
  return String(text || '')
    .replace(/<[^>]*>/g, '')
    .trim();
}

/** 封面 URL 规范化：http 升级 https、酷狗 {size} 占位、网易云尺寸参数。 */
function normalizeCoverUrl(raw, source) {
  let url = String(raw || '').trim();
  if (!url) return null;
  url = url.split('{size}').join('400');
  if (url.startsWith('//')) url = 'https:' + url;
  else if (/^http:\/\//i.test(url)) url = 'https://' + url.slice(7);
  if (!/^https:\/\//i.test(url)) return null;
  if (source === 'netease' && !/[?&]param=/.test(url)) {
    url += (url.includes('?') ? '&' : '?') + 'param=400y400';
  }
  return url;
}

function qqAlbumCoverUrl(albumMid) {
  const mid = String(albumMid || '').trim();
  if (!mid || !/^[A-Za-z0-9_-]+$/.test(mid)) return null;
  return 'https://y.qq.com/music/photo_new/T002R300x300M000' + mid + '.jpg';
}

/** 带超时的 fetch JSON；网络/超时错误包装为脱敏 PlatformError。 */
async function fetchJson(url, init, timeoutMs) {
  let res;
  try {
    res = await fetch(url, {
      ...(init || {}),
      signal: AbortSignal.timeout(timeoutMs || HTTP_TIMEOUT_MS),
    });
  } catch (err) {
    if (err && (err.name === 'TimeoutError' || err.name === 'AbortError')) {
      throw new PlatformError(
        '请求超时（' +
          Math.round((timeoutMs || HTTP_TIMEOUT_MS) / 1000) +
          ' 秒），请检查网络后重试',
      );
    }
    const cause = (err && err.cause) || {};
    const causeCode = String(cause.code || (err && err.code) || '');
    const wrapped = new PlatformError(
      sanitizeMessage(
        ((err && err.message) || String(err)) +
          (causeCode ? ' (' + causeCode + ')' : ''),
      ),
    );
    // 标记连接类失败（本地服务未起/被杀等），供酷狗重启重试判断；
    // DNS/超时不算连接类，避免把上游网络问题误判为本地服务故障。
    wrapped.isConnectionError =
      ['ECONNREFUSED', 'ECONNRESET', 'EPIPE', 'UND_ERR_SOCKET'].includes(
        causeCode,
      ) || /fetch failed|socket hang up/i.test(String((err && err.message) || ''));
    throw wrapped;
  }
  const text = await res.text().catch(() => '');
  let body = null;
  try {
    body = text ? JSON.parse(text) : null;
  } catch (_) {
    body = null;
  }
  return { status: res.status, body };
}

function dedupeById(items) {
  const seen = new Set();
  return items.filter((item) => {
    if (!item || seen.has(item.id)) return false;
    seen.add(item.id);
    return true;
  });
}

function assertSource(source) {
  if (!PLATFORMS.includes(source)) {
    throw new PlatformError(
      '未知平台: ' + sanitizeMessage(source) + '（应为 qq / netease / kugou）',
    );
  }
  return source;
}

/** 聚合目标：传了 source 只查一家，否则三家。 */
function targetSources(params) {
  if (params && params.source) return [assertSource(params.source)];
  return PLATFORMS.slice();
}

/** qrcode 为可选依赖：把二维码内容转 dataURL，失败降级为 null。 */
async function qrDataUrl(content) {
  if (!content) return null;
  try {
    const QRCode = require('qrcode');
    return await QRCode.toDataURL(content, { width: 320, margin: 2 });
  } catch (_) {
    return null;
  }
}

/**
 * 子进程环境白名单：只透传运行必需项（PATH/HOME/USERPROFILE/
 * APPDATA/TEMP/SystemRoot 等），不整表透传 process.env，
 * 避免把宿主环境里的无关密钥交给酷狗/ncm-cli 等子进程。
 * extra 中的键覆盖白名单（如隔离 HOME、酷狗 PORT）。
 */
const CHILD_ENV_KEYS = [
  'PATH',
  'Path',
  'HOME',
  'USERPROFILE',
  'APPDATA',
  'LOCALAPPDATA',
  'TEMP',
  'TMP',
  'SystemRoot',
  'SYSTEMROOT',
  'windir',
  'ComSpec',
  'COMSPEC',
  'ProgramFiles',
  'ProgramFiles(x86)',
  'ProgramData',
  'PATHEXT',
  'HOMEDRIVE',
  'HOMEPATH',
  'USERNAME',
  'USER',
  'LOGNAME',
  'SHELL',
  'LANG',
  'LC_ALL',
  'TZ',
  'NUMBER_OF_PROCESSORS',
  'PROCESSOR_ARCHITECTURE',
  'OS',
  'XDG_CONFIG_HOME',
  'XDG_DATA_HOME',
  'XDG_CACHE_HOME',
];

function childEnv(extra) {
  const env = {};
  for (const key of CHILD_ENV_KEYS) {
    if (process.env[key] !== undefined) env[key] = process.env[key];
  }
  return { ...env, ...(extra || {}) };
}

/**
 * 用系统默认浏览器打开 URL；ECHO_NO_OPEN_BROWSER=1 跳过（测试用）。
 * 返回是否已发起打开；失败时调用方必须在 message 里给出 URL 兜底。
 */
function openBrowser(url, log) {
  if (process.env.ECHO_NO_OPEN_BROWSER === '1') return false;
  try {
    let cmd;
    let args;
    if (process.platform === 'win32') {
      // URL 为本文件内常量（无 & 等 shell 元字符）；start 的第一个引号参数是窗口标题。
      cmd = process.env.ComSpec || 'cmd.exe';
      args = ['/c', 'start', '', url];
    } else if (process.platform === 'darwin') {
      cmd = 'open';
      args = [url];
    } else {
      cmd = 'xdg-open';
      args = [url];
    }
    const child = spawn(cmd, args, {
      detached: true,
      stdio: 'ignore',
      env: childEnv(),
    });
    child.on('error', () => {});
    child.unref();
    return true;
  } catch (err) {
    log('打开浏览器失败（已返回 URL 兜底）:', sanitizeMessage(err.message));
    return false;
  }
}

// ---------- QQ音乐（官方 Agent Gateway） ----------

function mapQqSong(raw) {
  const r = asRecord(raw);
  const songMid = firstString(r, ['songMid', 'songmid', 'mid']);
  const title = firstString(r, ['songName', 'name', 'title']);
  if (!songMid || !title) return null;
  const albumMid = firstString(r, ['albumMid', 'albummid', 'album_mid']);
  return {
    id: 'qq:' + songMid,
    title,
    artist: firstString(r, ['singerName', 'singer', 'artist']),
    album: firstString(r, ['albumName', 'album']),
    // 官方回包通常无时长字段，如实给 0，不编造。
    durationSeconds: firstNumber(r, ['duration', 'interval', 'durationSec']),
    source: 'qq',
    coverUrl:
      normalizeCoverUrl(
        firstString(r, ['picUrl', 'coverUrl', 'albumPic']),
        'qq',
      ) || qqAlbumCoverUrl(albumMid),
    platformSongId: songMid,
  };
}

function mapQqPlaylist(raw, subtitle) {
  const r = asRecord(raw);
  const dissId = firstString(r, ['dissId', 'dissid', 'id']);
  const title = firstString(r, ['dissName', 'name', 'title']);
  if (!dissId || !title) return null;
  const creator = firstString(r, ['creatorName', 'creator', 'nick']);
  return {
    id: 'qq:' + dissId,
    title,
    subtitle: subtitle || creator || 'QQ音乐歌单',
    source: 'qq',
    coverUrl: normalizeCoverUrl(
      firstString(r, ['picUrl', 'coverUrl', 'logo']),
      'qq',
    ),
    songCount: firstNumber(r, ['totalNum', 'songNum', 'songCount', 'total']),
    description: firstString(r, ['dissDesc', 'desc', 'description']),
  };
}

function mapQqSongs(list) {
  return asArray(list).map(mapQqSong).filter(Boolean);
}

function createQqClient(store) {
  function apiKey() {
    const key = (store.getPlatform('qq').apiKey || '').trim();
    if (!key) {
      throw new PlatformError(
        'QQ音乐尚未配置 API Key：请先登录获取 Key 并保存后重试',
      );
    }
    return key;
  }

  async function call(apiPath, params) {
    const { status, body } = await fetchJson(QQ_BASE_URL + apiPath, {
      method: 'POST',
      headers: {
        Authorization: 'Bearer ' + apiKey(),
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        params: params || {},
        comm: { skill_version: QQ_SKILL_VERSION },
      }),
    });
    const record = asRecord(body);
    const code =
      record.code ?? record.errCode ?? record.errcode ?? record.ret;
    const message = sanitizeMessage(
      firstString(record, ['message', 'msg', 'errMsg', 'errmsg']) ||
        '接口返回异常',
    );
    if (status < 200 || status >= 300) {
      const err = new PlatformError(
        'QQ音乐接口请求失败：' + message,
        typeof code === 'number' || typeof code === 'string' ? code : status,
      );
      // 保留 HTTP 状态供登录过期判断（401/403），不被业务 code 掩盖。
      err.status = status;
      throw err;
    }
    if (code !== undefined && code !== 0 && code !== '0') {
      const err = new PlatformError('QQ音乐接口请求失败：' + message, code);
      err.status = status;
      throw err;
    }
    if (!body || typeof body !== 'object') {
      throw new PlatformError('QQ音乐接口返回了无法解析的数据');
    }
    return record;
  }

  return {
    async search(query) {
      // 串行请求，尊重官方 QPS 限制：先歌曲（type=0），再歌单（type=2）。
      const songRes = await call('/discover/search', {
        keyword: query,
        type: '0',
        page: 0,
      });
      const songs = mapQqSongs(songRes.songs);
      let playlists = [];
      try {
        const plRes = await call('/discover/search', {
          keyword: query,
          type: '2',
          page: 0,
        });
        playlists = asArray(plRes.playlists)
          .map((p) => mapQqPlaylist(p))
          .filter(Boolean);
      } catch (_) {
        /* 歌单搜索失败不影响歌曲结果 */
      }
      return { songs, playlists };
    },

    async playlists() {
      const res = await call('/discover/ai-playlists', { reqType: 'all' });
      const playlists = asArray(res.playlists)
        .map((p) => mapQqPlaylist(p, 'QQ音乐 AI 歌单'))
        .filter(Boolean);
      // 每日推荐作为一张特殊歌单置顶（详情走 /discover/daily-mix）。
      playlists.unshift({
        id: 'qq:daily-mix',
        title: '每日推荐 · 30首',
        subtitle: 'QQ音乐每日推荐',
        source: 'qq',
        coverUrl: null,
        songCount: 30,
        description: 'QQ音乐每日个性化推荐',
      });
      return { playlists };
    },

    async charts() {
      // 只取分组榜单列表，不拉详情，避免慢；点开时走 playlistDetail。
      const res = await call('/charts', {});
      const charts = [];
      for (const groupRaw of asArray(res.groupList)) {
        const group = asRecord(groupRaw);
        const groupName = asString(group.groupName);
        for (const topRaw of asArray(group.groupTopList)) {
          const top = asRecord(topRaw);
          const topId = asString(top.topId);
          const topName = asString(top.topName);
          if (!topId || !topName) continue;
          charts.push({
            id: 'qq:chart:' + topId,
            title: topName,
            subtitle: (groupName ? groupName + ' · ' : '') + 'QQ音乐排行榜',
            source: 'qq',
            coverUrl: normalizeCoverUrl(
              firstString(top, ['picUrl', 'coverUrl', 'logo', 'topPic']),
              'qq',
            ),
            songCount: firstNumber(top, ['totalNum', 'songNum', 'songCount']),
            description: groupName,
          });
        }
      }
      return { playlists: charts };
    },

    async playlistDetail(rawId) {
      if (rawId === 'daily-mix') {
        const res = await call('/discover/daily-mix', {});
        const songs = mapQqSongs(res.songlist);
        return {
          playlist: {
            id: 'qq:daily-mix',
            title: '每日推荐 · 30首',
            subtitle: 'QQ音乐每日推荐',
            source: 'qq',
            coverUrl: null,
            songCount: songs.length,
            description: 'QQ音乐每日个性化推荐',
          },
          songs,
        };
      }
      if (rawId.startsWith('chart:')) {
        const topId = Number(rawId.slice('chart:'.length));
        if (!Number.isFinite(topId) || topId <= 0) {
          throw new PlatformError(
            'QQ音乐榜单 ID 不合法：' + sanitizeMessage(rawId),
          );
        }
        const songs = [];
        let head = {};
        for (let page = 0; page < 5; page += 1) {
          const res = await call('/charts/detail', { topId, page });
          if (page === 0) head = res;
          songs.push(...mapQqSongs(res.trackList));
          if (res.hasMore !== true) break;
        }
        return {
          playlist: {
            id: 'qq:chart:' + topId,
            title: asString(head.topName) || 'QQ音乐排行榜',
            subtitle: 'QQ音乐排行榜',
            source: 'qq',
            coverUrl: normalizeCoverUrl(
              firstString(head, ['picUrl', 'coverUrl', 'logo']),
              'qq',
            ),
            songCount: songs.length,
            description: asString(head.topDesc),
          },
          songs,
        };
      }
      const dissId = Number(rawId);
      if (!Number.isFinite(dissId) || dissId <= 0) {
        throw new PlatformError(
          'QQ音乐歌单 ID 不合法：' + sanitizeMessage(rawId),
        );
      }
      // 分页拉取（hasMore 判断结束），最多 10 页防止异常回包死循环。
      const songs = [];
      let head = {};
      for (let page = 0; page < 10; page += 1) {
        const res = await call('/playlists/detail', { dissId, page });
        if (page === 0) head = res;
        songs.push(...mapQqSongs(res.trackList));
        if (res.hasMore !== true) break;
      }
      const playlist = mapQqPlaylist({
        dissId: head.dissId ?? dissId,
        dissName: head.dissName,
        desc: head.desc,
        picUrl: head.picUrl,
        totalNum: head.totalNum,
      }) || {
        id: 'qq:' + rawId,
        title: 'QQ音乐歌单',
        subtitle: 'QQ音乐歌单',
        source: 'qq',
        coverUrl: null,
        songCount: songs.length,
        description: '',
      };
      if (!playlist.songCount) playlist.songCount = songs.length;
      return { playlist, songs };
    },
  };
}

// ---------- 网易云（官方 @music163/ncm-cli） ----------

/** 从 CLI 输出中提取 JSON（容忍前后有提示行）。 */
function parseCliJson(stdout) {
  const text = String(stdout || '').trim();
  if (!text) {
    throw new PlatformError('网易云无响应，请确认已扫码登录后重试');
  }
  try {
    return JSON.parse(text);
  } catch (_) {
    const starts = ['{', '[']
      .map((c) => text.indexOf(c))
      .filter((i) => i !== -1);
    const start = starts.length ? Math.min(...starts) : -1;
    const end = Math.max(text.lastIndexOf('}'), text.lastIndexOf(']'));
    if (start !== -1 && end > start) {
      try {
        return JSON.parse(text.slice(start, end + 1));
      } catch (_) {
        /* fallthrough */
      }
    }
    throw new PlatformError(
      '网易云响应无法解析：' + sanitizeMessage(text),
    );
  }
}

function isNeteaseSongLike(r) {
  const name = firstString(r, ['name', 'title', 'songName']);
  const id = firstString(r, ['id', 'encryptedId', 'encrypted_id']);
  return Boolean(
    name &&
      id &&
      (Array.isArray(r.artists) ||
        r.duration !== undefined ||
        r.durationMs !== undefined ||
        r.album !== undefined),
  );
}

function isNeteasePlaylistLike(r) {
  const name = firstString(r, ['name', 'title', 'playlistName']);
  const id = firstString(r, ['id', 'encryptedId', 'encrypted_id', 'playlistId']);
  return Boolean(
    name &&
      id &&
      !isNeteaseSongLike(r) &&
      (r.trackCount !== undefined ||
        r.songCount !== undefined ||
        r.coverImgUrl !== undefined ||
        r.creator !== undefined ||
        r.playCount !== undefined),
  );
}

/** 递归收集满足条件的对象（CLI 回包结构未公开文档化，防御式深挖）。 */
function collectRecords(value, pred, out, depth) {
  const d = depth || 0;
  if (d > 6 || out.length > 500) return;
  if (Array.isArray(value)) {
    for (const item of value) collectRecords(item, pred, out, d + 1);
    return;
  }
  if (value && typeof value === 'object') {
    if (pred(value)) {
      out.push(value);
      return; // 命中后不再深挖子字段，避免把专辑/歌手误收
    }
    for (const v of Object.values(value)) {
      collectRecords(v, pred, out, d + 1);
    }
  }
}

function mapNeteaseSong(raw) {
  const r = asRecord(raw);
  const encryptedId = firstString(r, ['encryptedId', 'encrypted_id', 'id']);
  const title = firstString(r, ['name', 'title', 'songName']);
  if (!encryptedId || !title) return null;
  const artists = asArray(r.artists)
    .map((a) =>
      typeof a === 'string'
        ? a
        : firstString(asRecord(a), ['name', 'artistName']),
    )
    .filter(Boolean);
  const albumRecord = asRecord(r.album);
  const durationRaw = firstNumber(r, ['durationMs', 'duration']);
  // CLI duration 为毫秒（如 298293）；小于 10000 视为秒。
  const durationSeconds =
    durationRaw > 0 && durationRaw < 10000
      ? durationRaw
      : Math.round(durationRaw / 1000);
  return {
    id: 'netease:' + encryptedId,
    title,
    artist: artists.join(' / '),
    album:
      firstString(albumRecord, ['name', 'albumName']) ||
      firstString(r, ['albumName']),
    durationSeconds,
    source: 'netease',
    coverUrl: normalizeCoverUrl(
      firstString(r, ['coverImgUrl', 'picUrl', 'coverUrl']) ||
        firstString(albumRecord, ['picUrl', 'coverImgUrl', 'coverUrl']),
      'netease',
    ),
    platformSongId: encryptedId,
  };
}

function mapNeteasePlaylist(raw, subtitle) {
  const r = asRecord(raw);
  const encryptedId = firstString(r, [
    'encryptedId',
    'encrypted_id',
    'id',
    'playlistId',
  ]);
  const title = firstString(r, ['name', 'title', 'playlistName']);
  if (!encryptedId || !title) return null;
  const creator =
    firstString(asRecord(r.creator), ['nickname', 'name']) ||
    firstString(r, ['creatorName', 'nickname']);
  return {
    id: 'netease:' + encryptedId,
    title,
    subtitle: subtitle || creator || '网易云歌单',
    source: 'netease',
    coverUrl: normalizeCoverUrl(
      firstString(r, ['coverImgUrl', 'picUrl', 'coverUrl']),
      'netease',
    ),
    songCount: firstNumber(r, ['trackCount', 'songCount', 'total', 'count']),
    description: firstString(r, ['description', 'desc']),
  };
}

function extractNeteaseSongs(payload) {
  const found = [];
  collectRecords(payload, isNeteaseSongLike, found);
  return dedupeById(found.map(mapNeteaseSong).filter(Boolean));
}

function extractNeteasePlaylists(payload, subtitle) {
  const found = [];
  collectRecords(payload, isNeteasePlaylistLike, found);
  return dedupeById(
    found.map((p) => mapNeteasePlaylist(p, subtitle)).filter(Boolean),
  );
}

/** 解析 `login --background --output json`：{qrCodeUrl, clickableUrl}。 */
function parseNeteaseBackgroundLogin(text) {
  const raw = String(text || '').trim();
  if (!raw) return null;
  try {
    const start = raw.indexOf('{');
    const end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    const obj = JSON.parse(raw.slice(start, end + 1));
    if (!obj || typeof obj.qrCodeUrl !== 'string' || !obj.qrCodeUrl) {
      return null;
    }
    return {
      qrCodeUrl: obj.qrCodeUrl,
      clickableUrl:
        typeof obj.clickableUrl === 'string' ? obj.clickableUrl : null,
    };
  } catch (_) {
    return null;
  }
}

/** 判断 `login --check` 输出：true 已登录 / false 未登录 / null 无法判断。 */
function parseNeteaseLoginCheck(text) {
  const raw = String(text || '').trim();
  if (!raw) return null;
  try {
    const start = raw.indexOf('{');
    const end = raw.lastIndexOf('}');
    if (start >= 0 && end > start) {
      const obj = JSON.parse(raw.slice(start, end + 1));
      if (obj.success === true || obj.loggedIn === true || obj.isLogin === true)
        return true;
      if (
        obj.success === false ||
        obj.loggedIn === false ||
        obj.isLogin === false
      )
        return false;
      const msg = typeof obj.message === 'string' ? obj.message : '';
      if (/已登录|登录成功/.test(msg)) return true;
      if (/未登录|请先登录|登录过期|重新登录/.test(msg)) return false;
    }
  } catch (_) {
    /* 落到文本判断 */
  }
  if (/已登录|登录成功/.test(raw)) return true;
  if (/未登录|请先登录|登录过期|重新登录/.test(raw)) return false;
  return null;
}

function createNeteaseClient(store, log) {
  const homeDir = path.join(store.dataDir, 'netease-home');

  /**
   * CLI 入口解析：ECHO_NCM_CLI 优先，其次随边车打包的
   * sidecar/node_modules/@music163/ncm-cli/dist/index.js。
   * 一律用 process.execPath + 参数数组执行（不经 shell，
   * Windows 下也无参数引用/注入问题；旧版走 .cmd shim 才需要逐个加引号）。
   */
  function entryPath() {
    const fromEnv = (process.env.ECHO_NCM_CLI || '').trim();
    if (fromEnv) return fs.existsSync(fromEnv) ? fromEnv : null;
    const bundled = path.join(
      __dirname,
      '..',
      'node_modules',
      '@music163',
      'ncm-cli',
      'dist',
      'index.js',
    );
    return fs.existsSync(bundled) ? bundled : null;
  }

  function cliEnv() {
    // 隔离 HOME/USERPROFILE 到数据目录，CLI 配置与登录态不污染用户系统目录。
    fs.mkdirSync(path.join(homeDir, 'AppData', 'Roaming'), {
      recursive: true,
    });
    fs.mkdirSync(path.join(homeDir, 'AppData', 'Local'), { recursive: true });
    // 白名单 env + 隔离 HOME 覆盖，不整表透传 process.env。
    return childEnv({
      HOME: homeDir,
      USERPROFILE: homeDir,
      APPDATA: path.join(homeDir, 'AppData', 'Roaming'),
      LOCALAPPDATA: path.join(homeDir, 'AppData', 'Local'),
      XDG_CONFIG_HOME: path.join(homeDir, '.config'),
      XDG_DATA_HOME: path.join(homeDir, '.local', 'share'),
    });
  }

  /** 运行一条 CLI 命令；非零退出抛脱敏错误，超时杀进程。 */
  function run(args, timeoutMs) {
    return new Promise((resolve, reject) => {
      const entry = entryPath();
      if (!entry) {
        reject(
          new PlatformError(
            '网易云内置组件未打包（@music163/ncm-cli 缺失），网易云功能暂不可用',
          ),
        );
        return;
      }
      let env;
      try {
        env = cliEnv();
      } catch (err) {
        reject(new PlatformError('网易云数据目录不可写：' + sanitizeMessage(err.message)));
        return;
      }
      const child = spawn(process.execPath, [entry, ...args], {
        cwd: homeDir,
        env,
        stdio: ['ignore', 'pipe', 'pipe'],
        windowsHide: true,
      });
      let stdout = '';
      let stderr = '';
      const cap = 8 * 1024 * 1024;
      const timer = setTimeout(() => {
        try {
          child.kill();
        } catch (_) {}
        reject(new PlatformError('网易云请求超时，请检查网络后重试'));
      }, timeoutMs || CLI_TIMEOUT_MS);
      child.stdout.on('data', (c) => {
        if (stdout.length < cap) stdout += c.toString();
      });
      child.stderr.on('data', (c) => {
        if (stderr.length < cap) stderr += c.toString();
      });
      child.on('error', (err) => {
        clearTimeout(timer);
        reject(
          new PlatformError(
            '网易云内置组件启动失败：' + sanitizeMessage(err.message),
          ),
        );
      });
      child.on('close', (code) => {
        clearTimeout(timer);
        if (code === 0) {
          resolve({ stdout, stderr });
        } else {
          const detail = sanitizeMessage((stderr || stdout).trim());
          reject(
            new PlatformError(
              detail || '网易云请求失败，请确认已扫码登录',
            ),
          );
        }
      });
    });
  }

  /** 业务命令：统一附加 --userInput 与 --output json，校验错误信封。 */
  async function runJson(args, userInput) {
    const { stdout } = await run([
      ...args,
      '--userInput',
      userInput,
      '--output',
      'json',
    ]);
    const payload = parseCliJson(stdout);
    const record = asRecord(payload);
    const code = record.code;
    if (
      record.success === false ||
      (typeof code === 'number' && code !== 200)
    ) {
      throw new PlatformError(
        sanitizeMessage(
          asString(record.message) ||
            '网易云接口返回失败，请确认已扫码登录',
        ),
        typeof code === 'number' || typeof code === 'string' ? code : undefined,
      );
    }
    return payload;
  }

  function credentials() {
    const creds = store.getPlatform('netease');
    return {
      appId: (creds.appId || '').trim(),
      privateKey: (creds.privateKey || '').trim(),
      loggedIn: creds.loggedIn === true,
    };
  }

  function requireConfigured() {
    const creds = credentials();
    if (!creds.appId || !creds.privateKey) {
      throw new PlatformError(
        '网易云尚未配置 appId/privateKey：需已通过网易云开放平台审核的用户在开发者控制台获取后填入',
      );
    }
    return creds;
  }

  /**
   * 把凭证写入 CLI 配置。privateKey 经随机名临时文件传入
   * （CLI 对已存在路径读文件内容），避免出现在进程 argv 中；写完立即删除。
   */
  async function configure(appId, privateKey) {
    if (!appId.trim() || !privateKey.trim()) {
      throw new PlatformError('请先填写网易云 appId 与 privateKey');
    }
    await run(['config', 'set', 'appId', appId.trim()]);
    fs.mkdirSync(homeDir, { recursive: true });
    const tmpFile = path.join(
      homeDir,
      '.pk-' + crypto.randomBytes(8).toString('hex'),
    );
    try {
      fs.writeFileSync(tmpFile, privateKey.trim(), { mode: 0o600 });
      if (!fs.existsSync(tmpFile)) {
        throw new PlatformError('网易云凭证写入失败，请重试');
      }
      await run(['config', 'set', 'privateKey', tmpFile]);
    } finally {
      try {
        fs.rmSync(tmpFile, { force: true });
      } catch (_) {}
    }
    // 预置播放器为 mpv 保证 CLI 配置完整性（Echo 播放走 lx 音源）；失败不阻断。
    await run(['config', 'set', 'player', 'mpv']).catch(() => undefined);
  }

  return {
    homeDir,
    entryPath,
    credentials,
    configure,

    async search(query) {
      requireConfigured();
      const songs = extractNeteaseSongs(
        await runJson(
          ['search', 'song', '--keyword', query],
          '在网易云搜索歌曲：' + query,
        ),
      );
      let playlists = [];
      try {
        playlists = extractNeteasePlaylists(
          await runJson(
            ['search', 'playlist', '--keyword', query],
            '在网易云搜索歌单：' + query,
          ),
        );
      } catch (_) {
        /* 歌单搜索失败不影响歌曲结果 */
      }
      return { songs, playlists };
    },

    async playlists() {
      const creds = requireConfigured();
      if (!creds.loggedIn) {
        throw new PlatformError(
          '网易云尚未扫码登录：登录后可查看我创建与收藏的歌单',
        );
      }
      const created = extractNeteasePlaylists(
        await runJson(['playlist', 'created'], '查看我创建的网易云歌单'),
        '我创建的歌单',
      );
      let collected = [];
      let warning = null;
      try {
        collected = extractNeteasePlaylists(
          await runJson(['playlist', 'collected'], '查看我收藏的网易云歌单'),
          '我收藏的歌单',
        );
      } catch (err) {
        warning =
          '网易云收藏歌单读取失败：' +
          sanitizeMessage((err && err.message) || String(err));
      }
      return {
        playlists: dedupeById([...created, ...collected]),
        warning,
      };
    },

    async playlistDetail(rawId) {
      requireConfigured();
      const tracksPayload = await runJson(
        ['playlist', 'tracks', '--playlistId', rawId],
        '查看网易云歌单歌曲列表',
      );
      const songs = extractNeteaseSongs(tracksPayload);
      let playlist = extractNeteasePlaylists(tracksPayload)[0];
      if (!playlist) {
        try {
          const infoPayload = await runJson(
            ['playlist', 'get', '--playlistId', rawId],
            '查看网易云歌单详情',
          );
          playlist = extractNeteasePlaylists(infoPayload)[0];
        } catch (_) {
          /* 详情拿不到时用占位歌单信息 + 歌曲列表 */
        }
      }
      if (!playlist) {
        playlist = {
          id: 'netease:' + rawId,
          title: '网易云歌单',
          subtitle: '网易云歌单',
          source: 'netease',
          coverUrl: null,
          songCount: songs.length,
          description: '',
        };
      }
      if (!playlist.songCount) playlist.songCount = songs.length;
      return { playlist, songs };
    },

    /** 启动扫码登录，返回 {qrCodeUrl, clickableUrl}；CLI 自行后台轮询。 */
    async startLogin() {
      const creds = requireConfigured();
      await configure(creds.appId, creds.privateKey);
      const { stdout, stderr } = await run([
        'login',
        '--background',
        '--output',
        'json',
      ]);
      const parsed = parseNeteaseBackgroundLogin(stdout + '\n' + stderr);
      if (!parsed) {
        throw new PlatformError(
          '网易云登录二维码获取失败：官方 CLI 未返回二维码链接，请确认 appId/privateKey 已保存后重试',
        );
      }
      return parsed;
    },

    /** 轮询登录状态：'success' | 'waiting' | 'expired'；异常抛 PlatformError。 */
    async pollLogin() {
      let text;
      try {
        const { stdout, stderr } = await run([
          'login',
          '--check',
          '--output',
          'json',
        ]);
        text = stdout + '\n' + stderr;
      } catch (err) {
        const message = (err && err.message) || String(err);
        if (/未登录|请先登录|重新登录/.test(message)) return 'waiting';
        if (/过期/.test(message)) return 'expired';
        throw err;
      }
      const loggedIn = parseNeteaseLoginCheck(text);
      if (loggedIn === true) return 'success';
      if (/过期/.test(text)) return 'expired';
      return 'waiting';
    },

    /** 退出登录：清除隔离 HOME（CLI 配置 + 登录态都在里面）。 */
    clearHome() {
      const resolved = path.resolve(homeDir);
      const root = path.resolve(store.dataDir);
      if (resolved.startsWith(root + path.sep)) {
        fs.rmSync(resolved, { recursive: true, force: true });
      }
    },
  };
}

// ---------- 酷狗（MakcRe/KuGouMusicApi 本地服务，非官方开源组件） ----------

function mapKugouSong(raw) {
  const r = asRecord(raw);
  const hash = firstString(r, [
    'FileHash',
    'hash',
    'Hash',
    'file_hash',
    'audio_hash',
  ]);
  if (!hash) return null;
  let title = stripHtml(
    firstString(r, [
      'SongName',
      'songname',
      'song_name',
      'name',
      'audio_name',
      'filename',
      'FileName',
    ]),
  );
  let artist = stripHtml(
    firstString(r, [
      'SingerName',
      'singername',
      'author_name',
      'singer_name',
      'artist',
    ]),
  );
  if (!artist) {
    const singers = asArray(r.singers || r.authors);
    artist = singers
      .map((s) => asString(asRecord(s).name || asRecord(s).author_name))
      .filter(Boolean)
      .join(' / ');
  }
  // FileName 常为「歌手 - 歌名」
  if (title.includes(' - ') && !artist) {
    const idx = title.indexOf(' - ');
    artist = title.slice(0, idx).trim();
    title = title.slice(idx + 3).trim() || title;
  }
  if (!title) return null;
  const durationRaw = firstNumber(r, [
    'Duration',
    'duration',
    'timelen',
    'time_length',
    'playtime',
  ]);
  return {
    id: 'kugou:' + hash,
    title,
    artist: artist || '未知歌手',
    album: stripHtml(
      firstString(r, ['AlbumName', 'album_name', 'albumname', 'remark', 'Remark']),
    ),
    // Duration 多为秒，timelen 多为毫秒：大于 10000 视为毫秒。
    durationSeconds:
      durationRaw > 10000 ? Math.round(durationRaw / 1000) : durationRaw,
    source: 'kugou',
    coverUrl: normalizeCoverUrl(
      firstString(r, [
        'imgurl',
        'imgUrl',
        'image',
        'Image',
        'cover',
        'pic',
        'sizable_cover',
        'album_img',
        'flexible_cover',
      ]),
      'kugou',
    ),
    platformSongId: hash,
  };
}

/**
 * 映射酷狗歌单：公开歌单用 global_collection_id，
 * 用户歌单用 listid（id 形态 kugou:list:{listid}，详情走
 * /playlist/track/all/new），只有 specialid 时 kugou:special:{id}。
 */
function mapKugouPlaylist(raw, subtitle) {
  const r = asRecord(raw);
  const globalId = firstString(r, ['global_collection_id', 'globalCollectionId']);
  const listId = firstString(r, ['listid', 'list_id', 'listId']);
  const specialId = firstString(r, ['specialid', 'special_id', 'specialId']);
  const title = stripHtml(
    firstString(r, ['specialname', 'name', 'listname', 'title', 'collect_name']),
  );
  if (!title || (!globalId && !listId && !specialId)) return null;
  const rawId = globalId || (listId ? 'list:' + listId : 'special:' + specialId);
  const creator = stripHtml(
    firstString(r, ['nickname', 'username', 'creator', 'author_name']),
  );
  return {
    id: 'kugou:' + rawId,
    title,
    subtitle: subtitle || creator || '酷狗歌单',
    source: 'kugou',
    coverUrl: normalizeCoverUrl(
      firstString(r, [
        'imgurl',
        'imgUrl',
        'image',
        'Image',
        'cover',
        'pic',
        'sizable_cover',
        'album_img',
        'flexible_cover',
      ]),
      'kugou',
    ),
    songCount: firstNumber(r, [
      'songcount',
      'song_count',
      'count',
      'total',
      'm_count',
    ]),
    description: stripHtml(
      firstString(r, ['intro', 'description', 'desc', 'special_intro']),
    ),
  };
}

/** 从各种嵌套结构里找出列表数组（data.lists / data.info / data.list 等）。 */
function extractKugouList(body) {
  const root = asRecord(body);
  const data = asRecord(root.data);
  const candidates = [
    root.data,
    data.lists,
    data.info,
    data.list,
    data.songs,
    data.special_list,
    data.ranklist,
    asRecord(data.songs).list,
    root.lists,
    root.info,
    root.list,
  ];
  for (const c of candidates) {
    if (Array.isArray(c) && c.length > 0) return c;
  }
  for (const c of candidates) {
    if (Array.isArray(c)) return c;
  }
  return [];
}

/** 读取或生成并持久化设备标识，避免每次启动身份变化引发风控。 */
function loadOrCreateKugouIdentity(dataDir) {
  const file = path.join(dataDir, 'kugou-device.json');
  try {
    const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (parsed && parsed.guid && parsed.dev && parsed.mac && parsed.webgl) {
      return parsed;
    }
  } catch (_) {
    /* 重新生成 */
  }
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  const identity = {
    guid: crypto.randomUUID(),
    dev: Array.from(
      { length: 10 },
      () => chars[Math.floor(Math.random() * chars.length)],
    ).join(''),
    mac: '02:00:00:00:00:00',
    webgl: String(Math.floor(Math.random() * 9e15) + 1e15),
  };
  fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(file, JSON.stringify(identity, null, 2), {
    encoding: 'utf8',
    mode: 0o600,
  });
  return identity;
}

function findFreePort() {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.once('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const address = server.address();
      const port =
        address && typeof address === 'object' ? address.port : 0;
      server.close(() =>
        port ? resolve(port) : reject(new Error('无法分配空闲端口')),
      );
    });
  });
}

function createKugouClient(store, log) {
  let child = null;
  let port = 0;
  let starting = null;
  let lastError = '';

  /**
   * vendor 入口：ECHO_KUGOU_VENDOR 可覆盖（指向 app.js 文件或含
   * app.js 的目录）；默认 sidecar/vendor/kugou-api/app.js。
   */
  function vendorEntry() {
    const fromEnv = (process.env.ECHO_KUGOU_VENDOR || '').trim();
    const candidates = fromEnv
      ? [fromEnv, path.join(fromEnv, 'app.js')]
      : [path.join(__dirname, '..', 'vendor', 'kugou-api', 'app.js')];
    for (const candidate of candidates) {
      try {
        if (fs.statSync(candidate).isFile()) return candidate;
      } catch (_) {}
    }
    return null;
  }

  function available() {
    return vendorEntry() !== null;
  }

  function cookie() {
    return (store.getPlatform('kugou').cookie || '').trim();
  }

  /** 停止当前酷狗子进程；传 proc 时只停该实例，不误杀新实例。 */
  function stop(proc) {
    const target = proc || child;
    if (target && !target.killed) {
      try {
        target.kill();
      } catch (_) {}
    }
    if (!proc || child === proc) {
      child = null;
      port = 0;
    }
  }

  // 边车退出时清理酷狗子进程，避免孤儿进程占用端口。
  process.on('exit', stop);
  for (const signal of ['SIGINT', 'SIGTERM']) {
    process.on(signal, () => {
      stop();
      process.exit(0);
    });
  }

  async function healthCheck() {
    if (!port) return false;
    try {
      // /login/qr/create 纯本地生成二维码，不打酷狗上游。
      const res = await fetch(
        'http://127.0.0.1:' +
          port +
          '/login/qr/create?key=health&timestamp=' +
          Date.now(),
        { signal: AbortSignal.timeout(3000) },
      );
      return res.ok;
    } catch (_) {
      return false;
    }
  }

  async function doStart() {
    const entry = vendorEntry();
    if (!entry) {
      lastError = '酷狗内置组件未打包';
      return false;
    }
    try {
      const identity = loadOrCreateKugouIdentity(store.dataDir);
      port = await findFreePort();
      const workDir = path.join(store.dataDir, 'kugou-service');
      fs.mkdirSync(workDir, { recursive: true });
      const proc = spawn(process.execPath, [entry], {
        cwd: workDir,
        // 白名单 env，不整表透传 process.env。
        env: childEnv({
          HOST: '127.0.0.1',
          PORT: String(port),
          platform: '',
          KUGOU_API_GUID: identity.guid,
          KUGOU_API_DEV: identity.dev,
          KUGOU_API_MAC: identity.mac,
          KUGOU_API_WEBGL: identity.webgl,
        }),
        stdio: ['ignore', 'pipe', 'pipe'],
        windowsHide: true,
      });
      child = proc;
      const forward = (prefix) => (chunk) => {
        for (const line of chunk.toString().split(/\r?\n/)) {
          // 子进程日志可能含请求细节，脱敏后再转发。
          if (line.trim()) log(prefix, sanitizeMessage(line.trim()));
        }
      };
      proc.stdout.on('data', forward('[kugou]'));
      proc.stderr.on('data', forward('[kugou:err]'));
      proc.on('error', (err) => {
        log('[kugou] 内置服务启动错误:', sanitizeMessage(err.message));
        // 实例比对：旧进程的事件不能清掉新进程的状态。
        if (child === proc) {
          child = null;
          port = 0;
        }
      });
      proc.on('exit', (code) => {
        log('[kugou] 内置服务退出 code=' + (code == null ? 'null' : code));
        if (child === proc) {
          child = null;
          port = 0;
        }
      });
      const deadline = Date.now() + 15000;
      while (Date.now() < deadline) {
        if (await healthCheck()) {
          lastError = '';
          return true;
        }
        if (child !== proc) break;
        await new Promise((r) => setTimeout(r, 300));
      }
      lastError = '酷狗内置服务启动超时，请重启应用后重试';
      stop(proc);
      return false;
    } catch (err) {
      lastError = sanitizeMessage((err && err.message) || String(err));
      stop();
      return false;
    }
  }

  /**
   * 确保本地服务已启动；未打包/启动失败抛 PlatformError。
   * 已有进程时先探活，探活失败视为僵死进程，停掉后重启；
   * 探活/启动串行化，避免并发请求重复拉起或互相误杀。
   */
  let ensureChain = Promise.resolve();
  function ensureStarted() {
    const run = ensureChain.then(doEnsureStarted, doEnsureStarted);
    ensureChain = run.catch(() => {});
    return run;
  }

  async function doEnsureStarted() {
    if (child && !child.killed && port > 0) {
      if (await healthCheck()) return;
      log('[kugou] 内置服务探活失败，重启中');
      stop();
    }
    if (!starting) {
      starting = doStart().finally(() => {
        starting = null;
      });
    }
    const ok = await starting;
    if (!ok) throw new PlatformError(lastError || '酷狗内置服务未就绪');
  }

  function isConnectionError(err) {
    if (!err) return false;
    if (err.isConnectionError) return true;
    return /fetch failed|ECONNREFUSED|ECONNRESET|EPIPE|socket hang up/i.test(
      String(err.message || err),
    );
  }

  /**
   * 连接类失败（本地服务僵死/被杀）时重置并重启一次再重试；
   * 业务错误/超时不重试，避免重复打上游。
   */
  async function withRestartRetry(fn) {
    await ensureStarted();
    try {
      return await fn();
    } catch (err) {
      if (!isConnectionError(err)) throw err;
      log('[kugou] 内置服务连接失败，重置并重启一次');
      stop();
      await ensureStarted();
      try {
        return await fn();
      } catch (retryErr) {
        if (isConnectionError(retryErr)) {
          throw new PlatformError(
            '酷狗内置服务未就绪（边车会自动启动它），请稍候重试或重启应用',
          );
        }
        throw retryErr;
      }
    }
  }

  async function request(apiPath, params) {
    const result = await withRestartRetry(() => {
      const body = { ...(params || {}) };
      const ck = cookie();
      if (ck) body.cookie = ck;
      return fetchJson(
        'http://127.0.0.1:' + port + apiPath + '?timestamp=' + Date.now(),
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(body),
        },
      );
    });
    const root = asRecord(result.body);
    const errorCode = asNumber(root.error_code ?? root.errcode);
    if (
      result.status >= 400 ||
      (errorCode !== 0 && asNumber(root.status) !== 1 && root.data === undefined)
    ) {
      if (errorCode === 152) {
        throw new PlatformError(
          '酷狗登录已过期或未登录（error_code 152），请重新扫码登录酷狗后重试',
          errorCode,
        );
      }
      const detail = sanitizeMessage(
        firstString(root, ['error', 'error_msg', 'errmsg', 'message', 'msg']) ||
          'HTTP ' + result.status,
      );
      throw new PlatformError('酷狗接口请求失败：' + detail, errorCode || result.status);
    }
    return result.body;
  }

  async function getJson(apiPathWithQuery) {
    const { status, body } = await withRestartRetry(() =>
      fetchJson('http://127.0.0.1:' + port + apiPathWithQuery, { method: 'GET' }, 10000),
    );
    if (!body || typeof body !== 'object') {
      throw new PlatformError('酷狗内置服务响应异常（HTTP ' + status + '）');
    }
    return body;
  }

  return {
    available,
    cookie,
    stop,
    get lastError() {
      return lastError;
    },
    ensureStarted,
    getJson,

    async search(query) {
      // 歌曲/歌单子请求部分成功保留：任一失败只进 warning，
      // 两者都失败才抛错（优先抛歌曲搜索的错误）。
      const [songOutcome, playlistOutcome] = await Promise.allSettled([
        request('/search', {
          keywords: query,
          type: 'song',
          page: 1,
          pagesize: 30,
        }),
        request('/search', {
          keywords: query,
          type: 'special',
          page: 1,
          pagesize: 20,
        }),
      ]);
      if (
        songOutcome.status === 'rejected' &&
        playlistOutcome.status === 'rejected'
      ) {
        throw songOutcome.reason;
      }
      const warnings = [];
      if (songOutcome.status === 'rejected') {
        warnings.push(
          '酷狗歌曲搜索失败：' +
            sanitizeMessage(
              (songOutcome.reason && songOutcome.reason.message) ||
                String(songOutcome.reason),
            ),
        );
      }
      if (playlistOutcome.status === 'rejected') {
        warnings.push(
          '酷狗歌单搜索失败：' +
            sanitizeMessage(
              (playlistOutcome.reason && playlistOutcome.reason.message) ||
                String(playlistOutcome.reason),
            ),
        );
      }
      return {
        songs:
          songOutcome.status === 'fulfilled'
            ? extractKugouList(songOutcome.value)
                .map(mapKugouSong)
                .filter(Boolean)
            : [],
        playlists:
          playlistOutcome.status === 'fulfilled'
            ? extractKugouList(playlistOutcome.value)
                .map((p) => mapKugouPlaylist(p))
                .filter(Boolean)
            : [],
        warning: warnings.length ? warnings.join('；') : null,
      };
    },

    async playlists() {
      const mine = [];
      let warning = null;
      if (cookie()) {
        try {
          const body = await request('/user/playlist', {
            page: 1,
            pagesize: 100,
          });
          for (const item of extractKugouList(body)) {
            const playlist = mapKugouPlaylist(item, '我的歌单');
            if (playlist) mine.push(playlist);
          }
        } catch (err) {
          // 中性文案：是否登录过期由聚合层按鉴权错误判断，不在此误报。
          warning =
            '酷狗我的歌单读取失败：' +
            sanitizeMessage((err && err.message) || String(err));
        }
      }
      let plaza = [];
      try {
        const plazaBody = await request('/top/playlist', {
          category_id: 0,
          withsong: 0,
          withtag: 0,
        });
        plaza = extractKugouList(plazaBody)
          .map((p) => mapKugouPlaylist(p, '酷狗歌单广场'))
          .filter(Boolean);
      } catch (err) {
        // 广场失败保留我的歌单；两者皆无才抛错。
        if (!mine.length) throw err;
        const plazaWarning =
          '酷狗歌单广场读取失败：' +
          sanitizeMessage((err && err.message) || String(err));
        warning = warning ? warning + '；' + plazaWarning : plazaWarning;
      }
      return { playlists: dedupeById([...mine, ...plaza]), warning };
    },

    async charts() {
      const body = await request('/rank/list', { withsong: 0 });
      const charts = [];
      for (const raw of extractKugouList(body)) {
        const r = asRecord(raw);
        const rankId = firstString(r, ['rankid', 'rank_id', 'rankId', 'id']);
        const title = stripHtml(
          firstString(r, ['rankname', 'rank_name', 'name', 'title']),
        );
        if (!rankId || !title) continue;
        charts.push({
          id: 'kugou:chart:' + rankId,
          title,
          subtitle: '酷狗排行榜',
          source: 'kugou',
          coverUrl: normalizeCoverUrl(
            firstString(r, [
              'imgurl',
              'imgUrl',
              'image',
              'Image',
              'cover',
              'pic',
              'sizable_cover',
              'album_img',
              'flexible_cover',
            ]),
            'kugou',
          ),
          songCount: firstNumber(r, ['songcount', 'song_count', 'count', 'total']),
          description: stripHtml(firstString(r, ['intro', 'description', 'desc'])),
        });
        if (charts.length >= 30) break;
      }
      return { playlists: charts };
    },

    async playlistDetail(rawId) {
      if (rawId.startsWith('chart:')) {
        const rankId = rawId.slice('chart:'.length);
        const body = await request('/rank/audio', {
          rankid: rankId,
          page: 1,
          pagesize: 100,
        });
        const songs = extractKugouList(body)
          .map(mapKugouSong)
          .filter(Boolean);
        const root = asRecord(body);
        const info = asRecord(asRecord(root.data).info || root.info);
        return {
          playlist: {
            id: 'kugou:chart:' + rankId,
            title:
              stripHtml(firstString(info, ['rankname', 'rank_name', 'name'])) ||
              '酷狗排行榜',
            subtitle: '酷狗排行榜',
            source: 'kugou',
            coverUrl: normalizeCoverUrl(
              firstString(info, ['imgurl', 'imgUrl', 'image', 'cover', 'pic']),
              'kugou',
            ),
            songCount: songs.length,
            description: stripHtml(
              firstString(info, ['intro', 'description', 'desc']),
            ),
          },
          songs,
        };
      }
      if (rawId.startsWith('list:')) {
        // 用户自建/收藏歌单：新版接口按 listid 取歌曲（需登录）。
        if (!cookie()) {
          throw new PlatformError(
            '酷狗用户歌单需要登录：请先扫码登录酷狗',
          );
        }
        const listId = rawId.slice('list:'.length);
        const body = await request('/playlist/track/all/new', {
          listid: listId,
          page: 1,
          pagesize: 100,
        });
        const songs = extractKugouList(body)
          .map(mapKugouSong)
          .filter(Boolean);
        return {
          playlist: {
            id: 'kugou:' + rawId,
            title: '我的歌单',
            subtitle: '我的歌单',
            source: 'kugou',
            coverUrl: null,
            songCount: songs.length,
            description: '',
          },
          songs,
        };
      }
      if (rawId.startsWith('special:')) {
        throw new PlatformError(
          '该酷狗歌单只有 specialid，缺少 global_collection_id，本地服务无法读取其歌曲列表',
        );
      }
      const [detailBody, tracksBody] = await Promise.all([
        request('/playlist/detail', { ids: rawId }).catch(() => null),
        request('/playlist/track/all', { id: rawId, page: 1, pagesize: 100 }),
      ]);
      const songs = extractKugouList(tracksBody)
        .map(mapKugouSong)
        .filter(Boolean);
      const detailItem = detailBody ? extractKugouList(detailBody)[0] : null;
      const playlist = (detailItem && mapKugouPlaylist(detailItem)) || {
        id: 'kugou:' + rawId,
        title: '酷狗歌单',
        subtitle: '酷狗歌单',
        source: 'kugou',
        coverUrl: null,
        songCount: songs.length,
        description: '',
      };
      if (!playlist.songCount) playlist.songCount = songs.length;
      return { playlist, songs };
    },
  };
}

/**
 * 从酷狗扫码登录响应拼完整 cookie：优先 vendor 返回的 cookie
 * 字符串/对象；否则收集 token/userid 及 vip_token、t1、dfid、
 * mid 等标量字段（不只 token/userid），避免后续接口缺字段。
 * 值中的分号/空白剔除，防止破坏 cookie 串结构。
 */
function buildKugouCookie(root, data) {
  const clean = (v) => String(v).replace(/[;\s\u0000-\u001f]/g, '');
  const direct =
    firstString(data, ['cookie']) || firstString(asRecord(root), ['cookie']);
  if (direct && /token=/.test(direct) && /userid=/.test(direct)) {
    return direct;
  }
  const fields = new Map();
  const addField = (key, value) => {
    if (!key || value === undefined || value === null) return;
    if (typeof value !== 'string' && typeof value !== 'number') return;
    const v = clean(value);
    if (!v) return;
    const normalizedKey = key === 'userId' || key === 'user_id' ? 'userid' : key;
    const lower = normalizedKey.toLowerCase();
    if (!fields.has(lower)) fields.set(lower, normalizedKey + '=' + v);
  };
  const cookieRecord = asRecord(data.cookie);
  for (const [key, value] of Object.entries(cookieRecord)) addField(key, value);
  const known = [
    'token',
    'userid',
    'userId',
    'user_id',
    'vip_token',
    'vip_type',
    't1',
    'dfid',
    'mid',
    'MID',
    'kg_mid',
    'kg_dfid',
    'kg_dev',
    'KUGOU_API_PLATFORM',
  ];
  for (const key of known) addField(key, data[key]);
  // 其余疑似 cookie 字段（token/dfid/mid/vip 相关标量）一并保留。
  for (const [key, value] of Object.entries(data)) {
    if (/token|userid|dfid|mid|vip/i.test(key)) addField(key, value);
  }
  if (!fields.has('token') || !fields.has('userid')) return null;
  return [...fields.values()].join('; ');
}

// ---------- 聚合层：platform.* JSON-RPC 方法 ----------

/**
 * @param {{log?: Function, store?: object, dataDir?: string}} [options]
 * @returns {object} methods 对象，键为 platform.* 方法名；
 *   另有不可枚举的 shutdown() 供 host 退出前清理子进程
 *   （不作为 JSON-RPC 方法暴露）。
 */
function createPlatformApi(options) {
  const opts = options || {};
  const log = typeof opts.log === 'function' ? opts.log : () => {};
  const store =
    opts.store || createPlatformStore({ log, dataDir: opts.dataDir });
  const qq = createQqClient(store);
  const netease = createNeteaseClient(store, log);
  const kugou = createKugouClient(store, log);
  const clients = { qq, netease, kugou };

  // 扫码登录会话：sessionId -> {source, key?(酷狗 qr key), createdAt}
  const sessions = new Map();
  function newSession(source, extra) {
    const sessionId = crypto.randomUUID();
    sessions.set(sessionId, { source, createdAt: Date.now(), ...(extra || {}) });
    // 顺手清理过期会话，避免 Map 无限增长。
    for (const [id, s] of sessions) {
      if (Date.now() - s.createdAt > 10 * 60 * 1000) sessions.delete(id);
    }
    return sessionId;
  }

  function status() {
    // store.status() 不含 dataDir/密钥；configured 只表示已保存
    // 凭证（酷狗即有 cookie），available 表示所需组件可用。
    const result = store.status();
    const kugouStatus = result.platforms.kugou;
    kugouStatus.configured = Boolean(kugou.cookie());
    kugouStatus.available = kugou.available();
    if (!kugouStatus.available) {
      kugouStatus.message = kugouStatus.loggedIn
        ? '已扫码登录（酷狗内置组件未打包，暂不可用）'
        : '酷狗内置组件未打包';
    }
    const neteaseStatus = result.platforms.netease;
    neteaseStatus.available = Boolean(netease.entryPath());
    if (!neteaseStatus.available && neteaseStatus.configured) {
      neteaseStatus.message += '（网易云内置组件未打包，暂无法扫码登录）';
    }
    result.platforms.qq.available = true;
    return result;
  }

  // ---------- 登录过期感知 ----------

  /**
   * 判断业务错误是否为鉴权/登录过期（力所能及，不误伤网络错误）：
   * - 酷狗 error_code 152；
   * - 网易云登录失效类文案（或信封 code 301 未登录）；
   * - QQ HTTP/业务 code 401/403。
   * 超时、连接、DNS 等网络类错误一律不算过期。
   */
  function isAuthExpired(source, err) {
    if (!err) return false;
    const message = String(err.message || err);
    if (
      /超时|timeout|fetch failed|ECONNREFUSED|ECONNRESET|ENOTFOUND|EAI_AGAIN|socket|network|网络/i.test(
        message,
      )
    ) {
      return false;
    }
    const code = err.code;
    if (source === 'kugou') {
      return (
        code === 152 ||
        code === '152' ||
        /error_code\D*152|酷狗登录已过期|酷狗.*(?:未登录|请重新扫码)/.test(message)
      );
    }
    if (source === 'netease') {
      return (
        code === 301 ||
        code === '301' ||
        /登录失效|登录已过期|登录过期|未登录|请先登录|请重新登录|重新扫码登录|token[^。]*?(?:过期|失效|invalid)|login[^。]*?(?:expired|invalid)/i.test(
          message,
        )
      );
    }
    if (source === 'qq') {
      return (
        err.status === 401 ||
        err.status === 403 ||
        code === 401 ||
        code === 403 ||
        code === '401' ||
        code === '403'
      );
    }
    return false;
  }

  /** 回写 loggedIn=false（保留凭证），失败只记录不掩盖原错误。 */
  function markLoginExpired(source) {
    try {
      store.setPlatform(source, { loggedIn: false });
    } catch (err) {
      log(
        '回写登录过期状态失败:',
        source,
        sanitizeMessage((err && err.message) || String(err)),
      );
    }
  }

  function authExpiredMessage(source, original) {
    const hint = SOURCE_LABEL[source] + '登录已过期，请重新登录';
    const detail = sanitizeMessage(original || '');
    return detail && !detail.includes('请重新') && !detail.includes('重新扫码')
      ? hint + '（' + detail + '）'
      : detail || hint;
  }

  /**
   * 三家并行聚合：单家失败只进 errors，不拖垮其他家。
   * impl(source) 返回 {songs?, playlists?, warning?} 或抛错。
   */
  async function aggregate(sources, impl) {
    const songs = [];
    const playlists = [];
    const errors = {};
    // async 包装确保 impl 同步抛错也进 allSettled，而不是拖垮整个聚合。
    const settled = await Promise.allSettled(
      sources.map(async (s) => impl(s)),
    );
    settled.forEach((outcome, i) => {
      const source = sources[i];
      if (outcome.status === 'fulfilled') {
        const value = outcome.value || {};
        if (value.songs) songs.push(...value.songs);
        if (value.playlists) playlists.push(...value.playlists);
        if (value.warning) {
          // 部分成功但子请求鉴权失败：同样回写过期并提示重新登录。
          if (isAuthExpired(source, { message: value.warning })) {
            markLoginExpired(source);
            errors[source] = authExpiredMessage(source, value.warning);
          } else {
            errors[source] = sanitizeMessage(value.warning);
          }
        }
      } else if (isAuthExpired(source, outcome.reason)) {
        markLoginExpired(source);
        errors[source] = authExpiredMessage(
          source,
          (outcome.reason && outcome.reason.message) ||
            String(outcome.reason),
        );
      } else {
        errors[source] = sanitizeMessage(
          (outcome.reason && outcome.reason.message) ||
            String(outcome.reason),
        );
      }
    });
    return {
      songs: dedupeById(songs),
      playlists: dedupeById(playlists),
      errors,
    };
  }

  async function search(params) {
    const query = String((params && params.query) || '').trim();
    const sources = targetSources(params);
    if (!query) return { songs: [], playlists: [], errors: {} };
    return aggregate(sources, (source) => clients[source].search(query));
  }

  async function playlists(params) {
    const { playlists: list, errors } = await aggregate(
      targetSources(params),
      (source) => clients[source].playlists(),
    );
    return { playlists: list, errors };
  }

  async function charts(params) {
    const { playlists: list, errors } = await aggregate(
      targetSources(params),
      (source) => {
        if (source === 'netease') {
          // 官方个人接入未提供排行榜，如实说明，不编造接口。
          throw new PlatformError(
            '网易云官方个人接入未提供排行榜，暂无法展示网易云榜单',
          );
        }
        return clients[source].charts();
      },
    );
    return { charts: list, errors };
  }

  async function playlistDetail(params) {
    const playlistId = String((params && params.playlistId) || '');
    const sep = playlistId.indexOf(':');
    if (sep <= 0) {
      throw new PlatformError(
        '歌单 ID 不合法：' + sanitizeMessage(playlistId),
      );
    }
    const source = assertSource(playlistId.slice(0, sep));
    const rawId = playlistId.slice(sep + 1);
    if (!rawId) {
      throw new PlatformError(
        '歌单 ID 不合法：' + sanitizeMessage(playlistId),
      );
    }
    try {
      return await clients[source].playlistDetail(rawId);
    } catch (err) {
      if (isAuthExpired(source, err)) {
        markLoginExpired(source);
        throw new PlatformError(
          authExpiredMessage(source, (err && err.message) || String(err)),
          err && err.code,
        );
      }
      throw err;
    }
  }

  // ---------- 登录 ----------

  async function loginStart(params) {
    const source = assertSource(params && params.source);

    if (source === 'qq') {
      // QQ 无扫码通道：打开开放平台页面，用户登录后复制 API Key 回填
      // （Flutter 侧监听剪贴板/手动保存，走 platform.saveCredentials）。
      const opened = openBrowser(QQ_LOGIN_URL, log);
      return {
        mode: 'browser',
        url: QQ_LOGIN_URL,
        // 打开失败（或 ECHO_NO_OPEN_BROWSER=1 跳过）时 message
        // 必须带 URL 兜底，用户可手动复制到浏览器。
        message: opened
          ? '已在浏览器打开 QQ音乐开放平台页面，登录后复制 API Key 回到应用保存'
          : '未能自动打开浏览器，请手动打开 ' +
            QQ_LOGIN_URL +
            ' ，登录后复制 API Key 回到应用保存',
      };
    }

    if (source === 'netease') {
      const creds = netease.credentials();
      if (!creds.appId || !creds.privateKey) {
        // 直接打开官方开发者控制台（ECHO_NO_OPEN_BROWSER=1 跳过）；
        // 打不开时 message 给 URL 兜底。
        const opened = openBrowser(NETEASE_CONSOLE_URL, log);
        return {
          mode: 'needCredentials',
          url: NETEASE_CONSOLE_URL,
          message:
            (opened
              ? '已在浏览器打开网易云开发者控制台。'
              : '请在浏览器打开 ' + NETEASE_CONSOLE_URL + ' 。') +
            '网易云扫码登录需要先填写 appId/privateKey：仅已通过网易云开放平台审核的用户可在开发者控制台获取，未审核用户暂无法接入；拿到凭证后在应用内保存即可扫码登录（手动兜底）',
        };
      }
      if (!netease.entryPath()) {
        return {
          mode: 'unavailable',
          message: '网易云内置组件未打包（@music163/ncm-cli 缺失）',
        };
      }
      const { qrCodeUrl, clickableUrl } = await netease.startLogin();
      return {
        mode: 'qr',
        sessionId: newSession('netease'),
        qrContent: qrCodeUrl,
        qrUrl: clickableUrl || qrCodeUrl,
        qrImageDataUrl: await qrDataUrl(qrCodeUrl),
        message: '请用网易云音乐 App 扫码登录',
      };
    }

    // kugou
    if (!kugou.available()) {
      return { mode: 'unavailable', message: '酷狗内置组件未打包' };
    }
    try {
      await kugou.ensureStarted();
    } catch (err) {
      return {
        mode: 'unavailable',
        message: sanitizeMessage((err && err.message) || String(err)),
      };
    }
    const keyBody = await kugou.getJson(
      '/login/qr/key?timestamp=' + Date.now(),
    );
    const keyData = asRecord(asRecord(keyBody).data);
    const key =
      firstString(keyData, ['qrcode', 'key', 'qrkey', 'qr_key']) ||
      firstString(asRecord(keyBody), ['qrcode', 'key']);
    if (!key) {
      throw new PlatformError('酷狗二维码获取失败：响应中没有二维码 key，请重试');
    }
    let qrContent = '';
    let qrImageBase64 = null;
    try {
      const createBody = await kugou.getJson(
        '/login/qr/create?key=' +
          encodeURIComponent(key) +
          '&qrimg=1&timestamp=' +
          Date.now(),
      );
      const data = asRecord(asRecord(createBody).data);
      qrContent = firstString(data, ['url']);
      qrImageBase64 = firstString(data, ['base64']) || null;
    } catch (_) {
      /* create 失败时退回 key 接口的图片 */
    }
    if (!qrImageBase64) {
      const img = firstString(keyData, ['qrcode_img', 'qrcodeImg', 'img', 'image']);
      if (img) qrImageBase64 = img;
    }
    if (!qrContent && !qrImageBase64) {
      throw new PlatformError('酷狗二维码生成失败，请重试');
    }
    // qrImageBase64 原样返回（可能是 dataURL 或纯 base64）；
    // 另给规范化 qrImageDataUrl 方便 Flutter 直接 Image.memory/网络图兜底。
    let qrImageDataUrl = null;
    if (qrImageBase64 && qrImageBase64.startsWith('data:image/')) {
      qrImageDataUrl = qrImageBase64;
    } else if (qrImageBase64 && !/^https?:\/\//.test(qrImageBase64)) {
      qrImageDataUrl = 'data:image/png;base64,' + qrImageBase64;
    } else if (qrContent) {
      qrImageDataUrl = await qrDataUrl(qrContent);
    }
    return {
      mode: 'qr',
      sessionId: newSession('kugou', { key }),
      qrContent,
      qrImageBase64,
      qrImageDataUrl,
      message: '请用酷狗音乐 App 扫码登录',
    };
  }

  async function loginPoll(params) {
    const source = assertSource(params && params.source);
    const sessionId = String((params && params.sessionId) || '');
    const session = sessions.get(sessionId);

    if (source === 'qq') {
      // QQ 靠 Flutter 剪贴板/手动保存 API Key；保存前一直 waiting。
      if (store.getPlatform('qq').apiKey) {
        return { phase: 'success', message: 'QQ音乐 API Key 已保存' };
      }
      return {
        phase: 'waiting',
        message: '等待在浏览器登录并复制 API Key 回到应用保存',
      };
    }

    if (source === 'netease') {
      // 未知/已取消/边车重启后的 session：明确 expired 让 UI 重扫，
      // 不去查 CLI 登录态，避免把旧登录态误报为本次扫码成功。
      if (!session || session.source !== 'netease') {
        return {
          phase: 'expired',
          message: '网易云登录会话不存在或已过期，请重新获取二维码扫码',
        };
      }
      if (Date.now() - session.createdAt > 300 * 1000) {
        sessions.delete(sessionId);
        return { phase: 'expired', message: '网易云二维码已过期，请重新获取' };
      }
      try {
        const phase = await netease.pollLogin();
        if (phase === 'success') {
          store.setPlatform('netease', { loggedIn: true });
          sessions.delete(sessionId);
          return { phase: 'success', message: '网易云登录成功' };
        }
        if (phase === 'expired') {
          sessions.delete(sessionId);
          return { phase: 'expired', message: '网易云二维码已过期，请重新获取' };
        }
        return { phase: 'waiting', message: '请用网易云音乐 App 扫码登录' };
      } catch (err) {
        return {
          phase: 'error',
          message: sanitizeMessage((err && err.message) || String(err)),
        };
      }
    }

    // kugou：session 不存在/不匹配/超时（含边车重启后）明确返回
    // expired 让 UI 重扫；绝不把 sessionId 当 qr key 乱查。
    if (!session || session.source !== 'kugou' || !session.key) {
      return {
        phase: 'expired',
        message: '酷狗登录会话不存在或已过期，请重新获取二维码扫码',
      };
    }
    if (Date.now() - session.createdAt > 300 * 1000) {
      sessions.delete(sessionId);
      return { phase: 'expired', message: '酷狗二维码已过期，请重新获取' };
    }
    const key = session.key;
    let body;
    try {
      body = await kugou.getJson(
        '/login/qr/check?key=' +
          encodeURIComponent(key) +
          '&timestamp=' +
          Date.now(),
      );
    } catch (err) {
      return {
        phase: 'error',
        message: sanitizeMessage((err && err.message) || String(err)),
      };
    }
    const root = asRecord(body);
    const data = asRecord(root.data);
    const statusCode = asNumber(data.status ?? root.status);
    switch (statusCode) {
      case 0:
        sessions.delete(sessionId);
        return { phase: 'expired', message: '二维码已过期，请重新获取' };
      case 1:
        return { phase: 'waiting', message: '请用酷狗音乐 App 扫码登录' };
      case 2:
        return { phase: 'scanned', message: '已扫码，请在手机上确认登录' };
      case 4: {
        // 保存 vendor 返回的完整 cookie 字段，不只 token/userid。
        const cookieValue = buildKugouCookie(root, data);
        if (!cookieValue) {
          return {
            phase: 'error',
            message: '酷狗登录成功但响应缺少 token/userid，请重试扫码',
          };
        }
        store.setPlatform('kugou', {
          cookie: cookieValue,
          loggedIn: true,
        });
        sessions.delete(sessionId);
        return { phase: 'success', message: '酷狗登录成功' };
      }
      default: {
        const detail = sanitizeMessage(
          firstString(root, ['error', 'error_msg', 'message', 'msg']) ||
            '未知状态 ' + statusCode,
        );
        return { phase: 'error', message: '酷狗扫码登录异常：' + detail };
      }
    }
  }

  /**
   * 取消扫码登录 {source, sessionId}：作废会话，后续 loginPoll
   * 将返回 expired。未知 session 不误报成功，明确返回 expired。
   */
  async function loginCancel(params) {
    const source = assertSource(params && params.source);
    const sessionId = String((params && params.sessionId) || '');
    if (source === 'qq') {
      // QQ 是浏览器+回填 Key，无扫码会话可取消。
      return {
        ok: true,
        cancelled: true,
        phase: 'cancelled',
        message: 'QQ音乐浏览器登录已取消',
      };
    }
    const session = sessions.get(sessionId);
    if (!session || session.source !== source) {
      return {
        ok: false,
        cancelled: false,
        phase: 'expired',
        message:
          SOURCE_LABEL[source] +
          '登录会话不存在或已过期，请重新获取二维码扫码',
      };
    }
    sessions.delete(sessionId);
    return {
      ok: true,
      cancelled: true,
      phase: 'cancelled',
      message: '已取消' + SOURCE_LABEL[source] + '扫码登录',
    };
  }

  // ---------- 凭证保存 / 退出 ----------

  async function saveCredentials(params) {
    const source = assertSource(params && params.source);
    const p = params || {};

    if (source === 'qq') {
      const apiKey = String(p.apiKey || '').trim();
      if (!apiKey) throw new PlatformError('QQ音乐 API Key 不能为空');
      // 重新保存 Key 清除登录过期标记。
      store.setPlatform('qq', { apiKey, loggedIn: undefined });
      return status();
    }

    if (source === 'netease') {
      const existing = netease.credentials();
      const appId = String(p.appId || '').trim() || existing.appId;
      const privateKey =
        String(p.privateKey || '').trim() || existing.privateKey;
      if (!appId || !privateKey) {
        throw new PlatformError('网易云 appId 与 privateKey 都不能为空');
      }
      const changed =
        appId !== existing.appId || privateKey !== existing.privateKey;
      store.setPlatform('netease', {
        appId,
        privateKey,
        // 凭证变更后旧登录态作废，需重新扫码；未变更则保留。
        loggedIn: changed ? undefined : existing.loggedIn || undefined,
      });
      // 保存后同步 configure 到 ncm-cli；组件缺失/失败不回滚已保存凭证，
      // loginStart 时会再 configure 一次，这里以 warning 形式告知。
      if (!netease.entryPath()) {
        return {
          ...status(),
          warning: '凭证已保存，但网易云内置组件未打包，暂无法扫码登录',
        };
      }
      try {
        await netease.configure(appId, privateKey);
      } catch (err) {
        return {
          ...status(),
          warning:
            '凭证已保存，但同步到网易云内置组件失败：' +
            sanitizeMessage((err && err.message) || String(err)),
        };
      }
      return status();
    }

    // kugou
    const cookieValue = String(p.cookie || '').trim();
    if (!cookieValue) throw new PlatformError('酷狗 cookie 不能为空');
    store.setPlatform('kugou', { cookie: cookieValue, loggedIn: true });
    return status();
  }

  async function logout(params) {
    const source = assertSource(params && params.source);
    store.deletePlatform(source);
    if (source === 'netease') {
      try {
        netease.clearHome();
      } catch (err) {
        log('清除网易云隔离目录失败:', sanitizeMessage(err.message));
      }
    }
    for (const [id, s] of sessions) {
      if (s.source === source) sessions.delete(id);
    }
    return status();
  }

  const methods = {
    'platform.status': async () => status(),
    'platform.search': search,
    'platform.playlists': playlists,
    'platform.charts': charts,
    'platform.playlistDetail': playlistDetail,
    'platform.loginStart': loginStart,
    'platform.loginPoll': loginPoll,
    'platform.loginCancel': loginCancel,
    'platform.saveCredentials': saveCredentials,
    'platform.logout': logout,
  };
  // host shutdown 时先停酷狗本地服务再退出；不可枚举，
  // 不会经展开变成 JSON-RPC 方法。
  Object.defineProperty(methods, 'shutdown', {
    value: () => {
      try {
        kugou.stop();
      } catch (_) {}
    },
    enumerable: false,
  });
  return methods;
}

module.exports = { createPlatformApi, PlatformError, sanitizeMessage };
