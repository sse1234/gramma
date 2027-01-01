import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'annotations.dart';
import 'mark_paint.dart';
import 'run_hit.dart';
import 'run_paint.dart';
import 'settings.dart';
import 'src/rust/api/typeset.dart';

/// One resolved row of a column: a chapter heading or a typeset text line.
sealed class ColumnRow {
  const ColumnRow(this.row);

  /// Row index within the column (0-based from the top).
  final int row;
}

class HeadingRow extends ColumnRow {
  const HeadingRow(super.row, this.text);

  final String text;
}

class TextRow extends ColumnRow {
  const TextRow(
    super.row,
    this.line,
    this.numberScale,
    this.chapter,
    this.lineIndex,
  );

  final LineView line;
  final double numberScale;

  /// Spine index of the chapter this line belongs to (for note lookup).
  final int chapter;

  /// Index of the line within its chapter's layout (for note icons).
  final int lineIndex;
}

/// Paints one column of the horizontal reader: a fixed window of global
/// lines, with chapter headings flowing inline.
class TypesetColumn extends StatelessWidget {
  const TypesetColumn({
    super.key,
    required this.rows,
    required this.rowCount,
    required this.scale,
    required this.fontSize,
    required this.lineHeight,
    this.onMarkerTap,
    this.onPlainTap,
    this.onSelectStart,
    this.onSelectExtend,
    this.onSelectEnd,
    this.onRunTap,
    this.onNoteTap,
    this.marksByChapter = const {},
    this.paneModule,
    this.selection,
  });

  /// A tap on an inline note marker (ADR 0016); other taps fall through
  /// to [onPlainTap] (the reading-mode toggle).
  final void Function(int chapter, RunView run)? onMarkerTap;
  final VoidCallback? onPlainTap;

  /// Selection gestures (ADR 0023), with the chapter index of the row.
  /// A long press on a word and its drag, with the touch's global
  /// position: the selection bar keeps clear of it (ADR 0023).
  final void Function(int chapter, RunView run, Offset at)? onSelectStart;
  final void Function(int chapter, RunView run, Offset at)? onSelectExtend;
  final VoidCallback? onSelectEnd;

  /// A tap resolved to a word run (marks open their note popup).
  final void Function(int chapter, RunView run)? onRunTap;

  /// A tap on the icon of a note without a pen (ADR 0035).
  final void Function(int chapter, NoteMark mark)? onNoteTap;

  /// Marks per chapter index, resolved for painting.
  final Map<int, List<MarkPaint>> marksByChapter;
  final String? paneModule;

  /// The live selection with its chapter index, if any.
  final (int, VerseSelection)? selection;

  final List<ColumnRow> rows;
  final int rowCount;
  final double scale;
  final double fontSize;
  final double lineHeight;

  TextRow? _rowAt(double dy) {
    final index = dy ~/ lineHeight;
    return rows.whereType<TextRow>().where((r) => r.row == index).firstOrNull;
  }

  void _selectAt(
    Offset position,
    Offset global,
    void Function(int, RunView, Offset) callback,
  ) {
    final hit = _rowAt(position.dy);
    final run = hit == null ? null : runInLine(hit.line, scale, position.dx);
    if (hit != null && run != null && !run.verseNumber && !run.noteMarker) {
      callback(hit.chapter, run, global);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = SettingsScope.of(context);
    final weightEm = settings.fontWeightFor(theme.brightness);
    final family = settings.fontFamily;
    final styles = {for (final e in TextElement.values) e: settings.styleOf(e)};
    final label = rows
        .map(
          (r) => switch (r) {
            HeadingRow(:final text) => text,
            TextRow(:final line) => line.runs.map((run) => run.text).join(' '),
          },
        )
        .join(' ');
    return Semantics(
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          // Markers carry their forgiving halo (ADR 0019), searched
          // across neighboring rows; anything else falls through.
          final marker = markerNear(
            [
              for (final r in rows.whereType<TextRow>())
                (line: r.line, top: r.row * lineHeight),
            ],
            scale,
            fontSize *
                (rows.whereType<TextRow>().firstOrNull?.numberScale ?? 0.65),
            details.localPosition,
          );
          if (marker != null && onMarkerTap != null) {
            final row = rows
                .whereType<TextRow>()
                .where((r) => r.line.runs.contains(marker))
                .firstOrNull;
            if (row != null) {
              onMarkerTap!(row.chapter, marker);
              return;
            }
          }
          if (onNoteTap != null) {
            for (final row in rows.whereType<TextRow>()) {
              final note = noteIconAt(
                [(index: row.lineIndex, top: row.row * lineHeight)],
                scale,
                fontSize,
                marksByChapter[row.chapter] ?? const [],
                details.localPosition,
              );
              if (note != null) {
                onNoteTap!(row.chapter, note);
                return;
              }
            }
          }
          final hit = _rowAt(details.localPosition.dy);
          final run = hit == null
              ? null
              : runInLine(hit.line, scale, details.localPosition.dx);
          if (hit != null &&
              run != null &&
              !run.verseNumber &&
              !run.noteMarker &&
              onRunTap != null) {
            onRunTap!(hit.chapter, run);
          } else {
            onPlainTap?.call();
          }
        },
        onLongPressStart: onSelectStart == null
            ? null
            : (details) => _selectAt(
                details.localPosition,
                details.globalPosition,
                onSelectStart!,
              ),
        onLongPressMoveUpdate: onSelectExtend == null
            ? null
            : (details) => _selectAt(
                details.localPosition,
                details.globalPosition,
                onSelectExtend!,
              ),
        onLongPressEnd: onSelectEnd == null ? null : (_) => onSelectEnd!(),
        child: CustomPaint(
          size: Size.fromHeight(rowCount * lineHeight),
          painter: _ColumnPainter(
            rows: rows,
            scale: scale,
            fontSize: fontSize,
            lineHeight: lineHeight,
            textColor: scheme.onSurface,
            numberColor: scheme.primary,
            weightEm: weightEm,
            family: family,
            styles: styles,
            marksByChapter: marksByChapter,
            paneModule: paneModule,
            selection: selection,
            selectionColor: scheme.primary.withValues(
              alpha: theme.brightness == Brightness.light ? 0.22 : 0.34,
            ),
            brightness: theme.brightness,
            paper: scheme.surface,
          ),
        ),
      ),
    );
  }
}

