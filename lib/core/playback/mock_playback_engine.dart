import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models.dart';
import '../lx/lx_plugin_host.dart';
import 'playback_engine.dart';

/// 模拟播放引擎：无真实音频，用定时器推进进度。
///
/// 切歌时先走 lx 解析 URL（体现真实链路），再开始「播放」。
/// 后续换 media_kit 时，把 _startTicker 换成播放器 position 流即可。
class MockPlaybackEngine implements PlaybackEngine {
  MockPlaybackEngine({required LxPluginHost lxHost}) : _lxHost = lxHost;

  final LxPluginHost _lxHost;

  final ValueNotifier<PlaybackSnapshot> _snapshot =
      ValueNotifier(const PlaybackSnapshot());
  final ValueNotifier<Duration> _position = ValueNotifier(Duration.zero);

  Timer? _ticker;

  @override
  ValueListenable<PlaybackSnapshot> get snapshotListenable => _snapshot;

  @override
  ValueListenable<Duration> get positionListenable => _position;

  PlaybackSnapshot get _state => _snapshot.value;

  @override
  Future<void> playQueue(List<Song> queue, int index) async {
    if (queue.isEmpty) return;
    _snapshot.value = PlaybackSnapshot(
      queue: List.unmodifiable(queue),
      index: index.clamp(0, queue.length - 1),
      isPlaying: false,
      isResolving: true,
    );
    _position.value = Duration.zero;
    await _resolveAndPlay();
  }

  @override
  void presetQueue(List<Song> queue, int index) {
    if (queue.isEmpty) return;
    _ticker?.cancel();
    _ticker = null;
    // 全新快照：暂停、未解析、无直链。绝不先播再 toggle 暂停——
    // 解析失败时 toggle 会把暂停态翻成假播放。
    _snapshot.value = PlaybackSnapshot(
      queue: List.unmodifiable(queue),
      index: index.clamp(0, queue.length - 1),
      isPlaying: false,
      isResolving: false,
    );
    _position.value = Duration.zero;
  }

  Future<void> _resolveAndPlay() async {
    final song = _state.currentSong;
    if (song == null) return;
    try {
      final resolved = await _lxHost.resolvePlayUrl(song);
      // 解析期间用户可能已切歌，过期结果直接丢弃。
      if (_state.currentSong?.id != song.id) return;
      _snapshot.value = _state.copyWith(
        isPlaying: true,
        isResolving: false,
        resolvedUrl: resolved.url,
      );
      _startTicker();
    } catch (_) {
      if (_state.currentSong?.id != song.id) return;
      _snapshot.value = _state.copyWith(isPlaying: false, isResolving: false);
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!_state.isPlaying) return;
      final song = _state.currentSong;
      if (song == null) return;
      final next = _position.value + const Duration(milliseconds: 200);
      if (next >= song.duration) {
        unawaited(nextSong());
      } else {
        _position.value = next;
      }
    });
  }

  Future<void> nextSong() => next();

  @override
  Future<void> togglePlayPause() async {
    if (_state.currentSong == null) return;
    // 解析中不接受 toggle，避免把「还没播」翻成假播放态。
    if (_state.isResolving) return;
    if (_state.isPlaying) {
      _snapshot.value = _state.copyWith(isPlaying: false);
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    // 预置队列 / 上次解析失败：还没有直链，先解析再播；
    // 解析失败 _resolveAndPlay 保持暂停，绝不假播放。
    if (_state.resolvedUrl == null) {
      _snapshot.value = _state.copyWith(isResolving: true);
      await _resolveAndPlay();
      return;
    }
    _snapshot.value = _state.copyWith(isPlaying: true);
    _startTicker();
  }

  @override
  Future<void> next() async {
    if (_state.queue.isEmpty) return;
    final index = (_state.index + 1) % _state.queue.length;
    _snapshot.value = _state.copyWith(
      index: index,
      isPlaying: false,
      isResolving: true,
      resolvedUrl: null,
    );
    _position.value = Duration.zero;
    await _resolveAndPlay();
  }

  @override
  Future<void> previous() async {
    if (_state.queue.isEmpty) return;
    // 播了超过 3 秒先回到本曲开头，和主流播放器一致。
    if (_position.value > const Duration(seconds: 3)) {
      _position.value = Duration.zero;
      return;
    }
    final index =
        (_state.index - 1 + _state.queue.length) % _state.queue.length;
    _snapshot.value = _state.copyWith(
      index: index,
      isPlaying: false,
      isResolving: true,
      resolvedUrl: null,
    );
    _position.value = Duration.zero;
    await _resolveAndPlay();
  }

  @override
  Future<void> seek(Duration position) async {
    final song = _state.currentSong;
    if (song == null) return;
    _position.value = position.clamp(Duration.zero, song.duration);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _snapshot.dispose();
    _position.dispose();
  }
}

extension on Duration {
  Duration clamp(Duration min, Duration max) {
    if (this < min) return min;
    if (this > max) return max;
    return this;
  }
}
