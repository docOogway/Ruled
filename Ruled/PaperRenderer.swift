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

    /// `forScreen` keeps hairlines visible on screen (minimum 0.3 pt grid / 0.5 pt shapes);
    /// the PDF uses the exact widths from the settings.
    static func draw(_ paper: Paper, in context: inout GraphicsContext, size: CGSize, forScreen: Bool = false,
                     sizeMM: CGSize? = nil, selection: Set<UUID> = [], draft: PaperShape? = nil) {
        let mmSize = sizeMM ?? paper.sizeMM
        let scale = size.width / mmSize.width
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper.color.color))
        drawGrid(paper, sizeMM: mmSize, in: &context, scale: scale, forScreen: forScreen)
        for shape in paper.shapes + (draft.map { [$0] } ?? []) {
            drawShape(shape, in: &context, scale: scale, forScreen: forScreen)
        }
        for s in paper.shapes where selection.contains(s.id) {
            let r = s.rect.applying(CGAffineTransform(scaleX: scale, y: scale)).insetBy(dx: -4, dy: -4)
            context.stroke(Path(r), with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        }
    }

    static func drawShape(_ s: PaperShape, in context: inout GraphicsContext, scale: CGFloat, forScreen: Bool = false) {
        let exact = s.lineWidthMM * scale
        let style = StrokeStyle(lineWidth: forScreen ? max(0.5, exact) : exact, lineCap: .round, lineJoin: .round)
        let path: Path
        switch s.kind {
        case .line:
            var p = Path()
            p.move(to: CGPoint(x: s.start.x * scale, y: s.start.y * scale))
            p.addLine(to: CGPoint(x: s.end.x * scale, y: s.end.y * scale))
            context.stroke(p, with: .color(s.strokeColor.color), style: style)
            return
        case .rectangle:
            let r = s.rect.applying(CGAffineTransform(scaleX: scale, y: scale))
            path = s.cornerRadiusMM > 0
                ? Path(roundedRect: r, cornerRadius: min(s.cornerRadiusMM * scale, min(r.width, r.height) / 2))
                : Path(r)
        case .ellipse:
            path = Path(ellipseIn: s.rect.applying(CGAffineTransform(scaleX: scale, y: scale)))
        }
        if let fill = s.fillColor { context.fill(path, with: .color(fill.color)) }
        context.stroke(path, with: .color(s.strokeColor.color), style: style)
    }

    // MARK: - Grid

    static func drawGrid(_ paper: Paper, sizeMM: CGSize, in context: inout GraphicsContext, scale: CGFloat,
                         forScreen: Bool = false) {
        let g = paper.grid
        guard g.style != .none else { return }
        let l = layout(paper, sizeMM: sizeMM)
        guard l.cols > 0, l.rows > 0 else { return }
        let sx = l.stepX * scale, sy = l.stepY * scale
        let minX = l.originX * scale, minY = l.originY * scale
        let maxX = minX + CGFloat(l.cols) * sx, maxY = minY + CGFloat(l.rows) * sy
        let width = forScreen ? max(0.3, g.lineWidthMM * scale) : g.lineWidthMM * scale
        let ink = g.color.color
        let stroke = StrokeStyle(lineWidth: width, lineCap: .square)
        var path = Path()

        switch g.style {
        case .none:
            return
        case .squares, .rectangles, .lined:
            if g.style != .lined {
                for c in 0...l.cols {
                    let x = minX + CGFloat(c) * sx
                    path.move(to: CGPoint(x: x, y: minY)); path.addLine(to: CGPoint(x: x, y: maxY))
                }
            }
            for r in 0...l.rows {
                let y = minY + CGFloat(r) * sy
                path.move(to: CGPoint(x: minX, y: y)); path.addLine(to: CGPoint(x: maxX, y: y))
            }
            context.stroke(path, with: .color(ink), style: stroke)
        case .dots:
            for c in 0...l.cols {
                for r in 0...l.rows {
                    let x = minX + CGFloat(c) * sx, y = minY + CGFloat(r) * sy
                    path.addEllipse(in: CGRect(x: x - width, y: y - width, width: width * 2, height: width * 2))
                }
            }
            context.fill(path, with: .color(ink))
        case .isometric, .triangles, .hexagons, .polar:
            let size = sizeMM
            let clip = CGRect(x: g.marginHMM * scale, y: g.marginVMM * scale,
                              width: max(0, size.width - 2 * g.marginHMM) * scale,
                              height: max(0, size.height - 2 * g.marginVMM) * scale)
            path = patternPath(g, in: clip, step: sx, origin: CGPoint(x: minX, y: minY))
            context.drawLayer { layer in
                layer.clip(to: Path(clip))
                layer.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width))
            }
        }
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
