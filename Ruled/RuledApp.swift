//
//  RuledApp.swift
//  Ruled
//
//  A small Mac app for designing custom paper (grid + simple shapes) and exporting it as PDF.
//  Document-based: each window is a .ruled file with Save, Open Recent, autosave and versions.
//

import SwiftUI

@main
struct RuledApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: PaperDocument()) { file in
            PaperEditorView(document: file.$document, fileURL: file.fileURL)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 820)
        .commands { DuplicateCommand() }
    }
}
