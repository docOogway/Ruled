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
                                   strokeColor: RGBA(hex: 0xFF0000), fillColor: RGBA(hex: 0xE6E6E6), cornerRadiusMM: 2)]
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

// MARK: - Review fixes

/// Collects the line widths ("w" operators) used in a PDF's first page.
private func pdfLineWidths(_ data: Data) -> [CGFloat] {
    guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
          let page = doc.page(at: 1), let table = CGPDFOperatorTableCreate() else { return [] }
    final class Box { var widths: [CGFloat] = [] }
    let box = Box()
    CGPDFOperatorTableSetCallback(table, "w") { scanner, info in
        var value: CGPDFReal = 0
        if CGPDFScannerPopNumber(scanner, &value), let info {
            Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().widths.append(value)
        }
    }
    let stream = CGPDFContentStreamCreateWithPage(page)
    let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(box).toOpaque())
    CGPDFScannerScan(scanner)
    CGPDFScannerRelease(scanner)
    CGPDFContentStreamRelease(stream)
    CGPDFOperatorTableRelease(table)
    return box.widths
}

struct ExportWidthTests {
    @Test func thinLinesExportAtTheirExactWidth() throws {
        var paper = Paper()
        paper.grid.style = .squares
        paper.grid.lineWidthMM = 0.05
        paper.shapes = [PaperShape(kind: .line, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 100, y: 20), lineWidthMM: 0.05)]
        let data = try #require(PaperRenderer.pdfData(for: paper))
        let widths = pdfLineWidths(data)
        let expected = 0.05 * 72 / 25.4   // 0.142 pt
        #expect(!widths.isEmpty)
        #expect(widths.allSatisfy { abs($0 - expected) < 0.01 }, "widths: \(widths)")
    }
}

struct HitTestTests {
    let frame = PaperShape(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 190, y: 280))

    @Test func unfilledRectangleOnlyRespondsNearItsOutline() {
        #expect(!frame.contains(CGPoint(x: 100, y: 100), tolerance: 1))
        #expect(frame.contains(CGPoint(x: 10.5, y: 100), tolerance: 1))
    }

    @Test func filledRectangleRespondsInside() {
        var filled = frame
        filled.fillColor = RGBA(hex: 0xEEEEEE)
        #expect(filled.contains(CGPoint(x: 100, y: 100), tolerance: 1))
    }

    @Test func ellipseIgnoresTheCornersOfItsBox() {
        var circle = PaperShape(kind: .ellipse, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100))
        circle.fillColor = RGBA(hex: 0xEEEEEE)
        #expect(!circle.contains(CGPoint(x: 3, y: 3), tolerance: 1))
        #expect(circle.contains(CGPoint(x: 50, y: 50), tolerance: 1))
    }
}

struct LoadingTests {
    private func load(_ json: String) throws -> Paper {
        try JSONDecoder().decode(Paper.self, from: Data(json.utf8))
    }

