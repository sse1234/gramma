# Changelog

All notable changes to gramma. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions
are the app's `pubspec.yaml` version, tags are `v<version>`.

## [Unreleased]

### Added
- Commentaries in SWORD's zCom4 form import: the same package as zCom
  with entries that may pass 64 KiB (ADR 0017).

### Changed
- A commentary entry that starts at verse 0, SWORD's place for an
  introduction, shows without a verse number.

### Fixed
- A running app takes up the reading position another device wrote
  when it returns to the foreground; it used to stay where it was and
  write its old position back (ADR 0014, amended).
- Connecting a device that already has desks no longer replaces one
  device's list of desks with the other's: the lists become one. The
  same holds for desks made on two devices while offline (ADR 0014,
  amended).
- A view whose module is not on this device says so and names it,
  instead of taking another text and writing that into the desk — and
  with sync onto every device. The view shows its module again once it
  is imported. The same holds for a module deleted here (ADR 0039,
  amended).
- A restored reading position no longer moves up by a verse with
  every restart (ADR 0008, amended).
- On iPhone and iPad a commentary, the footnotes or another side view
  no longer returns to its beginning when the status bar is tapped —
  which on an iPad a tap on the tools button counted as (ADR 0008,
  amended).
- The bar of a selection no longer lies over the selected words: a
  selection on the last lines of a view moves the bar to the top
  (ADR 0023, amended).
- A commentary, book, devotional or dictionary view being resized
  keeps its place instead of returning to its beginning, and keeps its
  text on screen while it is set anew (ADR 0018, amended).
- The icon of a note without a pen stands over the last word of its
  verse instead of after it, where it read as the next verse's
  (ADR 0035, amended).
- The app opens at the place it was left at from its first frame; it
  used to show the text's first chapter until the whole text's lines
  were counted, which was visible on a phone (ADR 0008, amended).

## [1.1.8] - 2026-11-14

### Added
- Settings have a Library tab: texts, commentaries, dictionaries, books
  and reading plans can be deleted from the device, and renamed. A
  chosen name survives importing the same file again; notes and
  markings are not touched by a delete (ADR 0039).

### Changed
- Built with Flutter 3.50; the Material widgets come from the
  `material_ui` package, with the package's own translations
  (ADR 0038). Android builds with AGP 9.3.3, Kotlin 2.4.20 and
  Gradle 9.5.0.
- A pen's underline is drawn below the text's baseline with a gap,
  instead of through the letters' feet (ADR 0035, amended).
- The setting "Column turn effort" is called "Page turn effort": it
  governs a turn by a column and by a screen alike, and its value
  names which of the two it is a fraction of.

### Fixed
- Switching desks, and reopening the app, returns each view to the
  verse it was left at instead of the chapter's first line (ADR 0008,
  amended). The single-column reader stores its verse exactly.
- A text imported over itself shows its new content at once, not
  after a restart.

## [1.1.7] - 2026-11-12

### Changed
- "p" closes the reading plan as well as opening it.
- A footnote anchored at a verse's start — a note on the verse as a
  whole, or on the heading above it — is marked after the verse number
  instead of after the verse's first word (ADR 0028, amended).

### Fixed
- Scrolling on Android phones is smooth: a scroll no longer repaints
  every visible chapter and writes the desk to disk with each verse
  passed. The reading position is saved once it rests and when the app
  is left, and the user store commits without waiting for the medium
  (ADR 0037).
- Multi-column views: a jump (selector, reading plan, history, a
  reference, a linked view) counts the columns anew from its target,
  which heads the first column. Jumping to a place before the one the
  columns were counted from no longer lands in columns with headings
  at their feet (ADR 0028, amended).
- A footnote marker at the end of a full line is no longer cut by the
  column's edge ("d" read as "a"): the marker's box holds the lean of
  its slanted letter, on the page and not only in the line breaker's
  count (ADR 0028, amended).
- EPUB import: footnotes kept as a list at each chapter's end are
  read as notes and bound to their markers, instead of being appended
  to the last verse with empty notes at the markers; a note referenced
  from several places shows at each; the list's heading is dropped
  (ADR 0029, amended).
- Document import: chapters headed "Psalm N" are filed under the
  Psalms even without a book title before them, and "1./2. Chronika"
  is recognized as the Chronicles — both books' chapters were merged
  into the book before them.
