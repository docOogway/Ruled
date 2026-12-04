//
//  PaperSidebar.swift
//  Ruled
//
//  Settings for the paper, its grid, and the selected shape (or the defaults for new shapes).
//

import SwiftUI

struct PaperSidebar: View {
    @Binding var paper: Paper
    @Binding var selection: Set<UUID>
    @Binding var defaults: PaperShape

    /// Index of the selected shape when exactly one is selected.
    private var selectedIndex: Int? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return paper.shapes.firstIndex { $0.id == id }
    }

    var body: some View {
        Form {
            Section("Paper") {
                Picker("Size", selection: $paper.size) {
                    ForEach(PaperSize.allCases) { Text($0.rawValue).tag($0) }
                }
                if paper.size == .custom {
                    mmField("Width", $paper.customWidthMM, Limits.paperMM, 1)
                    mmField("Height", $paper.customHeightMM, Limits.paperMM, 1)
                }
                Toggle("Landscape", isOn: $paper.landscape)
                Toggle("Dark paper", isOn: Binding(
                    get: { paper.isDark },
                    set: { dark in withAnimation(.easeInOut(duration: 0.25)) { paper.applyPreset(dark: dark) } }
                ))
                ColorPicker("Colour", selection: Binding(
                    get: { paper.color.color },
                    set: {
                        paper.color = RGBA($0)
                        paper.isDark = paper.looksDark   // keep the Dark paper toggle honest
                    }
                ), supportsOpacity: false)
            }

            Section("Grid") {
                Picker("Style", selection: $paper.grid.style) {
                    ForEach(GridStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                if paper.grid.style != .none {
                    mmField(paper.grid.style == .lined ? "Column" : "Spacing", $paper.grid.spacingMM, Limits.spacingMM, 0.5)
                    if paper.grid.style == .rectangles || paper.grid.style == .lined {
                        mmField("Row height", $paper.grid.rowSpacingMM, Limits.spacingMM, 0.5)
                    }
                    mmField("Margin left/right", $paper.grid.marginHMM, Limits.marginMM, 1)
                    mmField("Margin top/bottom", $paper.grid.marginVMM, Limits.marginMM, 1)
                    mmField("Line width", $paper.grid.lineWidthMM, Limits.gridLineMM, 0.05)
                    ColorPicker("Colour", selection: rgba($paper.grid.color))
                    if paper.grid.style == .isometric {
                        mmField("Angle (°)", $paper.grid.isoAngleDeg, Limits.isoAngle, 1)
                        Toggle("Vertical lines", isOn: $paper.grid.isoVerticals)
                    }
                }
            }

            if let i = selectedIndex {
                Section("Selected \(paper.shapes[i].kind.rawValue)") {
                    shapeControls($paper.shapes[i])
                    Button("Delete", role: .destructive) {
                        let id = paper.shapes[i].id
                        paper.shapes.removeAll { $0.id == id }
                        selection = []
                    }
                }
            } else if selection.count > 1 {
                Section("\(selection.count) shapes selected") {
                    Text("Drag to move them together, arrow keys to nudge.")
                        .foregroundStyle(.secondary)
                    Button("Delete \(selection.count) Shapes", role: .destructive) {
                        let ids = selection
                        paper.shapes.removeAll { ids.contains($0.id) }
                        selection = []
                    }
                }
            } else {
                Section("New shapes") {
                    shapeControls($defaults)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func shapeControls(_ shape: Binding<PaperShape>) -> some View {
        ColorPicker("Line colour", selection: rgba(shape.strokeColor))
        mmField("Line width", shape.lineWidthMM, Limits.shapeLineMM, 0.05)
        if shape.wrappedValue.kind != .line || shape.wrappedValue.id == defaults.id {
            Toggle("Fill", isOn: Binding(
                get: { shape.wrappedValue.fillColor != nil },
                set: { shape.wrappedValue.fillColor = $0 ? RGBA(hex: 0xEBEBEB) : nil }
            ))
            if shape.wrappedValue.fillColor != nil {
                ColorPicker("Fill colour", selection: Binding(
                    get: { shape.wrappedValue.fillColor?.color ?? .clear },
                    set: { shape.wrappedValue.fillColor = RGBA($0) }
                ))
            }
        }
        if shape.wrappedValue.kind == .rectangle || shape.wrappedValue.id == defaults.id {
            mmField("Corner radius", shape.cornerRadiusMM, Limits.cornerMM, 0.5)
        }
    }

    /// A colour picker binding onto a stored RGBA value.
    private func rgba(_ value: Binding<RGBA>) -> Binding<Color> {
        Binding(get: { value.wrappedValue.color }, set: { value.wrappedValue = RGBA($0) })
    }

    /// Number field in mm with a stepper.
    private func mmField(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: Binding(
                    get: { value.wrappedValue },
                    set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }
                ), format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                Stepper(title, value: value, in: range, step: step).labelsHidden()
            }
        }
    }
}
