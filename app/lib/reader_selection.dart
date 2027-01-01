import 'package:material_ui/material_ui.dart';

import 'annotations.dart';
import 'l10n.dart';
import 'mark_paint.dart';
import 'mark_popup.dart';
import 'pane_model.dart';
import 'pens.dart';
import 'src/rust/api/library.dart';
import 'src/rust/api/references.dart';
import 'src/rust/api/typeset.dart';

/// Live word selection and marks of a text view (ADR 0023): the
/// long-press range, its floating bar, and the mark popups. The host
/// supplies its chapters, its module, and the word lookup; everything
/// else about selecting and marking lives here.
mixin ReaderSelection<T extends StatefulWidget> on State<T> {
  /// The chapters a selection indexes into.
  List<ChapterRefView> get spine;

  /// The module the marks belong to.
  String? get paneModule;

  /// Where a selected word is looked up (ADR 0019).
  WordLookup? get wordLookup;

  /// The chapter's layout, once typeset — note icons anchor on it.
  ChapterLayoutView? layoutOf(int chapterIndex);

  /// The chapter index the selection belongs to, the long-press anchor
  /// run, and the normalized range.
  int? selectionChapter;
  RunView? _selectionAnchor;
  VerseSelection? selection;

  /// Where the selecting touch has been, as heights in the view: its
  /// highest and lowest point. The selected words lie between them, so
  /// the bar is placed clear of that span (ADR 0023).
  double? _touchTop;
  double? _touchBottom;
  double? _touchLatest;

  /// The text area a selection is made in: what the bar floats over.
  final GlobalKey selectionAreaKey = GlobalKey();

  double? _touchHeight(Offset? at) {
    if (at == null) return null;
    final box = selectionAreaKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.globalToLocal(at).dy : null;
  }

  void selectStart(int chapterIndex, RunView run, [Offset? at]) {
    final y = _touchHeight(at);
    setState(() {
      selectionChapter = chapterIndex;
      _selectionAnchor = run;
      selection = VerseSelection.ofRun(run);
      _touchTop = _touchBottom = _touchLatest = y;
    });
  }

  void selectExtend(int chapterIndex, RunView run, [Offset? at]) {
    final anchor = _selectionAnchor;
    if (anchor == null || chapterIndex != selectionChapter) return;
    final y = _touchHeight(at);
    setState(() {
      selection = VerseSelection.between(anchor, run);
      if (y != null) {
        final top = _touchTop, bottom = _touchBottom;
        _touchTop = top == null || y < top ? y : top;
        _touchBottom = bottom == null || y > bottom ? y : bottom;
        _touchLatest = y;
      }
    });
  }

  void clearSelection() {
    if (selection == null) return;
    setState(() {
      selection = null;
      _selectionAnchor = null;
      selectionChapter = null;
      _touchTop = _touchBottom = _touchLatest = null;
    });
  }

  /// The height of the selection bar's row of actions.
  static const double selectionBarHeight = 48;

  /// Whether the bar stands at the top of a text area [areaHeight]
  /// high instead of its usual place at the bottom: when the selecting
  /// touch reached into the band the bar covers there. The band is the
  /// bar and one [lineHeight] — the touched line may reach that far
  /// below the finger. A selection that reaches both bands leaves the
  /// edge the finger is at.
  bool selectionBarOnTop(double areaHeight, double lineHeight) {
    final top = _touchTop, bottom = _touchBottom, latest = _touchLatest;
    if (top == null || bottom == null || latest == null) return false;
    final band = selectionBarHeight + lineHeight;
    final bottomTaken = bottom > areaHeight - band;
    if (!bottomTaken) return false;
    final topTaken = top < band;
    if (!topTaken) return true;
    return latest > areaHeight / 2;
  }

  /// The last mark covering [run] in its chapter, if any. A note
  /// without a pen covers no word: its icon is the way in (ADR 0035).
  NoteMark? markCovering(int chapterIndex, RunView run) {
    final chapter = spine[chapterIndex];
    return Annotations.forChapter(chapter.bookOsis, chapter.chapter)
        .where(
          (m) => m.colorIndex != Pens.none && markCoversRun(m, run, paneModule),
        )
        .lastOrNull;
  }

  String selectionLabel(int chapterIndex, VerseSelection sel) {
    final chapter = spine[chapterIndex];
    final start = formatReference(
      osis: '${chapter.bookOsis}.${chapter.chapter}.${sel.verseStart}',
    );
    return sel.verseStart == sel.verseEnd ? start : '$start–${sel.verseEnd}';
  }

  void selectionDictionary() {
    final sel = selection;
    final chapterIndex = selectionChapter;
    final word = sel?.word;
    if (sel == null || chapterIndex == null || word == null) return;
    final chapter = spine[chapterIndex];
    clearSelection();
    wordLookup?.call(
      word,
      module: paneModule,
      bookOsis: chapter.bookOsis,
      chapter: chapter.chapter,
      verse: sel.verseStart,
    );
  }

  void selectionMark() {
    final sel = selection;
    final chapterIndex = selectionChapter;
    final module = paneModule;
    if (sel == null || chapterIndex == null || module == null) return;
    final chapter = spine[chapterIndex];
    final draft = NoteMark(
      id: Annotations.newId(),
      module: module,
      bookOsis: chapter.bookOsis,
      chapter: chapter.chapter,
      verseStart: sel.verseStart,
      verseEnd: sel.verseEnd,
      startOffset: sel.startOffset,
      endOffset: sel.endOffset,
      colorIndex: 0,
      text: '',
      created: DateTime.now().toUtc().toIso8601String(),
    );
    showMarkPopup(
      context,
      title: selectionLabel(chapterIndex, sel),
      draft: draft,
      isNew: true,
      onSave: (mark) {
        Annotations.save(mark);
        clearSelection();
        setState(() {});
      },
    );
  }

  void editMark(NoteMark mark) {
    showMarkPopup(
      context,
      title:
          formatReference(osis: mark.osis.split('-').first) +
          (mark.verseStart == mark.verseEnd ? '' : '–${mark.verseEnd}'),
      draft: mark,
      isNew: false,
      onSave: (updated) {
        Annotations.save(updated);
        setState(() {});
      },
      onDelete: () {
        Annotations.delete(mark.id);
        setState(() {});
      },
    );
  }

  /// Marks of one chapter resolved for the painters: their pens, or the
  /// anchors of their icons (ADR 0035).
  /// Resolved marks per chapter, kept until the annotations, the pens,
  /// or the chapter's layout change (ADR 0037). The painters repaint
  /// when handed a different list, so a rebuild for any other reason —
  /// the reading position moving with every verse scrolled past — must
  /// hand them the same one.
  final Map<int, _ResolvedMarks> _markCache = {};

  List<MarkPaint> paintMarks(int chapterIndex) {
    if (chapterIndex >= spine.length) return const [];
    final chapter = spine[chapterIndex];
    final layout = layoutOf(chapterIndex);
    final cached = _markCache[chapterIndex];
    if (cached != null &&
        cached.annotations == Annotations.revision.value &&
        cached.pens == Pens.revision.value &&
        cached.bookOsis == chapter.bookOsis &&
        cached.chapter == chapter.chapter &&
        identical(cached.layout, layout)) {
      return cached.marks;
    }
    final marks = MarkPaint.resolve(
      Annotations.forChapter(chapter.bookOsis, chapter.chapter),
      layout,
    );
    if (_markCache.length > 64) _markCache.clear();
    _markCache[chapterIndex] = _ResolvedMarks(
      annotations: Annotations.revision.value,
      pens: Pens.revision.value,
      bookOsis: chapter.bookOsis,
      chapter: chapter.chapter,
      layout: layout,
      marks: marks,
    );
    return marks;
  }

  /// The floating bar of an active selection: its reference, dictionary
  /// lookup, mark, and close. It stands at the bottom of the text, or
  /// [onTop] when the selection is there ([selectionBarOnTop]).
  Widget selectionBar(ThemeData theme, {bool onTop = false}) {
    final sel = selection!;
    final chapterIndex = selectionChapter!;
    return Material(
      key: const Key('selection-bar'),
      elevation: 6,
      color: theme.colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: onTop,
        bottom: !onTop,
        child: SizedBox(
          height: selectionBarHeight,
          child: Row(
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  selectionLabel(chapterIndex, sel),
                  key: const Key('selection-label'),
                  style: theme.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const Key('selection-dictionary'),
                tooltip: context.l10n.dictionaryTitle,
                icon: const Icon(Icons.translate_outlined, size: 20),
                onPressed: sel.word == null ? null : selectionDictionary,
              ),
              IconButton(
                key: const Key('selection-mark'),
                tooltip: context.l10n.markSelection,
                icon: const Icon(Icons.brush_outlined, size: 20),
                onPressed: selectionMark,
              ),
              IconButton(
                key: const Key('selection-close'),
                icon: const Icon(Icons.close, size: 20),
                onPressed: clearSelection,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One chapter's resolved marks and what they were resolved from.
class _ResolvedMarks {
  const _ResolvedMarks({
    required this.annotations,
    required this.pens,
    required this.bookOsis,
    required this.chapter,
    required this.layout,
    required this.marks,
  });

  final int annotations;
  final int pens;
  final String bookOsis;
  final int chapter;
  final ChapterLayoutView? layout;
  final List<MarkPaint> marks;
}
