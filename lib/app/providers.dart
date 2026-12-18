import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/download/download_manager.dart';
import '../core/lx/lx_host_factory.dart';
import '../core/lx/lx_plugin_host.dart';
import '../core/platform/platform_account.dart';
import '../core/playback/mock_playback_engine.dart';
import '../core/playback/playback_engine.dart';
import '../core/sidecar_rpc.dart';
import '../data/sidecar_music_repository.dart';
import '../domain/models.dart';
import '../domain/music_repository.dart';

/// 全局依赖注入：换真实实现只改这里。
///
/// lx 脚本与三平台 API 共用同一个 Node 边车进程：
/// lxPluginHostProvider 是唯一实例，数据仓库与账号服务都走它的
/// JSON-RPC 通道。边车不可用时仓库自动回退演示数据。
final lxPluginHostProvider = Provider<LxPluginHost>((ref) {
  final host = createLxPluginHost();
  ref.onDispose(() => host.dispose());
  return host;
});

final sidecarRpcProvider = Provider<SidecarRpc>(
  (ref) => ref.watch(lxPluginHostProvider) as SidecarRpc,
);

final musicRepositoryProvider = Provider<MusicRepository>(
  (ref) => SidecarMusicRepository(ref.watch(sidecarRpcProvider)),
);

final platformAccountServiceProvider = Provider<PlatformAccountService>(
  (ref) => PlatformAccountService(ref.watch(sidecarRpcProvider)),
);

/// 三平台登录状态；登录/退出/保存凭证后调 refresh 刷新，
/// 发现页/搜索页据此重新拉真实数据。
class PlatformStatusController
    extends AsyncNotifier<Map<PlatformSource, PlatformAccountStatus>> {
  Future<void>? _refreshing;

  static Map<PlatformSource, PlatformAccountStatus> _demoStatuses() => {
        for (final s in PlatformSource.values)
          s: PlatformAccountStatus(
            source: s,
            message: '边车未启动，当前为演示数据',
          ),
      };

  /// 按内容比较（Map 的 == 是身份比较，新拉的状态永远「不同」，
  /// 会让发现页无谓重拉；PlatformAccountStatus 已实现值相等）。
  static bool _sameStatuses(
    Map<PlatformSource, PlatformAccountStatus> a,
    Map<PlatformSource, PlatformAccountStatus> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  Future<Map<PlatformSource, PlatformAccountStatus>> build() async {
    try {
      return await ref.watch(platformAccountServiceProvider).status();
    } catch (_) {
      // 边车不可用（演示模式）：全部未登录，UI 明示。
      return _demoStatuses();
    }
  }

  /// 刷新登录状态：保留旧数据，不闪全屏 loading；
  /// 同时清仓库缓存，让发现页/搜索页下次拉到登录后的真实数据。
  /// 刷新失败也保留旧数据（无旧数据时才回退演示状态）。
  Future<void> refresh() {
    // 单飞：连点刷新/登录流程多处触发时只跑一次。
    return _refreshing ??= _doRefresh()
        .whenComplete(() {
          _refreshing = null;
        })
        // refresh 永不抛错（旧实现用 AsyncValue.guard 同样如此），
        // 调用方不用到处 try/catch。
        .catchError((Object _) {});
  }

  Future<void> _doRefresh() async {
    final repo = ref.read(musicRepositoryProvider);
    if (repo is SidecarMusicRepository) repo.clearCache();

    final previous = state.valueOrNull;
    if (previous != null) {
      // 带旧数据的 loading：UI 继续显示旧卡片，不转圈、不闪烁。
      state = const AsyncLoading<
              Map<PlatformSource, PlatformAccountStatus>>()
          .copyWithPrevious(state);
    }
    try {
      final next = await ref.read(platformAccountServiceProvider).status();
      // 内容没变就保留旧 Map 实例，监听方按值比较不会误触发重拉。
      state = AsyncData(
        previous != null && _sameStatuses(previous, next) ? previous : next,
      );
    } catch (_) {
      state = AsyncData(previous ?? _demoStatuses());
    }
  }
}

final platformStatusProvider = AsyncNotifierProvider<
    PlatformStatusController,
    Map<PlatformSource, PlatformAccountStatus>>(PlatformStatusController.new);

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
