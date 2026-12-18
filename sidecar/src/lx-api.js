'use strict';

/**
 * lx 自定义音源脚本的 API 注入（基础实现）。
 *
 * lx 脚本的通行约定：脚本通过全局 `lx` 对象与宿主交互，
 * 用 lx.on('request', handler) 注册解析处理器，
 * handler 收到 { source, action, info } 后返回 Promise<string>（直链）。
 * 脚本还会用到 lx.request 做 HTTP 请求、lx.utils 做加解密等。
 *
 * 这里实现骨架所需的核心子集；接入真实脚本生态时，
 * 按 lx-music 桌面版的 API 面逐步补齐 utils。
 *
 * 安全边界（重要）：脚本运行在 Node vm 上下文里，但 vm 不是
 * 安全边界——脚本与边车同进程、同权限，恶意脚本可逃逸访问
 * 本机文件与网络。只能导入用户明确信任的脚本，不要把 vm
 * 当作隔离不可信代码的手段。
 */

const EVENT_NAMES = {
  request: 'request',
  inited: 'inited',
  updateAlert: 'updateAlert',
};

/** 解析脚本头注释里的元信息（@name / @version / @author 等）。 */
function parseScriptMeta(code) {
  const meta = { name: '', version: '', author: '', description: '' };
  const head = code.slice(0, 4000);
  for (const key of Object.keys(meta)) {
    const match = head.match(new RegExp('@' + key + '\\s+(.+)'));
    if (match) meta[key] = match[1].trim();
  }
  return meta;
}

/**
 * 为一个脚本创建 lx API 对象。
 * @param {object} scriptInfo 脚本元信息
 * @param {(handler: Function) => void} onRequestHandler 注册解析处理器
 */
function createLxApi(scriptInfo, onRequestHandler) {
  return {
    EVENT_NAMES,
    version: '2.0.0',
    env: 'desktop',
    currentScriptInfo: scriptInfo,

    on(eventName, handler) {
      if (eventName === EVENT_NAMES.request && typeof handler === 'function') {
        onRequestHandler(handler);
      }
    },

    send(eventName, data) {
      // inited 事件：脚本声明自己支持的音源。
      if (eventName === EVENT_NAMES.inited && data && data.sources) {
        scriptInfo.sources = Object.keys(data.sources);
      }
    },

    /**
     * HTTP 请求：lx 约定为 callback 风格，
     * request(url, options, (err, resp, body) => {})，
     * resp 含 statusCode / headers / body。
     */
    request(url, options, callback) {
      if (typeof options === 'function') {
        callback = options;
        options = {};
      }
      options = options || {};
      const controller = new AbortController();
      const timeout = setTimeout(
        () => controller.abort(),
        options.timeout || 15000,
      );
      fetch(url, {
        method: (options.method || 'get').toUpperCase(),
        headers: options.headers || {},
        body: options.body,
        signal: controller.signal,
      })
        .then(async (res) => {
          clearTimeout(timeout);
          const text = await res.text();
          let body = text;
          try {
            body = JSON.parse(text);
          } catch (_) {
            /* 非 JSON 时原样返回文本 */
          }
          const headers = {};
          res.headers.forEach((v, k) => {
            headers[k] = v;
          });
          callback(null, { statusCode: res.status, headers, body }, body);
        })
        .catch((err) => {
          clearTimeout(timeout);
          callback(err, null, null);
        });
      // lx 约定返回一个可取消的函数。
      return () => controller.abort();
    },

    utils: {
      buffer: {
        from: (...args) => Buffer.from(...args),
        bufToString: (buf, format) => Buffer.from(buf).toString(format),
      },
      crypto: {
        // 占位：真实脚本常用的 md5/aes/rsa 在此补齐，
        // Node 内置 crypto 可直接支撑。
        md5: (str) =>
          require('crypto').createHash('md5').update(str).digest('hex'),
      },
    },
  };
}

module.exports = { createLxApi, parseScriptMeta, EVENT_NAMES };
