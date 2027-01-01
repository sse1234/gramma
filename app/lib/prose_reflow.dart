import 'package:flutter/widgets.dart';

/// What the views of typeset prose share when their text is set anew
/// (ADR 0018, amended 2027-01-01): the commentary, the book, the
/// devotional and the dictionary entry reflow freely with their width,
/// so dragging a divider beside one sets its text again with every
/// pixel. Two things keep that from being seen: the layouts last shown
/// stay until the new ones arrive ([ReflowLayouts]), and the view's
/// place is kept by what stands at its top, not by a pixel offset
/// ([ProsePlace]).

/// The layouts of one view, by key, at its current measure — and those
/// last shown of the same text at another, which stay on screen until
/// they are replaced.
class ReflowLayouts<K, V> {
  /// [_update] is the view's `setState`, doing nothing once the view
  /// is gone.
  ReflowLayouts(this._update);

  final void Function(VoidCallback change) _update;
  final Map<K, V> _set = {};
  final Map<K, V> _shown = {};
  final Set<K> _pending = {};
  String _text = '';
  String _setting = '';

  /// Counts every change to what [operator []] returns.
  int revision = 0;

  /// Declares what the view shows now: [text] names the content — the
  /// module, the language — and [setting] how it is set: typeface,
  /// size, width. At another setting the layouts in hand are kept to
  /// be shown meanwhile; another text's are never shown.
  void sign({required String text, required String setting}) {
    if (text == _text && setting == _setting) return;
    if (text == _text) {
      _shown.addAll(_set);
    } else {
      _shown.clear();
    }
    _text = text;
    _setting = setting;
    _set.clear();
    _pending.clear();
    revision++;
  }

  /// The layout to show for [key]: set as declared, or else the one
  /// last shown.
  V? operator [](K key) => _set[key] ?? _shown[key];

  /// Whether [key]'s layout is on its way.
  bool isPending(K key) => _pending.contains(key);

  /// Requests [key]'s layout unless it is set or on its way. A request
  /// that fails sets [orElse]; one that answers null, or fails without
  /// [orElse], sets nothing and may be asked again. [whenSet] hears of
  /// a layout set as declared.
  void ensure(
    K key,
    Future<V?> Function() request, {
    V? orElse,
    void Function(V layout)? whenSet,
  }) {
    if (_set.containsKey(key) || _pending.contains(key)) return;
    _pending.add(key);
    final text = _text;
    final setting = _setting;
    void deliver(V? layout, {required bool failed}) {
      if (text != _text) return;
      if (setting != _setting) {
        // Set for a measure the view has left again — and still nearer
        // to the current one than what is shown.
        if (layout != null && !failed) {
          _update(() {
            _shown[key] = layout;
            revision++;
          });
        }
        return;
      }
      _update(() {
        _pending.remove(key);
        if (layout != null) {
          _set[key] = layout;
          _shown.remove(key);
        }
        revision++;
      });
      if (layout != null && !failed) whenSet?.call(layout);
    }

    request().then(
      (layout) => deliver(layout, failed: false),
      onError: (Object _) => deliver(orElse, failed: true),
    );
  }
}

/// One item of a scrolled view of prose: the entry it is, or null for
/// what is none — a heading —, and its height.
typedef ProseExtent = ({String? id, double height});

/// The place of a scrolled view of prose: the entry at its top and how
/// far into it the view stands, as a fraction of the entry's height.
/// The view scrolls with [scroll] and hands [keep] what it holds with
/// every build.
class ProsePlace {
  ProsePlace() {
    scroll.addListener(_track);
  }

  /// The view's scrolling. It never restores an offset by itself: the
  /// place is kept here.
  final ScrollController scroll = ScrollController(keepScrollOffset: false);

  List<ProseExtent> _extents = const [];
  String? _id;
  double _fraction = 0;
  bool _disposed = false;

  void _track() {
    if (_disposed || !scroll.hasClients) return;
    final offset = scroll.offset;
    _id = null;
    if (offset <= 0) return;
    var top = 0.0;
    for (final extent in _extents) {
      if (extent.id != null && offset < top + extent.height) {
        _id = extent.id;
        _fraction = ((offset - top) / extent.height).clamp(0.0, 1.0);
        return;
      }
      top += extent.height;
    }
  }

  /// Takes what the view holds now, top to bottom, in a view
  /// [viewHeight] high. When these are the same entries at other
  /// heights — the text set anew — the view is moved to where it stood:
  /// the same entry, as far into it. Called while the view is being
  /// laid out, so no frame shows another place.
  void keep(List<ProseExtent> extents, double viewHeight) {
    final before = _extents;
    _extents = extents;
    if (!scroll.hasClients) {
      _id = null;
      return;
    }
    var reflowed = before.length == extents.length;
    var changed = false;
    for (var i = 0; reflowed && i < extents.length; i++) {
      reflowed = before[i].id == extents[i].id;
      changed = changed || before[i].height != extents[i].height;
    }
    if (!reflowed) {
      // Other entries — the view follows what it is linked to, or
      // shows something else: its place is read again once they are
      // laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) => _track());
      return;
    }
    final id = _id;
    if (!changed || id == null) return;
    var top = 0.0;
    double? target;
    for (final extent in extents) {
      if (extent.id == id) target = top + _fraction * extent.height;
      top += extent.height;
    }
    if (target == null) return;
    final max = top > viewHeight ? top - viewHeight : 0.0;
    scroll.position.correctPixels(target.clamp(0.0, max));
  }

  /// The view shows no entries now.
  void none() {
    _extents = const [];
    _id = null;
  }

  void dispose() {
    _disposed = true;
    scroll.dispose();
  }
}
