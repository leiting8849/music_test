import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../domain/models.dart';
import '../sidecar_rpc.dart';
import 'lx_plugin_host.dart';

/// 边车 stderr / 协议异常日志的脱敏：截断 + 打码密钥形态，
/// 保证日志可看又不泄漏凭证（QQ key 形如 qmk-…、Bearer token、
/// apiKey=/cookie= 等键值对）。
String redactSidecarLogLine(String line) {
  var out = line
      .replaceAll(RegExp(r'qmk-[A-Za-z0-9_-]+'), 'qmk-***')
      .replaceAllMapped(
        RegExp(r'(Bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false),
        (m) => '${m[1]}***',
      )
      .replaceAllMapped(
        RegExp(
          r'((?:api[_-]?key|private[_-]?key|access[_-]?token|cookie|'
          r'authorization)\s*[:=]\s*)\S+',
          caseSensitive: false,
        ),
        (m) => '${m[1]}***',
      );
  if (out.length > 500) out = '${out.substring(0, 500)}…(已截断)';
  return out;
}

/// 真实实现：拉起随应用打包的 Node.js 边车进程，
/// 通过 stdio 上的换行分隔 JSON-RPC 2.0 通信。
///
/// 打包形态（Windows）：应用目录下放
///   sidecar/node.exe      （捆绑的 Node 运行时）
///   sidecar/src/host.js   （本仓库 sidecar/ 目录）
/// 启动时由 [SidecarLxPluginHost] 自动拉起，用户无感知；
/// 健康检查失败时自动重启（指数退避在上层调度）。
class SidecarLxPluginHost implements LxPluginHost, SidecarRpc {
  SidecarLxPluginHost({
    required this.nodeExecutable,
    required this.hostScriptPath,
  });

  final String nodeExecutable;
  final String hostScriptPath;

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;

  /// 正在进行的启动（单飞）：并发调用共享同一次 Process.start，
  /// 失败后清空，下一次调用可重试。
  Future<void>? _starting;

  /// 代次：dispose 时递增，让「启动途中被 dispose」的进程
  /// 在拉起后立刻被杀掉，而不是留下一个没人管的边车。
  int _generation = 0;

  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};

  Future<void> _ensureStarted() {
    if (_process != null) return Future<void>.value();
    final inFlight = _starting;
    if (inFlight != null) return inFlight;
    late final Future<void> future;
    future = _start().whenComplete(() {
      if (identical(_starting, future)) _starting = null;
    });
    _starting = future;
    return future;
  }

  Future<void> _start() async {
    final generation = _generation;
    final process = await Process.start(nodeExecutable, [hostScriptPath]);
    if (generation != _generation) {
      // 启动途中被 dispose/restart：这个进程已无人认领，直接杀掉。
      process.kill();
      throw StateError('lx 边车启动已被取消');
    }
    _process = process;
    _stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onError: (Object e) {
            debugPrint(
              '[sidecar] stdout 异常: ${redactSidecarLogLine('$e')}',
            );
            _onProcessExit(process);
          },
          onDone: () => _onProcessExit(process),
        );
    // 边车日志走 stderr，避免污染 JSON-RPC 的 stdout 通道；
    // 脱敏后打出来，排障时不至于两眼一抹黑。
    _stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.trim().isEmpty) return;
            debugPrint('[sidecar] ${redactSidecarLogLine(line)}');
          },
          onError: (Object e) {
            debugPrint(
              '[sidecar] stderr 异常: ${redactSidecarLogLine('$e')}',
            );
          },
        );
    // stdin 管道断开时 done 会带错完成，提前挂处理器防未捕获异常。
    unawaited(process.stdin.done.then((_) {}, onError: (Object _) {}));
    // 捕获进程实例：旧进程的退出回调不能误杀重启后的新进程。
    unawaited(process.exitCode.then((_) => _onProcessExit(process)));
  }

  void _failAllPending(Object error) {
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
    }
  }

  void _onProcessExit(Process process) {
    // 只认当前进程的退出；已 dispose 或已被新进程取代时忽略。
    if (!identical(_process, process)) return;
    _process = null;
    unawaited(_stdoutSub?.cancel() ?? Future<void>.value());
    unawaited(_stderrSub?.cancel() ?? Future<void>.value());
    _stdoutSub = null;
    _stderrSub = null;
    _failAllPending(StateError('lx 边车进程已退出'));
  }

  void _onLine(String line) {
    if (line.trim().isEmpty) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      // stdout 上混入非 JSON 行（脚本 console.log 等）不能拖垮通道。
      debugPrint(
        '[sidecar] 忽略非 JSON 输出: ${redactSidecarLogLine(line)}',
      );
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    final id = decoded['id'];
    if (id is! int) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    final error = decoded['error'];
    if (error != null) {
      completer.completeError(
        StateError('lx 边车错误: ${redactSidecarLogLine('$error')}'),
      );
    } else {
      final result = decoded['result'];
      completer.complete(
        result is Map<String, dynamic> ? result : <String, dynamic>{},
      );
    }
  }

  Future<Map<String, dynamic>> _call(
    String method, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 30),
  ]) async {
    await _ensureStarted();
    final process = _process;
    if (process == null) {
      // 启动后、发请求前进程恰好退出。
      throw StateError('lx 边车进程已退出');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    try {
      process.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }));
    } catch (_) {
      _pending.remove(id);
      _onProcessExit(process);
      throw StateError('lx 边车管道已断开');
    }
    // 不逐条 flush：writeln 已进管道缓冲，逐条 flush 反而可能与
    // 并发 writeln 撞 IOSink 状态；管道断开由 exitCode 回调
    // 统一以错误完成 pending。
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(id);
      rethrow;
    }
  }

  /// platform.* 等边车方法的通用入口（与 lx.* 共用同一进程）。
  @override
  Future<Map<String, dynamic>> callRpc(
    String method, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 45),
  ]) =>
      _call(method, params, timeout);

  Map<String, dynamic> _songParams(Song song, AudioQuality quality) => {
        'song': {
          'id': song.id,
          'title': song.title,
          'artist': song.artist,
          'album': song.album,
          'source': song.source.lxCode,
          'platformSongId': song.platformSongId,
          'durationSeconds': song.duration.inSeconds,
        },
        'quality': quality.name,
      };

  ResolvedUrl _toResolvedUrl(Map<String, dynamic> r, AudioQuality quality) {
    final headers = <String, String>{};
    final rawHeaders = r['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) => headers['$k'] = '$v');
    }
    return ResolvedUrl(
      url: r['url'] as String? ?? '',
      quality: quality,
      headers: headers,
    );
  }

  @override
  Future<LxHealth> healthCheck() async {
    try {
      final r = await _call('ping');
      return LxHealth(
        ok: r['ok'] == true,
        scriptCount: (r['scriptCount'] as num?)?.toInt() ?? 0,
        message: r['message'] as String? ?? '',
      );
    } catch (e) {
      return LxHealth(ok: false, message: '$e');
    }
  }

  @override
  Future<LxScriptInfo> importScript({
    String? url,
    String? filePath,
    String? code,
  }) async {
    final r = await _call('lx.importScript', {
      if (url != null) 'url': url,
      if (filePath != null) 'filePath': filePath,
      if (code != null) 'code': code,
    });
    return LxScriptInfo(
      id: r['id'] as String? ?? '',
      name: r['name'] as String? ?? '未命名脚本',
      version: r['version'] as String? ?? '',
      author: r['author'] as String? ?? '',
      sources: (r['sources'] as List?)?.map((e) => '$e').toList() ?? const [],
    );
  }

  @override
  Future<LxValidation> validateScript(String scriptId) async {
    final r = await _call('lx.validateScript', {'scriptId': scriptId});
    return LxValidation(
      ok: r['ok'] == true,
      message: r['message'] as String? ?? '',
    );
  }

  @override
  Future<ResolvedUrl> resolvePlayUrl(
    Song song, {
    AudioQuality quality = AudioQuality.high,
  }) async {
    final r = await _call('lx.resolvePlayUrl', _songParams(song, quality));
    return _toResolvedUrl(r, quality);
  }

  @override
  Future<ResolvedUrl> resolveDownloadUrl(
    Song song, {
    AudioQuality quality = AudioQuality.lossless,
  }) async {
    final r = await _call('lx.resolveDownloadUrl', _songParams(song, quality));
    return _toResolvedUrl(r, quality);
  }

  @override
  Future<void> restart() async {
    await dispose();
    await _ensureStarted();
  }

  /// 优雅关闭：先立即以错误完成所有 pending（调用方不用等超时），
  /// 再发 shutdown RPC（id=0，不等响应）、关 stdin、等进程退出，
  /// 超时才 kill。dispose 后可再次 _ensureStarted（restart 走此路）。
  @override
  Future<void> dispose() async {
    _generation++;
    final process = _process;
    _process = null;
    final starting = _starting;
    _starting = null;
    _failAllPending(StateError('lx 边车已关闭'));

    if (process == null) {
      // 启动途中被 dispose：等它拉起后被代次校验杀掉（短超时兜底）。
      if (starting != null) {
        try {
          await starting.timeout(const Duration(seconds: 2));
        } catch (_) {
          // 启动取消/失败都属预期，忽略。
        }
      }
      return;
    }

    try {
      process.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': 0,
        'method': 'shutdown',
        'params': <String, dynamic>{},
      }));
      await process.stdin.flush().timeout(const Duration(milliseconds: 500));
    } catch (_) {
      // 管道已断就直接走关 stdin / kill 路径。
    }
    try {
      await process.stdin.close().timeout(const Duration(milliseconds: 500));
    } catch (_) {
      // 同上。
    }

    var exited = false;
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
      exited = true;
    } on TimeoutException {
      // 还没退，下面 kill。
    }
    if (!exited) {
      process.kill();
      try {
        await process.exitCode.timeout(const Duration(seconds: 1));
        exited = true;
      } on TimeoutException {
        // SIGTERM 无效再强杀。
      }
    }
    if (!exited) {
      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {
        // 平台不支持该信号时忽略，进程随父进程退出。
      }
    }

    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
  }
}
