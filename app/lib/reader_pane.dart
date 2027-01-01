import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import 'chapter_heading.dart';
import 'column_plan.dart';
import 'column_scroller.dart';
import 'l10n.dart';
import 'note_popup.dart';
import 'column_snap_physics.dart';
import 'passage_preview.dart';
import 'pane_header.dart';
import 'annotations.dart';
import 'pane_model.dart';
import 'pens.dart';
import 'reader_focus.dart';
import 'reader_selection.dart';
import 'reference_selector.dart';
import 'settings.dart';
import 'text_geometry.dart';
import 'src/rust/api/library.dart';
import 'src/rust/api/typeset.dart';
import 'typeset_chapter.dart';
import 'typeset_column.dart';

/// Verse shown at [line], walking forward past spacer lines (the empty
/// rows before section headings carry no runs) to the next carrying line.
int? verseAtLineStart(List<LineView> lines, int line) {
  if (lines.isEmpty) return null;
  for (var i = line.clamp(0, lines.length - 1); i < lines.length; i++) {
    final runs = lines[i].runs;
    if (runs.isNotEmpty) return runs.first.verse;
  }
  return null;
}

/// The line a stored place of [verse] stands for: the first line that
/// reads as that verse ([verseAtLineStart]), so a view sent there
/// reports the same verse again. Null when no line starts in the verse
/// — a short one, begun and ended inside a line.
///
/// A place is read from the line at the view's top, which as a rule
/// begins in the tail of a verse. Going back to the line where that
/// verse *begins* landed a line or more higher, in the verse before:
/// every restart, and every change of device, moved the text up by a
/// verse.
int? placeLineOfVerse(List<LineView> lines, int verse) {
  for (var i = 0; i < lines.length; i++) {
    if (verseAtLineStart(lines, i) == verse) return i;
  }
  return null;
}

/// Verse of the last run at [line], walking backward past spacer lines.
int? verseAtLineEnd(List<LineView> lines, int line) {
  if (lines.isEmpty) return null;
  for (var i = line.clamp(0, lines.length - 1); i >= 0; i--) {
    final runs = lines[i].runs;
    if (runs.isNotEmpty) return runs.last.verse;
  }
  return null;
}

/// One text view (ADR 0008): the endless-scrolling reader of ADR 0006 with
/// a header for choosing its module and its position link. Emits its
/// reading position and follows a linked pane's position when set.
class ReaderPane extends StatefulWidget {
  const ReaderPane({
    super.key,
    required this.spec,
    required this.modules,
    this.libraryEpoch = 0,
    required this.followedAnchor,
    required this.followOptions,
    required this.readingMode,
    required this.onToggleMode,
    required this.badge,
    required this.onAnchor,
    required this.onAnchorEnd,
    required this.onModule,
    required this.onFollow,
    required this.onJump,
    required this.canGoBack,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
    required this.historyItems,
    required this.onHistorySelect,
    this.command,
    this.dragHandle,
    this.onClose,
    this.onWordLookup,
  });

  /// Where the floating header starts (ADR 0028): below the app bar for
  /// panes in the desk's top row, at the pane's top otherwise.

  final PaneSpec spec;
  final List<ModuleView> modules;

  /// Moves when the library's contents changed (ADR 0039): the view
  /// loads its text again — a module imported over itself has new
  /// content under the same code, a deleted one is gone.
  final int libraryEpoch;
  final String? followedAnchor;
  final List<FollowOption> followOptions;

  /// Reading mode hides the pane's chrome; tapping the content toggles it.
  final bool readingMode;
  final VoidCallback onToggleMode;

  /// A long-pressed word, stripped for dictionary lookup (ADR 0019),
  /// with its verse context so tagged texts resolve Strong numbers
  /// directly (ADR 0020).
  final WordLookup? onWordLookup;

  /// The pane's identity badge, shown leftmost in the chrome.
  final Widget? badge;
  final ValueChanged<String> onAnchor;

  /// Last visible position, completing the pane's visible range.
  final ValueChanged<String?> onAnchorEnd;
  final ValueChanged<String> onModule;
  final ValueChanged<String?> onFollow;

  /// Reports a deliberate jump (selector pick) for the desk history.
  final ValueChanged<String> onJump;

  /// Desk-global navigation history controls.
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final List<HistoryItem> historyItems;
  final ValueChanged<int> onHistorySelect;

  /// External navigation (e.g. from a passage preview's Open action).
  final NavCommand? command;
  final Widget? dragHandle;
  final VoidCallback? onClose;

  /// Height of the floating pane header band (ADR 0028); the content
  /// shifts by exactly this much (plus [chromeInset]) while chrome shows.
  static const chromeHeight = 56.0;

  @override
  State<ReaderPane> createState() => _ReaderPaneState();
}

