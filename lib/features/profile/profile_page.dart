import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/download/download_manager.dart';
import '../../core/lx/lx_plugin_host.dart';
import '../../core/platform/platform_account.dart';
import '../../domain/models.dart';

/// 我的：三平台一键登录卡片、lx 音源状态、下载列表。
///
/// 登录简化原则：每家只有一个主按钮。
/// - 酷狗 / 网易云：点「扫码登录」→ 弹窗出二维码 → 手机扫一下 →
///   自动轮询、自动保存、自动刷新，全程不用碰命令行和 cookie。
/// - QQ音乐：点「登录获取 Key」→ 打开官方页面登录 → 在页面里复制 Key，
///   应用自动从剪贴板识别并保存；手动粘贴只是折叠的兜底。
/// - 网易云首次需要 appId/privateKey（已审核开发者）：点扫码时若未保存
///   凭证，先打开开放平台控制台并展开折叠的手动填写，保存后自动进扫码。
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
    _healthFuture = ref.read(lxPluginHostProvider).healthCheck();
  }

  Future<void> _refreshAll() async {
    await ref.read(platformStatusProvider.notifier).refresh();
    if (!mounted) return;
    setState(() {
      _healthFuture = ref.read(lxPluginHostProvider).healthCheck();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusAsync = ref.watch(platformStatusProvider);
    // 窄窗口左右边距收到 16，给卡片内容多留宽度。
    final horizontalPadding =
        MediaQuery.sizeOf(context).width < 640 ? 16.0 : 24.0;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding:
              EdgeInsets.fromLTRB(horizontalPadding, 24, horizontalPadding, 32),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('我的', style: theme.textTheme.headlineMedium),
                ),
                IconButton(
                  tooltip: '刷新登录状态',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: _refreshAll,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '三家平台各点一个按钮即可登录，凭证只保存在本机。',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
            statusAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => _PlatformCards(
                statuses: {
                  for (final s in PlatformSource.values)
                    s: PlatformAccountStatus(
                      source: s,
                      message: '状态读取失败，当前为演示数据',
                    ),
                },
                onChanged: _refreshAll,
              ),
              data: (statuses) => _PlatformCards(
                statuses: statuses,
                onChanged: _refreshAll,
              ),
            ),
            const SizedBox(height: 16),
            _LxStatusCard(
              healthFuture: _healthFuture,
              onRestart: () async {
                await ref.read(lxPluginHostProvider).restart();
                await _refreshAll();
              },
              onChanged: _refreshAll,
            ),
            const SizedBox(height: 24),
            Text('下载', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            const _DownloadList(),
          ],
        ),
      ),
    );
  }
}

class _PlatformCards extends StatelessWidget {
  const _PlatformCards({required this.statuses, required this.onChanged});

