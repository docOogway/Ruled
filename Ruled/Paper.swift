//
//  Paper.swift
//  Ruled
//
//  The paper being designed: page size and colour, a background grid, and simple shapes.
//  All geometry is in millimetres, origin top-left. Saved as JSON in a .ruled document.
//
//  File format: decoding is written by hand so files stay readable across versions —
//  missing fields fall back to defaults, unknown grid styles fall back to Squares, unknown
//  shape kinds are skipped, and every number is clamped to the range the sidebar allows.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Colour

/// A colour the app owns: extended sRGB components (values outside 0…1 keep wide-gamut colours).
nonisolated struct RGBA: Codable, Equatable, Hashable {
    var r: Double, g: Double, b: Double, a: Double = 1

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32) {
        self.init(r: Double((hex >> 16) & 255) / 255, g: Double((hex >> 8) & 255) / 255, b: Double(hex & 255) / 255)
    }

    /// From a SwiftUI colour (e.g. the colour picker). Call on the main thread.
    @MainActor init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.extendedSRGB) ?? .black
        func round4(_ v: CGFloat) -> Double { (Double(v) * 10_000).rounded() / 10_000 }
        self.init(r: round4(ns.redComponent), g: round4(ns.greenComponent), b: round4(ns.blueComponent),
                  a: round4(ns.alphaComponent))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    /// Relative luminance (0 = black, 1 = white), for picking readable overlay colours.
    var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(min(max(r, 0), 1)) + 0.7152 * lin(min(max(g, 0), 1)) + 0.0722 * lin(min(max(b, 0), 1))
    }

    // Stored as [r, g, b, a] to keep files compact.
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer().decode([Double].self)
        guard c.count >= 3, c.allSatisfy(\.isFinite) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "colour"))
        }
        self.init(r: min(max(c[0], -1), 2), g: min(max(c[1], -1), 2), b: min(max(c[2], -1), 2),
                  a: c.count > 3 ? min(max(c[3], 0), 1) : 1)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode([r, g, b, a])
    }
}

// MARK: - Model

nonisolated enum PaperSize: String, CaseIterable, Identifiable, Codable {
    case a3 = "A3", a4 = "A4", a5 = "A5", letter = "Letter", custom = "Custom"
    var id: String { rawValue }

    var portraitMM: CGSize? {
        switch self {
        case .a3: return CGSize(width: 297, height: 420)
        case .a4: return CGSize(width: 210, height: 297)
        case .a5: return CGSize(width: 148, height: 210)
        case .letter: return CGSize(width: 215.9, height: 279.4)
        case .custom: return nil
        }
    }
}

nonisolated enum GridStyle: String, CaseIterable, Identifiable, Codable {
    case none = "None", squares = "Squares", dots = "Dots", lined = "Lined"
    case rectangles = "Rectangles", isometric = "Isometric", triangles = "Triangles"
    case hexagons = "Hexagons", polar = "Polar"
    var id: String { rawValue }

    /// Grids made of rows and columns: whole cells, snapping, a separate row height.
    /// The other patterns fill the whole area inside the margins.
    var isRectangular: Bool { [.squares, .dots, .lined, .rectangles].contains(self) }
}

/// How a line is drawn. Dash and dot spacing is in millimetres (so it looks the same at any zoom
/// and in the PDF), but never tighter than the line width allows.
nonisolated enum LineStyle: String, CaseIterable, Identifiable, Codable {
    case solid = "Solid", dashed = "Dashed", dotted = "Dotted"
    var id: String { rawValue }

    /// - Parameters: width in points, scale in points per mm.
    func stroke(width: CGFloat, scale: CGFloat, cap: CGLineCap = .square) -> StrokeStyle {
        switch self {
        case .solid:
            return StrokeStyle(lineWidth: width, lineCap: cap, lineJoin: .round)
        case .dashed:
            return StrokeStyle(lineWidth: width, lineCap: .butt, lineJoin: .round,
                               dash: [max(1.5 * scale, 3 * width), max(1 * scale, 2 * width)])
        case .dotted:
            return StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round,
                               dash: [0, max(0.7 * scale, 2.5 * width)])
        }
    }
}

