import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../domain/models.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart';
import '../widgets/source_badge.dart';

/// 歌单详情：封面 Hero 进入，1000 首长列表虚拟化滚动。
class PlaylistPage extends ConsumerStatefulWidget {
  const PlaylistPage({
    super.key,
    required this.playlistId,
    this.heroTag,
  });

  final String playlistId;
  final String? heroTag;

  @override
  ConsumerState<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends ConsumerState<PlaylistPage> {
  late final Future<List<Song>> _songsFuture;

  @override
  void initState() {
    super.initState();
    _songsFuture =
        ref.read(musicRepositoryProvider).playlistSongs(widget.playlistId);
  }

  @override
  Widget build(BuildContext context) {
    final playlist =
        ref.watch(musicRepositoryProvider).playlistById(widget.playlistId);
    final theme = Theme.of(context);
    if (playlist == null) {
      return const Scaffold(body: Center(child: Text('歌单不存在')));
    }
    return Scaffold(
      body: FutureBuilder<List<Song>>(
        future: _songsFuture,
        builder: (context, snapshot) {
          final songs = snapshot.data ?? const <Song>[];
          return CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded),
                  onPressed: () => context.pop(),
                ),
                title: Text(playlist.title),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Hero(
                        tag: widget.heroTag ??
                            'playlist-cover-${playlist.id}',
                        child: CoverArt(
                          seed: playlist.coverSeed,
                          size: 160,
                          borderRadius: 18,
                        ),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(playlist.title,
                                style: theme.textTheme.headlineMedium),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                SourceBadge(source: playlist.source),
                                const SizedBox(width: 8),
                                Text('${playlist.songCount} 首',
                                    style: theme.textTheme.bodySmall),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(playlist.description,
                                style: theme.textTheme.bodyMedium),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text('播放全部'),
                              onPressed: songs.isEmpty
                                  ? null
                                  : () => ref
                                      .read(playbackEngineProvider)
                                      .playQueue(songs, 0),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 1000 首：SliverList.builder 只构建可见行，
              // 固定行高让滚动布局计算最省。
              SliverFixedExtentList.builder(
                itemExtent: SongTile.height,
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final song = songs[index];
                  return SongTile(
                    song: song,
                    onTap: () => ref
                        .read(playbackEngineProvider)
                        .playQueue(songs, index),
                    onDownload: () async {
                      await ref.read(downloadManagerProvider).enqueue(song);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content:
                                  Text('已加入下载：${song.title}（见「我的」）')),
                        );
                      }
                    },
                  );
                },
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          );
        },
      ),
    );
  }
}
