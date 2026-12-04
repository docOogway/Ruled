//
//  PaperMeasurements.swift
//  Ruled
//
//  Debug rulers (screen only, never exported): page width and height, the margins to the grid's
//  bottom-right corner, the number of whole cells, and the size of the selected or drawn shape.
//

import SwiftUI

extension PaperRenderer {
    static func drawMeasurements(_ paper: Paper, sizeMM: CGSize, target: PaperShape?,
                                 in context: inout GraphicsContext, size: CGSize) {
        let scale = size.width / sizeMM.width
        let ink = paper.isDark ? Color(red: 0.55, green: 0.8, blue: 1) : Color(red: 0, green: 0.42, blue: 0.8)
        let l = layout(paper, sizeMM: sizeMM)
        let hasGrid = paper.grid.style != .none && l.cols > 0 && l.rows > 0
        let topY = hasGrid ? max(8, l.originY * scale / 2) : 10
        let leftX = hasGrid ? max(8, l.originX * scale / 2) : 10

        // Page size.
        arrow(&context, CGPoint(x: 0, y: topY), CGPoint(x: size.width, y: topY),
              String(format: "%.0f mm", sizeMM.width), ink, paper.color)
        arrow(&context, CGPoint(x: leftX, y: 0), CGPoint(x: leftX, y: size.height),
              String(format: "%.0f mm", sizeMM.height), ink, paper.color)

        // Margins from the grid's bottom-right corner, and the cell count.
        if hasGrid {
            let gx = l.originX + CGFloat(l.cols) * l.stepX, gy = l.originY + CGFloat(l.rows) * l.stepY
            let corner = CGPoint(x: gx * scale, y: gy * scale)
            // Offset the two margin arrows away from the corner (about 2.5 cells) so they don't meet.
            let upY = corner.y - max(18, 2.5 * l.stepY * scale)
            let leftX = corner.x - max(18, 2.5 * l.stepX * scale)
            arrow(&context, CGPoint(x: corner.x, y: upY), CGPoint(x: size.width, y: upY),
                  String(format: "%.1f", sizeMM.width - gx), ink, paper.color)
            arrow(&context, CGPoint(x: leftX, y: corner.y), CGPoint(x: leftX, y: size.height),
                  String(format: "%.1f", sizeMM.height - gy), ink, paper.color)
            let cells = paper.grid.style == .lined ? "\(l.rows) ROWS" : "\(l.cols) COLS × \(l.rows) ROWS"
            label(&context, cells, at: CGPoint(x: size.width / 2, y: min(size.height - 9, (corner.y + size.height) / 2)),
                  ink, paper.color)
        }

        // Selected or draft shape.
        guard let s = target else { return }
        let r = s.rect, gap: CGFloat = 12
        switch s.kind {
        case .line:
            let p1 = CGPoint(x: s.start.x * scale, y: s.start.y * scale)
            let p2 = CGPoint(x: s.end.x * scale, y: s.end.y * scale)
            let len = max(1, hypot(p2.x - p1.x, p2.y - p1.y))
            let n = CGPoint(x: -(p2.y - p1.y) / len * gap, y: (p2.x - p1.x) / len * gap)
            arrow(&context, CGPoint(x: p1.x + n.x, y: p1.y + n.y), CGPoint(x: p2.x + n.x, y: p2.y + n.y),
                  String(format: "%.1f", hypot(s.end.x - s.start.x, s.end.y - s.start.y)), ink, paper.color)
        case .rectangle, .ellipse:
            let prefix = s.kind == .ellipse && abs(r.width - r.height) < 0.05 ? "Ø" : ""
            arrow(&context, CGPoint(x: r.minX * scale, y: r.minY * scale - gap),
                  CGPoint(x: r.maxX * scale, y: r.minY * scale - gap),
                  prefix + String(format: "%.1f", r.width), ink, paper.color)
            if prefix.isEmpty {
                arrow(&context, CGPoint(x: r.maxX * scale + gap, y: r.minY * scale),
                      CGPoint(x: r.maxX * scale + gap, y: r.maxY * scale),
                      String(format: "%.1f", r.height), ink, paper.color)
            }
        }
    }

    /// Dimension line with arrowheads at both ends and a label in the middle.
    private static func arrow(_ context: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint,
                              _ text: String, _ ink: Color, _ paper: Color) {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 4 else { return }
        let angle = atan2(b.y - a.y, b.x - a.x), head: CGFloat = 4.5, spread: CGFloat = .pi / 6
        var path = Path()
        path.move(to: a); path.addLine(to: b)
        for (p, dir) in [(a, CGFloat(1)), (b, CGFloat(-1))] {
            for side in [spread, -spread] {
                path.move(to: p)
                path.addLine(to: CGPoint(x: p.x + dir * head * cos(angle + side), y: p.y + dir * head * sin(angle + side)))
            }
        }
        context.stroke(path, with: .color(ink), lineWidth: 0.8)
        if length > 24 { label(&context, text, at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), ink, paper) }
    }

    private static func label(_ context: inout GraphicsContext, _ text: String, at p: CGPoint,
                              _ ink: Color, _ paper: Color) {
        let resolved = context.resolve(Text(text).font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(ink))
        let m = resolved.measure(in: CGSize(width: 300, height: 30))
        // Keep the label on the paper even when its line runs along an edge.
        let halfW = m.width / 2 + 4, halfH = m.height / 2 + 1.5
        let bounds = context.clipBoundingRect
        let c = CGPoint(x: min(max(p.x, bounds.minX + halfW), bounds.maxX - halfW),
                        y: min(max(p.y, bounds.minY + halfH), bounds.maxY - halfH))
        let pill = CGRect(x: c.x - halfW, y: c.y - halfH, width: halfW * 2, height: halfH * 2)
        context.fill(Path(roundedRect: pill, cornerRadius: 3), with: .color(paper.opacity(0.92)))
        context.draw(resolved, at: c, anchor: .center)
    }
}
