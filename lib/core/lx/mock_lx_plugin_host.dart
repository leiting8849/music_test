import '../../domain/models.dart';
import 'lx_plugin_host.dart';

/// 演示实现：不启动边车，返回假直链，保证骨架离线可跑。
class MockLxPluginHost implements LxPluginHost {
  final List<LxScriptInfo> _scripts = [
    const LxScriptInfo(
      id: 'mock-script',
      name: '演示音源脚本',
      version: '0.0.1',
      author: 'Echo',
      sources: ['qq', 'wy', 'kg'],
    ),
  ];

  @override
  Future<LxHealth> healthCheck() async =>
      LxHealth(ok: true, scriptCount: _scripts.length, message: 'mock');

  @override
  Future<LxScriptInfo> importScript({
    String? url,
    String? filePath,
    String? code,
  }) async {
    final info = LxScriptInfo(
      id: 'script-${_scripts.length}',
      name: url ?? filePath ?? '粘贴导入的脚本',
      sources: const ['qq', 'wy', 'kg'],
    );
    _scripts.add(info);
    return info;
  }

  @override
  Future<LxValidation> validateScript(String scriptId) async =>
      const LxValidation(ok: true, message: 'mock 校验通过');

  ResolvedUrl _fake(Song song, AudioQuality quality, String kind) {
    return ResolvedUrl(
      url: 'https://example.invalid/$kind/${song.platformSongId ?? song.id}'
          '?quality=${quality.name}',
      quality: quality,
      expiresAt: DateTime.now().add(const Duration(hours: 2)),
    );
  }

  @override
  Future<ResolvedUrl> resolvePlayUrl(
    Song song, {
    AudioQuality quality = AudioQuality.high,
  }) async {
    // 模拟边车解析耗时，让 UI 的加载状态有机会被看见。
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return _fake(song, quality, 'play');
  }

  @override
  Future<ResolvedUrl> resolveDownloadUrl(
    Song song, {
    AudioQuality quality = AudioQuality.lossless,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return _fake(song, quality, 'download');
  }

  @override
  Future<void> restart() async {}

  @override
  Future<void> dispose() async {}
}
