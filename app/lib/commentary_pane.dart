import 'package:material_ui/material_ui.dart';

import 'footnotes_pane.dart' show visibleChapterIndexes;
import 'l10n.dart';
import 'module_images.dart';
import 'passage_preview.dart';
import 'run_hit.dart';
import 'pane_header.dart';
import 'pane_model.dart';
import 'prose_reflow.dart';
import 'settings.dart';
import 'src/rust/api/library.dart';
import 'src/rust/api/typeset.dart';
import 'typeset_prose.dart';

/// Receiver view for a commentary module (ADR 0017): follows a text view's
/// reading position and shows the commentary sections covering the visible
/// verses. Unlike the footnotes pane it carries its own module — the
/// commentary — while the followed pane provides position and chapter
/// spine.
///
/// Commentary is long-form reading, so entries are typeset by the
/// Knuth–Plass engine like the Bible text (ADR 0018) — at the pane's own
/// measure, which reflows freely with pane width and the commentary text
/// size setting. References are tappable runs previewing their passage.
class CommentaryPane extends StatefulWidget {
  const CommentaryPane({
    super.key,
    required this.module,
    this.missingModule,
    required this.modules,
    required this.onModule,
    required this.followedAnchor,
    required this.followedAnchorEnd,
    required this.sourceModule,
    required this.followValue,
    required this.followOptions,
    required this.readingMode,
    required this.onToggleMode,
    required this.badge,
    required this.onFollow,
    required this.onOpenReference,
    this.dragHandle,
    this.onClose,
    this.onWordLookup,
  });

  /// The commentary module shown, and the installed commentaries.
  final String? module;

  /// The code of a module this view names and this device does not
  /// hold (ADR 0039, amended); [module] is null then.
  final String? missingModule;
  final List<ModuleView> modules;
  final ValueChanged<String> onModule;

  /// Canonical "Book.Ch.V" bounds of the followed pane's visible range.
  final String? followedAnchor;
  final String? followedAnchorEnd;

  /// Module code of the followed pane, providing the chapter spine.
  final String? sourceModule;

  final String? followValue;
  final List<FollowOption> followOptions;
  final bool readingMode;
  final VoidCallback onToggleMode;
  final Widget? badge;
  final ValueChanged<String?> onFollow;

  /// Navigate the linked text view to a reference (from a preview).
  final ValueChanged<String> onOpenReference;
  final Widget? dragHandle;
  final VoidCallback? onClose;

  /// A long-pressed word, stripped for dictionary lookup (ADR 0019).
  final WordLookup? onWordLookup;

  @override
  State<CommentaryPane> createState() => _CommentaryPaneState();
}

class _CommentaryPaneState extends State<CommentaryPane> {
  List<ChapterRefView>? _spine;
  String? _spineModule;

  /// Typeset entry layouts per "Book.Ch" — module, typeface, text size
  /// and pane measure all shape them — and the view's place among them
  /// while they are set anew (ADR 0018).
  late final ReflowLayouts<String, List<CommentLayoutView>> _layouts =
      ReflowLayouts((change) {
        if (mounted) setState(change);
      });
  final ProsePlace _place = ProsePlace();
  late final ModuleImages _images = ModuleImages()..addListener(_repaint);

