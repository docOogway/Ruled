//
//  PaperEditorView.swift
//  Ruled
//
//  The single window: the paper on the left, settings on the right, tools and PDF export in the
//  toolbar. Select tool: click a shape to select it (Shift-click adds/removes), drag on empty
//  paper for a selection box, drag a selected shape to move the selection, Delete removes it,
//  arrow keys nudge (Shift = 5 mm), Esc deselects.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Tool: Hashable {
    case select
    case draw(ShapeKind)
}

/// Draws the paper. The paper size is animatable, so changing size or orientation morphs smoothly
/// (frame and grid together) instead of jumping.
struct PaperCanvas: View, Animatable {
    var sizeMM: CGSize
    let paper: Paper
    let selection: Set<UUID>
    let draft: PaperShape?
    let marqueeMM: CGRect?
    let showRulers: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(sizeMM.width, sizeMM.height) }
        set { sizeMM = CGSize(width: newValue.first, height: newValue.second) }
    }

    var body: some View {
        Canvas { context, size in
            PaperRenderer.draw(paper, in: &context, size: size, sizeMM: sizeMM, selection: selection, draft: draft)
            let scale = size.width / sizeMM.width
            if let m = marqueeMM {
                let r = m.applying(CGAffineTransform(scaleX: scale, y: scale))
                context.fill(Path(r), with: .color(.accentColor.opacity(0.12)))
                context.stroke(Path(r), with: .color(.accentColor), lineWidth: 1)
            }
            if showRulers {
                let target = draft ?? (selection.count == 1 ? paper.shapes.first { selection.contains($0.id) } : nil)
                PaperRenderer.drawMeasurements(paper, sizeMM: sizeMM, target: target, in: &context, size: size)
            }
        }
    }
}

struct PaperEditorView: View {
    /// The open document. Every change made through this binding is undoable (SwiftUI registers
    /// value-type document edits with the window's undo manager) and marks the file as edited.
    @Binding var document: PaperDocument
    /// Where the document is saved (nil until first saved); names the exported PDF.
    var fileURL: URL? = nil
    @State private var tool: Tool = .select
    @State private var snapToGrid = true
    @State private var showRulers = false
    @State private var selection: Set<UUID> = []
    @State private var draft: PaperShape? = nil
    @State private var marquee: (start: CGPoint, current: CGPoint, additive: Bool)? = nil
    @State private var moveOrigins: [UUID: PaperShape]? = nil
    @State private var moveAnchor: UUID? = nil
    /// Shapes being dragged, shown in place of the originals until the drag ends (one undo step).
    @State private var movePreview: [UUID: PaperShape] = [:]
    /// How many times the current clipboard was pasted (each paste lands one step further).
    @State private var pasteOffsetSteps = 0
    @State private var defaults = PaperShape(kind: .line, start: .zero, end: .zero)
    @FocusState private var canvasFocused: Bool

    private var paper: Paper { document.paper }

    /// The paper as shown: the document, with any shapes being dragged at their preview position.
    private var displayedPaper: Paper {
        guard !movePreview.isEmpty else { return paper }
        var p = paper
        p.shapes = p.shapes.map { movePreview[$0.id] ?? $0 }
        return p
    }

    var body: some View {
        HStack(spacing: 0) {
            canvas
            Divider()
            PaperSidebar(paper: $document.paper, selection: $selection, defaults: $defaults)
                .frame(width: 290)
        }
        .toolbar { toolbar }
        .onChange(of: paper.isDark) { _, dark in
            // New shapes follow the paper: dark ink on light paper, light ink on dark paper.
            defaults.strokeColor = dark ? Paper.darkInkColor : Paper.lightInkColor
        }
    }

    // MARK: - Canvas

