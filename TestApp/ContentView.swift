import SwiftUI

struct ContentView: View {
    @AppStorage("tapCount") private var tapCount = 0
    @State private var status = "No reminder set"

    var body: some View {
        NavigationStack {
            Form {
                Section("Button") {
                    LabeledContent("Taps", value: "\(tapCount)")
                    Button("Tap me") {
                        tapCount += 1
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    Button("Reset", role: .destructive) {
                        tapCount = 0
                    }
                    .disabled(tapCount == 0)
                }

                Section {
                    Button("Remind me in 10 seconds") {
                        Task {
                            status = await Reminder.schedule(after: 10)
                        }
                    }
                } header: {
                    Text("Reminder")
                } footer: {
                    Text(status)
                }
            }
            .navigationTitle("Test App")
        }
    }
}

#Preview {
    ContentView()
}
