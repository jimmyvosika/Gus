import SwiftUI
import SwiftData

@main
struct FlowShiftApp: App {
    var body: some Scene {
        MenuBarExtra("FlowShift", systemImage: "circle.fill") {
            Text("FlowShift is running")
            Divider()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
