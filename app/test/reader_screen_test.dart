import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, TapGestureRecognizer;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:gramma/footnotes_pane.dart';
import 'package:gramma/annotations.dart';
import 'package:gramma/book_pane.dart';
import 'package:gramma/chapter_heading.dart';
import 'package:gramma/reader_pane.dart';
import 'package:gramma/reader_screen.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gramma/desks.dart';
import 'package:gramma/document_import_dialog.dart';
import 'package:gramma/typeset_chapter.dart';
import 'package:gramma/typeset_column.dart';
import 'package:gramma/typeset_prose.dart';
import 'package:gramma/l10n.dart';
import 'package:gramma/library_changes.dart';
import 'package:gramma/notes_pane.dart';
import 'package:gramma/main.dart';
import 'package:gramma/pane_model.dart';
import 'package:gramma/pens.dart';
import 'package:gramma/search_tool.dart';
import 'package:gramma/settings.dart';
import 'package:gramma/sync_transport.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gramma/src/rust/api/library.dart';
import 'package:gramma/src/rust/api/typeset.dart';
import 'package:gramma/src/rust/api/user.dart';
import 'package:gramma/src/rust/frb_generated.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

/// Host tests load the bridge library from the Cargo workspace target dir;
/// build it first with `cargo build -p rust_lib_gramma`.
String _bridgeLibraryPath() {
  const base = '../target/debug/';
  if (Platform.isMacOS) return '${base}librust_lib_gramma.dylib';
  if (Platform.isWindows) return '${base}rust_lib_gramma.dll';
  return '${base}librust_lib_gramma.so';
}

const _fixture = 'test/fixtures/reader.osis.xml';

/// Navigate a pane through the book/chapter/verse selector popup.
Future<void> _selectRef(
  WidgetTester tester, {
  required String book,
  required int chapter,
  int verse = 1,
  Finder? trigger,
}) async {
  await tester.tap(trigger ?? find.byKey(const Key('open-selector')).first);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('sel-book-$book')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('sel-ch-$chapter')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('sel-v-$verse')));
  await tester.pumpAndSettle();
}

/// Async results (line counts, chapter layouts) arrive from the Rust worker
/// thread; pump real async until [done] holds or time out.
Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (done()) return;
  }
  fail('condition did not settle');
}

Future<void> _settleLayouts(WidgetTester tester) => _settle(
  tester,
  () => find.byKey(const Key('chapter-placeholder')).evaluate().isEmpty,
);

/// Pin a phone-like viewport so the reader stays in vertical mode.
void _phoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(520, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// A desktop-like viewport wide enough for multiple columns.
void _desktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 700);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

bool _found(Finder f) => f.evaluate().isNotEmpty;

var _storeCounter = 0;

/// A fresh user store per test isolates persisted layout objects.
void _freshUserStore() {
  final dir = Directory.systemTemp.createTempSync('gramma-user');
  openUserStore(path: '${dir.path}/user-${_storeCounter++}.db');
  // The annotations cache outlives the swapped store.
  Annotations.invalidate();
}

