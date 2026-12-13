//
//  NotesSheetView.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import SwiftUI

struct NotesSheetView: View {
    let notes: [NoteItem]
    let send: (AppIntent) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var newBody = ""
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            List {
                if isAdding {
                    Section("New Note") {
                        TextField("Title", text: $newTitle)
                        TextField("Details (optional)", text: $newBody, axis: .vertical)
                            .lineLimit(2...4)
                        HStack {
                            Button("Cancel", role: .cancel) {
                                newTitle = ""
                                newBody = ""
                                isAdding = false
                            }
                            Spacer()
                            Button("Save") {
                                send(.addNote(title: newTitle, body: newBody))
                                newTitle = ""
                                newBody = ""
                                isAdding = false
                            }
                            .fontWeight(.semibold)
                            .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }

                Section {
                    if notes.isEmpty {
                        ContentUnavailableView(
                            "No Notes Yet",
                            systemImage: "note.text",
                            description: Text("Add a note manually or ask AI Connect to create one.")
                        )
                    } else {
                        ForEach(notes) { note in
                            Button {
                                send(.toggleNote(note.id))
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(note.isCompleted ? .green : .secondary)
                                        .font(.title3)
                                        .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(note.title)
                                            .font(.headline)
                                            .strikethrough(note.isCompleted)
                                            .foregroundStyle(note.isCompleted ? .secondary : .primary)

                                        if !note.body.isEmpty {
                                            Text(note.body)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            send(.deleteNotes(offsets: Array(offsets)))
                        }
                    }
                } header: {
                    Text("Local Swift Store (\(notes.count))")
                } footer: {
                    Text("These notes live in Swift and are exposed to @tensorpass/aiconnect via WKScriptMessageHandler.")
                }

                Section("Try with AI Connect") {
                    Button {
                        send(.askPrompt("Summarize my pending tasks"))
                    } label: {
                        Label("Ask AI to summarize pending tasks", systemImage: "sparkles")
                    }
                }
            }
            .navigationTitle("Native iOS Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation { isAdding.toggle() }
                    } label: {
                        Image(systemName: isAdding ? "minus.circle" : "plus")
                    }
                }
            }
        }
    }
}
