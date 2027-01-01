# 0008 — Views, position links, and layout objects

- **Status:** accepted (2026-08-22)
- **Builds on:** ADR 0003 (storage), ADR 0004 (sync), ADR 0006 (columns)

## Context

The base requirement of synchronized side-by-side reading generalizes:
Bible text next to a second translation, a commentary, its footnotes, a
dictionary, or a concordance. These differ in how reading position may
flow between them, and a user's arrangement of views is itself state
worth persisting and syncing between devices.

## Decision

- A **view** is an instance of (asset × presentation): a Bible text pane,
  a footnotes pane, later commentary/dictionary/concordance panes. Views
  share the viewport side by side; each text view keeps its own column
  machinery (ADR 0006) within its share.
- Views are connected by **position links**: a directed graph where the
  reading position (canonical book+chapter reference, verse-level later)
  flows from a followed view to its followers. Each view's role constrains
  the graph:
  - **Sender and receiver:** Bible texts, commentaries, versified
    secondary literature.
  - **Receiver only:** footnotes, dictionaries, concordances — they follow
    a text view and can never drive position.
  Mutual following of two text views is permitted; propagation suppresses
  re-emission while a remote position is being applied, so no feedback
  loops occur.
- Positions map between views by **canonical reference** (per ADR 0002's
  versification model), not by line numbers — different modules have
  different line streams.
- A **layout object** is the serializable description of the whole
  arrangement: the ordered list of views with their kind, loaded asset,
  link target, and reading position. It is versioned JSON, persisted in
  the **user store** (the user-data SQLite database of ADR 0003, separate
  from the content library) and later exchanged through the sync op-log
  (ADR 0004) so a reading desk can be resumed on another device.
- **Footnotes** become first-class content: the OSIS importer extracts
  `<note>` elements (previously discarded) into a notes table addressed by
  verse; a footnotes view shows the notes for the followed view's visible
  passage.

## Consequences

- The side-by-side base requirement is one configuration of a general
  mechanism; new view kinds are additive.
- The user store finally exists, giving notes/highlights and the op-log a
  home to grow into.
- Verse-level (rather than chapter-level) link granularity and inline
  footnote markers in the text are deliberate next refinements.

## Amendment (2026-11-14): a stored position is restored to its verse

A view's stored position names chapter and verse, but restoring it —
on a desk switched back to, on the app reopened — stopped at the
chapter's first line. The view now opens on the chapter and moves to
the verse as soon as the chapter is typeset; in the multi-column
reader that is a jump like any other and heads the first column
(ADR 0028). The position is the verse standing at the view's top, so
a view left in the middle of a long verse returns to that verse's
first line, a few lines above where it was.

The single-column reader also reads its position exactly now, from
the geometry of the list — where a chapter's text begins below its
heading, and the line height — instead of estimating it from the
fraction of the chapter scrolled past, which was off by a line or two
and stored the wrong verse in short chapters.

## Amendment (2027-01-01): no view answers the system's "scroll to top"

On iOS a tap on the status bar asks the app to scroll its "primary"
scrollable to the top, and Flutter's scroll views take that role
unasked on a phone or tablet. On a desk that meant the commentary, the
footnotes, the notes and every other view built on a plain list — but
not the Bible text, which drives its own scrolling. And which tap
counts is iOS's call, not the app's: on an iPad the tools button in the
title bar set it off, and a commentary being read returned to its
beginning.

A desk has no primary scrollable. Its views hold reading positions,
and a position changes when the reader moves it or a linked view
does — not as a side effect of a tap elsewhere. The desk's body is
therefore cut off from the screen's primary scroll controller
(`PrimaryScrollController.none`), so each view scrolls with a
controller of its own and the system's request finds nothing to move.
Screens that are one list, like the settings, keep the platform's
behaviour.

## Amendment (2027-01-01): a view opens at its stored place at once

A text view opened at its text's beginning and moved to the stored
place only when the lines of the whole text had been counted. The
columns need that count for their plan; a list of chapters does not.
The count typesets every chapter and takes its time on a phone, and
for that time a reopened app — or one the system had ended in the
background — showed the first chapter of the Bible before it jumped to
where the reader had been.

The place is now taken as soon as the module's chapters are known,
which is before the first frame:

- The list of chapters opens on the stored chapter. When that chapter
  is typeset the list moves to the stored verse in the same frame, so
  the chapter appears at the verse and never at its first line.
- The title names the stored place from the first frame.
- When the count arrives, a view of one column changes nothing: the
  list stands where it was opened, or where the reader has moved it
  since, and the position is read from it. A view of several columns
  plans them from the stored verse's line, as a jump does, and shows
  them at the verse in their first frame.

Until the count arrives, a view of several columns still shows the
list — one column — and then changes to its columns; it shows the
right text while it does. Keeping the count between starts would
remove that change and is left for later.

## Amendment (2027-01-01): a stored place is the line that reads as its verse

A view reports its place as the verse at the start of its top line,
and that line as a rule begins in the tail of a verse begun on a line
before. Restoring the place went to the line where the verse *begins*:
a line or more higher, whose start reads as the verse before. The view
then reported that verse, and the next restore went higher again.
Every restart moved the text up by a verse; with a running app taking
up pulled places (ADR 0014, amended) every change of device would
have.

A stored place now stands for the first line that reads as its verse,
so a view sent there reports the same verse again and stays. A verse
that never starts a line — begun and ended inside one — falls back to
the line it begins in. A verse *asked for* — from the selector, a
reference, a reading plan, the history — still opens at the line the
verse begins in.

The place is exact when the view stood on the first line of the
verse's tail, and at most the verse's remaining lines higher
otherwise: a place names a verse, not a line, and lines differ between
devices anyway.

