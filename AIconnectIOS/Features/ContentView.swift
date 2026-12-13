//
//  ContentView.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import SwiftUI
import WebKit

struct ContentView: View {
    @Bindable var store: AppStore

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar

                if let banner = store.state.bannerMessage {
                    bannerView(banner)
                }

                webHostContent
            }
            .navigationTitle("AI Connect iOS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.send(.presentSheet(.notes))
                    } label: {
                        Label("Notes", systemImage: "checklist")
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        store.send(.reloadWebPage)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Reload WebView")

                    Button {
                        store.send(.presentSheet(.bridgeSettings))
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Bridge Settings")
                }
            }
            .sheet(
                item: Binding(
                    get: { store.state.activeSheet },
                    set: { store.send(.presentSheet($0)) }
                )
            ) { sheet in
                switch sheet {
                case .notes:
                    NotesSheetView(notes: store.state.notes) { intent in
                        store.send(intent)
                    }
                case .bridgeSettings:
                    BridgeSettingsView(state: store.state) { intent in
                        store.send(intent)
                    }
                }
            }
        }
        .task {
            store.send(.onAppear)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            Text(statusSummary)
                .font(.caption.weight(.medium))
                .lineLimit(1)

            Spacer()

            let openCount = store.state.notes.filter { !$0.isCompleted }.count
            Button {
                store.send(.presentSheet(.notes))
            } label: {
                Text("\(openCount) open")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    @ViewBuilder
    private var webHostContent: some View {
        if let error = store.state.serverError {
            ContentUnavailableView(
                "Local Web Server Unavailable",
                systemImage: "exclamationmark.triangle",
                description: Text(error)
            )
        } else if store.state.serverURL == nil {
            ProgressView("Starting local AI Connect server…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            WebView(store.webPage)
                .webViewBackForwardNavigationGestures(.disabled)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func bannerView(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
            Button {
                store.send(.dismissBanner)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.tint.opacity(0.12))
    }

    private var statusColor: Color {
        switch store.state.sdkConnection.status {
        case "connected":
            return .green
        case "connecting", "checking", "signingIn":
            return .orange
        case "error":
            return .red
        default:
            return .secondary
        }
    }

    private var statusSummary: String {
        let sdk = store.state.sdkConnection
        if sdk.status == "connected", let provider = sdk.providerName {
            if let model = sdk.model, !model.isEmpty {
                return "\(provider) · \(model)"
            }
            return provider
        }
        return "\(store.state.walletConfig.mode.title) · \(sdk.status)"
    }
}

#Preview {
    ContentView(store: AppStore())
}
