import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models.dart';
import '../lx/lx_plugin_host.dart';

enum DownloadStatus { queued, resolving, downloading, paused, completed, failed }

class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.song,
    required this.quality,
    required this.savePath,
    this.status = DownloadStatus.queued,
    this.progress = 0,
    this.resolvedUrl,
    this.errorMessage,
  });

  final String id;
  final Song song;
  final AudioQuality quality;

  /// 保存路径（Dart 侧决定，如 ~/Music/Echo/歌手 - 歌名.flac）。
  final String savePath;
  final DownloadStatus status;

  /// 0..1
  final double progress;
  final String? resolvedUrl;
  final String? errorMessage;

  DownloadTask copyWith({
    DownloadStatus? status,
    double? progress,
    String? resolvedUrl,
    String? errorMessage,
  }) {
    return DownloadTask(
      id: id,
      song: song,
      quality: quality,
      savePath: savePath,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      resolvedUrl: resolvedUrl ?? this.resolvedUrl,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// 下载管理器抽象接口。
///
/// 下载链路：LxPluginHost.resolveDownloadUrl(song) 解析直链
///           → Dart 侧流式下载到 savePath，汇报进度。
/// 真实实现用 HttpClient/dio 的流式响应写文件，支持断点续传（Range）；
/// 骨架用 Mock 模拟进度。
abstract interface class DownloadManager {
  ValueListenable<List<DownloadTask>> get tasksListenable;

  Future<DownloadTask> enqueue(
    Song song, {
    AudioQuality quality = AudioQuality.lossless,
    String? savePath,
  });

  Future<void> pause(String taskId);
  Future<void> resume(String taskId);
  Future<void> cancel(String taskId);
  void dispose();
}

class MockDownloadManager implements DownloadManager {
  MockDownloadManager({required LxPluginHost lxHost}) : _lxHost = lxHost;

  final LxPluginHost _lxHost;
  final ValueNotifier<List<DownloadTask>> _tasks = ValueNotifier(const []);
  final Map<String, Timer> _timers = {};
  int _nextId = 1;

  @override
  ValueListenable<List<DownloadTask>> get tasksListenable => _tasks;

  void _update(DownloadTask task) {
    _tasks.value = [
      for (final t in _tasks.value)
        if (t.id == task.id) task else t,
    ];
  }

  DownloadTask? _byId(String id) {
    for (final t in _tasks.value) {
      if (t.id == id) return t;
    }
    return null;
  }

  @override
  Future<DownloadTask> enqueue(
    Song song, {
    AudioQuality quality = AudioQuality.lossless,
    String? savePath,
  }) async {
    var task = DownloadTask(
      id: 'dl-${_nextId++}',
      song: song,
      quality: quality,
      savePath: savePath ?? 'Music/Echo/${song.artist} - ${song.title}.flac',
      status: DownloadStatus.resolving,
    );
    _tasks.value = [..._tasks.value, task];
    try {
      final resolved = await _lxHost.resolveDownloadUrl(song, quality: quality);
      task = task.copyWith(
        status: DownloadStatus.downloading,
        resolvedUrl: resolved.url,
      );
      _update(task);
      _startProgress(task.id);
    } catch (e) {
      task = task.copyWith(status: DownloadStatus.failed, errorMessage: '$e');
      _update(task);
    }
    return _byId(task.id) ?? task;
  }

  void _startProgress(String taskId) {
    _timers[taskId]?.cancel();
    _timers[taskId] = Timer.periodic(const Duration(milliseconds: 120), (_) {
      final task = _byId(taskId);
      if (task == null || task.status != DownloadStatus.downloading) return;
      final progress = (task.progress + 0.04).clamp(0.0, 1.0);
      _update(task.copyWith(
        progress: progress,
        status: progress >= 1
            ? DownloadStatus.completed
            : DownloadStatus.downloading,
      ));
      if (progress >= 1) _timers.remove(taskId)?.cancel();
    });
  }

  @override
  Future<void> pause(String taskId) async {
    final task = _byId(taskId);
    if (task == null) return;
    _timers.remove(taskId)?.cancel();
    _update(task.copyWith(status: DownloadStatus.paused));
  }

  @override
  Future<void> resume(String taskId) async {
    final task = _byId(taskId);
    if (task == null) return;
    _update(task.copyWith(status: DownloadStatus.downloading));
    _startProgress(taskId);
  }

  @override
  Future<void> cancel(String taskId) async {
    _timers.remove(taskId)?.cancel();
    _tasks.value = _tasks.value.where((t) => t.id != taskId).toList();
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _tasks.dispose();
  }
}
