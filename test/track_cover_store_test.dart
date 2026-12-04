import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tag_flow/controllers/workbench_controller.dart';
import 'package:tag_flow/lyrics/lyric_serializer.dart';
import 'package:tag_flow/models/audio_track.dart';
import 'package:tag_flow/services/auto_tag_pipeline.dart';
import 'package:tag_flow/services/preferences_service.dart';
import 'package:tag_flow/services/tag_repository.dart';
import 'package:tag_flow/services/track_cover_store.dart';

Uint8List _fakeBytes(int length, int seed) =>
    Uint8List.fromList(List<int>.filled(length, seed));

void main() {
  group('TrackCoverStore', () {
    test('reference counting protects tracks visible in both list and editor', () async {
      final loadedPaths = <String>[];
      final store = TrackCoverStore(
        maxEntries: 1,
        maxBytes: 1024,
        loadCoverBytes: (path) async {
          loadedPaths.add(path);
          return _fakeBytes(256, path.hashCode & 0xFF);
        },
      );
      addTearDown(store.dispose);

      // 左侧列表 + 右侧编辑器同时挂载同一首歌
      store.retainCover(r'E:\Music\a.flac');
      store.retainCover(r'E:\Music\a.flac');
      await Future<void>.delayed(Duration.zero);

      expect(loadedPaths, [r'E:\Music\a.flac']);
      expect(store.refCountOf(r'E:\Music\a.flac'), 2);
      expect(store.peekCover(r'E:\Music\a.flac'), isNotNull);

      // 左侧列表滚出视口，释放一次计数 -> 编辑器仍在显示，不可淘汰
      store.releaseCover(r'E:\Music\a.flac');
      expect(store.refCountOf(r'E:\Music\a.flac'), 1);
      expect(store.isEvictable(r'E:\Music\a.flac'), isFalse);

      // 另一首歌加载后超过 maxEntries=1，但 a.flac 仍受保护
      store.retainCover(r'E:\Music\b.flac');
      await Future<void>.delayed(Duration.zero);
      expect(store.peekCover(r'E:\Music\a.flac'), isNotNull);
      expect(store.peekCover(r'E:\Music\b.flac'), isNotNull);

      // 编辑器切走，a.flac 计数归零 -> 微任务后立刻被淘汰
      store.releaseCover(r'E:\Music\a.flac');
      await Future<void>.delayed(Duration.zero);
      expect(store.peekCover(r'E:\Music\a.flac'), isNull);
      expect(store.peekCover(r'E:\Music\b.flac'), isNotNull);
      expect(store.totalBytes, 256);
    });

    test('evicts evictable covers in true LRU order under byte budget and fires callback', () async {
      final evicted = <Uint8List>[];
      final map = {
        r'E:\Music\1.flac': _fakeBytes(600, 1),
        r'E:\Music\2.flac': _fakeBytes(600, 2),
        r'E:\Music\3.flac': _fakeBytes(600, 3),
      };
      final store = TrackCoverStore(
        maxEntries: 10,
        maxBytes: 1200,
        loadCoverBytes: (p) async => map[p],
        onEvictBytes: evicted.add,
      );
      addTearDown(store.dispose);

      store.retainCover(r'E:\Music\1.flac');
      store.retainCover(r'E:\Music\2.flac');
      await Future<void>.delayed(Duration.zero);
      expect(store.totalBytes, 1200);

      // 刷新 1.flac 的 LRU 访问时间，使 2.flac 成为最久未访问项
      expect(store.coverOf(r'E:\Music\1.flac'), isNotNull);

      store.releaseCover(r'E:\Music\1.flac');
      store.releaseCover(r'E:\Music\2.flac');

      // 加载 3.flac 触发 1800 > 1200 -> 应淘汰 2.flac 而保留 1.flac
      store.retainCover(r'E:\Music\3.flac');
      await Future<void>.delayed(Duration.zero);

      expect(store.peekCover(r'E:\Music\2.flac'), isNull);
      expect(store.peekCover(r'E:\Music\1.flac'), isNotNull);
      expect(store.peekCover(r'E:\Music\3.flac'), isNotNull);
      expect(store.totalBytes, 1200);
      expect(evicted.length, 1);
      expect(evicted.first.first, 2);
    });

    test('cancels queued loads and avoids orphan-pinning when released in flight', () async {
      final firstGate = Completer<Uint8List?>();
      final loaded = <String>[];
      final store = TrackCoverStore(
        maxEntries: 1,
        maxBytes: 512,
        loadCoverBytes: (path) async {
          loaded.add(path);
          if (path == r'E:\Music\first.flac') {
            return firstGate.future;
          }
          return _fakeBytes(256, 9);
        },
      );
      addTearDown(store.dispose);

      // 同时入队 2 首，first 正在读盘，second 还在排队
      store.retainCover(r'E:\Music\first.flac');
      store.retainCover(r'E:\Music\second.flac');

      // 读盘完成前两首全部滑出视口
      store.releaseCover(r'E:\Music\second.flac');
      store.releaseCover(r'E:\Music\first.flac');

      // first 读盘返回后，不应被孤儿钉选，而应标记为可淘汰
      firstGate.complete(_fakeBytes(256, 1));
      await Future<void>.delayed(Duration.zero);

      // second 在出队前即被取消，从未发起读盘
      expect(loaded, [r'E:\Music\first.flac']);
      expect(store.isEvictable(r'E:\Music\first.flac'), isTrue);

      // 后续加载第三首超预算时，first 可被正常回收
      store.retainCover(r'E:\Music\third.flac');
      await Future<void>.delayed(Duration.zero);
      expect(store.peekCover(r'E:\Music\first.flac'), isNull);
      expect(store.peekCover(r'E:\Music\third.flac'), isNotNull);
    });

    test('invalidateCover discards stale in-flight reads and notifies visible listeners', () async {
      final staleGate = Completer<Uint8List?>();
      var notifyCount = 0;
      final store = TrackCoverStore(
        loadCoverBytes: (_) => staleGate.future,
      );
      addTearDown(store.dispose);

      const path = r'E:\Music\song.flac';
      store.addPathListener(path, () => notifyCount++);
      store.retainCover(path);

      final freshBytes = _fakeBytes(128, 42);
      store.invalidateCover(path, updatedBytes: freshBytes, knownHasCover: true);
      expect(store.peekCover(path), same(freshBytes));
      expect(notifyCount, 1);

      // 旧读盘返回后应因版本号过期而被丢弃
      staleGate.complete(_fakeBytes(128, 7));
      await Future<void>.delayed(Duration.zero);
      expect(store.peekCover(path), same(freshBytes));
      expect(notifyCount, 1);
    });
  });

  group('AudioTrack cover decoupling & WorkbenchController', () {
    test('tracks keep disk cover out of AudioTrack and clear draft bytes after save/revert', () async {
      final diskCover = _fakeBytes(4096, 1);
      final newCover = _fakeBytes(2048, 2);
      final repo = _CoverFakeRepository(
        tracks: {
          r'E:\Music\a.flac': const AudioTrack(
            filePath: r'E:\Music\a.flac',
            fileName: 'a.flac',
            title: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            lyrics: '[00:00.000]test',
            hasSavedCover: true,
            savedCoverSize: 4096,
            coverMime: 'image/jpeg',
          ),
        },
        covers: {r'E:\Music\a.flac': diskCover},
      );

      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
      );
      addTearDown(controller.dispose);

      await controller.importFiles([r'E:\Music\a.flac']);
      final initial = controller.tracks.first;

      // 扫描后模型不持有任何封面字节，但元数据完整性与原值提示均准确
      expect(initial.draftCoverBytes, isNull);
      expect(initial.hasCover, isTrue);
      expect(initial.isMetadataComplete, isTrue);
      expect(initial.originalFieldDisplayValue(TrackField.cover), '原有封面 (4 KB)');
      expect(controller.coverStore.cachedCount, 0);

      // 替换封面进入草稿态
      controller.updateTrackCoverDraft(0, newCover, 'image/png');
      final drafted = controller.tracks.first;
      expect(drafted.coverDirty, isTrue);
      expect(drafted.hasUnsavedEdits, isTrue);
      expect(drafted.draftCoverBytes, same(newCover));

      // 单字段还原 -> 立刻释放草稿字节并恢复磁盘封面状态
      controller.revertTrackField(0, TrackField.cover);
      final reverted = controller.tracks.first;
      expect(reverted.coverDirty, isFalse);
      expect(reverted.draftCoverBytes, isNull);
      expect(reverted.hasCover, isTrue);
      expect(reverted.hasUnsavedEdits, isFalse);

      // 再次替换并保存 -> 写盘后草稿字节清零，缓存按需刷新
      controller.coverStore.retainCover(r'E:\Music\a.flac');
      await Future<void>.delayed(Duration.zero);
      expect(controller.coverStore.peekCover(r'E:\Music\a.flac'), same(diskCover));

      controller.updateTrackCoverDraft(0, newCover, 'image/png');
      final savedOk = await controller.saveTrackEdits(0);
      expect(savedOk, isTrue);

      final afterSave = controller.tracks.first;
      expect(afterSave.coverDirty, isFalse);
      expect(afterSave.draftCoverBytes, isNull);
      expect(afterSave.hasSavedCover, isTrue);
      expect(afterSave.savedCoverSize, 2048);
      expect(controller.coverStore.peekCover(r'E:\Music\a.flac'), same(newCover));

      // 移除曲目后，封面缓存同步清理
      controller.removeTrack(0);
      expect(controller.coverStore.cachedCount, 0);
      expect(controller.coverStore.totalBytes, 0);
    });

    test('lazy-loads lyrics on select without marking dirty, and compresses cover via config', () async {
      final bigCover = _fakeBytes(4096, 5);
      final smallCover = _fakeBytes(1024, 9);
      final thumbBytes = _fakeBytes(128, 3);
      final repo = _CoverFakeRepository(
        tracks: {
          r'E:\Music\lazy.mp3': const AudioTrack(
            filePath: r'E:\Music\lazy.mp3',
            fileName: 'lazy.mp3',
            title: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            hasSavedCover: true,
            savedCoverSize: 4096,
            coverMime: 'image/png',
            hasSavedLyrics: true,
            lyricsLoaded: false,
            lyrics: null,
          ),
        },
        covers: {r'E:\Music\lazy.mp3': bigCover},
        thumbnails: {r'E:\Music\lazy.mp3': thumbBytes},
        lyricsMap: {r'E:\Music\lazy.mp3': '[00:01.000]故事的小黄花'},
        compressedResult: smallCover,
      );

      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
      );
      addTearDown(controller.dispose);

      await controller.importFiles([r'E:\Music\lazy.mp3']);
      await Future<void>.delayed(Duration.zero);

      // 自动选中首曲后会按需加载完整歌词，且不产生未保存脏标记
      final loaded = controller.tracks.first;
      expect(loaded.lyricsLoaded, isTrue);
      expect(loaded.lyrics, '[00:01.000]故事的小黄花');
      expect(loaded.hasUnsavedEdits, isFalse);

      // 列表缩略图独立加载，关闭缩略图开关时立刻释放缓存
      controller.thumbnailStore.retainCover(r'E:\Music\lazy.mp3');
      await Future<void>.delayed(Duration.zero);
      expect(controller.thumbnailStore.peekCover(r'E:\Music\lazy.mp3'), same(thumbBytes));
      controller.updateShowListCoverThumbnails(false);
      expect(controller.thumbnailStore.cachedCount, 0);

      // 一键压缩当前封面 -> 写入草稿并标记为已修改
      await controller.compressTrackCover(0);
      final compressed = controller.tracks.first;
      expect(compressed.coverDirty, isTrue);
      expect(compressed.draftCoverBytes, same(smallCover));
      expect(compressed.coverMime, 'image/jpeg');
    });

    test('PreferencesService persists custom and unlimited cover compression settings', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PreferencesService();

      // 默认配置：800px / 500 KB / 显示列表缩略图
      final initial = await prefs.loadConfig();
      expect(initial.coverMaxDimension, 800);
      expect(initial.coverMaxSizeKb, 500);
      expect(initial.showListCoverThumbnails, isTrue);

      // 自定义像素与体积 + 关闭列表缩略图
      await prefs.saveConfig(
        initial.copyWith(
          coverMaxDimension: 640,
          coverMaxSizeKb: 256,
          showListCoverThumbnails: false,
        ),
      );
      final custom = await prefs.loadConfig();
      expect(custom.coverMaxDimension, 640);
      expect(custom.coverMaxSizeKb, 256);
      expect(custom.showListCoverThumbnails, isFalse);

      // 不限制（null）持久化为 0，读取时准确还原为 null
      await prefs.saveConfig(
        custom.copyWith(coverMaxDimension: null, coverMaxSizeKb: null),
      );
      final unlimited = await prefs.loadConfig();
      expect(unlimited.coverMaxDimension, isNull);
      expect(unlimited.coverMaxSizeKb, isNull);
      expect(unlimited.hasCoverConstraints, isFalse);
    });
  });
}