  final Map<PlatformSource, PlatformAccountStatus> statuses;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 宽窗口三列、窄窗口单列，文字永不被挤压遮挡。
        final columns = constraints.maxWidth >= 900
            ? 3
            : constraints.maxWidth >= 560
                ? 2
                : 1;
        final spacing = 14.0;
        final cardWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final source in PlatformSource.values)
              SizedBox(
                width: cardWidth,
                child: _PlatformCard(
                  status: statuses[source] ??
                      PlatformAccountStatus(source: source),
                  onChanged: onChanged,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PlatformCard extends ConsumerStatefulWidget {
  const _PlatformCard({required this.status, required this.onChanged});

  final PlatformAccountStatus status;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_PlatformCard> createState() => _PlatformCardState();
}

class _PlatformCardState extends ConsumerState<_PlatformCard> {
  bool _busy = false;
  bool _manualExpanded = false;
  final _apiKeyController = TextEditingController();
  final _appIdController = TextEditingController();
  final _privateKeyController = TextEditingController();

  PlatformSource get _source => widget.status.source;

  @override
  void dispose() {
    _apiKeyController.dispose();
    _appIdController.dispose();
    _privateKeyController.dispose();
    super.dispose();
  }

  String get _mainButtonLabel {
    if (widget.status.connected) return '已连接';
    return switch (_source) {
      PlatformSource.qq => '登录获取 Key',
      PlatformSource.netease => '扫码登录',
      PlatformSource.kugou => '扫码登录',
    };
  }

  Future<void> _onMainPressed() async {
    if (_busy || widget.status.connected) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(platformAccountServiceProvider);
      final start = await service.loginStart(_source);
      if (!mounted) return;
      switch (start.mode) {
        case 'qr':
          await _showQrDialog(start);
        case 'browser':
          await _showBrowserDialog(start);
        case 'needCredentials':
          setState(() => _manualExpanded = true);
          _showMessage(
            start.message.isEmpty
                ? '先保存开放平台凭证，保存后自动进入扫码登录。'
                : start.message,
          );
        default:
          _showMessage(
            start.message.isEmpty ? '登录暂不可用，请稍后重试。' : start.message,
          );
      }
    } catch (e) {
      _showMessage('登录启动失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      await widget.onChanged();
    }
  }

  Future<void> _showQrDialog(LoginStart start) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _QrLoginDialog(
        source: _source,
        service: ref.read(platformAccountServiceProvider),
        initialStart: start,
      ),
    );
  }

  /// QQ 登录获取 Key：官方页面已在浏览器打开，
  /// 用户在页面里复制 Key 后，应用自动从剪贴板识别保存。
  Future<void> _showBrowserDialog(LoginStart start) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _QqKeyDialog(
        source: _source,
        service: ref.read(platformAccountServiceProvider),
        initialMessage: start.message,
      ),
    );
    if (saved == true) {
      _showMessage('QQ音乐 Key 已保存，已连接。');
    }
  }

  Future<void> _saveManual() async {
    if (_busy) return;
    final hasInput = _apiKeyController.text.trim().isNotEmpty ||
        _appIdController.text.trim().isNotEmpty ||
        _privateKeyController.text.trim().isNotEmpty;
    if (!hasInput) {
      _showMessage('请先填写凭证再保存。');
      return;
    }
    setState(() => _busy = true);
    try {
      final service = ref.read(platformAccountServiceProvider);
      await service.saveCredentials(
        _source,
        apiKey: _apiKeyController.text,
        appId: _appIdController.text,
        privateKey: _privateKeyController.text,
      );
      // 保存成功后立刻清空输入框，凭证不在界面上留存。
      _apiKeyController.clear();
      _appIdController.clear();
      _privateKeyController.clear();
      _showMessage('凭证已保存到本机。');
      await widget.onChanged();
      // 网易云保存凭证后直接进入扫码，少一步操作。
      if (_source == PlatformSource.netease && mounted) {
        setState(() => _busy = false);
        await _onMainPressed();
      }
    } catch (e) {
      _showMessage('保存失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(platformAccountServiceProvider).logout(_source);
      _showMessage('${_source.label}已退出登录。');
    } catch (e) {
      _showMessage('退出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      await widget.onChanged();
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = widget.status;
    // 鲜明品牌色只做色点/描边（图形）；填充底（按钮/状态 pill）
    // 必须用加深版，白字压上去对比度才够。
    final brand = brandColor(_source);
    final darkBrand = darkBrandColor(_source);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: brand.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: brand,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Text(
                  _source.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1C1C1E),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Flexible + ellipsis：窄卡/大字号时 pill 文字省略不溢出。
              Flexible(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: status.connected
                          ? darkBrand
                          : const Color(0xFFE5E5EA),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      status.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: status.connected
                            ? Colors.white
                            : const Color(0xFF3A3A3C),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            status.message.isNotEmpty
                ? status.message
                : switch (_source) {
                    PlatformSource.qq => '官方开放平台数据，登录后自动获取 Key。',
                    PlatformSource.netease =>
                      '官方个人接入通道，扫码后同步你的歌单。',
                    PlatformSource.kugou => '扫码后同步歌单与排行榜。',
                  },
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: darkBrand,
                    foregroundColor: Colors.white,
                    // 已连接禁用时也要看得清，不要默认的浅灰。
                    disabledBackgroundColor: const Color(0xFFE5E5EA),
                    disabledForegroundColor: echoTextMuted,
                    minimumSize: const Size.fromHeight(44),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  // busy 时不禁用：禁用底是浅灰，白转圈会看不见。
                  // 保持品牌填充 + 白转圈，重复点击由
                  // _onMainPressed 内部的 _busy 守卫挡住。
                  onPressed: status.connected ? null : _onMainPressed,
                  child: _busy
                      ? const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('处理中…', maxLines: 1, softWrap: false),
                            ],
                          ),
                        )
                      : Text(
                          _mainButtonLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ),
              if (status.connected) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: echoTextSecondary,
                    disabledForegroundColor: echoTextTertiary,
                  ),
                  onPressed: _busy ? null : _logout,
                  child: const Text('退出'),
                ),
              ],
            ],
          ),
          if (_source != PlatformSource.kugou) ...[
            const SizedBox(height: 6),
            ExpansionTile(
              key: ValueKey('manual-$_manualExpanded'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              initiallyExpanded: _manualExpanded,
              title: const Text(
                '手动填写凭证（兜底）',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              children: [
                if (_source == PlatformSource.qq)
                  TextField(
                    controller: _apiKeyController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'QQ音乐 API Key',
                      border: OutlineInputBorder(),
                    ),
                  ),
                if (_source == PlatformSource.netease) ...[
                  TextField(
                    controller: _appIdController,
                    decoration: const InputDecoration(
                      labelText: '网易云 appId',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _privateKeyController,
                    // obscureText 与多行冲突（断言/显示异常），固定单行。
                    obscureText: true,
                    maxLines: 1,
                    decoration: const InputDecoration(
                      labelText: '网易云 privateKey',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      disabledBackgroundColor: const Color(0xFFE5E5EA),
                      disabledForegroundColor: echoTextTertiary,
                    ),
                    onPressed: _busy ? null : _saveManual,
                    child: const Text('保存凭证'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 扫码登录弹窗：二维码 + 轮询状态。
///
/// - 轮询防重入：上一轮没回来不发下一轮；
/// - phase/文案没变不 setState，避免每 2 秒整弹窗重建
///   （二维码图片字节另有缓存，见 [_QrImage]）；
/// - 连续轮询失败计数并明示，单次失败不打断；
/// - 总时限约 5 分钟，超时提示过期；
/// - 过期/错误可「重新生成」，重新 loginStart 换二维码与 session；
/// - 取消/关闭时通知边车 loginCancel 释放会话。
class _QrLoginDialog extends StatefulWidget {
  const _QrLoginDialog({
    required this.source,
    required this.service,
    required this.initialStart,
  });

  final PlatformSource source;
  final PlatformAccountService service;
  final LoginStart initialStart;

  @override
  State<_QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends State<_QrLoginDialog> {
  static const _totalLimit = Duration(minutes: 5);

  late LoginStart _start;
  String _phase = 'waiting';
  String _message = '';
  Timer? _timer;
  bool _polling = false;
  bool _regenerating = false;
  bool _closed = false;
  int _consecutiveFailures = 0;
  late DateTime _deadline;

  bool get _finished =>
      _phase == 'success' || _phase == 'expired' || _phase == 'error';

  @override
  void initState() {
    super.initState();
    _start = widget.initialStart;
    _message = _start.message.isEmpty
        ? '请用${widget.source.label} App 扫码'
        : _start.message;
    _deadline = DateTime.now().add(_totalLimit);
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  void _cancelSession(String? sessionId) {
    // 释放边车侧会话；失败不影响关弹窗。
    unawaited(
      widget.service
          .loginCancel(widget.source, sessionId)
          .catchError((Object _) {}),
    );
  }

  void _close({required bool cancelSession}) {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    if (cancelSession) _cancelSession(_start.sessionId);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _tick() async {
    // 防重入 + 已结束/正在重新生成时不轮询。
    if (_polling || _regenerating || _closed || _finished) return;
    if (DateTime.now().isAfter(_deadline)) {
      _timer?.cancel();
      _cancelSession(_start.sessionId);
      if (!mounted) return;
      setState(() {
        _phase = 'expired';
        _message = '二维码已过期，请重新生成';
      });
      return;
    }
    _polling = true;
    try {
      final poll = await widget.service.loginPoll(
        widget.source,
        _start.sessionId,
      );
      if (!mounted || _closed) return;
      final newMessage = poll.message.isNotEmpty ? poll.message : _message;
      // phase 与文案都没变、且没有失败计数要清时，不 setState。
      if (poll.phase != _phase ||
          newMessage != _message ||
          _consecutiveFailures != 0) {
        setState(() {
          _phase = poll.phase;
          _message = newMessage;
          _consecutiveFailures = 0;
        });
      }
      if (poll.done) {
        _timer?.cancel();
        if (poll.phase == 'success') {
          await Future<void>.delayed(const Duration(milliseconds: 600));
          // 延迟期间用户可能已手动关闭，避免误 pop 底层页面。
          if (mounted && !_closed) _close(cancelSession: false);
        }
      }
    } catch (_) {
      if (!mounted || _closed) return;
      _consecutiveFailures++;
      // 连续失败到 2 次起明示计数；之前静默重试不打扰。
      if (_consecutiveFailures >= 2) {
        setState(() {});
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _regenerate() async {
    if (_regenerating || _closed) return;
    setState(() => _regenerating = true);
    _timer?.cancel();
    _cancelSession(_start.sessionId);
    try {
      final start = await widget.service.loginStart(widget.source);
      if (!mounted || _closed) {
        // 生成中途用户已取消：释放刚建的新会话，不留孤儿 session。
        _cancelSession(start.sessionId);
        return;
      }
      if (start.mode == 'qr') {
        setState(() {
          _start = start;
          _phase = 'waiting';
          _message = start.message.isEmpty
              ? '请用${widget.source.label} App 扫码'
              : start.message;
          _consecutiveFailures = 0;
          _deadline = DateTime.now().add(_totalLimit);
          _regenerating = false;
        });
        _startTimer();
      } else {
        setState(() {
          _phase = 'error';
          _message =
              start.message.isEmpty ? '登录暂不可用，请稍后重试。' : start.message;
          _regenerating = false;
        });
      }
    } catch (e) {
      if (!mounted || _closed) return;
      setState(() {
        _phase = 'error';
        _message = '重新生成失败：$e';
        _regenerating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final showFailure = _consecutiveFailures >= 2 && !_finished;
    return AlertDialog(
      scrollable: true,
      title: Text('${widget.source.label}扫码登录'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _QrImage(start: _start),
          const SizedBox(height: 14),
          Text(
            switch (_phase) {
              'scanned' => '已扫码，请在手机上确认登录',
              'success' => '登录成功',
              'expired' => '二维码已过期，请重新生成',
              'error' => _message,
              _ => _message,
            },
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: Color(0xFF1C1C1E),
            ),
          ),
          if (showFailure) ...[
            const SizedBox(height: 8),
            Text(
              '连接异常，已连续失败 $_consecutiveFailures 次，正在自动重试…',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFFB54708),
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (_phase == 'expired' || _phase == 'error')
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: darkBrandColor(widget.source),
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFFE5E5EA),
              disabledForegroundColor: echoTextMuted,
            ),
            // 生成中不禁用（白转圈在深色底上可见），
            // 重复点击由 _regenerate 内部守卫挡住。
            onPressed: _regenerate,
            child: _regenerating
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text('生成中…'),
                    ],
                  )
                : const Text('重新生成'),
          ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: echoTextSecondary,
            disabledForegroundColor: echoTextTertiary,
          ),
          onPressed: () => _close(cancelSession: true),
          child: Text(
            _phase == 'expired' || _phase == 'error' ? '关闭' : '取消',
          ),
        ),
      ],
    );
  }
}

/// QQ 登录获取 Key 弹窗：等用户在官方页面复制 Key，
/// 应用自动从剪贴板识别保存。
///
/// - 打开时记录剪贴板基线，只认基线之后新出现的 qmk- key，
///   剪贴板里早就躺着的旧 key 不会被误保存；
/// - 手动粘贴是折叠的兜底，保存失败不杀剪贴板轮询；
/// - 保存成功后清空剪贴板，key 不留在系统剪贴板里。
class _QqKeyDialog extends StatefulWidget {
  const _QqKeyDialog({
    required this.source,
    required this.service,
    required this.initialMessage,
  });

  final PlatformSource source;
  final PlatformAccountService service;
  final String initialMessage;

  @override
  State<_QqKeyDialog> createState() => _QqKeyDialogState();
}

class _QqKeyDialogState extends State<_QqKeyDialog> {
  /// qmk- 后至少 8 位，避免把残缺片段当 key。
  static final _keyPattern = RegExp(r'qmk-[A-Za-z0-9_-]{8,}');

  final _pasteController = TextEditingController();
  Timer? _timer;

  /// 打开弹窗时的剪贴板基线；null 表示还没读到，先不轮询识别。
  String? _baselineText;
  final _baselineKeys = <String>{};

  /// 已尝试自动保存但失败的 key，不每轮重复重试；
  /// 点「重新打开官方页面」后清空，允许再试。
  final _attemptedKeys = <String>{};

  bool _checking = false;
  bool _saving = false;
  bool _reopening = false;
  String? _errorMessage;
  String? _infoMessage;

  @override
  void initState() {
    super.initState();
    _infoMessage =
        widget.initialMessage.isEmpty ? null : widget.initialMessage;
    _recordBaseline();
    _timer = Timer.periodic(
      const Duration(milliseconds: 1500),
      (_) => _checkClipboard(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pasteController.dispose();
    super.dispose();
  }

  Future<void> _recordBaseline() async {
    var text = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text ?? '';
    } catch (_) {
      // 读不到剪贴板就按空基线处理，手动粘贴兜底仍可用。
    }
    _baselineText = text;
    _baselineKeys
      ..clear()
      ..addAll(_keyPattern.allMatches(text).map((m) => m.group(0)!));
  }

  Future<void> _checkClipboard() async {
    // 防重入；保存中/基线未就绪时不识别，避免竞态双保存。
    if (_checking || _saving || _baselineText == null) return;
    _checking = true;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      // 与基线相同 = 还没复制新的，不认里面可能躺着的旧 key。
      if (text == _baselineText) return;
      final match = _keyPattern.firstMatch(text);
      if (match == null) return;
      final key = match.group(0)!;
      if (_baselineKeys.contains(key) || _attemptedKeys.contains(key)) {
        return;
      }
      _attemptedKeys.add(key);
      await _saveKey(key);
    } catch (_) {
      // 单次读剪贴板失败不打断，下一轮再试。
    } finally {
      _checking = false;
    }
  }

  Future<void> _saveKey(String key) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errorMessage = null;
    });
    try {
      await widget.service.saveCredentials(widget.source, apiKey: key);
      // 保存成功后清空剪贴板与输入框，key 不留存。
      await Clipboard.setData(const ClipboardData(text: ''));
      _pasteController.clear();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      // 失败只明示错误，剪贴板轮询继续（timer 不取消）。
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMessage = 'Key 保存失败：$e，请重试或手动粘贴。';
      });
    }
  }

  Future<void> _saveManual() async {
    final raw = _pasteController.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorMessage = '请先粘贴 Key 再保存。');
      return;
    }
    // 粘贴内容里混着其他文字时只提取 qmk- key 本体。
    final key = _keyPattern.firstMatch(raw)?.group(0) ?? raw;
    await _saveKey(key);
  }

  Future<void> _reopenOfficialPage() async {
    if (_reopening || _saving) return;
    setState(() {
      _reopening = true;
      _errorMessage = null;
    });
    try {
      final start = await widget.service.loginStart(widget.source);
      if (!mounted) return;
      if (start.mode == 'browser') {
        // 允许之前失败过的 key 再次被自动识别保存。
        _attemptedKeys.clear();
        setState(() {
          _infoMessage = '已重新打开官方页面，登录后复制 Key 即可自动保存。';
        });
      } else {
        setState(() {
          _errorMessage =
              start.message.isEmpty ? '官方页面打开失败，请稍后重试。' : start.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = '重新打开失败：$e');
    } finally {
      if (mounted) setState(() => _reopening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('QQ音乐登录获取 Key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '已打开 QQ音乐官方页面：\n'
            '1. 在官方页面内登录\n'
            '2. 点击复制 Key\n'
            '复制后这里会自动识别并保存，不用再粘贴。',
            style: TextStyle(fontSize: 15, height: 1.5),
          ),
          const SizedBox(height: 14),
          // 等待指示：转圈 + 文案，让用户知道应用在等复制。
          Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: darkBrandColor(widget.source),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _saving ? '正在保存 Key…' : '正在等待复制 Key，复制后自动识别…',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: echoTextMuted,
                  ),
                ),
              ),
            ],
          ),
          if (_infoMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              _infoMessage!,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: echoTextSecondary,
              ),
            ),
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorMessage!,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFFB42318),
              ),
            ),
          ],
          const SizedBox(height: 6),
          // 手动粘贴折叠弱化：自动识别是主路径。
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 4),
            title: const Text(
              '手动粘贴 Key（兜底）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: echoTextMuted,
              ),
            ),
            children: [
              TextField(
                controller: _pasteController,
                obscureText: true,
                maxLines: 1,
                decoration: const InputDecoration(
                  labelText: '粘贴 Key',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: darkBrandColor(widget.source),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFFE5E5EA),
                    disabledForegroundColor: echoTextMuted,
                  ),
                  onPressed: _saving ? null : _saveManual,
                  child: const Text('保存 Key'),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: echoTextSecondary,
            disabledForegroundColor: echoTextTertiary,
          ),
          onPressed: _reopening ? null : _reopenOfficialPage,
          child: Text(_reopening ? '打开中…' : '重新打开官方页面'),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: echoTextSecondary,
            disabledForegroundColor: echoTextTertiary,
          ),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