    @Test func missingFieldsFallBackToDefaults() throws {
        let p = try load(#"{"shapes":[{"kind":"Line","start":[0,0],"end":[10,10]}]}"#)
        #expect(p.size == .a4)
        #expect(p.grid.style == .squares)
        #expect(p.shapes.count == 1)
        #expect(p.shapes[0].lineWidthMM == 0.4)
    }

    @Test func unknownValuesAreTolerated() throws {
        // E.g. a hand-edited file: unknown values fall back or are skipped.
        let p = try load(#"{"version":1,"grid":{"style":"Spirals"},"shapes":[{"kind":"Star","start":[0,0],"end":[1,1]},{"kind":"Ellipse","start":[0,0],"end":[5,5]}]}"#)
        #expect(p.grid.style == .squares)
        #expect(p.shapes.map(\.kind) == [.ellipse])
    }

    @Test func filesFromNewerVersionsAreRefused() {
        // Opening one would drop what this version doesn't know, and autosave would overwrite it.
        let newer = Paper.formatVersion + 1
        #expect(throws: PaperFileError.newerVersion(Double(newer))) {
            try load(#"{"version":\#(newer),"shapes":[]}"#)
        }
        #expect(throws: PaperFileError.self) { try load(#"{"version":1.5}"#) }
    }

    @Test func currentAndUnversionedFilesStillOpen() throws {
        _ = try load(#"{"version":\#(Paper.formatVersion)}"#)
        _ = try load(#"{"size":"A5"}"#)   // written before the version field existed
        // A round trip through the app's own encoder must always load again.
        _ = try load(String(decoding: try JSONEncoder().encode(Paper()), as: UTF8.self))
    }

    @Test func newerVersionErrorExplainsItself() {
        let error = PaperFileError.newerVersion(2) as NSError
        #expect(error.localizedDescription.contains("newer version"))
        #expect(error.localizedRecoverySuggestion?.contains("Update Ruled") == true)
    }

    @Test func absurdValuesAreClamped() throws {
        let p = try load(#"{"size":"Custom","customWidthMM":1e300,"customHeightMM":-5,"grid":{"spacingMM":0,"lineWidthMM":99}}"#)
        #expect(p.customWidthMM == Limits.paperMM.upperBound)
        #expect(p.customHeightMM == Limits.paperMM.lowerBound)
        #expect(p.grid.spacingMM == Limits.spacingMM.lowerBound)
        #expect(p.grid.lineWidthMM == Limits.gridLineMM.upperBound)
        _ = PaperRenderer.layout(p)   // must not crash
    }

    @Test func filesRecordTheFormatVersion() throws {
        let json = String(decoding: try JSONEncoder().encode(Paper()), as: UTF8.self)
        #expect(json.contains(#""version":1"#))
    }
}

struct DarkPaperTests {
    @Test func darkPresetAndCustomDarkColoursLookDark() {
        var paper = Paper()
        #expect(!paper.looksDark)
        paper.applyPreset(dark: true)
        #expect(paper.looksDark)
        paper.applyPreset(dark: false)
        paper.color = RGBA(hex: 0x1A2B3C)
        #expect(paper.looksDark)
    }
}

// MARK: - Grids inside shapes, border sides, visible grid, subgrid

struct VisibleGridTests {
    @Test func visibleGridCanCoverPartOfTheGlobalGrid() throws {
        var paper = Paper()   // A4: 38 × 55 cells
        paper.grid.startColumn = 2
        paper.grid.startRow = 6
        paper.grid.skipEndColumns = 1
        paper.grid.skipEndRows = 3
        let v = try #require(PaperRenderer.visibleCells(paper, PaperRenderer.layout(paper)))
        #expect(v.c0 == 2 && v.c1 == 37)
        #expect(v.r0 == 6 && v.r1 == 52)
    }

    @Test func overlappingOffsetsHideTheGrid() {
        var paper = Paper()
        paper.grid.startRow = 40
        paper.grid.skipEndRows = 30
        #expect(PaperRenderer.visibleCells(paper, PaperRenderer.layout(paper)) == nil)
    }

    @Test func snappingStillUsesTheGlobalGrid() {
        var paper = Paper()
        paper.grid.startColumn = 10
        let p = PaperRenderer.snap(CGPoint(x: 12.4, y: 13.9), in: paper)
        #expect(abs(p.x - 10) < 0.001)
    }
}

struct NewFieldsLoadingTests {
    @Test func olderFilesGetDefaultsForNewSettings() throws {
        let json = #"{"grid":{"style":"Squares"},"shapes":[{"kind":"Rectangle","start":[0,0],"end":[10,10]}]}"#
        let p = try JSONDecoder().decode(Paper.self, from: Data(json.utf8))
        #expect(p.grid.lineStyle == .solid)
        #expect(p.grid.startColumn == 0 && p.grid.skipEndRows == 0)
        #expect(!p.grid.subgrid.enabled)
        #expect(p.shapes[0].sides.all)
        #expect(p.shapes[0].innerGrid.style == .none)
    }

    @Test func newSettingsRoundTripAndAreClamped() throws {
        var paper = Paper()
        paper.grid.subgrid.enabled = true
        paper.grid.subgrid.divisions = 4
        paper.grid.lineStyle = .dashed
        var box = PaperShape(kind: .rectangle, start: .zero, end: CGPoint(x: 20, y: 20), lineStyle: .dotted)
        box.sides.top = false
        box.innerGrid.style = .lined
        paper.shapes = [box]
        let back = try JSONDecoder().decode(Paper.self, from: JSONEncoder().encode(paper))
        #expect(back == paper)

        let bad = #"{"grid":{"subgrid":{"enabled":true,"divisions":99},"startColumn":-4}}"#
        let clamped = try JSONDecoder().decode(Paper.self, from: Data(bad.utf8))
        #expect(clamped.grid.subgrid.divisions == Limits.subdivisions.upperBound)
        #expect(clamped.grid.startColumn == 0)
    }
}

struct LineStyleTests {
    @Test func dashedAndDottedHaveDashPatterns() {
        #expect(LineStyle.solid.stroke(width: 1, scale: 2).dash.isEmpty)
        #expect(LineStyle.dashed.stroke(width: 1, scale: 2).dash.count == 2)
        let dotted = LineStyle.dotted.stroke(width: 1, scale: 2)
        #expect(dotted.dash.first == 0 && dotted.lineCap == .round)
    }

    @Test func shapesWithAnInnerGridAreClickableInside() {
        var box = PaperShape(kind: .rectangle, start: .zero, end: CGPoint(x: 100, y: 100))
        #expect(!box.contains(CGPoint(x: 50, y: 50), tolerance: 1))
        box.innerGrid.style = .squares
        #expect(box.contains(CGPoint(x: 50, y: 50), tolerance: 1))
    }
}

// MARK: - Zoom and pan

struct ViewportTests {
    @Test func zoomKeepsThePointUnderThePointerInPlace() {
        let start = CanvasViewport(zoom: 1, pan: .zero)
        let anchor = CGPoint(x: 100, y: -50)
        let z = start.zoomed(to: 2, around: anchor)
        // The page point that was under the anchor: (anchor - pan) / zoom, before and after.
        let before = CGPoint(x: (anchor.x - start.pan.width) / start.zoom, y: (anchor.y - start.pan.height) / start.zoom)
        let after = CGPoint(x: (anchor.x - z.pan.width) / z.zoom, y: (anchor.y - z.pan.height) / z.zoom)
        #expect(abs(before.x - after.x) < 0.001 && abs(before.y - after.y) < 0.001)
    }

    @Test func zoomStaysInItsRange() {
        #expect(CanvasViewport().zoomed(to: 100, around: .zero).zoom == CanvasViewport.zoomRange.upperBound)
        #expect(CanvasViewport().zoomed(to: 0.01, around: .zero).zoom == CanvasViewport.zoomRange.lowerBound)
    }

    @Test func fitSizeOrSmallerIsCentred() {
        let v = CanvasViewport(zoom: 0.8, pan: CGSize(width: 120, height: -40)).clamped(pageSize: CGSize(width: 500, height: 700))
        #expect(v.pan == .zero)
    }

    @Test func panningStopsBeforeThePageIsLost() {
        let v = CanvasViewport(zoom: 3, pan: CGSize(width: 5000, height: -5000)).clamped(pageSize: CGSize(width: 1500, height: 2100))
        #expect(v.pan == CGSize(width: 750, height: -1050))
    }
}
