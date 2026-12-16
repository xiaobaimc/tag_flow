import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../lyrics/lyric_serializer.dart';
import '../models/audio_track.dart';
import '../models/metadata_candidate.dart';
import '../services/auto_tag_pipeline.dart';
import '../services/notification_service.dart';
import '../services/preferences_service.dart';
import '../services/providers/music_metadata_provider.dart';
import '../services/tag_repository.dart';
import '../services/track_cover_store.dart';
import '../services/track_search_service.dart';

/// 曲目列表筛选条件
enum TrackFilterMode {
  all('全部'),
  incomplete('缺标签'),
  needsReview('待挑选'),
  unsaved('未保存');

  final String label;
  const TrackFilterMode(this.label);
}

/// 批量处理进度快照
class BatchProgress {
  final int completed;
  final int total;
  final String currentItem;

  const BatchProgress({
    required this.completed,
    required this.total,
    this.currentItem = '',
  });

  double get fraction => total > 0 ? (completed / total).clamp(0.0, 1.0) : 0.0;
}

/// 底部状态栏快照（独立 ValueNotifier，避免频繁重建整页）
class StatusSnapshot {
  final String message;
  final BatchProgress? progress;
  final bool isScanning;
  final bool isAutoTagging;
  final bool isBatchSaving;
  final bool cancelRequested;

  const StatusSnapshot({
    required this.message,
    this.progress,
    this.isScanning = false,
    this.isAutoTagging = false,
    this.isBatchSaving = false,
    this.cancelRequested = false,
  });

  bool get isGlobalBusy => isScanning || isAutoTagging || isBatchSaving;
}

/// 多选批量编辑补丁（仅 apply* 为 true 的字段会被覆盖写入草稿）
class BatchTagPatch {
  final bool applyArtist;
  final String? artist;
  final bool applyAlbum;
  final String? album;
  final bool applyAlbumArtist;
  final String? albumArtist;
  final bool applyYear;
  final int? year;
  final bool applyGenre;
  final String? genre;
  final bool applyComposer;
  final String? composer;
  final bool applyComment;
  final String? comment;
  final bool applyCover;
  final Uint8List? coverBytes;
  final String? coverMime;

  const BatchTagPatch({
    this.applyArtist = false,
    this.artist,
    this.applyAlbum = false,
    this.album,
    this.applyAlbumArtist = false,
    this.albumArtist,
    this.applyYear = false,
    this.year,
    this.applyGenre = false,
    this.genre,
    this.applyComposer = false,
    this.composer,
    this.applyComment = false,
    this.comment,
    this.applyCover = false,
    this.coverBytes,
    this.coverMime,
  });

  bool get isEmpty =>
      !applyArtist &&
      !applyAlbum &&
      !applyAlbumArtist &&
      !applyYear &&
      !applyGenre &&
      !applyComposer &&
      !applyComment &&
      !applyCover;
}

/// 主工作台状态管理器
class WorkbenchController extends ChangeNotifier {
  final TagRepository tagRepository;
  final AutoTagPipeline pipeline;
  final PreferencesService? preferencesService;
  final NotificationService notifications;
  final bool _ownsNotifications;
  final TrackSearchService searchService;
  final bool Function(String path) _fileExistsCheck;

  /// 编辑器单曲原图封面缓存（小容量：仅保留当前与最近 2 首原图，最高 6 MB）
  final TrackCoverStore coverStore;
  final bool _ownsCoverStore;

  /// 左侧曲目列表 96×96 小缩略图缓存（每张仅 ~4 KB，120 张不足 1 MB，大幅削减列表内存占用）
  final TrackCoverStore thumbnailStore;
  final bool _ownsThumbnailStore;

  WorkbenchController({
    required this.tagRepository,
    required this.pipeline,
    this.preferencesService,
    NotificationService? notificationService,
    TrackCoverStore? coverStore,
    TrackCoverStore? thumbnailStore,
    this.searchService = const TrackSearchService(),
    bool Function(String path)? fileExistsCheck,
  }) : notifications = notificationService ?? NotificationService(),
       _ownsNotifications = notificationService == null,
       _fileExistsCheck = fileExistsCheck ?? _defaultFileExists,
       coverStore =
           coverStore ??
           TrackCoverStore(
             loadCoverBytes: (filePath) async =>
                 (await tagRepository.readTrackCover(filePath))?.bytes,
             onEvictBytes: _evictCoverFromImageCache,
             maxEntries: 3,
             maxBytes: 6 * 1024 * 1024,
           ),
       _ownsCoverStore = coverStore == null,
       thumbnailStore =
           thumbnailStore ??
           TrackCoverStore(
             loadCoverBytes: (filePath) => tagRepository
                 .readTrackCoverThumbnail(filePath, maxDimension: 96),
             onEvictBytes: _evictThumbnailFromImageCache,
             maxEntries: 80,
             maxBytes: 2 * 1024 * 1024,
           ),
       _ownsThumbnailStore = thumbnailStore == null {
    if (preferencesService == null) {
      _prefsLoadedCompleter.complete();
    }
  }

  static bool _defaultFileExists(String path) => File(path).existsSync();

  static void _evictCoverFromImageCache(Uint8List bytes) {
    final ImageCache cache;
    try {
      cache = PaintingBinding.instance.imageCache;
    } catch (_) {
      return;
    }
    final provider = MemoryImage(bytes);
    unawaited(provider.evict(cache: cache));
    unawaited(ResizeImage(provider, width: 272).evict(cache: cache));
  }

  static void _evictThumbnailFromImageCache(Uint8List bytes) {
    final ImageCache cache;
    try {
      cache = PaintingBinding.instance.imageCache;
    } catch (_) {
      return;
    }
    final provider = MemoryImage(bytes);
    unawaited(provider.evict(cache: cache));
    unawaited(ResizeImage(provider, width: 88).evict(cache: cache));
  }

  final List<AudioTrack> _tracks = [];
  final List<ValueNotifier<AudioTrack>> _trackNotifiers = [];
  final Set<int> _selectedIndices = <int>{};
  int? _selectedIndex;
  int? _selectionAnchor;
  bool _explicitSelectionMode = false;

  TrackFilterMode _filterMode = TrackFilterMode.all;
  String _searchQuery = '';

  bool _isScanning = false;
  bool _isAutoTagging = false;
  bool _isBatchSaving = false;
  bool _cancelRequested = false;
  final Set<String> _busyPaths = <String>{};
  final Set<String> _loadingLyricsPaths = <String>{};

  String _statusMessage = '请选择或拖入音频文件 / 音乐文件夹开始扫描';
  BatchProgress? _batchProgress;
  AutoTagConfig _config = const AutoTagConfig();
  bool _autoCheckUpdates = true;
  final Completer<void> _prefsLoadedCompleter = Completer<void>();

  /// 独立状态栏通知器
  late final ValueNotifier<StatusSnapshot> statusNotifier = ValueNotifier(
    StatusSnapshot(message: _statusMessage),
  );

  /// 独立全局配置通知器
  late final ValueNotifier<AutoTagConfig> configNotifier = ValueNotifier(
    _config,
  );

  /// 启动时自动检查更新开关通知器
  late final ValueNotifier<bool> autoCheckUpdatesNotifier = ValueNotifier(
    _autoCheckUpdates,
  );

  /// 独立曲目忙碌路径集合通知器
  final ValueNotifier<Set<String>> busyPathsNotifier = ValueNotifier(
    const <String>{},
  );

  List<AudioTrack> get tracks => List.unmodifiable(_tracks);
  int? get selectedIndex => _selectedIndex;
  Set<int> get selectedIndices => Set.unmodifiable(_selectedIndices);
  bool get isMultiSelectMode => _selectedIndices.length > 1;
  bool get isSelectionMode => _explicitSelectionMode || isMultiSelectMode;
  TrackFilterMode get filterMode => _filterMode;
  String get searchQuery => _searchQuery;

  AudioTrack? get selectedTrack =>
      (_selectedIndex != null &&
          _selectedIndex! >= 0 &&
          _selectedIndex! < _tracks.length)
      ? _tracks[_selectedIndex!]
      : null;

  /// 获取单首曲目的细粒度监听器，输入文字时只触发该曲目组件重建
  ValueListenable<AudioTrack> trackListenable(int index) =>
      _trackNotifiers[index];

