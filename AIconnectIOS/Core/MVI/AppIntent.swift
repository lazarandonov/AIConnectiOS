//
//  AppIntent.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation

nonisolated enum AppIntent: Equatable, Sendable {
    case onAppear
    case reloadWebPage
    case presentSheet(ActiveSheet?)
    case addNote(title: String, body: String)
    case toggleNote(UUID)
    case deleteNotes(offsets: [Int])
    case selectBridgeMode(WalletBridgeMode)
    case selectProviderKind(KeychainProviderKind)
    case updateModel(String)
    case updateSiteKey(String)
    case saveAPIKey(String)
    case deleteAPIKey
    case disconnectNativeWallet
    case clearBridgeLogs
    case askPrompt(String)
    case dismissBanner
}

nonisolated enum AppAction: Equatable, Sendable {
    case intent(AppIntent)
    case persistenceLoaded(notes: [NoteItem], config: WalletBridgeConfig, hasAPIKey: Bool)
    case serverStarted(URL)
    case serverFailed(String)
    case sdkConnectionChanged(SDKConnectionSnapshot)
    case notesMutated([NoteItem], log: BridgeLogEntry?)
    case nativeWalletConnectionChanged(Bool)
    case apiKeySaved(Bool)
    case apiKeyDeleted
    case externalLinkTapped(URL)
    case logRecorded(BridgeLogEntry)
    case bannerUpdated(String?)
}

nonisolated enum AppEffect: Equatable, Sendable {
    case loadPersistence
    case startLocalServer
    case loadWebPage(URL)
    case reloadWebPage
    case persistNotes([NoteItem])
    case persistConfig(WalletBridgeConfig)
    case saveKeychainAPIKey(String, KeychainProviderKind)
    case deleteKeychainAPIKey(KeychainProviderKind)
    case checkKeychainAPIKey(KeychainProviderKind)
    case notifyWalletLinkChanged(connected: Bool, providerName: String, model: String)
    case askChat(String)
    case openExternalURL(URL)
}
