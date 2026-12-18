'use strict';

/**
 * 平台凭证存储（QQ音乐 / 网易云 / 酷狗）。
 *
 * 数据目录：ECHO_DATA_DIR 优先；否则 Windows %APPDATA%/EchoMusic，
 * 其他平台 ~/.echo-music。凭证落在 <dataDir>/credentials.json，
 * 目录权限 0700、文件权限 0600（POSIX）。Windows 上 mode 位基本被
 * 忽略，实际隔离依赖 %APPDATA% 的用户 ACL，这里只能尽力而为
 * （chmod 失败不报错），如需更强保护应改用 DPAPI / Credential Manager。
 *
 * 凭证结构：
 *   { qq: { apiKey, loggedIn? },
 *     netease: { appId, privateKey, loggedIn? },
 *     kugou: { cookie, loggedIn? } }
 * loggedIn=false 表示业务请求已确认登录过期（保留凭证本身，
 * 重新登录/重新保存凭证后清除该标记）。
 * 不写死任何 key，不打印密钥日志；status() 只回显
 * configured/available/loggedIn/accountLabel/message，绝不回显
 * 密钥值，也不暴露 dataDir 等本机路径。
 *
 * 写入安全：
 * - 临时文件随机名 + O_EXCL（'wx'）创建，再 rename 原子替换；
 * - 凭证文件损坏（JSON 解析失败/结构不对）时先改名隔离保留
 *   （credentials.json.corrupt-<时间>-<随机>），绝不直接覆盖；
 *   隔离失败或读取失败时阻止保存，避免把未知内容冲掉；
 * - 保存前重读磁盘合并，避免多进程/外部修改的更新被旧缓存覆盖。
 */

const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const PLATFORMS = ['qq', 'netease', 'kugou'];

function resolveDataDir(env) {
  const e = env || process.env;
  if (e.ECHO_DATA_DIR && String(e.ECHO_DATA_DIR).trim()) {
    return path.resolve(String(e.ECHO_DATA_DIR).trim());
  }
  if (process.platform === 'win32') {
    const appData =
      (e.APPDATA && String(e.APPDATA).trim()) ||
      path.join(os.homedir(), 'AppData', 'Roaming');
    return path.join(appData, 'EchoMusic');
  }
  return path.join(os.homedir(), '.echo-music');
}

function emptyCredentials() {
  return { qq: {}, netease: {}, kugou: {} };
}

function asPlainObject(value) {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value
    : null;
}

/** 只保留已知字段，避免旧文件/手改文件带入杂项。 */
function normalize(raw) {
  const root = asPlainObject(raw) || {};
  const qq = asPlainObject(root.qq) || {};
  const netease = asPlainObject(root.netease) || {};
  const kugou = asPlainObject(root.kugou) || {};
  const str = (v) => (typeof v === 'string' && v.trim() ? v.trim() : undefined);
  const out = emptyCredentials();
  if (str(qq.apiKey)) out.qq.apiKey = str(qq.apiKey);
  // loggedIn 显式 true/false 都保留：false 是「已确认过期」标记。
  if (typeof qq.loggedIn === 'boolean') out.qq.loggedIn = qq.loggedIn;
  if (str(netease.appId)) out.netease.appId = str(netease.appId);
  if (str(netease.privateKey)) out.netease.privateKey = str(netease.privateKey);
  if (typeof netease.loggedIn === 'boolean') {
    out.netease.loggedIn = netease.loggedIn;
  }
  if (str(kugou.cookie)) out.kugou.cookie = str(kugou.cookie);
  if (typeof kugou.loggedIn === 'boolean') out.kugou.loggedIn = kugou.loggedIn;
  return out;
}

function assertPlatform(platform) {
  if (!PLATFORMS.includes(platform)) {
    throw new Error('未知平台: ' + platform + '（应为 qq / netease / kugou）');
  }
}

/**
 * @param {{dataDir?: string, env?: object, log?: Function}} [options]
 */
