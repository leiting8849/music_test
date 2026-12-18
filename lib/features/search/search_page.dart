import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models.dart';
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
    final results = await ref
        .read(musicRepositoryProvider)
        .search(query, source: _filter);
    if (!mounted) return;
    setState(() {
      _results = results;
      _searched = query.trim().isNotEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('搜索', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                onChanged: _onQueryChanged,
                decoration: InputDecoration(
                  hintText: '搜歌名或歌手，试试「星辰」或「林晚舟」',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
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
              const SizedBox(height: 16),
              Expanded(
                child: !_searched
                    ? Center(
                        child: Text('输入关键词开始搜索',
                            style: theme.textTheme.bodySmall),
                      )
                    : _results.isEmpty
                        ? Center(
                            child: Text('没有找到相关歌曲',
                                style: theme.textTheme.bodySmall),
                          )
                        : ListView.builder(
                            itemExtent: SongTile.height,
                            itemCount: _results.length,
                            itemBuilder: (context, index) {
                              final song = _results[index];
                              return SongTile(
                                song: song,
                                onTap: () => ref
                                    .read(playbackEngineProvider)
                                    .playQueue(_results, index),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
