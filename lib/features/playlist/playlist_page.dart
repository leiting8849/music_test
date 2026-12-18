import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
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
  late Future<List<Song>> _songsFuture;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _songsFuture =
        ref.read(musicRepositoryProvider).playlistSongs(widget.playlistId);
  }

  void _retry() {
    setState(_load);
  }

  @override
  Widget build(BuildContext context) {
    final playlist =
        ref.watch(musicRepositoryProvider).playlistById(widget.playlistId);
    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            onPressed: () => context.pop(),
          ),
          title: const Text(
            '歌单详情',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              '歌单不存在',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: echoTextMuted,
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      body: FutureBuilder<List<Song>>(
        future: _songsFuture,
        builder: (context, snapshot) {
          final songs = snapshot.data ?? const <Song>[];
          final isLoading = snapshot.connectionState ==
                  ConnectionState.waiting &&
              songs.isEmpty;
          final hasError = snapshot.hasError && songs.isEmpty;
          return CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded),
                  onPressed: () => context.pop(),
                ),
                title: Text(
                  playlist.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SliverToBoxAdapter(
                child: _PlaylistHeader(
                  playlist: playlist,
                  heroTag: widget.heroTag,
                  canPlay: songs.isNotEmpty,
                  onPlayAll: () =>
                      ref.read(playbackEngineProvider).playQueue(songs, 0),
                ),
              ),
              if (isLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24, 40, 24, 48),
                    child: Column(
                      children: [
                        CircularProgressIndicator(color: echoAccentDark),
                        SizedBox(height: 14),
                        Text(
                          '正在加载歌曲…',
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
                    padding: const EdgeInsets.fromLTRB(24, 40, 24, 48),
                    child: Column(
                      children: [
                        const Icon(Icons.cloud_off_rounded,
                            size: 36, color: echoTextMuted),
                        const SizedBox(height: 12),
                        const Text(
                          '歌曲加载失败',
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
              else if (songs.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24, 40, 24, 48),
                    child: Column(
                      children: [
                        Icon(Icons.music_off_rounded,
                            size: 36, color: echoTextMuted),
                        SizedBox(height: 12),
                        Text(
                          '这个歌单还没有歌曲',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: echoTextPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                // 1000 首：SliverFixedExtentList.builder 只构建可见行，
                // 固定行高让滚动布局计算最省。
                SliverFixedExtentList.builder(
                  itemExtent: SongTile.heightFor(context),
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
                                content: Text(
                                    '已加入下载：${song.title}（见「我的」）')),
                          );
                        }
                      },
                    );
                  },
                ),
              // 底部留足 40，最后一首不贴播放器。
              const SliverToBoxAdapter(child: SizedBox(height: 40)),
            ],
          );
        },
      ),
    );
  }
}

/// 歌单头部：宽窗口封面 160 + 文字并排；
/// 窄窗口（内容区 <560）封面缩到 120；极窄（<400）改纵向布局，
/// 标题/描述限行省略，徽标+首数用 Wrap 防溢出。
class _PlaylistHeader extends StatelessWidget {
  const _PlaylistHeader({
    required this.playlist,
    required this.heroTag,
    required this.canPlay,
    required this.onPlayAll,
  });

  final Playlist playlist;
  final String? heroTag;
  final bool canPlay;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final narrow = available < 560;
        final veryNarrow = available < 400;
        final horizontalPadding = narrow ? 16.0 : 24.0;
        final coverSize = narrow ? 120.0 : 160.0;
        final cover = Hero(
          tag: heroTag ??
              'playlist-cover-${playlist.source.name}-${playlist.id}',
          child: CoverArt(
            seed: playlist.coverSeed,
            coverUrl: playlist.coverUrl,
            size: coverSize,
            borderRadius: 18,
          ),
        );
        final text = _PlaylistHeaderText(
          playlist: playlist,
          narrow: narrow,
          canPlay: canPlay,
          onPlayAll: onPlayAll,
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(
              horizontalPadding, 8, horizontalPadding, 16),
          child: veryNarrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    cover,
                    const SizedBox(height: 16),
                    text,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    cover,
                    SizedBox(width: narrow ? 16 : 20),
                    Expanded(child: text),
                  ],
                ),
        );
      },
    );
  }
}

class _PlaylistHeaderText extends StatelessWidget {
  const _PlaylistHeaderText({
    required this.playlist,
    required this.narrow,
    required this.canPlay,
    required this.onPlayAll,
  });

  final Playlist playlist;
  final bool narrow;
  final bool canPlay;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          playlist.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontSize: narrow ? 24 : 28,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: SourceBadge(source: playlist.source),
            ),
            Text(
              '${playlist.songCount} 首',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13.5,
                color: echoTextMuted,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        if (playlist.description.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            playlist.description,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('播放全部'),
          style: FilledButton.styleFrom(
            backgroundColor: echoAccentDark,
            foregroundColor: Colors.white,
            // 加载中禁用时文字也要看得清，不要默认的 38% 透明灰。
            disabledBackgroundColor: const Color(0xFFE5E5EA),
            disabledForegroundColor: echoTextTertiary,
            textStyle:
                const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            padding:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          onPressed: canPlay ? onPlayAll : null,
        ),
      ],
    );
  }
}
