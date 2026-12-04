//
//  RuledTests.swift
//  RuledTests
//
//  Checks the parts the PDF depends on: grid layout, snapping, page size, the file format,
//  and shape hit-testing.
//

import Testing
import SwiftUI
import CoreGraphics
@testable import Ruled

struct LayoutTests {
    @Test func a4SquaresFitWholeCellsCentredInMargins() {
        let paper = Paper()   // A4 portrait, 5 mm squares, 10 mm margins
        let l = PaperRenderer.layout(paper)
        #expect(l.cols == 38)
        #expect(l.rows == 55)
        #expect(abs(l.originX - 10) < 0.001)
        #expect(abs(l.originY - 11) < 0.001)   // 277 mm tall area, 275 mm of cells, centred
    }

    @Test func landscapeSwapsSizeAndCustomHasAMinimum() {
        var paper = Paper()
        paper.landscape = true
        #expect(paper.sizeMM == CGSize(width: 297, height: 210))
        paper.size = .custom
        paper.landscape = false
        paper.customWidthMM = 5
        #expect(paper.sizeMM.width == 20)
    }

    @Test func rectanglesUseTheirOwnRowHeight() {
        var paper = Paper()
        paper.grid.style = .rectangles
        paper.grid.rowSpacingMM = 8
        #expect(PaperRenderer.layout(paper).stepY == 8)
        #expect(PaperRenderer.layout(paper).stepX == 5)
    }
}

struct SnapTests {
    @Test func squaresSnapToTheNearestGridPoint() {
        let p = PaperRenderer.snap(CGPoint(x: 12.4, y: 13.9), in: Paper())
        #expect(abs(p.x - 10) < 0.001)
        #expect(abs(p.y - 16) < 0.001)
    }

    @Test func linedSnapsRowsOnly() {
        var paper = Paper()
        paper.grid.style = .lined
        let p = PaperRenderer.snap(CGPoint(x: 12.4, y: 13.9), in: paper)
        let l = PaperRenderer.layout(paper)   // 8 mm rows: 34 rows, first at 12.5 mm
        #expect(p.x == 12.4)
        #expect(abs(l.originY - 12.5) < 0.001)
        #expect(abs(p.y - l.originY) < 0.001)
    }

    @Test func nonRectangularGridsDoNotSnap() {
        var paper = Paper()
        paper.grid.style = .hexagons
        #expect(PaperRenderer.snap(CGPoint(x: 12.4, y: 13.9), in: paper) == CGPoint(x: 12.4, y: 13.9))
    }
}

struct PDFTests {
    @Test func pdfPageHasTheRealPaperSize() throws {
        let data = try #require(PaperRenderer.pdfData(for: Paper()))
        let provider = try #require(CGDataProvider(data: data as CFData))
        let doc = try #require(CGPDFDocument(provider))
        #expect(doc.numberOfPages == 1)
        let box = try #require(doc.page(at: 1)).getBoxRect(.mediaBox)
        #expect(abs(box.width - 210 * 72 / 25.4) < 0.5)    // 595.3 pt
        #expect(abs(box.height - 297 * 72 / 25.4) < 0.5)   // 841.9 pt
    }
}

struct DocumentTests {
    @Test func savingIsStableAcrossRoundTrips() throws {
        var paper = Paper()
        paper.applyPreset(dark: true)
        paper.grid.style = .isometric
        paper.shapes = [PaperShape(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 50, y: 30),
                                   strokeColor: .red, fillColor: Color(white: 0.9), cornerRadiusMM: 2)]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(paper)
        let reloaded = try JSONDecoder().decode(Paper.self, from: first)
        #expect(try encoder.encode(reloaded) == first)
        #expect(reloaded.grid.style == .isometric)
        #expect(reloaded.shapes.count == 1)
        #expect(reloaded.isDark)
    }
}

struct ShapeTests {
    @Test func lineHitTestingUsesTolerance() {
        let line = PaperShape(kind: .line, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 0), lineWidthMM: 0.4)
        #expect(line.contains(CGPoint(x: 50, y: 1), tolerance: 1))
        #expect(!line.contains(CGPoint(x: 50, y: 3), tolerance: 1))
        #expect(!line.contains(CGPoint(x: 103, y: 0), tolerance: 1))
    }

    @Test func offsetMovesBothEnds() {
        var r = PaperShape(kind: .rectangle, start: CGPoint(x: 1, y: 2), end: CGPoint(x: 3, y: 4))
        r.offset(by: CGSize(width: 10, height: 20))
        #expect(r.start == CGPoint(x: 11, y: 22))
        #expect(r.end == CGPoint(x: 13, y: 24))
    }
}
