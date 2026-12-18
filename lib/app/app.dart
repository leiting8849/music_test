import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';
import 'router.dart';
import 'theme.dart';

class EchoApp extends ConsumerStatefulWidget {
  const EchoApp({super.key});

  @override
  ConsumerState<EchoApp> createState() => _EchoAppState();
}

class _EchoAppState extends ConsumerState<EchoApp> {
  late final _router = buildRouter();

  @override
  void initState() {
    super.initState();
    // 预置一首歌到播放器（不自动播放），让底部播放器与
    // 全屏播放页的 Hero 转场一进来就能体验。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final repo = ref.read(musicRepositoryProvider);
      final playlists = await repo.featuredPlaylists();
      if (playlists.isEmpty || !mounted) return;
      final songs = await repo.playlistSongs(playlists.first.id);
      if (songs.isEmpty || !mounted) return;
      final engine = ref.read(playbackEngineProvider);
      if (engine.snapshotListenable.value.currentSong == null) {
        await engine.playQueue(songs.take(50).toList(), 0);
        await engine.togglePlayPause(); // 预置但暂停
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Echo 回声音乐',
      debugShowCheckedModeBanner: false,
      theme: buildEchoTheme(),
      routerConfig: _router,
    );
  }
}
