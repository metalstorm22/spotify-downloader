import SwiftUI

@main
struct SpotDLMacApp: App {
    @StateObject private var viewModel = DownloadViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 760, height: 600)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open Output Folder") {
                    viewModel.openOutputDirectory()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }

            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Log") {
                    viewModel.copyLogToClipboard()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(viewModel.logText.isEmpty)

                Button("Clear Log") {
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
