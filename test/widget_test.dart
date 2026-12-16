import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tag_flow/controllers/theme_controller.dart';
import 'package:tag_flow/controllers/workbench_controller.dart';
import 'package:tag_flow/lyrics/lyric_serializer.dart';
import 'package:tag_flow/lyrics/parser/parsed_models.dart';
import 'package:tag_flow/models/audio_track.dart';
import 'package:tag_flow/models/metadata_candidate.dart';
import 'package:tag_flow/models/metadata_patch.dart';
import 'package:tag_flow/services/auto_tag_pipeline.dart';
import 'package:tag_flow/services/filename_parser.dart';
import 'package:tag_flow/services/license_service.dart';
import 'package:tag_flow/services/metadata_matcher.dart';
import 'package:tag_flow/services/preferences_service.dart';
import 'package:tag_flow/services/providers/music_metadata_provider.dart';
import 'package:tag_flow/services/tag_repository.dart';
import 'package:tag_flow/services/track_search_service.dart';
import 'package:tag_flow/ui/tag_editor_panel.dart';
import 'package:tag_flow/ui/tag_flow_app.dart';
import 'package:tag_flow/ui/widgets/candidate_picker.dart';
import 'package:tag_flow/ui/widgets/track_list_pane.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Workbench renders empty state, default LRC format, and zh_CN locale',
    (WidgetTester tester) async {
      await tester.pumpWidget(const TagFlowApp());
      await tester.pumpAndSettle();

      expect(find.text('Tag Flow'), findsOneWidget);
      expect(find.text('开始整理歌曲标签'), findsOneWidget);
      expect(find.textContaining('标准行级 LRC'), findsOneWidget);

      final ctx = tester.element(find.text('Tag Flow'));
      expect(Localizations.localeOf(ctx), const Locale('zh', 'CN'));
      expect(MaterialLocalizations.of(ctx).cancelButtonLabel, '取消');
      expect(MaterialLocalizations.of(ctx).copyButtonLabel, '复制');
    },
  );

  test('FilenameParser requires BOTH title and artist, else falls back', () {
    const bothPresent = AudioTrack(
      filePath: r'E:\Music\01 - OtherName.flac',
      fileName: '01 - OtherName.flac',
      title: '晴天',
      artist: '周杰伦',
    );
    final q1 = FilenameParser.buildQuery(bothPresent);
    expect(q1.origin, SearchQueryOrigin.embeddedTags);
    expect(q1.title, '晴天');
    expect(q1.artists, ['周杰伦']);

    // 有标题但缺艺术家 -> 直接回退文件名
    const missingArtist = AudioTrack(
      filePath: r'E:\Music\02. 周杰伦 - 七里香.mp3',
      fileName: '02. 周杰伦 - 七里香.mp3',
      title: '七里香',
    );
    final q2 = FilenameParser.buildQuery(missingArtist);
    expect(q2.origin, SearchQueryOrigin.filenameFallback);
    expect(q2.rawKeyword, '周杰伦 七里香');
    expect(q2.filenameSplitParts, ('周杰伦', '七里香'));

    // 有艺术家但缺标题 -> 直接回退文件名
    const missingTitle = AudioTrack(
      filePath: r'E:\Music\七里香 - 周杰伦.flac',
      fileName: '七里香 - 周杰伦.flac',
      artist: '周杰伦',
    );
    final q3 = FilenameParser.buildQuery(missingTitle);
    expect(q3.origin, SearchQueryOrigin.filenameFallback);
    expect(q3.filenameSplitParts, ('七里香', '周杰伦'));
  });

  test('MetadataCandidate joins multiple artists with semicolon', () {
    const cand = MetadataCandidate(
      platform: MusicPlatform.netease,
      platformTrackId: '1',
      title: '珊瑚海',
      artists: ['周杰伦', '梁心颐'],
    );
    expect(cand.artistText, '周杰伦;梁心颐');
  });

  test('MetadataMatcher supports bidirectional filename matching', () {
    const track = AudioTrack(
      filePath: r'E:\Music\晴天 - 周杰伦.flac',
      fileName: '晴天 - 周杰伦.flac',
      durationMs: 269000,
    );
    final query = FilenameParser.buildQuery(track);
    final ranked = MetadataMatcher.rank(query, const [
      MetadataCandidate(
        platform: MusicPlatform.qqMusic,
        platformTrackId: '100',
        title: '晴天',
        artists: ['周杰伦'],
        durationMs: 269000,
      ),
      MetadataCandidate(
        platform: MusicPlatform.kugou,
        platformTrackId: '200',
        title: '晴天 (Live)',
        artists: ['某翻唱'],
        durationMs: 240000,
      ),
    ]);
    expect(ranked.isNotEmpty, isTrue);
    expect(ranked.first.platformTrackId, '100');
    expect(
      ranked.first.confidence,
      greaterThanOrEqualTo(MetadataMatcher.highConfidenceThreshold),
    );
  });

  test('LyricSerializer outputs standard LRC, enhanced LRC, and awlrc', () {
    const parsed = ParsedLyrics(
      lines: [
        ParsedLine(
          startMs: 10124,
          endMs: 11269,
          words: [
            ParsedWord(startMs: 10124, endMs: 10372, text: '故'),
            ParsedWord(startMs: 10372, endMs: 10685, text: '事'),
            ParsedWord(startMs: 10685, endMs: 11269, text: '的'),
          ],
        ),
      ],
      translationLines: [
        ParsedLine(
          startMs: 10124,
          endMs: 11269,
          words: [
            ParsedWord(startMs: 10124, endMs: 11269, text: 'Of the story'),
          ],
        ),
      ],
    );

    final std = LyricSerializer.serialize(
      parsed,
      format: EmbeddedLyricFormat.standardLrc,
    );
    expect(std, '[00:10.124]故事的\n[00:10.124]Of the story');

    final enhanced = LyricSerializer.serialize(
      parsed,
      format: EmbeddedLyricFormat.enhancedLrc,
    );
    expect(
      enhanced,
      '[00:10.124]<00:10.124>故<00:10.372>事<00:10.685>的<00:11.269>\n'
      '[00:10.124]Of the story',
    );

    final awlrc = LyricSerializer.serialize(
      parsed,
      format: EmbeddedLyricFormat.awlrc,
    );
    final lines = awlrc.split('\n');
    // awlrc 正文仍包含标准行级 LRC，确保普通播放器兼容
    expect(lines[0], '[00:10.124]故事的');
    expect(lines[1], '[00:10.124]Of the story');
    expect(lines.last.startsWith('[awlrc:awlrc:'), isTrue);

    // 验证 awlrc payload 可按 myune_music_media 规则解出 LX 逐字格式
    final inner = lines.last.substring('[awlrc:'.length, lines.last.length - 1);
    final awlrcPart = inner
        .split(',')
        .firstWhere((part) => part.startsWith('awlrc:'))
        .substring('awlrc:'.length);
    final decodedLx = utf8.decode(base64Decode(awlrcPart));
    expect(decodedLx, '[00:10.124]<0,248>故<248,313>事<561,584>的');
  });

  test(
    'applyPatchToDraft fills lyrics and bumps syncRevision without saving',
    () {
      final pipeline = AutoTagPipeline(
        tagRepository: TagRepository(),
        providers: const [],
      );
      const track = AudioTrack(
        filePath: r'E:\Music\晴天.mp3',
        fileName: '晴天.mp3',
        title: '晴天',
        artist: '周杰伦',
        syncRevision: 0,
      );
      const candidate = MetadataCandidate(
        platform: MusicPlatform.qqMusic,
        platformTrackId: '97773',
        title: '晴天',
        artists: ['周杰伦'],
        album: '叶惠美',
        year: 2003,
        confidence: 0.95,
      );
      const patch = MetadataPatch(
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        year: 2003,
        lyrics: '[00:00.000]故事的小黄花',
        sourcePlatform: MusicPlatform.qqMusic,
        confidence: 0.95,
      );

      final updated = pipeline.applyPatchToDraft(track, candidate, patch);
      expect(updated.hasUnsavedEdits, isTrue);
      expect(updated.syncRevision, 1);
      expect(updated.album, '叶惠美');
      expect(updated.year, 2003);
      expect(updated.lyrics, '[00:00.000]故事的小黄花');
    },
  );

  test('Jay Chou query heavily penalizes Netease and prefers QQ/Kugou', () {
    const track = AudioTrack(
      filePath: r'E:\国语 - 副本\晴天 - 周杰伦.mp3',
      fileName: '晴天 - 周杰伦.mp3',
      durationMs: 269000,
    );
    final query = FilenameParser.buildQuery(track);
    expect(MetadataMatcher.isJayChouQuery(query), isTrue);

    final neteaseScore = MetadataMatcher.score(
      query,
      const MetadataCandidate(
        platform: MusicPlatform.netease,
        platformTrackId: '1',
        title: '晴天 (原唱 周杰伦)',
        artists: ['RyaVocal'],
        durationMs: 269000,
      ),
    );
    final neteaseExactScore = MetadataMatcher.score(
      query,
      const MetadataCandidate(
        platform: MusicPlatform.netease,
        platformTrackId: '2',
        title: '晴天',
        artists: ['周杰伦'],
        durationMs: 269000,
      ),
    );
    final qqScore = MetadataMatcher.score(
      query,
      const MetadataCandidate(
        platform: MusicPlatform.qqMusic,
        platformTrackId: '97773',
        title: '晴天',
        artists: ['周杰伦'],
        durationMs: 269000,
      ),
    );

    expect(neteaseScore, lessThan(0.30));
    expect(neteaseExactScore, lessThan(0.40));
    expect(qqScore, greaterThanOrEqualTo(0.95));
  });

  test(
    'MetadataMatcher matches multi-artist aliases like Lara梁心颐 and G.E.M. 邓紫棋',
    () {
      const coralSea = AudioTrack(
        filePath: r'E:\国语 - 副本\珊瑚海 - 周杰伦、Lara梁心颐.mp3',
        fileName: '珊瑚海 - 周杰伦、Lara梁心颐.mp3',
      );
      final q1 = FilenameParser.buildQuery(coralSea);
      final s1 = MetadataMatcher.score(
        q1,
        const MetadataCandidate(
          platform: MusicPlatform.qqMusic,
          platformTrackId: '1',
          title: '珊瑚海',
          artists: ['周杰伦', '梁心颐'],
        ),
      );
      expect(s1, greaterThanOrEqualTo(0.85));

      const gem = AudioTrack(
        filePath: r'E:\国语 - 副本\再见 - G.E.M. 邓紫棋.mp3',
        fileName: '再见 - G.E.M. 邓紫棋.mp3',
      );
      final q2 = FilenameParser.buildQuery(gem);
      final s2 = MetadataMatcher.score(
        q2,
        const MetadataCandidate(
          platform: MusicPlatform.qqMusic,
          platformTrackId: '2',
          title: '再见',
          artists: ['G.E.M.邓紫棋'],
        ),
      );
      expect(s2, greaterThanOrEqualTo(0.90));
    },
  );

  test('LyricSerializer filters heading metadata lines when enabled', () {
    const parsed = ParsedLyrics(
      lines: [
        ParsedLine(
          startMs: 0,
          endMs: 1000,
          words: [ParsedWord(startMs: 0, endMs: 1000, text: '晴天 - 周杰伦')],
        ),
        ParsedLine(
          startMs: 1000,
          endMs: 2000,
          words: [ParsedWord(startMs: 1000, endMs: 2000, text: '词：周杰伦')],
        ),
        ParsedLine(
          startMs: 2000,
          endMs: 3000,
          words: [ParsedWord(startMs: 2000, endMs: 3000, text: '曲：周杰伦')],
        ),
        ParsedLine(
          startMs: 28000,
          endMs: 31000,
          words: [ParsedWord(startMs: 28000, endMs: 31000, text: '故事的小黄花')],
        ),
      ],
    );

    final kept = LyricSerializer.serialize(parsed, filterMetadataLines: false);
    expect(kept.contains('词：周杰伦'), isTrue);

    final filtered = LyricSerializer.serialize(
      parsed,
      filterMetadataLines: true,
    );
    expect(filtered, '[00:28.000]故事的小黄花');
  });

  test(
    'Batch non-standard LRC only penalizes Netease when lacking word lyrics',
    () async {
      const neteaseWithYrc = _StubProvider(
        platform: MusicPlatform.netease,
        lyricsById: {
          'has_yrc': LyricFetchResult(
            formattedLyrics: '[00:01.000]<00:01.000>测<00:01.500>试<00:02.000>',
            hasWordTimestamps: true,
          ),
          'lrc_only': LyricFetchResult(
            formattedLyrics: '[00:01.000]测试',
            hasWordTimestamps: false,
          ),
        },
      );
      final pipeline = AutoTagPipeline(
        tagRepository: TagRepository(),
        providers: [neteaseWithYrc],
      );

      const neteaseNoYrc = MetadataCandidate(
        platform: MusicPlatform.netease,
        platformTrackId: 'lrc_only',
        title: '江南',
        artists: ['林俊杰'],
        confidence: 1.0,
      );
      const qqCand = MetadataCandidate(
        platform: MusicPlatform.qqMusic,
        platformTrackId: 'qq_1',
        title: '江南',
        artists: ['林俊杰'],
        confidence: 0.96,
      );

      // 1. 标准 LRC 模式：不检测也不降权，网易云保持首位
      final stdRes = await pipeline.adjustCandidatesForBatchWordLyrics(
        const [neteaseNoYrc, qqCand],
        config: const AutoTagConfig(
          lyricFormat: EmbeddedLyricFormat.standardLrc,
        ),
      );
      expect(stdRes.candidates.first.platform, MusicPlatform.netease);
      expect(stdRes.candidates.first.confidence, 1.0);
      expect(stdRes.lyricCache, isEmpty);

      // 2. 逐字格式（awlrc）且网易云无逐字：降权至 0.90，QQ 音乐 0.96 胜出
      final noYrcRes = await pipeline.adjustCandidatesForBatchWordLyrics(const [
        neteaseNoYrc,
        qqCand,
      ], config: const AutoTagConfig(lyricFormat: EmbeddedLyricFormat.awlrc));
      expect(noYrcRes.candidates.first.platform, MusicPlatform.qqMusic);
      final penalizedNetease = noYrcRes.candidates.firstWhere(
        (c) => c.platform == MusicPlatform.netease,
      );
      expect(penalizedNetease.confidence, closeTo(0.90, 0.001));

      // 3. 逐字格式（enhancedLrc）且网易云有逐字：不降权，网易云继续保持首位
      const neteaseHasYrc = MetadataCandidate(
        platform: MusicPlatform.netease,
        platformTrackId: 'has_yrc',
        title: '失眠',
        artists: ['Suki刘舒妤'],
        confidence: 1.0,
      );
      final hasYrcRes = await pipeline.adjustCandidatesForBatchWordLyrics(
        const [neteaseHasYrc, qqCand],
        config: const AutoTagConfig(
          lyricFormat: EmbeddedLyricFormat.enhancedLrc,
        ),
      );
      expect(hasYrcRes.candidates.first.platform, MusicPlatform.netease);
      expect(hasYrcRes.candidates.first.confidence, 1.0);
      expect(
        hasYrcRes.lyricCache['netease:has_yrc']?.hasWordTimestamps,
        isTrue,
      );
    },
  );

  test(
    'AudioTrack tracks field-level diff and reverts single field cleanly',
    () {
      final original = const AudioTrack(
        filePath: r'E:\Music\晴天.flac',
        fileName: '晴天.flac',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        year: 2003,
      ).captureSavedSnapshot();

      expect(original.isFieldModified(TrackField.title), isFalse);
      expect(original.computeHasUnsavedEdits(), isFalse);

      final edited = original.copyWith(
        title: '晴天 (Remastered)',
        year: 2024,
        hasUnsavedEdits: true,
      );
      expect(edited.isFieldModified(TrackField.title), isTrue);
      expect(edited.isFieldModified(TrackField.year), isTrue);
      expect(edited.isFieldModified(TrackField.artist), isFalse);
      expect(edited.originalFieldDisplayValue(TrackField.title), '晴天');

      // 还原标题后，年份仍处于修改状态
      final afterRevertTitle = edited.revertField(TrackField.title);
      expect(afterRevertTitle.title, '晴天');
      expect(afterRevertTitle.isFieldModified(TrackField.title), isFalse);
      expect(afterRevertTitle.isFieldModified(TrackField.year), isTrue);
      expect(afterRevertTitle.hasUnsavedEdits, isTrue);

      // 再还原年份后，未保存标记自动清除
      final afterRevertYear = afterRevertTitle.revertField(TrackField.year);
      expect(afterRevertYear.year, 2003);
      expect(afterRevertYear.hasUnsavedEdits, isFalse);
    },
  );

  test('WorkbenchController supports search, multi-select batch edit, saveAll, and per-track busy isolation', () async {
    final gate = Completer<void>();
    final repo = _FakeTagRepository(
      {
        r'E:\Music\a.flac': const AudioTrack(
          filePath: r'E:\Music\a.flac',
          fileName: 'a.flac',
          title: '晴天',
          artist: '周杰伦',
          album: '叶惠美',
        ),
        r'E:\Music\b.flac': const AudioTrack(
          filePath: r'E:\Music\b.flac',
          fileName: 'b.flac',
          title: '七里香',
          artist: '周杰伦',
          album: '七里香',
        ),
      },
      saveGateForPath: {r'E:\Music\a.flac': gate},
    );

    final controller = WorkbenchController(
      tagRepository: repo,
      pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
    );
    addTearDown(controller.dispose);

    await controller.importFiles([r'E:\Music\a.flac', r'E:\Music\b.flac']);
    expect(controller.tracks.length, 2);

    // 搜索过滤
    controller.setSearchQuery('七里香');
    expect(controller.filteredTrackIndices, [1]);
    controller.setSearchQuery('');
    expect(controller.filteredTrackIndices, [0, 1]);

    // 多选与批量编辑
    controller.selectTrack(0);
    controller.toggleTrackSelection(1);
    expect(controller.isMultiSelectMode, isTrue);

    final affected = controller.applyBatchEdits(
      controller.selectedIndices,
      const BatchTagPatch(
        applyGenre: true,
        genre: '华语流行',
        applyYear: true,
        year: 2004,
      ),
    );
    expect(affected, 2);
    expect(controller.unsavedCount, 2);
    expect(controller.tracks[0].genre, '华语流行');
    expect(controller.tracks[1].year, 2004);

    // 按曲目忙碌隔离：保存曲目 0 时仅锁定曲目 0，曲目 1 仍未锁定
    final saveFirstFuture = controller.saveTrackEdits(0);
    await Future<void>.delayed(Duration.zero);
    expect(controller.isTrackBusy(r'E:\Music\a.flac'), isTrue);
    expect(controller.isTrackBusy(r'E:\Music\b.flac'), isFalse);

    gate.complete();
    await saveFirstFuture;
    expect(controller.isTrackBusy(r'E:\Music\a.flac'), isFalse);
    expect(controller.unsavedCount, 1);

    // 批量保存剩余未保存曲目
    await controller.saveAllUnsavedTracks();
    expect(controller.unsavedCount, 0);
    expect(repo.savedPaths, [r'E:\Music\a.flac', r'E:\Music\b.flac']);
  });

  testWidgets(
    'Settings drawer shows overwrite warning and clear dialog guards unsaved edits',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final repo = _FakeTagRepository({
        r'E:\Music\a.flac': const AudioTrack(
          filePath: r'E:\Music\a.flac',
          fileName: 'a.flac',
          title: '晴天',
          artist: '周杰伦',
        ),
        r'E:\Music\b.flac': const AudioTrack(
          filePath: r'E:\Music\b.flac',
          fileName: 'b.flac',
          title: '七里香',
          artist: '周杰伦',
        ),
      });
      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
      );
      addTearDown(controller.dispose);
      await controller.importFiles([r'E:\Music\a.flac', r'E:\Music\b.flac']);

      await tester.pumpWidget(TagFlowApp(controller: controller));
      await tester.pumpAndSettle();

      // 打开设置抽屉并开启 "覆盖已有标签"
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      expect(find.text('设置'), findsOneWidget);
      final overwriteTile = find.text('覆盖已有标签');
      await tester.dragUntilVisible(
        overwriteTile,
        find.byType(ListView).last,
        const Offset(0, -150),
      );
      await tester.pumpAndSettle();
      await tester.tap(overwriteTile);
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.textContaining('已启用 "覆盖已有标签"'),
        find.byType(ListView).last,
        const Offset(0, -150),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('已启用 "覆盖已有标签"'), findsOneWidget);

      // 关闭抽屉
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // 修改草稿后点清空列表 -> 应弹出确认框
      controller.updateTrackDraft(0, album: '叶惠美');
      await tester.pumpAndSettle();
      expect(find.text('保存全部 (1)'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete_sweep_outlined));
      await tester.pumpAndSettle();
      expect(find.text('确认清空歌曲列表'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.tracks.length, 2);

      // 切换为多选 -> 右侧展示批量编辑面板
      controller.toggleTrackSelection(1);
      await tester.pumpAndSettle();
      expect(find.text('批量编辑 · 已选 2 首歌曲'), findsOneWidget);

      // 验证悬浮 Toast（合并计数 + 错误复制按钮）
      controller.notifyError('网络超时');
      controller.notifyError('网络超时');
      await tester.pumpAndSettle();
      expect(find.text('网络超时 (×2)'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);

      // 关闭通知后清理定时器，避免测试结束时残留挂起 Timer
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  test(
    'PreferencesService persists settings and track list and restores cleanly',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PreferencesService();
      final repo = _FakeTagRepository({
        r'E:\Music\a.flac': const AudioTrack(
          filePath: r'E:\Music\a.flac',
          fileName: 'a.flac',
          title: '晴天',
          artist: '周杰伦',
        ),
        r'E:\Music\b.spx': const AudioTrack(
          filePath: r'E:\Music\b.spx',
          fileName: 'b.spx',
          title: '七里香',
          artist: '周杰伦',
        ),
      });

      final first = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
        preferencesService: prefs,
        fileExistsCheck: (p) => p != r'E:\Music\deleted.mp3',
      );
      addTearDown(first.dispose);

      first.updateLyricFormat(EmbeddedLyricFormat.awlrc);
      first.updateLyricSaveTarget(LyricSaveTarget.both);
      first.updateIncludeTranslation(false);
      first.updateIncludeRomaji(false);
      first.updateFilterLyricMetadata(true);
      first.updateOverwriteExisting(true);
      await first.importFiles([r'E:\Music\a.flac', r'E:\Music\b.spx']);
      await Future<void>.delayed(Duration.zero);

      // 模拟下一次启动，且列表里混入一个已不存在的路径
      await prefs.saveTrackPaths([
        r'E:\Music\a.flac',
        r'E:\Music\deleted.mp3',
        r'E:\Music\b.spx',
      ]);

      final restored = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
        preferencesService: prefs,
        fileExistsCheck: (p) => p != r'E:\Music\deleted.mp3',
      );
      addTearDown(restored.dispose);

      await restored.restorePersistedState();
      expect(restored.config.lyricFormat, EmbeddedLyricFormat.awlrc);
      expect(restored.config.lyricSaveTarget, LyricSaveTarget.both);
      expect(restored.config.includeTranslation, isFalse);
      expect(restored.config.includeRomaji, isFalse);
      expect(restored.config.filterLyricMetadata, isTrue);
      expect(restored.config.overwriteExisting, isTrue);
      expect(restored.tracks.map((t) => t.filePath).toList(), [
        r'E:\Music\a.flac',
        r'E:\Music\b.spx',
      ]);

      // 测试列表移除与持久化同步
      restored.removeTrack(0);
      await Future<void>.delayed(Duration.zero);
      expect(restored.tracks.length, 1);
      expect(await prefs.loadTrackPaths(), [r'E:\Music\b.spx']);
    },
  );

  test('TrackSearchService supports fuzzy subsequence and multi-token ranked search', () {
    const search = TrackSearchService();
    const tracks = [
      AudioTrack(
        filePath: r'E:\Music\01.flac',
        fileName: '01.flac',
        title: '七里香',
        artist: '周杰伦',
        album: '七里香',
      ),
      AudioTrack(
        filePath: r'E:\Music\02.flac',
        fileName: '02.flac',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
      ),
      AudioTrack(
        filePath: r'E:\Music\03.flac',
        fileName: '03.flac',
        title: '江南',
        artist: '林俊杰',
        album: '第二天堂',
      ),
    ];

    // 模糊子序列：周伦 -> 匹配 周杰伦
    final fuzzyArtist = search.filterAndRank('周伦', tracks, [0, 1, 2]);
    expect(fuzzyArtist, [0, 1]);

    // 模糊子序列：七香 -> 匹配 七里香
    final fuzzyTitle = search.filterAndRank('七香', tracks, [0, 1, 2]);
    expect(fuzzyTitle, [0]);

    // 多词组合：周杰伦 叶惠美 -> 精准命中 晴天
    final multiToken = search.filterAndRank('周杰伦 叶惠美', tracks, [0, 1, 2]);
    expect(multiToken, [1]);

    // Lofty 0.25.5 格式白名单验证
    final repo = TagRepository();
    expect(repo.isSupportedAudioFile('a.spx'), isTrue);
    expect(repo.isSupportedAudioFile('a.m4b'), isTrue);
    expect(repo.isSupportedAudioFile('a.aifc'), isTrue);
    expect(repo.isSupportedAudioFile('a.mp2'), isTrue);
    expect(repo.isSupportedAudioFile('a.dsf'), isFalse);
  });

  test(
    'LyricSaveTarget passes target to repository and writes/reads sidecar .lrc',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'tag_flow_lrc_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final audioPath = '${tempDir.path}${Platform.pathSeparator}晴天.flac';
      final lrcPath = TagRepository.lrcPathForAudio(audioPath);
      expect(lrcPath, '${tempDir.path}${Platform.pathSeparator}晴天.lrc');

      final realRepo = TagRepository();
      expect(realRepo.hasExternalLrcFile(audioPath), isFalse);
      await realRepo.writeExternalLrcFile(audioPath, '[00:00.000]故事的小黄花');
      expect(realRepo.hasExternalLrcFile(audioPath), isTrue);
      expect(
        await realRepo.readExternalLrcFile(audioPath),
        '[00:00.000]故事的小黄花',
      );

      // 验证 WorkbenchController 保存时把 lyricSaveTarget 透传给 TagRepository
      final fakeRepo = _FakeTagRepository({
        audioPath: AudioTrack(
          filePath: audioPath,
          fileName: '晴天.flac',
          title: '晴天',
          artist: '周杰伦',
        ),
      });
      final controller = WorkbenchController(
        tagRepository: fakeRepo,
        pipeline: AutoTagPipeline(tagRepository: fakeRepo, providers: const []),
      );
      addTearDown(controller.dispose);

      await controller.importFiles([audioPath]);
      controller.updateLyricSaveTarget(LyricSaveTarget.lrcFileOnly);
      controller.updateTrackDraft(0, lyrics: '[00:01.000]从出生那年就飘着');
      await controller.saveTrackEdits(0);

      expect(fakeRepo.lastSavedLyricTarget, LyricSaveTarget.lrcFileOnly);
    },
  );

  test(
    'ThemeController persists themeMode and seedColor across restarts',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = PreferencesService();

      final first = ThemeController(preferencesService: prefs);
      addTearDown(first.dispose);

      first.setThemeMode(ThemeMode.dark);
      first.setSeedColor(const Color(0xFF2E9E6B));
      await Future<void>.delayed(Duration.zero);

      final restored = ThemeController(preferencesService: prefs);
      addTearDown(restored.dispose);
      await restored.restore();

      expect(restored.themeMode, ThemeMode.dark);
      expect(restored.seedColor.toARGB32(), 0xFF2E9E6B);

      restored.setThemeMode(ThemeMode.light);
      restored.setThemeMode(ThemeMode.system);
      await Future<void>.delayed(Duration.zero);
      expect(restored.themeMode, ThemeMode.system);
    },
  );

  testWidgets(
    'Settings drawer theme mode segmented button and color picker dialog work',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final themeCtrl = ThemeController(
        preferencesService: PreferencesService(),
      );
      addTearDown(themeCtrl.dispose);

      await tester.pumpWidget(TagFlowApp(themeController: themeCtrl));
      await tester.pumpAndSettle();

      // 打开设置抽屉
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      expect(find.text('外观与个性化'), findsOneWidget);
      expect(find.text('主题模式'), findsOneWidget);

      // 切换到深色模式
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(themeCtrl.themeMode, ThemeMode.dark);

      // 打开主题配色对话框，点击预设并应用
      await tester.tap(find.text('选择颜色'));
      await tester.pumpAndSettle();
      expect(find.text('自定义主题颜色'), findsOneWidget);
      expect(find.text('效果预览'), findsOneWidget);

      await tester.tap(find.byTooltip('翠绿'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用主题'));
      await tester.pumpAndSettle();

      expect(themeCtrl.seedColor.toARGB32(), 0xFF2E9E6B);
    },
  );

  testWidgets(
    'Settings drawer opens built-in license page with custom third-party licenses',
    (WidgetTester tester) async {
      AppLicenses.register();

      final registeredPackages = <String>{};
      await for (final entry in LicenseRegistry.licenses) {
        registeredPackages.addAll(entry.packages);
      }
      expect(
        registeredPackages,
        containsAll(['lyricGeter', 'Lyricify-Lyrics-Helper']),
      );

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const TagFlowApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();

      final drawerList = find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('开源许可证'),
        300,
        scrollable: drawerList,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('开源许可证'));
      await tester.pumpAndSettle();

      expect(find.byType(LicensePage), findsOneWidget);
      expect(find.text('lyricGeter'), findsWidgets);
      expect(find.text('Lyricify-Lyrics-Helper'), findsWidgets);
    },
  );

  testWidgets(
    'Workbench shortcuts keep working after window blur, minimize/restore, and rootScope parking',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Future<void> setAppLifecycleState(AppLifecycleState state) async {
        final message = const StringCodec().encodeMessage(state.toString());
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('flutter/lifecycle', message, (_) {});
      }

      final repo = _FakeTagRepository({
        r'E:\Music\a.flac': const AudioTrack(
          filePath: r'E:\Music\a.flac',
          fileName: 'a.flac',
          title: '晴天',
          artist: '周杰伦',
        ),
        r'E:\Music\b.flac': const AudioTrack(
          filePath: r'E:\Music\b.flac',
          fileName: 'b.flac',
          title: '七里香',
          artist: '周杰伦',
        ),
      });
      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
      );
      addTearDown(controller.dispose);
      await controller.importFiles([r'E:\Music\a.flac', r'E:\Music\b.flac']);

      await tester.pumpWidget(TagFlowApp(controller: controller));
      await tester.pumpAndSettle();

      // 1. 首次进入：Alt+Down 切换下一首生效
      expect(controller.selectedIndex, 0);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(controller.selectedIndex, 1);

      // 2. 模拟切换到其他窗口（先 ViewFocus unfocused 停靠 rootScope，再 AppLifecycle inactive/hidden）
      //    然后再切回（AppLifecycle resumed），触发焦点恢复
      final viewId = tester.view.viewId;
      ServicesBinding.instance.platformDispatcher.onViewFocusChange?.call(
        ViewFocusEvent(
          viewId: viewId,
          state: ViewFocusState.unfocused,
          direction: ViewFocusDirection.undefined,
        ),
      );
      await tester.pump();
      await setAppLifecycleState(AppLifecycleState.inactive);
      await setAppLifecycleState(AppLifecycleState.hidden);
      await tester.pump();

      await setAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      // 切回后 Alt+Up 应仍可切换回第一首
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(controller.selectedIndex, 0);

      // 3. 即使 primaryFocus 被直接停靠在 rootScope 且未触发 resume，兜底快捷键也应生效
      FocusManager.instance.rootScope.requestScopeFocus();
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus,
        FocusManager.instance.rootScope,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(controller.selectedIndices, {0, 1});

      // 切回单选并修改草稿，在 rootScope 停靠状态下测试 Ctrl+S 保存
      controller.selectTrack(0);
      controller.updateTrackDraft(0, album: '叶惠美');
      await tester.pumpAndSettle();
      FocusManager.instance.rootScope.requestScopeFocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(repo.savedPaths, [r'E:\Music\a.flac']);

      // 4. 在搜索输入框内编辑文本时，Ctrl+A 不应触发曲目全选，而应保留给输入框文本全选
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '晴天');
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(controller.selectedIndices, {0});

      // 清空搜索词并打开设置抽屉后，背景快捷键不应误触发
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(controller.selectedIndices, {0});
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Low-confidence match results show 填入预览 (not 重新填入) until a candidate is actually applied',
    (WidgetTester tester) async {
      final repo = _FakeTagRepository({
        r'E:\Music\unknown.flac': const AudioTrack(
          filePath: r'E:\Music\unknown.flac',
          fileName: 'unknown.flac',
          title: '晴天',
          artist: '周杰伦',
          durationMs: 269000,
        ),
      });
      const provider = _StubProvider(
        platform: MusicPlatform.netease,
        lyricsById: {},
        searchResults: [
          MetadataCandidate(
            platform: MusicPlatform.netease,
            platformTrackId: 'low-1',
            title: '晴天',
            artists: ['周杰伦'],
            album: '叶惠美',
            durationMs: 269000,
          ),
          MetadataCandidate(
            platform: MusicPlatform.netease,
            platformTrackId: 'low-2',
            title: '晴天',
            artists: ['周杰伦'],
            album: '精选集',
            durationMs: 268000,
          ),
        ],
      );
      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: [provider]),
      );
      addTearDown(controller.dispose);
      await controller.importFiles([r'E:\Music\unknown.flac']);

      await controller.searchSingleTrack(0, fillDraftOnHighConfidence: true);

      final trackAfterSearch = controller.tracks.first;
      expect(trackAfterSearch.status, TrackProcessStatus.needsReview);
      expect(trackAfterSearch.candidates.length, 2);
      expect(trackAfterSearch.matchedCandidate, isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CandidatePicker(
              track: trackAfterSearch,
              isBusy: false,
              onSelectCandidate: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('填入预览'), findsNWidgets(2));
      expect(find.text('重新填入'), findsNothing);
      expect(find.text('当前预览'), findsNothing);

      // 手动点击第一项填入预览后，第一项才应显示「当前预览」与「重新填入」
      await controller.previewCandidateInEditor(
        0,
        trackAfterSearch.candidates.first,
      );
      final trackAfterPreview = controller.tracks.first;
      expect(trackAfterPreview.status, TrackProcessStatus.idle);
      expect(trackAfterPreview.matchedCandidate?.platformTrackId, 'low-1');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CandidatePicker(
              track: trackAfterPreview,
              isBusy: false,
              onSelectCandidate: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('重新填入'), findsOneWidget);
      expect(find.text('填入预览'), findsOneWidget);
      expect(find.text('当前预览'), findsOneWidget);

      // 批量自动补全遇到低置信度时也不应误标 matchedCandidate
      await controller.runAutoCompleteAll();
      final trackAfterBatch = controller.tracks.first;
      expect(trackAfterBatch.status, TrackProcessStatus.needsReview);
      expect(trackAfterBatch.matchedCandidate, isNull);
    },
  );

  testWidgets(
    'File drop zone covers empty state when empty, and only left TrackListPane when tracks exist',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = _FakeTagRepository({
        r'E:\Music\a.flac': const AudioTrack(
          filePath: r'E:\Music\a.flac',
          fileName: 'a.flac',
          title: '晴天',
          artist: '周杰伦',
        ),
      });
      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(TagFlowApp(controller: controller));
      await tester.pumpAndSettle();

      // 1. 空态下：拖放区域覆盖整个主内容区
      final emptyDropZoneFinder = find.byKey(
        const ValueKey('empty_file_drop_zone'),
      );
      expect(emptyDropZoneFinder, findsOneWidget);
      expect(tester.getSize(emptyDropZoneFinder).width, closeTo(1280, 1));

      final emptyDropTarget = tester.widget<DropTarget>(
        find.descendant(
          of: emptyDropZoneFinder,
          matching: find.byType(DropTarget),
        ),
      );
      emptyDropTarget.onDragEntered?.call(
        DropEventDetails(
          localPosition: const Offset(100, 100),
          globalPosition: const Offset(100, 100),
        ),
      );
      await tester.pump();
      expect(find.text('松开即可导入音频文件或文件夹'), findsOneWidget);

      // 2. 导入文件后：拖放区域仅覆盖左侧 TrackListPane，不覆盖右侧 TagEditorPanel
      await controller.importFiles([r'E:\Music\a.flac']);
      await tester.pumpAndSettle();

      expect(emptyDropZoneFinder, findsNothing);
      final listDropZoneFinder = find.byKey(
        const ValueKey('track_list_file_drop_zone'),
      );
      expect(listDropZoneFinder, findsOneWidget);

      final listDropZoneRect = tester.getRect(listDropZoneFinder);
      final trackListRect = tester.getRect(find.byType(TrackListPane));
      final editorRect = tester.getRect(find.byType(TagEditorPanel));

      expect(listDropZoneRect, equals(trackListRect));
      expect(listDropZoneRect.right, lessThanOrEqualTo(editorRect.left));

      final listDropTarget = tester.widget<DropTarget>(
        find.descendant(
          of: listDropZoneFinder,
          matching: find.byType(DropTarget),
        ),
      );
      listDropTarget.onDragEntered?.call(
        DropEventDetails(
          localPosition: const Offset(50, 50),
          globalPosition: const Offset(50, 100),
        ),
      );
      await tester.pump();

      final hintFinder = find.text('松开即可导入音频文件或文件夹');
      expect(hintFinder, findsOneWidget);
      final hintRect = tester.getRect(hintFinder);
      expect(hintRect.left, greaterThanOrEqualTo(trackListRect.left));
      expect(hintRect.right, lessThanOrEqualTo(trackListRect.right));
      expect(hintRect.top, greaterThanOrEqualTo(trackListRect.top));
      expect(hintRect.bottom, lessThanOrEqualTo(trackListRect.bottom));

      listDropTarget.onDragExited?.call(
        DropEventDetails(
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(hintFinder, findsNothing);
    },
  );
}

