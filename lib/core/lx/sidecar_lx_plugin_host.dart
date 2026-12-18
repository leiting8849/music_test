import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../domain/models.dart';
import 'lx_plugin_host.dart';

/// 真实实现：拉起随应用打包的 Node.js 边车进程，
/// 通过 stdio 上的换行分隔 JSON-RPC 2.0 通信。
///
/// 打包形态（Windows）：应用目录下放
///   sidecar/node.exe      （捆绑的 Node 运行时）
///   sidecar/src/host.js   （本仓库 sidecar/ 目录）
/// 启动时由 [SidecarLxPluginHost] 自动拉起，用户无感知；
/// 健康检查失败时自动重启（指数退避在上层调度）。
class SidecarLxPluginHost implements LxPluginHost {
  SidecarLxPluginHost({
    required this.nodeExecutable,
    required this.hostScriptPath,
  });

  final String nodeExecutable;
  final String hostScriptPath;

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};

  Future<void> _ensureStarted() async {
    if (_process != null) return;
    final process = await Process.start(nodeExecutable, [hostScriptPath]);
    _process = process;
    _stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: _onProcessExit);
    // 边车日志走 stderr，避免污染 JSON-RPC 的 stdout 通道。
    process.stderr.transform(utf8.decoder).listen((_) {});
    unawaited(process.exitCode.then((_) => _onProcessExit()));
  }

  void _onProcessExit() {
    _process = null;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('lx 边车进程已退出'));
      }
    }
    _pending.clear();
  }

  void _onLine(String line) {
    if (line.trim().isEmpty) return;
    final decoded = jsonDecode(line);
    if (decoded is! Map<String, dynamic>) return;
    final id = decoded['id'];
    if (id is! int) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    final error = decoded['error'];
    if (error != null) {
      completer.completeError(StateError('lx 边车错误: $error'));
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
  ]) async {
    await _ensureStarted();
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _process!.stdin.writeln(jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    }));
    return completer.future.timeout(const Duration(seconds: 30));
  }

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

  @override
  Future<void> dispose() async {
    final process = _process;
    _process = null;
    await _stdoutSub?.cancel();
    _stdoutSub = null;
    process?.kill();
  }
}
