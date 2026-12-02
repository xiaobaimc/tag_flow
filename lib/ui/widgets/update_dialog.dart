import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/notification_service.dart';
import '../../services/update_check_service.dart';
import '../../services/update_checker.dart';

/// 弹出「发现新版本」对话框（纯文本展示更新日志，不使用 Markdown 渲染器）
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateInfo updateInfo, {
  NotificationService? notifications,
}) {
  final displayLatest = UpdateCheckService.displayVersion(
    updateInfo.latestVersion,
  );
  final displayCurrent = UpdateCheckService.displayVersion(appVersion);
  final notes = updateInfo.releaseNotes.trim();

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      final textTheme = Theme.of(dialogContext).textTheme;

      return AlertDialog(
        title: Text('发现新版本 $displayLatest'),
        content: SizedBox(
          width: 440,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(dialogContext).size.height * 0.6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前版本 $displayCurrent → 最新版本 $displayLatest',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.7),
                      ),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        notes.isEmpty ? '暂无更新日志' : notes,
                        style: textTheme.bodyMedium?.copyWith(height: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('稍后更新'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              final uri = Uri.tryParse(updateInfo.downloadUrl);
              if (uri == null) {
                notifications?.error('无效的下载链接');
                return;
              }
              try {
                final launched = await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                );
                if (!launched) {
                  notifications?.error('无法打开下载链接，请手动前往 GitHub Releases');
                }
              } catch (_) {
                notifications?.error('无法打开下载链接，请手动前往 GitHub Releases');
              }
            },
            child: const Text('前往下载'),
          ),
        ],
      );
    },
  );
}
