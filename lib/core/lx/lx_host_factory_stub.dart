import 'lx_plugin_host.dart';
import 'mock_lx_plugin_host.dart';

LxPluginHost createLxPluginHost({bool useSidecar = false}) =>
    MockLxPluginHost();
