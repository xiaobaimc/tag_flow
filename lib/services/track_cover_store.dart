import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 从音频文件按需读取内嵌封面原图字节的回调签名
typedef CoverBytesLoader = Future<Uint8List?> Function(String filePath);

/// 封面字节从缓存移除或替换时的清理回调（可用于同步驱逐 Flutter ImageCache）
typedef CoverBytesEvictCallback = void Function(Uint8List bytes);

/// 独立封面字节内存仓库：
/// 1. 与 AudioTrack 模型解耦，列表扫描阶段不常驻封面原图字节；
/// 2. 通过引用计数追踪视口/编辑器可见曲目，按需串行加载并支持滑出视口后自动取消；
/// 3. 维护精确字节数与真 LRU 顺序，按条目数与总字节双上限通过微任务合并淘汰不可见封面。
class TrackCoverStore {
  static const int defaultMaxEntries = 200;
  static const int defaultMaxBytes = 24 * 1024 * 1024; // 24 MB

  final CoverBytesLoader _loader;
  final CoverBytesEvictCallback? onEvictBytes;
  final int maxEntries;
  final int maxBytes;

  final LinkedHashMap<String, Uint8List> _covers =
      LinkedHashMap<String, Uint8List>();
  int _totalBytes = 0;

  /// 当前挂载可见的引用计数（支持左侧列表与右侧编辑器同时显示同一曲目）
  final Map<String, int> _visibleRefCounts = <String, int>{};

  /// 已全部卸载、等待超限时优先淘汰的候选集合
  final Set<String> _evictableKeys = <String>{};

  /// 已确认磁盘无内嵌封面的负缓存，避免重复读盘
  final Set<String> _coverlessKeys = <String>{};

  /// 串行按需加载队列（FIFO + 去重）
  final LinkedHashSet<String> _queue = LinkedHashSet<String>();
  final Set<String> _pendingKeys = <String>{};
  final Map<String, String> _rawPathByKey = <String, String>{};

  /// 按路径记录失效版本号，避免在途旧读盘覆盖新保存/新失效状态
  final Map<String, int> _generations = <String, int>{};

  /// 按路径细粒度订阅，封面加载/回收仅刷新对应项，不触发整页重建
  final Map<String, Set<VoidCallback>> _pathListeners =
      <String, Set<VoidCallback>>{};

  bool _workerRunning = false;
  bool _evictionScheduled = false;
  bool _disposed = false;

  TrackCoverStore({
    required CoverBytesLoader loadCoverBytes,
    this.onEvictBytes,
    this.maxEntries = defaultMaxEntries,
    this.maxBytes = defaultMaxBytes,
  }) : _loader = loadCoverBytes;

  static String normalizeKey(String filePath) => p.normalize(filePath);

  int get cachedCount => _covers.length;
  int get totalBytes => _totalBytes;
  int get pendingCount => _pendingKeys.length;

  int refCountOf(String filePath) =>
      _visibleRefCounts[normalizeKey(filePath)] ?? 0;

  bool isEvictable(String filePath) =>
      _evictableKeys.contains(normalizeKey(filePath));

  bool isKnownCoverless(String filePath) =>
      _coverlessKeys.contains(normalizeKey(filePath));

  /// 读取已缓存封面并刷新 LRU 访问顺序
  Uint8List? coverOf(String filePath) {
    final key = normalizeKey(filePath);
    final bytes = _covers[key];
    if (bytes != null) {
      _covers.remove(key);
      _covers[key] = bytes;
    }
    return bytes;
  }

  /// 仅查看缓存而不改变 LRU 顺序
  Uint8List? peekCover(String filePath) => _covers[normalizeKey(filePath)];

  void addPathListener(String filePath, VoidCallback listener) {
    if (_disposed) return;
    final key = normalizeKey(filePath);
    _pathListeners.putIfAbsent(key, () => <VoidCallback>{}).add(listener);
  }

  void removePathListener(String filePath, VoidCallback listener) {
    final key = normalizeKey(filePath);
    final listeners = _pathListeners[key];
    if (listeners == null) return;
    listeners.remove(listener);
    if (listeners.isEmpty) {
      _pathListeners.remove(key);
    }
  }

