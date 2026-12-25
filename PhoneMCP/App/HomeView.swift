import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var bridge: Bridge
    @State private var isTurningOn = false

    var body: some View {
        NavigationStack {
            List {
                connection
                online
                access
                safety
            }
            .navigationTitle("Phone MCP")
            .toolbar {
                NavigationLink {
                    LogView()
                } label: {
                    Label("Activity", systemImage: "clock.arrow.circlepath")
                }
            }
        }
        .alert(
            bridge.approvals.first?.title ?? "",
            isPresented: Binding(get: { !bridge.approvals.isEmpty }, set: { _ in }),
            presenting: bridge.approvals.first
        ) { approval in
            Button("Allow") { bridge.answer(approval.id, true) }
            Button("Don't Allow", role: .cancel) { bridge.answer(approval.id, false) }
        } message: { approval in
            Text(approval.detail)
        }
        .alert(
            "Phone MCP",
            isPresented: Binding(get: { bridge.message != nil && bridge.approvals.isEmpty }, set: { if !$0 { bridge.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bridge.message ?? "")
        }
    }

    private var connection: some View {
        Section {
            Toggle(isOn: $bridge.isOn) {
                VStack(alignment: .leading) {
                    Text("Let Claude connect")
                    Label(bridge.status, systemImage: bridge.isListening ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.footnote)
                        .foregroundStyle(bridge.isListening ? Color.green : Color.secondary)
                }
            }
            Toggle(isOn: $bridge.allowsWiFi) {
                VStack(alignment: .leading) {
                    Text("Also allow Wi-Fi")
                    Text("Not encrypted, so only on a network you trust. Pair again after turning it on.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if bridge.isPairing {
                HStack {
                    ProgressView()
                    Text("Waiting for your computer")
                    Spacer()
                    Button("Cancel") { bridge.stopPairing() }
                }
            } else {
                Button("Pair a computer") { bridge.startPairing() }
                    .disabled(!bridge.isListening)
            }
        } footer: {
            Text("Claude connects through the USB cable while this app is open. The screen stays on.")
        }
    }

    private var online: some View {
        Section {
            Toggle(isOn: Binding(
                get: { bridge.isOnline },
                set: { on in Task { await bridge.setOnline(on) } }
            )) {
                VStack(alignment: .leading) {
                    Text("Use from the Claude app")
                    Text(bridge.canGoOnline ? bridge.onlineStatus : "Set this up once from your computer")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!bridge.canGoOnline)
        } footer: {
            Text("Claude reaches this phone over the internet. Phone MCP keeps running in the background, so don't swipe it away.")
        }
    }

    private var access: some View {
        Section {
            ForEach(ToolGroup.allCases) { group in
                Toggle(isOn: Binding(
                    get: { bridge.enabled.contains(group) },
                    set: { on in Task { await bridge.setGroup(group, on: on) } }
                )) {
                    Label {
                        VStack(alignment: .leading) {
                            Text(group.title)
                            Text(group.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: group.icon)
                    }
                }
            }
            Button("Turn everything on") {
                isTurningOn = true
                Task {
                    await bridge.turnEverythingOn()
                    isTurningOn = false
                }
            }
            .disabled(isTurningOn || bridge.enabled.count == ToolGroup.allCases.count)
            Button("Turn everything off", role: .destructive) { bridge.turnEverythingOff() }
                .disabled(bridge.enabled.isEmpty)
        } header: {
            Text("What Claude can use")
        } footer: {
            Text("Anything Claude reads here is sent to Claude to answer you.")
        }
    }

    private var safety: some View {
        Section {
            Toggle(isOn: $bridge.asksFirst) {
                VStack(alignment: .leading) {
                    Text("Ask me first")
                    Text("Before changes, deletions, camera, microphone, clipboard reading and links")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: Binding(
                get: { bridge.runsInBackground },
                set: { on in Task { await bridge.setBackground(on) } }
            )) {
                VStack(alignment: .leading) {
                    Text("Keep running in the background")
                    Text("Uses location to stay awake, and more battery")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Button("Disconnect all computers", role: .destructive) { bridge.forgetComputers() }
        } header: {
            Text("Safety")
        }
    }
}

struct LogView: View {
    @EnvironmentObject private var bridge: Bridge

    var body: some View {
        List(bridge.log) { entry in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.tool).font(.headline)
                    Spacer()
                    Text(entry.date, format: .dateTime.month().day().hour().minute())
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !entry.detail.isEmpty {
                    Text(entry.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                }
                Text(entry.outcome).font(.footnote)
            }
        }
        .overlay {
            if bridge.log.isEmpty {
                ContentUnavailableView("Nothing yet", systemImage: "clock", description: Text("Everything Claude asks for appears here."))
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            Button("Clear") { bridge.clearLog() }
                .disabled(bridge.log.isEmpty)
        }
    }
}