class _CoverFakeRepository extends TagRepository {
  final Map<String, AudioTrack> tracks;
  final Map<String, Uint8List> covers;
  final Map<String, Uint8List> thumbnails;
  final Map<String, String> lyricsMap;
  final Uint8List? compressedResult;

  _CoverFakeRepository({
    required this.tracks,
    required this.covers,
    this.thumbnails = const {},
    this.lyricsMap = const {},
    this.compressedResult,
  });

  @override
  Future<AudioTrack> readTrack(
    String filePath, {
    bool needCover = false,
    bool probeCoverMeta = true,
    bool needLyrics = true,
    bool needAudioProps = true,
  }) async {
    return tracks[filePath]!.captureSavedSnapshot();
  }

  @override
  Future<({Uint8List bytes, String? mime})?> readTrackCover(
    String filePath,
  ) async {
    final bytes = covers[filePath];
    if (bytes == null || bytes.isEmpty) return null;
    return (bytes: bytes, mime: tracks[filePath]?.coverMime ?? 'image/jpeg');
  }

  @override
  Future<Uint8List?> readTrackCoverThumbnail(
    String filePath, {
    int maxDimension = 96,
  }) async {
    return thumbnails[filePath] ?? covers[filePath];
  }

  @override
  Future<String?> readTrackLyrics(String filePath) async {
    return lyricsMap[filePath];
  }

