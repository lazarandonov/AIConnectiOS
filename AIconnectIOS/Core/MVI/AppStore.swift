//
//  AppStore.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation
import Observation
import UIKit
import WebKit

@Observable
@MainActor
final class AppStore: WebBridgeDelegate {
    private(set) var state = AppState()
    private(set) var webPage: WebPage

    private let repository: NotesRepository
    private let keychain: KeychainStore
    private let server = LocalWebServer()
    private let bridgeHandler = WebBridgeHandler()
    private let userContentController: WKUserContentController
    private var activeChatTasks: [String: Task<String, Never>] = [:]

    init(
        repository: NotesRepository = NotesRepository(),
        keychain: KeychainStore = KeychainStore()
    ) {
        self.repository = repository
        self.keychain = keychain

        let initialConfig = repository.loadConfig()
        let controller = WKUserContentController()
        self.userContentController = controller
        self.webPage = Self.makeWebPage(
            config: initialConfig,
            controller: controller,
            handler: bridgeHandler
        )
        self.bridgeHandler.delegate = self
        self.bridgeHandler.webPage = webPage
    }

    func send(_ intent: AppIntent) {
        dispatch(.intent(intent))
    }

    private func dispatch(_ action: AppAction) {
        let effects = AppReducer.reduce(&state, action: action)
        for effect in effects {
            runEffect(effect)
        }
    }

    private func runEffect(_ effect: AppEffect) {
        switch effect {
        case .loadPersistence:
            let notes = repository.loadNotes()
            let config = repository.loadConfig()
            let hasKey = keychain.hasAPIKey(for: config.providerKind)
            dispatch(.persistenceLoaded(notes: notes, config: config, hasAPIKey: hasKey))
            let connected = config.mode == .nativeDemoWallet
                || (config.mode == .nativeKeychainWallet && hasKey)
            dispatch(.nativeWalletConnectionChanged(connected))
            syncUserScripts(for: config)

        case .startLocalServer:
            Task { [weak self] in
                guard let self else { return }
                do {
                    let url = try await server.start()
                    dispatch(.serverStarted(url))
                } catch {
                    dispatch(.serverFailed(error.localizedDescription))
                }
            }

        case .loadWebPage(let url):
            syncUserScripts(for: state.walletConfig)
            loadURL(url)

        case .reloadWebPage:
            cancelAllActiveChats()
            syncUserScripts(for: state.walletConfig)
            if let serverURL = state.serverURL {
                loadURL(serverURL)
            }

        case .persistNotes(let notes):
            repository.saveNotes(notes)

        case .persistConfig(let config):
            repository.saveConfig(config)

        case .saveKeychainAPIKey(let key, let provider):
            do {
                try keychain.saveAPIKey(key, for: provider)
                dispatch(.apiKeySaved(true))
            } catch {
                dispatch(.bannerUpdated(error.localizedDescription))
            }

        case .deleteKeychainAPIKey(let provider):
            keychain.deleteAPIKey(for: provider)
            dispatch(.apiKeyDeleted)

        case .checkKeychainAPIKey(let provider):
            let hasKey = keychain.hasAPIKey(for: provider)
            dispatch(.apiKeySaved(hasKey))

        case .notifyWalletLinkChanged(let connected, let providerName, let model):
            Task { [weak self] in
                await self?.pushWalletLinkToPage(
                    connected: connected,
                    providerName: providerName,
                    model: model
                )
            }

        case .askChat(let prompt):
            Task { [weak self] in
                _ = try? await self?.webPage.callJavaScript(
                    "window.__aiconnectHost?.ask(prompt);",
                    arguments: ["prompt": prompt]
                )
            }

        case .openExternalURL(let url):
            UIApplication.shared.open(url)
        }
    }

