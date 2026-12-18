import '../core/sidecar_rpc.dart';
import '../domain/models.dart';
import '../domain/music_repository.dart';
import 'mock_music_repository.dart';

class _CacheEntry<T> {
  const _CacheEntry(this.value, this.storedAt);

  final T value;
  final DateTime storedAt;
}

/// 歌单/榜单列表的缓存值：连同当时的演示标记与平台错误一起存，
/// 命中缓存时恢复，避免 usingDemoData / lastErrors 与数据对不上。
class _PlaylistListResult {
  const _PlaylistListResult(this.playlists, this.usingDemoData, this.errors);

  final List<Playlist> playlists;
  final bool usingDemoData;
  final Map<String, String> errors;
}

/// 真实数据仓库：三平台 API 都在 Node 边车里（platform.*），
/// Flutter 只做统一模型映射与缓存。
///
/// 回退策略（绝不白屏）：
/// - 边车不可用 / 调用失败 / 全部平台未配置 → 演示数据；
/// - 单个平台失败 → 其他平台真实数据照常，失败原因记在 [lastErrors]，
///   「我的」页平台卡片会明示状态，引导一键登录；
/// - 单平台筛选时该平台真实返回空且无错误 → 尊重空结果，
///   不拿演示数据冒充（全平台查询返回空则无法区分未配置与真实空，
///   保守回退演示）。
///
/// 缓存带 TTL（默认 5 分钟）：列表、歌单详情、歌单歌曲都缓存，
/// 过期自动重拉；登录状态变化时上层调 [clearCache] 立即失效。
class SidecarMusicRepository implements MusicRepository {
  SidecarMusicRepository(
    this._rpc, {
    MockMusicRepository? fallback,
    this.cacheTtl = const Duration(minutes: 5),
    DateTime Function()? clock,
  })  : _fallback = fallback ?? MockMusicRepository(),
        _clock = clock ?? DateTime.now;

  final SidecarRpc _rpc;
  final MockMusicRepository _fallback;
  final DateTime Function() _clock;

  /// 缓存有效期；传 Duration.zero 可关闭缓存（测试用）。
  final Duration cacheTtl;

  /// 最近一次各平台错误（source.name -> 原因），UI 明示用。
  /// 部分平台失败时真实数据照常返回，错误保留在这里不被吞掉。
  final Map<String, String> lastErrors = {};

  /// 最近一次是否用了演示数据回退。
  bool usingDemoData = false;

  final Map<String, _CacheEntry<Playlist>> _playlistCache = {};
  final Map<String, _CacheEntry<List<Song>>> _songCache = {};
  final Map<String, _CacheEntry<_PlaylistListResult>> _listCache = {};

  /// 清空全部缓存（登录/退出/保存凭证后刷新状态时调用），
  /// 下一次拉取走边车拿最新数据。lastErrors / usingDemoData
  /// 是「最近一次拉取」的诊断信息，不在这里清，下次拉取会更新。
  void clearCache() {
    _playlistCache.clear();
    _songCache.clear();
    _listCache.clear();
  }

  T? _fresh<T>(Map<String, _CacheEntry<T>> cache, String key) {
    final entry = cache[key];
    if (entry == null) return null;
    if (_clock().difference(entry.storedAt) < cacheTtl) return entry.value;
    cache.remove(key);
    return null;
  }

  void _store<T>(Map<String, _CacheEntry<T>> cache, String key, T value) {
    cache[key] = _CacheEntry(value, _clock());
  }