  bool get isScanning => _isScanning;
  bool get isAutoTagging => _isAutoTagging;
  bool get isBatchSaving => _isBatchSaving;
  bool get cancelRequested => _cancelRequested;
  bool get isGlobalBusy => _isScanning || _isAutoTagging || _isBatchSaving;
  bool get isBusy => isGlobalBusy || _busyPaths.isNotEmpty;
  bool isTrackBusy(String filePath) => _busyPaths.contains(filePath);

  String get statusMessage => _statusMessage;
  BatchProgress? get batchProgress => _batchProgress;
  AutoTagConfig get config => _config;
  bool get autoCheckUpdates => _autoCheckUpdates;
  Future<void> get preferencesLoadedFuture => _prefsLoadedCompleter.future;

  int get incompleteCount =>
      _tracks.where((track) => !track.isMetadataComplete).length;
  int get needsReviewCount => _tracks
      .where((track) => track.status == TrackProcessStatus.needsReview)
      .length;
  int get unsavedCount =>
      _tracks.where((track) => track.hasUnsavedEdits).length;

  /// 返回当前筛选 + 模糊搜索条件下的原列表索引集合（带相关性排序）
  List<int> get filteredTrackIndices {
    final stage1 = <int>[];
    for (var i = 0; i < _tracks.length; i++) {
      final track = _tracks[i];
      final passFilter = switch (_filterMode) {
        TrackFilterMode.all => true,
        TrackFilterMode.incomplete => !track.isMetadataComplete,
        TrackFilterMode.needsReview =>
          track.status == TrackProcessStatus.needsReview,
        TrackFilterMode.unsaved => track.hasUnsavedEdits,
      };
      if (passFilter) stage1.add(i);
    }

    if (_searchQuery.trim().isEmpty) return stage1;
    return searchService.filterAndRank(_searchQuery, _tracks, stage1);
  }

  /// 统计指定索引集合中有未保存修改的曲目数量
  int countUnsavedIn(Iterable<int> indices) {
    var count = 0;
    for (final idx in indices) {
      if (idx >= 0 && idx < _tracks.length && _tracks[idx].hasUnsavedEdits) {
        count++;
      }
    }
    return count;
  }

  /// 发送普通悬浮通知
  void notifyInfo(String message) => notifications.info(message);

  /// 发送错误悬浮通知
  void notifyError(String message) => notifications.error(message);

  @override
  void dispose() {
    for (final notifier in _trackNotifiers) {
      notifier.dispose();
    }
    _trackNotifiers.clear();
    statusNotifier.dispose();
    configNotifier.dispose();
    autoCheckUpdatesNotifier.dispose();
    busyPathsNotifier.dispose();
    if (_ownsCoverStore) {
      coverStore.dispose();
    }
    if (_ownsThumbnailStore) {
      thumbnailStore.dispose();
    }
    if (_ownsNotifications) {
      notifications.dispose();
    }
    super.dispose();
  }

  // ---- 持久化加载与保存 ----

  /// 应用启动时自动恢复用户设置与上次工作台曲目列表
  Future<void> restorePersistedState() async {
    final prefs = preferencesService;
    if (prefs == null) {
      if (!_prefsLoadedCompleter.isCompleted) {
        _prefsLoadedCompleter.complete();
      }
      return;
    }

    try {
      final loadedConfig = await prefs.loadConfig();
      _config = loadedConfig;
      configNotifier.value = _config;
      final loadedAutoCheck = await prefs.loadAutoCheckUpdates();
      _autoCheckUpdates = loadedAutoCheck;
      autoCheckUpdatesNotifier.value = _autoCheckUpdates;
      notifyListeners();
    } catch (_) {
      // 读取设置失败时保持默认配置
    } finally {
      if (!_prefsLoadedCompleter.isCompleted) {
        _prefsLoadedCompleter.complete();
      }
    }

    try {
      final savedPaths = await prefs.loadTrackPaths();
      if (savedPaths.isEmpty) return;

      final validPaths = savedPaths
          .where((p) => tagRepository.isSupportedAudioFile(p))
          .where(_fileExistsCheck)
          .toList();
      final missingCount = savedPaths.length - validPaths.length;

      if (validPaths.isEmpty) {
        await prefs.saveTrackPaths(const []);
        return;
      }

      _isScanning = true;
      _emitStatus('正在恢复上次的 ${validPaths.length} 首歌曲...');
      notifyListeners();

      try {
        await _loadPaths(validPaths);
        final msg = missingCount > 0
            ? '已恢复 ${_tracks.length} 首歌曲 (已忽略 $missingCount 个失效路径)'
            : '已恢复上次列表，共 ${_tracks.length} 首歌曲';
        _emitStatus(msg);
      } finally {
        _isScanning = false;
        _emitStatus(_statusMessage);
        notifyListeners();
      }

      if (missingCount > 0) {
        await _persistTrackPaths();
      }
    } catch (_) {
      // 忽略恢复失败，保持空列表
    }
  }

  Future<void> _configSaveChain = Future<void>.value();
  Future<void> _autoCheckSaveChain = Future<void>.value();
  Future<void> _pathsSaveChain = Future<void>.value();

  Future<void> _persistConfig() {
    final prefs = preferencesService;
    if (prefs == null) return Future<void>.value();
    _configSaveChain = _configSaveChain.then((_) async {
      try {
        await prefs.saveConfig(_config);
      } catch (_) {}
    });
    return _configSaveChain;
  }

  Future<void> _persistAutoCheckUpdates() {
    final prefs = preferencesService;
    if (prefs == null) return Future<void>.value();
    _autoCheckSaveChain = _autoCheckSaveChain.then((_) async {
      try {
        await prefs.saveAutoCheckUpdates(_autoCheckUpdates);
      } catch (_) {}
    });
    return _autoCheckSaveChain;
  }

  Future<void> _persistTrackPaths() {
    final prefs = preferencesService;
    if (prefs == null) return Future<void>.value();
    _pathsSaveChain = _pathsSaveChain.then((_) async {
      try {
        await prefs.saveTrackPaths(_tracks.map((t) => t.filePath).toList());
      } catch (_) {}
    });
    return _pathsSaveChain;
  }

  void _emitStatus(String message, {BatchProgress? progress}) {
    _statusMessage = message;
    _batchProgress = progress;
    statusNotifier.value = StatusSnapshot(
      message: _statusMessage,
      progress: _batchProgress,
      isScanning: _isScanning,
      isAutoTagging: _isAutoTagging,
      isBatchSaving: _isBatchSaving,
      cancelRequested: _cancelRequested,
    );
  }

  void _emitToast(String message, {bool isError = false}) {
    if (isError) {
      notifications.error(message);
    } else {
      notifications.info(message);
    }
  }

  void _markPathBusy(String filePath, bool busy) {
    final changed = busy
        ? _busyPaths.add(filePath)
        : _busyPaths.remove(filePath);
    if (changed) {
      busyPathsNotifier.value = Set<String>.unmodifiable(_busyPaths);
    }
  }

  int _indexOfPath(String filePath) {
    return _tracks.indexWhere((t) => t.filePath == filePath);
  }

  void _appendTrack(AudioTrack track) {
    final withSnap = track.savedSnapshot == null
        ? track.captureSavedSnapshot()
        : track;
    _tracks.add(withSnap);
    _trackNotifiers.add(ValueNotifier<AudioTrack>(withSnap));
  }

  void _setTrack(int index, AudioTrack updated, {bool notifyWorkbench = true}) {
    if (index < 0 || index >= _tracks.length) return;
    _tracks[index] = updated;
    _trackNotifiers[index].value = updated;
    if (notifyWorkbench) {
      notifyListeners();
    }
  }

  // ---- 筛选、搜索、多选与列表管理 ----

  void setFilterMode(TrackFilterMode mode) {
    if (_filterMode == mode) return;
    _filterMode = mode;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    notifyListeners();
  }

  void toggleSelectionMode() {
    if (_explicitSelectionMode || isMultiSelectMode) {
      _explicitSelectionMode = false;
      if (_selectedIndices.length > 1) {
        final keep = _selectedIndex ?? _selectedIndices.first;
        _selectedIndices
          ..clear()
          ..add(keep);
        _selectedIndex = keep;
        _selectionAnchor = keep;
      }
    } else {
      _explicitSelectionMode = true;
    }
    notifyListeners();
  }

  void selectTrack(int index) {
    if (index < 0 || index >= _tracks.length) return;
    _selectedIndex = index;
    _selectionAnchor = index;
    _selectedIndices
      ..clear()
      ..add(index);
    notifyListeners();
    unawaited(ensureTrackLyricsLoaded(index));
  }

