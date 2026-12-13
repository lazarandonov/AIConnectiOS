//
//  AppReducer.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation

nonisolated enum AppReducer {
    static let maxLogEntries = 80

    static func reduce(_ state: inout AppState, action: AppAction) -> [AppEffect] {
        switch action {
        case .intent(let intent):
            return reduceIntent(&state, intent: intent)

        case .persistenceLoaded(let notes, let config, let hasAPIKey):
            state.notes = notes
            state.walletConfig = config
            state.walletConfig.hasStoredAPIKey = hasAPIKey
            return []

        case .serverStarted(let url):
            state.serverURL = url
            state.serverError = nil
            appendLog(
                &state,
                BridgeLogEntry(direction: .system, title: "Local HTTP server ready", detail: url.absoluteString)
            )
            return [.loadWebPage(url)]

        case .serverFailed(let message):
            state.serverError = message
            state.bannerMessage = "Local server failed: \(message)"
            appendLog(
                &state,
                BridgeLogEntry(direction: .system, title: "Local server error", detail: message)
            )
            return []

        case .sdkConnectionChanged(let snapshot):
            state.sdkConnection = snapshot
            let summary = [snapshot.status, snapshot.providerName, snapshot.model]
                .compactMap { $0 }
                .joined(separator: " · ")
            appendLog(
                &state,
                BridgeLogEntry(direction: .jsToSwift, title: "SDK connection", detail: summary)
            )
            return []

        case .notesMutated(let notes, let log):
            state.notes = notes
            if let log {
                appendLog(&state, log)
            }
            return [.persistNotes(notes)]

        case .nativeWalletConnectionChanged(let connected):
            state.isNativeWalletConnected = connected
            return []

        case .apiKeySaved(let stored):
            state.walletConfig.hasStoredAPIKey = stored
            state.bannerMessage = stored ? "API key saved securely in Keychain." : nil
            appendLog(
                &state,
                BridgeLogEntry(
                    direction: .system,
                    title: "Keychain updated",
                    detail: stored ? "Stored API key for \(state.walletConfig.providerKind.displayName)" : "No key stored"
                )
            )
            if state.walletConfig.mode == .nativeKeychainWallet, stored {
                state.isNativeWalletConnected = true
                return [.reloadWebPage]
            }
            return []

        case .apiKeyDeleted:
            state.walletConfig.hasStoredAPIKey = false
            state.bannerMessage = "API key removed from Keychain."
            if state.walletConfig.mode == .nativeKeychainWallet {
                state.isNativeWalletConnected = false
                return [
                    .notifyWalletLinkChanged(
                        connected: false,
                        providerName: state.walletConfig.activeProviderName,
                        model: state.walletConfig.activeModelName
                    ),
                ]
            }
            return []

        case .externalLinkTapped(let url):
            appendLog(
                &state,
                BridgeLogEntry(direction: .system, title: "External hand-off", detail: url.absoluteString)
            )
            return [.openExternalURL(url)]

        case .logRecorded(let entry):
            appendLog(&state, entry)
            return []

        case .bannerUpdated(let message):
            state.bannerMessage = message
            return []
        }
    }

    private static func reduceIntent(_ state: inout AppState, intent: AppIntent) -> [AppEffect] {
        switch intent {
        case .onAppear:
            guard state.serverURL == nil else { return [] }
            return [.loadPersistence, .startLocalServer]

        case .reloadWebPage:
            return [.reloadWebPage]

        case .presentSheet(let sheet):
            state.activeSheet = sheet
            return []

        case .addNote(let title, let body):
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty else { return [] }
            let note = NoteItem(title: trimmedTitle, body: trimmedBody)
            state.notes.insert(note, at: 0)
            return [.persistNotes(state.notes)]

        case .toggleNote(let id):
            guard let index = state.notes.firstIndex(where: { $0.id == id }) else { return [] }
            state.notes[index].isCompleted.toggle()
            state.notes[index].updatedAt = Date()
            return [.persistNotes(state.notes)]

        case .deleteNotes(let offsets):
            for index in offsets.sorted(by: >) where state.notes.indices.contains(index) {
                state.notes.remove(at: index)
            }
            return [.persistNotes(state.notes)]

        case .selectBridgeMode(let mode):
            guard state.walletConfig.mode != mode else { return [] }
            state.walletConfig.mode = mode
            state.isNativeWalletConnected = mode == .nativeDemoWallet
                || (mode == .nativeKeychainWallet && state.walletConfig.hasStoredAPIKey)
            appendLog(
                &state,
                BridgeLogEntry(direction: .system, title: "Bridge mode switched", detail: mode.title)
            )
            return [.persistConfig(state.walletConfig), .reloadWebPage]

        case .selectProviderKind(let provider):
            guard state.walletConfig.providerKind != provider else { return [] }
            let previousDefault = state.walletConfig.providerKind.defaultModel
            state.walletConfig.providerKind = provider
            if state.walletConfig.model.isEmpty || state.walletConfig.model == previousDefault {
                state.walletConfig.model = provider.defaultModel
            }
            return [
                .persistConfig(state.walletConfig),
                .checkKeychainAPIKey(provider),
                .reloadWebPage,
            ]

        case .updateModel(let model):
            state.walletConfig.model = model
            return [.persistConfig(state.walletConfig)]

        case .updateSiteKey(let siteKey):
            state.walletConfig.siteKey = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
            return [.persistConfig(state.walletConfig)]

        case .saveAPIKey(let rawKey):
            let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                state.bannerMessage = "Enter a non-empty API key."
                return []
            }
            return [.saveKeychainAPIKey(trimmed, state.walletConfig.providerKind)]

        case .deleteAPIKey:
            return [.deleteKeychainAPIKey(state.walletConfig.providerKind)]

        case .disconnectNativeWallet:
            state.isNativeWalletConnected = false
            return [
                .notifyWalletLinkChanged(
                    connected: false,
                    providerName: state.walletConfig.activeProviderName,
                    model: state.walletConfig.activeModelName
                ),
            ]

        case .clearBridgeLogs:
            state.bridgeLogs.removeAll()
            return []

        case .askPrompt(let prompt):
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            state.activeSheet = nil
            return [.askChat(trimmed)]

        case .dismissBanner:
            state.bannerMessage = nil
            return []
        }
    }

    private static func appendLog(_ state: inout AppState, _ entry: BridgeLogEntry) {
        state.bridgeLogs.insert(entry, at: 0)
        if state.bridgeLogs.count > maxLogEntries {
            state.bridgeLogs.removeLast(state.bridgeLogs.count - maxLogEntries)
        }
    }
}