  @override
  Future<({Uint8List bytes, String mime, int width, int height})>
  processCoverBytes(
    Uint8List bytes, {
    int? maxDimension,
    int? maxSizeBytes,
    int? jpegQuality,
  }) async {
    final out = compressedResult ?? bytes;
    return (
      bytes: out,
      mime: 'image/jpeg',
      width: maxDimension ?? 800,
      height: maxDimension ?? 800,
    );
  }

  @override
  Future<void> saveEditorTrack(
    AudioTrack track, {
    LyricSaveTarget lyricSaveTarget = LyricSaveTarget.embeddedOnly,
  }) async {
    var updated = track.copyWith(hasUnsavedEdits: false);
    if (track.coverDirty) {
      if (track.draftCoverBytes != null && track.draftCoverBytes!.isNotEmpty) {
        covers[track.filePath] = track.draftCoverBytes!;
        updated = updated.copyWith(
          hasSavedCover: true,
          savedCoverSize: track.draftCoverBytes!.length,
          draftCoverBytes: null,
          coverDirty: false,
        );
      } else {
        covers.remove(track.filePath);
        updated = updated.copyWith(
          hasSavedCover: false,
          savedCoverSize: null,
          draftCoverBytes: null,
          coverDirty: false,
        );
      }
    }
    tracks[track.filePath] = updated;
  }
}
