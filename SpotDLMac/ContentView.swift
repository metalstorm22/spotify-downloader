import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = DownloadViewModel()

    var body: some View {
        NavigationSplitView {
            List(selection: $viewModel.selectedSection) {
                Label("Download", systemImage: "arrow.down.circle")
                    .tag(AppSection.download)
                Label("Settings", systemImage: "slider.horizontal.3")
                    .tag(AppSection.settings)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        } detail: {
            switch viewModel.selectedSection {
            case .download:
                DownloadPane(viewModel: viewModel)
            case .settings:
                SettingsPane(viewModel: viewModel)
            case .none:
                DownloadPane(viewModel: viewModel)
            }
        }
    }
}

enum AppSection: Hashable {
    case download
    case settings
}

private struct DownloadPane: View {
    @ObservedObject var viewModel: DownloadViewModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Source") {
                    TextField("Spotify song, album, playlist, or search query", text: $viewModel.query, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)
                        .disabled(viewModel.isRunning)

                    HStack {
                        Text("Save to")
                        Text(viewModel.outputDirectory.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            viewModel.chooseOutputDirectory()
                        } label: {
                            Label("Choose", systemImage: "folder")
                        }
                        .disabled(viewModel.isRunning)
                    }
                }

                Section("Download") {
                    HStack {
                        Picker("Format", selection: $viewModel.outputFormat) {
                            ForEach(AudioFormat.allCases) { format in
                                Text(format.rawValue).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(viewModel.isRunning)

                        Picker("Bitrate", selection: $viewModel.bitrate) {
                            ForEach(Bitrate.allCases) { bitrate in
                                Text(bitrate.rawValue).tag(bitrate)
                            }
                        }
                        .frame(width: 180)
                        .disabled(viewModel.isRunning)
                    }

                    HStack {
                        Toggle("Skip existing files", isOn: $viewModel.skipExistingFiles)
                            .disabled(viewModel.isRunning)

                        Toggle("Use simple logs", isOn: $viewModel.simpleLogs)
                            .disabled(viewModel.isRunning)

                        Spacer()

                        if viewModel.isRunning {
                            Button(role: .destructive) {
                                viewModel.cancel()
                            } label: {
                                Label("Cancel", systemImage: "stop.fill")
                            }
                        } else {
                            Button {
                                viewModel.startDownload()
                            } label: {
                                Label("Download", systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!viewModel.canStartDownload)
                            .keyboardShortcut(.defaultAction)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .padding(.top, 8)

            if let progressFraction = viewModel.progressFraction {
                Divider()
                DownloadProgressPane(
                    progressFraction: progressFraction,
                    summary: viewModel.progressSummary,
                    downloads: viewModel.currentDownloads
                )
            }

            Divider()

            LogPane(logText: viewModel.logText, statusText: viewModel.statusText)
        }
        .navigationTitle("spotDL")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    viewModel.openOutputDirectory()
                } label: {
                    Label("Open Output Folder", systemImage: "folder")
                }

                Button {
                    viewModel.clearLog()
                } label: {
                    Label("Clear Log", systemImage: "trash")
                }
                .disabled(viewModel.logText.isEmpty)
            }
        }
        .alert("spotDL", isPresented: $viewModel.isShowingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage)
        }
    }
}

private struct DownloadProgressPane: View {
    let progressFraction: Double
    let summary: String
    let downloads: [DownloadProgressItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Progress")
                    .font(.headline)
                Spacer()
                Text(summary)
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: progressFraction)
                .progressViewStyle(.linear)

            if !downloads.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(downloads.prefix(4)) { download in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(download.name)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer()
                                Text(download.status)
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: download.progress)
                                .progressViewStyle(.linear)
                        }
                    }
                }
                .font(.subheadline)
            }
        }
        .padding()
    }
}

private struct SettingsPane: View {
    @ObservedObject var viewModel: DownloadViewModel

    var body: some View {
        Form {
            Section("Runtime") {
                Picker("Runner", selection: $viewModel.runnerPreference) {
                    ForEach(RunnerPreference.allCases) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(viewModel.isRunning)

                HStack {
                    Text("Project root")
                    Text(viewModel.projectRoot.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                Button {
                    viewModel.installDependencies()
                } label: {
                    Label("Install Python Dependencies", systemImage: "shippingbox")
                }
                .disabled(viewModel.isRunning)

                Button {
                    viewModel.installFFmpeg()
                } label: {
                    Label("Install FFmpeg for spotDL", systemImage: "wrench.and.screwdriver")
                }
                .disabled(viewModel.isRunning)
            }

            Section("Output Template") {
                TextField("Template", text: $viewModel.outputTemplate)
                    .textFieldStyle(.roundedBorder)
                    .disabled(viewModel.isRunning)

                Text("Use spotDL variables such as {artists}, {title}, and {output-ext}.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
        .navigationTitle("Settings")
    }
}

private struct LogPane: View {
    let logText: String
    let statusText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(statusText)
                    .font(.headline)
                Spacer()
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(logText.isEmpty ? "Download output will appear here." : logText)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(logText.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .id("log-bottom")
                }
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: logText) { _ in
                    proxy.scrollTo("log-bottom", anchor: .bottom)
                }
            }
        }
        .padding()
        .frame(minHeight: 220)
    }
}
