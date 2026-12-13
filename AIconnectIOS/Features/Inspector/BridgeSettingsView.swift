//
//  BridgeSettingsView.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import SwiftUI

struct BridgeSettingsView: View {
    let state: AppState
    let send: (AppIntent) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var apiKeyInput = ""
    @State private var modelInput = ""
    @State private var siteKeyInput = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(
                        "Connection Mode",
                        selection: Binding(
                            get: { state.walletConfig.mode },
                            set: { send(.selectBridgeMode($0)) }
                        )
                    ) {
                        ForEach(WalletBridgeMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("AI Wallet Bridge Mode")
                } footer: {
                    Text(state.walletConfig.mode.subtitle)
                }

                if state.walletConfig.mode == .nativeKeychainWallet {
                    keychainSection
                }

                if state.walletConfig.mode == .webAccountOnly {
                    webAccountSection
                }

                sdkStatusSection
                bridgeLogSection
            }
            .navigationTitle("Bridge & Wallet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                modelInput = state.walletConfig.model
                siteKeyInput = state.walletConfig.siteKey
            }
            .onChange(of: state.walletConfig.model) { _, updated in
                if modelInput != updated {
                    modelInput = updated
                }
            }
        }
    }

    private var keychainSection: some View {
        Section {
            Picker(
                "Provider",
                selection: Binding(
                    get: { state.walletConfig.providerKind },
                    set: { send(.selectProviderKind($0)) }
                )
            ) {
                ForEach(KeychainProviderKind.allCases, id: \.self) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            TextField("Model ID", text: $modelInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit {
                    send(.updateModel(modelInput))
                }

            Button("Apply Model") {
                send(.updateModel(modelInput))
            }
            .disabled(modelInput == state.walletConfig.model)

            SecureField(
                state.walletConfig.hasStoredAPIKey ? "Key stored in Keychain (enter to replace)" : "Paste API key",
                text: $apiKeyInput
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            HStack {
                Button("Save to Keychain") {
                    send(.saveAPIKey(apiKeyInput))
                    apiKeyInput = ""
                }
                .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if state.walletConfig.hasStoredAPIKey {
                    Spacer()
                    Button("Remove Key", role: .destructive) {
                        send(.deleteAPIKey)
                    }
                }
            }
        } header: {
            Text("Keychain Provider")
        } footer: {
            Text("The API key never enters the WebView. Swift signs requests via URLSession and streams tokens back through window.aiwallet.")
        }
    }

    private var webAccountSection: some View {
        Section {
            TextField("Optional TensorPass Site Key (tpk_...)", text: $siteKeyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button("Apply Site Key & Reload") {
                send(.updateSiteKey(siteKeyInput))
                send(.reloadWebPage)
            }
        } header: {
            Text("Web Account OAuth")
        } footer: {
            Text("In Web Accounts mode, no window.aiwallet is injected. OpenRouter OAuth runs via same-tab redirect to /callback.html.")
        }
    }

    private var sdkStatusSection: some View {
        Section("Live SDK Telemetry") {
            LabeledContent("Status", value: state.sdkConnection.status)
            if let provider = state.sdkConnection.providerName {
                LabeledContent("Provider", value: provider)
            }
            if let model = state.sdkConnection.model, !model.isEmpty {
                LabeledContent("Model", value: model)
            }
            if let host = state.sdkConnection.walletHost {
                LabeledContent("Wallet Host", value: host)
            }
            if let route = state.sdkConnection.routeKind {
                LabeledContent("Wallet Route", value: route)
            }
            if let serverURL = state.serverURL {
                LabeledContent("Local Origin", value: serverURL.absoluteString)
            }
            if state.walletConfig.mode.injectsNativeWallet && state.isNativeWalletConnected {
                Button("Disconnect Native Wallet", role: .destructive) {
                    send(.disconnectNativeWallet)
                }
            }
        }
    }

    private var bridgeLogSection: some View {
        Section {
            if state.bridgeLogs.isEmpty {
                Text("No bridge activity yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.bridgeLogs) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.direction.rawValue)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.tint.opacity(0.14), in: Capsule())
                            Text(entry.title)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if !entry.detail.isEmpty {
                            Text(entry.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("Bridge Event Log")
                Spacer()
                if !state.bridgeLogs.isEmpty {
                    Button("Clear") {
                        send(.clearBridgeLogs)
                    }
                    .font(.caption)
                }
            }
        }
    }
}
