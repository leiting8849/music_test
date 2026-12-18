import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../domain/models.dart';
import '../widgets/cover_art.dart';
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
  late Future<List<Playlist>> _playlistsFuture;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _playlistsFuture =
        ref.read(musicRepositoryProvider).featuredPlaylists(source: _filter);
  }

  void _onFilterChanged(PlatformSource? source) {
    setState(() {
      _filter = source;
      _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<List<Playlist>>(
          future: _playlistsFuture,
          builder: (context, snapshot) {
            final playlists = snapshot.data ?? const <Playlist>[];
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('发现', style: theme.textTheme.headlineMedium),
                        const SizedBox(height: 4),
                        Text('QQ音乐 · 网易云音乐 · 酷狗音乐，一处听齐',
                            style: theme.textTheme.bodySmall),
                        const SizedBox(height: 16),
                        PlatformFilterChips(
                          selected: _filter,
                          onChanged: _onFilterChanged,
                        ),
                        const SizedBox(height: 20),
                        Text('精选歌单', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),
                // 横滑卡片行
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 196,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      itemCount: playlists.length,
                      itemBuilder: (context, index) {
                        final playlist = playlists[index];
                        return Padding(
                          padding: const EdgeInsets.only(right: 16),
                          child: _PlaylistCard(
                            playlist: playlist,
                            heroTag: 'playlist-cover-${playlist.id}',
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                    child: Text('全部歌单', style: theme.textTheme.titleMedium),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  sliver: SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 190,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      childAspectRatio: 0.78,
                    ),
                    itemCount: playlists.length,
                    itemBuilder: (context, index) {
                      final playlist = playlists[index];
                      return _PlaylistCard(
                        playlist: playlist,
                        heroTag: 'playlist-grid-cover-${playlist.id}',
                        expand: true,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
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
        size: expand ? double.infinity : 150,
        borderRadius: 16,
      ),
    );
    return GestureDetector(
      onTap: () => context.push(
        '/discover/playlist/${playlist.id}?hero=$heroTag',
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
            const SizedBox(height: 2),
            Row(
              children: [
                SourceBadge(source: playlist.source),
                const SizedBox(width: 6),
                Text('${playlist.songCount} 首',
                    style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