/// 二维码图片：base64 解码结果按原始字符串缓存，
/// build 多次（轮询状态变化）不重复解码、不产生新字节，
/// Image.memory 不会反复重新解码闪烁。
class _QrImage extends StatefulWidget {
  const _QrImage({required this.start});

  final LoginStart start;

  @override
  State<_QrImage> createState() => _QrImageState();
}

class _QrImageState extends State<_QrImage> {
  String? _cachedRaw;
  Uint8List? _cachedBytes;

  @override
  void initState() {
    super.initState();
    _decodeIfNeeded();
  }

  @override
  void didUpdateWidget(_QrImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _decodeIfNeeded();
  }

  void _decodeIfNeeded() {
    final raw = widget.start.qrImageBase64?.trim() ?? '';
    if (raw == _cachedRaw) return;
    _cachedRaw = raw;
    if (raw.isEmpty) {
      _cachedBytes = null;
      return;
    }
    try {
      final base64Part = raw.contains(',') ? raw.split(',').last : raw;
      _cachedBytes = base64Decode(base64Part);
    } catch (_) {
      _cachedBytes = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _cachedBytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: 220,
        height: 220,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) => _qrFallback(),
      );
    }
    return _qrFallback();
  }

  Widget _qrFallback() {
    final content = widget.start.qrContent ?? widget.start.url ?? '';
    if (content.isEmpty) {
      return const SizedBox(
        width: 220,
        height: 220,
        child: Center(child: Text('二维码获取失败，请重试')),
      );
    }
    return QrImageView(
      data: content,
      size: 220,
      backgroundColor: Colors.white,
    );
  }
}

