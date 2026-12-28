import PhotosUI
import SwiftUI

struct UsView: View {
    @ObservedObject var store: CoupleStore
    @State private var showSettings = false
    @State private var showHistory = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    HStack(alignment: .top) {
                        ScreenTitle(title: "Our little world")
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Palette.accent)
                                .frame(width: 44, height: 44)
                                .background(Palette.card, in: Circle())
                                .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
                        }
                        .accessibilityLabel("Settings")
                    }
                    .padding(.top, 8)

                    MemoriesSection(store: store)
                    VoiceNotesSection(store: store)
                    NoteComposer(store: store)

                    SectionLabel("Our history")
                    VStack(spacing: 0) {
                        let items = Array(store.history.prefix(6))
                        ForEach(items) { item in
                            HistoryRow(item: item)
                            if item.id != items.last?.id { Divider().overlay(Palette.line) }
                        }
                        if items.isEmpty {
                            Text("Everything you send each other will be kept here.")
                                .font(.footnote).foregroundStyle(Palette.sub).padding(14)
                        }
                    }
                    .card(padding: 4)
                    if store.history.count > 6 {
                        Button("See everything") { showHistory = true }.buttonStyle(SoftButtonStyle())
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .onlyUsBackground()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) { SettingsView(store: store) }
            .sheet(isPresented: $showHistory) { HistoryView(store: store) }
        }
    }
}

struct HistoryRow: View {
    let item: HistoryItem
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 14))
                .foregroundStyle(Palette.accent)
                .frame(width: 30, height: 30)
                .background(Palette.blush, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text).font(.system(size: 14)).foregroundStyle(Palette.ink)
                if let status = item.status {
                    Text(status).font(.system(size: 12)).foregroundStyle(Palette.sub)
                }
            }
            Spacer(minLength: 8)
            Text(item.date.shortStamp).font(.system(size: 13)).foregroundStyle(Palette.sub)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

struct HistoryView: View {
    @ObservedObject var store: CoupleStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(store.history) { item in
                HistoryRow(item: item)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Palette.card)
            }
            .scrollContentBackground(.hidden)
            .onlyUsBackground()
            .navigationTitle("Our history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Memories

struct MemoriesSection: View {
    @ObservedObject var store: CoupleStore
    @State private var picked: PhotosPickerItem?
    @State private var draft: UIImage?
    @State private var caption = ""
    @State private var uploading = false
    @State private var viewing: Memory?
    @State private var error: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                SectionLabel("Memories")
                PhotosPicker(selection: $picked, matching: .images) {
                    Label("Add", systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(minHeight: 44)
                }
            }
            if store.memories.isEmpty {
                Text("Add the first photo of the two of you. Only you and \(store.partnerName) can ever see these.")
                    .font(.footnote).foregroundStyle(Palette.sub).card()
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.memories) { memory in
                        Button {
                            viewing = memory
                        } label: {
                            Color.clear
                                .aspectRatio(3 / 4, contentMode: .fit)
                                .overlay(StorageImage(path: memory.path))
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(memory.caption.isEmpty ? "Memory" : memory.caption)
                    }
                }
            }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    caption = ""
                    draft = image
                } else {
                    error = "That photo couldn't be loaded."
                }
                picked = nil
            }
        }
        .sheet(isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } })) {
            NavigationStack {
                VStack(spacing: 16) {
                    if let draft {
                        Image(uiImage: draft).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    TextField("Add a caption", text: $caption).card(padding: 14)
                    Spacer()
                }
                .padding(20)
                .onlyUsBackground()
                .navigationTitle("New memory")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { draft = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(uploading ? "Saving" : "Save") { upload() }.disabled(uploading)
                    }
                }
            }
        }
        .fullScreenCover(item: $viewing) { memory in
            MemoryViewer(store: store, memory: memory)
        }
        .alert("Couldn't add the photo", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func upload() {
        guard let image = draft else { return }
        uploading = true
        Task {
            defer { uploading = false }
            do {
                try await store.addMemory(image, caption: caption)
                Haptics.shared.success()
                draft = nil
            } catch {
                self.error = error.localizedDescription
                draft = nil
            }
        }
    }
}

struct MemoryViewer: View {
    @ObservedObject var store: CoupleStore
    let memory: Memory
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            StorageImage(path: memory.path, contentMode: .fit).ignoresSafeArea(edges: .horizontal)
            VStack {
                HStack {
                    if memory.by == store.me {
                        Button { confirmDelete = true } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Delete memory")
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close")
                }
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                Spacer()
                VStack(spacing: 4) {
                    if !memory.caption.isEmpty {
                        Text(memory.caption).font(.display(20)).foregroundStyle(.white).multilineTextAlignment(.center)
                    }
                    Text("\(memory.by == store.me ? "You" : store.partnerName) · \(memory.createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.footnote).foregroundStyle(.white.opacity(0.75))
                }
                .padding(.bottom, 12)
            }
            .padding(16)
        }
        .confirmationDialog("Delete this memory for both of you?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { await store.deleteMemory(memory) }
                dismiss()
            }
        }
    }
}

