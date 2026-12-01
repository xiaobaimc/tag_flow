import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../services/track_cover_store.dart';

/// 将曲目封面的按需加载与视口回收绑定到 Widget 生命周期：
/// - 若存在未保存的草稿修改（[coverDirty]），直接展示 [draftCoverBytes] 而不占用磁盘缓存；
/// - 否则在列表快速滚动时通过 [Scrollable.recommendDeferredLoadingForContext] 延后读盘；
/// - 滑出视口或销毁时成对释放引用计数，供 [TrackCoverStore] 回收内存。
class TrackCoverBuilder extends StatefulWidget {
  final TrackCoverStore coverStore;
  final String filePath;
  final bool hasSavedCover;
  final bool coverDirty;
  final Uint8List? draftCoverBytes;
  final Widget Function(BuildContext context, Uint8List? coverBytes) builder;

  const TrackCoverBuilder({
    super.key,
    required this.coverStore,
    required this.filePath,
    required this.hasSavedCover,
    this.coverDirty = false,
    this.draftCoverBytes,
    required this.builder,
  });

  @override
  State<TrackCoverBuilder> createState() => _TrackCoverBuilderState();
}

class _TrackCoverBuilderState extends State<TrackCoverBuilder> {
  String? _listeningPath;
  String? _retainedPath;
  Uint8List? _cachedCover;
  int _requestToken = 0;

  bool get _needsDiskCover => !widget.coverDirty && widget.hasSavedCover;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant TrackCoverBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverStore != widget.coverStore ||
        oldWidget.filePath != widget.filePath ||
        oldWidget.hasSavedCover != widget.hasSavedCover ||
        oldWidget.coverDirty != widget.coverDirty) {
      _detach(store: oldWidget.coverStore);
      _attach();
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _attach() {
    if (!_needsDiskCover) {
      _cachedCover = null;
      return;
    }

    final path = widget.filePath;
    _listeningPath = path;
    widget.coverStore.addPathListener(path, _handleCoverChanged);
    _cachedCover = widget.coverStore.coverOf(path);

    if (_cachedCover != null) {
      // 已命中内存缓存：立即增加引用计数防止滚屏期间被淘汰（无 I/O、无重建）
      _retainedPath = path;
      widget.coverStore.retainCover(path);
      return;
    }

    final token = ++_requestToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestWhenIdle(token);
    });
  }

  void _requestWhenIdle(int token) {
    if (!mounted || token != _requestToken || !_needsDiskCover) return;
    if (_retainedPath != null) return;

    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        scheduleMicrotask(() => _requestWhenIdle(token));
      });
      return;
    }

    final path = widget.filePath;
    _retainedPath = path;
    widget.coverStore.retainCover(path);

    final latest = widget.coverStore.coverOf(path);
    if (!identical(latest, _cachedCover) && mounted) {
      setState(() => _cachedCover = latest);
    }
  }

  void _detach({TrackCoverStore? store}) {
    final targetStore = store ?? widget.coverStore;
    _requestToken++;
    if (_listeningPath != null) {
      targetStore.removePathListener(_listeningPath!, _handleCoverChanged);
      _listeningPath = null;
    }
    if (_retainedPath != null) {
      targetStore.releaseCover(_retainedPath!);
      _retainedPath = null;
    }
    _cachedCover = null;
  }

  void _handleCoverChanged() {
    if (!mounted || !_needsDiskCover) return;
    final latest = widget.coverStore.coverOf(widget.filePath);
    if (!identical(latest, _cachedCover)) {
      setState(() => _cachedCover = latest);
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveBytes = widget.coverDirty
        ? widget.draftCoverBytes
        : (widget.hasSavedCover ? _cachedCover : null);
    return widget.builder(context, effectiveBytes);
  }
}
