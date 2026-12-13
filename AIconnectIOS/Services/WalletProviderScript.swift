//
//  WalletProviderScript.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation
import WebKit

enum WalletProviderScript {
    static func userScripts(for config: WalletBridgeConfig) -> [WKUserScript] {
        var scripts: [WKUserScript] = []

        let hostConfigSource = hostConfigScript(siteKey: config.siteKey)
        scripts.append(WKUserScript(source: hostConfigSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        if config.mode.injectsNativeWallet {
            scripts.append(WKUserScript(source: walletBridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }

        return scripts
    }

    private static func hostConfigScript(siteKey: String) -> String {
        let data = (try? JSONEncoder().encode(["siteKey": siteKey])) ?? Data("{}".utf8)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return "window.__aiconnectHostConfig = \(json);"
    }

    private static let walletBridgeSource = """
    (() => {
      if (window.aiwallet && window.aiwallet.isAIWallet) {
        return;
      }

      const listeners = new Set();
      const pendingChats = new Map();
      let sequence = 0;

      function makeWalletError(payload) {
        const err = new Error(payload.message || 'Wallet request failed');
        if (typeof payload.status === 'number') err.status = payload.status;
        if (typeof payload.code === 'string') err.code = payload.code;
        if (typeof payload.reason === 'string') err.reason = payload.reason;
        return err;
      }

      function parseReply(raw) {
        const parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
        if (parsed && typeof parsed === 'object' && parsed.__walletError) {
          throw makeWalletError(parsed.__walletError);
        }
        return parsed;
      }

      window.__aiwalletStreamEvent = (requestId, eventJSON) => {
        const onEvent = pendingChats.get(requestId);
        if (!onEvent) return;
        try {
          onEvent(JSON.parse(eventJSON));
        } catch {
          // Ignore malformed event chunks
        }
      };

      window.__aiwalletDispatchLink = (linkJSON) => {
        try {
          const link = JSON.parse(linkJSON);
          for (const listener of listeners) {
            listener(link);
          }
        } catch {
          // Ignore malformed link updates
        }
      };

      const wallet = {
        isAIWallet: true,
        host: 'app',

        onLink(listener) {
          listeners.add(listener);
          return () => listeners.delete(listener);
        },

        async request(method, params, onEvent, signal) {
          const handler = window.webkit?.messageHandlers?.walletBridge;
          if (!handler) {
            throw makeWalletError({ status: 500, message: 'Swift wallet bridge unavailable', code: 'wallet_error' });
          }

          if (method !== 'chat') {
            const raw = await handler.postMessage({
              method,
              paramsJson: JSON.stringify(params ?? {}),
            });
            return parseReply(raw);
          }

          if (signal?.aborted) {
            throw signal.reason ?? makeWalletError({ status: 499, message: 'Stopped', code: 'answer_stopped' });
          }

          const requestId = `chat_${Date.now()}_${++sequence}`;
          if (typeof onEvent === 'function') {
            pendingChats.set(requestId, onEvent);
          }

          const onAbort = () => {
            pendingChats.delete(requestId);
            void handler.postMessage({ method: 'cancelChat', requestId }).catch(() => undefined);
          };
          signal?.addEventListener('abort', onAbort, { once: true });

          try {
            const raw = await handler.postMessage({
              method: 'chat',
              requestId,
              paramsJson: JSON.stringify(params ?? {}),
            });
            return parseReply(raw);
          } finally {
            signal?.removeEventListener('abort', onAbort);
            pendingChats.delete(requestId);
          }
        },
      };

      Object.defineProperty(window, 'aiwallet', {
        value: wallet,
        configurable: true,
        enumerable: true,
      });

      const announce = () => {
        window.dispatchEvent(new CustomEvent('aiwallet:announce', { detail: wallet }));
      };
      window.addEventListener('aiwallet:request', announce);
      announce();
    })();
    """
}