- Footnotes views list the notes actually in view after a module
  switch and after a reading-plan jump: the text view re-reads its
  column head when the new plan stands and when a chapter's layout
  arrives, instead of carrying the old verse or a chapter-only range.
- A chapter heading could still be left at the foot of a column behind
  the reading position when the only alternative moved an orphan
  farther back; the nearest column now decides (ADR 0028, amended).
- The semicolons between the references of a parallel-passage heading
  no longer paint as links (ADR 0029, amended).
- Reading plans no longer jump a day after the autumn clock change and
  no longer run a day ahead from 1 March: the plan day is counted in
  UTC, and a 365-day plan follows the year it is read in (ADR 0025,
  amended). Plans with 366 entries keep their 29 February.

## [1.1.6] - 2026-10-24

### Added
- "p" opens the reading plan on the desktop.
- Reference links in headings show in the number color, like the
  markers and verse numbers that open something too.

### Fixed
- Footnotes views follow a jump at once: the text view reports the
  column it landed on, not the target it was sent to.
- A jump to a verse whose chapter was not yet typeset landed on the
  chapter's first line; it now completes on the verse when the layout
  arrives (seen mostly on phones).
- Multi-column views no longer leave a chapter heading at the foot of
  a column behind the reading position (ADR 0028, amended).
- A footnote marker at the end of a line is no longer cut by the edge:
  its box carries the italic overhang.
- PDF import: a footnote broken by a page turn continues on the next
  page instead of ending mid-word and spilling into the text.
- Hiding or showing the chrome no longer moves the single-column
  reader by up to a page: the text keeps its pixel position.
- Footnotes views letter notes exactly as the text's markers run: a
  note on a verse the translation omits (such as Acts 8:37) no longer
  shifts the letters of the notes after it; it shows its verse number
  instead.

## [1.1.5] - 2026-10-04

### Added
- Column gap setting (ADR 0034): the space between text columns is the
  reader's, one to four ems of the text size in half-em steps, default
  two (was a fixed 48 px). Side margins stay as they were.
- Marking pens (ADR 0035): the eight mark colors are the reader's —
  hue, strength (how much the mark fades into the paper) and style, a
  wash or an underline — edited in Settings → Appearance or from the
  mark popup, and synced like the marks themselves.
- Notes without a mark (ADR 0035): "note only" in the mark popup
  leaves the text plain and shows a small note icon after the verse;
  tapping it opens the note.
- Turn whole screens (ADR 0036): a Reading setting that pages
  multi-column views by all visible columns at once; Page Up and Page
  Down always do.

## [1.1.4] - 2026-09-27

### Added
- The PDF reader takes pocket-edition Bibles: pages with an offset
  origin, MacRoman fonts, ligatures, two narrow columns, letterspaced
  lines, bold verse numbers, lettered margin notes, and chapter numbers
  drawn rather than set (ADR 0029, refinements of 2026-09-27).
- `inspect_document --osis <file>` exports a Bible import as OSIS XML
  that gramma reads back, for sharing an import without the app.
- ODT import (ADR 0029): a word processor's own file read as written —
  outline headings, a "Buchtitel" paragraph style, "Verszahl" spans as
  verse numbers, inline styles, footnotes with their citation as label.
- Paragraphs travel with the text (ADR 0033): a verse that opens a
  paragraph in its source (OSIS `<p>`, `<lg>`, x-p milestones; SWORD
  modules; imported PDF, EPUB and ODT documents) starts a fresh line in
  the reader, and the OSIS export carries the structure as `<p>`.
  Sources that set every verse as its own paragraph run on as before.
  Texts imported earlier show paragraphs after a fresh import.

### Fixed
- PDF import: a running head sharing its line with the page number no
  longer slips through as a heading (two cells spanning the gutter are
  not a centered title; a digits-only cell marks the line as furniture).

## [1.1.3] - 2026-09-26

### Fixed
- Multi-column views no longer leave a stub column behind the reading
  position after a jump and a menu toggle: the lines before the anchor
  chunk backward from it, so every column is full and only the module's
  first column may be short.
- The single-column reader's chapter heading no longer overlaps the
  first line of text.

## [1.1.2] - 2026-09-26

