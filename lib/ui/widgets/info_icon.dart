import 'package:material_ui/material_ui.dart';

/// 紧跟在设置项标题右侧的信息提示图标（与 myune_music_media 保持一致）
class InfoIcon extends StatelessWidget {
  const InfoIcon(
    this.message, {
    super.key,
    this.size = 18,
    this.icon = Icons.info_outline,
  });

  final String message;
  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final disabledColor = Theme.of(context).disabledColor;
    return Tooltip(
      message: message,
      child: Icon(icon, size: size, color: disabledColor),
    );
  }
}