class _FakeTagRepository extends TagRepository {
  final Map<String, AudioTrack> store;
  final Map<String, Uint8List> covers;
  final Map<String, Completer<void>> saveGateForPath;
  final List<String> savedPaths = [];
  LyricSaveTarget? lastSavedLyricTarget;

  _FakeTagRepository(
    this.store, {
    Map<String, Uint8List>? covers,
    this.saveGateForPath = const {},
  }) : covers = covers ?? <String, Uint8List>{};

  @override
  Future<AudioTrack> readTrack(
    String filePath, {
    bool needCover = false,
    bool probeCoverMeta = true,
    bool needLyrics = true,
    bool needAudioProps = true,
  }) async {
    return store[filePath]!.captureSavedSnapshot();
  }

  @override
  Future<({Uint8List bytes, String? mime})?> readTrackCover(
    String filePath,
  ) async {
    final bytes = covers[filePath];
    if (bytes == null || bytes.isEmpty) return null;
    return (bytes: bytes, mime: store[filePath]?.coverMime ?? 'image/jpeg');
  }

  @override
  Future<void> saveEditorTrack(
    AudioTrack track, {
    LyricSaveTarget lyricSaveTarget = LyricSaveTarget.embeddedOnly,
  }) async {
    final gate = saveGateForPath[track.filePath];
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    lastSavedLyricTarget = lyricSaveTarget;
    savedPaths.add(track.filePath);
    var saved = track.copyWith(hasUnsavedEdits: false);
    if (track.coverDirty) {
      if (track.draftCoverBytes != null && track.draftCoverBytes!.isNotEmpty) {
        covers[track.filePath] = track.draftCoverBytes!;
        saved = saved.copyWith(
          hasSavedCover: true,
          savedCoverSize: track.draftCoverBytes!.length,
          draftCoverBytes: null,
          coverDirty: false,
        );
      } else {
        covers.remove(track.filePath);
        saved = saved.copyWith(
          hasSavedCover: false,
          savedCoverSize: null,
          draftCoverBytes: null,
          coverDirty: false,
        );
      }
    }
    store[track.filePath] = saved;
  }
}

class _StubProvider implements MusicMetadataProvider {
  @override
  final MusicPlatform platform;
  final Map<String, LyricFetchResult?> lyricsById;
  final List<MetadataCandidate> searchResults;

  const _StubProvider({
    required this.platform,
    required this.lyricsById,
    this.searchResults = const [],
  });

  @override
  Future<CoverImageData?> fetchCover(
    MetadataCandidate candidate, {
    int preferredSize = 800,
  }) async => null;

  @override
  Future<LyricFetchResult?> fetchLyrics(
    MetadataCandidate candidate, {
    EmbeddedLyricFormat format = EmbeddedLyricFormat.standardLrc,
    bool includeTranslation = true,
    bool includeRomaji = true,
    bool filterMetadataLines = false,
  }) async => lyricsById[candidate.platformTrackId];

  @override
  Future<List<MetadataCandidate>> searchTracks(
    MetadataSearchQuery query,
  ) async => searchResults;
}