  /// 按需加载单首曲目的完整歌词文本（扫描阶段仅探测 hasSavedLyrics，选中编辑时才真正读盘）
  Future<void> ensureTrackLyricsLoaded(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    final initial = _tracks[index];
    if (initial.lyricsLoaded) return;

    final filePath = initial.filePath;
    if (!initial.hasSavedLyrics) {
      final snap = initial.savedSnapshot;
      final updatedSnap = snap != null
          ? AudioTrackSnapshot(
              title: snap.title,
              artist: snap.artist,
              album: snap.album,
              albumArtist: snap.albumArtist,
              year: snap.year,
              trackNumber: snap.trackNumber,
              trackTotal: snap.trackTotal,
              discNumber: snap.discNumber,
              discTotal: snap.discTotal,
              genre: snap.genre,
              composer: snap.composer,
              comment: snap.comment,
              hasLyrics: false,
              lyricsLoaded: true,
              lyrics: null,
              hasCover: snap.hasCover,
              coverByteLength: snap.coverByteLength,
              coverMime: snap.coverMime,
            )
          : null;
      _setTrack(
        index,
        initial.copyWith(
          lyricsLoaded: true,
          lyrics: null,
          savedSnapshot: updatedSnap,
        ),
        notifyWorkbench: false,
      );
      return;
    }

    if (!_loadingLyricsPaths.add(filePath)) return;
    try {
      final loaded = await tagRepository.readTrackLyrics(filePath);
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx < 0) return;
      final latest = _tracks[currentIdx];
      // 若等待期间用户已拉取或修改过歌词，则仅补齐快照而不覆盖草稿
      if (latest.lyricsLoaded) return;

      final snap = latest.savedSnapshot;
      final updatedSnap = snap != null
          ? AudioTrackSnapshot(
              title: snap.title,
              artist: snap.artist,
              album: snap.album,
              albumArtist: snap.albumArtist,
              year: snap.year,
              trackNumber: snap.trackNumber,
              trackTotal: snap.trackTotal,
              discNumber: snap.discNumber,
              discTotal: snap.discTotal,
              genre: snap.genre,
              composer: snap.composer,
              comment: snap.comment,
              hasLyrics: loaded != null,
              lyricsLoaded: true,
              lyrics: loaded,
              hasCover: snap.hasCover,
              coverByteLength: snap.coverByteLength,
              coverMime: snap.coverMime,
            )
          : null;

      final next = latest.copyWith(
        hasSavedLyrics: loaded != null,
        lyricsLoaded: true,
        lyrics: loaded,
        savedSnapshot: updatedSnap,
        syncRevision: latest.syncRevision + 1,
      );
      _setTrack(currentIdx, next, notifyWorkbench: false);
    } catch (_) {
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0 && !_tracks[currentIdx].lyricsLoaded) {
        _setTrack(
          currentIdx,
          _tracks[currentIdx].copyWith(lyricsLoaded: true),
          notifyWorkbench: false,
        );
      }
    } finally {
      _loadingLyricsPaths.remove(filePath);
    }
  }

  /// Ctrl+Click 或多选模式下点击勾选框：切换单个曲目的选中状态
  void toggleTrackSelection(int index) {
    if (index < 0 || index >= _tracks.length) return;
    if (_selectedIndices.contains(index)) {
      if (_selectedIndices.length == 1 && !_explicitSelectionMode) return;
      _selectedIndices.remove(index);
      if (_selectedIndex == index) {
        _selectedIndex = _selectedIndices.isNotEmpty
            ? _selectedIndices.last
            : null;
      }
    } else {
      _selectedIndices.add(index);
      _selectedIndex = index;
      _selectionAnchor = index;
    }
    notifyListeners();
  }

  /// Shift+Click 按当前可见筛选列表进行范围多选
  void selectTrackRange(int index) {
    if (index < 0 || index >= _tracks.length) return;
    final visible = filteredTrackIndices;
    final anchor = _selectionAnchor ?? _selectedIndex ?? index;
    final anchorPos = visible.indexOf(anchor);
    final targetPos = visible.indexOf(index);
    if (anchorPos < 0 || targetPos < 0) {
      selectTrack(index);
      return;
    }
    final start = anchorPos < targetPos ? anchorPos : targetPos;
    final end = anchorPos < targetPos ? targetPos : anchorPos;
    _selectedIndices
      ..clear()
      ..addAll(visible.sublist(start, end + 1));
    _selectedIndex = index;
    notifyListeners();
  }

  /// 全选当前筛选结果中的所有曲目
  void selectAllFiltered() {
    final visible = filteredTrackIndices;
    if (visible.isEmpty) return;
    _selectedIndices
      ..clear()
      ..addAll(visible);
    _selectedIndex ??= visible.first;
    _selectionAnchor ??= visible.first;
    if (visible.length > 1) {
      _explicitSelectionMode = true;
    }
    notifyListeners();
  }

  /// 反选当前筛选结果中的曲目
  void invertFilteredSelection() {
    final visible = filteredTrackIndices;
    if (visible.isEmpty) return;
    for (final idx in visible) {
      if (_selectedIndices.contains(idx)) {
        _selectedIndices.remove(idx);
      } else {
        _selectedIndices.add(idx);
      }
    }
    if (_selectedIndices.isEmpty) {
      _selectedIndex = null;
    } else if (_selectedIndex == null ||
        !_selectedIndices.contains(_selectedIndex)) {
      _selectedIndex = _selectedIndices.first;
    }
    notifyListeners();
  }

  /// 退出多选，仅保留当前焦点曲目
  void clearMultiSelection() {
    _explicitSelectionMode = false;
    if (_selectedIndices.length > 1) {
      final keep = _selectedIndex ?? _selectedIndices.first;
      _selectedIndices
        ..clear()
        ..add(keep);
      _selectedIndex = keep;
      _selectionAnchor = keep;
    } else if (_selectedIndices.isEmpty && _tracks.isNotEmpty) {
      _selectedIndex = 0;
      _selectionAnchor = 0;
      _selectedIndices.add(0);
    }
    notifyListeners();
  }

  /// 按当前筛选列表切换上/下一首曲目（用于快捷键 Alt+↑ / Alt+↓）
  void selectAdjacentTrack(int delta) {
    final visible = filteredTrackIndices;
    if (visible.isEmpty) return;
    if (_selectedIndex == null) {
      selectTrack(visible.first);
      return;
    }
    final currentPos = visible.indexOf(_selectedIndex!);
    if (currentPos < 0) {
      selectTrack(visible.first);
      return;
    }
    final nextPos = (currentPos + delta).clamp(0, visible.length - 1);
    selectTrack(visible[nextPos]);
  }

  /// 从列表中移除单首曲目（仅从工作台移除，不删除磁盘原文件）
  bool removeTrack(int index) => removeTracks([index]) > 0;

  /// 从列表中批量移除指定索引的曲目（仅从工作台移除，不删除磁盘原文件）
  int removeTracks(Iterable<int> indices) {
    if (isGlobalBusy) return 0;

    final toRemove = indices
        .where((i) => i >= 0 && i < _tracks.length)
        .where((i) => !isTrackBusy(_tracks[i].filePath))
        .toSet();
    if (toRemove.isEmpty) {
      if (indices.isNotEmpty) {
        _emitToast('正在处理中的歌曲无法移除，请稍候', isError: true);
      }
      return 0;
    }

    final oldSelectedPath = selectedTrack?.filePath;
    final oldSelectedPaths = _selectedIndices
        .where((i) => i >= 0 && i < _tracks.length)
        .map((i) => _tracks[i].filePath)
        .toSet();
    final minRemovedIdx = toRemove.reduce((a, b) => a < b ? a : b);

    final sortedDesc = toRemove.toList()..sort((a, b) => b.compareTo(a));
    for (final idx in sortedDesc) {
      final removedPath = _tracks[idx].filePath;
      _trackNotifiers[idx].dispose();
      _trackNotifiers.removeAt(idx);
      _tracks.removeAt(idx);
      coverStore.removeTrack(removedPath);
      thumbnailStore.removeTrack(removedPath);
      _loadingLyricsPaths.remove(removedPath);
    }

    // 重建选中索引映射
    _selectedIndices.clear();
    for (var i = 0; i < _tracks.length; i++) {
      if (oldSelectedPaths.contains(_tracks[i].filePath)) {
        _selectedIndices.add(i);
      }
    }

    if (_tracks.isEmpty) {
      _selectedIndex = null;
      _selectionAnchor = null;
      _explicitSelectionMode = false;
    } else {
      final restoredIdx = oldSelectedPath != null
          ? _indexOfPath(oldSelectedPath)
          : -1;
      if (restoredIdx >= 0) {
        _selectedIndex = restoredIdx;
      } else if (_selectedIndices.isNotEmpty) {
        _selectedIndex = _selectedIndices.first;
      } else {
        final nextIdx = minRemovedIdx.clamp(0, _tracks.length - 1);
        _selectedIndex = nextIdx;
        _selectedIndices.add(nextIdx);
      }
      _selectionAnchor = _selectedIndex;
    }

    final removedCount = toRemove.length;
    final msg = '已从列表移除 $removedCount 首歌曲';
    _emitStatus(msg);
    _emitToast(msg);
    notifyListeners();
    if (_selectedIndex != null) {
      unawaited(ensureTrackLyricsLoaded(_selectedIndex!));
    }
    unawaited(_persistTrackPaths());
    return removedCount;
  }

  // ---- 全局配置（修改后自动持久化） ----

  void updateOverwriteExisting(bool value) {
    _config = _config.copyWith(overwriteExisting: value);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateLyricFormat(EmbeddedLyricFormat format) {
    _config = _config.copyWith(lyricFormat: format);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateLyricSaveTarget(LyricSaveTarget target) {
    _config = _config.copyWith(lyricSaveTarget: target);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateIncludeTranslation(bool value) {
    _config = _config.copyWith(includeTranslation: value);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateIncludeRomaji(bool value) {
    _config = _config.copyWith(includeRomaji: value);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateFilterLyricMetadata(bool value) {
    _config = _config.copyWith(filterLyricMetadata: value);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateCoverMaxDimension(int? maxDimension) {
    final normalized = (maxDimension != null && maxDimension > 0)
        ? maxDimension.clamp(128, 4096)
        : null;
    if (_config.coverMaxDimension == normalized) return;
    _config = _config.copyWith(coverMaxDimension: normalized);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateCoverMaxSizeKb(int? maxSizeKb) {
    final normalized = (maxSizeKb != null && maxSizeKb > 0)
        ? maxSizeKb.clamp(32, 20480)
        : null;
    if (_config.coverMaxSizeKb == normalized) return;
    _config = _config.copyWith(coverMaxSizeKb: normalized);
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  void updateShowListCoverThumbnails(bool value) {
    if (_config.showListCoverThumbnails == value) return;
    _config = _config.copyWith(showListCoverThumbnails: value);
    configNotifier.value = _config;
    if (!value) {
      thumbnailStore.clear();
    }
    notifyListeners();
    unawaited(_persistConfig());
  }

  /// 更新自定义文件名解析规则与多艺术家 `&` 分隔开关
  void updateFilenameParsingRules({
    List<String>? templates,
    bool? splitArtistByAmpersand,
  }) {
    final normalizedTemplates = templates == null
        ? _config.filenameTemplates
        : List<String>.unmodifiable(
            templates.where((t) => t.trim().isNotEmpty).toSet(),
          );
    final nextAmpersand =
        splitArtistByAmpersand ?? _config.splitArtistByAmpersand;
    _config = _config.copyWith(
      filenameTemplates: normalizedTemplates,
      splitArtistByAmpersand: nextAmpersand,
    );
    configNotifier.value = _config;
    notifyListeners();
    unawaited(_persistConfig());
  }

  /// 按当前设置的封面最大分辨率与体积上限处理图片字节
  Future<({Uint8List bytes, String mime, int width, int height})>
  processCoverWithConfig(Uint8List bytes, String? fallbackMime) async {
    final fallback = fallbackMime ?? 'image/jpeg';
    if (!_config.hasCoverConstraints || bytes.isEmpty) {
      return (bytes: bytes, mime: fallback, width: 0, height: 0);
    }
    try {
      return await tagRepository.processCoverBytes(
        bytes,
        maxDimension: _config.coverMaxDimension,
        maxSizeBytes: _config.coverMaxSizeBytes,
      );
    } catch (_) {
      return (bytes: bytes, mime: fallback, width: 0, height: 0);
    }
  }

  /// 本地选图/拖入图片时先按设置缩放压缩，再写入曲目封面草稿
  Future<void> applyLocalCoverDraft(
    int index,
    Uint8List rawBytes,
    String rawMime,
  ) async {
    if (index < 0 || index >= _tracks.length) return;
    final beforeBytes = rawBytes.length;
    final processed = await processCoverWithConfig(rawBytes, rawMime);
    if (index >= _tracks.length) return;
    updateTrackCoverDraft(index, processed.bytes, processed.mime);
    if (processed.bytes.length < beforeBytes) {
      final beforeKb = (beforeBytes / 1024).toStringAsFixed(0);
      final afterKb = (processed.bytes.length / 1024).toStringAsFixed(0);
      final dimTip = processed.width > 0 && processed.height > 0
          ? ' (${processed.width}×${processed.height})'
          : '';
      final msg = '已按设置压缩封面：$beforeKb KB → $afterKb KB$dimTip';
      _emitStatus(msg);
      _emitToast(msg);
    }
  }

  /// 一键按当前封面设置压缩指定曲目的现有封面并写入草稿
  Future<void> compressTrackCover(int index) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final filePath = track.filePath;
    if (isTrackBusy(filePath)) return;

    if (!_config.hasCoverConstraints) {
      _emitToast('当前封面分辨率与文件大小均设为 "不限制"，请先在右上角 "设置" 中指定上限');
      return;
    }

    _markPathBusy(filePath, true);
    try {
      Uint8List? sourceBytes = track.coverDirty
          ? track.draftCoverBytes
          : coverStore.coverOf(filePath);
      String? sourceMime = track.coverMime;
      if (sourceBytes == null || sourceBytes.isEmpty) {
        final disk = await tagRepository.readTrackCover(filePath);
        sourceBytes = disk?.bytes;
        sourceMime = disk?.mime ?? sourceMime;
      }
      if (sourceBytes == null || sourceBytes.isEmpty) {
        _emitToast('当前歌曲没有可压缩的封面图片', isError: true);
        return;
      }

      final beforeLen = sourceBytes.length;
      final processed = await processCoverWithConfig(sourceBytes, sourceMime);
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx < 0) return;

      if (identical(processed.bytes, sourceBytes) ||
          (processed.bytes.length >= beforeLen &&
              processed.mime == sourceMime)) {
        _emitToast('当前封面已符合分辨率与文件大小限制，无需压缩');
        return;
      }

      updateTrackCoverDraft(currentIdx, processed.bytes, processed.mime);
      final beforeKb = (beforeLen / 1024).toStringAsFixed(0);
      final afterKb = (processed.bytes.length / 1024).toStringAsFixed(0);
      final dimTip = processed.width > 0 && processed.height > 0
          ? ' · ${processed.width}×${processed.height}'
          : '';
      final msg = '封面已压缩：$beforeKb KB → $afterKb KB$dimTip (点击 "保存标签" 写入文件)';
      _emitStatus(msg);
      _emitToast(msg);
    } catch (e) {
      _emitToast('压缩封面失败：$e', isError: true);
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  void updateAutoCheckUpdates(bool value) {
    if (_autoCheckUpdates == value) return;
    _autoCheckUpdates = value;
    autoCheckUpdatesNotifier.value = value;
    notifyListeners();
    unawaited(_persistAutoCheckUpdates());
  }

  void clearTracks() {
    if (isBusy) return;
    for (final notifier in _trackNotifiers) {
      notifier.dispose();
    }
    _trackNotifiers.clear();
    _tracks.clear();
    coverStore.clear();
    thumbnailStore.clear();
    _loadingLyricsPaths.clear();
    _selectedIndices.clear();
    _selectedIndex = null;
    _selectionAnchor = null;
    _explicitSelectionMode = false;
    _searchQuery = '';
    _emitStatus('已清空列表');
    _emitToast('已清空歌曲列表');
    notifyListeners();
    unawaited(_persistTrackPaths());
  }

  // ---- 导入文件 / 目录 / 拖放混合路径 ----

  /// 扫描目录并读取所有受支持音频的现有标签
  Future<void> importDirectory(String directoryPath) async {
    if (isGlobalBusy) return;
    _isScanning = true;
    _emitStatus('正在扫描目录：$directoryPath');
    notifyListeners();

    try {
      final before = _tracks.length;
      final paths = await tagRepository.scanDirectory(directoryPath);
      await _loadPaths(paths);
      final added = _tracks.length - before;
      final msg =
          '扫描完成，新增 $added 首，共 ${_tracks.length} 首歌曲 ($incompleteCount 首缺失标签)';
      _emitStatus(msg);
      if (added > 0) {
        _emitToast('已导入 $added 首歌曲');
        unawaited(_persistTrackPaths());
      } else {
        _emitToast('目录中未发现新的受支持音频文件');
      }
    } catch (e) {
      _emitStatus('扫描目录失败：$e');
      _emitToast('扫描目录失败：$e', isError: true);
    } finally {
      _isScanning = false;
      _emitStatus(_statusMessage);
      notifyListeners();
    }
  }

  /// 导入指定的多个音频文件
  Future<void> importFiles(List<String> paths) async {
    if (isGlobalBusy) return;
    final supported = paths.where(tagRepository.isSupportedAudioFile).toList();
    if (supported.isEmpty) {
      _emitStatus('未检测到受支持的音频格式');
      _emitToast('未检测到受支持的音频格式', isError: true);
      notifyListeners();
      return;
    }

    _isScanning = true;
    _emitStatus('正在读取 ${supported.length} 个音频文件的标签...');
    notifyListeners();

    try {
      final before = _tracks.length;
      await _loadPaths(supported);
      final added = _tracks.length - before;
      _emitStatus('读取完成，共 ${_tracks.length} 首歌曲 ($incompleteCount 首缺失标签)');
      if (added > 0) {
        _emitToast('已导入 $added 首歌曲');
        unawaited(_persistTrackPaths());
      } else {
        _emitToast('所选音频已在列表中');
      }
    } catch (e) {
      _emitStatus('读取文件失败：$e');
      _emitToast('读取文件失败：$e', isError: true);
    } finally {
      _isScanning = false;
      _emitStatus(_statusMessage);
      notifyListeners();
    }
  }

  /// 导入拖放进来的混合路径列表（自动展开文件夹并过滤受支持音频格式）
  Future<void> importDroppedPaths(List<String> rawPaths) async {
    if (isGlobalBusy || rawPaths.isEmpty) return;
    _isScanning = true;
    _emitStatus('正在解析拖入的文件与文件夹...');
    notifyListeners();

    try {
      final collected = <String>[];
      for (final rawPath in rawPaths) {
        if (FileSystemEntity.isDirectorySync(rawPath)) {
          final scanned = await tagRepository.scanDirectory(rawPath);
          collected.addAll(scanned);
        } else if (tagRepository.isSupportedAudioFile(rawPath)) {
          collected.add(rawPath);
        }
      }

      if (collected.isEmpty) {
        _emitStatus('拖入内容中未发现受支持的音频文件');
        _emitToast('未检测到受支持的音频格式', isError: true);
        return;
      }

      final before = _tracks.length;
      await _loadPaths(collected);
      final added = _tracks.length - before;
      _emitStatus('导入完成，新增 $added 首，共 ${_tracks.length} 首歌曲');
      if (added > 0) {
        _emitToast('已导入 $added 首歌曲');
        unawaited(_persistTrackPaths());
      } else {
        _emitToast('拖入的音频均已在列表中');
      }
    } catch (e) {
      _emitStatus('拖放导入失败：$e');
      _emitToast('拖放导入失败：$e', isError: true);
    } finally {
      _isScanning = false;
      _emitStatus(_statusMessage);
      notifyListeners();
    }
  }

  Future<void> _loadPaths(List<String> paths) async {
    final existingPaths = _tracks.map((t) => t.filePath).toSet();
    final newPaths = paths.where((p) => !existingPaths.contains(p)).toList();
    final uiClock = Stopwatch()..start();
    var pendingNotify = false;
    var triggeredInitialLyrics = false;

    for (var i = 0; i < newPaths.length; i++) {
      final path = newPaths[i];
      if (existingPaths.contains(path)) continue;
      final fileName = path.split(RegExp(r'[/\\]')).last;
      _emitStatus(
        '正在读取 (${i + 1}/${newPaths.length})：$fileName',
        progress: BatchProgress(
          completed: i,
          total: newPaths.length,
          currentItem: fileName,
        ),
      );
      try {
        final track = await tagRepository.readTrack(path, needLyrics: false);
        _appendTrack(track);
        existingPaths.add(path);
      } catch (e) {
        _appendTrack(
          AudioTrack(
            filePath: path,
            fileName: fileName,
            status: TrackProcessStatus.failed,
            errorMessage: '读取标签失败：$e',
          ),
        );
      }
      if (_selectedIndex == null && _tracks.isNotEmpty) {
        _selectedIndex = 0;
        _selectionAnchor = 0;
        _selectedIndices.add(0);
        triggeredInitialLyrics = true;
      }

      // 节流刷新整页 UI，避免批量扫描数百首歌时每读 1 首就重建整棵树造成内存毛刺
      if (i == 0 || uiClock.elapsedMilliseconds >= 60) {
        notifyListeners();
        uiClock.reset();
        pendingNotify = false;
      } else {
        pendingNotify = true;
      }
    }

    if (pendingNotify) {
      notifyListeners();
    }
    if (triggeredInitialLyrics && _selectedIndex != null) {
      unawaited(ensureTrackLyricsLoaded(_selectedIndex!));
    }
  }

  // ---- 标签编辑器草稿修改、单字段还原与保存 ----

  /// 更新当前曲目在内存中的标签草稿（不递增 syncRevision，且仅更新单曲 ValueNotifier，避免整页重绘）
  void updateTrackDraft(
    int index, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    int? year,
    int? trackNumber,
    int? trackTotal,
    int? discNumber,
    int? discTotal,
    String? genre,
    String? composer,
    String? comment,
    String? lyrics,
    bool clearTitle = false,
    bool clearArtist = false,
    bool clearAlbum = false,
    bool clearAlbumArtist = false,
    bool clearYear = false,
    bool clearTrackNumber = false,
    bool clearTrackTotal = false,
    bool clearDiscNumber = false,
    bool clearDiscTotal = false,
    bool clearGenre = false,
    bool clearComposer = false,
    bool clearComment = false,
    bool clearLyrics = false,
  }) {
    if (index < 0 || index >= _tracks.length) return;
    final current = _tracks[index];
    var next = current.copyWith(
      title: clearTitle ? null : (title ?? current.title),
      artist: clearArtist ? null : (artist ?? current.artist),
      album: clearAlbum ? null : (album ?? current.album),
      albumArtist: clearAlbumArtist
          ? null
          : (albumArtist ?? current.albumArtist),
      year: clearYear ? null : (year ?? current.year),
      trackNumber: clearTrackNumber
          ? null
          : (trackNumber ?? current.trackNumber),
      trackTotal: clearTrackTotal ? null : (trackTotal ?? current.trackTotal),
      discNumber: clearDiscNumber ? null : (discNumber ?? current.discNumber),
      discTotal: clearDiscTotal ? null : (discTotal ?? current.discTotal),
      genre: clearGenre ? null : (genre ?? current.genre),
      composer: clearComposer ? null : (composer ?? current.composer),
      comment: clearComment ? null : (comment ?? current.comment),
      lyrics: clearLyrics ? null : (lyrics ?? current.lyrics),
      lyricsLoaded: (clearLyrics || lyrics != null)
          ? true
          : current.lyricsLoaded,
      hasUnsavedEdits: true,
    );
    if (next.savedSnapshot != null) {
      next = next.copyWith(hasUnsavedEdits: next.computeHasUnsavedEdits());
    }

    final shouldNotifyWorkbench =
        current.hasUnsavedEdits != next.hasUnsavedEdits ||
        current.isMetadataComplete != next.isMetadataComplete ||
        _searchQuery.isNotEmpty;

    _setTrack(index, next, notifyWorkbench: shouldNotifyWorkbench);
  }

  /// 替换或移除当前曲目封面（草稿状态，点击保存后写入文件）
  void updateTrackCoverDraft(int index, Uint8List? bytes, String? mime) {
    if (index < 0 || index >= _tracks.length) return;
    final current = _tracks[index];
    final hasNewBytes = bytes != null && bytes.isNotEmpty;
    final savedHasCover =
        current.savedSnapshot?.hasCover ?? current.hasSavedCover;
    final isCoverDirty = hasNewBytes || savedHasCover;

    var next = current.copyWith(
      draftCoverBytes: hasNewBytes ? bytes : null,
      coverMime: hasNewBytes
          ? mime
          : (isCoverDirty
                ? null
                : (current.savedSnapshot?.coverMime ?? current.coverMime)),
      coverDirty: isCoverDirty,
      hasUnsavedEdits: true,
      syncRevision: current.syncRevision + 1,
    );
    if (next.savedSnapshot != null) {
      next = next.copyWith(hasUnsavedEdits: next.computeHasUnsavedEdits());
    }
    _setTrack(index, next);
  }

  /// 将单个字段还原为磁盘快照中的原值
  void revertTrackField(int index, TrackField field) {
    if (index < 0 || index >= _tracks.length) return;
    final current = _tracks[index];
    if (isTrackBusy(current.filePath) || isGlobalBusy) return;
    final updated = current.revertField(field);
    _setTrack(index, updated);
    _emitStatus('已还原 "${field.label}" 为原始值');
  }

  /// 多选批量应用公共字段到草稿
  int applyBatchEdits(Set<int> indices, BatchTagPatch patch) {
    if (patch.isEmpty || isGlobalBusy) return 0;
    int updatedCount = 0;
    final hasBatchCover =
        patch.coverBytes != null && patch.coverBytes!.isNotEmpty;

    for (final index in indices) {
      if (index < 0 || index >= _tracks.length) continue;
      final current = _tracks[index];
      if (isTrackBusy(current.filePath)) continue;

      final savedHasCover =
          current.savedSnapshot?.hasCover ?? current.hasSavedCover;
      final nextCoverDirty = patch.applyCover
          ? (hasBatchCover || savedHasCover)
          : current.coverDirty;
      final nextDraftCoverBytes = patch.applyCover
          ? (hasBatchCover ? patch.coverBytes : null)
          : current.draftCoverBytes;
      final nextCoverMime = patch.applyCover
          ? (hasBatchCover
                ? patch.coverMime
                : (nextCoverDirty
                      ? null
                      : (current.savedSnapshot?.coverMime ??
                            current.coverMime)))
          : current.coverMime;

      var next = current.copyWith(
        artist: patch.applyArtist ? patch.artist : current.artist,
        album: patch.applyAlbum ? patch.album : current.album,
        albumArtist: patch.applyAlbumArtist
            ? patch.albumArtist
            : current.albumArtist,
        year: patch.applyYear ? patch.year : current.year,
        genre: patch.applyGenre ? patch.genre : current.genre,
        composer: patch.applyComposer ? patch.composer : current.composer,
        comment: patch.applyComment ? patch.comment : current.comment,
        draftCoverBytes: nextDraftCoverBytes,
        coverMime: nextCoverMime,
        coverDirty: nextCoverDirty,
        hasUnsavedEdits: true,
        syncRevision: current.syncRevision + 1,
      );
      if (next.savedSnapshot != null) {
        next = next.copyWith(hasUnsavedEdits: next.computeHasUnsavedEdits());
      }
      _setTrack(index, next, notifyWorkbench: false);
      updatedCount++;
    }
    if (updatedCount > 0) {
      _emitStatus('已将批量修改应用到 $updatedCount 首歌曲草稿，点击 "保存全部" 写入文件');
      _emitToast('已更新 $updatedCount 首歌曲草稿 (尚未写入文件)');
      notifyListeners();
    }
    return updatedCount;
  }

  /// 将编辑器中的全部标签修改写入音频文件（仅锁定当前曲目，不阻塞其他曲目浏览/编辑）
  Future<bool> saveTrackEdits(int index, {bool showToast = true}) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return false;
    final target = _tracks[index];
    if (isTrackBusy(target.filePath)) return false;

    final filePath = target.filePath;
    _markPathBusy(filePath, true);
    _setTrack(
      index,
      target.copyWith(status: TrackProcessStatus.writing, errorMessage: null),
    );
    _emitStatus('正在保存标签：${target.fileName}');

    try {
      await tagRepository.saveEditorTrack(
        target,
        lyricSaveTarget: _config.lyricSaveTarget,
      );
      final reloaded = await tagRepository.readTrack(
        filePath,
        needLyrics: target.lyricsLoaded,
      );
      if (target.coverDirty) {
        coverStore.invalidateCover(
          filePath,
          updatedBytes: target.draftCoverBytes,
          knownHasCover: reloaded.hasSavedCover,
        );
        thumbnailStore.invalidateCover(
          filePath,
          knownHasCover: reloaded.hasSavedCover,
        );
      }
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        final latest = _tracks[currentIdx];
        final saved = reloaded
            .copyWith(
              status: TrackProcessStatus.completed,
              matchedCandidate: latest.matchedCandidate,
              candidates: latest.candidates,
              hasUnsavedEdits: false,
              coverDirty: false,
              draftCoverBytes: null,
              syncRevision: latest.syncRevision + 1,
              errorMessage: null,
            )
            .captureSavedSnapshot();
        _setTrack(currentIdx, saved);
      }
      _emitStatus('已保存标签：${target.fileName}');
      if (showToast) {
        _emitToast('已保存：${target.title ?? target.fileName}');
      }
      return true;
    } catch (e) {
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        _setTrack(
          currentIdx,
          _tracks[currentIdx].copyWith(
            status: TrackProcessStatus.failed,
            errorMessage: '保存标签失败：$e',
          ),
        );
      }
      _emitStatus('保存标签失败：$e');
      if (showToast) {
        _emitToast('保存失败 (${target.fileName})：$e', isError: true);
      }
      return false;
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  /// 批量保存指定索引（或全部未保存曲目）
  Future<void> saveAllUnsavedTracks({Iterable<int>? targetIndices}) async {
    if (isGlobalBusy) return;
    final indices = (targetIndices ?? List.generate(_tracks.length, (i) => i))
        .where((i) => i >= 0 && i < _tracks.length)
        .where(
          (i) =>
              _tracks[i].hasUnsavedEdits && !isTrackBusy(_tracks[i].filePath),
        )
        .toList();
    if (indices.isEmpty) return;

    _isBatchSaving = true;
    _emitStatus(
      '正在批量保存 ${indices.length} 首歌曲...',
      progress: BatchProgress(completed: 0, total: indices.length),
    );
    notifyListeners();

    int successCount = 0;
    int failCount = 0;

    try {
      for (var step = 0; step < indices.length; step++) {
        final idx = indices[step];
        if (idx >= _tracks.length) continue;
        final target = _tracks[idx];
        final filePath = target.filePath;
        _markPathBusy(filePath, true);
        _setTrack(
          idx,
          target.copyWith(
            status: TrackProcessStatus.writing,
            errorMessage: null,
          ),
        );
        _emitStatus(
          '正在保存 (${step + 1}/${indices.length})：${target.fileName}',
          progress: BatchProgress(
            completed: step,
            total: indices.length,
            currentItem: target.fileName,
          ),
        );

        try {
          await tagRepository.saveEditorTrack(
            target,
            lyricSaveTarget: _config.lyricSaveTarget,
          );
          final reloaded = await tagRepository.readTrack(
            filePath,
            needLyrics: target.lyricsLoaded,
          );
          if (target.coverDirty) {
            coverStore.invalidateCover(
              filePath,
              updatedBytes: target.draftCoverBytes,
              knownHasCover: reloaded.hasSavedCover,
            );
            thumbnailStore.invalidateCover(
              filePath,
              knownHasCover: reloaded.hasSavedCover,
            );
          }
          final latest = _tracks[idx];
          _setTrack(
            idx,
            reloaded
                .copyWith(
                  status: TrackProcessStatus.completed,
                  matchedCandidate: latest.matchedCandidate,
                  candidates: latest.candidates,
                  hasUnsavedEdits: false,
                  coverDirty: false,
                  draftCoverBytes: null,
                  syncRevision: latest.syncRevision + 1,
                  errorMessage: null,
                )
                .captureSavedSnapshot(),
          );
          successCount++;
        } catch (e) {
          _setTrack(
            idx,
            _tracks[idx].copyWith(
              status: TrackProcessStatus.failed,
              errorMessage: '保存标签失败：$e',
            ),
          );
          failCount++;
        } finally {
          _markPathBusy(filePath, false);
        }
      }

      final msg = failCount == 0
          ? '批量保存完成：共写入 $successCount 首歌曲'
          : '批量保存完成：成功 $successCount 首，失败 $failCount 首';
      _emitStatus(msg);
      _emitToast(msg, isError: failCount > 0);
    } finally {
      _isBatchSaving = false;
      _emitStatus(_statusMessage);
      notifyListeners();
    }
  }

  /// 放弃未保存的编辑器修改，重新从磁盘读取标签
  Future<void> revertTrackEdits(int index) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return;
    final current = _tracks[index];
    final filePath = current.filePath;
    if (isTrackBusy(filePath)) return;

    _markPathBusy(filePath, true);
    try {
      final reloaded = await tagRepository.readTrack(
        filePath,
        needLyrics: current.lyricsLoaded,
      );
      coverStore.invalidateCover(
        filePath,
        knownHasCover: reloaded.hasSavedCover,
      );
      thumbnailStore.invalidateCover(
        filePath,
        knownHasCover: reloaded.hasSavedCover,
      );
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        _setTrack(
          currentIdx,
          reloaded
              .copyWith(syncRevision: _tracks[currentIdx].syncRevision + 1)
              .captureSavedSnapshot(),
        );
      }
      _emitStatus('已还原原始标签：${reloaded.fileName}');
      _emitToast('已还原：${reloaded.title ?? reloaded.fileName}');
    } catch (e) {
      _emitStatus('重新读取标签失败：$e');
      _emitToast('重新读取标签失败：$e', isError: true);
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  // ---- 单曲独立获取封面 / 歌词 & 先预览后保存 ----

  /// 单独从网络获取封面图并填入编辑器预览（仅锁定当前曲目）
  Future<void> fetchOnlineCoverForTrack(int index) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final filePath = track.filePath;
    if (isTrackBusy(filePath)) return;

    _markPathBusy(filePath, true);
    _setTrack(
      index,
      track.copyWith(status: TrackProcessStatus.searching, errorMessage: null),
    );
    _emitStatus('正在从网络获取封面：${track.title ?? track.fileName}');

    try {
      final res = await pipeline.fetchOnlineCoverOnly(track, config: _config);
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx < 0) return;
      final latest = _tracks[currentIdx];

      if (res.cover == null) {
        _setTrack(
          currentIdx,
          latest.copyWith(
            status: TrackProcessStatus.idle,
            candidates: res.candidates.isNotEmpty
                ? res.candidates
                : latest.candidates,
            errorMessage: '未获取到封面图片，请检查标题和艺术家或尝试搜索候选',
          ),
        );
        _emitStatus('未获取到封面图片：${latest.fileName}');
        _emitToast('未获取到封面图片：${latest.title ?? latest.fileName}', isError: true);
      } else {
        _setTrack(
          currentIdx,
          latest.copyWith(
            draftCoverBytes: res.cover!.bytes,
            coverMime: res.cover!.mimeType,
            coverDirty: true,
            hasUnsavedEdits: true,
            syncRevision: latest.syncRevision + 1,
            status: TrackProcessStatus.idle,
            matchedCandidate: res.source ?? latest.matchedCandidate,
            candidates: res.candidates.isNotEmpty
                ? res.candidates
                : latest.candidates,
            errorMessage: null,
          ),
        );
        final kb = (res.cover!.bytes.length / 1024).toStringAsFixed(0);
        final platform = res.source?.platform.displayName ?? '';
        _emitStatus('已获取封面预览 [$platform] ($kb KB)，点击 "保存标签" 写入文件');
        _emitToast('已获取封面预览 [$platform] ($kb KB)');
      }
    } catch (e) {
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        _setTrack(
          currentIdx,
          _tracks[currentIdx].copyWith(
            status: TrackProcessStatus.failed,
            errorMessage: '获取封面失败：$e',
          ),
        );
      }
      _emitStatus('获取封面失败：$e');
      _emitToast('获取封面失败：$e', isError: true);
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  /// 单独从网络获取歌词并填入编辑器预览（仅锁定当前曲目）
  Future<void> fetchOnlineLyricsForTrack(int index) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final filePath = track.filePath;
    if (isTrackBusy(filePath)) return;

    _markPathBusy(filePath, true);
    _setTrack(
      index,
      track.copyWith(status: TrackProcessStatus.searching, errorMessage: null),
    );
    _emitStatus(
      '正在从网络获取歌词 (${_config.lyricFormat.displayName})：${track.title ?? track.fileName}',
    );

    try {
      final res = await pipeline.fetchOnlineLyricsOnly(track, config: _config);
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx < 0) return;
      final latest = _tracks[currentIdx];

      if (res.lyrics == null || res.lyrics!.formattedLyrics.isEmpty) {
        _setTrack(
          currentIdx,
          latest.copyWith(
            status: TrackProcessStatus.idle,
            candidates: res.candidates.isNotEmpty
                ? res.candidates
                : latest.candidates,
            errorMessage: '未获取到歌词 (可能为纯音乐，或可调整标题 / 艺术家后重试)',
          ),
        );
        _emitStatus('未获取到歌词：${latest.fileName}');
        _emitToast('未获取到歌词：${latest.title ?? latest.fileName}', isError: true);
      } else {
        _setTrack(
          currentIdx,
          latest.copyWith(
            lyrics: res.lyrics!.formattedLyrics,
            hasSavedLyrics: true,
            lyricsLoaded: true,
            hasUnsavedEdits: true,
            syncRevision: latest.syncRevision + 1,
            status: TrackProcessStatus.idle,
            matchedCandidate: res.source ?? latest.matchedCandidate,
            candidates: res.candidates.isNotEmpty
                ? res.candidates
                : latest.candidates,
            errorMessage: null,
          ),
        );
        final platform = res.source?.platform.displayName ?? '';
        _emitStatus(
          '已获取歌词预览 [$platform · ${_config.lyricFormat.displayName}]，确认后点击 "保存标签" 写入文件',
        );
        _emitToast('已获取歌词预览 [$platform]');
      }
    } catch (e) {
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        _setTrack(
          currentIdx,
          _tracks[currentIdx].copyWith(
            status: TrackProcessStatus.failed,
            errorMessage: '获取歌词失败：$e',
          ),
        );
      }
      _emitStatus('获取歌词失败：$e');
      _emitToast('获取歌词失败：$e', isError: true);
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  /// 单曲三平台并行匹配（仅锁定当前曲目）
  Future<void> searchSingleTrack(
    int index, {
    bool fillDraftOnHighConfidence = true,
  }) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final filePath = track.filePath;
    if (isTrackBusy(filePath)) return;

    _markPathBusy(filePath, true);
    _setTrack(
      index,
      track.copyWith(status: TrackProcessStatus.searching, errorMessage: null),
    );
    _emitStatus('正在搜索三平台：${track.title ?? track.fileName}');

    try {
      final result = await pipeline.searchAllPlatforms(track, config: _config);
      final ranked = result.candidates.take(15).toList();
      final best = result.best;
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx < 0) return;
      final latest = _tracks[currentIdx];

      if (best == null) {
        _setTrack(
          currentIdx,
          latest.copyWith(
            status: TrackProcessStatus.noMatch,
            matchedCandidate: null,
            candidates: const [],
            errorMessage: '未找到匹配结果，可在右侧填写标题和艺术家后重试',
          ),
        );
        _emitStatus('未找到匹配结果：${latest.fileName}');
        _emitToast('未找到匹配结果：${latest.title ?? latest.fileName}', isError: true);
      } else if (fillDraftOnHighConfidence &&
          best.confidence >= _config.highConfidenceThreshold) {
        _emitStatus(
          '已匹配 [${best.platform.displayName}] ${best.title} (${(best.confidence * 100).round()}%)，正在获取封面与歌词预览...',
        );

        final patch = await pipeline.buildPatchForCandidate(
          latest,
          best,
          fallbackCandidates: ranked,
          config: _config,
        );
        final afterIdx = _indexOfPath(filePath);
        if (afterIdx < 0) return;
        _setTrack(
          afterIdx,
          pipeline.applyPatchToDraft(
            _tracks[afterIdx],
            best,
            patch,
            candidates: ranked,
          ),
        );
        final coverTip = patch.coverBytes != null ? '含封面' : '无新封面';
        final lyricTip = (patch.lyrics != null && patch.lyrics!.isNotEmpty)
            ? '含歌词'
            : '无新歌词';
        _emitStatus('已填入预览 ($coverTip / $lyricTip，尚未写入文件)，确认后点击 "保存标签"');
        _emitToast(
          '已填入预览 [${best.platform.displayName}] ($coverTip / $lyricTip)',
        );
      } else {
        _setTrack(
          currentIdx,
          latest.copyWith(
            status: TrackProcessStatus.needsReview,
            matchedCandidate: null,
            candidates: ranked,
            errorMessage: null,
          ),
        );
        _emitStatus(
          '找到 ${ranked.length} 个候选 (最高置信度 ${(best.confidence * 100).round()}%)，点击 "填入预览" 查看详情',
        );
      }
    } catch (e) {
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        _setTrack(
          currentIdx,
          _tracks[currentIdx].copyWith(
            status: TrackProcessStatus.failed,
            errorMessage: '匹配失败：$e',
          ),
        );
      }
      _emitStatus('匹配失败：$e');
      _emitToast('匹配失败：$e', isError: true);
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  /// 人工挑选某条候选：拉取 800×800 封面与歌词并「填入编辑器预览」（仅锁定当前曲目）
  Future<void> previewCandidateInEditor(
    int index,
    MetadataCandidate candidate, {
    bool overwriteExisting = true,
  }) async {
    if (isGlobalBusy || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final filePath = track.filePath;
    if (isTrackBusy(filePath)) return;

    _markPathBusy(filePath, true);
    _setTrack(
      index,
      track.copyWith(
        status: TrackProcessStatus.searching,
        errorMessage: null,
      ),
    );
    _emitStatus(
      '正在获取 [${candidate.platform.displayName}] 封面与歌词预览：${candidate.title}',
    );

    try {
      final effectiveConfig = _config.copyWith(
        overwriteExisting: overwriteExisting,
      );
      final patch = await pipeline.buildPatchForCandidate(
        track,
        candidate,
        fallbackCandidates: track.candidates,
        config: effectiveConfig,
      );
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx < 0) return;
      _setTrack(
        currentIdx,
        pipeline.applyPatchToDraft(
          _tracks[currentIdx],
          candidate,
          patch,
          candidates: _tracks[currentIdx].candidates,
        ),
      );
      final coverTip = patch.coverBytes != null ? '已获取封面' : '未获取到封面';
      final lyricTip = (patch.lyrics != null && patch.lyrics!.isNotEmpty)
          ? '已获取歌词'
          : '未获取到歌词';
      _emitStatus(
        '已填入 [${candidate.platform.displayName}] ${candidate.title} 预览 ($coverTip / $lyricTip)，确认后点击 "保存标签"',
      );
      _emitToast('已填入预览：${candidate.title} ($coverTip / $lyricTip)');
    } catch (e) {
      final currentIdx = _indexOfPath(filePath);
      if (currentIdx >= 0) {
        _setTrack(
          currentIdx,
          _tracks[currentIdx].copyWith(
            status: TrackProcessStatus.failed,
            errorMessage: '获取候选预览失败：$e',
          ),
        );
      }
      _emitStatus('获取候选预览失败：$e');
      _emitToast('获取候选预览失败：$e', isError: true);
    } finally {
      _markPathBusy(filePath, false);
      notifyListeners();
    }
  }

  /// 请求中止正在进行的批量自动补全
  void cancelAutoComplete() {
    if (!_isAutoTagging || _cancelRequested) return;
    _cancelRequested = true;
    _emitStatus('正在停止自动补全 (等待当前歌曲完成)...', progress: _batchProgress);
    notifyListeners();
  }

  /// 批量一键自动补全全部待处理曲目（支持进度条与随时取消）
  Future<void> runAutoCompleteAll() async {
    if (isBusy || _tracks.isEmpty) return;

    _isAutoTagging = true;
    _cancelRequested = false;
    final total = _tracks.length;
    _emitStatus(
      '正在检索三平台并执行自动补全...',
      progress: BatchProgress(completed: 0, total: total),
    );
    notifyListeners();

    int writtenCount = 0;
    int reviewCount = 0;
    int noMatchCount = 0;
    int skippedCount = 0;
    int processedCount = 0;

    try {
      for (var i = 0; i < _tracks.length; i++) {
        if (_cancelRequested) break;

        final track = _tracks[i];
        final missingSidecarLrc =
            _config.lyricSaveTarget.writeLrcFile &&
            !tagRepository.hasExternalLrcFile(track.filePath);
        if (!_config.overwriteExisting &&
            track.isMetadataComplete &&
            !missingSidecarLrc &&
            !track.hasUnsavedEdits) {
          skippedCount++;
          processedCount++;
          _emitStatus(
            '($processedCount/$total) 已跳过完整歌曲：${track.title ?? track.fileName}',
            progress: BatchProgress(
              completed: processedCount,
              total: total,
              currentItem: track.title ?? track.fileName,
            ),
          );
          continue;
        }

        final filePath = track.filePath;
        _markPathBusy(filePath, true);
        _setTrack(
          i,
          track.copyWith(
            status: TrackProcessStatus.searching,
            errorMessage: null,
          ),
        );
        _emitStatus(
          '(${i + 1}/$total) 正在检索：${track.title ?? track.fileName}',
          progress: BatchProgress(
            completed: processedCount,
            total: total,
            currentItem: track.title ?? track.fileName,
          ),
        );

        try {
          final result = await pipeline.searchAllPlatforms(
            track,
            config: _config,
          );
          if (_cancelRequested) {
            _setTrack(i, _tracks[i].copyWith(status: TrackProcessStatus.idle));
            break;
          }

          final rawRanked = result.candidates.take(15).toList();
          final adjusted = await pipeline.adjustCandidatesForBatchWordLyrics(
            rawRanked,
            config: _config,
          );
          final ranked = adjusted.candidates;
          final best = ranked.isEmpty ? null : ranked.first;

          if (best == null) {
            _setTrack(
              i,
              _tracks[i].copyWith(
                status: TrackProcessStatus.noMatch,
                matchedCandidate: null,
                candidates: const [],
                errorMessage: '未找到匹配结果',
              ),
            );
            noMatchCount++;
          } else if (best.confidence >= _config.highConfidenceThreshold) {
            _setTrack(
              i,
              _tracks[i].copyWith(
                status: TrackProcessStatus.writing,
                candidates: ranked,
              ),
            );

            final written = await _writeCandidateForTrack(
              _tracks[i],
              best,
              ranked,
              lyricCache: adjusted.lyricCache,
            );
            _setTrack(i, written.captureSavedSnapshot());
            writtenCount++;
          } else {
            _setTrack(
              i,
              _tracks[i].copyWith(
                status: TrackProcessStatus.needsReview,
                matchedCandidate: null,
                candidates: ranked,
                errorMessage: null,
              ),
            );
            reviewCount++;
          }
        } catch (e) {
          _setTrack(
            i,
            _tracks[i].copyWith(
              status: TrackProcessStatus.failed,
              errorMessage: '补全失败：$e',
            ),
          );
        } finally {
          _markPathBusy(filePath, false);
        }

        processedCount++;
        _emitStatus(
          '($processedCount/$total) 已处理：${track.title ?? track.fileName}',
          progress: BatchProgress(
            completed: processedCount,
            total: total,
            currentItem: track.title ?? track.fileName,
          ),
        );
      }

      final prefix = _cancelRequested ? '自动补全已停止' : '自动补全完成';
      final summary =
          '$prefix：写入 $writtenCount 首 · 待挑选 $reviewCount 首 · 未匹配 $noMatchCount 首 · 跳过 $skippedCount 首';
      _emitStatus(summary);
      _emitToast(summary);
    } finally {
      _isAutoTagging = false;
      _cancelRequested = false;
      _emitStatus(_statusMessage);
      notifyListeners();
    }
  }

  Future<AudioTrack> _writeCandidateForTrack(
    AudioTrack track,
    MetadataCandidate selected,
    List<MetadataCandidate> fallbacks, {
    AutoTagConfig? overrideConfig,
    Map<String, LyricFetchResult?> lyricCache = const {},
  }) async {
    final cfg = overrideConfig ?? _config;

    if (track.hasUnsavedEdits) {
      await tagRepository.saveEditorTrack(
        track,
        lyricSaveTarget: cfg.lyricSaveTarget,
      );
    }

    final patch = await pipeline.buildPatchForCandidate(
      track,
      selected,
      fallbackCandidates: fallbacks,
      config: cfg,
      lyricCache: lyricCache,
    );

    final written = await pipeline.applyPatchAndReload(
      track,
      selected,
      patch,
      lyricSaveTarget: cfg.lyricSaveTarget,
    );
    if (track.coverDirty ||
        (patch.coverBytes != null && patch.coverBytes!.isNotEmpty)) {
      coverStore.invalidateCover(
        track.filePath,
        updatedBytes: patch.coverBytes ?? track.draftCoverBytes,
        knownHasCover: written.hasSavedCover,
      );
      thumbnailStore.invalidateCover(
        track.filePath,
        knownHasCover: written.hasSavedCover,
      );
    }
    return written;
  }
}