/// lx 音源状态卡：健康状态、重启（防重复点击）、导入音源脚本。
class _LxStatusCard extends ConsumerStatefulWidget {
  const _LxStatusCard({
    required this.healthFuture,
    required this.onRestart,
    required this.onChanged,
  });

  final Future<LxHealth> healthFuture;
  final Future<void> Function() onRestart;

  /// 导入脚本后刷新健康状态。
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_LxStatusCard> createState() => _LxStatusCardState();
}

class _LxStatusCardState extends ConsumerState<_LxStatusCard> {
  bool _restarting = false;

  Future<void> _handleRestart() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    try {
      await widget.onRestart();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('lx 服务重启失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  Future<void> _showImportDialog() async {
    final imported = await showDialog<bool>(
      context: context,
      builder: (dialogContext) =>
          _LxImportDialog(host: ref.read(lxPluginHostProvider)),
    );
    if (imported == true) {
      await widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<LxHealth>(
      future: widget.healthFuture,
      builder: (context, snapshot) {
        final health = snapshot.data;
        final hasError = snapshot.hasError;
        final ok = !hasError && (health?.ok ?? false);
        final statusText = hasError
            ? '状态读取失败：${snapshot.error}'
            : health == null
                ? '检查中…'
                : '状态${ok ? '正常' : '异常'} · '
                    '已导入 ${health.scriptCount} 个脚本'
                    '${health.message.isEmpty ? '' : ' · ${health.message}'}';
        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    ok
                        ? Icons.check_circle_rounded
                        : Icons.error_outline_rounded,
                    color: ok
                        ? const Color(0xFF12805C)
                        : const Color(0xFFB54708),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('lx 音源服务', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          statusText,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: echoAccentDark,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFE5E5EA),
                      disabledForegroundColor: echoTextMuted,
                    ),
                    onPressed: _restarting ? null : _showImportDialog,
                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                    label: const Text('导入音源脚本'),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: echoTextSecondary,
                      disabledForegroundColor: echoTextTertiary,
                    ),
                    // 重启中禁用防重复点击，转圈用深色在白底上可见。
                    onPressed: _restarting ? null : _handleRestart,
                    child: _restarting
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: echoTextMuted,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text('重启中…'),
                            ],
                          )
                        : const Text('重启'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 导入 lx 音源脚本：粘贴脚本 URL 或代码，
/// 导入后立即校验并把结果明示；成功关闭后刷新状态卡。
class _LxImportDialog extends StatefulWidget {
  const _LxImportDialog({required this.host});

  final LxPluginHost host;

  @override
  State<_LxImportDialog> createState() => _LxImportDialogState();
}

class _LxImportDialogState extends State<_LxImportDialog> {
  final _urlController = TextEditingController();
  final _codeController = TextEditingController();

  /// 0 = URL，1 = 粘贴代码。
  int _mode = 0;
  bool _importing = false;
  bool _done = false;
  String? _errorMessage;
  String? _resultMessage;

  @override
  void dispose() {
    _urlController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    if (_importing || _done) return;
    final url = _urlController.text.trim();
    final code = _codeController.text.trim();
    if (_mode == 0) {
      if (url.isEmpty) {
        setState(() => _errorMessage = '请先填写脚本 URL。');
        return;
      }
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        setState(
          () => _errorMessage = '请输入以 http:// 或 https:// 开头的脚本 URL。',
        );
        return;
      }
    } else if (code.isEmpty) {
      setState(() => _errorMessage = '请先粘贴脚本代码。');
      return;
    }
    setState(() {
      _importing = true;
      _errorMessage = null;
      _resultMessage = null;
    });
    try {
      final info = await widget.host.importScript(
        url: _mode == 0 ? url : null,
        code: _mode == 1 ? code : null,
      );
      // 导入后立即校验（语法 + 是否注册 request 处理器）。
      String validationText;
      try {
        final validation = await widget.host.validateScript(info.id);
        validationText = validation.ok
            ? '校验通过'
            : '校验未通过${validation.message.isEmpty ? '' : '：${validation.message}'}';
      } catch (e) {
        validationText = '校验失败：$e';
      }
      if (!mounted) return;
      // 脚本内容不在界面上留存。
      _urlController.clear();
      _codeController.clear();
      setState(() {
        _importing = false;
        _done = true;
        _resultMessage = '已导入「${info.name}」'
            '${info.version.isEmpty ? '' : ' v${info.version}'}'
            '${info.sources.isEmpty ? '' : '，支持 ${info.sources.join(' / ')}'}'
            '，$validationText。';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _errorMessage = '导入失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('导入音源脚本'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF4E5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDBA74)),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: Color(0xFF9A3412),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '只导入可信脚本，脚本与应用同权限。'
                      '恶意脚本可以访问本机文件与网络。',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF7C2D12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('脚本 URL')),
                ButtonSegment(value: 1, label: Text('粘贴代码')),
              ],
              selected: {_mode},
              onSelectionChanged: _importing || _done
                  ? null
                  : (selection) => setState(() => _mode = selection.first),
            ),
            const SizedBox(height: 14),
            if (_mode == 0)
              TextField(
                controller: _urlController,
                maxLines: 1,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '脚本 URL',
                  hintText: 'https://…/script.js',
                  border: OutlineInputBorder(),
                ),
              )
            else
              TextField(
                controller: _codeController,
                maxLines: 8,
                minLines: 5,
                decoration: const InputDecoration(
                  labelText: '脚本代码',
                  hintText: '把 lx 音源脚本代码粘贴到这里',
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFB42318),
                ),
              ),
            ],
            if (_resultMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _resultMessage!,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF027A48),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!_done) ...[
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: echoTextSecondary,
              disabledForegroundColor: echoTextTertiary,
            ),
            onPressed:
                _importing ? null : () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: echoAccentDark,
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFFE5E5EA),
              disabledForegroundColor: echoTextMuted,
            ),
            // 导入中不禁用（白转圈在深色底上可见），
            // 重复点击由 _import 内部守卫挡住。
            onPressed: _import,
            child: _importing
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text('导入中…'),
                    ],
                  )
                : const Text('导入'),
          ),
        ] else
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: echoAccentDark,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('完成'),
          ),
      ],
    );
  }
}

class _DownloadList extends ConsumerWidget {
  const _DownloadList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final downloadManager = ref.watch(downloadManagerProvider);
    return ValueListenableBuilder<List<DownloadTask>>(
      valueListenable: downloadManager.tasksListenable,
      builder: (context, tasks, _) {
        if (tasks.isEmpty) {
          return Text(
            '还没有下载任务，去歌单里点下载图标试试',
            style: theme.textTheme.bodyMedium,
          );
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
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF1C1C1E),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _statusLabel(task.status),
                          style: theme.textTheme.bodyMedium,
                        ),
                        if (task.status == DownloadStatus.downloading)
                          IconButton(
                            icon: const Icon(Icons.pause_rounded),
                            onPressed: () => downloadManager.pause(task.id),
                          ),
                        if (task.status == DownloadStatus.paused)
                          IconButton(
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: () => downloadManager.resume(task.id),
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
                      style: theme.textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
          ],
        );
      },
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
