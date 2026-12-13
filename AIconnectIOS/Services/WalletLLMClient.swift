//
//  WalletLLMClient.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation

nonisolated struct WalletBridgeError: LocalizedError, Sendable {
    let status: Int
    let message: String
    let code: String?

    var errorDescription: String? { message }
}

nonisolated enum WalletLLMClient {
    static func runChat(
        mode: WalletBridgeMode,
        providerKind: KeychainProviderKind,
        model: String,
        apiKey: String?,
        paramsJSON: String,
        onEventJSON: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let params = parseObject(paramsJSON)
        let messages = params["messages"] as? [[String: Any]] ?? []
        let tools = params["tools"] as? [[String: Any]] ?? []

        let onStart: @Sendable (String, String) async -> Void = { provider, activeModel in
            await onEventJSON(encodeObject([
                "kind": "start",
                "providerName": provider,
                "model": activeModel,
            ]))
        }
        let onText: @Sendable (String) async -> Void = { delta in
            await onEventJSON(encodeObject([
                "kind": "text",
                "delta": delta,
            ]))
        }

        let response: [String: Any]
        switch mode {
        case .nativeDemoWallet:
            response = try await runDemoTurn(
                messages: messages,
                tools: tools,
                providerName: "Swift Demo Wallet",
                model: "demo-notes-assistant",
                onStart: onStart,
                onText: onText
            )

        case .nativeKeychainWallet:
            guard let apiKey, !apiKey.isEmpty else {
                throw WalletBridgeError(
                    status: 401,
                    message: "Save an API key in Native Wallet Settings first.",
                    code: "site_not_connected"
                )
            }
            let options = params["options"] as? [String: Any] ?? [:]
            response = try await runOpenAICompatibleSSE(
                endpoint: providerKind.chatCompletionsURL,
                apiKey: apiKey,
                providerName: providerKind.displayName,
                model: model.isEmpty ? providerKind.defaultModel : model,
                messages: messages,
                tools: tools,
                options: options,
                onStart: onStart,
                onText: onText
            )

        case .webAccountOnly:
            throw WalletBridgeError(
                status: 401,
                message: "Native wallet bridge is disabled.",
                code: "site_not_connected"
            )
        }

        return encodeObject(response)
    }

    static func encodeErrorJSON(status: Int, code: String?, message: String) -> String {
        var payload: [String: Any] = [
            "status": status,
            "message": message,
        ]
        if let code {
            payload["code"] = code
        }
        return encodeObject(["__walletError": payload])
    }

    private static func parseObject(_ json: String) -> [String: Any] {
        guard
            let data = json.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return [:]
        }
        return object
    }

    private static func encodeObject(_ object: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object),
            let json = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return json
    }

    private static func runDemoTurn(
        messages: [[String: Any]],
        tools: [[String: Any]],
        providerName: String,
        model: String,
        onStart: @Sendable (String, String) async -> Void,
        onText: @Sendable (String) async -> Void
    ) async throws -> [String: Any] {
        try Task.checkCancellation()
        await onStart(providerName, model)

        let lastUserIndex = messages.lastIndex(where: { ($0["role"] as? String) == "user" }) ?? -1
        let toolMessagesSinceUser = messages.enumerated().compactMap { index, message -> [String: Any]? in
            guard index > lastUserIndex, (message["role"] as? String) == "tool" else { return nil }
            return message
        }

        if toolMessagesSinceUser.isEmpty, !tools.isEmpty, let plannedCall = planDemoToolCall(messages: messages) {
            try await Task.sleep(for: .milliseconds(160))
            return [
                "message": [
                    "role": "assistant",
                    "content": "",
                    "toolCalls": [plannedCall],
                ],
                "finishReason": "toolCalls",
                "model": model,
            ]
        }

        let reply = formatDemoAnswer(
            userPrompt: extractLastUserText(from: messages),
            toolMessages: toolMessagesSinceUser
        )

        for chunk in chunked(reply, size: 12) {
            try Task.checkCancellation()
            await onText(chunk)
            try await Task.sleep(for: .milliseconds(18))
        }

        return [
            "message": [
                "role": "assistant",
                "content": reply,
            ],
            "finishReason": "stop",
            "model": model,
            "usage": [
                "inputTokens": 120,
                "outputTokens": max(16, reply.count / 4),
                "cachedInputTokens": 0,
            ],
        ]
    }

    private static func planDemoToolCall(messages: [[String: Any]]) -> [String: Any]? {
        let prompt = extractLastUserText(from: messages).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = prompt.lowercased()
        let callId = "call_\(UUID().uuidString.prefix(8))"

        if containsAny(lower, ["create", "add", "napravi", "dodaj", "new note", "remind"]) {
            let title = derivedTitle(from: prompt)
            return [
                "id": callId,
                "name": "create_note",
                "arguments": [
                    "title": title,
                    "body": "Created via AI Connect Swift bridge from prompt: \(prompt)",
                ],
            ]
        }

        if containsAny(lower, ["toggle", "complete", "mark done", "zavrsi", "cekiraj"]) {
            let title = cleanedKeyword(from: prompt, removing: ["toggle", "complete", "mark", "done", "note", "task", "the"])
            return [
                "id": callId,
                "name": "toggle_note",
                "arguments": title.isEmpty ? [:] : ["title": title],
            ]
        }

        if containsAny(lower, ["search", "find", "about", "nadji", "pretrazi"]) {
            let query = cleanedKeyword(from: prompt, removing: ["search", "find", "notes", "note", "about", "for", "my", "nadji", "pretrazi"])
            return [
                "id": callId,
                "name": "search_notes",
                "arguments": ["query": query.isEmpty ? "Swift" : query],
            ]
        }

        let status = containsAny(lower, ["pending", "open", "todo", "active"]) ? "pending"
            : containsAny(lower, ["completed", "finished"]) ? "completed" : "all"

        return [
            "id": callId,
            "name": "list_notes",
            "arguments": ["status": status],
        ]
    }

    private static func formatDemoAnswer(userPrompt: String, toolMessages: [[String: Any]]) -> String {
        guard let lastTool = toolMessages.last else {
            return "Connected with Swift Demo Wallet. Ask me to list, search, or create native iOS notes."
        }

        let rawContent = textContent(of: lastTool["content"])
        let stripped = stripEnvelopeTags(rawContent)
        guard
            let data = stripped.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return "Finished checking your local notes."
        }

        if let error = json["error"] as? String {
            return "Could not update notes: \(error)"
        }

        if let created = json["created"] as? [String: Any], let title = created["title"] as? String {
            return "Saved a new native note titled **\(title)**. Open the Notes sheet in the top bar to view or toggle it."
        }

        if let updated = json["updated"] as? [String: Any], let title = updated["title"] as? String {
            let done = (updated["isCompleted"] as? Bool) == true
            return "Updated **\(title)** to **\(done ? "completed" : "pending")**."
        }

        if let deletedTitle = json["deletedTitle"] as? String {
            return "Removed note **\(deletedTitle)**."
        }

        if let notes = json["notes"] as? [[String: Any]] {
            if notes.isEmpty {
                return "No matching notes found for \"\(userPrompt)\"."
            }
            let lines = notes.map { note -> String in
                let title = (note["title"] as? String) ?? "Untitled"
                let body = (note["body"] as? String) ?? ""
                let done = (note["isCompleted"] as? Bool) == true
                let mark = done ? "[x]" : "[ ]"
                return body.isEmpty ? "- \(mark) **\(title)**" : "- \(mark) **\(title)**: \(body)"
            }
            return "Here are your current iOS notes (\(notes.count)):\n\n" + lines.joined(separator: "\n")
        }

        return "Done checking your notes."
    }

    private static func runOpenAICompatibleSSE(
        endpoint: URL,
        apiKey: String,
        providerName: String,
        model: String,
        messages: [[String: Any]],
        tools: [[String: Any]],
        options: [String: Any],
        onStart: @Sendable (String, String) async -> Void,
        onText: @Sendable (String) async -> Void
    ) async throws -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "messages": convertMessagesToOpenAI(messages),
            "stream": true,
        ]
        if !tools.isEmpty {
            body["tools"] = convertToolsToOpenAI(tools)
        }
        if let maxTokens = options["maxTokens"] as? Int {
            body["max_tokens"] = maxTokens
        }
        if let temperature = options["temperature"] as? Double {
            body["temperature"] = temperature
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WalletBridgeError(status: 500, message: "Invalid HTTP response", code: nil)
        }

        guard (200..<300).contains(http.statusCode) else {
            var errorData = Data()
            for try await byte in bytes {
                errorData.append(byte)
                if errorData.count > 4096 { break }
            }
            let message = extractOpenAIErrorMessage(from: errorData) ?? "Provider error (\(http.statusCode))"
            throw WalletBridgeError(status: http.statusCode, message: message, code: nil)
        }

        var started = false
        var actualModel = model
        var fullText = ""
        var finishReason = "stop"
        var toolCallBuilders: [Int: (id: String, name: String, arguments: String)] = [:]

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }

            guard
                let data = payload.data(using: .utf8),
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }

            if let chunkModel = json["model"] as? String, !chunkModel.isEmpty {
                actualModel = chunkModel
            }

            if !started {
                started = true
                await onStart(providerName, actualModel)
            }

            guard
                let choices = json["choices"] as? [[String: Any]],
                let choice = choices.first
            else {
                continue
            }

            if let reason = choice["finish_reason"] as? String {
                finishReason = mapFinishReason(reason)
            }

            if let delta = choice["delta"] as? [String: Any] {
                if let textDelta = delta["content"] as? String, !textDelta.isEmpty {
                    fullText += textDelta
                    await onText(textDelta)
                }
                if let deltaTools = delta["tool_calls"] as? [[String: Any]] {
                    for deltaTool in deltaTools {
                        let index = (deltaTool["index"] as? Int) ?? 0
                        var current = toolCallBuilders[index] ?? (id: "", name: "", arguments: "")
                        if let id = deltaTool["id"] as? String, !id.isEmpty {
                            current.id = id
                        }
                        if let fn = deltaTool["function"] as? [String: Any] {
                            if let name = fn["name"] as? String { current.name += name }
                            if let args = fn["arguments"] as? String { current.arguments += args }
                        }
                        toolCallBuilders[index] = current
                    }
                }
            }
        }

        if !started {
            await onStart(providerName, actualModel)
        }

        let builtToolCalls: [[String: Any]] = toolCallBuilders.keys.sorted().compactMap { index in
            guard let item = toolCallBuilders[index], !item.name.isEmpty else { return nil }
            let argsObj: [String: Any]
            if let data = item.arguments.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                argsObj = parsed
            } else {
                argsObj = [:]
            }
            return [
                "id": item.id.isEmpty ? "call_\(index)" : item.id,
                "name": item.name,
                "arguments": argsObj,
            ]
        }

        var assistantMessage: [String: Any] = [
            "role": "assistant",
            "content": fullText,
        ]
        if !builtToolCalls.isEmpty {
            assistantMessage["toolCalls"] = builtToolCalls
            if finishReason == "stop" {
                finishReason = "toolCalls"
            }
        }

        return [
            "message": assistantMessage,
            "finishReason": finishReason,
            "model": actualModel,
        ]
    }

    private static func convertMessagesToOpenAI(_ messages: [[String: Any]]) -> [[String: Any]] {
        messages.map { message in
            let role = (message["role"] as? String) ?? "user"
            switch role {
            case "assistant":
                var out: [String: Any] = [
                    "role": "assistant",
                    "content": (message["content"] as? String) ?? "",
                ]
                if let calls = message["toolCalls"] as? [[String: Any]], !calls.isEmpty {
                    out["tool_calls"] = calls.map { call -> [String: Any] in
                        let args = call["arguments"] ?? [:]
                        let argsData = try? JSONSerialization.data(withJSONObject: args)
                        let argsString = argsData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                        return [
                            "id": (call["id"] as? String) ?? "",
                            "type": "function",
                            "function": [
                                "name": (call["name"] as? String) ?? "",
                                "arguments": argsString,
                            ],
                        ]
                    }
                }
                return out

            case "tool":
                return [
                    "role": "tool",
                    "tool_call_id": (message["toolCallId"] as? String) ?? "",
                    "content": textContent(of: message["content"]),
                ]

            default:
                return [
                    "role": role,
                    "content": textContent(of: message["content"]),
                ]
            }
        }
    }

    private static func convertToolsToOpenAI(_ tools: [[String: Any]]) -> [[String: Any]] {
        tools.map { tool in
            [
                "type": "function",
                "function": [
                    "name": (tool["name"] as? String) ?? "",
                    "description": (tool["description"] as? String) ?? "",
                    "parameters": tool["inputSchema"] ?? ["type": "object", "properties": [:]],
                ],
            ]
        }
    }

    private static func mapFinishReason(_ reason: String) -> String {
        switch reason {
        case "tool_calls":
            return "toolCalls"
        case "length":
            return "length"
        case "content_filter":
            return "contentFilter"
        default:
            return "stop"
        }
    }

    private static func extractOpenAIErrorMessage(from data: Data) -> String? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = json["error"] as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)
        }
        return error["message"] as? String
    }

    private static func extractLastUserText(from messages: [[String: Any]]) -> String {
        guard let lastUser = messages.last(where: { ($0["role"] as? String) == "user" }) else {
            return ""
        }
        return textContent(of: lastUser["content"])
    }

    private static func textContent(of raw: Any?) -> String {
        if let string = raw as? String {
            return string
        }
        if let parts = raw as? [[String: Any]] {
            return parts.compactMap { part -> String? in
                guard (part["type"] as? String) == "text" else { return nil }
                return part["text"] as? String
            }.joined(separator: "\n")
        }
        return ""
    }

    private static func stripEnvelopeTags(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let filtered = lines.filter { line in
            !(line.hasPrefix("<tool-result-") || line.hasPrefix("</tool-result-"))
        }
        return filtered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }

    private static func derivedTitle(from prompt: String) -> String {
        let cleaned = cleanedKeyword(
            from: prompt,
            removing: ["create", "add", "a", "new", "note", "task", "to", "for", "napravi", "dodaj", "belesku"]
        )
        let words = cleaned.split(separator: " ").prefix(6).map(String.init)
        let candidate = words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
        return candidate.isEmpty ? "New AI Note" : candidate.prefix(1).uppercased() + candidate.dropFirst()
    }

    private static func cleanedKeyword(from prompt: String, removing stopWords: [String]) -> String {
        let tokens = prompt.split(separator: " ").map(String.init)
        let kept = tokens.filter { token in
            let normalized = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return !stopWords.contains(normalized)
        }
        return kept.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func chunked(_ text: String, size: Int) -> [String] {
        guard !text.isEmpty, size > 0 else { return [] }
        var chunks: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            chunks.append(String(text[index..<next]))
            index = next
        }
        return chunks
    }
}
