import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/download/download_manager.dart';
import '../../core/lx/lx_plugin_host.dart';
import '../widgets/cover_art.dart';

/// 我的：账号占位、lx 脚本服务状态、下载列表。
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  late Future<LxHealth> _healthFuture;

  @override
  void initState() {
    super.initState();
    // future 只创建一次，避免 build 里重复触发健康检查。
    _healthFuture = ref.read(lxPluginHostProvider).healthCheck();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lxHost = ref.watch(lxPluginHostProvider);
    final downloadManager = ref.watch(downloadManagerProvider);

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          children: [
            Text('我的', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  const CoverArt(seed: 3, size: 60, borderRadius: 30),
                  const SizedBox(width: 16),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Tom', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text('QQ音乐 · 网易云 · 酷狗 账号接入占位',
                          style: theme.textTheme.bodySmall),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // lx 边车状态：健康检查结果。
            FutureBuilder<LxHealth>(
              future: _healthFuture,
              builder: (context, snapshot) {
                final health = snapshot.data;
                final ok = health?.ok ?? false;
                return Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        ok
                            ? Icons.check_circle_rounded
                            : Icons.error_outline_rounded,
                        color: ok
                            ? const Color(0xFF30D158)
                            : const Color(0xFFFF9F0A),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('lx 音源服务',
                                style: theme.textTheme.titleMedium),
                            const SizedBox(height: 2),
                            Text(
                              health == null
                                  ? '检查中…'
                                  : '状态${ok ? '正常' : '异常'} · '
                                      '已导入 ${health.scriptCount} 个脚本'
                                      '${health.message.isEmpty ? '' : ' · ${health.message}'}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await lxHost.restart();
                          if (!mounted) return;
                          setState(() {
                            _healthFuture = lxHost.healthCheck();
                          });
                        },
                        child: const Text('重启'),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 24),
            Text('下载', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            ValueListenableBuilder<List<DownloadTask>>(
              valueListenable: downloadManager.tasksListenable,
              builder: (context, tasks, _) {
                if (tasks.isEmpty) {
                  return Text('还没有下载任务，去歌单里点下载图标试试',
                      style: theme.textTheme.bodySmall);
                }
                return Column(
                  children: [
                    for (final task in tasks)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${task.song.title} · ${task.song.artist}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium
                                        ?.copyWith(
                                            fontWeight: FontWeight.w600),
                                  ),
                                ),
                                Text(_statusLabel(task.status),
                                    style: theme.textTheme.bodySmall),
                                if (task.status ==
                                    DownloadStatus.downloading)
                                  IconButton(
                                    icon: const Icon(Icons.pause_rounded),
                                    onPressed: () =>
                                        downloadManager.pause(task.id),
                                  ),
                                if (task.status == DownloadStatus.paused)
                                  IconButton(
                                    icon: const Icon(Icons.play_arrow_rounded),
                                    onPressed: () =>
                                        downloadManager.resume(task.id),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            LinearProgressIndicator(
                              value: task.progress,
                              minHeight: 4,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${task.quality.label} · 保存到 ${task.savePath}',
                              style: theme.textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  String _statusLabel(DownloadStatus status) => switch (status) {
        DownloadStatus.queued => '排队中',
        DownloadStatus.resolving => 'lx 解析中',
        DownloadStatus.downloading => '下载中',
        DownloadStatus.paused => '已暂停',
        DownloadStatus.completed => '已完成',
        DownloadStatus.failed => '失败',
      };
}
