//
//  AppReducerTests.swift
//  AIconnectIOSTests
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation
import Testing
@testable import AIconnectIOS

@MainActor
struct AppReducerTests {
    @Test func onAppearStartsPersistenceAndServerOnce() {
        var state = AppState()

        let firstEffects = AppReducer.reduce(&state, action: .intent(.onAppear))
        #expect(firstEffects == [.loadPersistence, .startLocalServer])

        let url = URL(string: "http://127.0.0.1:51000/")!
        let serverEffects = AppReducer.reduce(&state, action: .serverStarted(url))
        #expect(state.serverURL == url)
        #expect(serverEffects == [.loadWebPage(url)])
        #expect(state.bridgeLogs.count == 1)

        let secondAppearEffects = AppReducer.reduce(&state, action: .intent(.onAppear))
        #expect(secondAppearEffects.isEmpty)
    }

    @Test func noteLifecycleIntentsUpdateStateAndEmitPersist() {
        var state = AppState()

        let addEffects = AppReducer.reduce(&state, action: .intent(.addNote(title: "  Write Tests  ", body: "  Verify MVI  ")))
        #expect(state.notes.count == 1)
        #expect(state.notes[0].title == "Write Tests")
        #expect(state.notes[0].body == "Verify MVI")
        #expect(state.notes[0].isCompleted == false)
        #expect(addEffects == [.persistNotes(state.notes)])

        let noteID = state.notes[0].id
        let toggleEffects = AppReducer.reduce(&state, action: .intent(.toggleNote(noteID)))
        #expect(state.notes[0].isCompleted == true)
        #expect(toggleEffects == [.persistNotes(state.notes)])

        let deleteEffects = AppReducer.reduce(&state, action: .intent(.deleteNotes(offsets: [0])))
        #expect(state.notes.isEmpty)
        #expect(deleteEffects == [.persistNotes([])])
    }

    @Test func switchingBridgeModeUpdatesConnectionAndReloads() {
        var state = AppState()
        state.walletConfig.hasStoredAPIKey = false

        let keychainEffects = AppReducer.reduce(&state, action: .intent(.selectBridgeMode(.nativeKeychainWallet)))
        #expect(state.walletConfig.mode == .nativeKeychainWallet)
        #expect(state.isNativeWalletConnected == false)
        #expect(keychainEffects == [.persistConfig(state.walletConfig), .reloadWebPage])

        let savedEffects = AppReducer.reduce(&state, action: .apiKeySaved(true))
        #expect(state.walletConfig.hasStoredAPIKey == true)
        #expect(state.isNativeWalletConnected == true)
        #expect(savedEffects == [.reloadWebPage])

        let webEffects = AppReducer.reduce(&state, action: .intent(.selectBridgeMode(.webAccountOnly)))
        #expect(state.walletConfig.mode == .webAccountOnly)
        #expect(state.isNativeWalletConnected == false)
        #expect(webEffects == [.persistConfig(state.walletConfig), .reloadWebPage])
    }

    @Test func emptyAPIKeyShowsBannerWithoutKeychainEffect() {
        var state = AppState()
        let effects = AppReducer.reduce(&state, action: .intent(.saveAPIKey("   ")))
        #expect(effects.isEmpty)
        #expect(state.bannerMessage != nil)
    }

    @Test func bridgeLogsAreCappedAtMaxEntries() {
        var state = AppState()
        for idx in 0..<(AppReducer.maxLogEntries + 15) {
            _ = AppReducer.reduce(
                &state,
                action: .logRecorded(BridgeLogEntry(direction: .system, title: "Event \(idx)", detail: ""))
            )
        }
        #expect(state.bridgeLogs.count == AppReducer.maxLogEntries)
        #expect(state.bridgeLogs.first?.title == "Event \(AppReducer.maxLogEntries + 14)")
    }
}

@MainActor
struct NativeToolsExecutorTests {
    private func sampleNotes() -> [NoteItem] {
        [
            NoteItem(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, title: "SwiftUI WebView", body: "Use iOS 26 WebPage", isCompleted: false),
            NoteItem(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, title: "PR Check", body: "Run npm test", isCompleted: true),
        ]
    }

