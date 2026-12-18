import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models.dart';
import '../widgets/demo_data_banner.dart';
import '../widgets/song_tile.dart';
import '../widgets/source_badge.dart';

/// 搜索页：输入防抖 300ms + 平台筛选，本地数据过滤演示。
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  PlatformSource? _filter;
  List<Song> _results = const [];
  bool _searched = false;
  bool _searching = false;
  bool _searchFailed = false;

  /// 请求序号：只有最新一次搜索的结果能上屏，
  /// 慢的旧请求回来时直接丢弃，不覆盖新结果。
  int _requestSeq = 0;

  /// 上次见到的已登录/已连接平台集合，变化时自动重搜。
  Set<PlatformSource>? _lastConnected;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _runSearch());
  }

  Future<void> _runSearch() async {
    final query = _controller.text;
    final seq = ++_requestSeq;
    if (query.trim().isEmpty) {
      setState(() {
        _results = const [];
        _searched = false;
        _searching = false;
        _searchFailed = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchFailed = false;
    });
    try {
      final results = await ref
          .read(musicRepositoryProvider)
          .search(query, source: _filter);
      // 旧请求（序号已过期）或页面已销毁：丢弃结果。
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _results = results;
        _searched = true;
        _searching = false;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _results = const [];
        _searched = true;
        _searching = false;
        _searchFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 登录状态变化（演示 -> 真实）时，若已有关键词自动重搜；
    // 只比较已连接平台集合，单纯刷新状态不重搜。
    ref.listen(platformStatusProvider, (previous, next) {
      final statuses = next.value;
      if (statuses == null) return;
      final connected = {
        for (final entry in statuses.entries)
          if (entry.value.connected) entry.key,
      };
      final last = _lastConnected;
      _lastConnected = connected;
      final changed = last != null &&
          (last.length != connected.length ||
              !last.containsAll(connected));
      if (changed && _controller.text.trim().isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _controller.text.trim().isNotEmpty) {
            _runSearch();
          }
        });
      }
    });
    final repository = ref.watch(musicRepositoryProvider);
    final theme = Theme.of(context);
    final horizontalPadding =
        MediaQuery.sizeOf(context).width < 640 ? 16.0 : 24.0;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              horizontalPadding, 24, horizontalPadding, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('搜索', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                onChanged: _onQueryChanged,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: echoTextPrimary,
                ),
                decoration: InputDecoration(
                  hintText: '搜歌名或歌手，试试「星辰」或「林晚舟」',
                  hintStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: echoTextTertiary,
                  ),
                  prefixIcon: const Icon(Icons.search_rounded,
                      color: echoTextMuted),
                  // 清除按钮只订阅输入框本身，输入时不重建整页/列表。
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (context, value, _) {
                      // 空输入时按钮透明占位，输入时不发生布局跳动。
                      final isEmpty = value.text.isEmpty;
                      return IconButton(
                        icon: const Icon(Icons.cancel_rounded, size: 20),
                        color: isEmpty ? Colors.transparent : echoTextMuted,
                        tooltip: isEmpty ? null : '清除',
                        onPressed: isEmpty
                            ? null
                            : () {
                                _controller.clear();
                                _onQueryChanged('');
                              },
                      );
                    },
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFD1D1D6)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide:
                        const BorderSide(color: echoAccentDark, width: 1.6),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFD1D1D6)),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              PlatformFilterChips(
                selected: _filter,
                onChanged: (source) {
                  setState(() => _filter = source);
                  _runSearch();
                },
              ),
              const SizedBox(height: 12),
              DemoDataBanner(repository: repository),
              const SizedBox(height: 4),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: _buildResults()),
                    // 搜索中指示：顶部细进度条，不挤占布局；
                    // 已有结果时保留旧列表，不闪空状态。
                    if (_searching)
                      const Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          color: echoAccentDark,
                          backgroundColor: Colors.transparent,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResults() {
    if (_searching && _results.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: echoAccentDark),
            SizedBox(height: 14),
            Text(
              '正在搜索…',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: echoTextMuted,
              ),
            ),
          ],
        ),
      );
    }
    if (!_searched) {
      return const _SearchPlaceholder(
        icon: Icons.search_rounded,
        title: '输入关键词开始搜索',
        subtitle: '可搜 QQ音乐、网易云音乐、酷狗音乐的歌曲',
      );
    }
    if (_results.isEmpty) {
      return _SearchPlaceholder(
        icon: _searchFailed
            ? Icons.cloud_off_rounded
            : Icons.music_off_rounded,
        title: _searchFailed ? '搜索失败' : '没有找到相关歌曲',
        subtitle: _searchFailed ? '请检查网络后重试' : '换个关键词，或切换到其他平台试试',
      );
    }
    return ListView.builder(
      // 底部留足 40，最后一行不贴播放器。
      padding: const EdgeInsets.only(top: 4, bottom: 40),
      itemExtent: SongTile.heightFor(context),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final song = _results[index];
        return SongTile(
          song: song,
          onTap: () =>
              ref.read(playbackEngineProvider).playQueue(_results, index),
        );
      },
    );
  }
}

/// 空状态：图标 + 深色粗标题 + 加深的说明文字，
/// 不再是居中一行浅灰小字。
class _SearchPlaceholder extends StatelessWidget {
  const _SearchPlaceholder({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      // 小高度窗口时可滚动，空状态文字不溢出/被裁。
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 38, color: echoTextMuted),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: echoTextPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: echoTextMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
