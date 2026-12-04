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
    let showGlobalGrid: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(sizeMM.width, sizeMM.height) }
        set { sizeMM = CGSize(width: newValue.first, height: newValue.second) }
    }

    var body: some View {
        Canvas { context, size in
            PaperRenderer.draw(paper, in: &context, size: size, forScreen: true, showGlobalGrid: showGlobalGrid,
                               sizeMM: sizeMM, selection: selection, draft: draft)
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
    @State private var showGlobalGrid = false
    /// Zoom (1 = fit) and pan of the page in the canvas area.
    @State private var viewport = CanvasViewport()
    /// Size of the canvas area, for zooming from the toolbar and keeping the pan in range.
    @State private var canvasArea: CGSize = .zero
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
    @State private var exportFile: PDFFile? = nil
    @State private var exportError: String? = nil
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
            PaperSidebar(paper: $document.paper, selection: $selection, defaults: $defaults,
                         showGlobalGrid: $showGlobalGrid)
                .frame(width: 290)
        }
        .toolbar { toolbar }
        .onChange(of: paper.looksDark, initial: true) { _, dark in
            // New shapes follow the paper (also when a dark document is opened):
            // dark ink on light paper, light ink on dark paper.
            defaults.strokeColor = dark ? Paper.darkInkColor : Paper.lightInkColor
        }
        .onChange(of: paper.shapes.map(\.id)) { _, ids in
            // Undo / redo can remove shapes; never keep selecting shapes that no longer exist.
            let existing = Set(ids)
            if !selection.isSubset(of: existing) { selection.formIntersection(existing) }
        }
        .fileExporter(isPresented: Binding(get: { exportFile != nil }, set: { if !$0 { exportFile = nil } }),
                      document: exportFile, contentType: .pdf, defaultFilename: documentName) { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
            exportFile = nil
        }
        .alert("Couldn't export the PDF", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    // MARK: - Canvas

    /// Points per mm at which the page fits the canvas area.
    private func fitScale(in area: CGSize) -> CGFloat {
        let mm = paper.sizeMM
        return max(0.2, min((area.width - 48) / mm.width, (area.height - 48) / mm.height))
    }

    private var canvas: some View {
        GeometryReader { geo in
            let paperMM = paper.sizeMM
            let scale = fitScale(in: geo.size) * viewport.zoom
            PaperCanvas(sizeMM: paperMM, paper: displayedPaper, selection: selection, draft: draft,
                        marqueeMM: marqueeRect, showRulers: showRulers, showGlobalGrid: showGlobalGrid)
                .frame(width: paperMM.width * scale, height: paperMM.height * scale)
                .animation(.snappy(duration: 0.35), value: paperMM)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { dragChanged($0, scale: scale) }
                        .onEnded { dragEnded($0, scale: scale) }
                )
                .offset(viewport.pan)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CanvasEventCatcher { event, point in
                    handleCanvasEvent(event, at: point, area: geo.size)
                })
                .onChange(of: geo.size, initial: true) { _, size in canvasArea = size }
        }
        .clipped()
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

    // MARK: - Zoom and pan

    /// Pinch and ⌘-scroll zoom around the pointer; scrolling pans while zoomed in.
    private func handleCanvasEvent(_ event: NSEvent, at point: CGPoint, area: CGSize) -> Bool {
        let anchor = CGPoint(x: point.x - area.width / 2, y: point.y - area.height / 2)
        switch event.type {
        case .magnify:
            setViewport(viewport.zoomed(to: viewport.zoom * (1 + event.magnification), around: anchor), area: area)
            return true
        case .scrollWheel:
            if event.modifierFlags.contains(.command) {
                let step = event.hasPreciseScrollingDeltas ? 0.01 : 0.08
                setViewport(viewport.zoomed(to: viewport.zoom * exp(event.scrollingDeltaY * step), around: anchor), area: area)
                return true
            }
            guard viewport.zoom > 1 else { return false }   // nothing to pan at fit size
            let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            var moved = viewport
            moved.pan.width += event.scrollingDeltaX * k
            moved.pan.height += event.scrollingDeltaY * k
            setViewport(moved, area: area)
            return true
        default:
            return false
        }
    }

    /// Applies a zoom/pan, keeping the page reachable. At fit size or below the page glides back
    /// to the centre.
    private func setViewport(_ new: CanvasViewport, area: CGSize) {
        let s = fitScale(in: area) * new.zoom
        let clamped = new.clamped(pageSize: CGSize(width: paper.sizeMM.width * s, height: paper.sizeMM.height * s))
        if clamped.zoom <= 1 && viewport.pan != .zero {
            viewport.zoom = clamped.zoom
            withAnimation(.snappy(duration: 0.3)) { viewport.pan = .zero }
        } else {
            viewport = clamped
        }
    }

    private func zoomStep(_ factor: CGFloat) {
        withAnimation(.snappy(duration: 0.2)) {
            setViewport(viewport.zoomed(to: viewport.zoom * factor, around: .zero), area: canvasArea)
        }
    }

    private func zoomToFit() {
        withAnimation(.snappy(duration: 0.3)) { viewport = CanvasViewport() }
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
        var copies = shapes.map { shape -> PaperShape in
            var copy = shape
            copy.id = UUID()
            copy.offset(by: d)
            return copy
        }
        // Keep the copies on the page: pull them back inside if the offset pushed them off.
        let bounds = copies.reduce(CGRect.null) { $0.union($1.rect) }
        let page = paper.sizeMM
        let back = CGSize(width: bounds.maxX > page.width ? max(-bounds.minX, page.width - bounds.maxX) : 0,
                          height: bounds.maxY > page.height ? max(-bounds.minY, page.height - bounds.maxY) : 0)
        if back != .zero { for i in copies.indices { copies[i].offset(by: back) } }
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
            ControlGroup {
                Button { zoomStep(1 / 1.25) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                    .keyboardShortcut("-", modifiers: .command)
                    .help("Zoom out (⌘−)")
                Button { zoomToFit() } label: {
                    Text("\(Int((viewport.zoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 44)
                }
                .keyboardShortcut("0", modifiers: .command)
                .help("Fit page to window (⌘0)")
                Button { zoomStep(1.25) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                    .keyboardShortcut("=", modifiers: .command)
                    .help("Zoom in (⌘+)")
            }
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

    private var documentName: String { fileURL?.deletingPathExtension().lastPathComponent ?? "Paper" }

    /// Opens the save sheet on this window; errors are shown in an alert.
    private func exportPDF() {
        guard let data = PaperRenderer.pdfData(for: paper, title: documentName) else {
            exportError = "The PDF could not be created."
            return
        }
        exportFile = PDFFile(data: data)
    }
}

/// A rendered PDF for the save sheet.
nonisolated struct PDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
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
