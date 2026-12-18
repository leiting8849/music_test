import '../../domain/models.dart';
import '../sidecar_rpc.dart';

/// 单个平台的登录/配置状态（不含任何密钥值）。
class PlatformAccountStatus {
  const PlatformAccountStatus({
    required this.source,
    this.configured = false,
    this.loggedIn = false,
    this.available = false,
    this.message = '',
  });

  final PlatformSource source;

  /// 是否已保存凭证（QQ key / 网易云 appId+privateKey / 酷狗 cookie）。
  final bool configured;

  /// 是否已登录（酷狗/网易云扫码成功；QQ 无扫码会话，见 [connected]）。
  final bool loggedIn;

  /// 该平台的接入组件是否可用（边车 status 的 available）：
  /// 酷狗指本地服务已打包/可启动；旧边车不给该字段时为 false，
  /// UI 只应拿它做提示，不要据此禁用登录按钮（演示模式下也为 false）。
  final bool available;

  final String message;

  /// 是否已真正连通、能拉真实数据。按平台判断：
  /// - QQ：保存了 key 即连通（官方网关用 key 鉴权，无登录会话）；
  /// - 网易云：光保存 appId/privateKey 还不够，必须扫码登录；
  /// - 酷狗：组件可用（available）或存了 cookie 都不算，必须扫码登录。
  ///
  /// UI 用 connected 禁用主按钮，所以网易云/酷狗未扫码时必须为
  /// false，否则「扫码登录」按钮会被锁死、永远登不进去。
  bool get connected => switch (source) {
        PlatformSource.qq => configured || loggedIn,
        PlatformSource.netease || PlatformSource.kugou => loggedIn,
      };

  String get label {
    if (loggedIn) return '已登录';
    return switch (source) {
      PlatformSource.qq => configured ? '已连接' : '未登录',
      // 已保存凭证但还没扫码：按钮保持可点，点了直接进扫码。
      PlatformSource.netease =>
        configured ? '已保存凭证，待扫码' : '未登录',
      // 酷狗 available 只代表组件在，未扫码就是未登录。
      PlatformSource.kugou => '未登录',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is PlatformAccountStatus &&
      other.source == source &&
      other.configured == configured &&
      other.loggedIn == loggedIn &&
      other.available == available &&
      other.message == message;

  @override
  int get hashCode =>
      Object.hash(source, configured, loggedIn, available, message);
}

/// 扫码/浏览器登录的启动结果。
class LoginStart {
  const LoginStart({
    required this.mode,
    this.sessionId,
    this.qrContent,
    this.qrImageBase64,
    this.url,
    this.message = '',
  });

  /// qr = 显示二维码轮询；browser = 已打开官方页面等用户复制 key；
  /// needCredentials = 先获取凭证；unavailable = 组件未打包。
  final String mode;
  final String? sessionId;

  /// 二维码内容（URL），Flutter 用 qr_flutter 渲染。
  final String? qrContent;

  /// 边车直接给的二维码图片（base64 或 data URL），优先显示。
  final String? qrImageBase64;

  final String? url;
  final String message;
}

class LoginPoll {
  const LoginPoll({required this.phase, this.message = ''});

  /// waiting / scanned / success / expired / error
  final String phase;
  final String message;

  bool get done =>
      phase == 'success' || phase == 'expired' || phase == 'error';
}

/// 三平台账号服务：全部经边车 platform.* 方法，
/// 凭证只存边车侧数据目录，Flutter 不接触密钥存储。
class PlatformAccountService {
  PlatformAccountService(this._rpc);

  final SidecarRpc _rpc;

  Future<Map<PlatformSource, PlatformAccountStatus>> status() async {
    final r = await _rpc.callRpc('platform.status');
    final platforms = r['platforms'];
    final result = <PlatformSource, PlatformAccountStatus>{};
    for (final source in PlatformSource.values) {
      final raw = platforms is Map ? platforms[source.name] : null;
      final map = raw is Map ? raw : const {};
      result[source] = PlatformAccountStatus(
        source: source,
        configured: map['configured'] == true,
        loggedIn: map['loggedIn'] == true,
        available: map['available'] == true,
        message: map['message'] as String? ?? '',
      );
    }
    return result;
  }

  Future<LoginStart> loginStart(PlatformSource source) async {
    final r = await _rpc.callRpc(
      'platform.loginStart',
      {'source': source.name},
      const Duration(seconds: 60),
    );
    return LoginStart(
      mode: r['mode'] as String? ?? 'error',
      sessionId: r['sessionId'] as String?,
      qrContent: r['qrContent'] as String?,
      qrImageBase64:
          (r['qrImageBase64'] ?? r['qrImageDataUrl']) as String?,
      url: r['url'] as String?,
      message: r['message'] as String? ?? '',
    );
  }

  Future<LoginPoll> loginPoll(PlatformSource source, String? sessionId) async {
    final r = await _rpc.callRpc('platform.loginPoll', {
      'source': source.name,
      if (sessionId != null) 'sessionId': sessionId,
    });
    return LoginPoll(
      phase: r['phase'] as String? ?? 'error',
      message: r['message'] as String? ?? '',
    );
  }

  /// 取消一次进行中的扫码/浏览器登录（用户关掉二维码弹窗时调），
  /// 让边车释放会话与轮询。边车若未实现该方法或调用失败，
  /// 一律吞掉——取消失败不该打扰用户，会话会自己过期。
  Future<void> loginCancel(PlatformSource source, String? sessionId) async {
    try {
      await _rpc.callRpc(
        'platform.loginCancel',
        {
          'source': source.name,
          if (sessionId != null) 'sessionId': sessionId,
        },
        const Duration(seconds: 5),
      );
    } catch (_) {
      // 故意吞掉：见上。
    }
  }

  /// 保存凭证。返回边车给的警告文案（如 key 格式可疑、校验未通过
  /// 但已保存），无警告时返回 null；调用方应把警告明示给用户，
  /// 而不是无条件报「已保存/已连接」。
  Future<String?> saveCredentials(
    PlatformSource source, {
    String? apiKey,
    String? appId,
    String? privateKey,
  }) async {
    final r = await _rpc.callRpc('platform.saveCredentials', {
      'source': source.name,
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'apiKey': apiKey.trim(),
      if (appId != null && appId.trim().isNotEmpty) 'appId': appId.trim(),
      if (privateKey != null && privateKey.trim().isNotEmpty)
        'privateKey': privateKey.trim(),
    });
    final warning = (r['warning'] as String?)?.trim();
    return (warning == null || warning.isEmpty) ? null : warning;
  }

  Future<void> logout(PlatformSource source) async {
    await _rpc.callRpc('platform.logout', {'source': source.name});
  }
}
