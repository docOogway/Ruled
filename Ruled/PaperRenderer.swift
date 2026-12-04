//
//  PaperRenderer.swift
//  Ruled
//
//  Draws a paper (background, grid, shapes) into a GraphicsContext of any size, so the same code
//  renders the on-screen canvas and the vector PDF. Also does grid snapping.
//

import SwiftUI

enum PaperRenderer {
    struct Layout {
        var originX: CGFloat, originY: CGFloat
        var stepX: CGFloat, stepY: CGFloat
        var cols: Int, rows: Int
    }

    /// Whole cells inside the margins, centred on the page (mm). `sizeMM` overrides the paper size
    /// (used while the size change animates).
    static func layout(_ paper: Paper, sizeMM: CGSize? = nil) -> Layout {
        let g = paper.grid, size = sizeMM ?? paper.sizeMM
        let stepX = CGFloat(max(1, g.spacingMM)), stepY = CGFloat(max(1, g.rowStepMM))
        let w = max(0, size.width - 2 * g.marginHMM), h = max(0, size.height - 2 * g.marginVMM)
        // Capped as a last line of defence (loading already clamps sizes and spacing).
        let cols = Int(min(5000, max(0, floor(w / stepX + 0.0001))))
        let rows = Int(min(5000, max(0, floor(h / stepY + 0.0001))))
        return Layout(originX: g.marginHMM + (w - CGFloat(cols) * stepX) / 2,
                      originY: g.marginVMM + (h - CGFloat(rows) * stepY) / 2,
                      stepX: stepX, stepY: stepY, cols: cols, rows: rows)
    }

    /// Nearest grid point for row/column grids; other grids return the point unchanged.
    static func snap(_ p: CGPoint, in paper: Paper) -> CGPoint {
        guard paper.grid.style.isRectangular else { return p }
        let l = layout(paper)
        let x = paper.grid.style == .lined ? p.x : l.originX + ((p.x - l.originX) / l.stepX).rounded() * l.stepX
        return CGPoint(x: x, y: l.originY + ((p.y - l.originY) / l.stepY).rounded() * l.stepY)
    }

