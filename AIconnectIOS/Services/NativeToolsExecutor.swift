//
//  NativeToolsExecutor.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation

nonisolated struct ToolExecutionOutcome: Equatable, Sendable {
    let updatedNotes: [NoteItem]
    let jsonResult: String
    let didMutate: Bool
}

nonisolated enum NativeToolsExecutor {
    static var toolDefinitionsJSON: String {
        let definitions: [[String: Any]] = [
            [
                "name": "list_notes",
                "description": "List all saved local iOS notes and tasks, with optional status filter.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "status": [
                            "type": "string",
                            "enum": ["all", "pending", "completed"],
                            "description": "Filter notes by completion status.",
                        ],
                    ],
                ],
            ],
            [
                "name": "search_notes",
                "description": "Search local iOS notes by keyword in title or body.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": [
                            "type": "string",
                            "description": "Search phrase to match against note titles and bodies.",
                        ],
                    ],
                    "required": ["query"],
                ],
            ],
            [
                "name": "create_note",
                "description": "Create a new note or task stored natively in the iOS app.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "title": [
                            "type": "string",
                            "description": "Short title for the note or task.",
                        ],
                        "body": [
                            "type": "string",
                            "description": "Detailed text or checklist description.",
                        ],
                    ],
                    "required": ["title"],
                ],
            ],
            [
                "name": "toggle_note",
                "description": "Toggle the completion status of an existing note by id or matching title.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": [
                            "type": "string",
                            "description": "UUID of the note to toggle.",
                        ],
                        "title": [
                            "type": "string",
                            "description": "Partial or full title when id is not known.",
                        ],
                    ],
                ],
            ],
            [
                "name": "delete_note",
                "description": "Delete a note by id or matching title.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": [
                            "type": "string",
                            "description": "UUID of the note to delete.",
                        ],
                        "title": [
                            "type": "string",
                            "description": "Partial or full title when id is not known.",
                        ],
                    ],
                ],
            ],
        ]

        guard
            let data = try? JSONSerialization.data(withJSONObject: definitions),
            let json = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }
        return json
    }

    static func execute(
        name: String,
        argumentsJSON: String,
        notes: [NoteItem],
        now: Date = Date()
    ) -> ToolExecutionOutcome {
        let args = parseObject(argumentsJSON)

        switch name {
        case "list_notes":
            let status = (args["status"] as? String)?.lowercased() ?? "all"
            let filtered = notes.filter { note in
                switch status {
                case "pending":
                    return !note.isCompleted
                case "completed":
                    return note.isCompleted
                default:
                    return true
                }
            }
            return ToolExecutionOutcome(
                updatedNotes: notes,
                jsonResult: encodeJSON(["notes": filtered.map(dictionary(from:)), "count": filtered.count]),
                didMutate: false
            )

        case "search_notes":
            let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let matches = query.isEmpty ? notes : notes.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.body.localizedCaseInsensitiveContains(query)
            }
            return ToolExecutionOutcome(
                updatedNotes: notes,
                jsonResult: encodeJSON(["query": query, "notes": matches.map(dictionary(from:)), "count": matches.count]),
                didMutate: false
            )

        case "create_note":
            let title = ((args["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                return ToolExecutionOutcome(
                    updatedNotes: notes,
                    jsonResult: encodeJSON(["error": "Note title cannot be empty."]),
                    didMutate: false
                )
            }
            let body = ((args["body"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let created = NoteItem(title: title, body: body, isCompleted: false, updatedAt: now)
            var updated = notes
            updated.insert(created, at: 0)
            return ToolExecutionOutcome(
                updatedNotes: updated,
                jsonResult: encodeJSON(["created": dictionary(from: created)]),
                didMutate: true
            )

        case "toggle_note":
            guard let index = matchingIndex(in: notes, args: args) else {
                return ToolExecutionOutcome(
                    updatedNotes: notes,
                    jsonResult: encodeJSON(["error": "No matching note found."]),
                    didMutate: false
                )
            }
            var updated = notes
            updated[index].isCompleted.toggle()
            updated[index].updatedAt = now
            return ToolExecutionOutcome(
                updatedNotes: updated,
                jsonResult: encodeJSON(["updated": dictionary(from: updated[index])]),
                didMutate: true
            )

        case "delete_note":
            guard let index = matchingIndex(in: notes, args: args) else {
                return ToolExecutionOutcome(
                    updatedNotes: notes,
                    jsonResult: encodeJSON(["error": "No matching note found."]),
                    didMutate: false
                )
            }
            var updated = notes
            let removed = updated.remove(at: index)
            return ToolExecutionOutcome(
                updatedNotes: updated,
                jsonResult: encodeJSON(["deletedId": removed.id.uuidString, "deletedTitle": removed.title]),
                didMutate: true
            )

        default:
            return ToolExecutionOutcome(
                updatedNotes: notes,
                jsonResult: encodeJSON(["error": "Unknown tool: \(name)"]),
                didMutate: false
            )
        }
    }

    private static func matchingIndex(in notes: [NoteItem], args: [String: Any]) -> Int? {
        if let idString = args["id"] as? String, let uuid = UUID(uuidString: idString) {
            return notes.firstIndex(where: { $0.id == uuid })
        }
        if let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return notes.firstIndex(where: { $0.title.localizedCaseInsensitiveContains(title) })
        }
        return nil
    }

    private static func dictionary(from note: NoteItem) -> [String: Any] {
        [
            "id": note.id.uuidString,
            "title": note.title,
            "body": note.body,
            "isCompleted": note.isCompleted,
            "updatedAt": ISO8601DateFormatter().string(from: note.updatedAt),
        ]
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

    private static func encodeJSON(_ object: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object),
            let string = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return string
    }
}
