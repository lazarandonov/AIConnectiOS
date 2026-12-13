//
//  LocalWebServer.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation
import Network
import os

private nonisolated let serverLog = Logger(subsystem: "rs.AIconnectIOS", category: "LocalWebServer")

nonisolated final class LocalWebServer: @unchecked Sendable {
    private static let preferredPort: UInt16 = 48765

    private let queue = DispatchQueue(label: "rs.AIconnectIOS.localWebServer", qos: .userInitiated)
    private var listener: NWListener?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]

    func start() async throws -> URL {
        if let preferred = NWEndpoint.Port(rawValue: Self.preferredPort) {
            do {
                return try await bind(port: preferred)
            } catch {
                serverLog.debug("Preferred port \(Self.preferredPort) unavailable, falling back to ephemeral port.")
            }
        }
        return try await bind(port: .any)
    }

    private func bind(port: NWEndpoint.Port) async throws -> URL {
        stop()

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)

        let listener = try NWListener(using: parameters)
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            let pending = OSAllocatedUnfairLock<CheckedContinuation<URL, Error>?>(initialState: continuation)
            let takeContinuation: @Sendable () -> CheckedContinuation<URL, Error>? = {
                pending.withLock { box in
                    defer { box = nil }
                    return box
                }
            }

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let boundPort = listener.port?.rawValue, let cont = takeContinuation() else { return }
                    cont.resume(returning: URL(string: "http://127.0.0.1:\(boundPort)/")!)

                case .failed(let error):
                    self?.stop()
                    takeContinuation()?.resume(throwing: error)

                case .cancelled:
                    takeContinuation()?.resume(throwing: CancellationError())

                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }

            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in activeConnections.values {
            connection.cancel()
        }
        activeConnections.removeAll()
    }

    private func handle(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        activeConnections[key] = connection

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveRequest(on: connection, buffer: Data())
            case .failed, .cancelled:
                self?.activeConnections.removeValue(forKey: key)
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                _ = error
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            if let headerEnd = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated.subdata(in: 0..<headerEnd.lowerBound)
                let response = self.buildResponse(for: headerData)
                connection.send(
                    content: response,
                    contentContext: .finalMessage,
                    isComplete: true,
                    completion: .contentProcessed { [weak self] sendError in
                        if let sendError {
                            serverLog.error("Send error: \(sendError.localizedDescription, privacy: .public)")
                            connection.cancel()
                            return
                        }
                        self?.waitForClientClose(on: connection)
                    }
                )
                return
            }

            if isComplete || accumulated.count > 65_536 {
                connection.cancel()
                return
            }

            self.receiveRequest(on: connection, buffer: accumulated)
        }
    }

    private func waitForClientClose(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in
            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.waitForClientClose(on: connection)
            }
        }
    }

    private func buildResponse(for headerData: Data) -> Data {
        guard
            let headerText = String(data: headerData, encoding: .utf8),
            let requestLine = headerText.components(separatedBy: "\r\n").first
        else {
            return httpResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }

        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return httpResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }

        let method = String(parts[0]).uppercased()
        guard method == "GET" || method == "HEAD" else {
            return httpResponse(
                status: "405 Method Not Allowed",
                contentType: "text/plain",
                body: Data("Method Not Allowed".utf8)
            )
        }

        let rawTarget = String(parts[1])
        let pathOnly = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        let cleanPath = pathOnly == "/" ? "index.html" : String(pathOnly.drop(while: { $0 == "/" }))

        guard let asset = loadBundledAsset(named: cleanPath) else {
            serverLog.error("404 for path: \(cleanPath, privacy: .public)")
            return httpResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
        }

        serverLog.info("200 \(method, privacy: .public) /\(cleanPath, privacy: .public) (\(asset.data.count) bytes)")
        let body = method == "HEAD" ? Data() : asset.data
        return httpResponse(status: "200 OK", contentType: asset.contentType, body: body)
    }

    private func loadBundledAsset(named filename: String) -> (data: Data, contentType: String)? {
        let nsName = filename as NSString
        let ext = nsName.pathExtension
        let base = nsName.deletingPathExtension
        guard !base.isEmpty, !ext.isEmpty else { return nil }

        let url = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Web")
            ?? Bundle.main.url(forResource: base, withExtension: ext)

        guard let url, let data = try? Data(contentsOf: url) else {
            return nil
        }

        return (data, mimeType(for: ext))
    }

    private func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html":
            return "text/html; charset=utf-8"
        case "js":
            return "application/javascript; charset=utf-8"
        case "css":
            return "text/css; charset=utf-8"
        case "json":
            return "application/json; charset=utf-8"
        case "svg":
            return "image/svg+xml"
        default:
            return "application/octet-stream"
        }
    }

    private func httpResponse(status: String, contentType: String, body: Data) -> Data {
        let headers = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")

        var packet = Data(headers.utf8)
        packet.append(body)
        return packet
    }
}