class _ColumnPainter extends CustomPainter {
  _ColumnPainter({
    required this.rows,
    required this.scale,
    required this.fontSize,
    required this.lineHeight,
    required this.textColor,
    required this.numberColor,
    required this.weightEm,
    required this.family,
    required this.styles,
    required this.marksByChapter,
    required this.paneModule,
    required this.selection,
    required this.selectionColor,
    required this.brightness,
    required this.paper,
  });

  final List<ColumnRow> rows;
  final double scale;
  final double fontSize;
  final double lineHeight;
  final Color textColor;
  final Color numberColor;

  /// Extra stroke weight (user setting) in ems of the font size.
  final double weightEm;

  /// The reading typeface (user setting).
  final String family;

  /// Presence of the text's elements (user settings, ADR 0031).
  final Map<TextElement, ElementStyle> styles;

  final Map<int, List<MarkPaint>> marksByChapter;
  final String? paneModule;
  final (int, VerseSelection)? selection;
  final Color selectionColor;
  final Brightness brightness;

  /// The page color, for the lines drawn into a note icon.
  final Color paper;

  void _paintWashes(Canvas canvas, TextRow row, double y) {
    paintMarkLine(
      canvas,
      row.line,
      y,
      scale,
      fontSize,
      brightness,
      marksByChapter[row.chapter] ?? const [],
      paneModule,
      baseline: runBaseline(family, fontSize),
      lineHeight: lineHeight,
    );
    final sel = selection;
    if (sel != null && sel.$1 == row.chapter) {
      for (final (start, end) in coveredSpans(row.line, sel.$2.coversRun)) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              start * scale - 2,
              y + fontSize * 0.08,
              end * scale + 2,
              y + fontSize * 1.26,
            ),
            const Radius.circular(3),
          ),
          Paint()..color = selectionColor,
        );
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Washes first, text second (see the chapter painter).
    for (final row in rows) {
      if (row is TextRow) {
        _paintWashes(canvas, row, row.row * lineHeight);
      }
    }
    final textStyle = TextStyle(
      fontFamily: family,
      fontSize: fontSize,
      color: textColor,
    );
    final chapter = styles[TextElement.chapterHeading]!;
    final headingStyle = TextStyle(
      fontFamily: family,
      fontSize: fontSize * chapter.scale,
      fontStyle: chapter.italic ? FontStyle.italic : FontStyle.normal,
      color: textColor,
    );
    for (final row in rows) {
      final y = row.row * lineHeight;
      switch (row) {
        case HeadingRow(:final text):
          paintRun(
            canvas,
            text,
            headingStyle,
            Offset(0, y + lineHeight * 0.3),
            extraWeightEm: weightEm + chapter.weightEm,
          );
        case TextRow(
          :final line,
          :final numberScale,
          :final chapter,
          :final lineIndex,
        ):
          final numberStyle = TextStyle(
            fontFamily: family,
            fontSize: fontSize * numberScale,
            color: numberColor,
          );
          for (final run in line.runs) {
            final (style, element) = runStyle(
              run,
              textStyle,
              numberStyle,
              styles,
            );
            paintRun(
              canvas,
              run.text,
              style,
              Offset(run.x * scale, y),
              extraWeightEm: weightEm + (element?.weightEm ?? 0),
            );
          }
          paintNoteIcons(
            canvas,
            lineIndex,
            y,
            scale,
            fontSize,
            marksByChapter[chapter] ?? const [],
            numberColor,
            paper,
          );
      }
    }
  }

  @override
  bool shouldRepaint(_ColumnPainter old) {
    return old.rows != rows ||
        old.scale != scale ||
        old.lineHeight != lineHeight ||
        old.textColor != textColor ||
        old.numberColor != numberColor ||
        old.weightEm != weightEm ||
        old.family != family ||
        !mapEquals(old.styles, styles);
  }
}