### Changed
- Presentation is the reader's (ADR 0032): "Text size" is the glyph
  size and "Line length" the measure, shown as characters, both plain
  sliders on the Reading tab. The confirmation dialog and the lock on
  the line width are gone; the typeface dialog no longer warns. A pane
  narrower than one column keeps the text size and takes the widest
  line that fits. Existing installations keep their reading: the glyph
  size is derived once from the stored column width.

### Added
- Text styles (ADR 0031): the weight and slant of chapter and section
  headings, parallel-passage lines, verse numbers, and footnote markers,
  and the size of chapter headings, are settings; line breaks never
  move. The settings screen is split into tabs.
- A divider released near the middle splits the desk evenly, even when
  a text view then carries margins around its columns.

### Fixed
- Imported Bible texts: parallel-passage lines with verse lists or
  cross-chapter ranges ("Kol 2; 2Kor 11,1-4.13-15") are headings, not
  text glued to the previous verse, and their references are links;
  verse lists ("11,1-4.13-15") resolve as one reference.
- The vertical reader's chapter heading has the same presence as the
  column reader's.
- Footnote markers at a column's edge have a finger-sized target.
- The view drag handle is finger-sized on touch screens.
- Line spacing adjusts in steps of 0.05.

## [1.1.1] - 2026-09-19

### Added
- The line width goes down to 4 ems for very large type: lines still
  break and hyphenate instead of holding one word each; line spacing
  goes down to 1.0.

### Fixed
- The first arrow press after a click on a toolbar button pages instead
  of only moving the focus.
- A failed line count after a typeface change no longer leaves the view
  in a single column; it is retried.
- Toggling menus and pane headers keeps the line at the top left where
  it was instead of moving back into the text.

## [1.1.0] - 2026-09-12

### Fixed
- Linux: the app icon shows in launchers, task bars and window
  switchers. The icon set now ships in the standard sizes (16–512 px)
  and the tarball and AppImage carry it together with the desktop
  entry under `share/`; the window icon is also set directly for X11
  sessions.

### Added
- PDF and EPUB import (ADR 0029): Bible texts, commentaries, and
  general books read through one document model; structure inferred
  from layout (headings, paragraphs, lists, tables, footnotes,
  figures); the detected kind is confirmed in an import dialog;
  commentaries anchor to passages with references resolved in context.
  Imported entries set with their formatting: italics, bold, small
  caps, superscript note markers, hanging lists, tables, figures,
  quotations, and footnotes at the entry's end.
- Arch Linux: a `PKGBUILD` (package `gramma-bin`) is rendered for each
  release and attached to it; `makepkg -si` installs the release
  tarball with desktop integration.
- Book views read as one continuous column of sections; references in
  a Bible text's headings (parallel passages) preview their passage.
- Release notes per version for the stores; a closed-loop extraction
  check (`tool/compare_extraction.py`) for the PDF reader.
- Settings shows the app version, build number, and build time.

### Changed
- Menus and pane headers take their own space again (reverting the
  1.0.1 overlay): with them shown, the first lines of a column are no
  longer hidden. Toggling them reflows the text.

## [1.0.1] - 2026-09-05

### Changed
- Menus and pane headers float over the text: showing or hiding them
  no longer moves the reading position, also in multi-column layouts.
- Footnote markers run a–z through the chapter; tapping one lists the
  whole chapter's footnotes with the tapped one highlighted.
- Keyboard paging follows the view you last clicked, dragged, or
  scrolled in; the first arrow press pages immediately.
- Dictionary entries are set ragged-right.
- Headings keep at least three rows of text with them at column ends.

### Added
- Reading plans import from JSON files.
- Optional keep-screen-on while reading.
- Notes overview pane.
- Windows and Linux builds (x64 and ARM64) as GitHub release
  downloads.

### Fixed
- Footnote markers at the right column edge open the popup instead of
  scrolling.
- Follower views report their real visible range to footnotes views.
- Modules with untagged superscriptions import correctly.

## [1.0.0] - 2026-08-29

First release: iOS, iPadOS, macOS (App Store), Android.

[1.1.0]: https://github.com/sse1234/gramma/releases/tag/v1.1.0
[1.0.1]: https://github.com/sse1234/gramma/releases/tag/v1.0.1
