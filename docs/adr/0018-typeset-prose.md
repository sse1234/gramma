# 18. Typeset prose: the engine beyond the Bible text

Date: 2026-08-26

## Status

Accepted

## Context

Commentary entries (ADR 0017) first rendered as plain Flutter text with
per-view size scales, like footnotes and previews. But commentaries are
a different category of text: not glance material, but prose read in
long stints — it deserves the same Knuth–Plass treatment that defines
the reading views. Unlike the Bible text, commentary does not carry the
protected canonical measure (ADR 0007): there is no same-words-per-line
doctrine to protect for secondary literature.

## Decision

- `layout_prose` in the core: an entry = optional label (set at
  verse-number scale, bound unbreakably to what follows), optional
  level-1 heading directly above its body, and justified, hyphenated
  paragraphs separated by one blank line. Same items, same breaker,
  same glue setting, same escalation passes as `layout_verses`.
- Runs gain `link: Option<u32>`: a reference word carries the index of
  its entry's reference. This generalizes words-as-objects (ADR 0016) —
  interactivity is now a property a layout can assign to any run, and
  the pure hit-testing resolves it with zero new machinery. Dictionaries
  will attach lookups the same way.
- The commentary renders with the Bible text's exact properties minus
  the fixed measure: its glyph size is the reader's own em —
  min(pane width, column width) / measure — times the commentary scale
  (default 1.0 = pixel-identical twins), with the same line spacing
  setting, typeface, and weight stroke. Only the measure stays free: it
  reflows with the pane — deliberately unprotected. The same rule will
  apply to secondary literature later.
- A structural tiling change (new pane, drag into or out of a column,
  close) and a desktop window resize snap all column boundaries to
  whole Bible-column multiples immediately — the same snap a divider
  release applies — so the text views never sit off the grid.
- Headings in engine-typeset text gain their weight by stroke, never by
  `FontWeight`: painted advances must match the engine's regular-face
  measurements, and a variable font (Literata) instantiates a genuinely
  wider real semibold, gluing heading words together. This rule binds
  every painter of measured runs; standalone whole-string labels may
  use real weights.
- One painting path: `paintRun` with the per-brightness weight stroke,
  so commentary text carries the user's font weight exactly like the
  reader. References paint underlined in the accent color; labels use
  the verse-number style.
- Entry layouts are computed asynchronously per chapter and cached
  against a signature of module, typeface, text size, and pane width.

## Consequences

- The engine is no longer Bible-shaped: any verse-anchored prose
  (dictionary articles, user notes) can be typeset with one call — the
  view supplies label, heading, paragraphs, and link ranges.
- Painted prose exposes its text through semantics labels, like
  chapters; tests assert content there and tap references at positions
  recomputed from the deterministic layout.
- Commentary reflow is width-dependent by design. If the canonical
  measure doctrine (ADR 0007) is ever relaxed for the Bible text, this
  pane is the working precedent for how unprotected measures feel.
- The footnotes pane and previews stay plain text: they are short
  glance material, and their scales already serve them well.

## Amendment (2027-01-01): a view of prose keeps its place while it is set anew

The measure of the prose views is free, so dragging the divider beside
one sets its text anew with every pixel. Each view dropped its layouts
at a new width and showed nothing until the next arrived; its list went
with them and came back at the beginning, whatever had been read. That
held for the commentary, the book, the devotional and the dictionary
entry alike.

Two things changed, in code the four views share
(`app/lib/prose_reflow.dart`):

- The layouts last shown stay on screen until the new ones arrive —
  the same text at a measure a few pixels off — so the view neither
  blinks nor loses its list. A result that arrives for a width the view
  has left again replaces what is shown all the same: it is nearer to
  the current width. Another module's layouts are never kept.
- The view's place is an entry and a fraction of its height, not a
  pixel offset: the entry standing at the view's top and how far into
  it the view is scrolled. When the same entries arrive at other
  heights, the list is moved to that place while it is laid out, so no
  frame shows another one. Every item therefore has a height known from
  its layout — lines times leading, and a fixed height for a chapter's
  heading in the commentary.

The book is a list of sections built as they scroll into view, opened
at any of them, and it counts its pixels from the section it was last
opened at or jumped to. Its place is kept by the same rule with the
arithmetic its list needs: the heights of the sections between that
one and the one at the top. A section not yet set counts with the room
held for it.

The place is a fraction, not a character: after a reflow the line at
the top is the one the same share of the entry's lines down, which for
long entries can be a line off. A view standing at the end of its text
stays at the end. When the linked text moves and a commentary's
entries themselves change, the view follows as before.
