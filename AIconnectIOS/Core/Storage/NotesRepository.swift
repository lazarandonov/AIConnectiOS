//
//  NotesRepository.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation

nonisolated struct NotesRepository: Sendable {
    private let fileURL: URL
    private let configKey = "rs.AIconnectIOS.walletBridgeConfig"

    init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let appDir = baseDir.appendingPathComponent("AIconnectIOS", isDirectory: true)
        self.fileURL = appDir.appendingPathComponent("notes.json")
    }

    func loadNotes() -> [NoteItem] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let seeded = Self.seededNotes()
            saveNotes(seeded)
            return seeded
        }
        guard
            let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([NoteItem].self, from: data)
        else {
            return Self.seededNotes()
        }
        return decoded
    }

    func saveNotes(_ notes: [NoteItem]) {
        let folder = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(notes) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func loadConfig() -> WalletBridgeConfig {
        guard
            let data = UserDefaults.standard.data(forKey: configKey),
            var config = try? JSONDecoder().decode(WalletBridgeConfig.self, from: data)
        else {
            return .default
        }
        config.hasStoredAPIKey = false
        return config
    }

    func saveConfig(_ config: WalletBridgeConfig) {
        var sanitized = config
        sanitized.hasStoredAPIKey = false
        guard let data = try? JSONEncoder().encode(sanitized) else { return }
        UserDefaults.standard.set(data, forKey: configKey)
    }

    static func seededNotes() -> [NoteItem] {
        [
            NoteItem(
                title: "TensorPass iOS Assignment",
                body: "Build a SwiftUI iOS 26 mini app using WebView/WebPage, MVI, and @tensorpass/aiconnect.",
                isCompleted: false
            ),
            NoteItem(
                title: "Open Pull Request on aiconnect",
                body: "Review CONTRIBUTING.md, verify checks with Node >=26, and submit a focused PR.",
                isCompleted: false
            ),
            NoteItem(
                title: "Verify Swift ToolSource Bridge",
                body: "Confirm native iOS notes can be listed, searched, and created from the AI chat.",
                isCompleted: true
            ),
        ]
    }
}
