//
//  main.tsx
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import { StrictMode, useEffect, useRef } from 'react';
import { createRoot } from 'react-dom/client';
import { AiConnect } from '@tensorpass/aiconnect';
import type { ConnectionState, ToolDefinition, ToolSource } from '@tensorpass/aiconnect';
import { AiChatInline, AiConnectProvider } from '@tensorpass/aiconnect-react';
import type { AiModuleHandle } from '@tensorpass/aiconnect-react';
import '@tensorpass/aiconnect-react/styles.css';
import './styles.css';

interface WebKitMessageHandler {
  postMessage: (message: unknown) => Promise<unknown>;
}

interface HostConfig {
  siteKey?: string;
}

declare global {
  interface Window {
    webkit?: {
      messageHandlers?: {
        nativeTools?: WebKitMessageHandler;
        sdkEvents?: WebKitMessageHandler;
      };
    };
    __aiconnectHostConfig?: HostConfig;
    __aiconnectHost?: {
      ask: (question: string) => void;
      connect: () => Promise<void>;
      disconnect: () => Promise<void>;
    };
  }
}

const SYSTEM_PROMPT = [
  'You are an iOS assistant integrated inside a native SwiftUI app.',
  'Use the native note and task tools to inspect, search, create, update, or toggle the user\'s local notes.',
  'Always read the user\'s notes before answering questions about what is saved.',
  'Respond concisely and clearly in the user\'s language.',
].join(' ');

const SUGGESTIONS = [
  'Show all my notes and open tasks',
  'Create a note to prepare the TensorPass PR',
  'Which tasks are still pending?',
];

const TOOL_LABELS: Record<string, string> = {
  list_notes: 'Reading iOS notes',
  search_notes: 'Searching iOS notes',
  create_note: 'Saving note in Swift',
  toggle_note: 'Updating note status',
  delete_note: 'Deleting note',
};

function postSdkEvent(payload: Record<string, unknown>): void {
  const handler = window.webkit?.messageHandlers?.sdkEvents;
  if (!handler) {
    return;
  }
  void handler.postMessage(payload).catch(() => undefined);
}

window.addEventListener('error', (event) => {
  postSdkEvent({
    type: 'jsError',
    message: `${event.message} (${event.filename}:${event.lineno})`,
  });
});

window.addEventListener('unhandledrejection', (event) => {
  postSdkEvent({
    type: 'jsError',
    message: `Unhandled rejection: ${String(event.reason)}`,
  });
});

function serializeState(state: ConnectionState, client: AiConnect): Record<string, unknown> {
  const base: Record<string, unknown> = {
    type: 'connectionChanged',
    status: state.status,
    walletHost: client.walletHost ?? null,
    routeKind: client.walletRoute.kind,
  };
  if (state.status === 'connected') {
    base.providerName = state.providerName;
    base.model = state.model ?? null;
    base.account = state.account ?? null;
  } else if (state.status === 'error') {
    base.message = state.message;
    base.code = state.code ?? null;
  } else if (state.status === 'noWallet' && state.signInFailure) {
    base.message = state.signInFailure.message;
  }
  return base;
}

const swiftToolSource: ToolSource = {
  async listTools(): Promise<ToolDefinition[]> {
    const handler = window.webkit?.messageHandlers?.nativeTools;
    if (!handler) {
      return [];
    }
    const response = await handler.postMessage({ type: 'listTools' });
    if (typeof response === 'string') {
      return JSON.parse(response) as ToolDefinition[];
    }
    if (Array.isArray(response)) {
      return response as ToolDefinition[];
    }
    return [];
  },

  async callTool(name: string, args: Record<string, unknown>): Promise<string> {
    const handler = window.webkit?.messageHandlers?.nativeTools;
    if (!handler) {
      return JSON.stringify({ error: 'Native Swift bridge is unavailable.' });
    }
    const response = await handler.postMessage({
      type: 'callTool',
      name,
      arguments: JSON.stringify(args ?? {}),
    });
    return typeof response === 'string' ? response : JSON.stringify(response);
  },
};

const hostSiteKey = window.__aiconnectHostConfig?.siteKey?.trim();
const client = new AiConnect({
  signInCallback: '/callback.html',
  ...(hostSiteKey ? { siteKey: hostSiteKey } : {}),
});

postSdkEvent(serializeState(client.state, client));
client.subscribe((next) => {
  postSdkEvent(serializeState(next, client));
});

function App() {
  const chatRef = useRef<AiModuleHandle>(null);

  useEffect(() => {
    window.__aiconnectHost = {
      ask: (question: string) => chatRef.current?.ask(question),
      connect: () => client.connect(),
      disconnect: () => client.disconnect(),
    };
    return () => {
      delete window.__aiconnectHost;
    };
  }, []);

  return (
    <main className="ios-chat-shell">
      <AiConnectProvider client={client}>
        <AiChatInline
          ref={chatRef}
          className="ios-chat-inline"
          system={SYSTEM_PROMPT}
          tools={swiftToolSource}
          title="Notes Assistant"
          intro="Ask your AI to read, search, or create native iOS notes."
          placeholder="Ask about your notes or create a task..."
          suggestions={SUGGESTIONS}
          toolLabels={TOOL_LABELS}
          credit
        />
      </AiConnectProvider>
    </main>
  );
}

const rootEl = document.getElementById('root');
if (rootEl) {
  createRoot(rootEl).render(
    <StrictMode>
      <App />
    </StrictMode>,
  );
}