    /// `forScreen` keeps hairlines visible on screen (minimum 0.3 pt grid / 0.5 pt shapes) and may
    /// show the global grid as faint guides; the PDF uses the exact widths and never shows guides.
    static func draw(_ paper: Paper, in context: inout GraphicsContext, size: CGSize, forScreen: Bool = false,
                     showGlobalGrid: Bool = false, sizeMM: CGSize? = nil, selection: Set<UUID> = [],
                     draft: PaperShape? = nil) {
        let mmSize = sizeMM ?? paper.sizeMM
        let scale = size.width / mmSize.width
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper.color.color))
        if forScreen && showGlobalGrid { drawGlobalGrid(paper, sizeMM: mmSize, in: &context, scale: scale) }
        drawGrid(paper, sizeMM: mmSize, in: &context, scale: scale, forScreen: forScreen)
        for shape in paper.shapes + (draft.map { [$0] } ?? []) {
            drawShape(shape, in: &context, scale: scale, forScreen: forScreen)
        }
        for s in paper.shapes where selection.contains(s.id) {
            let r = s.rect.applying(CGAffineTransform(scaleX: scale, y: scale)).insetBy(dx: -4, dy: -4)
            context.stroke(Path(r), with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        }
    }

    /// Line width in points: exact for the PDF, at least `minimum` on screen.
    private static func width(_ mm: Double, scale: CGFloat, forScreen: Bool, minimum: CGFloat) -> CGFloat {
        forScreen ? max(minimum, mm * scale) : mm * scale
    }

    // MARK: - Shapes

    static func drawShape(_ s: PaperShape, in context: inout GraphicsContext, scale: CGFloat, forScreen: Bool = false) {
        let w = width(s.lineWidthMM, scale: scale, forScreen: forScreen, minimum: 0.5)
        let ink = GraphicsContext.Shading.color(s.strokeColor.color)
        let r = s.rect.applying(CGAffineTransform(scaleX: scale, y: scale))
        switch s.kind {
        case .line:
            var p = Path()
            p.move(to: CGPoint(x: s.start.x * scale, y: s.start.y * scale))
            p.addLine(to: CGPoint(x: s.end.x * scale, y: s.end.y * scale))
            context.stroke(p, with: ink, style: s.lineStyle.stroke(width: w, scale: scale, cap: .round))
        case .rectangle, .ellipse:
            let outline: Path
            if s.kind == .ellipse {
                outline = Path(ellipseIn: r)
            } else if s.cornerRadiusMM > 0 {
                outline = Path(roundedRect: r, cornerRadius: min(s.cornerRadiusMM * scale, min(r.width, r.height) / 2))
            } else {
                outline = Path(r)
            }
            if let fill = s.fillColor { context.fill(outline, with: .color(fill.color)) }
            if s.innerGrid.style != .none {
                drawInnerGrid(s.innerGrid, in: r, clip: outline, scale: scale, forScreen: forScreen, context: &context)
            }
            let style = s.lineStyle.stroke(width: w, scale: scale)
            if s.kind == .ellipse || s.sides.all {
                context.stroke(outline, with: ink, style: style)
            } else if !s.sides.none {
                // Only some sides: straight edges (a corner radius needs all four sides).
                var edges = Path()
                func edge(_ a: CGPoint, _ b: CGPoint) { edges.move(to: a); edges.addLine(to: b) }
                if s.sides.top { edge(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)) }
                if s.sides.right { edge(CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)) }
                if s.sides.bottom { edge(CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)) }
                if s.sides.left { edge(CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)) }
                context.stroke(edges, with: ink, style: style)
            }
        }
    }

    /// A grid inside a shape, measured from its top-left corner and clipped to its outline.
    private static func drawInnerGrid(_ g: ShapeGrid, in r: CGRect, clip: Path, scale: CGFloat, forScreen: Bool,
                                      context: inout GraphicsContext) {
        let step = CGFloat(g.spacingMM) * scale
        guard step > 0.5, r.width > 0, r.height > 0 else { return }
        let w = width(g.lineWidthMM, scale: scale, forScreen: forScreen, minimum: 0.3)
        let cols = min(2000, Int((r.width / step).rounded(.down))), rows = min(2000, Int((r.height / step).rounded(.down)))
        var path = Path()
        if g.style == .squares || g.style == .columns, cols >= 1 {
            for c in 1...cols where CGFloat(c) * step < r.width - 0.01 {
                let x = r.minX + CGFloat(c) * step
                path.move(to: CGPoint(x: x, y: r.minY)); path.addLine(to: CGPoint(x: x, y: r.maxY))
            }
        }
        if g.style == .squares || g.style == .lined, rows >= 1 {
            for row in 1...rows where CGFloat(row) * step < r.height - 0.01 {
                let y = r.minY + CGFloat(row) * step
                path.move(to: CGPoint(x: r.minX, y: y)); path.addLine(to: CGPoint(x: r.maxX, y: y))
            }
        }
        context.drawLayer { layer in
            layer.clip(to: clip)
            if g.style == .dots {
                var dots = Path()
                for c in 0...cols {
                    for row in 0...rows {
                        let x = r.minX + CGFloat(c) * step, y = r.minY + CGFloat(row) * step
                        dots.addEllipse(in: CGRect(x: x - w, y: y - w, width: 2 * w, height: 2 * w))
                    }
                }
                layer.fill(dots, with: .color(g.color.color))
            } else {
                layer.stroke(path, with: .color(g.color.color), style: g.lineStyle.stroke(width: w, scale: scale))
            }
        }
    }

    // MARK: - Grid

    /// The cells of the global grid that the visible grid covers (row/column grids), or nil if none.
    static func visibleCells(_ paper: Paper, _ l: Layout) -> (c0: Int, c1: Int, r0: Int, r1: Int)? {
        let g = paper.grid
        let c0 = min(g.startColumn, l.cols), c1 = max(c0, l.cols - g.skipEndColumns)
        let r0 = min(g.startRow, l.rows), r1 = max(r0, l.rows - g.skipEndRows)
        guard c1 > c0, r1 > r0 else { return nil }
        return (c0, c1, r0, r1)
    }

    /// Faint guides for every cell of the global grid (screen only), to place the visible grid and shapes.
    static func drawGlobalGrid(_ paper: Paper, sizeMM: CGSize, in context: inout GraphicsContext, scale: CGFloat) {
        guard paper.grid.style.isRectangular else { return }
        let l = layout(paper, sizeMM: sizeMM)
        guard l.cols > 0, l.rows > 0 else { return }
        let sx = l.stepX * scale, sy = l.stepY * scale
        let minX = l.originX * scale, minY = l.originY * scale
        let maxX = minX + CGFloat(l.cols) * sx, maxY = minY + CGFloat(l.rows) * sy
        var path = Path()
        for c in 0...l.cols {
            let x = minX + CGFloat(c) * sx
            path.move(to: CGPoint(x: x, y: minY)); path.addLine(to: CGPoint(x: x, y: maxY))
        }
        for r in 0...l.rows {
            let y = minY + CGFloat(r) * sy
            path.move(to: CGPoint(x: minX, y: y)); path.addLine(to: CGPoint(x: maxX, y: y))
        }
        context.stroke(path, with: .color(.accentColor.opacity(0.18)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
    }

    static func drawGrid(_ paper: Paper, sizeMM: CGSize, in context: inout GraphicsContext, scale: CGFloat,
                         forScreen: Bool = false) {
        let g = paper.grid
        guard g.style != .none else { return }
        let l = layout(paper, sizeMM: sizeMM)
        guard l.cols > 0, l.rows > 0 else { return }
        let sx = l.stepX * scale, sy = l.stepY * scale
        let w = width(g.lineWidthMM, scale: scale, forScreen: forScreen, minimum: 0.3)
        let ink = g.color.color

        if g.style.isRectangular {
            guard let v = visibleCells(paper, l) else { return }
            let x0 = (l.originX * scale) + CGFloat(v.c0) * sx, x1 = (l.originX * scale) + CGFloat(v.c1) * sx
            let y0 = (l.originY * scale) + CGFloat(v.r0) * sy, y1 = (l.originY * scale) + CGFloat(v.r1) * sy
            let cols = v.c1 - v.c0, rows = v.r1 - v.r0
            if g.subgrid.enabled {
                drawSubgrid(g, x0: x0, y0: y0, cols: cols, rows: rows, sx: sx, sy: sy, scale: scale,
                            forScreen: forScreen, in: &context)
            }
            var path = Path()
            switch g.style {
            case .dots:
                for c in 0...cols {
                    for r in 0...rows {
                        let x = x0 + CGFloat(c) * sx, y = y0 + CGFloat(r) * sy
                        path.addEllipse(in: CGRect(x: x - w, y: y - w, width: w * 2, height: w * 2))
                    }
                }
                context.fill(path, with: .color(ink))
            default:
                if g.style != .lined {
                    for c in 0...cols {
                        let x = x0 + CGFloat(c) * sx
                        path.move(to: CGPoint(x: x, y: y0)); path.addLine(to: CGPoint(x: x, y: y1))
                    }
                }
                for r in 0...rows {
                    let y = y0 + CGFloat(r) * sy
                    path.move(to: CGPoint(x: x0, y: y)); path.addLine(to: CGPoint(x: x1, y: y))
                }
                context.stroke(path, with: .color(ink), style: g.lineStyle.stroke(width: w, scale: scale))
            }
        } else {
            let clip = CGRect(x: g.marginHMM * scale, y: g.marginVMM * scale,
                              width: max(0, sizeMM.width - 2 * g.marginHMM) * scale,
                              height: max(0, sizeMM.height - 2 * g.marginVMM) * scale)
            let path = patternPath(g, in: clip, step: sx, origin: CGPoint(x: l.originX * scale, y: l.originY * scale))
            context.drawLayer { layer in
                layer.clip(to: Path(clip))
                layer.stroke(path, with: .color(ink), style: g.lineStyle.stroke(width: w, scale: scale, cap: .butt))
            }
        }
    }

    /// Lines (or small dots) dividing each visible cell into `divisions` parts, under the main grid.
    private static func drawSubgrid(_ g: Grid, x0: CGFloat, y0: CGFloat, cols: Int, rows: Int, sx: CGFloat, sy: CGFloat,
                                    scale: CGFloat, forScreen: Bool, in context: inout GraphicsContext) {
        let n = g.subgrid.divisions
        guard n >= 2 else { return }
        let w = width(g.subgrid.lineWidthMM, scale: scale, forScreen: forScreen, minimum: 0.25)
        let x1 = x0 + CGFloat(cols) * sx, y1 = y0 + CGFloat(rows) * sy
        let ink = g.subgrid.color.color
        var path = Path()
        if g.style == .dots {
            for c in 0...cols * n {
                for r in 0...rows * n where c % n != 0 || r % n != 0 {
                    let x = x0 + CGFloat(c) * sx / CGFloat(n), y = y0 + CGFloat(r) * sy / CGFloat(n)
                    path.addEllipse(in: CGRect(x: x - w, y: y - w, width: 2 * w, height: 2 * w))
                }
            }
            context.fill(path, with: .color(ink))
            return
        }
        if g.style != .lined {
            for c in 0..<(cols * n) where c % n != 0 {
                let x = x0 + CGFloat(c) * sx / CGFloat(n)
                path.move(to: CGPoint(x: x, y: y0)); path.addLine(to: CGPoint(x: x, y: y1))
            }
        }
        for r in 0..<(rows * n) where r % n != 0 {
            let y = y0 + CGFloat(r) * sy / CGFloat(n)
            path.move(to: CGPoint(x: x0, y: y)); path.addLine(to: CGPoint(x: x1, y: y))
        }
        context.stroke(path, with: .color(ink), style: g.subgrid.lineStyle.stroke(width: w, scale: scale, cap: .butt))
    }

    private static func patternPath(_ g: Grid, in b: CGRect, step: CGFloat, origin o: CGPoint) -> Path {
        var path = Path()
        switch g.style {
        case .isometric:
            let theta = CGFloat(min(max(g.isoAngleDeg, 10), 75)) * .pi / 180
            let colStep = max(1, step * cos(theta)), half = max(0.5, step * sin(theta))
            let rowStep = half * 2, slope = half / colStep
            if g.isoVerticals {
                let c0 = Int(floor((b.minX - o.x) / colStep)) - 1, c1 = Int(ceil((b.maxX - o.x) / colStep)) + 1
                for c in c0...c1 {
                    let x = o.x + CGFloat(c) * colStep
                    path.move(to: CGPoint(x: x, y: b.minY)); path.addLine(to: CGPoint(x: x, y: b.maxY))
                }
            }
            let dMin = (b.minX - o.x) * slope, dMax = (b.maxX - o.x) * slope
            let m0 = Int(floor((b.minY - o.y - max(abs(dMin), abs(dMax))) / rowStep)) - 1
            let m1 = Int(ceil((b.maxY - o.y + max(abs(dMin), abs(dMax))) / rowStep)) + 1
            for m in m0...m1 {
                let base = o.y + CGFloat(m) * rowStep
                path.move(to: CGPoint(x: b.minX, y: base + dMin)); path.addLine(to: CGPoint(x: b.maxX, y: base + dMax))
                path.move(to: CGPoint(x: b.minX, y: base - dMin)); path.addLine(to: CGPoint(x: b.maxX, y: base - dMax))
            }
        case .triangles:
            let rowH = step * sqrt(3) / 2, tan30 = 1 / sqrt(3)
            let r0 = Int(floor((b.minY - o.y) / rowH)) - 1, r1 = Int(ceil((b.maxY - o.y) / rowH)) + 1
            for r in r0...r1 {
                let y = o.y + CGFloat(r) * rowH
                path.move(to: CGPoint(x: b.minX, y: y)); path.addLine(to: CGPoint(x: b.maxX, y: y))
            }
            let span = b.height * tan30, shift = (b.minY - o.y) * tan30
            let c0 = Int(floor((b.minX - span - o.x) / step)) - 1, c1 = Int(ceil((b.maxX + span - o.x) / step)) + 1
            for c in c0...c1 {
                let x = o.x + CGFloat(c) * step
                path.move(to: CGPoint(x: x - shift, y: b.minY)); path.addLine(to: CGPoint(x: x - shift - span, y: b.maxY))
                path.move(to: CGPoint(x: x + shift, y: b.minY)); path.addLine(to: CGPoint(x: x + shift + span, y: b.maxY))
            }
        case .hexagons:
            let r = step, hexW = sqrt(3) * r, vert = 1.5 * r
            let row0 = Int(floor((b.minY - o.y) / vert)) - 1, row1 = Int(ceil((b.maxY - o.y) / vert)) + 1
            let col0 = Int(floor((b.minX - o.x) / hexW)) - 1, col1 = Int(ceil((b.maxX - o.x) / hexW)) + 1
            for row in row0...row1 {
                let cy = o.y + CGFloat(row) * vert, dx = row % 2 != 0 ? hexW / 2 : 0
                for col in col0...col1 {
                    let cx = o.x + CGFloat(col) * hexW + dx
                    for i in 0..<3 {   // three edges per hexagon, so no edge is drawn twice
                        let a1 = CGFloat(i) * .pi / 3 - .pi / 6, a2 = a1 + .pi / 3
                        path.move(to: CGPoint(x: cx + cos(a1) * r, y: cy + sin(a1) * r))
                        path.addLine(to: CGPoint(x: cx + cos(a2) * r, y: cy + sin(a2) * r))
                    }
                }
            }
        case .polar:
            let c = CGPoint(x: b.midX, y: b.midY), maxR = hypot(b.width / 2, b.height / 2)
            for k in 1...max(1, Int(ceil(maxR / step))) {
                let rad = CGFloat(k) * step
                path.addEllipse(in: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
            }
            for deg in stride(from: 0.0, to: 360.0, by: 30.0) {
                let a = CGFloat(deg) * .pi / 180
                path.move(to: c); path.addLine(to: CGPoint(x: c.x + cos(a) * maxR, y: c.y + sin(a) * maxR))
            }
        default:
            break
        }
        return path
    }

    // MARK: - PDF

    /// Vector PDF at the paper's real size (1 mm = 72 / 25.4 pt), with exact line widths.
    static func pdfData(for paper: Paper, title: String = "Paper") -> Data? {
        let pt = CGSize(width: paper.sizeMM.width * 72 / 25.4, height: paper.sizeMM.height * 72 / 25.4)
        let renderer = ImageRenderer(content:
            Canvas { context, size in draw(paper, in: &context, size: size) }
                .frame(width: pt.width, height: pt.height)
        )
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pt)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let pdf = CGContext(consumer: consumer, mediaBox: &box, [
                  kCGPDFContextTitle as String: title,
                  kCGPDFContextCreator as String: "Ruled"
              ] as CFDictionary) else { return nil }
        renderer.render { _, renderIn in
            pdf.beginPDFPage(nil)
            renderIn(pdf)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return data as Data
    }
}