  List<Playlist> _parsePlaylists(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  List<Song> _parseSongs(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  void _recordErrors(Object? raw) {
    lastErrors.clear();
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v != null && '$v'.isNotEmpty) lastErrors['$k'] = '$v';
      });
    }
  }

  void _cachePlaylists(List<Playlist> playlists) {
    for (final p in playlists) {
      _store(_playlistCache, p.id, p);
    }
  }

  /// 单平台筛选且该平台无错误时，空结果是真实的，尊重它。
  bool _respectEmpty(PlatformSource? source) =>
      source != null &&
      !lastErrors.containsKey(source.name) &&
      !lastErrors.containsKey('sidecar');

  Future<List<Playlist>> _playlistList(
    String kind,
    PlatformSource? source,
  ) async {
    final cacheKey = '$kind:${source?.name ?? 'all'}';
    final cached = _fresh(_listCache, cacheKey);
    if (cached != null) {
      usingDemoData = cached.usingDemoData;
      lastErrors
        ..clear()
        ..addAll(cached.errors);
      return cached.playlists;
    }

    try {
      final r = await _rpc.callRpc(
        kind == 'featured' ? 'platform.playlists' : 'platform.charts',
        {if (source != null) 'source': source.name},
      );
      _recordErrors(r['errors']);
      final playlists =
          _parsePlaylists(r[kind == 'featured' ? 'playlists' : 'charts']);
      if (playlists.isNotEmpty || _respectEmpty(source)) {
        usingDemoData = false;
        _cachePlaylists(playlists);
        _store(
          _listCache,
          cacheKey,
          _PlaylistListResult(
            playlists,
            false,
            Map<String, String>.unmodifiable(lastErrors),
          ),
        );
        return playlists;
      }
    } catch (e) {
      lastErrors['sidecar'] = '$e';
    }

    usingDemoData = true;
    final demo = kind == 'featured'
        ? await _fallback.featuredPlaylists(source: source)
        : await _fallback.charts(source: source);
    _cachePlaylists(demo);
    // 演示回退不进列表缓存：边车恢复/登录后下一次拉取立刻拿真实
    // 数据，不被 TTL 挡住（真实结果才缓存）。
    return demo;
  }

  @override
  Future<List<Playlist>> featuredPlaylists({PlatformSource? source}) =>
      _playlistList('featured', source);

  @override
  Future<List<Playlist>> charts({PlatformSource? source}) =>
      _playlistList('charts', source);

  @override
  Playlist? playlistById(String playlistId) =>
      _fresh(_playlistCache, playlistId) ?? _fallback.playlistById(playlistId);

  @override
  Future<List<Song>> playlistSongs(String playlistId) async {
    final cached = _fresh(_songCache, playlistId);
    if (cached != null) return cached;
    // 演示歌单 id 直接走演示数据，不打边车。
    if (_fallback.playlistById(playlistId) != null &&
        !playlistId.contains(':')) {
      return _fallback.playlistSongs(playlistId);
    }
    // 缓存未命中就走详情拉取——哪怕 playlistById 查不到这个歌单
    // （深链/重启后直接进详情页），详情接口会把歌单与歌曲一起带回。
    try {
      final r = await _rpc.callRpc(
        'platform.playlistDetail',
        {'playlistId': playlistId},
        const Duration(seconds: 60),
      );
      final songs = _parseSongs(r['songs']);
      final playlistRaw = r['playlist'];
      if (playlistRaw is Map) {
        final playlist =
            Playlist.fromJson(Map<String, dynamic>.from(playlistRaw));
        _store(_playlistCache, playlist.id, playlist);
      }
      final err = r['error'];
      if (err == null) {
        // 真实空歌单也缓存（TTL 内不重复打边车），错误结果不缓存。
        _store(_songCache, playlistId, songs);
        lastErrors.remove('detail');
        return songs;
      }
      lastErrors['detail'] = '$err';
    } catch (e) {
      lastErrors['detail'] = '$e';
    }
    // 真实歌单拉不到时返回空列表，页面显示空状态提示而非白屏。
    return const [];
  }

  @override
  Future<List<Song>> search(String query, {PlatformSource? source}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final r = await _rpc.callRpc('platform.search', {
        'query': q,
        if (source != null) 'source': source.name,
      });
      _recordErrors(r['errors']);
      final songs = _parseSongs(r['songs']);
      if (songs.isNotEmpty) {
        usingDemoData = false;
        return songs;
      }
      // 全部平台未配置/失败时回退演示搜索，保证能搜到东西；
      // 只要有平台真实返回过（errors 为空）就尊重空结果，
      // 单平台筛选时该平台无错误同样尊重空结果。
      if (lastErrors.isEmpty || _respectEmpty(source)) {
        usingDemoData = false;
        return songs;
      }
    } catch (e) {
      lastErrors['sidecar'] = '$e';
    }
    usingDemoData = true;
    return _fallback.search(q, source: source);
  }
}