    private func loadURL(_ url: URL) {
        Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in webPage.load(url) {
                    if event == .finished {
                        dispatch(.logRecorded(BridgeLogEntry(
                            direction: .system,
                            title: "WebPage loaded",
                            detail: url.absoluteString
                        )))
                    }
                }
            } catch {
                dispatch(.logRecorded(BridgeLogEntry(
                    direction: .system,
                    title: "WebPage navigation failed",
                    detail: error.localizedDescription
                )))
            }
        }
    }

    private func syncUserScripts(for config: WalletBridgeConfig) {
        userContentController.removeAllUserScripts()
        for script in WalletProviderScript.userScripts(for: config) {
            userContentController.addUserScript(script)
        }
    }

    private func pushWalletLinkToPage(connected: Bool, providerName: String, model: String) async {
        let payload: [String: Any] = connected
            ? [
                "connected": true,
                "providerName": providerName,
                "model": model,
                "reads": ["image": false, "pdf": false],
                "dictation": "none",
                "toolImages": false,
            ]
            : ["connected": false]

        guard
            let data = try? JSONSerialization.data(withJSONObject: payload),
            let json = String(data: data, encoding: .utf8)
        else {
            return
        }
        _ = try? await webPage.callJavaScript(
            "window.__aiwalletDispatchLink?.(linkJSON);",
            arguments: ["linkJSON": json]
        )
    }

    private func cancelAllActiveChats() {
        for task in activeChatTasks.values {
            task.cancel()
        }
        activeChatTasks.removeAll()
    }

    private static func makeWebPage(
        config: WalletBridgeConfig,
        controller: WKUserContentController,
        handler: WebBridgeHandler
    ) -> WebPage {
        var pageConfig = WebPage.Configuration()
        for channel in WebBridgeHandler.channelNames {
            controller.addScriptMessageHandler(handler, contentWorld: .page, name: channel)
        }
        for script in WalletProviderScript.userScripts(for: config) {
            controller.addUserScript(script)
        }
        pageConfig.userContentController = controller
        pageConfig.defaultNavigationPreferences.allowsContentJavaScript = true

        let page = WebPage(
            configuration: pageConfig,
            navigationDecider: handler,
            dialogPresenter: handler
        )
        #if DEBUG
        page.isInspectable = true
        #endif
        return page
    }

    // MARK: - WebBridgeDelegate

    func bridgeDidReceiveSDKConnection(_ snapshot: SDKConnectionSnapshot) {
        dispatch(.sdkConnectionChanged(snapshot))
    }

    func bridgeRequestedToolList() -> String {
        dispatch(.logRecorded(BridgeLogEntry(
            direction: .jsToSwift,
            title: "listTools",
            detail: "Exposed 5 native Swift note tools to AI Connect"
        )))
        return NativeToolsExecutor.toolDefinitionsJSON
    }

    func bridgeCalledTool(name: String, argumentsJSON: String) -> String {
        let outcome = NativeToolsExecutor.execute(
            name: name,
            argumentsJSON: argumentsJSON,
            notes: state.notes
        )

        let log = BridgeLogEntry(
            direction: .jsToSwift,
            title: "callTool: \(name)",
            detail: argumentsJSON
        )

        if outcome.didMutate {
            dispatch(.notesMutated(outcome.updatedNotes, log: log))
        } else {
            dispatch(.logRecorded(log))
        }

        return outcome.jsonResult
    }

    func bridgeWalletStatus() -> [String: Any] {
        currentWalletLinkPayload()
    }

    func bridgeConnectWallet() -> [String: Any] {
        let config = state.walletConfig
        if config.mode == .nativeKeychainWallet, !config.hasStoredAPIKey {
            dispatch(.logRecorded(BridgeLogEntry(
                direction: .swiftToJS,
                title: "wallet.connect rejected",
                detail: "No API key stored in Keychain for \(config.providerKind.displayName)"
            )))
            return [
                "__walletError": [
                    "status": 403,
                    "code": "no_account",
                    "message": "Save an API key in Native Wallet Settings first.",
                ],
            ]
        }

        dispatch(.nativeWalletConnectionChanged(true))
        dispatch(.logRecorded(BridgeLogEntry(
            direction: .swiftToJS,
            title: "wallet.connect approved",
            detail: "\(config.activeProviderName) (\(config.activeModelName))"
        )))
        return currentWalletLinkPayload()
    }

    func bridgeDisconnectWallet() {
        dispatch(.nativeWalletConnectionChanged(false))
        dispatch(.logRecorded(BridgeLogEntry(
            direction: .jsToSwift,
            title: "wallet.disconnect",
            detail: "Disconnected native wallet bridge"
        )))
    }

    func bridgeExecuteChat(
        requestId: String,
        paramsJSON: String,
        onEventJSON: @escaping @Sendable (String) async -> Void
    ) async -> String {
        let config = state.walletConfig
        guard state.isNativeWalletConnected else {
            return WalletLLMClient.encodeErrorJSON(
                status: 401,
                code: "site_not_connected",
                message: "Native wallet is disconnected."
            )
        }

        let apiKey = config.mode == .nativeKeychainWallet
            ? keychain.loadAPIKey(for: config.providerKind)
            : nil

        dispatch(.logRecorded(BridgeLogEntry(
            direction: .network,
            title: "wallet.chat started",
            detail: "\(config.activeProviderName) · \(config.activeModelName)"
        )))

        let task = Task<String, Never> {
            do {
                return try await WalletLLMClient.runChat(
                    mode: config.mode,
                    providerKind: config.providerKind,
                    model: config.activeModelName,
                    apiKey: apiKey,
                    paramsJSON: paramsJSON,
                    onEventJSON: onEventJSON
                )
            } catch is CancellationError {
                return WalletLLMClient.encodeErrorJSON(
                    status: 499,
                    code: "answer_stopped",
                    message: "Stopped"
                )
            } catch let bridgeError as WalletBridgeError {
                return WalletLLMClient.encodeErrorJSON(
                    status: bridgeError.status,
                    code: bridgeError.code ?? "provider_refused",
                    message: bridgeError.message
                )
            } catch {
                return WalletLLMClient.encodeErrorJSON(
                    status: 500,
                    code: "provider_down",
                    message: error.localizedDescription
                )
            }
        }

        activeChatTasks[requestId] = task
        let result = await task.value
        activeChatTasks.removeValue(forKey: requestId)
        return result
    }

    func bridgeCancelChat(requestId: String) {
        activeChatTasks[requestId]?.cancel()
        activeChatTasks.removeValue(forKey: requestId)
        dispatch(.logRecorded(BridgeLogEntry(
            direction: .jsToSwift,
            title: "wallet.chat cancelled",
            detail: requestId
        )))
    }

    func bridgeShouldOpenExternalURL(_ url: URL) {
        dispatch(.externalLinkTapped(url))
    }

    func bridgeShouldAllowLocalOrigin(_ url: URL) -> Bool {
        guard let serverURL = state.serverURL else { return false }
        return url.host == serverURL.host && url.port == serverURL.port
    }

    private func currentWalletLinkPayload() -> [String: Any] {
        guard state.isNativeWalletConnected, state.walletConfig.mode.injectsNativeWallet else {
            return ["connected": false]
        }
        return [
            "connected": true,
            "providerName": state.walletConfig.activeProviderName,
            "model": state.walletConfig.activeModelName,
            "reads": ["image": false, "pdf": false],
            "dictation": "none",
            "toolImages": false,
        ]
    }
}
