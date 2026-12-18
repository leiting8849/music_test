import '../../domain/models.dart';

/// lx 自定义音源脚本宿主的抽象接口。
///
/// 架构决策：lx 脚本由随应用打包、自动启动的 Node.js 边车进程托管，
/// 不在 Flutter 里嵌 QuickJS。原因：
/// 1. lx 脚本生态是按 Node 环境写的（Buffer、crypto、http 请求等），
///    嵌 JS 引擎要自己补齐这些 API，兼容性很难保证；
/// 2. 脚本崩溃/死循环只会拖垮边车进程，UI 不受影响，可自动重启；
/// 3. Electron 版已验证过的脚本逻辑可以平移复用。
///
/// Flutter 与边车之间用 stdio 上的换行分隔 JSON-RPC 2.0 通信：
/// 不占端口、不用处理防火墙弹窗、进程生命周期与父进程天然绑定。
class LxScriptInfo {
  const LxScriptInfo({
    required this.id,
    required this.name,
    this.version = '',
    this.author = '',
    this.sources = const [],
  });

  final String id;
  final String name;
  final String version;
  final String author;

  /// 脚本声明支持的平台代码，如 ['qq', 'wy', 'kg']。
  final List<String> sources;
}

class LxValidation {
  const LxValidation({required this.ok, this.message = ''});
  final bool ok;
  final String message;
}

class LxHealth {
  const LxHealth({
    required this.ok,
    this.scriptCount = 0,
    this.message = '',
  });
  final bool ok;
  final int scriptCount;
  final String message;
}

/// lx 解析出的可播放/可下载直链。
class ResolvedUrl {
  const ResolvedUrl({
    required this.url,
    required this.quality,
    this.headers = const {},
    this.expiresAt,
  });

  final String url;
  final AudioQuality quality;
  final Map<String, String> headers;
  final DateTime? expiresAt;
}

abstract interface class LxPluginHost {
  /// 健康检查（边车 ping）。UI 可据此显示脚本服务状态。
  Future<LxHealth> healthCheck();

  /// 导入脚本：三选一传 url / filePath / code。
  Future<LxScriptInfo> importScript({
    String? url,
    String? filePath,
    String? code,
  });

  /// 校验脚本（语法 + 是否注册了 request 处理器）。
  Future<LxValidation> validateScript(String scriptId);

  /// 解析播放 URL：播放链路是「lx 解析 URL → 播放器播放流」。
  Future<ResolvedUrl> resolvePlayUrl(
    Song song, {
    AudioQuality quality = AudioQuality.high,
  });

  /// 解析下载 URL：下载链路是「lx 解析 URL → Dart 侧下载到本地」。
  Future<ResolvedUrl> resolveDownloadUrl(
    Song song, {
    AudioQuality quality = AudioQuality.lossless,
  });

  /// 重启边车（脚本崩溃或用户手动重启时调用）。
  Future<void> restart();

  Future<void> dispose();
}
