import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Battery Vampire").font(.headline)
            Text("Looking for vampires…").foregroundStyle(.secondary)
            Divider()
            Button("Quit Battery Vampire") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding()
        .frame(width: 280)
    }
}