// MARK: - Voice notes

struct VoiceNotesSection: View {
    @ObservedObject var store: CoupleStore
    @ObservedObject private var audio = AudioService.shared
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 12) {
            SectionLabel("Voice notes")
            VStack(spacing: 0) {
                Button {
                    toggle()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: audio.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Palette.onAccent)
                            .frame(width: 40, height: 40)
                            .background(audio.isRecording ? Palette.danger : Palette.accent, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(audio.isRecording ? "Recording · \(formatDuration(audio.recordSeconds))" : (sending ? "Sending" : "Record a voice note"))
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(audio.isRecording ? "Tap to stop and send" : "Up to two minutes, just for \(store.partnerName)")
                                .font(.footnote).foregroundStyle(Palette.sub)
                        }
                        Spacer()
                    }
                    .padding(14)
                }
                .buttonStyle(PressableStyle())
                .disabled(sending)

                ForEach(store.voiceNotes.prefix(6)) { note in
                    Divider().overlay(Palette.line)
                    HStack(spacing: 14) {
                        Button {
                            Task { await store.play(note) }
                        } label: {
                            Image(systemName: audio.playingID == note.id ? "pause.fill" : "play.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(Palette.accent)
                                .frame(width: 40, height: 40)
                                .background(Palette.blush, in: Circle())
                        }
                        .accessibilityLabel(audio.playingID == note.id ? "Pause" : "Play")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.by == store.me ? "From you" : "From \(store.partnerName)")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text("\(note.createdAt.shortStamp) · \(formatDuration(note.duration))" + (note.by == store.me && note.playedAt != nil ? " · Played" : ""))
                                .font(.footnote).foregroundStyle(Palette.sub)
                        }
                        Spacer()
                        if note.by != store.me, note.playedAt == nil {
                            Circle().fill(Palette.accent).frame(width: 8, height: 8).accessibilityLabel("New")
                        }
                    }
                    .padding(14)
                    .contextMenu {
                        if note.by == store.me {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await store.deleteVoiceNote(note) }
                            }
                        }
                    }
                }
            }
            .card(padding: 4)
        }
        .alert("Voice note", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func toggle() {
        if audio.isRecording {
            finish()
        } else {
            Task {
                let ok = await audio.startRecording(format: .note, maxDuration: 120) { finish() }
                if ok { Haptics.shared.tap() } else { error = "OnlyUs needs microphone access to record. You can turn it on in Settings." }
            }
        }
    }

    private func finish() {
        guard let result = audio.stopRecording() else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await store.addVoiceNote(file: result.url, duration: result.duration)
                Haptics.shared.success()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Daily note composer

struct NoteComposer: View {
    @ObservedObject var store: CoupleStore
    @State private var forTomorrow = false
    @State private var text = ""
    @State private var saved = false
    @FocusState private var focused: Bool

    private var day: String {
        DayKey.string(for: forTomorrow ? Date().addingTimeInterval(86_400) : Date())
    }

    var body: some View {
        VStack(spacing: 12) {
            SectionLabel("A note for \(store.partnerName)")
            VStack(alignment: .leading, spacing: 12) {
                Picker("Day", selection: $forTomorrow) {
                    Text("Today").tag(false)
                    Text("Tomorrow").tag(true)
                }
                .pickerStyle(.segmented)
                TextField(forTomorrow ? "It will be waiting on their Home tab tomorrow" : "Shown on their Home tab and widget today",
                          text: $text, axis: .vertical)
                    .font(.display(18))
                    .lineLimit(2...5)
                    .focused($focused)
                HStack {
                    Text(saved ? "Saved" : " ").font(.footnote).foregroundStyle(Palette.sub)
                    Spacer()
                    Button(store.myNote(for: day) == nil ? "Save note" : "Update note") {
                        focused = false
                        Task {
                            await store.saveNote(text: text, day: day)
                            Haptics.shared.success()
                            saved = true
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(minHeight: 44)
                    .disabled(text == (store.myNote(for: day)?.text ?? ""))
                }
            }
            .card()
        }
        .onAppear { load() }
        .onChange(of: forTomorrow) { _, _ in load() }
        .onChange(of: text) { _, _ in saved = false }
    }

    private func load() {
        text = store.myNote(for: day)?.text ?? ""
    }
}
