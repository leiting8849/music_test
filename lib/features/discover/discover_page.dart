import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models.dart';
import '../widgets/cover_art.dart';
import '../widgets/demo_data_banner.dart';
import '../widgets/source_badge.dart';

/// 发现页：平台筛选 + 歌单卡片横滑 + 网格。
/// 页面保活（IndexedStack），切走再回来筛选与滚动位置都在。
class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({super.key});

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage> {
  PlatformSource? _filter;

  /// 上次见到的已登录/已连接平台集合。刷新状态（loading -> data）
  /// 时集合没变就不重拉，避免每次刷新都重新请求歌单。
  Set<PlatformSource>? _lastConnected;
  late Future<List<Playlist>> _playlistsFuture;
  late Future<List<Playlist>> _chartsFuture;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final repo = ref.read(musicRepositoryProvider);
    _playlistsFuture = repo.featuredPlaylists(source: _filter);
    _chartsFuture = repo.charts(source: _filter);
  }

  void _onFilterChanged(PlatformSource? source) {
    setState(() {
      _filter = source;
      _load();
    });
  }

  void _retry() {
    setState(_load);
  }

  @override
  Widget build(BuildContext context) {
    // 登录状态变化后自动刷新真实数据（演示 -> 真实歌单）。
    // 只比较已登录/已连接平台集合：状态刷新但集合没变时不重拉，
    // 首次拿到状态只记录不重拉（initState 已按当前状态加载过）。
    ref.listen(platformStatusProvider, (previous, next) {
      final statuses = next.value;
      if (statuses == null) return;
      final connected = {
        for (final entry in statuses.entries)
          if (entry.value.connected) entry.key,
      };
      final last = _lastConnected;
      _lastConnected = connected;
      if (last != null &&
          (last.length != connected.length ||
              !last.containsAll(connected))) {
        setState(_load);
      }
    });
    final repository = ref.watch(musicRepositoryProvider);
    final theme = Theme.of(context);
    // 窄窗口收一点左右边距，给卡片和文字多留宽度。
    final horizontalPadding =
        MediaQuery.sizeOf(context).width < 640 ? 16.0 : 24.0;
    // 卡片文字区高度随系统字号缩放，避免大字号时溢出：
    // 标题 16px*1.3 + 间距 + 徽标行约 20px。
    // 不设上限钳制：系统字号多大，文字区就长多高，
    // 否则大字号时卡片文字被裁/溢出。
    final textScale = (MediaQuery.textScalerOf(context).scale(10) / 10)
        .clamp(1.0, double.infinity);
    final cardTextHeight = 8 + 4 + (21 + 20) * textScale;
    // 横滑卡片：封面 150 + 文字区 + 底部余量。
    // 旧值 196 小于内容实际高度（约 201+），底部文字被裁。
    final horizontalCardHeight = 150 + cardTextHeight + 14;

    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<List<Playlist>>(
          future: _playlistsFuture,
          builder: (context, snapshot) {
            final playlists = snapshot.data ?? const <Playlist>[];
            final isLoading = snapshot.connectionState ==
                    ConnectionState.waiting &&
                playlists.isEmpty;
            final hasError = snapshot.hasError && playlists.isEmpty;
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        horizontalPadding, 24, horizontalPadding, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('发现', style: theme.textTheme.headlineMedium),
                        const SizedBox(height: 6),
                        // 三个平台用带品牌色点的深色粗字逐个列出，
                        // 不再是一行浅灰小字（旧版几乎看不清）。
                        const _PlatformLegend(),
                        const SizedBox(height: 16),
                        PlatformFilterChips(
                          selected: _filter,
                          onChanged: _onFilterChanged,
                        ),
                        const SizedBox(height: 12),
                        DemoDataBanner(repository: repository),
                        const SizedBox(height: 8),
                        Text('精选歌单', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),
                if (isLoading)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(24, 32, 24, 48),
                      child: Column(
                        children: [
                          CircularProgressIndicator(color: echoAccentDark),
                          SizedBox(height: 14),
                          Text(
                            '正在加载歌单…',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: echoTextMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (hasError)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
                      child: Column(
                        children: [
                          const Icon(Icons.cloud_off_rounded,
                              size: 36, color: echoTextMuted),
                          const SizedBox(height: 12),
                          const Text(
                            '歌单加载失败',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: echoTextPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            '请检查网络后重试',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: echoTextMuted,
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton(
                            onPressed: _retry,
                            style: FilledButton.styleFrom(
                              backgroundColor: echoAccentDark,
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('重新加载'),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (playlists.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(24, 32, 24, 48),
                      child: Column(
                        children: [
                          Icon(Icons.library_music_rounded,
                              size: 36, color: echoTextMuted),
                          SizedBox(height: 12),
                          Text(
                            '暂无歌单',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: echoTextPrimary,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            '换个平台筛选试试',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: echoTextMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  // 横滑卡片行
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: horizontalCardHeight,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.symmetric(
                            horizontal: horizontalPadding),
                        itemCount: playlists.length,
                        itemBuilder: (context, index) {
                          final playlist = playlists[index];
                          return Padding(
                            padding: const EdgeInsets.only(right: 16),
                            child: _PlaylistCard(
                              playlist: playlist,
                              heroTag:
                                  'playlist-cover-${playlist.source.name}-${playlist.id}',
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  // 排行榜横滑行（网易云无官方排行榜，该平台筛选时为空）
                  SliverToBoxAdapter(
                    child: FutureBuilder<List<Playlist>>(
                      future: _chartsFuture,
                      builder: (context, chartSnapshot) {
                        final charts =
                            chartSnapshot.data ?? const <Playlist>[];
                        if (charts.isEmpty) return const SizedBox.shrink();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                  horizontalPadding, 24, horizontalPadding, 12),
                              child: Text('排行榜',
                                  style: theme.textTheme.titleMedium),
                            ),
                            SizedBox(
                              height: horizontalCardHeight,
                              child: ListView.builder(
                                scrollDirection: Axis.horizontal,
                                padding: EdgeInsets.symmetric(
                                    horizontal: horizontalPadding),
                                itemCount: charts.length,
                                itemBuilder: (context, index) {
                                  final chart = charts[index];
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 16),
                                    child: _PlaylistCard(
                                      playlist: chart,
                                      heroTag:
                                          'chart-cover-${chart.source.name}-${chart.id}',
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                          horizontalPadding, 24, horizontalPadding, 12),
                      child:
                          Text('全部歌单', style: theme.textTheme.titleMedium),
                    ),
                  ),
                  // 网格：按实际列宽算 mainAxisExtent（封面边长=列宽，
                  // 再加文字区高度），任意窗口宽度都不溢出。
                  // 旧版固定 childAspectRatio 0.78 在窄列时临界溢出。
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      const spacing = 16.0;
                      const maxCellWidth = 190.0;
                      final available =
                          constraints.crossAxisExtent - horizontalPadding * 2;
                      var columns =
                          (available / (maxCellWidth + spacing)).ceil();
                      if (columns < 1) columns = 1;
                      final cellWidth =
                          (available - spacing * (columns - 1)) / columns;
                      return SliverPadding(
                        // 底部留足 40，避免最后一行贴着播放器被遮挡感。
                        padding: EdgeInsets.fromLTRB(
                            horizontalPadding, 0, horizontalPadding, 40),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            mainAxisSpacing: spacing,
                            crossAxisSpacing: spacing,
                            mainAxisExtent: cellWidth + cardTextHeight + 6,
                          ),
                          itemCount: playlists.length,
                          itemBuilder: (context, index) {
                            final playlist = playlists[index];
                            return _PlaylistCard(
                              playlist: playlist,
                              heroTag:
                                  'playlist-grid-cover-${playlist.source.name}-${playlist.id}',
                              expand: true,
                            );
                          },
                        ),
                      );
                    },
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 副标题平台行：品牌色点 + 加深品牌色粗字，逐个平台列出。
class _PlatformLegend extends StatelessWidget {
  const _PlatformLegend();

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final source in PlatformSource.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: source.brandColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                source.label,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: source.darkBrandColor,
                ),
              ),
            ],
          ),
        const Text(
          '一处听齐',
          style: TextStyle(
            fontSize: 13.5,
            height: 1.3,
            fontWeight: FontWeight.w600,
            color: echoTextMuted,
          ),
        ),
      ],
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.playlist,
    required this.heroTag,
    this.expand = false,
  });

  final Playlist playlist;
  final String heroTag;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cover = Hero(
      tag: heroTag,
      child: CoverArt(
        seed: playlist.coverSeed,
        coverUrl: playlist.coverUrl,
        size: expand ? double.infinity : 150,
        borderRadius: 16,
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push(
          '/discover/playlist/${Uri.encodeComponent(playlist.id)}'
            '?hero=${Uri.encodeComponent(heroTag)}',
        ),
        child: SizedBox(
          width: expand ? null : 150,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (expand)
                AspectRatio(aspectRatio: 1, child: cover)
              else
                cover,
              const SizedBox(height: 8),
              Text(
                playlist.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: SourceBadge(source: playlist.source),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      '${playlist.songCount} 首',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: echoTextMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