void main() {
  late Directory tempDir;
  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(_bridgeLibraryPath()),
    );
    tempDir = await Directory.systemTemp.createTemp('gramma-test');
    openLibrary(path: '${tempDir.path}/library.db');
    initTypesetting(
      fontData: File('fonts/GentiumBookPlus-Regular.ttf').readAsBytesSync(),
    );
    await importOsisFile(path: _fixture);
    await importSwordFile(path: 'test/fixtures/commentary.sword.zip');
    await importSwordFile(path: 'test/fixtures/dictionary.sword.zip');
    await importSwordFile(path: 'test/fixtures/bible.sword.zip');
    await importSwordFile(path: 'test/fixtures/book.sword.zip');
    await importSwordFile(path: 'test/fixtures/devotional.sword.zip');
    _freshUserStore();
  });

  tearDownAll(() async {
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Windows refuses to delete the library while the Rust side still
      // holds the connection; the OS temp dir is reaped anyway.
    }
  });

  testWidgets('shows the imported module and its first chapter', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    expect(find.text('Fixtur Deutsch'), findsOneWidget);
    expect(find.text('1. Mose 1'), findsWidgets);
    expect(
      find.bySemanticsLabel(RegExp('Am Anfang schuf Gott Himmel und Erde')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('reports the current reading position', (tester) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await tester.pump();
    final position = tester.widget<Text>(
      find.byKey(const Key('current-position')),
    );
    expect(position.data, '1. Mose 1');
  });

  testWidgets('scrolling paints no chapter twice and saves at rest', (
    tester,
  ) async {
    // ADR 0037: a scroll is drawing only. Every verse passed used to
    // repaint every visible chapter and write the desk to the user
    // store — choppy on phones, where a commit waits for the medium.
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    // Let the startup's own position save rest.
    await tester.pump(const Duration(seconds: 1));
    final chapters = contents(moduleCode: 'FixDe').length;
    final paintsBefore = debugChapterPaintCount;
    final savesBefore = debugDeskSaveCount;
    final start = tester
        .widget<Text>(find.byKey(const Key('current-position')))
        .data;
    final gesture = await tester.startGesture(const Offset(260, 600));
    for (var i = 0; i < 120; i++) {
      await gesture.moveBy(const Offset(0, -12));
      await tester.pump(const Duration(milliseconds: 16));
      if (i % 20 == 19) {
        // Layouts of chapters scrolling in arrive from the worker.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
    }
    expect(
      tester.widget<Text>(find.byKey(const Key('current-position'))).data,
      isNot(start),
      reason: 'the scroll moved the reading position',
    );
    expect(
      debugChapterPaintCount - paintsBefore,
      lessThanOrEqualTo(chapters),
      reason: 'each chapter paints once, when it comes in',
    );
    expect(
      debugDeskSaveCount,
      savesBefore,
      reason: 'nothing is written while the finger moves',
    );
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(
      debugDeskSaveCount,
      savesBefore + 1,
      reason: 'the position is written once the scroll rests',
    );
  });

  // A view opened at its text's beginning and moved to the stored place
  // only once the whole text's lines were counted; on a phone the
  // reader saw the first chapter for that time.
  testWidgets('on a phone, the app reopens at the place it was left at', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    Finder heading(String text) =>
        find.byWidgetPredicate((w) => w is ChapterHeading && w.text == text);
    double? headingTop() {
      final found = heading('2. Mose 2');
      if (found.evaluate().isEmpty) return null;
      return tester.getTopLeft(found.first).dy -
          tester.getTopLeft(find.byKey(const Key('vertical-reader'))).dy;
    }

    await _selectRef(tester, book: 'Exod', chapter: 2);
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    final atStart = headingTop()!;
    await _selectRef(tester, book: 'Exod', chapter: 2, verse: 5);
    await tester.pumpAndSettle();
    final left = headingTop();
    expect(left == null || left < atStart - 40, isTrue);
    await tester.pump(const Duration(seconds: 1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(
      GrammaApp(key: UniqueKey(), settings: SettingsController(prefs)),
    );
    // Whether the chapter left at is set: its text stands under its
    // heading, or the heading is scrolled out above the view.
    bool chapterSet() {
      final found = heading('2. Mose 2');
      if (found.evaluate().isEmpty) {
        return _found(find.byType(TypesetChapter));
      }
      return _found(
        find.descendant(
          of: find
              .ancestor(of: found.first, matching: find.byType(Column))
              .first,
          matching: find.byType(TypesetChapter),
        ),
      );
    }

    var frames = 0;
    void expectPlace() {
      frames++;
      expect(
        heading('1. Mose 1'),
        findsNothing,
        reason: 'frame $frames: the text\'s beginning is never shown',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('current-position')).first)
            .data,
        startsWith('2. Mose 2'),
        reason: 'frame $frames: the title names the place',
      );
      if (chapterSet()) {
        final top = headingTop();
        expect(
          top == null || top < atStart - 40,
          isTrue,
          reason:
              'frame $frames: the chapter appears at the verse, not '
              'at its first line (heading at $top)',
        );
      }
    }

    expectPlace();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expectPlace();
    }
    expect(chapterSet(), isTrue);
    expect(_found(find.byKey(const Key('chapter-placeholder'))), isFalse);
  });

  // A place is read from the line at the view's top, which as a rule
  // begins in a verse's tail. Going back to the line the verse begins
  // in stood a line higher, in the verse before — and so on with every
  // restart.
  testWidgets('a place in a verse\'s tail is gone back to as it stood', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    final registry = DeskRegistry.decode(userGet(key: 'desks')!)!;
    final key = 'desk/${registry.desks.first.id}';
    String? anchor() =>
        RegExp(r'"anchor":"([^"]*)"').firstMatch(userGet(key: key)!)?.group(1);
    final heading = find.byWidgetPredicate(
      (w) => w is ChapterHeading && w.text == '1. Mose 1',
    );
    double? headingTop() => heading.evaluate().isEmpty
        ? null
        : tester.getTopLeft(heading.first).dy -
              tester.getTopLeft(find.byKey(const Key('vertical-reader'))).dy;

    // Line by line down the first chapter, to the first line that
    // begins inside a verse begun on the line before.
    final layout = (await tester.runAsync(
      () => layoutChapter(
        moduleCode: 'FixDe',
        bookOsis: 'Gen',
        chapter: 1,
        measureEms:
            tester
                .widget<TypesetChapter>(find.byType(TypesetChapter).first)
                .layout
                .measureUnits ~/
            tester
                .widget<TypesetChapter>(find.byType(TypesetChapter).first)
                .layout
                .unitsPerEm,
      ),
    ))!;
    final line = [
      for (var i = 1; i < layout.lines.length; i++)
        if (layout.lines[i].runs.isNotEmpty &&
            !layout.lines[i].runs.first.verseNumber &&
            layout.lines[i].runs.first.headingLevel == 0 &&
            layout.lines[i - 1].runs.isNotEmpty &&
            layout.lines[i - 1].runs.first.verse !=
                layout.lines[i].runs.first.verse)
          i,
    ].first;
    final verse = layout.lines[line].runs.first.verse;
    final lineHeight =
        tester.getSize(find.byType(TypesetChapter).first).height /
        layout.lines.length;
    // The text begins below the chapter's heading: twelve pixels and
    // two lines from the item's top. Dragged there pixel by pixel and
    // held, so that nothing is flung.
    final target = headingTop()! - (12 + (2 + line) * lineHeight);
    final gesture = await tester.startGesture(const Offset(260, 500));
    for (var i = 0; i < 400 && headingTop()! > target; i++) {
      await gesture.moveBy(const Offset(0, -1));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(headingTop(), target);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(anchor(), 'Gen.1.$verse');
    final left = headingTop();

    for (var round = 1; round <= 2; round++) {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pumpWidget(
        GrammaApp(key: UniqueKey(), settings: SettingsController(prefs)),
      );
      await _settleLayouts(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(headingTop(), left, reason: 'restart $round: the same line');
      expect(anchor(), 'Gen.1.$verse', reason: 'restart $round');
    }
  });

  testWidgets('in columns, the app reopens at the place it was left at', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    final exodus2 = contents(moduleCode: 'FixDe')
        .indexWhere((c) => c.bookOsis == 'Exod' && c.chapter == 2);
    bool atVerse(int verse) {
      final columns = find.byType(TypesetColumn);
      if (columns.evaluate().isEmpty) return false;
      final rows = tester.widget<TypesetColumn>(columns.first).rows;
      if (rows.isEmpty) return false;
      final row = rows.first;
      return row is TextRow &&
          row.chapter == exodus2 &&
          row.line.runs.any((r) => r.verse == verse);
    }

    await _selectRef(tester, book: 'Exod', chapter: 2, verse: 5);
    await _settle(tester, () => atVerse(5));
    await tester.pump(const Duration(seconds: 1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(
      GrammaApp(key: UniqueKey(), settings: SettingsController(prefs)),
    );
    var frames = 0;
    var inColumns = false;
    void expectPlace() {
      frames++;
      expect(
        find.byWidgetPredicate(
          (w) => w is ChapterHeading && w.text == '1. Mose 1',
        ),
        findsNothing,
        reason: 'frame $frames: the text\'s beginning is never shown',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('current-position')).first)
            .data,
        startsWith('2. Mose 2'),
        reason: 'frame $frames: the title names the place',
      );
      if (_found(find.byKey(const ValueKey('columns-active')))) {
        inColumns = true;
        expect(
          atVerse(5),
          isTrue,
          reason: 'frame $frames: the columns open at the verse',
        );
      }
    }

    expectPlace();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expectPlace();
    }
    expect(inColumns, isTrue);
  });

  testWidgets('a position not yet saved is written when the app is left', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.pump(const Duration(seconds: 1));
    final savesBefore = debugDeskSaveCount;
    final gesture = await tester.startGesture(const Offset(260, 600));
    for (var i = 0; i < 40; i++) {
      await gesture.moveBy(const Offset(0, -12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(debugDeskSaveCount, savesBefore);
    // The app goes to the background mid-scroll: no waiting for rest.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(debugDeskSaveCount, savesBefore + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('wide viewports switch to horizontal columns', (tester) async {
    _freshUserStore();
    _desktopViewport(tester);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    expect(find.byKey(const Key('vertical-reader')), findsNothing);
    await _settle(
      tester,
      () => _found(
        find.bySemanticsLabel(RegExp('Am Anfang schuf Gott Himmel und Erde')),
      ),
    );
    semantics.dispose();
  });

  testWidgets('jumping in horizontal mode scrolls the target into view', (
    tester,
  ) async {
    // Short viewport: few lines per column, so the fixture spans enough
    // columns to leave real scroll distance.
    tester.view.physicalSize = const Size(1200, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    String label() =>
        tester.widget<Text>(find.byKey(const Key('current-position'))).data!;
    expect(label(), '1. Mose 1');
    await _selectRef(tester, book: 'Exod', chapter: 1);
    // The label follows the leftmost visible column; the jump must move it
    // off the start even if the target lands mid-column.
    await _settle(tester, () => label() != '1. Mose 1');
    await _settle(
      tester,
      () => _found(find.bySemanticsLabel(RegExp('Dies sind die Namen'))),
    );
    semantics.dispose();
  });

  testWidgets('narrowing the window falls back to one vertical column', (
    tester,
  ) async {
    _desktopViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    tester.view.physicalSize = const Size(520, 800);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('vertical-reader')), findsOneWidget);
  });

  testWidgets('footnotes view follows the text view', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await _settle(tester, () => _found(find.textContaining('Anmerkung Alpha')));
    expect(
      // The letter alone — or chapter,verse joined when a second visible
      // chapter's letter collides (ADR 0028).
      find.textContaining(RegExp(r'^(a|1,1a)\s+Anmerkung Alpha')),
      findsOneWidget,
      reason: 'the running letter labels a note in the list',
    );
    await _selectRef(tester, book: 'Gen', chapter: 3);
    await _settle(tester, () => _found(find.textContaining('Anmerkung Beta')));
    expect(find.textContaining('Anmerkung Alpha'), findsNothing);
  });

  testWidgets('a module switch lists the notes of the column it lands on', (
    tester,
  ) async {
    // Switching the text lands the view at its chapter's head; the
    // announced range must start there, not at the verse the old text
    // was scrolled to — else the footnotes view misses the notes in view.
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await _settle(tester, () => _found(find.textContaining('Anmerkung Alpha')));
    // Move on: the column holding verse 6 heads the view, verse 1 and
    // its note leave.
    await _selectRef(tester, book: 'Gen', chapter: 1, verse: 6);
    await _settle(
      tester,
      () => !_found(find.textContaining('Anmerkung Alpha')),
    );
    await tester.tap(find.byKey(const Key('module-select')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Testbibel mit Strongs').last);
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('module-select')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixtur Deutsch').last);
    await _settle(tester, () => _found(find.textContaining('Anmerkung Alpha')));
  });

  testWidgets('a second text view follows the first', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text view'));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('link-select')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('FixDe').last);
    await tester.pumpAndSettle();
    await _selectRef(tester, book: 'Gen', chapter: 3);
    await _settle(tester, () {
      final labels = find.byKey(const Key('current-position'));
      if (labels.evaluate().length < 2) return false;
      return tester.widget<Text>(labels.last).data == '1. Mose 3';
    });
  });

  testWidgets('the layout object survives a restart', (tester) async {
    _freshUserStore();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await tester.pumpAndSettle();
    expect(find.text('Footnotes'), findsOneWidget);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await tester.pump();
    expect(
      find.text('Footnotes'),
      findsOneWidget,
      reason: 'restored from the user store',
    );
  });

  testWidgets('horizontal scrolling settles on a column boundary', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    await tester.drag(
      find.byKey(const ValueKey('columns-active')),
      const Offset(-537, 0),
    );
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView).first);
    final offset = list.controller!.offset;
    const stride = 432.0; // default 400px column + 2 em (32px) gap
    expect(offset, greaterThan(0), reason: 'the drag must scroll');
    expect(
      (offset % stride).abs(),
      lessThan(1.0),
      reason: 'must settle aligned to a column, was $offset',
    );
  });

  testWidgets('a mouse wheel tick pages exactly one column', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    final center = tester.getCenter(
      find.byKey(const ValueKey('columns-active')),
    );
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(center);
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 50)));
    await tester.pumpAndSettle();
    const stride = 432.0; // 400px column + 2 em (32px) gap
    final list = tester.widget<ListView>(find.byType(ListView).first);
    expect(list.controller!.offset, moreOrLessEquals(stride, epsilon: 1));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 50)));
    await tester.pumpAndSettle();
    expect(list.controller!.offset, moreOrLessEquals(2 * stride, epsilon: 1));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -50)));
    await tester.pumpAndSettle();
    expect(list.controller!.offset, moreOrLessEquals(stride, epsilon: 1));
    // A single large accelerated delta still steps exactly one column.
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 300)));
    await tester.pumpAndSettle();
    expect(list.controller!.offset, moreOrLessEquals(2 * stride, epsilon: 1));
  });

  testWidgets('footnotes stack below their text view in the same column', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await tester.pumpAndSettle();
    final text = tester.getRect(find.byType(ReaderPane));
    final notes = tester.getRect(find.byType(FootnotesPane));
    expect(
      notes.top,
      greaterThan(text.bottom - 1),
      reason: 'footnotes tile below the text view',
    );
    expect(find.byKey(const Key('badge-1')), findsOneWidget);
    expect(
      find.byKey(const Key('badge-2')),
      findsNothing,
      reason: 'receive-only panes carry no badge',
    );
    expect(
      (notes.left - text.left).abs(),
      lessThan(1),
      reason: 'both tiles share the column',
    );
  });

  testWidgets('row divider resizes the stack and the size persists', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await tester.pumpAndSettle();
    final before = tester.getSize(find.byType(FootnotesPane)).height;
    final grip = find.byWidgetPredicate(
      (w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeRow,
    );
    await tester.drag(grip, const Offset(0, 120));
    await tester.pumpAndSettle();
    final after = tester.getSize(find.byType(FootnotesPane)).height;
    expect(after, lessThan(before - 80));
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await tester.pump();
    await tester.pump();
    final restored = tester.getSize(find.byType(FootnotesPane)).height;
    expect(
      (restored - after).abs(),
      lessThan(2),
      reason: 'weights persist in the layout object',
    );
  });

  testWidgets('window resize keeps text columns on the grid', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text view'));
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(ReaderPane).first).width,
      moreOrLessEquals(832, epsilon: 2),
      reason: 'the fresh split snapped on creation',
    );

    tester.view.physicalSize = const Size(1200, 700);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(ReaderPane).first).width,
      moreOrLessEquals(832, epsilon: 2),
      reason:
          'a window resize re-snaps to whole column widths '
          '(proportional weights alone would give ~721)',
    );
  });

  testWidgets('column divider snaps to whole column widths', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text view'));
    await _settleLayouts(tester);
    final grip = find.byWidgetPredicate(
      (w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeColumn,
    );
    await tester.drag(grip, const Offset(100, 0));
    await tester.pumpAndSettle();
    final width = tester.getSize(find.byType(ReaderPane).first).width;
    expect(
      width,
      moreOrLessEquals(832, epsilon: 2),
      reason: 'left column snaps to two typeset columns',
    );
  });

  testWidgets('tapping content toggles reading mode and persists', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byKey(const Key('module-select')), findsOneWidget);

    await tester.tap(find.byKey(const Key('vertical-reader')));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing, reason: 'reading mode');
    expect(find.byKey(const Key('module-select')), findsNothing);

    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await tester.pump();
    expect(
      find.byType(AppBar),
      findsNothing,
      reason: 'reading mode persists across restarts',
    );

    await tester.tap(find.byKey(const Key('vertical-reader')));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget, reason: 'back to setup');
  });

  testWidgets('a pane can be dragged into another stack', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text view'));
    await _settleLayouts(tester);
    final first = tester.getRect(find.byType(ReaderPane).first);
    expect(
      tester.getRect(find.byType(ReaderPane).last).left,
      greaterThan(first.right),
      reason: 'starts side by side',
    );

    final handle = tester.getCenter(find.byIcon(Icons.drag_indicator).last);
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    // Bottom stack boundary of the first column.
    await gesture.moveTo(Offset(first.center.dx, first.bottom - 20));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final panes = find.byType(ReaderPane);
    final a = tester.getRect(panes.first);
    final b = tester.getRect(panes.last);
    expect(b.top, greaterThan(a.bottom - 1), reason: 'now stacked');
    expect((b.left - a.left).abs(), lessThan(1));
  });

  testWidgets('a stacked pane can be dragged out into its own column', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await tester.pumpAndSettle();
    final text = tester.getRect(find.byType(ReaderPane));
    final notesBefore = tester.getRect(find.byType(FootnotesPane));
    expect(notesBefore.top, greaterThan(text.bottom - 1));

    final handle = tester.getCenter(find.byIcon(Icons.drag_indicator).last);
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    // Far right edge: become a new column.
    await gesture.moveTo(Offset(1400 - 30, 350));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final textAfter = tester.getRect(find.byType(ReaderPane));
    final notesAfter = tester.getRect(find.byType(FootnotesPane));
    expect(
      notesAfter.left,
      greaterThan(textAfter.right - 1),
      reason: 'footnotes moved into their own column',
    );

    // The fresh 50 % tiling snapped to the column grid immediately —
    // without any divider drag (two typeset columns at 1400 wide).
    await tester.pumpAndSettle();
    expect(
      textAfter.width,
      moreOrLessEquals(832, epsilon: 2),
      reason: 'a new tiling lands on whole column widths at once',
    );
  });

  testWidgets('panes show identity badges and the selector navigates', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    expect(
      find.byKey(const Key('badge-1')),
      findsOneWidget,
      reason: 'first pane carries badge 1',
    );

    await tester.tap(find.byKey(const Key('open-selector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sel-book-Gen')), findsOneWidget);
    expect(find.byKey(const Key('sel-book-Exod')), findsOneWidget);

    // Categories separate: same row and tint within a category, a new row
    // and a different tint when the category changes (Josh = OT history).
    final gen = tester.getRect(find.byKey(const Key('sel-book-Gen')));
    final exod = tester.getRect(find.byKey(const Key('sel-book-Exod')));
    final josh = tester.getRect(find.byKey(const Key('sel-book-Josh')));
    expect(exod.top, gen.top, reason: 'same category shares the row');
    expect(
      josh.top,
      greaterThan(gen.top),
      reason: 'next category starts a new row',
    );
    expect(
      josh.left,
      greaterThan(gen.left + 20),
      reason: 'alternate categories carry the half-tile offset',
    );
    final genColor = tester
        .widget<Material>(find.byKey(const Key('sel-book-Gen')))
        .color;
    final joshColor = tester
        .widget<Material>(find.byKey(const Key('sel-book-Josh')))
        .color;
    expect(joshColor, isNot(genColor));

    await tester.tap(find.byKey(const Key('sel-book-Exod')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sel-ch-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sel-v-3')));
    await _settleLayouts(tester);
    final position = tester.widget<Text>(
      find.byKey(const Key('current-position')),
    );
    expect(position.data, '2. Mose 2');
  });

  testWidgets('footnote references preview and open the passage', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await tester.pumpAndSettle();
    await _selectRef(tester, book: 'Gen', chapter: 3);
    await _settle(tester, () => _found(find.textContaining('Anmerkung Beta')));

    TapGestureRecognizer? recognizer;
    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      rich.text.visitChildren((span) {
        if (span is TextSpan &&
            span.text == 'Kap. 1,1' &&
            span.recognizer is TapGestureRecognizer) {
          recognizer = span.recognizer as TapGestureRecognizer;
          return false;
        }
        return true;
      });
      if (recognizer != null) break;
    }
    expect(
      recognizer,
      isNotNull,
      reason: 'the scanned reference must be tappable',
    );
    recognizer!.onTap!();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Am Anfang schuf Gott'),
      findsWidgets,
      reason: 'preview shows the referenced passage',
    );

    await tester.tap(find.byKey(const Key('preview-open')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    final position = tester.widget<Text>(
      find.byKey(const Key('current-position')).first,
    );
    expect(
      position.data,
      '1. Mose 1',
      reason: 'Open navigates the linked text view',
    );
  });

  testWidgets('commentary view: entries, references, and module separation', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    // Commentaries never appear among the reading texts (ADR 0017).
    final readerModules = tester
        .widget<ReaderPane>(find.byType(ReaderPane))
        .modules;
    expect(readerModules.any((m) => m.kind == 'commentary'), isFalse);

    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-commentary')));
    await tester.pumpAndSettle();

    // The pane linked itself to the text view; once that view reports its
    // position, the typeset sections covering the visible verses appear
    // (painted text, so asserted through the entries' semantics).
    final semantics = tester.ensureSemantics();
    await _selectRef(tester, book: 'Gen', chapter: 1);
    await _settle(
      tester,
      () => _found(find.byKey(const Key('comment-Gen.1.1'))),
    );
    expect(find.byKey(const Key('commentary-list')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Der Anfang')), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Zweiter Absatz der Auslegung')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Licht wird')), findsOneWidget);

    // Tap the typeset reference run at its computed position: the layout
    // is deterministic, so recomputing it with the widget's parameters
    // names the exact pixel (ADR 0018).
    final paneWidth = tester
        .getSize(find.byKey(const Key('commentary-list')))
        .width;
    // The reader's own em size (min(pane width, column width) / measure):
    // commentary matches the Bible text exactly at scale 1.0.
    final fontSize = 16.0;
    final prose = tester.widget<TypesetProse>(find.byType(TypesetProse).first);
    expect(
      prose.fontSize,
      moreOrLessEquals(fontSize, epsilon: 0.01),
      reason: 'commentary glyphs are set at the Bible text size',
    );
    expect(
      prose.lineHeightEm,
      1.5,
      reason: 'commentary uses the reader line spacing setting',
    );
    late List<CommentLayoutView> layouts;
    await tester.runAsync(() async {
      layouts = await layoutComments(
        moduleCode: 'KomTest',
        bookOsis: 'Gen',
        chapter: 1,
        measureEms: paneWidth / fontSize,
      );
    });
    final entry = layouts.firstWhere((c) => c.verseStart == 1);
    RunView? linkRun;
    var lineIndex = 0;
    for (var i = 0; i < entry.lines.length && linkRun == null; i++) {
      for (final run in entry.lines[i].runs) {
        if (run.link != null) {
          linkRun = run;
          lineIndex = i;
          break;
        }
      }
    }
    expect(linkRun, isNotNull, reason: 'the reference must be a tappable run');
    final runScale = fontSize / entry.unitsPerEm;
    final lineHeight = fontSize * 1.5;
    final origin = tester.getTopLeft(
      find.descendant(
        of: find.byKey(const Key('comment-Gen.1.1')),
        matching: find.byType(CustomPaint),
      ),
    );
    await tester.tapAt(
      origin +
          Offset(
            (linkRun!.x + linkRun.width / 2) * runScale,
            lineIndex * lineHeight + lineHeight * 0.4,
          ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Und die Schlange war listiger'),
      findsWidgets,
      reason: 'preview shows the referenced passage',
    );

    await tester.tap(find.byKey(const Key('preview-open')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    await _settle(tester, () => _found(find.byKey(const Key('no-commentary'))));
    final position = tester.widget<Text>(
      find.byKey(const Key('current-position')).first,
    );
    expect(
      position.data,
      '1. Mose 3',
      reason: 'Open navigates the linked text view',
    );
    semantics.dispose();
  });

  // The fixtures' books, devotions and dictionary entries are a
  // sentence each: very large type makes them long enough to scroll and
  // to break differently at another width.
  const proseSize = 40.0 * 1.6;

  /// The typeset text standing at [view]'s top, how far into it the
  /// view is scrolled as a fraction of its height, and that height.
  (String, double, double) proseAtTop(WidgetTester tester, Finder view) {
    final top = tester.getRect(view).top;
    final all = find.descendant(of: view, matching: find.byType(TypesetProse));
    for (final element in all.evaluate()) {
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.top <= top && rect.bottom > top) {
        final prose = element.widget as TypesetProse;
        return (
          prose.layout.plainText,
          (top - rect.top) / rect.height,
          rect.height,
        );
      }
    }
    fail('no text at the top of the view');
  }

  /// Whether all of [view]'s text is set at the view's width in type of
  /// [typeSize].
  bool proseSetFor(WidgetTester tester, Finder view, double typeSize) {
    final prose = find
        .descendant(of: view, matching: find.byType(TypesetProse))
        .evaluate();
    if (prose.isEmpty) return false;
    final width = tester.getSize(view).width;
    return prose.every((element) {
      final layout = (element.widget as TypesetProse).layout;
      final set = layout.measureUnits / layout.unitsPerEm * typeSize;
      return (set - width).abs() < 2;
    });
  }

  /// Scrolls [view] into its text, narrows the window, and expects the
  /// text to stay on screen meanwhile and the view to stand at the same
  /// place once the text is set at the new measure.
  Future<void> expectPlaceKeptOnResize(
    WidgetTester tester,
    Finder view, {
    double scrolled = 110,
    Size narrowed = const Size(640, 500),
    double typeSize = proseSize,
  }) async {
    // Not to the end: a view there can only stay at the end.
    await tester.drag(view, Offset(0, -scrolled));
    await tester.pumpAndSettle();
    final before = proseAtTop(tester, view);
    expect(before.$2, greaterThan(0.05), reason: 'scrolled into the text');
    final widthBefore = tester.getSize(view).width;

    tester.view.physicalSize = narrowed;
    await tester.pump();
    expect(
      find.descendant(of: view, matching: find.byType(TypesetProse)),
      findsWidgets,
      reason: 'the text stays on screen while it is set anew',
    );
    await _settle(
      tester,
      () =>
          tester.getSize(view).width < widthBefore &&
          proseSetFor(tester, view, typeSize),
    );
    await tester.pumpAndSettle();

    final after = proseAtTop(tester, view);
    expect(after.$1, before.$1, reason: 'the same text stands at the top');
    expect(
      after.$3,
      isNot(before.$3),
      reason: 'the text broke into other lines: a pixel offset would not do',
    );
    expect(
      after.$2,
      moreOrLessEquals(before.$2, epsilon: 0.01),
      reason: 'at the same place in it',
    );
  }

  /// A desk in very large type with one more view opened by [addKey]
  /// below the text.
  Future<void> pumpLargeTypeDesk(
    WidgetTester tester,
    String addKey, {
    double width = 1000,
  }) async {
    _freshUserStore();
    tester.view.physicalSize = Size(width, 500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = SettingsController(prefs)
      ..setGlyphSize(40)
      ..setCommentaryScale(1.6);
    addTearDown(() async {
      await prefs.remove('glyphSize');
      await prefs.remove('commentaryScale');
    });
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(addKey)));
    await tester.pumpAndSettle();
  }

  testWidgets('resizing a commentary view keeps its place', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = SettingsController(prefs);
    addTearDown(() async {
      await prefs.remove('glyphSize');
      await prefs.remove('commentaryScale');
    });
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settleLayouts(tester);

    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-commentary')));
    await tester.pumpAndSettle();
    await _selectRef(tester, book: 'Gen', chapter: 1);
    await _settle(
      tester,
      () => _found(find.byKey(const Key('comment-Gen.1.1'))),
    );
    // Very large type, so that the fixture's short paragraphs break
    // differently at another width.
    final list = find.byKey(const Key('commentary-list'));
    settings
      ..setGlyphSize(40)
      ..setCommentaryScale(1.6);
    await tester.pump();
    await _settle(tester, () => proseSetFor(tester, list, proseSize));
    await tester.pumpAndSettle();
    await expectPlaceKeptOnResize(tester, list, narrowed: const Size(640, 300));
  });

  testWidgets('resizing a book view keeps its place', (tester) async {
    // Scrolled past the first section: the place is in the second, and
    // both break into more lines when the window narrows — the list
    // counts its pixels from the first.
    await pumpLargeTypeDesk(tester, 'add-book', width: 1300);
    await _settle(
      tester,
      () => _found(find.byKey(const Key('book-section-1'))),
    );
    await tester.pumpAndSettle();
    final first = tester.getSize(find.byKey(const Key('book-section-1')));
    await expectPlaceKeptOnResize(
      tester,
      find.descendant(
        of: find.byType(BookPane),
        matching: find.byType(ScrollablePositionedList),
      ),
      scrolled: first.height + 90,
    );
  });

  testWidgets('resizing a devotional view keeps its place', (tester) async {
    await pumpLargeTypeDesk(tester, 'add-devotional');
    await _settle(tester, () => _found(find.byKey(const Key('devo-list'))));
    await tester.pumpAndSettle();
    await expectPlaceKeptOnResize(tester, find.byKey(const Key('devo-list')));
  });

  testWidgets('resizing a dictionary entry keeps its place', (tester) async {
    await pumpLargeTypeDesk(tester, 'add-dictionary');
    await tester.enterText(find.byKey(const Key('dict-search')), 'Liebe');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dict-hit-2')));
    await _settle(tester, () => _found(find.byKey(const Key('dict-entry-2'))));
    await tester.pumpAndSettle();
    await expectPlaceKeptOnResize(
      tester,
      find.byKey(const Key('dict-entry-2')),
    );
  });

  testWidgets('a status-bar tap on iOS leaves the side views where they are', (
    tester,
  ) async {
    // iOS reports "scroll to top" when the status bar is tapped, and on an
    // iPad it did so for a tap on the tools button too. A desk holds reading
    // positions; none of its views gives one up for that (ADR 0008).
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      _freshUserStore();
      tester.view.physicalSize = const Size(1000, 300);
      tester.view.devicePixelRatio = 1.0;
      // The status bar the tap lands on: without its height the Scaffold
      // does not count itself as under the tap.
      tester.view.padding = const FakeViewPadding(top: 32);
      tester.view.viewPadding = const FakeViewPadding(top: 32);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
      await _settleLayouts(tester);

      await tester.tap(find.byKey(const Key('add-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-commentary')));
      await tester.pumpAndSettle();
      await _selectRef(tester, book: 'Gen', chapter: 1);
      await _settle(
        tester,
        () => _found(find.byKey(const Key('comment-Gen.1.1'))),
      );

      ScrollPosition position() => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const Key('commentary-list')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(
        position().maxScrollExtent,
        greaterThan(40),
        reason: 'the commentary must be longer than its view for this test',
      );
      position().jumpTo(40);
      await tester.pumpAndSettle();

      // Opening the tools menu is not a scroll.
      await tester.tap(find.byKey(const Key('tools-menu')));
      await tester.pumpAndSettle();
      expect(position().pixels, 40);
      await tester.tapAt(const Offset(5, 290));
      await tester.pumpAndSettle();

      // What the iOS embedder sends for a status-bar tap.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.statusBar.name,
        SystemChannels.statusBar.codec.encodeMethodCall(
          const MethodCall('handleScrollToTop'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(position().pixels, 40, reason: 'the commentary keeps its place');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// Center of the first run whose text contains [word] in the painted
  /// vertical chapter — recomputed from the deterministic layout.
  Future<Offset> wordPoint(
    WidgetTester tester,
    int chapter,
    String word, {
    String module = 'FixDe',
  }) async {
    final layout = await tester.runAsync(
      () => layoutChapter(
        moduleCode: module,
        bookOsis: 'Gen',
        chapter: chapter,
        measureEms: 25,
      ),
    );
    for (var i = 0; i < layout!.lines.length; i++) {
      for (final run in layout.lines[i].runs) {
        if (!run.noteMarker && !run.verseNumber && run.text.contains(word)) {
          for (final element in find.byType(TypesetChapter).evaluate()) {
            final widget = element.widget as TypesetChapter;
            if (widget.layout.lines.length != layout.lines.length) continue;
            final rect = tester.getRect(
              find.byWidget(widget, skipOffstage: false),
            );
            final scale = rect.width / layout.measureUnits;
            final lineHeight = scale * layout.unitsPerEm * 1.5;
            return rect.topLeft +
                Offset((run.x + run.width / 2) * scale, (i + 0.3) * lineHeight);
          }
        }
      }
    }
    fail('word $word not painted in chapter $chapter');
  }

  testWidgets('dictionary view: search, entry, and browsing', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-dictionary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dict-search')), findsOneWidget);

    // Search a German gloss, open the hit.
    await tester.enterText(find.byKey(const Key('dict-search')), 'Liebe');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dict-results')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dict-hit-2')));
    await _settle(tester, () => _found(find.byKey(const Key('dict-entry-2'))));
    expect(find.bySemanticsLabel(RegExp('ἀγάπη')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('höchste Form')), findsOneWidget);

    // Tapping the Strong label (halo mechanics, ADR 0020) opens the
    // concordance of that number in the tagged Bible fixture.
    final entryWidth = tester
        .getSize(find.byKey(const Key('dict-entry-2')))
        .width;
    final entryFontSize = 16.0;
    late DictLayoutView? entry2;
    await tester.runAsync(() async {
      entry2 = await layoutDictEntry(
        moduleCode: 'WbTest',
        sort: 2,
        measureEms: entryWidth / entryFontSize,
      );
    });
    final label = entry2!.lines.first.runs.firstWhere((run) => run.verseNumber);
    final labelScale = entryFontSize / entry2!.unitsPerEm;
    final entryOrigin = tester.getTopLeft(
      find.descendant(
        of: find.byKey(const Key('dict-entry-2')),
        matching: find.byType(CustomPaint),
      ),
    );
    await tester.tapAt(
      entryOrigin +
          Offset(
            (label.x + label.width / 2) * labelScale,
            entryFontSize * entry2!.numberScale * 0.5,
          ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concordance-list')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('concordance-count'))).data,
      'G2 · 1 · KjvTest',
    );
    expect(
      find.textContaining('Love'),
      findsWidgets,
      reason: 'the occurrence shows its verse with the word bold',
    );

    // The header arrows walk the pane's lookup history.
    await tester.tap(find.byKey(const Key('dict-prev')));
    await _settle(tester, () => _found(find.byKey(const Key('dict-entry-2'))));
    await tester.tap(find.byKey(const Key('dict-prev')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('dict-results')),
      findsOneWidget,
      reason: 'history returns to the search results',
    );
    await tester.tap(find.byKey(const Key('dict-next')));
    await _settle(tester, () => _found(find.byKey(const Key('dict-entry-2'))));

    // A Strong's number in the search field goes straight to its entry.
    await tester.enterText(find.byKey(const Key('dict-search')), 'G1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester, () => _found(find.byKey(const Key('dict-entry-1'))));

    // The scanned reference in the entry previews and opens the passage.
    final paneWidth = tester
        .getSize(find.byKey(const Key('dict-entry-1')))
        .width;
    final fontSize = 16.0;
    late DictLayoutView? entry;
    await tester.runAsync(() async {
      entry = await layoutDictEntry(
        moduleCode: 'WbTest',
        sort: 1,
        measureEms: paneWidth / fontSize,
      );
    });
    RunView? linkRun;
    var lineIndex = 0;
    for (var i = 0; i < entry!.lines.length && linkRun == null; i++) {
      for (final run in entry!.lines[i].runs) {
        if (run.link != null) {
          linkRun = run;
          lineIndex = i;
          break;
        }
      }
    }
    expect(linkRun, isNotNull);
    final runScale = fontSize / entry!.unitsPerEm;
    final lineHeight = fontSize * 1.5;
    final origin = tester.getTopLeft(
      find.descendant(
        of: find.byKey(const Key('dict-entry-1')),
        matching: find.byType(CustomPaint),
      ),
    );
    await tester.tapAt(
      origin +
          Offset(
            (linkRun!.x + linkRun.width / 2) * runScale,
            lineIndex * lineHeight + lineHeight * 0.4,
          ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Und die Erde war wüst'),
      findsWidgets,
      reason: 'preview shows the referenced passage',
    );
    semantics.dispose();
  });

  /// Long-presses along the height [y] — and a line or two above it,
  /// where that one is a heading or blank — until a word takes the
  /// selection; returns where that was.
  Future<Offset> selectWordAtHeight(WidgetTester tester, double y) async {
    final pane = tester.getRect(find.byType(ReaderPane));
    for (final height in [y, y - 24, y - 48]) {
      for (var x = pane.left + 40; x < pane.right - 20; x += 23) {
        await tester.longPressAt(Offset(x, height));
        await tester.pumpAndSettle();
        if (_found(find.byKey(const Key('selection-bar')))) {
          return Offset(x, height);
        }
      }
    }
    fail('no word near y=$y');
  }

  for (final (name, size) in [
    ('single column', const Size(700, 800)),
    ('columns', const Size(1400, 800)),
  ]) {
    testWidgets('the selection bar keeps clear of the selection: $name', (
      tester,
    ) async {
      _freshUserStore();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
      await _settleLayouts(tester);
      final pane = tester.getRect(find.byType(ReaderPane));
      Rect bar() => tester.getRect(find.byKey(const Key('selection-bar')));

      // A word in the middle of the text: the bar is at the bottom.
      await selectWordAtHeight(tester, pane.center.dy);
      expect(bar().bottom, pane.bottom);
      await tester.tap(find.byKey(const Key('selection-close')));
      await tester.pumpAndSettle();

      // A word on the last lines, where the bar would lie over it.
      final low = await selectWordAtHeight(tester, pane.bottom - 30);
      expect(
        bar().contains(low),
        isFalse,
        reason: 'the bar must not cover the selected word',
      );
      expect(bar().bottom, lessThan(low.dy));
      await tester.tap(find.byKey(const Key('selection-close')));
      await tester.pumpAndSettle();

      // A selection dragged from two lines higher — clear of the bar —
      // down to that word.
      final gesture = await tester.startGesture(low - const Offset(0, 48));
      await tester.pump(const Duration(milliseconds: 700));
      expect(bar().bottom, pane.bottom);
      await gesture.moveTo(low);
      await tester.pump();
      expect(
        bar().bottom,
        lessThan(low.dy),
        reason: 'the bar leaves the edge the selection is dragged to',
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(bar().bottom, lessThan(low.dy));
    });
  }

  testWidgets('long-pressing a word opens the dictionary and searches it', (
    tester,
  ) async {
    _freshUserStore();
    // Wide enough for the full pane chrome, narrow enough to stay in the
    // vertical reader.
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    expect(find.byKey(const Key('dict-search')), findsNothing);

    await tester.longPressAt(await wordPoint(tester, 1, 'Himmel'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('selection-bar')),
      findsOneWidget,
      reason: 'a steady long press enters selection mode',
    );
    await tester.tap(find.byKey(const Key('selection-dictionary')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('dict-search')),
      findsOneWidget,
      reason: 'a dictionary view was created for the lookup',
    );
    expect(find.byKey(const Key('dict-results')), findsOneWidget);
    expect(
      find.byKey(const Key('dict-hit-3')),
      findsOneWidget,
      reason: 'the Himmel gloss entry matches',
    );
    final field = tester.widget<TextField>(
      find.byKey(const Key('dict-search')),
    );
    expect(field.controller!.text, 'Himmel');
  });

  testWidgets('in a tagged text a long-pressed word resolves its Strong', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    expect(
      find.byKey(const Key('strongs-badge')),
      findsNothing,
      reason: 'the untagged text carries no badge',
    );
    await tester.tap(find.byKey(const Key('module-select')).first);
    await tester.pumpAndSettle();
    expect(
      find.byIcon(Icons.tag),
      findsWidgets,
      reason: 'the chooser marks Strong-tagged texts',
    );
    await tester.tap(find.text('Testbibel mit Strongs').last);
    await _settleLayouts(tester);
    expect(
      find.byIcon(Icons.tag),
      findsWidgets,
      reason: 'the wide chrome shows the tag via the selected chooser row',
    );
    expect(
      find.byKey(const Key('strongs-badge')),
      findsNothing,
      reason: 'no redundant standalone badge next to the chooser',
    );

    // Compact chrome hides the chooser; the badge is the only hint.
    tester.view.physicalSize = const Size(440, 800);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('strongs-badge')),
      findsOneWidget,
      reason: 'compact chrome carries the tagged badge',
    );
    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpAndSettle();

    await tester.longPressAt(
      await wordPoint(tester, 1, 'heaven', module: 'KjvTest'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('selection-dictionary')));
    await _settle(tester, () => _found(find.byKey(const Key('dict-entry-3'))));
    expect(
      find.bySemanticsLabel(RegExp('οὐρανός')),
      findsOneWidget,
      reason: 'the tagged word opened its lexicon entry directly',
    );
    semantics.dispose();
  });

  testWidgets('book view: sections, contents, and references', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-book')));
    await tester.pumpAndSettle();
    await _settle(
      tester,
      () => _found(find.byKey(const Key('book-section-1'))),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsLabel(RegExp('Einleitung des Teils')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('book-next')));
    await _settle(
      tester,
      () => _found(find.byKey(const Key('book-section-2'))),
    );
    expect(
      find.bySemanticsLabel(RegExp('Erster Absatz der Predigt')),
      findsOneWidget,
    );

    // The table of contents jumps anywhere, indented by level.
    await tester.tap(find.byKey(const Key('book-toc-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('toc-3')));
    await _settle(
      tester,
      () => _found(find.byKey(const Key('book-section-3'))),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('zweiten Predigt')), findsOneWidget);

    // A reference in section 2 previews its passage.
    await tester.tap(find.byKey(const Key('book-prev')));
    await _settle(
      tester,
      () => _found(find.byKey(const Key('book-section-2'))),
    );
    final paneWidth = tester
        .getSize(find.byKey(const Key('book-section-2')))
        .width;
    final fontSize = 16.0;
    late BookLayoutView? section;
    await tester.runAsync(() async {
      section = await layoutBookSection(
        moduleCode: 'BuchTest',
        ordinal: 2,
        measureEms: paneWidth / fontSize,
      );
    });
    RunView? linkRun;
    var lineIndex = 0;
    for (var i = 0; i < section!.lines.length && linkRun == null; i++) {
      for (final run in section!.lines[i].runs) {
        if (run.link != null) {
          linkRun = run;
          lineIndex = i;
          break;
        }
      }
    }
    expect(linkRun, isNotNull);
    final runScale = fontSize / section!.unitsPerEm;
    final lineHeight = fontSize * 1.5;
    final origin = tester.getTopLeft(
      find.descendant(
        of: find.byKey(const Key('book-section-2')),
        matching: find.byType(CustomPaint),
      ),
    );
    await tester.tapAt(
      origin +
          Offset(
            (linkRun!.x + linkRun.width / 2) * runScale,
            lineIndex * lineHeight + lineHeight * 0.4,
          ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Und die Erde war wüst'), findsWidgets);
    semantics.dispose();
  });

  testWidgets('devotional view: today, day walking', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-devotional')));
    await tester.pumpAndSettle();

    String dayKey(DateTime d) =>
        '${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
    final today = DateTime.now();
    await _settle(
      tester,
      () => _found(find.bySemanticsLabel(RegExp('Andacht ${dayKey(today)}'))),
    );

    // Walk one day back, then return to today.
    final yesterday = DateTime(
      2024,
      today.month,
      today.day,
    ).subtract(const Duration(days: 1));
    await tester.tap(find.byKey(const Key('devo-prev')));
    await _settle(
      tester,
      () =>
          _found(find.bySemanticsLabel(RegExp('Andacht ${dayKey(yesterday)}'))),
    );
    await tester.tap(find.byKey(const Key('devo-today')));
    await _settle(
      tester,
      () => _found(find.bySemanticsLabel(RegExp('Andacht ${dayKey(today)}'))),
    );
    semantics.dispose();
  });

  testWidgets('exporting without labels explains itself', (tester) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tool-export-labels')));
    await tester.pumpAndSettle();
    expect(find.text('No training labels collected yet'), findsOneWidget);
  });

  testWidgets('search tool: hits, jump, and training labels', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tool-search')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('search-query')),
      'Schlange listiger',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(
      tester,
      () => _found(find.byKey(const Key('search-results'))),
    );
    expect(
      find.textContaining('Und die Schlange war listiger'),
      findsOneWidget,
    );

    // The thumb records a positive training label into the synced store.
    await tester.tap(find.byKey(const Key('search-good-0')));
    await tester.pump();
    var labels = userKeys(prefix: 'label/');
    expect(labels.length, 1);
    final positive = userGet(key: labels.first)!;
    expect(positive, contains('"query":"Schlange listiger"'));
    expect(positive, contains('"label":"good_hit"'));
    expect(positive, contains('"osis":"Gen.3.1"'));

    // The red row records a negative for the query.
    await tester.tap(find.byKey(const Key('search-no-good-hit')));
    await tester.pump();
    labels = userKeys(prefix: 'label/');
    expect(labels.length, 2);
    expect(
      labels
          .map((k) => userGet(key: k)!)
          .where((v) => v.contains('"label":"no_good_hit"')),
      hasLength(1),
    );

    // The export payload is bibelsuche-compatible JSONL, in order.
    final jsonl = labelExportJsonl();
    final lines = jsonl.trim().split('\n').map((l) => jsonDecode(l)).toList();
    expect(lines, hasLength(2));
    expect(lines[0]['label'], 'good_hit');
    expect(lines[0]['corpus'], 'FixDe');
    expect(lines[1]['label'], 'no_good_hit');

    // Tapping the hit jumps the reading view.
    await tester.tap(find.byKey(const Key('search-hit-0')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    final position = tester.widget<Text>(
      find.byKey(const Key('current-position')).first,
    );
    expect(position.data, '1. Mose 3');
  });

  testWidgets('hiding the chrome keeps the vertical reader\'s place', (
    tester,
  ) async {
    // A short viewport so a chapter spans several screens; the text is
    // scrolled deep into it before the chrome goes.
    tester.view.physicalSize = const Size(520, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = SettingsController(prefs);
    settings.setReadingMode(false);
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settleLayouts(tester);
    final list = find.byKey(const Key('vertical-reader'));
    expect(list, findsOneWidget);
    // A verse jump anchors the list on the chapter at a negative
    // alignment — the state in which a viewport change used to move the
    // text by that alignment times the height difference.
    await _selectRef(tester, book: 'Gen', chapter: 1, verse: 7);
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    // The topmost chapter painter still in view, and how far its top sits
    // above the list's top edge.
    ({String chapter, double px}) place() {
      final listTop = tester.getTopLeft(list).dy;
      String? chapter;
      double? px;
      for (final element in find.byType(TypesetChapter).evaluate()) {
        final rect = tester.getRect(find.byWidget(element.widget));
        if (rect.bottom <= listTop) continue;
        if (px == null || rect.top < px) {
          px = rect.top;
          chapter = (element.widget as TypesetChapter).layout.plainText;
        }
      }
      return (chapter: chapter!, px: px! - listTop);
    }

    final before = place();
    expect(before.px, lessThan(-100), reason: 'scrolled into the chapter');
    final paneState = tester.state(find.byType(ReaderPane).first);
    // Toggle the way a reader does: a tap on the text.
    await tester.tapAt(tester.getCenter(list));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(
      tester.state(find.byType(ReaderPane).first),
      same(paneState),
      reason: 'the pane keeps its state over the toggle',
    );
    final after = place();
    expect(after.chapter, before.chapter);
    expect(
      (after.px - before.px).abs(),
      lessThan(2),
      reason: 'the text stays where it was, in pixels',
    );
    // Reading mode persists in the shared preferences; leave it off.
    settings.setReadingMode(false);
    await tester.pumpAndSettle();
  });

  testWidgets('annotations: a note without a pen, and pens that persist', (
    tester,
  ) async {
    _freshUserStore();
    Pens.invalidate();
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    // ADR 0035: "note only" needs text; the save waits for it.
    await tester.longPressAt(await wordPoint(tester, 1, 'Himmel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('selection-mark')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-color-none')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('mark-save'))).onPressed,
      isNull,
    );
    await tester.enterText(find.byKey(const Key('mark-text')), 'Nur Notiz');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-save')));
    await tester.pumpAndSettle();
    final saved = Annotations.all().single;
    expect(saved.colorIndex, Pens.none);
    expect(saved.text, 'Nur Notiz');

    // The note's words stay plain: tapping one does not open the note
    // (it toggles reading mode like any plain tap).
    await tester.tapAt(await wordPoint(tester, 1, 'Himmel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mark-text')), findsNothing);
    // The tap toggled reading mode, which persists; toggle it back.
    await tester.tapAt(await wordPoint(tester, 1, 'Himmel'));
    await tester.pumpAndSettle();

    // Pens live in the user store and survive a cache drop.
    final pen = Pen(hue: 200, strength: 0.5, style: PenStyle.underline);
    Pens.save(2, pen);
    Pens.invalidate();
    expect(Pens.of(2), pen);
    expect(userKeys(prefix: 'pen/'), hasLength(1));
    Pens.reset(2);
    Pens.invalidate();
    expect(Pens.of(2), Pen.standard(2));
  });

  testWidgets('annotations: mark, note, edit, and cross-module verses', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    // Hold-and-release on a word: selection mode with the word selected.
    await tester.longPressAt(await wordPoint(tester, 1, 'Himmel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('selection-bar')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('selection-label'))).data,
      '1Mo 1,1',
    );

    // Mark it with color 3 and a note.
    await tester.tap(find.byKey(const Key('selection-mark')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-color-3')));
    await tester.enterText(find.byKey(const Key('mark-text')), 'Meine Notiz');
    await tester.tap(find.byKey(const Key('mark-save')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('selection-bar')),
      findsNothing,
      reason: 'saving exits selection mode',
    );
    expect(userKeys(prefix: 'note/'), hasLength(1));

    // Tapping the marked word opens the note for editing.
    await tester.tapAt(await wordPoint(tester, 1, 'Himmel'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('mark-text')))
          .controller!
          .text,
      'Meine Notiz',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Hold-and-swipe: a passage selection across verses.
    final start = await wordPoint(tester, 1, 'Anfang');
    final end = await wordPoint(tester, 1, 'wüst');
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.moveTo(end);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('selection-label'))).data,
      '1Mo 1,1–2',
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('selection-dictionary')))
          .onPressed,
      isNull,
      reason: 'the dictionary needs a single word',
    );
    await tester.tap(find.byKey(const Key('selection-mark')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-save')));
    await tester.pumpAndSettle();
    expect(userKeys(prefix: 'note/'), hasLength(2));

    // In another translation the mark covers whole verses: any word of
    // verse 1 opens the note popup.
    await tester.tap(find.byKey(const Key('module-select')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Testbibel mit Strongs').last);
    await _settleLayouts(tester);
    await tester.tapAt(
      await wordPoint(tester, 1, 'beginning', module: 'KjvTest'),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('mark-text')),
      findsOneWidget,
      reason: 'verse-level coverage in a foreign module',
    );
    await tester.tap(find.byKey(const Key('mark-delete')));
    await tester.pumpAndSettle();
    final remaining = [
      for (final k in userKeys(prefix: 'note/')) userGet(key: k)!,
    ].where((v) => v.isNotEmpty);
    expect(remaining, hasLength(1), reason: 'delete tombstones the mark');
  });

  testWidgets('notes overview: canonical list, jump, edit, and delete', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-notes')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('note-row-0')),
      findsNothing,
      reason: 'a fresh store shows the empty state',
    );

    // Two marks, saved out of canonical order — the open pane hears the
    // change through the store's revision notifier.
    NoteMark mark(String id, int chapter, String text) => NoteMark(
      id: id,
      module: 'FixDe',
      bookOsis: 'Gen',
      chapter: chapter,
      verseStart: 1,
      verseEnd: 1,
      startOffset: 0,
      endOffset: 1 << 30,
      colorIndex: 2,
      text: text,
      created: '2026-08-29T0$chapter:00:00Z',
    );
    Annotations.save(mark('n-later', 2, 'Später'));
    Annotations.save(mark('n-first', 1, ''));
    await tester.pumpAndSettle();

    // Canonical order: Gen 1 before Gen 2; a pure color mark is labeled.
    expect(
      find.descendant(
        of: find.byKey(const Key('note-row-0')),
        matching: find.text('1Mo 1,1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('note-row-1')),
        matching: find.text('Später'),
      ),
      findsOneWidget,
    );

    // Tapping a row jumps the text view and enters the desk history.
    await _settle(tester, () => _found(find.textContaining('1Mo 1')));
    await tester.tap(find.byKey(const Key('note-row-1')));
    await tester.pumpAndSettle();
    final back = tester.widget<IconButton>(
      find.byKey(const Key('nav-back')).first,
    );
    expect(
      back.onPressed,
      isNotNull,
      reason: 'the note jump entered the desk history',
    );

    // Edit through the popup: the row shows the new text.
    await tester.tap(find.byKey(const Key('note-edit-0')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('mark-text')),
      'Jetzt mit Text',
    );
    await tester.tap(find.byKey(const Key('mark-save')));
    await tester.pumpAndSettle();
    expect(find.text('Jetzt mit Text'), findsOneWidget);

    // Delete removes the row.
    await tester.tap(find.byKey(const Key('note-edit-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-row-1')), findsNothing);
    expect(find.text('Später'), findsNothing);
  });

  testWidgets(
    'notes overview in a narrow pane: reference stays, long-press edits',
    (tester) async {
      // A phone-width column beside a text pane leaves the notes pane
      // around 200 logical px: the module chip and edit button give way.
      _freshUserStore();
      Annotations.save(
        NoteMark(
          id: 'n-phone',
          module: 'FixDe',
          bookOsis: 'Gen',
          chapter: 1,
          verseStart: 1,
          verseEnd: 1,
          startOffset: 0,
          endOffset: 1 << 30,
          colorIndex: 1,
          text: 'Handynotiz',
          created: '2026-08-29T09:00:00Z',
        ),
      );
      var opened = '';
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: grammaLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 220,
                height: 600,
                child: NotesPane(
                  readingMode: false,
                  onToggleMode: () {},
                  badge: null,
                  onOpenReference: (osis) => opened = osis,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('note-row-0')),
          matching: find.text('1Mo 1,1'),
        ),
        findsOneWidget,
        reason: 'the reference owns the compact row',
      );
      expect(find.byKey(const Key('note-edit-0')), findsNothing);
      await tester.tap(find.byKey(const Key('note-row-0')));
      await tester.pumpAndSettle();
      expect(opened, 'Gen.1.1');
      await tester.longPress(find.byKey(const Key('note-row-0')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('mark-text')),
        findsOneWidget,
        reason: 'long-press opens the note popup',
      );
    },
  );

  testWidgets('desk history: back, forward, and the dropdown', (tester) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);

    String label() =>
        tester.widget<Text>(find.byKey(const Key('current-position'))).data!;
    Future<void> settleJump() async {
      for (var i = 0; i < 3; i++) {
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      }
      await _settleLayouts(tester);
      await tester.pumpAndSettle();
    }

    expect(
      tester.widget<IconButton>(find.byKey(const Key('nav-back'))).onPressed,
      isNull,
      reason: 'nothing to go back to yet',
    );

    await _selectRef(tester, book: 'Gen', chapter: 3);
    await _selectRef(tester, book: 'Exod', chapter: 1);
    await settleJump();
    expect(label(), '2. Mose 1');

    await tester.tap(find.byKey(const Key('nav-back')));
    await settleJump();
    expect(label(), '1. Mose 3');

    await tester.tap(find.byKey(const Key('nav-back')));
    await settleJump();
    expect(label(), '1. Mose 1');
    expect(
      tester.widget<IconButton>(find.byKey(const Key('nav-back'))).onPressed,
      isNull,
      reason: 'at the oldest entry',
    );

    await tester.tap(find.byKey(const Key('nav-forward')));
    await settleJump();
    expect(label(), '1. Mose 3');

    await tester.tap(find.byKey(const Key('nav-history')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2Mo 1,1').last);
    await settleJump();
    expect(label(), '2. Mose 1');
  });

  /// An iPhone-like viewport: too narrow for the wide pane chrome, with
  /// status-bar/notch and home-indicator insets.
  void notchedPhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(
      left: 0,
      top: 59,
      right: 0,
      bottom: 34,
    );
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
  }

  testWidgets('phone-width panes collapse chrome into the overflow menu', (
    tester,
  ) async {
    _freshUserStore();
    notchedPhoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    // No overflow errors were thrown (pumpWidget rethrows them), and the
    // wide-chrome widgets gave way to the compact form.
    expect(find.byKey(const Key('pane-menu')), findsOneWidget);
    expect(find.byKey(const Key('module-select')), findsNothing);
    expect(find.byKey(const Key('link-select')), findsNothing);
    expect(find.byKey(const Key('current-position')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pane-menu')));
    await tester.pumpAndSettle();
    expect(
      find.text('Fixtur Deutsch'),
      findsOneWidget,
      reason: 'module switching lives in the menu',
    );
    expect(find.byKey(const Key('menu-unlinked')), findsOneWidget);
  });

  testWidgets('reading mode stays clear of the status bar inset', (
    tester,
  ) async {
    _freshUserStore();
    notchedPhoneViewport(tester);
    await prefs.setBool('readingMode', true);
    addTearDown(() => prefs.setBool('readingMode', false));
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    final top = tester.getTopLeft(find.byKey(const Key('vertical-reader'))).dy;
    expect(
      top,
      greaterThanOrEqualTo(59),
      reason: 'without chrome the text must not slide under the notch',
    );
  });

  testWidgets('a jump heads the first column with its target', (tester) async {
    // ADR 0028, amended: a jump is a new start. The columns are counted
    // anew from the target, so its heading stands at the top of the
    // first column and the text after it keeps its headings with their
    // lines — instead of landing wherever the old count put the column
    // that holds the target, a heading at its foot as often as not.
    _freshUserStore();
    // Short columns: every chapter spans more than one.
    tester.view.physicalSize = const Size(1200, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    ColumnRow firstRow() => tester
        .widget<TypesetColumn>(find.byType(TypesetColumn).first)
        .rows
        .first;
    // Far forward first, then back: the targets lie behind the place
    // the columns were last counted from.
    for (final (book, chapter, heading) in [
      ('Josh', 1, 'Josua 1'),
      ('Exod', 3, '2. Mose 3'),
      ('Exod', 2, '2. Mose 2'),
      ('Gen', 3, '1. Mose 3'),
      ('Gen', 2, '1. Mose 2'),
    ]) {
      await _selectRef(tester, book: book, chapter: chapter);
      await _settleLayouts(tester);
      await _settle(tester, () {
        final row = firstRow();
        return row is HeadingRow && row.text == heading;
      });
      expect(
        tester
            .widget<Text>(find.byKey(const Key('current-position')).first)
            .data,
        startsWith(heading),
      );
    }
    // A verse inside a chapter heads the column with its line.
    final exodus2 = contents(moduleCode: 'FixDe')
        .indexWhere((c) => c.bookOsis == 'Exod' && c.chapter == 2);
    await _selectRef(tester, book: 'Exod', chapter: 2, verse: 5);
    await _settle(tester, () {
      final row = firstRow();
      return row is TextRow &&
          row.chapter == exodus2 &&
          row.line.runs.any((r) => r.verse == 5);
    });
  });

  testWidgets('a desk switched back to shows the verse it was left at', (
    tester,
  ) async {
    // The stored position names a verse; restoring it used to stop at
    // the chapter's first line.
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    final exodus2 = contents(moduleCode: 'FixDe')
        .indexWhere((c) => c.bookOsis == 'Exod' && c.chapter == 2);
    bool atVerse(int verse) {
      final columns = find.byType(TypesetColumn);
      if (columns.evaluate().isEmpty) return false;
      final rows = tester.widget<TypesetColumn>(columns.first).rows;
      if (rows.isEmpty) return false;
      final row = rows.first;
      return row is TextRow &&
          row.chapter == exodus2 &&
          row.line.runs.any((r) => r.verse == verse);
    }

    await _selectRef(tester, book: 'Exod', chapter: 2, verse: 5);
    await _settle(tester, () => atVerse(5));
    // Let the position rest and reach the store.
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-new')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    expect(atVerse(5), isFalse, reason: 'the new desk starts at its own place');

    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-item-Desk 1')));
    await tester.pumpAndSettle();
    await _settle(tester, () => atVerse(5));
    expect(
      tester.widget<Text>(find.byKey(const Key('current-position')).first).data,
      startsWith('2. Mose 2'),
    );
  });

  testWidgets('on a phone, a desk switched back to shows its verse too', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    // Where the chapter's heading stands in the list: scrolled above the
    // view's top when the view shows a verse further down.
    double? headingTop() {
      final heading = find.byWidgetPredicate(
        (w) => w is ChapterHeading && w.text == '2. Mose 2',
      );
      if (heading.evaluate().isEmpty) return null;
      return tester.getTopLeft(heading.first).dy -
          tester.getTopLeft(find.byKey(const Key('vertical-reader'))).dy;
    }

    await _selectRef(tester, book: 'Exod', chapter: 2);
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    final atStart = headingTop();
    expect(atStart, isNotNull);
    await _selectRef(tester, book: 'Exod', chapter: 2, verse: 5);
    await tester.pumpAndSettle();
    final left = headingTop();
    expect(
      left == null || left < atStart! - 40,
      isTrue,
      reason: 'verse 5 stands lower in the chapter: $left vs $atStart',
    );
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-new')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-item-Desk 1')));
    await tester.pumpAndSettle();
    // The view returns to the verse that stood at its top, from that
    // verse's first line: the same place or a few lines above it, and
    // nowhere near the chapter's start.
    await _settle(tester, () {
      final now = headingTop();
      if (left == null) return now == null;
      return now != null &&
          now >= left - 3 &&
          now <= left + 90 &&
          now < atStart! - 40;
    });
  });

  testWidgets('the library tab renames a text, and the views follow', (
    tester,
  ) async {
    // ADR 0039: the reader's own name for a module; its code stays.
    _freshUserStore();
    _desktopViewport(tester);
    addTearDown(() {
      renameModule(moduleCode: 'FixDe', title: '');
      libraryRevision.value++;
    });
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    expect(find.text('Fixtur Deutsch'), findsWidgets);
    await tester.tap(find.byKey(const Key('open-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-tab-library')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('library-rename-FixDe')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('library-rename-field')),
      'Meine Bibel',
    );
    await tester.tap(find.byKey(const Key('library-rename-save')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('library-item-FixDe')),
        matching: find.text('Meine Bibel'),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('FixDe · Fixtur Deutsch'),
      findsOneWidget,
      reason: "the code and the source's title stay visible",
    );
    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    expect(find.text('Meine Bibel'), findsWidgets, reason: 'the view header');
    expect(find.text('Fixtur Deutsch'), findsNothing);

    // An empty name returns to the source's title.
    await tester.tap(find.byKey(const Key('open-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-tab-library')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('library-rename-FixDe')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('library-rename-field')), '');
    await tester.tap(find.byKey(const Key('library-rename-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    expect(find.text('Fixtur Deutsch'), findsWidgets);
  });

  testWidgets('a view whose text is deleted says so and takes it back', (
    tester,
  ) async {
    // ADR 0039, amended: a module leaves the library with all its
    // content; a view that showed it keeps naming it and says that it
    // is missing — it took another text once, which rewrote the desk
    // on every synced device — and shows it again when the file is
    // imported again.
    _freshUserStore();
    _desktopViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('module-select')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Testbibel mit Strongs').last);
    await _settleLayouts(tester);
    expect(find.text('Testbibel mit Strongs'), findsWidgets);

    await tester.tap(find.byKey(const Key('open-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-tab-library')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('library-delete-KjvTest')));
    await tester.tap(find.byKey(const Key('library-delete-KjvTest')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your notes and markings stay'), findsOneWidget);
    await tester.tap(find.byKey(const Key('library-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-item-KjvTest')), findsNothing);
    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    expect(find.text('Testbibel mit Strongs'), findsNothing);
    expect([for (final m in modules()) m.code], isNot(contains('KjvTest')));
    final missing = find.byKey(const Key('module-missing'));
    expect(missing, findsOneWidget);
    expect(tester.widget<Text>(missing).data, contains('KjvTest'));
    expect(find.byType(TypesetColumn), findsNothing);
    final registry = DeskRegistry.decode(userGet(key: 'desks')!)!;
    final key = 'desk/${registry.desks.first.id}';
    await tester.pump(const Duration(seconds: 1));
    expect(userGet(key: key), contains('"module":"KjvTest"'));

    // The file comes back, for the reader and for the tests that
    // follow: the view shows its text again, unasked.
    await tester.runAsync(
      () => importSwordFile(path: 'test/fixtures/bible.sword.zip'),
    );
    libraryRevision.value++;
    await tester.pump();
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    expect(find.byKey(const Key('module-missing')), findsNothing);
    expect(find.text('Testbibel mit Strongs'), findsWidgets);
    expect(userGet(key: key), contains('"module":"KjvTest"'));
  });

  testWidgets('the library tab deletes a reading plan', (tester) async {
    _freshUserStore();
    _desktopViewport(tester);
    final planFile = File('${tempDir.path}/plan-delete.json')
      ..writeAsStringSync(
        jsonEncode({
          'name': 'Wegplan',
          'source': '',
          'days': [
            [
              {'label': 'Erster Tag', 'osis': 'Gen.1'},
            ],
          ],
        }),
      );
    addTearDown(() => planFile.deleteSync());
    await tester.runAsync(() => importPlanFile(path: planFile.path));
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('open-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-tab-library')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('library-delete-plan-Wegplan')),
    );
    await tester.tap(find.byKey(const Key('library-delete-plan-Wegplan')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('library-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-item-plan-Wegplan')), findsNothing);
    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wegplan'), findsNothing);
  });

  testWidgets('toggling chrome keeps the reading position', (tester) async {
    // ADR 0028 as amended: the app bar and pane header take their own
    // space, so the columns re-chunk on a toggle — but the anchor keeps
    // the first visible verse where it was.
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = SettingsController(prefs);
    addTearDown(() => settings.setReadingMode(false));
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    expect(find.byType(AppBar), findsOneWidget);
    // Page forward twice so the anchor sits inside the chapter, where a
    // re-chunk from the chapter start would land it mid-column.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    String? firstLine() {
      final column = tester.widget<TypesetColumn>(
        find.byType(TypesetColumn).first,
      );
      final row = column.rows.first;
      return row is TextRow
          ? row.line.runs.map((r) => r.text).join()
          : (row as HeadingRow).text;
    }

    final before = tester.widget<TypesetColumn>(
      find.byType(TypesetColumn).first,
    );
    final firstBefore = firstLine();
    final positionBefore = tester
        .widget<Text>(find.byKey(const Key('current-position')).first)
        .data;

    settings.setReadingMode(true);
    await tester.pumpAndSettle();
    expect(
      find.byType(AppBar),
      findsNothing,
      reason: 'reading mode hides chrome',
    );
    final after = tester.widget<TypesetColumn>(
      find.byType(TypesetColumn).first,
    );
    expect(
      after.rowCount,
      greaterThan(before.rowCount),
      reason: 'without chrome the column holds more lines',
    );
    // ADR 0028 as amended on 2026-10-17: the origin may settle a few rows
    // earlier so a heading keeps its lines; the line stays in the first
    // column.
    List<String> firstColumn() => tester
        .widget<TypesetColumn>(find.byType(TypesetColumn).first)
        .rows
        .map(
          (row) => row is TextRow
              ? row.line.runs.map((r) => r.text).join()
              : (row as HeadingRow).text,
        )
        .toList();
    expect(
      firstColumn(),
      contains(firstBefore),
      reason: 'the line at the top left stays in the first column',
    );
    expect(firstColumn().indexOf(firstBefore!), lessThan(before.rowCount ~/ 2));
    // The header hides with the chrome, so the position is read back
    // after chrome returns.
    settings.setReadingMode(false);
    await tester.pumpAndSettle();
    final back = tester.widget<TypesetColumn>(find.byType(TypesetColumn).first);
    expect(back.rowCount, before.rowCount);
    expect(firstColumn(), contains(firstBefore));
    expect(
      tester
          .widget<Text>(find.byKey(const Key('current-position')).first)
          .data!
          .split(',')
          .first,
      positionBefore!.split(',').first,
      reason: 'the reading position stays in its chapter over the round trip',
    );
  });

  testWidgets('the keyboard follows the last view acted in', (tester) async {
    // ADR 0028: two text views; a pointer down in the second makes it the
    // arrow keys' target, the first keeps its position.
    _freshUserStore();
    // Two panes of two columns each (column mode needs >= 880 px a pane).
    tester.view.physicalSize = const Size(2000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // The pointer down below is a tap on the text, which toggles reading
    // mode — a persisted setting, reset for the tests that follow.
    final settings = SettingsController(prefs);
    addTearDown(() => settings.setReadingMode(false));
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text view'));
    await _settleLayouts(tester);
    expect(find.byKey(const ValueKey('columns-active')), findsNWidgets(2));
    expect(
      find.byType(Scrollbar),
      findsNothing,
      reason: 'the reader draws no scrollbars',
    );
    // The tap below toggles reading mode, which re-lays the panes and
    // their scroll controllers (chrome takes its space, ADR 0028 as
    // amended): read offsets fresh at each step.
    double offsetOf(int index) => tester
        .widget<ListView>(find.byType(ListView).at(index))
        .controller!
        .offset;

    // Act in the second view (a pointer down, released) and page.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('columns-active')).at(1)),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    final firstStart = offsetOf(0);
    final secondStart = offsetOf(1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      offsetOf(1),
      greaterThan(secondStart),
      reason: 'the view acted in pages',
    );
    expect(offsetOf(0), firstStart, reason: 'the other view stays');
  });

  testWidgets('the first arrow press pages after a toolbar click', (
    tester,
  ) async {
    // ADR 0028: focus parked on a toolbar button, or dropped to nowhere
    // after a menu, must not swallow the first arrow press.
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    const stride = 432.0; // 400px column + 2 em (32px) gap
    double offset() =>
        tester.widget<ListView>(find.byType(ListView).first).controller!.offset;

    // A toolbar button takes the focus, as a click does on desktop.
    final icon = tester.element(
      find
          .descendant(of: find.byType(AppBar), matching: find.byType(Icon))
          .first,
    );
    Focus.of(icon).requestFocus();
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('reader-pane'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(offset(), moreOrLessEquals(stride, epsilon: 1));
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'reader-pane');

    // Focus dropped to nowhere: the view takes it back by itself.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(offset(), moreOrLessEquals(2 * stride, epsilon: 1));
  });

  testWidgets('arrow keys page the columns one at a time', (tester) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1200, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    const stride = 432.0; // 400px column + 2 em (32px) gap
    final list = tester.widget<ListView>(find.byType(ListView).first);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(list.controller!.offset, moreOrLessEquals(stride, epsilon: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(list.controller!.offset, moreOrLessEquals(2 * stride, epsilon: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(list.controller!.offset, moreOrLessEquals(stride, epsilon: 1));
  });

  testWidgets('drop targets omit the dragged pane\'s own position', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text view'));
    await _settleLayouts(tester);

    // Drag the second (rightmost) pane: dropping it at the boundary on
    // either side of itself would recreate the current layout.
    final handle = tester.getCenter(find.byIcon(Icons.drag_indicator).last);
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    expect(
      find.byKey(const Key('drop-column-1')),
      findsNothing,
      reason: 'the middle boundary is a no-op for the dragged pane',
    );
    expect(
      find.byKey(const Key('drop-column-2')),
      findsNothing,
      reason: 'so is the boundary right of it',
    );
    expect(
      find.byKey(const Key('drop-column-0')),
      findsOneWidget,
      reason: 'moving to the far left changes the order',
    );
    expect(
      find.byKey(const Key('drop-stack-1-0')),
      findsNothing,
      reason: 'its own stack position is a no-op',
    );
    expect(find.byKey(const Key('drop-stack-0-0')), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('desks: create, switch, rename, and delete', (tester) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    String label() =>
        tester.widget<Text>(find.byKey(const Key('current-position'))).data!;

    // A second desk starts fresh; give it its own position.
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-new')));
    await tester.pumpAndSettle();
    await _settleLayouts(tester);
    await _selectRef(tester, book: 'Exod', chapter: 2);
    await _settle(tester, () => label() == '2. Mose 2');

    // Switching desks restores each desk's own position.
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-item-Desk 1')));
    await tester.pumpAndSettle();
    await _settle(tester, () => label() == '1. Mose 1');
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-item-Desk 2')));
    await tester.pumpAndSettle();
    await _settle(tester, () => label() == '2. Mose 2');

    // Rename the current desk.
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('desk-name-field')), 'Study');
    await tester.tap(find.byKey(const Key('desk-rename-confirm')));
    await tester.pumpAndSettle();

    // Delete it: back on Desk 1, Study is gone.
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Study'), findsOneWidget);
    final study = DeskRegistry.decode(userGet(key: 'desks')!)!.desks
        .firstWhere((d) => d.name == 'Study')
        .id;
    expect(userGet(key: 'desk/$study'), isNotEmpty);
    await tester.tap(find.byKey(const Key('desk-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('desk-delete-confirm')));
    await tester.pumpAndSettle();
    await _settle(tester, () => label() == '1. Mose 1');
    await tester.tap(find.byKey(const Key('desk-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Study'), findsNothing);
    // The deleted desk's layout is emptied and stays so: that marks it
    // as deleted for the other devices (ADR 0014, amended).
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(userGet(key: 'desk/$study'), '');
  });

  testWidgets('the legacy single layout migrates into Desk 1', (tester) async {
    _freshUserStore();
    _phoneViewport(tester);
    final legacy = LayoutModel([
      PaneColumn(
        panes: [
          PaneSpec(kind: PaneKind.text, module: 'FixDe', anchor: 'Exod.2.1'),
        ],
      ),
    ])..ensureBadges();
    userSet(key: 'layout', value: legacy.encode());
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await _settle(
      tester,
      () =>
          tester.widget<Text>(find.byKey(const Key('current-position'))).data ==
          '2. Mose 2',
    );
    expect(
      DeskRegistry.decode(userGet(key: 'desks')!),
      isNotNull,
      reason: 'the registry now exists with the migrated desk',
    );
  });

  testWidgets('a desk arranged on one device appears on the second', (
    tester,
  ) async {
    _phoneViewport(tester);
    final folder = Directory.systemTemp.createTempSync('gramma-syncdir');

    // Device A: sync into the folder, read at 2. Mose 1. (Not the last
    // fixture chapter: that cannot sit at the viewport top, so its label
    // would never stabilize.)
    _freshUserStore();
    configureSync(dir: folder.path);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await _selectRef(tester, book: 'Exod', chapter: 1);
    await _settle(
      tester,
      () =>
          tester.widget<Text>(find.byKey(const Key('current-position'))).data ==
          '2. Mose 1',
    );

    // Device B: a fresh store pointed at the same folder.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    _freshUserStore();
    configureSync(dir: folder.path);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await _settle(
      tester,
      () =>
          tester.widget<Text>(find.byKey(const Key('current-position'))).data ==
          '2. Mose 1',
    );
  });

  // "Continue on another device" (ADR 0014) held only for an app started
  // anew: a running one pulled the desk on its return to the foreground
  // and left its text where it was.
  testWidgets('a running app takes up the place read to on another device', (
    tester,
  ) async {
    _phoneViewport(tester);
    final folder = Directory.systemTemp.createTempSync('gramma-syncdir');
    final stores = Directory.systemTemp.createTempSync('gramma-two');
    void device(String name) {
      openUserStore(path: '${stores.path}/$name.db');
      Annotations.invalidate();
      configureSync(dir: folder.path);
    }

    device('a');
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    String? title() =>
        tester.widget<Text>(find.byKey(const Key('current-position'))).data;
    final registry = DeskRegistry.decode(userGet(key: 'desks')!)!;
    final key = 'desk/${registry.desks.first.id}';
    String? anchor() =>
        RegExp(r'"anchor":"([^"]*)"').firstMatch(userGet(key: key)!)?.group(1);

    // A place as a device writes it: read from the text standing there.
    // (Not in the fixture's last chapters: at the text's end the list
    // cannot stand where it is sent.)
    await _selectRef(tester, book: 'Exod', chapter: 1, verse: 5);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final place = anchor()!;
    expect(place, startsWith('Exod.1.'));
    expect(place, isNot('Exod.1.1'));
    final heading = find.byWidgetPredicate(
      (w) => w is ChapterHeading && w.text == '2. Mose 1',
    );
    double? headingTop() => heading.evaluate().isEmpty
        ? null
        : tester.getTopLeft(heading.first).dy -
              tester.getTopLeft(find.byKey(const Key('vertical-reader'))).dy;
    final there = headingTop();
    await _selectRef(tester, book: 'Gen', chapter: 1);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(title(), '1. Mose 1');
    expect(anchor(), startsWith('Gen.1'));

    // The other device reads on in the same desk, to that place.
    device('b');
    syncNow();
    userSet(
      key: key,
      value: userGet(key: key)!
          .replaceAll(RegExp(r'"anchor":"[^"]*"'), '"anchor":"$place"'),
    );

    // Back on the first, which was running all the while.
    device('a');
    expect(anchor(), startsWith('Gen.1'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester, () => title() == '2. Mose 1');
    await _settleLayouts(tester);
    await tester.pumpAndSettle();
    // A place names a verse, not a line: the view stands on the first
    // line that reads as that verse, at most the verse's own lines
    // above where the other device stood.
    final landed = headingTop();
    expect(landed, isNotNull);
    expect(landed! - there!, inInclusiveRange(0, 80));
    // What it writes from here on is the place it took up: the text
    // does not creep with every change of device.
    await tester.pump(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(anchor(), place);
  });

  // A desk that names a module this device does not hold — synced from
  // another, or deleted here — took the next one and wrote that into
  // the desk, and so onto every device.
  testWidgets('a text that is not on this device is named and kept', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.pump(const Duration(seconds: 1));
    final registry = DeskRegistry.decode(userGet(key: 'desks')!)!;
    final key = 'desk/${registry.desks.first.id}';
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    userSet(
      key: key,
      value: userGet(key: key)!
          .replaceAll('"module":"FixDe"', '"module":"Fehlt"')
          .replaceAll(RegExp(r'"anchor":"[^"]*"'), '"anchor":"Exod.2.5"'),
    );
    expect(userGet(key: key), contains('"module":"Fehlt"'));

    await tester.pumpWidget(
      GrammaApp(key: UniqueKey(), settings: SettingsController(prefs)),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final missing = find.byKey(const Key('module-missing'));
    expect(missing, findsOneWidget);
    expect(tester.widget<Text>(missing).data, contains('Fehlt'));
    expect(find.byType(TypesetChapter), findsNothing);
    // Nothing is written over the desk: not with the position's rest,
    // not when the app is left.
    await tester.pump(const Duration(seconds: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(userGet(key: key), contains('"module":"Fehlt"'));
    expect(userGet(key: key), contains('"anchor":"Exod.2.5"'));

    // The reader may choose a text that is here; it opens at the place.
    await tester.tap(find.byKey(const Key('module-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixtur Deutsch').last);
    await tester.pumpAndSettle();
    await _settle(
      tester,
      () =>
          tester.widget<Text>(find.byKey(const Key('current-position'))).data ==
          '2. Mose 2',
    );
    expect(find.byKey(const Key('module-missing')), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(userGet(key: key), contains('"module":"FixDe"'));
  });

  testWidgets('a commentary that is not on this device is named and kept', (
    tester,
  ) async {
    _freshUserStore();
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-commentary')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final registry = DeskRegistry.decode(userGet(key: 'desks')!)!;
    final key = 'desk/${registry.desks.first.id}';
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final stored = userGet(key: key)!;
    final renamed = stored.replaceAllMapped(
      RegExp(r'("kind":"commentary","module":")[^"]*"'),
      (m) => '${m[1]}Fehlt"',
    );
    expect(renamed, isNot(stored));
    userSet(key: key, value: renamed);

    await tester.pumpWidget(
      GrammaApp(key: UniqueKey(), settings: SettingsController(prefs)),
    );
    await _settleLayouts(tester);
    final missing = find.byKey(const Key('module-missing'));
    expect(missing, findsOneWidget);
    expect(tester.widget<Text>(missing).data, contains('Fehlt'));
    // The text beside it is untouched, and so is the desk.
    expect(find.byType(TypesetColumn), findsWidgets);
    await tester.pump(const Duration(seconds: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(userGet(key: key), contains('"module":"Fehlt"'));
  });

  // The desk list is one key, and the list written last wins as a whole
  // (ADR 0014). A device that had run before it was connected brought a
  // list of its own: whichever was the newer replaced the other, and
  // the desks it did not name vanished from every device's menu.
  group('desk lists of two devices', () {
    late Directory folder;
    late Directory stores;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('gramma-syncdir');
      stores = Directory.systemTemp.createTempSync('gramma-two');
    });
    void device(String name, {bool synced = true}) {
      openUserStore(path: '${stores.path}/$name.db');
      if (synced) configureSync(dir: folder.path);
    }

    void arrange(List<(String, String)> desks) {
      for (final (id, _) in desks) {
        userSet(key: 'desk/$id', value: '{"layout-of":"$id"}');
      }
      userSet(
        key: 'desks',
        value: DeskRegistry([
          for (final (id, name) in desks) DeskInfo(id: id, name: name),
        ]).encode(),
      );
    }

    List<String> list() => [
      for (final d in DeskRegistry.decode(userGet(key: 'desks')!)!.desks)
        '${d.id}:${d.name}',
    ];
    Future<void> later() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    test(
      'a device joining with the newer list keeps the others\' desks',
      () async {
        device('a');
        arrange([('a1', 'Studium'), ('a2', 'Andacht')]);
        await later();
        device('b', synced: false);
        arrange([('b1', 'Schreibtisch 1')]);
        await later();
        device('b');
        syncNowKeepingDesks();
        device('a');
        syncNowKeepingDesks();
        expect(list(), ['b1:Schreibtisch 1', 'a1:Studium', 'a2:Andacht']);
        device('b');
        syncNowKeepingDesks();
        expect(list(), ['b1:Schreibtisch 1', 'a1:Studium', 'a2:Andacht']);
        device('a');
        expect(syncNowKeepingDesks(), isEmpty, reason: 'settled');
      },
    );

    test('a device joining with the older list keeps its own desks', () async {
      device('b', synced: false);
      arrange([('b1', 'Unterwegs')]);
      await later();
      device('a');
      arrange([('a1', 'Studium')]);
      await later();
      device('b');
      syncNowKeepingDesks();
      expect(list(), ['a1:Studium', 'b1:Unterwegs']);
      device('a');
      syncNowKeepingDesks();
      expect(list(), ['a1:Studium', 'b1:Unterwegs']);
    });

    test('desks of the same name are told apart', () async {
      device('b', synced: false);
      arrange([('b1', 'Schreibtisch 1')]);
      await later();
      device('a');
      arrange([('a1', 'Schreibtisch 1'), ('a2', 'Schreibtisch 1 (2)')]);
      await later();
      device('b');
      syncNowKeepingDesks();
      expect(list(), [
        'a1:Schreibtisch 1',
        'a2:Schreibtisch 1 (2)',
        'b1:Schreibtisch 1 (3)',
      ]);
    });

    test('a deleted desk stays deleted', () async {
      device('a');
      arrange([('x', 'Studium'), ('y', 'Andacht')]);
      device('b');
      syncNowKeepingDesks();
      expect(list(), ['x:Studium', 'y:Andacht']);
      await later();
      device('a');
      deleteDesk(DeskRegistry.decode(userGet(key: 'desks')!)!, 'y');
      expect(list(), ['x:Studium']);
      device('b');
      syncNowKeepingDesks();
      expect(list(), ['x:Studium']);
      device('a');
      syncNowKeepingDesks();
      expect(list(), ['x:Studium']);
    });

    test('a renamed and reordered list is taken as it is', () async {
      device('a');
      arrange([('x', 'Studium'), ('y', 'Andacht')]);
      device('b');
      syncNowKeepingDesks();
      await later();
      device('a');
      arrange([('y', 'Abend'), ('x', 'Studium')]);
      device('b');
      expect(syncNowKeepingDesks(), contains('desks'));
      expect(list(), ['y:Abend', 'x:Studium']);
    });
  });

  _documentImportTests();

  testWidgets('reading plans import as JSON and land in the tools menu', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    // With no plan imported, the tools menu offers none.
    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tool-search')), findsOneWidget);
    expect(find.byKey(const Key('tool-plan-0')), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // Import a plan (ADR 0025) and start the app fresh — plan
    // discovery is part of startup, synchronous from the library.
    final planFile = File('${Directory.systemTemp.path}/gramma-test-plan.json');
    planFile.writeAsStringSync(
      jsonEncode({
        'name': 'Testplan',
        'source': 'zwei Tage',
        'days': [
          [
            {'label': 'Erster Tag', 'osis': 'Gen.1'},
          ],
          [
            {'label': 'Zweiter Tag', 'osis': 'Gen.1'},
          ],
        ],
      }),
    );
    addTearDown(() => planFile.deleteSync());
    // The bridge call is real async — run it outside the test's
    // fake-async zone, like the setUpAll imports.
    final imported = await tester.runAsync(
      () => importPlanFile(path: planFile.path),
    );
    expect((imported!.name, imported.days.toInt()), ('Testplan', 2));

    // Tear the tree down so the reader starts fresh — plan discovery
    // is part of startup.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tool-plan-0')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('plan-title'))).data,
      startsWith('Testplan — Day'),
    );
    await tester.tap(find.byKey(const Key('plan-ref-0')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('plan-title')),
      findsNothing,
      reason: 'opening a reading closes the popup',
    );
    final back = tester.widget<IconButton>(
      find.byKey(const Key('nav-back')).first,
    );
    expect(
      back.onPressed,
      isNotNull,
      reason: 'the plan jump entered the desk history',
    );
  });

  testWidgets('"p" toggles the reading plan', (tester) async {
    _freshUserStore();
    _desktopViewport(tester);
    final planFile = File('${tempDir.path}/plan-toggle.json')
      ..writeAsStringSync(
        jsonEncode({
          'name': 'Toggleplan',
          'source': '',
          'days': [
            [
              {'label': 'Erster Tag', 'osis': 'Gen.1'},
            ],
          ],
        }),
      );
    addTearDown(() => planFile.deleteSync());
    await tester.runAsync(() => importPlanFile(path: planFile.path));
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plan-title')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('plan-title')),
      findsNothing,
      reason: 'the key that opened the plan closes it',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plan-title')), findsOneWidget);
  });

  testWidgets('a plan jump reports its verse once the layout arrives', (
    tester,
  ) async {
    // A plan sends the view to a chapter, no verse; the column it lands
    // on may head in a chapter not typeset yet, so the head's verse is
    // unknown at first. The footnotes view following the range must not
    // list the whole chapter for good: the anchor gains its verse when
    // the layout comes in.
    _freshUserStore();
    // Columns of a few lines, so a far chapter is not laid out before
    // the jump.
    tester.view.physicalSize = const Size(1200, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final planFile = File('${tempDir.path}/plan-josua.json')
      ..writeAsStringSync(
        jsonEncode({
          'name': 'Josuaplan',
          'source': '',
          'days': [
            [
              {'label': 'Josua 1', 'osis': 'Josh.1'},
            ],
          ],
        }),
      );
    addTearDown(() => planFile.deleteSync());
    await tester.runAsync(() => importPlanFile(path: planFile.path));
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settle(
      tester,
      () => _found(find.byKey(const ValueKey('columns-active'))),
    );
    await tester.tap(find.byKey(const Key('add-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Footnotes view'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Josuaplan').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan-ref-0')));
    await tester.pumpAndSettle();
    await _settle(tester, () {
      final pane = tester.widget<FootnotesPane>(find.byType(FootnotesPane));
      return pane.followedAnchor?.split('.').length == 3 &&
          pane.followedAnchorEnd?.split('.').length == 3;
    });
  });

  testWidgets('switching the typeface re-typesets the reader', (tester) async {
    _freshUserStore();
    _phoneViewport(tester);
    final settings = SettingsController(prefs);
    addTearDown(() => settings.setFontFamily('GentiumBookPlus'));
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('open-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change-font')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('font-GentiumPlus')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('font-confirm')));
      // The apply loads the font asset asynchronously.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(settings.fontFamily, 'GentiumPlus');
    await tester.pageBack();
    await tester.pumpAndSettle();
    // The reader re-measures with the new metrics and keeps reading.
    await _settleLayouts(tester);
    expect(find.text('1. Mose 1'), findsWidgets);
  });

  /// Global tap point of the [nth] note marker of [chapter] inside the
  /// matching visible TypesetChapter, from the deterministic layout.
  Future<Offset> markerPoint(
    WidgetTester tester,
    int chapter, {
    int nth = 0,
  }) async {
    final layout = await tester.runAsync(
      () => layoutChapter(
        moduleCode: 'FixDe',
        bookOsis: 'Gen',
        chapter: chapter,
        measureEms: 25,
      ),
    );
    final markers = <(int, RunView)>[];
    for (var i = 0; i < layout!.lines.length; i++) {
      for (final run in layout.lines[i].runs) {
        if (run.noteMarker) markers.add((i, run));
      }
    }
    final (lineIndex, run) = markers[nth];
    // Pick the painted chapter whose height matches this layout.
    for (final element in find.byType(TypesetChapter).evaluate()) {
      final widget = element.widget as TypesetChapter;
      if (widget.layout.lines.length != layout.lines.length) continue;
      final rect = tester.getRect(find.byWidget(widget, skipOffstage: false));
      final scale = rect.width / layout.measureUnits;
      final lineHeight = scale * layout.unitsPerEm * 1.5;
      return rect.topLeft +
          Offset(
            (run.x + run.width / 2) * scale,
            (lineIndex + 0.5) * lineHeight,
          );
    }
    fail('chapter $chapter not painted');
  }

  testWidgets('note markers are active: popup, in-popup navigation, jump', (
    tester,
  ) async {
    _freshUserStore();
    _phoneViewport(tester);
    final settings = SettingsController(prefs);
    await tester.pumpWidget(GrammaApp(settings: settings));
    await _settleLayouts(tester);

    // Tapping the marker opens the note; reading mode must not toggle.
    await tester.tapAt(await markerPoint(tester, 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('Anmerkung Alpha'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('note-title'))).data,
      startsWith('Footnotes · '),
      reason: "the popup lists the chapter's footnotes (ADR 0028)",
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('note-body')),
        matching: find.textContaining('Anmerkung Alpha'),
        matchRoot: true,
      ),
      findsOneWidget,
      reason: 'the tapped note is the selected entry',
    );
    expect(settings.readingMode, isFalse);
    await tester.tap(find.byKey(const Key('note-close')));
    await tester.pumpAndSettle();

    // The Beta note carries a reference: navigate it inside the popup.
    await _selectRef(tester, book: 'Gen', chapter: 3);
    await _settleLayouts(tester);
    await tester.tapAt(await markerPoint(tester, 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('Anmerkung Beta'), findsOneWidget);

    TapGestureRecognizer? recognizer;
    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      rich.text.visitChildren((span) {
        if (span is TextSpan &&
            span.text == 'Kap. 1,1' &&
            span.recognizer is TapGestureRecognizer) {
          recognizer = span.recognizer as TapGestureRecognizer;
          return false;
        }
        return true;
      });
      if (recognizer != null) break;
    }
    recognizer!.onTap!();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Am Anfang schuf Gott'),
      findsOneWidget,
      reason: 'the passage page shows inside the same popup',
    );
    await tester.tap(find.byKey(const Key('note-back')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Anmerkung Beta'),
      findsOneWidget,
      reason: 'back returns to the note page',
    );

    // Open from the passage page jumps the reading view.
    recognizer!.onTap!();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note-open')));
    await _settle(
      tester,
      () =>
          tester.widget<Text>(find.byKey(const Key('current-position'))).data ==
          '1. Mose 1',
    );

    // A plain word tap still toggles reading mode.
    await tester.tapAt(await markerPoint(tester, 1) + const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(settings.readingMode, isTrue);
    settings.setReadingMode(false);
  });

  testWidgets('wide screens get settings as a floating dialog', (tester) async {
    _freshUserStore();
    _desktopViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    await tester.tap(find.byKey(const Key('open-settings')));
    await tester.pumpAndSettle();
    expect(
      find.byType(Dialog),
      findsOneWidget,
      reason: 'no full-screen route on a desktop viewport',
    );
    await tester.tap(find.byKey(const Key('settings-close')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('corrupted pane weights restore to a usable desk', (
    tester,
  ) async {
    _freshUserStore();
    final broken = LayoutModel([
      PaneColumn(
        panes: [PaneSpec(kind: PaneKind.text, module: 'FixDe')],
        weight: -0.4,
      ),
      PaneColumn(
        panes: [PaneSpec(kind: PaneKind.text, module: 'FixDe')],
      ),
    ]);
    final desk = DeskInfo(id: 'dtest', name: 'Desk 1');
    userSet(key: 'desks', value: DeskRegistry([desk]).encode());
    userSet(key: 'desk/dtest', value: broken.encode());
    _desktopViewport(tester);
    await tester.pumpWidget(GrammaApp(settings: SettingsController(prefs)));
    await _settleLayouts(tester);
    expect(find.byType(ReaderPane), findsNWidgets(2));
    for (final pane in find.byType(ReaderPane).evaluate()) {
      expect(
        pane.size!.width,
        greaterThan(100),
        reason: 'no pane may be squeezed off the desk on restore',
      );
    }
  });
}

/// A one-page PDF with Helvetica text, built by hand (ADR 0029 fixture).
String _tinyPdf(String heading, List<String> lines) {
  final ops = StringBuffer()
    ..write('BT /F2 14 Tf 1 0 0 1 50 550 Tm ($heading) Tj ET\n')
    ..write('BT /F1 10 Tf 1 0 0 1 50 520 Tm ');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) ops.write('0 -13 Td ');
    ops.write('(${lines[i]}) Tj ');
  }
  ops.write('ET');
  final content = ops.toString();
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 600] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final off in offsets) {
    out.write('${off.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return out.toString();
}

void _documentImportTests() {
  testWidgets('a PDF is inspected, confirmed in the dialog, and imported', (
    tester,
  ) async {
    // ADR 0029: the bridge reads the file, the dialog shows the detected
    // kind with the evidence, the user may change kind and title, and the
    // import lands in the module list.
    _freshUserStore();
    final file = File('${Directory.systemTemp.path}/gramma-test-book.pdf');
    file.writeAsStringSync(
      _tinyPdf('Ein Titel', [
        'Erste Zeile des Absatzes, die bis zum Rand des Satzspiegels reicht',
        'und in der zweiten Zeile endet.',
      ]),
    );
    addTearDown(() => file.deleteSync());
    final inspection = await tester.runAsync(
      () => inspectDocumentFile(path: file.path),
    );
    expect(inspection!.kind, 'book');
    expect(inspection.title, 'Gramma test book');
    expect(inspection.headings.toInt(), 1);

    DocumentImportChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: grammaLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const Key('open-import'),
              onPressed: () async {
                choice = await showDocumentImportDialog(context, inspection);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-import')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import-evidence')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('import-code')))
          .controller!
          .text,
      'GrammaTestBook',
      reason: 'the code follows the title',
    );
    await tester.enterText(find.byKey(const Key('import-title')), 'Probebuch');
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('import-code')))
          .controller!
          .text,
      'Probebuch',
    );
    await tester.tap(find.byKey(const Key('import-kind-book')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('import-confirm')));
    await tester.pumpAndSettle();
    expect(choice?.kind, 'book');
    expect(choice?.title, 'Probebuch');

    final imported = await tester.runAsync(
      () => importDocumentFile(
        path: file.path,
        kind: choice!.kind,
        code: choice!.code,
        title: choice!.title,
        subjectOsis: choice!.subject,
      ),
    );
    expect(
      (imported!.kind, imported.title, imported.verses.toInt()),
      ('book', 'Probebuch', 1),
    );
    expect(
      modules().any((m) => m.code == 'Probebuch' && m.kind == 'book'),
      isTrue,
    );
    final toc = bookToc(moduleCode: 'Probebuch');
    expect(toc.map((s) => s.name), ['Ein Titel']);
  });
}
