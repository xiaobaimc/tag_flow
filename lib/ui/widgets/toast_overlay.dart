import 'package:material_ui/material_ui.dart';

import '../../services/notification_service.dart';
import 'toast_notification_widget.dart';

class _ToastEntry {
  final AppNotification notification;
  final AnimationController controller;
  bool isExiting = false;

  _ToastEntry({required this.notification, required this.controller});
}

/// 右下悬浮通知层：定位在底部状态栏上方，不遮挡底栏及进度条
class ToastOverlay extends StatefulWidget {
  final NotificationService service;
  final double bottomOffset;

  const ToastOverlay({
    super.key,
    required this.service,
    this.bottomOffset = 46,
  });

  @override
  State<ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends State<ToastOverlay>
    with TickerProviderStateMixin {
  static const Duration _animationDuration = Duration(milliseconds: 280);

  final Map<String, _ToastEntry> _entries = {};

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onServiceChanged);
    _syncEntries(initial: true);
  }

  @override
  void didUpdateWidget(covariant ToastOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service.removeListener(_onServiceChanged);
      widget.service.addListener(_onServiceChanged);
      _syncEntries();
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_onServiceChanged);
    for (final entry in _entries.values) {
      entry.controller.dispose();
    }
    _entries.clear();
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    _syncEntries();
    setState(() {});
  }

  void _syncEntries({bool initial = false}) {
    final service = widget.service;
    final currentIds = service.notifications.map((n) => n.id).toSet();

    for (final notification in service.notifications) {
      if (_entries.containsKey(notification.id)) {
        _entries[notification.id]!.notification.count = notification.count;
      } else {
        final controller = AnimationController(
          vsync: this,
          duration: _animationDuration,
        );
        _entries[notification.id] = _ToastEntry(
          notification: notification,
          controller: controller,
        );
        if (initial) {
          controller.value = 1.0;
        } else {
          controller.forward();
        }
      }
    }

    for (final id in _entries.keys.toList()) {
      if (!currentIds.contains(id) && !_entries[id]!.isExiting) {
        final entry = _entries[id]!;
        entry.isExiting = true;
        entry.controller.reverse().then((_) {
          if (mounted) {
            setState(() {
              _entries.remove(id);
              entry.controller.dispose();
            });
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) return const SizedBox.shrink();

    final sortedEntries = _entries.values.toList();

    return Positioned(
      right: 14,
      bottom: widget.bottomOffset,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: sortedEntries.map((entry) {
          return ToastNotificationWidget(
            key: ValueKey(entry.notification.id),
            notification: entry.notification,
            animation: entry.controller,
            onDismiss: () => widget.service.dismiss(entry.notification.id),
            onHoverStart: () =>
                widget.service.pauseTimer(entry.notification.id),
            onHoverEnd: () => widget.service.resumeTimer(entry.notification.id),
          );
        }).toList(),
      ),
    );
  }
}
