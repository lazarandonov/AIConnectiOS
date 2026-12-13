# AIconnectIOS

A native iOS 26 demo application showcasing how to integrate `@tensorpass/aiconnect` inside a SwiftUI app using a clean, zero-dependency **MVI (Model-View-Intent)** architecture and native Swift ↔ JavaScript bridging.

## Features

- **Zero-Setup Run (`Cmd+R`):** Embeds the `@tensorpass/aiconnect` web bundle and runs a lightweight local loopback server (`NWListener` on `127.0.0.1`) so the project runs out-of-the-box in Xcode without starting an external Node server.
- **MVI Architecture (No External Dependencies):** Built with pure Swift using `@Observable`, immutable `State`, `Intent`, synchronous pure `Reducer` functions, and asynchronous `Effect` execution.
- **iOS 26 `WebView` & `WebPage` Bridge:** Handles navigation interception, dialogs, and bidirectional Swift ↔ JS messaging (`WKScriptMessageHandlerWithReply` & `callJavaScript`).
- **Native Swift Tools (`ToolSource`):** Exposes local Swift capabilities allowing the AI chat to read, search, and create notes inside the app in real time.
- **Dual Wallet / Auth Mode:** Supports switching between standard Web Accounts and an injected native `window.aiwallet` bridge (backed by Keychain + SSE streaming / offline demo mode).
- **Unit Tested:** Core reducer logic and state transitions are covered with unit tests (`AIconnectIOSTests`).

## Architecture Overview

- `State`: Single `Equatable` struct representing server status, connection/wallet state, local notes, tool call logs, and active UI sheets/alerts.
- `Intent` & `Action`: Explicit user and system events driving predictable state changes.
- `Reducer`: Pure, synchronous state transitions (`reduce(state:inout:action:) -> [Effect]`) isolated from side effects for easy unit testing.
- `Store`: `@Observable @MainActor` coordinator managing state updates and async effects across `LocalWebServer`, `WebHostController`, `NativeToolsService`, and `WalletBridgeService`.

## Getting Started

1. Clone the repository:
   ```bash
   git clone [https://github.com/](https://github.com/)<your-username>/AIconnectIOS.git
