import PhotosUI
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var store: CoupleStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var notificationsOn = true
    @State private var confirmDisconnect = false
    @State private var confirmSignOut = false
    @State private var error: String?

    private var me: Member? { store.myMember }

    var body: some View {
        NavigationStack {
            Form {
                Section("You") {
                    HStack(spacing: 14) {
                        Avatar(name: store.myName, path: store.avatarPath(store.me), version: me?.photoVersion ?? 0, size: 64)
                        PhotosPicker(selection: $picked, matching: .images) {
                            Text(me?.photoVersion ?? 0 > 0 ? "Change photo" : "Add your photo")
                        }
                    }
                    HStack {
                        TextField("Your name", text: $name).textContentType(.givenName)
                        if name.trimmingCharacters(in: .whitespaces) != store.myName, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button("Save") { saveName() }
                        }
                    }
                }

                Section {
                    if me?.isPaused == true, let until = me?.mutedUntil {
                        LabeledContent("Paused", value: until > Date().addingTimeInterval(86_400 * 365) ? "Until I turn it back on" : "Until \(until.shortStamp)")
                        Button("Resume now") { store.updateMe { $0.mutedUntil = nil } }
                    } else {
                        Menu("Pause everything") {
                            Button("For 1 hour") { pause(until: Date().addingTimeInterval(3600)) }
                            Button("Until tomorrow morning") { pause(until: tomorrowMorning()) }
                            Button("Until I turn it back on") { pause(until: Date().addingTimeInterval(86_400 * 3650)) }
                        }
                    }
                    Toggle("\(store.partnerName) can wake me", isOn: binding(\.allowWake))
                    Toggle("Feel their heartbeat", isOn: binding(\.allowHeartbeat))
                    Toggle("Deliver love taps silently", isOn: binding(\.quietLove))
                } header: {
                    Text("What reaches me")
                } footer: {
                    Text("These are yours alone to set, and \(store.partnerName) has the same controls. While paused, nothing is pushed to this iPhone and no alarm can be set for you.")
                }

                Section("This iPhone") {
                    LabeledContent("Notifications", value: notificationsOn ? "On" : "Off")
                    LabeledContent("Alarms", value: AlarmService.isAuthorized ? "Allowed" : (AlarmService.isDenied ? "Off" : "Not set up"))
                    if !AlarmService.isAuthorized, !AlarmService.isDenied {
                        Button("Allow alarms") { Task { _ = await store.enableAlarms() } }
                    }
                    if !notificationsOn || AlarmService.isDenied {
                        Button("Open iOS Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }

                Section {
                    if let since = store.couple?.connectedAt {
                        LabeledContent("Connected to \(store.partnerName)", value: since.formatted(date: .abbreviated, time: .omitted))
                    }
                    Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                    Button("Sign out") { confirmSignOut = true }
                } header: {
                    Text("Our connection")
                } footer: {
                    Text("Disconnecting ends the connection for both of you and permanently deletes your shared photos, voice notes, notes, alarms and history.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { name = store.myName }
            .task {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                notificationsOn = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            }
            .onChange(of: picked) { _, item in
                guard let item else { return }
                Task {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                        try await store.setPhoto(image)
                        Haptics.shared.success()
                    } catch {
                        self.error = error.localizedDescription
                    }
                    picked = nil
                }
            }
            .confirmationDialog("Disconnect from \(store.partnerName)?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect and delete everything", role: .destructive) {
                    dismiss()
                    Task { await session.disconnect() }
                }
            } message: {
                Text("This can't be undone, and it removes everything for both of you.")
            }
            .confirmationDialog("Sign out of OnlyUs on this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out") {
                    dismiss()
                    session.signOut()
                }
            } message: {
                Text("Your connection stays intact. Sign back in with the same Apple Account to return.")
            }
            .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<Member, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.myMember?[keyPath: keyPath] ?? true },
            set: { value in store.updateMe { $0[keyPath: keyPath] = value } }
        )
    }

    private func pause(until: Date) {
        store.updateMe { $0.mutedUntil = until }
        Haptics.shared.tap()
    }

    private func tomorrowMorning() -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
        return cal.date(byAdding: .hour, value: 8, to: tomorrow) ?? tomorrow
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        store.updateMe { $0.name = String(trimmed.prefix(40)) }
        Task { await session.saveName(trimmed) }
    }
}
