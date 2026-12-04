# Ruled

[![Tests](https://github.com/docOogway/Ruled/actions/workflows/test.yml/badge.svg)](https://github.com/docOogway/Ruled/actions/workflows/test.yml)

**Design your own paper on the Mac and export it as a print-ready PDF.**

Ruled is a small, focused macOS app for making custom paper: grids, lined sheets, dot grids,
isometric or hexagon paper, planner layouts with boxes and dividers. Pick a size, set the grid
in millimetres, draw a few shapes, and export a vector PDF at the exact paper size, ready to
print or to use as a template in note-taking apps like GoodNotes or Notability.

## Features

- **Paper**: A3, A4, A5, US Letter or any custom size; portrait or landscape; any colour, plus a
  one-click dark-paper preset.
- **Grids**: squares, dots, lined, rectangles, isometric (adjustable angle), triangles, hexagons
  and polar. Spacing, row height, margins, line width and colour are all set in mm. Squares,
  dots, lined and rectangles use whole cells centred inside the margins; the other patterns fill
  the whole area inside the margins.
- **Visible grid and subgrid**: the spacing and margins define a global grid that shapes snap to;
  the visible grid can start at any column or row and leave columns or rows empty at the end
  (e.g. room for a header). A subgrid divides each cell into 2–10 parts with its own width,
  colour and line style. The global grid can be shown as faint guides on screen.
- **Line styles**: solid, dashed or dotted for the grid, the subgrid, shapes and grids in shapes.
- **Shapes**: lines, rectangles (with rounded corners) and ellipses, drawn with the mouse, with
  line colour, width, style and fill. Rectangles can show only some borders (top, left, bottom,
  right); rectangles and ellipses can contain their own grid (squares, lined, columns or dots).
- **Editing**: snap to grid; click, Shift-click or drag a box to select; drag to move; arrow keys
  to nudge; cut, copy, paste, duplicate; full undo and redo.
- **Zoom and pan**: pinch, ⌘-scroll or ⌘+/⌘− zoom around the pointer (up to 800%); scroll to
  pan while zoomed in; at fit size the page re-centres itself.
- **Rulers** (⌘R): on-screen measurements of the page, the margins, the number of cells and the
  selected shape. They are never exported.
- **Documents**: designs are saved as `.ruled` files, with autosave, Open Recent and versions.
- **Export** (⌘E, or the toolbar button): a vector PDF at the real paper size
  (1 mm = 72/25.4 pt) with exactly the line widths you set (the screen keeps hairlines visible).

## Requirements

- macOS 14 Sonoma or later
- Xcode 26 or later to build

## Building

1. Clone the repository and open `Ruled.xcodeproj`.
2. To sign with your own Apple Developer team, create `Config/Local.xcconfig`. It is ignored by
   git. Put your team ID in it:

   ```
   DEVELOPMENT_TEAM = YOURTEAMID
   ```

   Without it, choose a team in Xcode when asked, or build with signing disabled.
3. Build and run (⌘R). Run the tests with ⌘U.

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Export PDF | ⌘E |
| Zoom in / out | ⌘+ / ⌘−, pinch, or ⌘-scroll |
| Fit page to window | ⌘0 |
| Pan while zoomed in | Scroll (two fingers or mouse wheel) |
| Rulers on/off | ⌘R |
| Duplicate | ⌘D |
| Cut / Copy / Paste | ⌘X / ⌘C / ⌘V |
| Select all | ⌘A |
| Delete selection | Delete |
| Nudge 1 mm (Shift: 5 mm) | Arrow keys |
| Deselect | Esc |

## File format

A `.ruled` file is plain JSON (Quick Look and text editors can open it): a `version` number, paper
size and colour, grid settings, and a list of shapes, with all positions in millimetres from the
top-left corner. Colours are stored as extended sRGB components `[r, g, b, a]`.

Older files keep opening in newer versions: missing fields use their defaults and out-of-range
numbers are clamped to the limits the app allows (unknown grid styles fall back to squares and
unknown shape types are skipped, e.g. in a hand-edited file).

A file with a higher `version` than the app supports is refused with a message to update Ruled,
rather than opened, so an older version can never drop parts of it and save over it.

## Project layout

```
Ruled/
  RuledApp.swift          App entry point (document-based)
  Paper.swift             Data model, colours, .ruled document type
  PaperRenderer.swift     Grid and shape drawing, snapping, PDF export
  PaperMeasurements.swift On-screen rulers
  PaperEditorView.swift   Canvas, selection, keyboard, clipboard, toolbar
  PaperSidebar.swift      Paper, grid and shape settings
RuledTests/               Swift Testing unit tests
Config/Signing.xcconfig   Optional local signing settings
```

## Contributing

Issues and pull requests are welcome. Please keep the app small and focused on designing paper.

## AI usage

Ruled was built with substantial help from an AI coding assistant, Claude by Anthropic, used
through Claude Code. Most of the code, the tests and this README were written by the assistant
under the author's direction. The author decided what to build and how it should work, reviewed
the changes, and tested the app. Please review and test the code as you would any other
contribution, and report anything that doesn't work as expected.

## License

Released under the [MIT License](LICENSE).
