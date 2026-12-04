import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../services/track_cover_store.dart';

/// 将曲目封面的按需加载与视口回收绑定到 Widget 生命周期：
/// - 若存在未保存的草稿修改（[coverDirty]），直接展示 [draftCoverBytes] 而不占用磁盘缓存；
/// - 滚屏期间（[isScrollingListenable] 为 true 或 [Scrollable.recommendDeferredLoadingForContext] 为 true）
///   延后磁盘读取与新的 GPU 图片解码，仅直接展示已在 [ImageCache] 中解码就绪的缩略图，
///   既保持流畅滚动，又规避 Flutter 3.50 Windows ANGLE/D3D11 在滚屏呈帧期间并发解码图片触发的驱动崩溃 (#196618)；
/// - 滑出视口或销毁时成对释放引用计数，供 [TrackCoverStore] 回收内存。
class TrackCoverBuilder extends StatefulWidget {
  final TrackCoverStore coverStore;
  final String filePath;
  final bool hasSavedCover;
  final bool coverDirty;
  final Uint8List? draftCoverBytes;

  /// 可选的滚动状态监听（用于鼠标滚轮/拖动滚动条等非惯性滚动场景下暂停新图解码）
  final ValueListenable<bool>? isScrollingListenable;

  final Widget Function(BuildContext context, Uint8List? coverBytes) builder;

  const TrackCoverBuilder({
    super.key,
    required this.coverStore,
    required this.filePath,
    required this.hasSavedCover,
    this.coverDirty = false,
    this.draftCoverBytes,
    this.isScrollingListenable,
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
  bool _deferredDecodePending = false;

  bool get _needsDiskCover => !widget.coverDirty && widget.hasSavedCover;
  bool get _isActivelyScrolling => widget.isScrollingListenable?.value ?? false;

  @override
  void initState() {
    super.initState();
    widget.isScrollingListenable?.addListener(_handleScrollStateChanged);
    _attach();
  }

  @override
  void didUpdateWidget(covariant TrackCoverBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isScrollingListenable != widget.isScrollingListenable) {
      oldWidget.isScrollingListenable?.removeListener(
        _handleScrollStateChanged,
      );
      widget.isScrollingListenable?.addListener(_handleScrollStateChanged);
    }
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
    widget.isScrollingListenable?.removeListener(_handleScrollStateChanged);
    _detach();
    super.dispose();
  }

  void _handleScrollStateChanged() {
    if (!mounted || _isActivelyScrolling) return;
    if (_deferredDecodePending) {
      _deferredDecodePending = false;
      setState(() {});
    }
    if (_needsDiskCover && _retainedPath == null) {
      _requestWhenIdle(_requestToken);
    }
  }

  void _attach() {
    _deferredDecodePending = false;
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

    if (_isActivelyScrolling) {
      // 等待 _handleScrollStateChanged 在滚动停止后唤醒
      return;
    }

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
    _deferredDecodePending = false;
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

  /// 检查缩略图字节是否已在 Flutter ImageCache 中解码就绪（命中则无需 IO 线程重新解码上传纹理）
  static bool _isAlreadyDecodedInImageCache(Uint8List bytes) {
    try {
      final status = PaintingBinding.instance.imageCache.statusForKey(
        MemoryImage(bytes),
      );
      return status.keepAlive || status.live;
    } catch (_) {
      return true;
    }
  }

  @override
  Widget build(BuildContext context) {
    Uint8List? effectiveBytes;
    if (widget.coverDirty) {
      effectiveBytes = widget.draftCoverBytes;
    } else if (widget.hasSavedCover && _cachedCover != null) {
      if (_isActivelyScrolling &&
          !_isAlreadyDecodedInImageCache(_cachedCover!)) {
        // 滚屏中若尚未在 ImageCache 解码，先延后到停止滚动后再解码，避免触发 Windows ANGLE 并发解码崩溃
        _deferredDecodePending = true;
        effectiveBytes = null;
      } else {
        _deferredDecodePending = false;
        effectiveBytes = _cachedCover;
      }
    }
    return widget.builder(context, effectiveBytes);
  }
}