    private var canvas: some View {
        GeometryReader { geo in
            let paperMM = paper.sizeMM
            let scale = max(0.5, min((geo.size.width - 48) / paperMM.width, (geo.size.height - 48) / paperMM.height))
            PaperCanvas(sizeMM: paperMM, paper: displayedPaper, selection: selection, draft: draft,
                        marqueeMM: marqueeRect, showRulers: showRulers)
                .frame(width: paperMM.width * scale, height: paperMM.height * scale)
                .animation(.snappy(duration: 0.35), value: paperMM)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { dragChanged($0, scale: scale) }
                        .onEnded { dragEnded($0, scale: scale) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .focusable()
        .focusEffectDisabled()
        .focused($canvasFocused)
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in deleteSelection(); return .handled }
        .onKeyPress(.escape) { selection = []; return .handled }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let step: CGFloat = press.modifiers.contains(.shift) ? 5 : 1
            switch press.key {
            case .leftArrow: nudge(CGSize(width: -step, height: 0))
            case .rightArrow: nudge(CGSize(width: step, height: 0))
            case .upArrow: nudge(CGSize(width: 0, height: -step))
            default: nudge(CGSize(width: 0, height: step))
            }
            return selection.isEmpty ? .ignored : .handled
        }
        .onDeleteCommand { deleteSelection() }
        // Edit menu: Cut / Copy / Paste / Select All act on shapes while the paper has focus
        // (text fields in the sidebar keep their own copy and paste).
        .onCommand(#selector(NSText.copy(_:))) { copySelection() }
        .onCommand(#selector(NSText.cut(_:))) { copySelection(); deleteSelection() }
        .onCommand(#selector(NSText.paste(_:))) { pasteShapes() }
        .onCommand(#selector(NSResponder.selectAll(_:))) { selection = Set(paper.shapes.map(\.id)) }
        .focusedSceneValue(\.duplicateShapes, selection.isEmpty ? nil : { duplicateSelection() })
    }

    private var marqueeRect: CGRect? {
        guard let m = marquee else { return nil }
        return CGRect(x: min(m.start.x, m.current.x), y: min(m.start.y, m.current.y),
                      width: abs(m.current.x - m.start.x), height: abs(m.current.y - m.start.y))
    }

    private func mm(_ p: CGPoint, _ scale: CGFloat) -> CGPoint { CGPoint(x: p.x / scale, y: p.y / scale) }
    private func snapped(_ p: CGPoint) -> CGPoint { snapToGrid ? PaperRenderer.snap(p, in: paper) : p }
    private var shiftDown: Bool { NSEvent.modifierFlags.contains(.shift) }

    private func dragChanged(_ value: DragGesture.Value, scale: CGFloat) {
        canvasFocused = true
        let start = mm(value.startLocation, scale), now = mm(value.location, scale)
        switch tool {
        case .draw(let kind):
            var shape = defaults
            shape.id = draft?.id ?? UUID()
            shape.kind = kind
            shape.start = snapped(start)
            shape.end = snapped(now)
            draft = shape
        case .select:
            if moveOrigins == nil && marquee == nil {
                beginSelectDrag(at: start, scale: scale)
            }
            if marquee != nil {
                marquee?.current = now
            } else if let origins = moveOrigins, let anchorID = moveAnchor, let anchor = origins[anchorID] {
                // The grabbed shape's start point lands on the grid; the rest of the selection follows.
                let target = snapped(CGPoint(x: anchor.start.x + now.x - start.x, y: anchor.start.y + now.y - start.y))
                let delta = CGSize(width: target.x - anchor.start.x, height: target.y - anchor.start.y)
                movePreview = origins.mapValues { var moved = $0; moved.offset(by: delta); return moved }
            }
        }
    }

    private func beginSelectDrag(at point: CGPoint, scale: CGFloat) {
        guard let hit = paper.shapes.last(where: { $0.contains(point, tolerance: 6 / scale) }) else {
            marquee = (point, point, shiftDown)
            if !shiftDown { selection = [] }
            return
        }
        if shiftDown {
            if selection.contains(hit.id) { selection.remove(hit.id) } else { selection.insert(hit.id) }
            marquee = (point, point, true)   // swallow the rest of this click
            return
        }
        if !selection.contains(hit.id) { selection = [hit.id] }
        moveAnchor = hit.id
        moveOrigins = Dictionary(uniqueKeysWithValues: paper.shapes
            .filter { selection.contains($0.id) }.map { ($0.id, $0) })
    }

    private func dragEnded(_ value: DragGesture.Value, scale: CGFloat) {
        switch tool {
        case .draw:
            if let shape = draft, hypot(shape.end.x - shape.start.x, shape.end.y - shape.start.y) > 0.5 {
                document.paper.shapes.append(shape)
                selection = [shape.id]
            }
            draft = nil
        case .select:
            if let rect = marqueeRect, let m = marquee, rect.width > 0.5 || rect.height > 0.5 {
                let inside = Set(paper.shapes.filter { $0.rect.insetBy(dx: -0.01, dy: -0.01).intersects(rect) }.map(\.id))
                selection = m.additive ? selection.union(inside) : inside
            }
            if !movePreview.isEmpty, movePreview.contains(where: { moveOrigins?[$0.key] != $0.value }) {
                let preview = movePreview
                document.paper.shapes = paper.shapes.map { preview[$0.id] ?? $0 }
            }
            movePreview = [:]
            marquee = nil
            moveOrigins = nil
            moveAnchor = nil
        }
    }

    private func deleteSelection() {
        guard !selection.isEmpty else { return }
        let ids = selection
        document.paper.shapes.removeAll { ids.contains($0.id) }
        selection = []
    }

    private func nudge(_ d: CGSize) {
        guard !selection.isEmpty else { return }
        let ids = selection
        for i in document.paper.shapes.indices where ids.contains(document.paper.shapes[i].id) {
            document.paper.shapes[i].offset(by: d)
        }
    }

    // MARK: - Clipboard

    private static let shapesPasteboardType = NSPasteboard.PasteboardType("io.github.docoogway.ruled.shapes")

    private var selectedShapes: [PaperShape] { paper.shapes.filter { selection.contains($0.id) } }

    private func copySelection() {
        guard !selection.isEmpty, let data = try? JSONEncoder().encode(selectedShapes) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: Self.shapesPasteboardType)
        pasteOffsetSteps = 0
    }

    /// Pastes copied shapes a little down and to the right each time, and selects them.
    private func pasteShapes() {
        guard let data = NSPasteboard.general.data(forType: Self.shapesPasteboardType),
              let shapes = try? JSONDecoder().decode([PaperShape].self, from: data), !shapes.isEmpty else { return }
        pasteOffsetSteps += 1
        insertCopies(of: shapes, offsetSteps: pasteOffsetSteps)
    }

    private func duplicateSelection() {
        insertCopies(of: selectedShapes, offsetSteps: 1)
    }

    /// Adds copies with new IDs, shifted by one grid step (5 mm without a grid) per step.
    private func insertCopies(of shapes: [PaperShape], offsetSteps: Int) {
        guard !shapes.isEmpty else { return }
        let step = paper.grid.style.isRectangular ? CGFloat(paper.grid.spacingMM) : 5
        let d = CGSize(width: step * CGFloat(offsetSteps), height: step * CGFloat(offsetSteps))
        let copies = shapes.map { shape -> PaperShape in
            var copy = shape
            copy.id = UUID()
            copy.offset(by: d)
            return copy
        }
        document.paper.shapes.append(contentsOf: copies)
        selection = Set(copies.map(\.id))
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Tool", selection: $tool) {
                Label("Select", systemImage: "cursorarrow").tag(Tool.select)
                ForEach(ShapeKind.allCases) { kind in
                    Label(kind.rawValue, systemImage: kind.symbol).tag(Tool.draw(kind))
                }
            }
            .pickerStyle(.segmented)
            .help("Select / move, or draw a shape")
        }
        ToolbarItem {
            Toggle(isOn: $snapToGrid) { Label("Snap to Grid", systemImage: "squareshape.split.3x3") }
                .help("Snap shapes to the grid")
        }
        ToolbarItem {
            Toggle(isOn: $showRulers) { Label("Rulers", systemImage: "ruler") }
                .keyboardShortcut("r", modifiers: .command)
                .help("Show measurements (⌘R, not exported)")
        }
        ToolbarItem {
            Button { exportPDF() } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }
                .keyboardShortcut("e", modifiers: .command)
                .help("Export PDF (⌘E)")
        }
    }

    private func exportPDF() {
        guard let data = PaperRenderer.pdfData(for: paper) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "Paper") + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url) } catch { NSSound.beep() }
    }
}

// MARK: - Duplicate menu command

extension FocusedValues {
    /// Duplicates the selected shapes of the focused document window (nil when nothing is selected).
    @Entry var duplicateShapes: (() -> Void)? = nil
}

struct DuplicateCommand: Commands {
    @FocusedValue(\.duplicateShapes) private var duplicate

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Duplicate") { duplicate?() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(duplicate == nil)
        }
    }
}
