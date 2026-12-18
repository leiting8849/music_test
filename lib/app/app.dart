import 'dart:async';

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
    // 预置一首歌到播放器（暂停态），让底部播放器与全屏播放页的
    // Hero 转场一进来就能体验。只预置、不解析、不播放：
    // 旧实现 playQueue 后再 toggle 暂停，解析失败时会把暂停态
    // 翻成假播放；现在 presetQueue 保证 isPlaying=false，
    // 用户点播放时才解析，失败保持暂停。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 延迟到首帧之后再拉数据，不与首屏抢边车队列/渲染；
      // 期间用户若已自己点歌播放，预载直接放弃。
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 800), _preload),
      );
    });
  }

  Future<void> _preload() async {
    try {
      if (!mounted) return;
      final engine = ref.read(playbackEngineProvider);
      if (engine.snapshotListenable.value.currentSong != null) return;
      final repo = ref.read(musicRepositoryProvider);
      final playlists = await repo.featuredPlaylists();
      if (playlists.isEmpty || !mounted) return;
      final songs = await repo.playlistSongs(playlists.first.id);
      if (songs.isEmpty || !mounted) return;
      // 拉取期间用户可能已开始播放，不要覆盖他的队列。
      if (engine.snapshotListenable.value.currentSong != null) return;
      engine.presetQueue(songs.take(50).toList(), 0);
    } catch (_) {
      // 预载失败就保持空播放器/暂停，绝不影响首屏。
    }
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