class _ReaderPaneState extends State<ReaderPane>
    with ReaderSelection<ReaderPane> {
  static const _cacheLimit = 80;
  static const _headingLines = 2;

  /// The gap between columns at this pane's glyph size (ADR 0034),
  /// taken from the geometry on every layout.
  double _gutter =
      SettingsController.defaultGlyphSize *
      SettingsController.defaultColumnGapEms;

  double _fontSize = SettingsController.defaultGlyphSize;
  double _lineSpacing = SettingsController.defaultLineSpacing;
  double _columnAdvance = SettingsController.defaultColumnAdvance;

  /// The effective measure this pane lays out at — the line-length
  /// setting, or what fits a narrow pane (ADR 0032); known once the
  /// first layout pass has seen the pane's width.
  int? _measure;
  bool _measurePending = false;
  String? _fontFamily;

  /// Arrow-key paging and keyboard ownership (ADR 0028).
  late final ReaderFocus _focus = ReaderFocus(
    onStep: (steps) => _columns.step(steps),
    onPage: (pages) => _columns.page(pages),
    isCurrent: () => mounted && (ModalRoute.of(context)?.isCurrent ?? true),
  );

  /// Column mode: the horizontal scroll, the plan, and the anchor line.
  late final ColumnScroller _columns = ColumnScroller(
    onScrolled: _onColumnScrolled,
  );

  @override
  List<ChapterRefView> get spine => _spine;

  @override
  ChapterLayoutView? layoutOf(int chapterIndex) => _layouts[chapterIndex];
  @override
  String? get paneModule => widget.spec.module;
  @override
  WordLookup? get wordLookup => widget.onWordLookup;

  ModuleView? _active;

  /// The text this view names when this device does not hold it.
  String? _missingModule;
  List<ChapterRefView> _spine = const [];
  List<int>? _lineCounts;

  /// Per chapter, one entry per text line: 0 content, 1 heading, 2 blank
  /// (ADR 0026 — the column plan keeps headings with their text).
  List<List<int>>? _rowKinds;
  final Map<int, ChapterLayoutView> _layouts = {};
  final Set<int> _loading = {};

  bool _suppressEmit = false;

  /// Whether this pane has announced its position at least once; the first
  /// layout tick emits unconditionally so the desk (history, followers)
  /// always knows the starting position.
  bool _announced = false;
  String? _lastAnchor;
  String? _lastAnchorEnd;

  /// First visible verse of the top chapter (verse-level link granularity);
  /// null when unknown (layout not loaded yet).
  int? _visibleVerse;
  double _vViewportH = 0;
  double _vLineHeightPx = 20;

  final ItemScrollController _vScroll = ItemScrollController();
  final ItemPositionsListener _vPositions = ItemPositionsListener.create();
  int _topChapter = 0;

  @override
  void initState() {
    super.initState();
    _vPositions.itemPositions.addListener(_onVerticalPositions);
    // Pens and marks change elsewhere — settings, a sync pull — and the
    // text repaints with them (ADR 0035).
    Pens.revision.addListener(_repaint);
    Annotations.revision.addListener(_repaint);
    if (widget.spec.badge == '1') _focus.claimAfterFrame();
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.dispose();
    _vPositions.itemPositions.removeListener(_onVerticalPositions);
    Pens.revision.removeListener(_repaint);
    Annotations.revision.removeListener(_repaint);
    _columns.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = SettingsScope.of(context);
    _fontSize = settings.glyphSize;
    _lineSpacing = settings.lineSpacing;
    _columnAdvance = settings.columnAdvance;
    _columns.pageWise = settings.pageWise;
    final family = settings.fontFamily;
    if (_fontFamily == null) {
      _fontFamily = family;
      _loadModule();
    } else if (_fontFamily != family) {
      // A typeface change moves every line break, exactly like a
      // measure change.
      _fontFamily = family;
      WidgetsBinding.instance.addPostFrameCallback((_) => _remeasure());
    }
  }

  /// The preferred column width at this pane's effective measure.
  double get _columnWidthPx =>
      _fontSize * (_measure ?? SettingsController.defaultMeasureEms);

  /// Adopts the measure the pane's width calls for (ADR 0032): the first
  /// width seen starts the line count; a later change re-measures after
  /// the frame, keeping the chapter being read.
  void _syncMeasure(int target) {
    if (_measure == null) {
      _measure = target;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadKinds();
      });
    } else if (target != _measure && !_measurePending) {
      _measurePending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _measurePending = false;
        if (!mounted) return;
        _measure = target;
        _remeasure();
      });
    }
  }

  @override
  void didUpdateWidget(ReaderPane old) {
    super.didUpdateWidget(old);
    if (widget.libraryEpoch != old.libraryEpoch ||
        (widget.spec.module != (_active?.code ?? _missingModule) &&
            widget.spec.module != null)) {
      _loadModule();
    } else if (!identical(widget.spec, old.spec) &&
        widget.spec.follow == null) {
      // The desk was read anew: changed on another device and pulled
      // (ADR 0014). If this view's place moved there, the view goes to
      // it; staying would also write the old place back over the new.
      final place = widget.spec.anchor;
      if (place != null && place != _lastAnchor) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.spec.anchor != place) return;
          final index = _indexOfOsis(place);
          if (index < 0) return;
          final verse = _verseOfOsis(place);
          _jumpToChapter(
            index,
            verse: verse != null && verse > 1 ? verse : null,
            place: true,
          );
        });
      }
    }
    if (widget.followedAnchor != old.followedAnchor &&
        widget.followedAnchor != null &&
        widget.spec.follow != null) {
      _applyRemoteAnchor(widget.followedAnchor!);
    }
    final command = widget.command;
    if (command != null && command.epoch != old.command?.epoch) {
      // Deferred: didUpdateWidget runs during build, and the jump emits a
      // position which must not reach the orchestrator mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final parts = command.osis.split('-').first.split('.');
        if (parts.length < 2) return;
        final index = _indexOfOsis('${parts[0]}.${parts[1]}');
        if (index >= 0) {
          _jumpToChapter(
            index,
            verse: parts.length >= 3 ? int.tryParse(parts[2]) : null,
          );
        }
      });
    }
  }

  String _osisOf(int chapter) =>
      '${_spine[chapter].bookOsis}.${_spine[chapter].chapter}';

  String _anchorString() {
    if (_topChapter >= _spine.length) return '';
    final base = _osisOf(_topChapter);
    final verse = _visibleVerse;
    return verse == null ? base : '$base.$verse';
  }

  /// Announces the visible range whenever either end moved. The end can
  /// move without the start's verse changing (a column of one long verse
  /// paged past), so callers report every scroll and the strings decide.
  void _emitPosition() {
    if (_suppressEmit || _topChapter >= _spine.length) return;
    final anchor = _anchorString();
    final anchorEnd = _anchorEndString();
    if (_announced && anchor == _lastAnchor && anchorEnd == _lastAnchorEnd) {
      return;
    }
    _announced = true;
    _lastAnchor = anchor;
    _lastAnchorEnd = anchorEnd;
    widget.onAnchor(anchor);
    widget.onAnchorEnd(anchorEnd);
  }

  /// Last visible position: exact in column mode (last line of the last
  /// visible column), estimated in vertical mode.
  String? _anchorEndString() {
    final lastLine = _columns.lastVisibleLine;
    if (lastLine != null) {
      final plan = _columns.plan!;
      final chapter = plan.chapterOfLine(lastLine);
      final local = lastLine - plan.blockStart(chapter) - _headingLines;
      final verse = local >= 0 ? _verseAtLineEnd(chapter, local) : null;
      final entry = _spine[chapter];
      final base = '${entry.bookOsis}.${entry.chapter}';
      return verse == null ? base : '$base.$verse';
    }
    final positions = _vPositions.itemPositions.value;
    if (positions.isEmpty) return null;
    ItemPosition? bottom;
    for (final p in positions) {
      if (p.itemLeadingEdge < 1 && (bottom == null || p.index > bottom.index)) {
        bottom = p;
      }
    }
    if (bottom == null || bottom.index >= _spine.length) return null;
    final counts = _lineCounts;
    int? verse;
    if (counts != null && bottom.index < counts.length) {
      final span = bottom.itemTrailingEdge - bottom.itemLeadingEdge;
      if (span > 0) {
        // The last line whose top lies above the viewport's bottom.
        final visiblePx = (1 - bottom.itemLeadingEdge) * _vViewportH;
        final line = _vLineAt(visiblePx - _vLineHeightPx, counts[bottom.index]);
        verse = _verseAtLineEnd(bottom.index, line);
      }
    }
    final entry = _spine[bottom.index];
    final base = '${entry.bookOsis}.${entry.chapter}';
    return verse == null ? base : '$base.$verse';
  }

  /// Verse of the last run at a chapter-local text line.
  int? _verseAtLineEnd(int chapterIndex, int line) {
    final layout = _layouts[chapterIndex];
    if (layout == null) return null;
    return verseAtLineEnd(layout.lines, line);
  }

  int _indexOfOsis(String osis) {
    final parts = osis.split('.');
    if (parts.length < 2) return -1;
    final chapter = int.tryParse(parts[1]);
    return _spine.indexWhere(
      (c) => c.bookOsis == parts[0] && c.chapter == chapter,
    );
  }

  int? _verseOfOsis(String osis) {
    final parts = osis.split('.');
    return parts.length >= 3 ? int.tryParse(parts[2]) : null;
  }

  /// First line index (within the chapter's layout) at or after which
  /// [verse] appears; null while the layout is not loaded.
  int? _lineOfVerse(int chapterIndex, int verse) {
    final layout = _layouts[chapterIndex];
    if (layout == null) {
      _requestLayout(chapterIndex);
      return null;
    }
    for (var i = 0; i < layout.lines.length; i++) {
      if (layout.lines[i].runs.any((r) => r.verse >= verse)) return i;
    }
    return null;
  }

  /// The line a stored place of [verse] stands for
  /// ([placeLineOfVerse]), or where the verse begins when no line
  /// starts in it; null while the layout is not loaded.
  int? _placeLineOfVerse(int chapterIndex, int verse) {
    final layout = _layouts[chapterIndex];
    if (layout == null) {
      _requestLayout(chapterIndex);
      return null;
    }
    return placeLineOfVerse(layout.lines, verse) ??
        _lineOfVerse(chapterIndex, verse);
  }

  /// Verse shown at a chapter-local text line, from the loaded layout.
  int? _verseAtLine(int chapterIndex, int line) {
    final layout = _layouts[chapterIndex];
    if (layout == null) return null;
    return verseAtLineStart(layout.lines, line);
  }

  ColumnPlan? _linePlan({
    int linesPerColumn = 1,
    int? origin,
    bool settle = true,
  }) {
    final counts = _lineCounts;
    if (counts == null || counts.length != _spine.length || counts.isEmpty) {
      return null;
    }
    return ColumnPlan(
      textLines: counts,
      headingLines: _headingLines,
      linesPerColumn: linesPerColumn,
      rowKinds: _rowKinds,
      origin: origin,
      settleOrigin: settle,
    );
  }

  void _loadModule() {
    final available = widget.modules;
    final wanted = widget.spec.module;
    setState(() {
      // A view that names no text takes the first. One that names a
      // text this device does not hold shows none and says so (ADR
      // 0039, amended): taking another wrote it into the desk, and
      // with sync onto the device that does hold the text.
      _active = wanted == null
          ? available.firstOrNull
          : available.where((m) => m.code == wanted).firstOrNull;
      _missingModule = _active == null ? wanted : null;
      _spine = _active == null ? const [] : contents(moduleCode: _active!.code);
      _layouts.clear();
      _loading.clear();
      _lineCounts = null;
      _rowKinds = null;
      _columns.reset();
      _topChapter = 0;
      // The new module lands at its chapter's head; the old verse must
      // not narrow the announced range until the head's verse is read.
      _visibleVerse = null;
      _pendingVerseJump = null;
      _announced = false;
      _restorePlace();
    });
    final active = _active;
    if (active == null) return;
    // A list that stands already — the module changed under it — moves
    // to the place now and not when the lines are counted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _active?.code != active.code) return;
      if (_lineCounts == null && _vScroll.isAttached) {
        _vScroll.jumpTo(index: _topChapter);
      }
    });
    if (active.code != widget.spec.module) {
      // After the frame: this runs while the desk builds, and the desk
      // rebuilds when told of the module.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active?.code == active.code) {
          widget.onModule(active.code);
        }
      });
    }
    // The line count waits for the first layout pass to fix the measure.
    if (_measure != null) _loadKinds();
  }

  /// Counts the module's lines at the pane's measure. The view does not
  /// wait for them: it stands at the stored place already
  /// ([_restorePlace]); the counts give the columns their plan.
  void _loadKinds() {
    final active = _active;
    if (active == null) return;
    moduleLineKinds(moduleCode: active.code, measureEms: _measure!).then((
      kinds,
    ) {
      if (!mounted || _active?.code != active.code) return;
      setState(() {
        _rowKinds = kinds;
        _lineCounts = [for (final k in kinds) k.length];
        _restoreAnchor();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final pending = _pendingVerseJump;
        if (pending != null) {
          // The place names a verse whose chapter is not typeset yet.
          _requestLayout(pending.index);
        } else if (_columns.attached) {
          _refreshColumnPosition();
        } else {
          // The list stood at the place while the lines were counted —
          // or where the reader has moved it since.
          _onVerticalPositions();
        }
      });
      if (_spine.isNotEmpty) {
        _emitPosition();
      }
    });
  }

  /// The place this view is to show: its own stored one, or the one it
  /// follows.
  String? get _storedPlace => widget.spec.follow != null
      ? (widget.followedAnchor ?? widget.spec.anchor)
      : widget.spec.anchor;

  /// Opens the view at its stored place as soon as the module's
  /// chapters are known. The place names a chapter and a verse: the
  /// list opens on the chapter and moves to the verse when the chapter
  /// is typeset — an app reopened, or a desk switched back to, shows
  /// the verse it was left at.
  ///
  /// The place used to wait for the whole text's lines to be counted,
  /// which the columns need and a list does not: for that time the
  /// view showed the text's first chapter.
  void _restorePlace() {
    final target = _storedPlace;
    if (target == null) return;
    final index = _indexOfOsis(target);
    if (index < 0) return;
    _topChapter = index;
    final verse = _verseOfOsis(target);
    _visibleVerse = verse;
    _pendingVerseJump = verse != null && verse > 1
        ? (index: index, verse: verse, place: true)
        : null;
  }

  /// The lines are counted: the columns are planned from the stored
  /// place — from its verse's line when the chapter is typeset, which
  /// the list standing there has seen to.
  void _restoreAnchor() {
    final plan = _linePlan();
    if (plan == null || _topChapter >= _spine.length) return;
    final target = _storedPlace;
    final index = target == null ? -1 : _indexOfOsis(target);
    if (index < 0) {
      _columns.anchorLine = plan.blockStart(_topChapter);
      return;
    }
    if (!_columnsWanted) {
      // The list keeps its place; the anchor is read from it after the
      // frame.
      _columns.anchorLine = plan.blockStart(_topChapter);
      return;
    }
    _topChapter = index;
    _columns.anchorLine = plan.blockStart(index);
    final verse = _verseOfOsis(target!);
    if (verse == null || verse <= 1) return;
    final line = _layouts.containsKey(index)
        ? _placeLineOfVerse(index, verse)
        : null;
    if (line != null) {
      // As a jump does: the columns are counted from the verse's line.
      _pendingVerseJump = null;
      _columns.rechunkAt(
        plan.groupStart(_columns.anchorLine + _headingLines + line),
      );
    } else if (!_layouts.containsKey(index)) {
      _pendingVerseJump = (index: index, verse: verse, place: true);
    }
  }

  /// Whether the pane's width calls for columns (set by the build).
  bool _columnsWanted = false;

  void _remeasure() {
    if (!mounted) return;
    final keepChapter = _topChapter;
    setState(() {
      _layouts.clear();
      _loading.clear();
      _lineCounts = null;
      _rowKinds = null;
      _columns.reset();
    });
    final active = _active;
    if (active == null) return;
    moduleLineKinds(moduleCode: active.code, measureEms: _measure!).then(
      (kinds) {
        if (!mounted || _active?.code != active.code) return;
        _kindsRetries = 0;
        setState(() {
          _rowKinds = kinds;
          _lineCounts = [for (final k in kinds) k.length];
          final plan = _linePlan();
          if (plan != null && keepChapter < _spine.length) {
            _columns.anchorLine = plan.blockStart(keepChapter);
            _topChapter = keepChapter;
          }
        });
      },
      onError: (Object error) {
        // Without line counts the view falls back to a single column
        // for good; a failed count (a typeface swapped mid-flight) is
        // retried rather than left there.
        if (!mounted || _active?.code != active.code) return;
        debugPrint('gramma: line kinds for ${active.code} failed: $error');
        if (_kindsRetries++ < 2) {
          Future.delayed(const Duration(milliseconds: 400), _remeasure);
        }
      },
    );
  }

  /// Failed line-count attempts since the last success (see [_remeasure]).
  int _kindsRetries = 0;

  /// Geometry key of the column plan the last build laid out.
  String? _laidOutParams;

  void _requestLayout(int index) {
    if (_layouts.containsKey(index) || _loading.contains(index)) return;
    _loading.add(index);
    final entry = _spine[index];
    layoutChapter(
          moduleCode: _active!.code,
          bookOsis: entry.bookOsis,
          chapter: entry.chapter,
          measureEms: _measure!,
        )
        .then((layout) {
          if (!mounted) return;
          setState(() {
            _layouts[index] = layout;
            while (_layouts.length > _cacheLimit) {
              _layouts.remove(_layouts.keys.first);
            }
          });
          _refreshColumnPosition();
          final pending = _pendingVerseJump;
          if (pending != null && pending.index == index) {
            // In the same frame: the chapter appears at the verse, not
            // at its first line for a frame.
            _pendingVerseJump = null;
            _jumpToChapter(index, verse: pending.verse, place: pending.place);
          }
        })
        .whenComplete(() => _loading.remove(index));
  }

  bool _vResizePending = false;

  /// A viewport height change — chrome shown or hidden — keeps the
  /// vertical list's top chapter at the same *fraction* of the viewport,
  /// which for a chapter several screens tall moves the text by a page.
  /// Re-anchor it at the same pixel offset instead.
  void _keepVerticalPlace(double newHeight) {
    final oldHeight = _vViewportH;
    if (oldHeight <= 0 ||
        (newHeight - oldHeight).abs() < 0.5 ||
        !_vScroll.isAttached ||
        _vResizePending) {
      return;
    }
    ItemPosition? top;
    for (final p in _vPositions.itemPositions.value) {
      if (p.itemTrailingEdge > 0 && (top == null || p.index < top.index)) {
        top = p;
      }
    }
    if (top == null) return;
    final leadingPx = top.itemLeadingEdge * oldHeight;
    final index = top.index;
    _vResizePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _vResizePending = false;
      if (!mounted || !_vScroll.isAttached) return;
      _vScroll.jumpTo(index: index, alignment: leadingPx / newHeight);
    });
  }

  /// Where a chapter's text begins below the top of its item in the
  /// vertical list: the heading's two lines and the space around it
  /// (see [_chapterItem]).
  double get _vTextTop => 12 + 2 * _vLineHeightPx;

  /// The text line of a chapter of [lines] lines that stands [px] below
  /// the top of the chapter's item.
  int _vLineAt(double px, int lines) {
    if (lines <= 0) return 0;
    // A hair over: a view scrolled exactly to a line's top is on it.
    final line = ((px - _vTextTop) / _vLineHeightPx + 0.01).floor();
    return line.clamp(0, lines - 1);
  }

  void _onVerticalPositions() {
    // Before the line counts arrive the list still sits at its build-time
    // index; emitting now would overwrite the stored anchor with it.
    if (_lineCounts == null) return;
    final positions = _vPositions.itemPositions.value;
    if (positions.isEmpty) return;
    ItemPosition? topPosition;
    for (final p in positions) {
      if (p.itemTrailingEdge > 0 &&
          (topPosition == null || p.index < topPosition.index)) {
        topPosition = p;
      }
    }
    if (topPosition == null) return;
    final top = topPosition.index;
    final plan = _linePlan();
    if (plan != null && top < _spine.length) {
      _columns.anchorLine = plan.blockStart(top);
    }
    // The first visible text line of the top chapter, from how far the
    // chapter has scrolled past the viewport top.
    int? verse;
    final counts = _lineCounts;
    if (counts != null && top < counts.length) {
      final span = topPosition.itemTrailingEdge - topPosition.itemLeadingEdge;
      if (span > 0 && topPosition.itemLeadingEdge < 0) {
        // The item's geometry is known: the text begins [_vTextTop]
        // below its top and runs in lines of one height.
        final scrolledPx = -topPosition.itemLeadingEdge * _vViewportH;
        final line = _vLineAt(scrolledPx, counts[top]);
        verse = _verseAtLine(top, line);
      } else {
        verse = _verseAtLine(top, 0);
      }
    }
    if (top != _topChapter || verse != _visibleVerse) {
      setState(() {
        _topChapter = top;
        _visibleVerse = verse;
      });
    }
    _emitPosition();
  }

  /// The first visible column changed: find its chapter and verse.
  /// Re-reads the column head's chapter and verse from what is laid out
  /// now. A chapter-only anchor — the head's chapter was not yet typeset
  /// when the column was reached, as after a plan jump — becomes exact
  /// once its layout arrives, and a fresh plan (a module switch, a
  /// re-chunk) reports the head it actually shows; a footnotes view
  /// following the range then lists the visible notes, not the chapter's.
  void _refreshColumnPosition() {
    if (_columns.attached) _onColumnScrolled();
  }

  void _onColumnScrolled() {
    final plan = _columns.plan!;
    final line = _columns.anchorLine;
    final top = plan.chapterOfLine(line.clamp(0, plan.totalLines - 1));
    final local = line - plan.blockStart(top) - _headingLines;
    final verse = local >= 0 ? _verseAtLine(top, local) : _verseAtLine(top, 0);
    if (top != _topChapter || verse != _visibleVerse) {
      setState(() {
        _topChapter = top;
        _visibleVerse = verse;
      });
    }
    _emitPosition();
  }

  void _applyRemoteAnchor(String osis) {
    final index = _indexOfOsis(osis);
    if (index < 0) return;
    final verse = _verseOfOsis(osis);
    if (index == _topChapter && (verse == null || verse == _visibleVerse)) {
      return;
    }
    _suppressEmit = true;
    _jumpToChapter(index, verse: verse);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _suppressEmit = false;
      // Announce where the follower actually landed (its visible range
      // feeds footnotes views and its own persisted position).
      if (mounted) _emitPosition();
    });
  }

  /// A verse jump made before its chapter was typeset: completed when
  /// the layout arrives, so a jump from the selector or a reading plan
  /// lands on the verse and not on the chapter's first line.
  ///
  /// [place] marks a stored place gone back to, as against a verse
  /// asked for: it stands for the line that reads as the verse
  /// ([placeLineOfVerse]), not for the line the verse begins in.
  ({int index, int verse, bool place})? _pendingVerseJump;

  void _jumpToChapter(int index, {int? verse, bool place = false}) {
    final targetLine = verse == null
        ? null
        : place
        ? _placeLineOfVerse(index, verse)
        : _lineOfVerse(index, verse);
    _pendingVerseJump =
        verse != null && targetLine == null && !_layouts.containsKey(index)
        ? (index: index, verse: verse, place: place)
        : null;
    if (_columns.attached) {
      final plan = _columns.plan!;
      var line = plan.blockStart(index);
      if (targetLine != null) {
        // A verse that opens a section takes its heading along.
        line = plan.groupStart(line + _headingLines + targetLine);
      }
      // A jump is a new start: the columns are counted anew from the
      // target, which heads the first one (ADR 0028, amended).
      setState(() => _columns.rechunkAt(line));
      _onColumnScrolled();
      return;
    } else if (_vScroll.isAttached) {
      if (targetLine != null && _vViewportH > 0) {
        // Position the verse's line at the viewport top: negative
        // alignment scrolls the chapter's leading edge above the viewport.
        final offset = _vTextTop + targetLine * _vLineHeightPx;
        _vScroll.jumpTo(index: index, alignment: -offset / _vViewportH);
      } else {
        _vScroll.jumpTo(index: index);
      }
    }
    if (index != _topChapter || verse != _visibleVerse) {
      setState(() {
        _topChapter = index;
        _visibleVerse = verse;
      });
      _emitPosition();
    }
  }

  /// A tap on a word: exits an active selection, otherwise opens the
  /// note popup of a mark covering the word, otherwise toggles reading
  /// mode like any plain tap.
  void _runTap(int chapterIndex, RunView run) {
    if (selection != null) {
      clearSelection();
      return;
    }
    if (chapterIndex >= _spine.length) return;
    // A reference inside a heading (parallel passages, ADR 0029)
    // previews its passage.
    final link = run.link;
    final layout = _layouts[chapterIndex];
    final module = widget.spec.module;
    if (link != null &&
        layout != null &&
        link < layout.refs.length &&
        module != null) {
      final osis = layout.refs[link];
      showPassagePreview(
        context,
        osis: osis,
        moduleCode: module,
        onOpen: () => widget.onJump(osis.split('-').first),
      );
      return;
    }
    final covering = markCovering(chapterIndex, run);
    if (covering != null) {
      editMark(covering);
    } else {
      widget.onToggleMode();
    }
  }

  void _plainTap() {
    if (selection != null) {
      clearSelection();
    } else {
      widget.onToggleMode();
    }
  }

  /// A tapped inline note marker (ADR 0016): the footnote right where
  /// the reader's eye is, with in-popup reference navigation.
  void _openNotePopup(int chapterIndex, int verse, String label) {
    final active = _active;
    if (active == null || chapterIndex >= _spine.length) return;
    final entry = _spine[chapterIndex];
    // The whole chapter's footnotes (ADR 0028), the tapped one selected
    // and scrolled into view — letters run through the chapter, so the
    // list reads as a table of the page's markers.
    final entries = [
      for (final note in chapterNotes(
        moduleCode: active.code,
        bookOsis: entry.bookOsis,
        chapter: entry.chapter,
      ))
        (chapter: entry, note: note),
    ];
    final selected = entries.indexWhere(
      (e) => e.note.verse == verse && e.note.label == label,
    );
    if (selected < 0 || !mounted) return;
    final settings = SettingsScope.of(context);
    showNotePopup(
      context,
      entries: entries,
      selected: selected,
      title: '${context.l10n.footnotesTitle} · ${entry.heading}',
      previewModule: settings.defaultModule ?? active.code,
      onOpenReference: (osis) {
        final index = _indexOfOsis(osis.split('-').first);
        if (index >= 0) {
          widget.onJump(osis.split('-').first);
          _jumpToChapter(index, verse: _verseOfOsis(osis.split('-').first));
        }
      },
    );
  }

  Future<void> _openSelector() async {
    if (_spine.isEmpty) return;
    final result = await showReferenceSelector(context, _spine);
    if (result == null || !mounted) return;
    final index = _indexOfOsis('${result.book}.${result.chapter}');
    if (index >= 0) {
      final base = '${result.book}.${result.chapter}';
      widget.onJump(result.verse == null ? base : '$base.${result.verse}');
      _jumpToChapter(index, verse: result.verse);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = SettingsScope.of(context);
    final position = _topChapter < _spine.length
        ? _spine[_topChapter].heading
        : null;
    final header = PaneHeader(
      title: null,
      badge: widget.badge,
      dragHandle: widget.dragHandle,
      position: position == null
          ? null
          : Tooltip(
              message: context.l10n.selectorTooltip,
              child: InkWell(
                key: const Key('open-selector'),
                borderRadius: BorderRadius.circular(14),
                onTap: _openSelector,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.grid_view_rounded,
                        size: 13,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          position,
                          key: const Key('current-position'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      moduleCode: _active?.code,
      missingModule: _missingModule,
      modules: [
        for (final m in widget.modules)
          (code: m.code, title: m.title, strongs: m.strongs),
      ],
      onModule: widget.onModule,
      canGoBack: widget.canGoBack,
      canGoForward: widget.canGoForward,
      onBack: widget.onBack,
      onForward: widget.onForward,
      historyItems: widget.historyItems,
      onHistorySelect: widget.onHistorySelect,
      followValue: widget.spec.follow,
      followOptions: widget.followOptions,
      onFollow: widget.onFollow,
      onClose: widget.onClose,
    );
    // The chrome takes its own space (ADR 0028, amended 2026-09-14): the
    // header sits above the text and the text reflows below it. The
    // reading position is kept across the toggle by the anchor; the
    // columns re-chunk, which was judged better than text hidden under
    // an overlay while reading with chrome on.
    return ScrollConfiguration(
      // No scrollbars (ADR 0028): the thumb's hit band at the column
      // edge swallowed taps on end-of-line footnote markers.
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.readingMode)
            Material(
              color: theme.colorScheme.surface,
              child: SizedBox(
                height: ReaderPane.chromeHeight,
                child: Align(alignment: Alignment.topCenter, child: header),
              ),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: widget.onToggleMode,
              child: _spine.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _missingModule != null
                              ? context.l10n.moduleMissing(_missingModule!)
                              : context.l10n.importToBegin,
                          key: _missingModule != null
                              ? const Key('module-missing')
                              : null,
                          style: theme.textTheme.bodyLarge,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        _keepVerticalPlace(constraints.maxHeight);
                        _vViewportH = constraints.maxHeight;
                        final geometry = TextGeometry.fit(
                          settings,
                          constraints.maxWidth,
                        );
                        _syncMeasure(geometry.measureEms);
                        _gutter = geometry.gutter;
                        _vLineHeightPx = _fontSize * _lineSpacing;
                        final columns = geometry.columns;
                        _columnsWanted = columns >= 2;
                        final Widget reader;
                        if (columns >= 2 &&
                            geometry.measureEms == _measure &&
                            _linePlan() != null) {
                          reader = _horizontalReader(constraints, columns);
                        } else {
                          _columns.detach();
                          reader = _verticalReader();
                        }
                        // The selection bar floats over the content: adding
                        // it to the layout would change the column height
                        // mid-gesture and shift the text under the finger.
                        // It keeps clear of the selection itself: at
                        // the bottom, or at the top when the selecting
                        // touch reached the bottom (ADR 0023).
                        final barOnTop =
                            selection != null &&
                            selectionBarOnTop(
                              constraints.maxHeight,
                              _vLineHeightPx,
                            );
                        return Stack(
                          key: selectionAreaKey,
                          children: [
                            reader,
                            if (selection != null)
                              Positioned(
                                left: 0,
                                right: 0,
                                top: barOnTop ? 0 : null,
                                bottom: barOnTop ? null : 0,
                                child: selectionBar(theme, onTop: barOnTop),
                              ),
                          ],
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _verticalReader() {
    // Before the lines are counted there is no plan, and the list opens
    // at the chapter of the stored place.
    final plan = _linePlan();
    var initial = _topChapter.clamp(0, _spine.length - 1);
    if (plan != null && plan.totalLines > 0) {
      initial = plan.chapterOfLine(
        _columns.anchorLine.clamp(0, plan.totalLines - 1),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _columnWidthPx),
        child: ScrollablePositionedList.builder(
          key: const Key('vertical-reader'),
          itemScrollController: _vScroll,
          itemPositionsListener: _vPositions,
          initialScrollIndex: initial,
          itemCount: _spine.length,
          itemBuilder: _chapterItem,
        ),
      ),
    );
  }

  Widget _horizontalReader(BoxConstraints constraints, int columns) {
    final columnWidth = _columnWidthPx;
    final contentWidth = columns * columnWidth + (columns - 1) * _gutter;
    final sidePadding = ((constraints.maxWidth - contentWidth) / 2).clamp(
      0.0,
      double.infinity,
    );
    final fontSize = _fontSize;
    final lineHeight = fontSize * _lineSpacing;
    var linesPerColumn = (constraints.maxHeight / lineHeight).floor();
    if (linesPerColumn < 1) linesPerColumn = 1;
    final stride = columnWidth + _gutter;
    final plan = _columns.layout(
      columns: columns,
      linesPerColumn: linesPerColumn,
      columnWidth: columnWidth,
      stride: stride,
      buildPlan:
          ({required linesPerColumn, required origin, required settle}) =>
              _linePlan(
                linesPerColumn: linesPerColumn,
                origin: origin,
                settle: settle,
              )!,
    );
    if (_columns.params != _laidOutParams) {
      // A plan with new geometry stands once this frame is built; the
      // position is read from its column head then.
      _laidOutParams = _columns.params;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshColumnPosition();
      });
    }
    final scale = columnWidth / (_measure! * _unitsPerEm());
    return Focus(
      focusNode: _focus.node,
      autofocus: widget.spec.badge == '1',
      onKeyEvent: (node, event) => _focus.handle(event),
      child: Listener(
        key: const ValueKey('columns-active'),
        onPointerDown: (_) => _focus.claim(),
        onPointerSignal: (event) {
          // Acting in a view — click, drag, or wheel — makes it the
          // keyboard's target; hovering alone does not.
          _focus.claim();
          // Discrete mouse wheels page by whole columns (trackpads scroll
          // through the pan-zoom gesture path and the snap physics instead).
          if (event is PointerScrollEvent &&
              event.scrollDelta.dy != 0 &&
              _columns.attached) {
            _columns.onWheel(event.scrollDelta.dy);
          }
        },
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: sidePadding),
          child: ListView.builder(
            key: Key('horizontal-reader-${_columns.params}'),
            controller: _columns.controller,
            scrollDirection: Axis.horizontal,
            physics: ColumnSnapPhysics(
              stride: _columns.unit,
              advance: _columnAdvance,
            ),
            itemExtent: stride,
            itemCount: plan.columnCount,
            itemBuilder: (context, column) => Padding(
              padding: EdgeInsets.only(right: _gutter),
              child: _columnItem(plan, column, scale, fontSize, lineHeight),
            ),
          ),
        ),
      ),
    );
  }

  double _unitsPerEm() {
    for (final layout in _layouts.values) {
      return layout.unitsPerEm.toDouble();
    }
    return 2048;
  }

  Widget _columnItem(
    ColumnPlan plan,
    int column,
    double scale,
    double fontSize,
    double lineHeight,
  ) {
    final rows = <ColumnRow>[];
    final first = plan.firstLineOfColumn(column);
    for (var row = 0; row < plan.linesInColumn(column); row++) {
      final located = plan.locate(first + row);
      if (located == null) break;
      final (:chapter, :local) = located;
      if (local == 0) {
        rows.add(HeadingRow(row, _spine[chapter].heading));
      } else if (local >= _headingLines) {
        final layout = _layouts[chapter];
        if (layout == null) {
          _requestLayout(chapter);
          continue;
        }
        final lineIndex = local - _headingLines;
        if (lineIndex < layout.lines.length) {
          rows.add(
            TextRow(
              row,
              layout.lines[lineIndex],
              layout.numberScale,
              chapter,
              lineIndex,
            ),
          );
        }
      }
    }
    return TypesetColumn(
      rows: rows,
      rowCount: plan.linesPerColumn,
      scale: scale,
      fontSize: fontSize,
      lineHeight: lineHeight,
      onMarkerTap: (chapter, run) {
        if (selection != null) {
          clearSelection();
        } else {
          _openNotePopup(chapter, run.verse, run.text);
        }
      },
      onPlainTap: _plainTap,
      onRunTap: _runTap,
      onNoteTap: (_, mark) => editMark(mark),
      onSelectStart: selectStart,
      onSelectExtend: selectExtend,
      onSelectEnd: () {},
      marksByChapter: {
        for (final row in rows.whereType<TextRow>())
          row.chapter: paintMarks(row.chapter),
      },
      paneModule: widget.spec.module,
      selection: selection == null ? null : (selectionChapter!, selection!),
    );
  }

  double _estimatedHeight(int index) {
    final fontSize = _fontSize;
    final lineHeight = fontSize * _lineSpacing;
    final charsPerLine = _measure! * 2.1;
    final lines = (_spine[index].textLength / charsPerLine).ceil() + 1;
    return lines * lineHeight;
  }

  Widget _chapterItem(BuildContext context, int index) {
    final entry = _spine[index];
    final layout = _layouts[index];
    if (layout == null) {
      _requestLayout(index);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: ChapterHeading(
              text: entry.heading,
              fontSize: _fontSize,
              lineHeight: _fontSize * _lineSpacing,
            ),
          ),
          if (layout != null)
            TypesetChapter(
              layout: layout,
              lineHeightEm: _lineSpacing,
              onMarkerTap: (run) {
                if (selection != null) {
                  clearSelection();
                } else {
                  _openNotePopup(index, run.verse, run.text);
                }
              },
              onPlainTap: _plainTap,
              onRunTap: (run) => _runTap(index, run),
              onNoteTap: editMark,
              onSelectStart: (run, at) => selectStart(index, run, at),
              onSelectExtend: (run, at) => selectExtend(index, run, at),
              onSelectEnd: () {},
              marks: paintMarks(index),
              paneModule: widget.spec.module,
              selection: selectionChapter == index ? selection : null,
            )
          else
            LayoutBuilder(
              builder: (context, constraints) => SizedBox(
                key: const Key('chapter-placeholder'),
                height: _estimatedHeight(index),
              ),
            ),
        ],
      ),
    );
  }
}
