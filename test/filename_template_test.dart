import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tag_flow/controllers/workbench_controller.dart';
import 'package:tag_flow/models/audio_track.dart';
import 'package:tag_flow/models/metadata_candidate.dart';
import 'package:tag_flow/services/auto_tag_pipeline.dart';
import 'package:tag_flow/services/filename_parser.dart';
import 'package:tag_flow/services/metadata_matcher.dart';
import 'package:tag_flow/services/preferences_service.dart';
import 'package:tag_flow/services/tag_repository.dart';
import 'package:tag_flow/ui/tag_flow_app.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('FilenameTemplateParser', () {
    test('parses and serializes visual template segments cleanly', () {
      final segments = FilenameTemplateParser.parseSegments(
        '[%artist%]%title%',
      );
      expect(segments, const [
        TextTemplateSegment('['),
        FieldTemplateSegment(FilenameTemplateField.artist),
        TextTemplateSegment(']'),
        FieldTemplateSegment(FilenameTemplateField.title),
      ]);
      expect(
        FilenameTemplateParser.serializeSegments(segments),
        '[%artist%]%title%',
      );
    });

    test('validates adjacent fields, duplicates, and required fields', () {
      expect(
        FilenameTemplateParser.validatePattern('%artist%%title%'),
        isNotNull,
      );
      expect(
        FilenameTemplateParser.validatePattern('%title% - %title%'),
        isNotNull,
      );
      expect(
        FilenameTemplateParser.validatePattern('%track%. %album%'),
        isNotNull,
      );
      expect(
        FilenameTemplateParser.validatePattern(
          '%ignore% - %artist% - %title% (%ignore%)',
        ),
        isNull,
      );
    });

    test('matches [艺术家1&艺术家2]歌曲标题 with ampersand toggle & trailing brackets', () {
      final splitOn = FilenameTemplateParser.tryMatchStem(
        '[%artist%]%title%',
        '[艺术家1&艺术家2]歌曲标题',
        splitArtistByAmpersand: true,
      );
      expect(splitOn, isNotNull);
      expect(splitOn!.artists, ['艺术家1', '艺术家2']);
      expect(splitOn.title, '歌曲标题');

      final splitOff = FilenameTemplateParser.tryMatchStem(
        '[%artist%]%title%',
        '[艺术家1&艺术家2]歌曲标题',
        splitArtistByAmpersand: false,
      );
      expect(splitOff, isNotNull);
      expect(splitOff!.artists, ['艺术家1&艺术家2']);
      expect(splitOff.title, '歌曲标题');

      final withTrackAndLive = FilenameTemplateParser.tryMatchStem(
        '[%artist%]%title%',
        '01. [周杰伦&费玉清]千里之外 [Live]',
        splitArtistByAmpersand: true,
      );
      expect(withTrackAndLive, isNotNull);
      expect(withTrackAndLive!.artists, ['周杰伦', '费玉清']);
      expect(withTrackAndLive.title, '千里之外 [Live]');
    });

    test('FilenameParser integrates custom template and scores with high confidence', () {
      const track = AudioTrack(
        filePath: r'E:\Music\[周杰伦&费玉清]千里之外.flac',
        fileName: '[周杰伦&费玉清]千里之外.flac',
        durationMs: 256000,
      );

      final withoutTemplate = FilenameParser.buildQuery(track);
      expect(withoutTemplate.origin, SearchQueryOrigin.filenameFallback);
      expect(withoutTemplate.isUnparsedFilenameFallback, isTrue);

      final withTemplate = FilenameParser.buildQuery(
        track,
        customTemplates: const ['[%artist%]%title%'],
        splitArtistByAmpersand: true,
      );
      expect(withTemplate.origin, SearchQueryOrigin.filenameTemplate);
      expect(withTemplate.hasStructuredFields, isTrue);
      expect(withTemplate.title, '千里之外');
      expect(withTemplate.artists, ['周杰伦', '费玉清']);
      expect(withTemplate.rawKeyword, '千里之外 周杰伦 费玉清');

      const candidate = MetadataCandidate(
        platform: MusicPlatform.qqMusic,
        platformTrackId: 'qq-1',
        title: '千里之外',
        artists: ['周杰伦', '费玉清'],
        durationMs: 256000,
      );
      final confidence = MetadataMatcher.score(withTemplate, candidate);
      expect(confidence, greaterThanOrEqualTo(0.90));
    });
  });

  test('PreferencesService persists filenameTemplates and ampersand split flag', () async {
    final prefs = PreferencesService();
    await prefs.saveConfig(
      const AutoTagConfig(
        filenameTemplates: ['[%artist%]%title%', '【%artist%】%title%'],
        splitArtistByAmpersand: false,
      ),
    );

    final loaded = await prefs.loadConfig();
    expect(loaded.filenameTemplates, ['[%artist%]%title%', '【%artist%】%title%']);
    expect(loaded.splitArtistByAmpersand, isFalse);
  });

  testWidgets(
    'TagEditorPanel shows quick dialog entry on unparsed filename and updates banner after building blocks',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final repo = _MemoryTagRepository({
        r'E:\Music\[艺术家1&艺术家2]歌曲标题.flac': const AudioTrack(
          filePath: r'E:\Music\[艺术家1&艺术家2]歌曲标题.flac',
          fileName: '[艺术家1&艺术家2]歌曲标题.flac',
        ),
        r'E:\Music\周杰伦 - 晴天.flac': const AudioTrack(
          filePath: r'E:\Music\周杰伦 - 晴天.flac',
          fileName: '周杰伦 - 晴天.flac',
        ),
      });

      final controller = WorkbenchController(
        tagRepository: repo,
        pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
      );
      addTearDown(controller.dispose);
      await controller.importFiles([
        r'E:\Music\[艺术家1&艺术家2]歌曲标题.flac',
        r'E:\Music\周杰伦 - 晴天.flac',
      ]);

      await tester.pumpWidget(TagFlowApp(controller: controller));
      await tester.pumpAndSettle();

      // 第 1 首文件名未被内置规则拆解 -> 匹配依据栏显示「自定义格式」快捷入口
      expect(find.text('自定义格式'), findsOneWidget);

      // 第 2 首命中内置 "歌手 - 歌名" 规则 -> 不显示「自定义格式」提醒按钮
      controller.selectTrack(1);
      await tester.pumpAndSettle();
      expect(find.text('自定义格式'), findsNothing);

      // 切回第 1 首并点击「自定义格式」打开可视化积木弹窗
      controller.selectTrack(0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义格式'));
      await tester.pumpAndSettle();

      expect(find.text('自定义文件名解析格式'), findsOneWidget);

      // 通过点击符号与字段积木拼装 `[` + [艺术家] + `]` + [标题]
      final dialogFinder = find.byType(AlertDialog);
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text('[')),
      );
      await tester.pump();
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text('艺术家')).first,
      );
      await tester.pump();
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text(']')),
      );
      await tester.pump();
      await tester.tap(
        find.descendant(of: dialogFinder, matching: find.text('标题')).first,
      );
      await tester.pumpAndSettle();

      // 实时预览应立即拆出艺术家与标题
      expect(find.text('艺术家：艺术家1;艺术家2'), findsOneWidget);
      expect(find.text('标题：歌曲标题'), findsOneWidget);

      // 保存规则后弹窗关闭，配置生效，且匹配依据条即时更新
      await tester.tap(find.text('保存规则'));
      await tester.pumpAndSettle();

      expect(controller.config.filenameTemplates, ['[%artist%]%title%']);
      expect(
        find.textContaining('匹配依据：自定义文件名格式 (歌曲标题 / 艺术家1;艺术家2)'),
        findsOneWidget,
      );
      expect(find.text('调整格式'), findsOneWidget);
      expect(find.text('自定义格式'), findsNothing);
    },
  );

  group('Advanced custom regex templates', () {
    test('validates syntax and required named groups and matches stems', () {
      // 无效语法
      expect(
        FilenameTemplateParser.validateRegexSource(r'^[(?<artist>.+)$'),
        contains('语法错误'),
      );
      // 缺少 title / artist 命名捕获组
      expect(
        FilenameTemplateParser.validateRegexSource(r'^(\d+)_(.+)$'),
        contains('命名捕获组'),
      );
      // 合法正则 + 命名捕获组
      const rawRegex =
          r'^\[(?<artist>[^\]]+)\](?<title>.+?)(?:\s*-\s*(?<album>[^-]+))?$';
      expect(FilenameTemplateParser.validateRegexSource(rawRegex), isNull);

      final encoded = FilenameTemplateParser.encodeRegexPattern(rawRegex);
      expect(FilenameTemplateParser.isRegexPattern(encoded), isTrue);

      final match = FilenameTemplateParser.tryMatchStem(
        encoded,
        '[周杰伦&费玉清]千里之外 - 依然范特西',
        splitArtistByAmpersand: true,
      );
      expect(match, isNotNull);
      expect(match!.artists, ['周杰伦', '费玉清']);
      expect(match.title, '千里之外');
      expect(match.album, '依然范特西');

      // 积木模板转等价正则后再匹配
      final compiled = FilenameTemplateParser.compileToRegexSource(
        '[%artist%]%title%',
      );
      expect(compiled, isNotNull);
      final convertedMatch = FilenameTemplateParser.tryMatchStem(
        FilenameTemplateParser.encodeRegexPattern(compiled!),
        '[艺术家1&艺术家2]歌曲标题',
      );
      expect(convertedMatch?.artists, ['艺术家1', '艺术家2']);
      expect(convertedMatch?.title, '歌曲标题');
    });

    testWidgets(
      'Dialog supports switching to regex mode, validating, live previewing, and saving',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final repo = _MemoryTagRepository({
          r'E:\Music\2026_ArtistA&ArtistB__MySong.flac': const AudioTrack(
            filePath: r'E:\Music\2026_ArtistA&ArtistB__MySong.flac',
            fileName: '2026_ArtistA&ArtistB__MySong.flac',
          ),
        });
        final controller = WorkbenchController(
          tagRepository: repo,
          pipeline: AutoTagPipeline(tagRepository: repo, providers: const []),
        );
        addTearDown(controller.dispose);
        await controller.importFiles([
          r'E:\Music\2026_ArtistA&ArtistB__MySong.flac',
        ]);

        await tester.pumpWidget(TagFlowApp(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('自定义格式'));
        await tester.pumpAndSettle();

        // 切换到进阶正则模式
        await tester.tap(find.text('正则模式 (进阶)'));
        await tester.pumpAndSettle();

        final regexField = find.widgetWithText(TextField, '正则表达式');
        expect(regexField, findsOneWidget);

        // 先输入缺少命名捕获组的正则，应给出错误提示且禁用保存
        await tester.enterText(regexField, r'^\d+_(.+)__(.+)$');
        await tester.pumpAndSettle();
        expect(find.textContaining('命名捕获组'), findsWidgets);

        // 输入正确的命名捕获组正则，实时预览应立即匹配
        const customRegex = r'^\d+_(?<artist>.+?)__(?<title>.+)$';
        await tester.enterText(regexField, customRegex);
        await tester.pumpAndSettle();

        expect(find.text('艺术家：ArtistA;ArtistB'), findsOneWidget);
        expect(find.text('标题：MySong'), findsOneWidget);

        await tester.tap(find.text('保存规则'));
        await tester.pumpAndSettle();

        expect(controller.config.filenameTemplates, ['regex:$customRegex']);
        expect(
          find.textContaining('匹配依据：自定义文件名格式 (MySong / ArtistA;ArtistB)'),
          findsOneWidget,
        );
      },
    );
  });
}

class _MemoryTagRepository extends TagRepository {
  final Map<String, AudioTrack> tracks;

  _MemoryTagRepository(this.tracks);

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
}