/// Which sides of a rectangle get a border line.
nonisolated struct BorderSides: Equatable, Codable {
    var top = true, right = true, bottom = true, left = true
    var all: Bool { top && right && bottom && left }
    var none: Bool { !top && !right && !bottom && !left }
}

nonisolated enum ShapeGridStyle: String, CaseIterable, Identifiable, Codable {
    case none = "None", squares = "Squares", lined = "Lined", columns = "Columns", dots = "Dots"
    var id: String { rawValue }
}

/// A grid drawn inside a rectangle or ellipse, starting at its top-left corner and clipped to it.
nonisolated struct ShapeGrid: Equatable, Codable {
    var style: ShapeGridStyle = .none
    var spacingMM: Double = 5
    var lineWidthMM: Double = 0.2
    var color: RGBA = RGBA(hex: 0xB9BEC2)
    var lineStyle: LineStyle = .solid

    init() {}

    private enum Keys: String, CodingKey { case style, spacingMM, lineWidthMM, color, lineStyle }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = ShapeGrid()
        style = c.lenient(.style, d.style)
        spacingMM = clamp(c.lenient(.spacingMM, d.spacingMM), Limits.spacingMM, d.spacingMM)
        lineWidthMM = clamp(c.lenient(.lineWidthMM, d.lineWidthMM), Limits.gridLineMM, d.lineWidthMM)
        color = c.lenient(.color, d.color)
        lineStyle = c.lenient(.lineStyle, d.lineStyle)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(style, forKey: .style)
        try c.encode(spacingMM, forKey: .spacingMM)
        try c.encode(lineWidthMM, forKey: .lineWidthMM)
        try c.encode(color, forKey: .color)
        try c.encode(lineStyle, forKey: .lineStyle)
    }
}

/// Finer lines that divide each main grid cell (row/column grids only).
nonisolated struct Subgrid: Equatable, Codable {
    var enabled = false
    var divisions = 2
    var lineWidthMM: Double = 0.12
    var color: RGBA = RGBA(hex: 0xE3E5E6)
    var lineStyle: LineStyle = .dotted

    init() {}

    private enum Keys: String, CodingKey { case enabled, divisions, lineWidthMM, color, lineStyle }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = Subgrid()
        enabled = c.lenient(.enabled, d.enabled)
        divisions = min(max(c.lenient(.divisions, d.divisions), Limits.subdivisions.lowerBound), Limits.subdivisions.upperBound)
        lineWidthMM = clamp(c.lenient(.lineWidthMM, d.lineWidthMM), Limits.gridLineMM, d.lineWidthMM)
        color = c.lenient(.color, d.color)
        lineStyle = c.lenient(.lineStyle, d.lineStyle)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(divisions, forKey: .divisions)
        try c.encode(lineWidthMM, forKey: .lineWidthMM)
        try c.encode(color, forKey: .color)
        try c.encode(lineStyle, forKey: .lineStyle)
    }
}