    @Test func listAndSearchNotesFilterCorrectly() throws {
        let notes = sampleNotes()

        let pendingOutcome = NativeToolsExecutor.execute(
            name: "list_notes",
            argumentsJSON: #"{"status":"pending"}"#,
            notes: notes
        )
        #expect(pendingOutcome.didMutate == false)
        let pendingData = try #require(pendingOutcome.jsonResult.data(using: .utf8))
        let pendingJSON = try #require(try JSONSerialization.jsonObject(with: pendingData) as? [String: Any])
        #expect(pendingJSON["count"] as? Int == 1)

        let searchOutcome = NativeToolsExecutor.execute(
            name: "search_notes",
            argumentsJSON: #"{"query":"WebPage"}"#,
            notes: notes
        )
        let searchData = try #require(searchOutcome.jsonResult.data(using: .utf8))
        let searchJSON = try #require(try JSONSerialization.jsonObject(with: searchData) as? [String: Any])
        #expect(searchJSON["count"] as? Int == 1)
    }

    @Test func createToggleAndDeleteMutateNotes() {
        let notes = sampleNotes()

        let created = NativeToolsExecutor.execute(
            name: "create_note",
            argumentsJSON: #"{"title":"Ship Repo","body":"Push to GitHub"}"#,
            notes: notes
        )
        #expect(created.didMutate == true)
        #expect(created.updatedNotes.count == 3)
        #expect(created.updatedNotes.first?.title == "Ship Repo")

        let toggled = NativeToolsExecutor.execute(
            name: "toggle_note",
            argumentsJSON: #"{"title":"Ship"}"#,
            notes: created.updatedNotes
        )
        #expect(toggled.didMutate == true)
        #expect(toggled.updatedNotes.first?.isCompleted == true)

        let deleted = NativeToolsExecutor.execute(
            name: "delete_note",
            argumentsJSON: #"{"id":"22222222-2222-2222-2222-222222222222"}"#,
            notes: toggled.updatedNotes
        )
        #expect(deleted.didMutate == true)
        #expect(deleted.updatedNotes.count == 2)
    }

    @Test func demoWalletEmitsToolCallThenFormatsStrippedToolResult() async throws {
        let initialParams = """
        {
          "messages": [{"role": "user", "content": "Show my pending notes"}],
          "tools": [{"name": "list_notes", "description": "List notes", "inputSchema": {"type": "object"}}]
        }
        """

        let firstJSON = try await WalletLLMClient.runChat(
            mode: .nativeDemoWallet,
            providerKind: .openRouter,
            model: "demo",
            apiKey: nil,
            paramsJSON: initialParams,
            onEventJSON: { _ in }
        )
        let firstObj = try #require(
            JSONSerialization.jsonObject(with: Data(firstJSON.utf8)) as? [String: Any]
        )
        #expect(firstObj["finishReason"] as? String == "toolCalls")

        let secondParams = """
        {
          "messages": [
            {"role": "user", "content": "Show my pending notes"},
            {"role": "assistant", "content": "", "toolCalls": [{"id": "c1", "name": "list_notes", "arguments": {"status": "pending"}}]},
            {"role": "tool", "toolCallId": "c1", "name": "list_notes", "content": "<tool-result-abc123>\\n{\\"notes\\":[{\\"title\\":\\"Ship Repo\\",\\"body\\":\\"Push\\",\\"isCompleted\\":false}],\\"count\\":1}\\n</tool-result-abc123>"}
          ],
          "tools": [{"name": "list_notes", "description": "List notes", "inputSchema": {"type": "object"}}]
        }
        """

        actor Collector {
            var streamed = ""
            func append(_ chunk: String) { streamed += chunk }
        }
        let collector = Collector()

        let finalJSON = try await WalletLLMClient.runChat(
            mode: .nativeDemoWallet,
            providerKind: .openRouter,
            model: "demo",
            apiKey: nil,
            paramsJSON: secondParams,
            onEventJSON: { eventJSON in
                guard
                    let data = eventJSON.data(using: .utf8),
                    let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    (obj["kind"] as? String) == "text",
                    let delta = obj["delta"] as? String
                else { return }
                await collector.append(delta)
            }
        )
        let finalObj = try #require(
            JSONSerialization.jsonObject(with: Data(finalJSON.utf8)) as? [String: Any]
        )
        #expect(finalObj["finishReason"] as? String == "stop")
        let streamedText = await collector.streamed
        #expect(streamedText.contains("Ship Repo"))
        #expect(!streamedText.contains("list_notes"))
        #expect(!streamedText.contains("tool-result-"))
    }
}