  void _repaint() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _place.dispose();
    _images.dispose();
    super.dispose();
  }

  List<ChapterRefView> _spineFor(String module) {
    if (_spineModule != module) {
      _spine = contents(moduleCode: module);
      _spineModule = module;
    }
    return _spine!;
  }

  void _openPreview(String osis) {
    final settings = SettingsScope.of(context);
    final module = settings.defaultModule ?? widget.sourceModule;
    if (module == null) return;
    showPassagePreview(
      context,
      osis: osis,
      moduleCode: module,
      onOpen: () => widget.onOpenReference(osis),
    );
  }

  void _ensureLayout(String module, String book, int chapter, double ems) {
    _layouts.ensure(
      '$book.$chapter',
      () => layoutComments(
        moduleCode: module,
        bookOsis: book,
        chapter: chapter,
        measureEms: ems,
      ),
      orElse: const [],
      whenSet: (layouts) {
        if (!mounted) return;
        _images.ensure(
          module,
          layouts
              .expand((l) => l.lines.map((line) => line.image))
              .whereType<int>(),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.readingMode) ...[
          PaneHeader(
            title: context.l10n.commentaryTitle,
            badge: widget.badge,
            dragHandle: widget.dragHandle,
            moduleCode: widget.module,
            missingModule: widget.missingModule,
            modules: [
              for (final m in widget.modules)
                (code: m.code, title: m.title, strongs: m.strongs),
            ],
            onModule: widget.modules.isEmpty ? null : widget.onModule,
            followValue: widget.followValue,
            followOptions: widget.followOptions,
            onFollow: widget.onFollow,
            onClose: widget.onClose,
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onToggleMode,
            child: _body(theme),
          ),
        ),
      ],
    );
  }

  Widget _body(ThemeData theme) {
    final missing = widget.missingModule;
    if (missing != null) {
      return _hint(
        theme,
        context.l10n.moduleMissing(missing),
        key: const Key('module-missing'),
      );
    }
    final module = widget.module;
    if (module == null || widget.modules.isEmpty) {
      return _hint(theme, context.l10n.noCommentaryModules);
    }
    final anchor = widget.followedAnchor;
    final sourceModule = widget.sourceModule;
    if (anchor == null || sourceModule == null) {
      return _hint(theme, context.l10n.linkCommentaryHint);
    }
    final spine = _spineFor(sourceModule);
    final indexes = visibleChapterIndexes(
      spine,
      anchor,
      widget.followedAnchorEnd,
    );
    if (indexes.isEmpty) return const SizedBox.shrink();
    final settings = SettingsScope.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // The Bible text's own glyph size times the commentary scale, so
        // reader and commentary set the same face at the same size and
        // leading (ADR 0032). The measure stays free: it reflows with the
        // pane (ADR 0018).
        final fontSize = settings.glyphSize * settings.commentaryScale;
        if (width <= 0 || fontSize <= 0) return const SizedBox.shrink();
        final ems = width / fontSize;
        _layouts.sign(
          text: module,
          setting:
              '${settings.fontFamily}|${fontSize.toStringAsFixed(1)}|'
              '${width.toStringAsFixed(0)}',
        );
        final lineHeight = fontSize * settings.lineSpacing;
        final headingStyle = theme.textTheme.titleSmall;
        final headingHeight =
            ((headingStyle?.fontSize ?? 14) * (headingStyle?.height ?? 1.43))
                .ceilToDouble();
        final extents = <ProseExtent>[];
        final startVerse = _verseOf(anchor);
        final endVerse = _verseOf(widget.followedAnchorEnd ?? '');
        final multiChapter = indexes.length > 1;
        var loading = false;
        final items = <Widget>[];
        for (final index in indexes) {
          final chapter = spine[index];
          final key = '${chapter.bookOsis}.${chapter.chapter}';
          _ensureLayout(module, chapter.bookOsis, chapter.chapter, ems);
          final layouts = _layouts[key];
          if (layouts == null) {
            loading = true;
            continue;
          }
          final visible = layouts.where((c) {
            // An entry is shown while any of its verses is visible.
            if (index == indexes.first &&
                startVerse != null &&
                c.verseEnd < startVerse) {
              return false;
            }
            if (index == indexes.last &&
                endVerse != null &&
                widget.followedAnchorEnd != null &&
                c.verseStart > endVerse) {
              return false;
            }
            return true;
          }).toList();
          if (multiChapter && visible.isNotEmpty) {
            // A fixed height, like every item's: the place is kept by
            // arithmetic on them ([ProsePlace]).
            extents.add((id: null, height: headingHeight + 14));
            items.add(
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: SizedBox(
                  height: headingHeight,
                  child: Text(
                    chapter.heading,
                    style: headingStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            );
          }
          for (final entry in visible) {
            extents.add((
              id: '$key.${entry.verseStart}',
              height: 16 + entry.lines.length * lineHeight,
            ));
            items.add(
              Padding(
                key: Key('comment-$key.${entry.verseStart}'),
                padding: const EdgeInsets.only(top: 6, bottom: 10),
                child: TypesetProse(
                  layout: ProseLayout.ofComment(
                    entry,
                    images: _images.of(module),
                  ),
                  fontSize: fontSize,
                  lineHeightEm: settings.lineSpacing,
                  onLinkTap: _openPreview,
                  onPlainTap: widget.onToggleMode,
                  onWordLongPress: (run) {
                    final word = lookupWord(run);
                    if (word != null) widget.onWordLookup?.call(word);
                  },
                ),
              ),
            );
          }
        }
        if (items.isEmpty) {
          _place.none();
          if (loading) return const SizedBox.shrink();
          return _hint(
            theme,
            context.l10n.noCommentary,
            key: const Key('no-commentary'),
          );
        }
        _place.keep(extents, constraints.maxHeight);
        return ListView(
          key: const Key('commentary-list'),
          controller: _place.scroll,
          padding: EdgeInsets.zero,
          children: items,
        );
      },
    );
  }

  Widget _hint(ThemeData theme, String message, {Key? key}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          message,
          key: key,
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  int? _verseOf(String osis) {
    final parts = osis.split('.');
    return parts.length >= 3 ? int.tryParse(parts[2]) : null;
  }
}
