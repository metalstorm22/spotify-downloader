import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: DownloadViewModel
    @FocusState private var isQueryFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                Text("spotDL")
                    .font(.largeTitle.weight(.semibold))
                    .textSelection(.disabled)

                VStack(alignment: .leading, spacing: 10) {
                    TextField("Spotify URL or search", text: $viewModel.query, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)
                        .disabled(viewModel.isRunning)
                        .focused($isQueryFocused)

                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)

                        Text(viewModel.outputDirectory.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 12)

                        Button("Choose...") {
                            viewModel.chooseOutputDirectory()
                        }
                        .disabled(viewModel.isRunning)
                    }
                }

                HStack(spacing: 12) {
                    StatusView(statusText: viewModel.statusText, isRunning: viewModel.isRunning)

                    Spacer()

                    if viewModel.isRunning {
                        Button(role: .destructive) {
                            viewModel.cancel()
                        } label: {
                            Label("Cancel", systemImage: "stop.fill")
                        }
                        .keyboardShortcut(.cancelAction)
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

                if let progressFraction = viewModel.progressFraction {
                    DownloadProgressPane(
                        progressFraction: progressFraction,
                        summary: viewModel.progressSummary,
                        downloads: viewModel.currentDownloads
                    )
                }
            }
            .padding(28)

            if !viewModel.logText.isEmpty {
                Divider()

                DisclosureGroup {
                    LogPane(logText: viewModel.logText)
                } label: {
                    Text("Details")
                        .font(.headline)
                }
                .padding(EdgeInsets(top: 14, leading: 28, bottom: 20, trailing: 28))
            }
        }
        .frame(minWidth: 560, minHeight: 300)
        .alert("spotDL", isPresented: $viewModel.isShowingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage)
        }
        .onAppear {
            isQueryFocused = true
        }
    }
}

private struct StatusView: View {
    let statusText: String
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isRunning {
                ProgressView()
                    .controlSize(.small)
            }

            Text(statusText)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

private struct DownloadProgressPane: View {
    let progressFraction: Double
    let summary: String
    let downloads: [DownloadProgressItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: progressFraction)
                .progressViewStyle(.linear)

            HStack(spacing: 8) {
                Text(summary)
                    .foregroundStyle(.secondary)

                if let currentDownload = downloads.first {
                    Text(currentDownload.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer()
            }
            .font(.callout)
        }
    }
}

struct SpotDLSettingsView: View {
    @ObservedObject var viewModel: DownloadViewModel

    var body: some View {
        Form {
            Section("Output") {
                Picker("Format", selection: $viewModel.outputFormat) {
                    ForEach(AudioFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .disabled(viewModel.isRunning)

                Picker("Bitrate", selection: $viewModel.bitrate) {
                    ForEach(Bitrate.allCases) { bitrate in
                        Text(bitrate.rawValue).tag(bitrate)
                    }
                }
                .disabled(viewModel.isRunning)

                Toggle("Skip existing files", isOn: $viewModel.skipExistingFiles)
                    .disabled(viewModel.isRunning)

                Toggle("Use simple logs", isOn: $viewModel.simpleLogs)
                    .disabled(viewModel.isRunning)

                TextField("Filename template", text: $viewModel.outputTemplate)
                    .textFieldStyle(.roundedBorder)
                    .disabled(viewModel.isRunning)
            }

            Section("Runtime") {
                Picker("Runner", selection: $viewModel.runnerPreference) {
                    ForEach(RunnerPreference.allCases) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
                .disabled(viewModel.isRunning)

                HStack {
                    Text("Project root")
                    Text(viewModel.projectRoot.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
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
                    Label("Install FFmpeg", systemImage: "wrench.and.screwdriver")
                }
                .disabled(viewModel.isRunning)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 480, height: 420)
    }
}

private struct LogPane: View {
    let logText: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(logText)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .id("log-bottom")
            }
            .frame(minHeight: 140, maxHeight: 220)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .onChange(of: logText) { _ in
                proxy.scrollTo("log-bottom", anchor: .bottom)
            }
        }
    }
}
