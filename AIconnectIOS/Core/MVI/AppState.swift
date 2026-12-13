//
//  AppState.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation

nonisolated enum WalletBridgeMode: String, CaseIterable, Codable, Equatable, Sendable {
    case nativeDemoWallet
    case nativeKeychainWallet
    case webAccountOnly

    var title: String {
        switch self {
        case .nativeDemoWallet:
            return "Native Wallet (Demo)"
        case .nativeKeychainWallet:
            return "Native Wallet (Keychain)"
        case .webAccountOnly:
            return "Web Accounts"
        }
    }

    var subtitle: String {
        switch self {
        case .nativeDemoWallet:
            return "Injects window.aiwallet using a local Swift simulator with live tool calls."
        case .nativeKeychainWallet:
            return "Injects window.aiwallet backed by an API key stored in iOS Keychain."
        case .webAccountOnly:
            return "No injected wallet. Uses OpenRouter or TensorPass OAuth directly in WebPage."
        }
    }

    var injectsNativeWallet: Bool {
        self != .webAccountOnly
    }
}

nonisolated enum KeychainProviderKind: String, CaseIterable, Codable, Equatable, Sendable {
    case openRouter
    case openAI

    var displayName: String {
        switch self {
        case .openRouter:
            return "OpenRouter"
        case .openAI:
            return "OpenAI"
        }
    }

    var defaultModel: String {
        switch self {
        case .openRouter:
            return "openai/gpt-4o-mini"
        case .openAI:
            return "gpt-4o-mini"
        }
    }

    var chatCompletionsURL: URL {
        switch self {
        case .openRouter:
            return URL(string: "https://openrouter.ai/api/v1/chat/completions")!
        case .openAI:
            return URL(string: "https://api.openai.com/v1/chat/completions")!
        }
    }
}

nonisolated struct WalletBridgeConfig: Codable, Equatable, Sendable {
    var mode: WalletBridgeMode
    var providerKind: KeychainProviderKind
    var model: String
    var siteKey: String
    var hasStoredAPIKey: Bool

    static let `default` = WalletBridgeConfig(
        mode: .nativeDemoWallet,
        providerKind: .openRouter,
        model: KeychainProviderKind.openRouter.defaultModel,
        siteKey: "",
        hasStoredAPIKey: false
    )

    var activeProviderName: String {
        switch mode {
        case .nativeDemoWallet:
            return "Swift Demo Wallet"
        case .nativeKeychainWallet:
            return providerKind.displayName
        case .webAccountOnly:
            return "Web Account"
        }
    }

    var activeModelName: String {
        switch mode {
        case .nativeDemoWallet:
            return "demo-notes-assistant"
        case .nativeKeychainWallet:
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? providerKind.defaultModel : trimmed
        case .webAccountOnly:
            return ""
        }
    }
}

nonisolated struct NoteItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var body: String
    var isCompleted: Bool
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        body: String,
        isCompleted: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.isCompleted = isCompleted
        self.updatedAt = updatedAt
    }
}

nonisolated struct SDKConnectionSnapshot: Equatable, Sendable {
    var status: String
    var providerName: String?
    var model: String?
    var walletHost: String?
    var routeKind: String?
    var errorMessage: String?

    static let initial = SDKConnectionSnapshot(status: "checking")
}

nonisolated struct BridgeLogEntry: Identifiable, Equatable, Sendable {
    nonisolated enum Direction: String, Equatable, Sendable {
        case jsToSwift = "JS → Swift"
        case swiftToJS = "Swift → JS"
        case network = "Network"
        case system = "System"
    }

    var id: UUID
    var timestamp: Date
    var direction: Direction
    var title: String
    var detail: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: Direction,
        title: String,
        detail: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.title = title
        self.detail = detail
    }
}

nonisolated enum ActiveSheet: String, Identifiable, Equatable, Sendable {
    case notes
    case bridgeSettings

    var id: String { rawValue }
}

nonisolated struct AppState: Equatable, Sendable {
    var serverURL: URL?
    var serverError: String?
    var sdkConnection: SDKConnectionSnapshot = .initial
    var walletConfig: WalletBridgeConfig = .default
    var isNativeWalletConnected: Bool = true
    var notes: [NoteItem] = []
    var bridgeLogs: [BridgeLogEntry] = []
    var activeSheet: ActiveSheet?
    var bannerMessage: String?
}
