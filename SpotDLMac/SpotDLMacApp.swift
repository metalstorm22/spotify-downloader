import SwiftUI

@main
struct SpotDLMacApp: App {
    @StateObject private var viewModel = DownloadViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Open Output Folder") {
                    viewModel.openOutputDirectory()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("Clear Details") {
                    viewModel.clearLog()
                }
                .disabled(viewModel.logText.isEmpty)
            }
        }

        Settings {
            SpotDLSettingsView(viewModel: viewModel)
        }
    }
}