  /// 视图挂载时调用：增加可见引用计数，取消淘汰标记，未命中则入队按需读取
  void retainCover(String filePath, {bool knownNoCover = false}) {
    if (_disposed) return;
    final key = normalizeKey(filePath);
    _visibleRefCounts[key] = (_visibleRefCounts[key] ?? 0) + 1;
    _evictableKeys.remove(key);
    _rawPathByKey[key] = filePath;

    if (knownNoCover) {
      _coverlessKeys.add(key);
      return;
    }
    if (_covers.containsKey(key)) {
      final existing = _covers.remove(key)!;
      _covers[key] = existing;
      return;
    }
    if (_coverlessKeys.contains(key) || _pendingKeys.contains(key)) {
      return;
    }
    _pendingKeys.add(key);
    _queue.add(key);
    _ensureWorkerRunning();
  }

  /// 视图卸载或切换曲目时调用：扣减引用计数，归零后取消未执行队列并标记可淘汰
  void releaseCover(String filePath) {
    if (_disposed) return;
    final key = normalizeKey(filePath);
    final current = _visibleRefCounts[key];
    if (current == null) return;
    if (current > 1) {
      _visibleRefCounts[key] = current - 1;
      return;
    }

    _visibleRefCounts.remove(key);
    if (_queue.remove(key)) {
      _pendingKeys.remove(key);
    }
    if (_covers.containsKey(key)) {
      _evictableKeys.add(key);
      _scheduleEviction();
    }
  }

  /// 当音频磁盘封面发生保存修改或还原时刷新/失效该路径缓存
  void invalidateCover(
    String filePath, {
    Uint8List? updatedBytes,
    bool? knownHasCover,
  }) {
    if (_disposed) return;
    final key = normalizeKey(filePath);
    _generations[key] = (_generations[key] ?? 0) + 1;
    _queue.remove(key);
    _pendingKeys.remove(key);
    _coverlessKeys.remove(key);
    _evictableKeys.remove(key);
    _rawPathByKey[key] = filePath;

    final isVisible = (_visibleRefCounts[key] ?? 0) > 0;
    if (updatedBytes != null && updatedBytes.isNotEmpty) {
      if (isVisible) {
        _putBytes(key, updatedBytes);
        _notifyPath(key);
        _scheduleEviction();
      } else {
        _removeBytes(key);
      }
      return;
    }

    _removeBytes(key);
    if (knownHasCover == false) {
      _coverlessKeys.add(key);
      _notifyPath(key);
      return;
    }

    _notifyPath(key);
    if (isVisible) {
      _pendingKeys.add(key);
      _queue.add(key);
      _ensureWorkerRunning();
    }
  }

  /// 曲目从工作台移除时立即释放对应缓存
  void removeTrack(String filePath) {
    if (_disposed) return;
    final key = normalizeKey(filePath);
    _generations[key] = (_generations[key] ?? 0) + 1;
    _queue.remove(key);
    _pendingKeys.remove(key);
    _coverlessKeys.remove(key);
    _evictableKeys.remove(key);
    _visibleRefCounts.remove(key);
    _rawPathByKey.remove(key);
    _removeBytes(key);
  }

  /// 清空全部缓存
  void clear() {
    if (_disposed) return;
    for (final key in _covers.keys) {
      _generations[key] = (_generations[key] ?? 0) + 1;
    }
    final oldBytes = List<Uint8List>.of(_covers.values);
    _covers.clear();
    _totalBytes = 0;
    _queue.clear();
    _pendingKeys.clear();
    _coverlessKeys.clear();
    _evictableKeys.clear();
    _visibleRefCounts.clear();
    _rawPathByKey.clear();
    for (final bytes in oldBytes) {
      onEvictBytes?.call(bytes);
    }
  }

  void dispose() {
    if (_disposed) return;
    clear();
    _pathListeners.clear();
    _generations.clear();
    _disposed = true;
  }

