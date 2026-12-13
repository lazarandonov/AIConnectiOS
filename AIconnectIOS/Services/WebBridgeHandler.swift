//
//  WebBridgeHandler.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation
import os
import WebKit

private let bridgeLog = Logger(subsystem: "rs.AIconnectIOS", category: "WebBridge")

@MainActor
protocol WebBridgeDelegate: AnyObject {
    func bridgeDidReceiveSDKConnection(_ snapshot: SDKConnectionSnapshot)
    func bridgeRequestedToolList() -> String
    func bridgeCalledTool(name: String, argumentsJSON: String) -> String
    func bridgeWalletStatus() -> [String: Any]
    func bridgeConnectWallet() -> [String: Any]
    func bridgeDisconnectWallet()
    func bridgeExecuteChat(
        requestId: String,
        paramsJSON: String,
        onEventJSON: @escaping @Sendable (String) async -> Void
    ) async -> String
    func bridgeCancelChat(requestId: String)
    func bridgeShouldOpenExternalURL(_ url: URL)
    func bridgeShouldAllowLocalOrigin(_ url: URL) -> Bool
}

@MainActor
final class WebBridgeHandler: NSObject, WKScriptMessageHandlerWithReply, WebPage.NavigationDeciding, WebPage.DialogPresenting {
    static let channelNames = ["nativeTools", "sdkEvents", "walletBridge"]

    weak var delegate: WebBridgeDelegate?
    weak var webPage: WebPage?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any] else {
            return (nil, "Expected dictionary payload")
        }

        switch message.name {
        case "nativeTools":
            return handleToolsMessage(body)

        case "sdkEvents":
            handleSDKEvent(body)
            return ("ok", nil)

        case "walletBridge":
            return await handleWalletBridge(body)

        default:
            return (nil, "Unknown message handler: \(message.name)")
        }
    }

    func decidePolicy(
        for action: WebPage.NavigationAction,
        preferences: inout WebPage.NavigationPreferences
    ) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else {
            return .cancel
        }
        bridgeLog.info("decidePolicy: \(url.absoluteString, privacy: .public) targetNil=\(action.target == nil)")

        if let scheme = url.scheme?.lowercased(), scheme.hasPrefix("x-safari-") {
            delegate?.bridgeShouldOpenExternalURL(url)
            return .cancel
        }

        if url.host?.lowercased() == "tensorpass.app", url.path == "/open" {
            delegate?.bridgeShouldOpenExternalURL(url)
            return .cancel
        }

        if action.target == nil, delegate?.bridgeShouldAllowLocalOrigin(url) == false {
            delegate?.bridgeShouldOpenExternalURL(url)
            return .cancel
        }

        return .allow
    }

    func handleJavaScriptAlert(message: String, initiatedBy frame: WebPage.FrameInfo) async {
        // Handled silently so native alerts never block WebPage execution.
    }

    func handleJavaScriptConfirm(
        message: String,
        initiatedBy frame: WebPage.FrameInfo
    ) async -> WebPage.JavaScriptConfirmResult {
        .ok
    }

    func handleJavaScriptPrompt(
        message: String,
        defaultText: String?,
        initiatedBy frame: WebPage.FrameInfo
    ) async -> WebPage.JavaScriptPromptResult {
        .ok(defaultText ?? "")
    }

    private func handleToolsMessage(_ body: [String: Any]) -> (Any?, String?) {
        let type = body["type"] as? String
        switch type {
        case "listTools":
            return (delegate?.bridgeRequestedToolList() ?? "[]", nil)

        case "callTool":
            let name = body["name"] as? String ?? ""
            let args = body["arguments"] as? String ?? "{}"
            let result = delegate?.bridgeCalledTool(name: name, argumentsJSON: args) ?? "{}"
            return (result, nil)

        default:
            return (nil, "Unsupported nativeTools action")
        }
    }

    private func handleSDKEvent(_ body: [String: Any]) {
        let type = body["type"] as? String ?? "unknown"
        bridgeLog.info("sdkEvent: \(type, privacy: .public)")
        if type == "jsError" {
            let message = body["message"] as? String ?? "Unknown JS error"
            bridgeLog.error("JS Error: \(message, privacy: .public)")
            return
        }
        guard type == "connectionChanged" else { return }
        let snapshot = SDKConnectionSnapshot(
            status: body["status"] as? String ?? "checking",
            providerName: body["providerName"] as? String,
            model: body["model"] as? String,
            walletHost: body["walletHost"] as? String,
            routeKind: body["routeKind"] as? String,
            errorMessage: body["message"] as? String
        )
        delegate?.bridgeDidReceiveSDKConnection(snapshot)
    }

    private func handleWalletBridge(_ body: [String: Any]) async -> (Any?, String?) {
        let method = body["method"] as? String ?? ""

        switch method {
        case "status":
            let payload = delegate?.bridgeWalletStatus() ?? ["connected": false]
            return (encodeJSON(payload), nil)

        case "connect":
            let payload = delegate?.bridgeConnectWallet() ?? ["connected": false]
            return (encodeJSON(payload), nil)

        case "disconnect":
            delegate?.bridgeDisconnectWallet()
            return (encodeJSON(["ok": true]), nil)

        case "cancelChat":
            if let requestId = body["requestId"] as? String {
                delegate?.bridgeCancelChat(requestId: requestId)
            }
            return (encodeJSON(["ok": true]), nil)

        case "chat":
            let requestId = body["requestId"] as? String ?? ""
            let paramsJson = body["paramsJson"] as? String ?? "{}"
            guard let delegate else {
                return (WalletLLMClient.encodeErrorJSON(status: 500, code: "wallet_error", message: "Bridge unavailable"), nil)
            }

            let responseJSON = await delegate.bridgeExecuteChat(requestId: requestId, paramsJSON: paramsJson) { [weak self] eventJSON in
                await self?.dispatchStreamEvent(requestId: requestId, eventJSON: eventJSON)
            }
            return (responseJSON, nil)

        default:
            return (encodeJSON(["__walletError": ["status": 400, "message": "Unsupported method: \(method)"]]), nil)
        }
    }

    private func dispatchStreamEvent(requestId: String, eventJSON: String) async {
        guard let webPage else { return }
        let js = "window.__aiwalletStreamEvent?.(requestId, eventJSON);"
        _ = try? await webPage.callJavaScript(
            js,
            arguments: ["requestId": requestId, "eventJSON": eventJSON]
        )
    }

    private func encodeJSON(_ object: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object),
            let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }
}
