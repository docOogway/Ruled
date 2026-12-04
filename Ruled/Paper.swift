//
//  Paper.swift
//  Ruled
//
//  The paper being designed: page size and colour, a background grid, and simple shapes.
//  All geometry is in millimetres, origin top-left. Saved as JSON in a .ruled document.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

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

    /// Grids made of rows and columns (they support snapping and a separate row height).
    var isRectangular: Bool { [.squares, .dots, .lined, .rectangles].contains(self) }
}

nonisolated struct Grid: Equatable, Codable {
    var style: GridStyle = .squares
    var spacingMM: Double = 5
    /// Row height for Rectangles and Lined.
    var rowSpacingMM: Double = 8
    var marginHMM: Double = 10
    var marginVMM: Double = 10
    var lineWidthMM: Double = 0.25
    var color: Color = Paper.lightGridColor
    var isoAngleDeg: Double = 30
    var isoVerticals: Bool = true

    var rowStepMM: Double { style == .rectangles || style == .lined ? rowSpacingMM : spacingMM }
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
    var strokeColor: Color = .black
    var lineWidthMM: Double = 0.4
    var fillColor: Color? = nil
    var cornerRadiusMM: Double = 0

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    mutating func offset(by d: CGSize) {
        start.x += d.width; start.y += d.height
        end.x += d.width; end.y += d.height
    }

    /// Whether a point (mm) is on the shape, with `tolerance` mm of slack.
    func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .line:
            let dx = end.x - start.x, dy = end.y - start.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - start.x) * dx + (p.y - start.y) * dy) / len2)) : 0
            return hypot(p.x - (start.x + t * dx), p.y - (start.y + t * dy)) <= tolerance + lineWidthMM / 2
        case .rectangle, .ellipse:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        }
    }
}

nonisolated struct Paper: Equatable, Codable {
    var size: PaperSize = .a4
    var landscape = false
    var customWidthMM: Double = 200
    var customHeightMM: Double = 200
    var color: Color = .white
    /// Set by the Dark paper preset (paper #333333, grid #58595B).
    var isDark = false
    var grid = Grid()
    var shapes: [PaperShape] = []

    static let lightPaperColor = Color.white
    static let lightGridColor = Color(red: 0xD0 / 255, green: 0xD2 / 255, blue: 0xD3 / 255)
    static let lightInkColor = Color.black
    static let darkPaperColor = Color(red: 0x33 / 255, green: 0x33 / 255, blue: 0x33 / 255)
    static let darkGridColor = Color(red: 0x58 / 255, green: 0x59 / 255, blue: 0x5B / 255)
    static let darkInkColor = Color(red: 0xD0 / 255, green: 0xD2 / 255, blue: 0xD3 / 255)

    /// Applies the light or dark paper preset (paper and grid colours).
    mutating func applyPreset(dark: Bool) {
        isDark = dark
        color = dark ? Self.darkPaperColor : Self.lightPaperColor
        grid.color = dark ? Self.darkGridColor : Self.lightGridColor
    }

    var sizeMM: CGSize {
        let base = size.portraitMM ?? CGSize(width: max(20, customWidthMM), height: max(20, customHeightMM))
        return landscape ? CGSize(width: base.height, height: base.width) : base
    }
}

// MARK: - Saving

/// Colours are stored as sRGB components so documents open the same everywhere.
extension Color: @retroactive Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer().decode([Double].self)
        guard c.count == 4 else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "colour")) }
        self.init(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: c[3])
    }

    public func encode(to encoder: Encoder) throws {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        var container = encoder.singleValueContainer()
        // Rounded so saving the same colour twice writes the same file.
        try container.encode([ns.redComponent, ns.greenComponent, ns.blueComponent, ns.alphaComponent]
            .map { (Double($0) * 10_000).rounded() / 10_000 })
    }
}

extension UTType {
    nonisolated static let ruledPaper = UTType(exportedAs: "io.github.docoogway.ruled.paper")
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
