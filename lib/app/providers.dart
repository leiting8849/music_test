import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/download/download_manager.dart';
import '../core/lx/lx_host_factory.dart';
import '../core/lx/lx_plugin_host.dart';
import '../core/playback/mock_playback_engine.dart';
import '../core/playback/playback_engine.dart';
import '../data/mock_music_repository.dart';
import '../domain/music_repository.dart';

/// 全局依赖注入：换真实实现只改这里。
final musicRepositoryProvider = Provider<MusicRepository>(
  (ref) => MockMusicRepository(),
);

final lxPluginHostProvider = Provider<LxPluginHost>((ref) {
  // 骨架默认 Mock；桌面打包接入边车时改成 useSidecar: true。
  final host = createLxPluginHost();
  ref.onDispose(() => host.dispose());
  return host;
});

final playbackEngineProvider = Provider<PlaybackEngine>((ref) {
  final engine = MockPlaybackEngine(lxHost: ref.watch(lxPluginHostProvider));
  ref.onDispose(engine.dispose);
  return engine;
});

final downloadManagerProvider = Provider<DownloadManager>((ref) {
  final manager = MockDownloadManager(lxHost: ref.watch(lxPluginHostProvider));
  ref.onDispose(manager.dispose);
  return manager;
});

/// 低频播放状态（切歌/播放暂停）。用 select 订阅字段，
/// 避免无关字段变化时重建。
class PlayerController extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() {
    final engine = ref.watch(playbackEngineProvider);
    void listener() => state = engine.snapshotListenable.value;
    engine.snapshotListenable.addListener(listener);
    ref.onDispose(() => engine.snapshotListenable.removeListener(listener));
    return engine.snapshotListenable.value;
  }
}

final playerControllerProvider =
    NotifierProvider<PlayerController, PlaybackSnapshot>(PlayerController.new);

/// 高频进度单独暴露：只有进度条/时间/歌词部件订阅，
/// tick 时不触发 Riverpod 状态变化，不重建整个界面。
final playbackPositionProvider = Provider<ValueListenable<Duration>>(
  (ref) => ref.watch(playbackEngineProvider).positionListenable,
);