nonisolated extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` if it's missing or can't be read.
    func lenient<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

/// The value ranges the sidebar allows; loading clamps to the same ranges.
nonisolated enum Limits {
    static let paperMM = 20.0...1000.0
    static let spacingMM = 1.0...100.0
    static let marginMM = 0.0...100.0
    static let gridLineMM = 0.05...3.0
    static let isoAngle = 10.0...75.0
    static let shapeLineMM = 0.05...10.0
    static let cornerMM = 0.0...50.0
    static let coordinateMM = -2000.0...3000.0
    static let cellOffset = 0...500
    static let subdivisions = 2...10
}

nonisolated private func clamp(_ v: Double, _ r: ClosedRange<Double>, _ fallback: Double) -> Double {
    v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : fallback
}

nonisolated struct Grid: Equatable, Codable {
    var style: GridStyle = .squares
    var spacingMM: Double = 5
    /// Row height for Rectangles and Lined.
    var rowSpacingMM: Double = 8
    var marginHMM: Double = 10
    var marginVMM: Double = 10
    var lineWidthMM: Double = 0.25
    var color: RGBA = Paper.lightGridColor
    var isoAngleDeg: Double = 30
    var isoVerticals: Bool = true
    var lineStyle: LineStyle = .solid
    /// The visible grid can cover only part of the global grid (row/column grids): it starts at
    /// this column / row and leaves this many columns / rows empty at the end.
    var startColumn = 0
    var startRow = 0
    var skipEndColumns = 0
    var skipEndRows = 0
    var subgrid = Subgrid()

    var rowStepMM: Double { style == .rectangles || style == .lined ? rowSpacingMM : spacingMM }

    init() {}

    private enum Keys: String, CodingKey {
        case style, spacingMM, rowSpacingMM, marginHMM, marginVMM, lineWidthMM, color, isoAngleDeg, isoVerticals
        case lineStyle, startColumn, startRow, skipEndColumns, skipEndRows, subgrid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = Grid()
        style = (try? c.decodeIfPresent(GridStyle.self, forKey: .style)) ?? (c.contains(.style) ? .squares : d.style)
        spacingMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .spacingMM)) ?? d.spacingMM, Limits.spacingMM, d.spacingMM)
        rowSpacingMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .rowSpacingMM)) ?? d.rowSpacingMM, Limits.spacingMM, d.rowSpacingMM)
        marginHMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .marginHMM)) ?? d.marginHMM, Limits.marginMM, d.marginHMM)
        marginVMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .marginVMM)) ?? d.marginVMM, Limits.marginMM, d.marginVMM)
        lineWidthMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .lineWidthMM)) ?? d.lineWidthMM, Limits.gridLineMM, d.lineWidthMM)
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? d.color
        isoAngleDeg = clamp((try? c.decodeIfPresent(Double.self, forKey: .isoAngleDeg)) ?? d.isoAngleDeg, Limits.isoAngle, d.isoAngleDeg)
        isoVerticals = (try? c.decodeIfPresent(Bool.self, forKey: .isoVerticals)) ?? d.isoVerticals
        lineStyle = c.lenient(.lineStyle, d.lineStyle)
        func offset(_ k: Keys) -> Int { min(max(c.lenient(k, 0), Limits.cellOffset.lowerBound), Limits.cellOffset.upperBound) }
        startColumn = offset(.startColumn)
        startRow = offset(.startRow)
        skipEndColumns = offset(.skipEndColumns)
        skipEndRows = offset(.skipEndRows)
        subgrid = c.lenient(.subgrid, d.subgrid)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(style, forKey: .style)
        try c.encode(spacingMM, forKey: .spacingMM)
        try c.encode(rowSpacingMM, forKey: .rowSpacingMM)
        try c.encode(marginHMM, forKey: .marginHMM)
        try c.encode(marginVMM, forKey: .marginVMM)
        try c.encode(lineWidthMM, forKey: .lineWidthMM)
        try c.encode(color, forKey: .color)
        try c.encode(isoAngleDeg, forKey: .isoAngleDeg)
        try c.encode(isoVerticals, forKey: .isoVerticals)
        try c.encode(lineStyle, forKey: .lineStyle)
        try c.encode(startColumn, forKey: .startColumn)
        try c.encode(startRow, forKey: .startRow)
        try c.encode(skipEndColumns, forKey: .skipEndColumns)
        try c.encode(skipEndRows, forKey: .skipEndRows)
        try c.encode(subgrid, forKey: .subgrid)
    }
}

nonisolated enum ShapeKind: String, CaseIterable, Identifiable, Codable {
    case line = "Line", rectangle = "Rectangle", ellipse = "Ellipse"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        }
    }
}

nonisolated struct PaperShape: Identifiable, Equatable, Codable {
    var id = UUID()
    var kind: ShapeKind
    var start: CGPoint
    var end: CGPoint
    var strokeColor: RGBA = Paper.lightInkColor
    var lineWidthMM: Double = 0.4
    var fillColor: RGBA? = nil
    var cornerRadiusMM: Double = 0
    var lineStyle: LineStyle = .solid
    /// Rectangles only: which sides get a border.
    var sides = BorderSides()
    /// Rectangles and ellipses: a grid inside the shape.
    var innerGrid = ShapeGrid()

    init(id: UUID = UUID(), kind: ShapeKind, start: CGPoint, end: CGPoint, strokeColor: RGBA = Paper.lightInkColor,
         lineWidthMM: Double = 0.4, fillColor: RGBA? = nil, cornerRadiusMM: Double = 0,
         lineStyle: LineStyle = .solid, sides: BorderSides = BorderSides(), innerGrid: ShapeGrid = ShapeGrid()) {
        self.id = id; self.kind = kind; self.start = start; self.end = end
        self.strokeColor = strokeColor; self.lineWidthMM = lineWidthMM
        self.fillColor = fillColor; self.cornerRadiusMM = cornerRadiusMM
        self.lineStyle = lineStyle; self.sides = sides; self.innerGrid = innerGrid
    }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    mutating func offset(by d: CGSize) {
        start.x += d.width; start.y += d.height
        end.x += d.width; end.y += d.height
    }

    /// Whether a point (mm) is on the shape, with `tolerance` mm of slack. Filled shapes respond
    /// anywhere inside; unfilled ones only near their outline, so shapes inside a frame stay clickable.
    func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        let slack = tolerance + lineWidthMM / 2
        switch kind {
        case .line:
            let dx = end.x - start.x, dy = end.y - start.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - start.x) * dx + (p.y - start.y) * dy) / len2)) : 0
            return hypot(p.x - (start.x + t * dx), p.y - (start.y + t * dy)) <= slack
        case .rectangle:
            let r = rect
            guard r.insetBy(dx: -slack, dy: -slack).contains(p) else { return false }
            if fillColor != nil || innerGrid.style != .none { return true }
            // Near an edge (the corner radius is small enough to ignore for picking).
            let inner = r.insetBy(dx: slack, dy: slack)
            return inner.isNull || inner.width <= 0 || inner.height <= 0 || !inner.contains(p)
        case .ellipse:
            let r = rect
            let rx = max(r.width / 2, 0.001), ry = max(r.height / 2, 0.001)
            let nx = (p.x - r.midX), ny = (p.y - r.midY)
            // Normalised distance from the centre: 1 on the outline.
            let d = hypot(nx / rx, ny / ry)
            let tolNorm = slack / min(rx, ry)
            if fillColor != nil || innerGrid.style != .none { return d <= 1 + tolNorm }
            return abs(d - 1) <= tolNorm
        }
    }

    private enum Keys: String, CodingKey {
        case id, kind, start, end, strokeColor, lineWidthMM, fillColor, cornerRadiusMM, lineStyle, sides, innerGrid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = try c.decode(ShapeKind.self, forKey: .kind)   // unknown kinds are skipped by Paper
        func point(_ key: Keys) throws -> CGPoint {
            let v = try c.decode(CGPoint.self, forKey: key)
            return CGPoint(x: clamp(v.x, Limits.coordinateMM, 0), y: clamp(v.y, Limits.coordinateMM, 0))
        }
        start = try point(.start)
        end = try point(.end)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        strokeColor = (try? c.decodeIfPresent(RGBA.self, forKey: .strokeColor)) ?? Paper.lightInkColor
        lineWidthMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .lineWidthMM)) ?? 0.4, Limits.shapeLineMM, 0.4)
        fillColor = try? c.decodeIfPresent(RGBA.self, forKey: .fillColor)
        cornerRadiusMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .cornerRadiusMM)) ?? 0, Limits.cornerMM, 0)
        lineStyle = c.lenient(.lineStyle, .solid)
        sides = c.lenient(.sides, BorderSides())
        innerGrid = c.lenient(.innerGrid, ShapeGrid())
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(strokeColor, forKey: .strokeColor)
        try c.encode(lineWidthMM, forKey: .lineWidthMM)
        try c.encodeIfPresent(fillColor, forKey: .fillColor)
        try c.encode(cornerRadiusMM, forKey: .cornerRadiusMM)
        try c.encode(lineStyle, forKey: .lineStyle)
        try c.encode(sides, forKey: .sides)
        try c.encode(innerGrid, forKey: .innerGrid)
    }
}

nonisolated struct Paper: Equatable, Codable {
    /// Written into every file. Bump it whenever a file gains anything an older app would not
    /// understand (a field, a grid style, a shape kind) or a field changes meaning: older apps
    /// refuse to open files with a higher version, so they can never save over data they'd drop.
    static let formatVersion = 1

    var size: PaperSize = .a4
    var landscape = false
    var customWidthMM: Double = 200
    var customHeightMM: Double = 200
    var color: RGBA = Paper.lightPaperColor
    /// Set by the Dark paper preset (paper #333333, grid #58595B).
    var isDark = false
    var grid = Grid()
    var shapes: [PaperShape] = []

    static let lightPaperColor = RGBA(hex: 0xFFFFFF)
    static let lightGridColor = RGBA(hex: 0xD0D2D3)
    static let lightInkColor = RGBA(hex: 0x000000)
    static let darkPaperColor = RGBA(hex: 0x333333)
    static let darkGridColor = RGBA(hex: 0x58595B)
    static let darkInkColor = RGBA(hex: 0xD0D2D3)

    init() {}

    /// Applies the light or dark paper preset (paper and grid colours).
    mutating func applyPreset(dark: Bool) {
        isDark = dark
        color = dark ? Self.darkPaperColor : Self.lightPaperColor
        grid.color = dark ? Self.darkGridColor : Self.lightGridColor
    }

    /// Whether the paper colour itself is dark (also true for a custom dark colour).
    var looksDark: Bool { color.luminance < 0.35 }

    var sizeMM: CGSize {
        let base = size.portraitMM ?? CGSize(width: clamp(customWidthMM, Limits.paperMM, 200),
                                             height: clamp(customHeightMM, Limits.paperMM, 200))
        return landscape ? CGSize(width: base.height, height: base.width) : base
    }

    private enum Keys: String, CodingKey {
        case version, size, landscape, customWidthMM, customHeightMM, color, isDark, grid, shapes
    }

    /// Decodes a shape, or nothing if it can't be read (e.g. a shape kind from a newer version).
    private struct LenientShape: Decodable {
        let shape: PaperShape?
        init(from decoder: Decoder) throws { shape = try? PaperShape(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        // A file from a newer Ruled may hold things this version would silently drop, and
        // autosave would then write the file back without them. Refuse it instead.
        // (Files written before the version field existed count as version 1.)
        let version = (try? c.decodeIfPresent(Double.self, forKey: .version)) ?? 1
        guard version <= Double(Self.formatVersion) else {
            throw PaperFileError.newerVersion(version)
        }
        let d = Paper()
        size = (try?c.decodeIfPresent(PaperSize.self, forKey: .size)) ?? d.size
        landscape = (try? c.decodeIfPresent(Bool.self, forKey: .landscape)) ?? d.landscape
        customWidthMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .customWidthMM)) ?? d.customWidthMM, Limits.paperMM, d.customWidthMM)
        customHeightMM = clamp((try? c.decodeIfPresent(Double.self, forKey: .customHeightMM)) ?? d.customHeightMM, Limits.paperMM, d.customHeightMM)
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? d.color
        isDark = (try? c.decodeIfPresent(Bool.self, forKey: .isDark)) ?? d.isDark
        grid = (try? c.decodeIfPresent(Grid.self, forKey: .grid)) ?? d.grid
        shapes = ((try? c.decodeIfPresent([LenientShape].self, forKey: .shapes)) ?? []).compactMap(\.shape)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(Self.formatVersion, forKey: .version)
        try c.encode(size, forKey: .size)
        try c.encode(landscape, forKey: .landscape)
        try c.encode(customWidthMM, forKey: .customWidthMM)
        try c.encode(customHeightMM, forKey: .customHeightMM)
        try c.encode(color, forKey: .color)
        try c.encode(isDark, forKey: .isDark)
        try c.encode(grid, forKey: .grid)
        try c.encode(shapes, forKey: .shapes)
    }
}

// MARK: - Document

extension UTType {
    nonisolated static let ruledPaper = UTType(exportedAs: "io.github.docoogway.ruled.paper", conformingTo: .json)
}

/// Why a .ruled file can't be opened. The messages appear in the system's open-error alert.
nonisolated enum PaperFileError: LocalizedError, Equatable {
    case newerVersion(Double)

    var errorDescription: String? {
        switch self {
        case .newerVersion:
            return "This file was made with a newer version of Ruled."
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .newerVersion:
            return "Update Ruled to open it. It isn't opened here, so nothing in it can be lost."
        }
    }
}

/// A .ruled file: the paper as JSON.
nonisolated struct PaperDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.ruledPaper] }

    var paper = Paper()

    init() {}

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        paper = try JSONDecoder().decode(Paper.self, from: data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(paper))
    }
}
