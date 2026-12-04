import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'services/license_service.dart';
import 'src/rust/frb_generated.dart';
import 'ui/tag_flow_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 收紧全局解码图缓存上限（须略高于 thumbnailStore 的 80 条上限，确保缓存命中的缩略图无需在滚屏时重复解码）
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 10 * 1024 * 1024;
  AppLicenses.register();
  await RustLib.init();

  _setupDesktopWindow();

  runApp(const TagFlowApp());
}

void _setupDesktopWindow() {
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return;
  }
  try {
    final window = WindowManager.instance.getCurrent();
    if (window == null) return;

    window.title = 'Tag Flow';
    window.titleBarStyle = TitleBarStyle.hidden;
    window.setSize(const Size(1240, 780).toNative(), false);
    window.minimumSize = const Size(840, 560).toNative();
    if (!Platform.isLinux) {
      window.hasShadow = true;
    }
    window.center();
    window.show();
    window.focus();
  } catch (_) {
    // 忽略窗口初始化异常，保证应用可正常启动
  }
}