  void _ensureWorkerRunning() {
    if (_workerRunning || _disposed) return;
    _workerRunning = true;
    unawaited(_runWorker());
  }

  Future<void> _runWorker() async {
    try {
      while (_queue.isNotEmpty && !_disposed) {
        final key = _queue.first;
        _queue.remove(key);

        // 出队前二次校验可见性，跳过已滑出视口的请求
        if ((_visibleRefCounts[key] ?? 0) <= 0) {
          _pendingKeys.remove(key);
          continue;
        }

        final rawPath = _rawPathByKey[key] ?? key;
        final generation = _generations[key] ?? 0;

        Uint8List? bytes;
        try {
          bytes = await _loader(rawPath);
        } catch (_) {
          bytes = null;
        } finally {
          _pendingKeys.remove(key);
        }

        if (_disposed) break;
        if ((_generations[key] ?? 0) != generation) {
          continue;
        }

        // 异步读盘返回后再次检查可见性，避免“孤儿钉选”
        final isStillVisible = (_visibleRefCounts[key] ?? 0) > 0;
        if (bytes != null && bytes.isNotEmpty) {
          _coverlessKeys.remove(key);
          if (isStillVisible) {
            _putBytes(key, bytes);
            _evictableKeys.remove(key);
            _notifyPath(key);
            _scheduleEviction();
          } else if (_covers.length < maxEntries &&
              _totalBytes + bytes.lengthInBytes <= maxBytes) {
            _putBytes(key, bytes);
            _evictableKeys.add(key);
            _scheduleEviction();
          }
        } else {
          _coverlessKeys.add(key);
          final removed = _removeBytes(key);
          _evictableKeys.remove(key);
          if (removed != null) {
            _notifyPath(key);
          }
        }
      }
    } finally {
      _workerRunning = false;
      if (_queue.isNotEmpty && !_disposed) {
        _ensureWorkerRunning();
      }
    }
  }

  void _putBytes(String key, Uint8List bytes) {
    final old = _covers.remove(key);
    if (old != null) {
      _totalBytes -= old.lengthInBytes;
      if (!identical(old, bytes)) {
        onEvictBytes?.call(old);
      }
    }
    _covers[key] = bytes;
    _totalBytes += bytes.lengthInBytes;
  }

  Uint8List? _removeBytes(String key) {
    final removed = _covers.remove(key);
    if (removed != null) {
      _totalBytes -= removed.lengthInBytes;
      if (_totalBytes < 0) _totalBytes = 0;
      onEvictBytes?.call(removed);
    }
    return removed;
  }

  void _scheduleEviction() {
    if (_evictionScheduled || _disposed) return;
    if (_covers.length <= maxEntries && _totalBytes <= maxBytes) return;
    if (_evictableKeys.isEmpty) return;
    _evictionScheduled = true;
    scheduleMicrotask(_evictIfNeeded);
  }

  void _evictIfNeeded() {
    _evictionScheduled = false;
    if (_disposed) return;
    if (_covers.length <= maxEntries && _totalBytes <= maxBytes) return;
    if (_evictableKeys.isEmpty) return;

    final toEvict = <String>[];
    var simulatedCount = _covers.length;
    var simulatedBytes = _totalBytes;

    // LinkedHashMap 头部的条目为最久未访问项（LRU）
    for (final entry in _covers.entries) {
      if (simulatedCount <= maxEntries && simulatedBytes <= maxBytes) break;
      final key = entry.key;
      if (!_evictableKeys.contains(key)) continue;
      if ((_visibleRefCounts[key] ?? 0) > 0) continue;
      toEvict.add(key);
      simulatedCount--;
      simulatedBytes -= entry.value.lengthInBytes;
    }

    for (final key in toEvict) {
      _evictableKeys.remove(key);
      final removed = _removeBytes(key);
      if (removed != null) {
        _notifyPath(key);
      }
    }
  }

  void _notifyPath(String key) {
    if (_disposed) return;
    final listeners = _pathListeners[key];
    if (listeners == null || listeners.isEmpty) return;
    for (final listener in List<VoidCallback>.of(listeners)) {
      listener();
    }
  }
}
