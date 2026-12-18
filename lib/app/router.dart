import 'package:go_router/go_router.dart';

import '../features/discover/discover_page.dart';
import '../features/player/now_playing_page.dart';
import '../features/playlist/playlist_page.dart';
import '../features/profile/profile_page.dart';
import '../features/search/search_page.dart';
import 'shell.dart';

/// 路由：StatefulShellRoute.indexedStack 保活三个主页面，
/// 切换后滚动位置与状态保留；歌单详情在发现分支内 push，
/// 侧边栏与播放器保持常驻；全屏播放页在外壳之外。
GoRouter buildRouter() {
  return GoRouter(
    initialLocation: '/discover',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/discover',
                builder: (context, state) => const DiscoverPage(),
                routes: [
                  GoRoute(
                    path: 'playlist/:id',
                    builder: (context, state) => PlaylistPage(
                      playlistId: state.pathParameters['id']!,
                      heroTag: state.uri.queryParameters['hero'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/search',
                builder: (context, state) => const SearchPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => const ProfilePage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/now-playing',
        builder: (context, state) => const NowPlayingPage(),
      ),
    ],
  );
}