function createPlatformStore(options) {
  const opts = options || {};
  const dataDir = opts.dataDir
    ? path.resolve(opts.dataDir)
    : resolveDataDir(opts.env);
  const filePath = path.join(dataDir, 'credentials.json');
  const log = typeof opts.log === 'function' ? opts.log : () => {};
  let cache = null;
  // 凭证文件损坏且未能隔离、或读取失败（非 ENOENT）时置位：
  // 此时禁止写入，避免直接覆盖一份我们没读懂的文件。
  let blockedReason = null;

  function ensureDir() {
    fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
    try {
      fs.chmodSync(dataDir, 0o700);
    } catch (_) {
      /* Windows 等平台尽力而为，见文件头注释 */
    }
  }

  /** 损坏文件改名隔离保留，成功返回 true。 */
  function quarantineCorruptFile() {
    const stamp = new Date().toISOString().replace(/[:.]/g, '-');
    const target =
      filePath +
      '.corrupt-' +
      stamp +
      '-' +
      crypto.randomBytes(4).toString('hex');
    try {
      fs.renameSync(filePath, target);
      log('凭证文件损坏，已隔离保留为', path.basename(target));
      return true;
    } catch (err) {
      log(
        '凭证文件损坏且隔离失败，已阻止覆盖保存:',
        String((err && err.code) || err),
      );
      return false;
    }
  }

  /**
   * 从磁盘读取（force=true 时绕过缓存重读）。
   * 文件不存在按未配置处理；损坏则隔离后按未配置处理；
   * 隔离/读取失败时按未配置返回但置 blockedReason 阻止后续覆盖。
   */
  function load(force) {
    if (cache && !force) return cache;
    let text;
    try {
      text = fs.readFileSync(filePath, 'utf8');
    } catch (err) {
      if (err && err.code === 'ENOENT') {
        cache = emptyCredentials();
        blockedReason = null;
      } else {
        log(
          '读取凭证文件失败，按未配置处理且阻止覆盖:',
          String((err && err.code) || err),
        );
        cache = emptyCredentials();
        blockedReason = '凭证文件读取失败';
      }
      return cache;
    }
    let parsed = null;
    try {
      parsed = JSON.parse(text);
    } catch (_) {
      parsed = null;
    }
    if (!asPlainObject(parsed)) {
      if (quarantineCorruptFile()) {
        cache = emptyCredentials();
        blockedReason = null;
      } else {
        cache = emptyCredentials();
        blockedReason = '凭证文件损坏且无法隔离';
      }
      return cache;
    }
    cache = normalize(parsed);
    blockedReason = null;
    return cache;
  }

  /** 原子写入：随机名临时文件 O_EXCL 创建 -> 写 -> rename。 */
  function writeAll(data) {
    if (blockedReason) {
      // 再给一次机会：也许文件已被用户手动处理，重读后恢复正常。
      load(true);
      if (blockedReason) {
        throw new Error(
          blockedReason +
            '，为避免覆盖原凭证文件已中止保存，请检查数据目录后重试',
        );
      }
    }
    ensureDir();
    const normalized = normalize(data);
    let tmpPath = null;
    let fd = null;
    for (let attempt = 0; attempt < 5 && fd === null; attempt += 1) {
      tmpPath =
        filePath +
        '.tmp-' +
        process.pid +
        '-' +
        crypto.randomBytes(8).toString('hex');
      try {
        fd = fs.openSync(tmpPath, 'wx', 0o600);
      } catch (err) {
        if (!err || err.code !== 'EEXIST') throw err;
      }
    }
    if (fd === null) throw new Error('无法创建凭证临时文件，请重试');
    try {
      fs.writeFileSync(fd, JSON.stringify(normalized, null, 2) + '\n', 'utf8');
      try {
        fs.fsyncSync(fd);
      } catch (_) {
        /* 部分文件系统不支持 fsync，尽力而为 */
      }
      fs.closeSync(fd);
      fd = null;
      try {
        fs.chmodSync(tmpPath, 0o600);
      } catch (_) {
        /* Windows 尽力而为 */
      }
      fs.renameSync(tmpPath, filePath);
      tmpPath = null;
    } finally {
      if (fd !== null) {
        try {
          fs.closeSync(fd);
        } catch (_) {}
      }
      if (tmpPath) {
        try {
          fs.rmSync(tmpPath, { force: true });
        } catch (_) {}
      }
    }
    try {
      fs.chmodSync(filePath, 0o600);
    } catch (_) {
      /* Windows 尽力而为 */
    }
    cache = normalized;
    return cache;
  }

  /**
   * 保存前重读磁盘并逐平台合并（传入字段优先），防丢更新。
   * 注意：合并语义下 save 不能删除字段；删除走
   * setPlatform（值为 undefined/null/''）或 deletePlatform，
   * 它们同样先重读再精确写入。
   */
  function save(data) {
    const disk = load(true);
    const incoming = normalize(data);
    const merged = emptyCredentials();
    for (const platform of PLATFORMS) {
      merged[platform] = { ...disk[platform], ...incoming[platform] };
    }
    return writeAll(merged);
  }

  function getPlatform(platform) {
    assertPlatform(platform);
    return { ...load()[platform] };
  }

  /** 合并写入某平台字段；值为 undefined/null/'' 时删除该字段。 */
  function setPlatform(platform, patch) {
    assertPlatform(platform);
    // 先重读磁盘再打补丁，避免旧缓存覆盖其他进程刚写入的更新。
    const data = load(true);
    const next = { ...data[platform] };
    for (const [key, value] of Object.entries(patch || {})) {
      if (value === undefined || value === null || value === '') {
        delete next[key];
      } else {
        next[key] = value;
      }
    }
    data[platform] = next;
    writeAll(data);
    return getPlatform(platform);
  }

  function deletePlatform(platform) {
    assertPlatform(platform);
    const data = load(true);
    data[platform] = {};
    writeAll(data);
  }

  /**
   * 对外状态：不含任何密钥值，不暴露 dataDir。
   * - configured 只表示已保存凭证（酷狗即有 cookie）；
   * - available 表示所需组件可用（此处默认 true，
   *   platform-api 按酷狗 vendor / 网易云 ncm-cli 是否打包修正）；
   * - qq 的 apiKey 即登录凭证，loggedIn 默认随 configured，
   *   但业务请求确认过期后 loggedIn=false 标记会让它变 false。
   */
  function status() {
    const data = load();
    const qqConfigured = Boolean(data.qq.apiKey);
    const qqLoggedIn = qqConfigured && data.qq.loggedIn !== false;
    const neteaseConfigured = Boolean(
      data.netease.appId && data.netease.privateKey,
    );
    const kugouConfigured = Boolean(data.kugou.cookie);
    const kugouLoggedIn = kugouConfigured && data.kugou.loggedIn === true;
    return {
      platforms: {
        qq: {
          configured: qqConfigured,
          available: true,
          loggedIn: qqLoggedIn,
          accountLabel: qqConfigured ? 'QQ音乐开放平台' : null,
          message: !qqConfigured
            ? '未配置：登录后在浏览器获取 API Key 并保存'
            : qqLoggedIn
              ? '已配置 QQ音乐 API Key'
              : 'QQ音乐登录已过期，请重新获取 API Key 并保存',
        },
        netease: {
          configured: neteaseConfigured,
          available: true,
          loggedIn: neteaseConfigured && data.netease.loggedIn === true,
          accountLabel: neteaseConfigured ? '网易云开放平台' : null,
          message: !neteaseConfigured
            ? '未配置 appId/privateKey（需网易云开放平台已审核用户）'
            : data.netease.loggedIn === true
              ? '已扫码登录'
              : data.netease.loggedIn === false
                ? '网易云登录已过期，请重新扫码登录'
                : '已配置凭证，尚未扫码登录',
        },
        kugou: {
          configured: kugouConfigured,
          available: true,
          loggedIn: kugouLoggedIn,
          accountLabel: kugouLoggedIn ? '酷狗账号' : null,
          message: kugouLoggedIn
            ? '已扫码登录'
            : kugouConfigured
              ? '酷狗登录已过期，请重新扫码登录'
              : '未登录：扫码登录后可看我的歌单，歌单广场与排行榜可直接浏览',
        },
      },
    };
  }

  return {
    dataDir,
    filePath,
    load,
    save,
    getPlatform,
    setPlatform,
    deletePlatform,
    status,
  };
}

module.exports = { createPlatformStore, resolveDataDir, PLATFORMS };
