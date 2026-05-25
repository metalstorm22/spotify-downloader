import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: DownloadViewModel
    @FocusState private var isQueryFocused: Bool

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 22) {
                    HeaderView(
                        artworkURL: viewModel.currentArtworkURL,
                        isRunning: viewModel.isRunning
                    )

                    DownloadInputPanel(
                        query: $viewModel.query,
                        outputDirectory: viewModel.outputDirectory,
                        isRunning: viewModel.isRunning,
                        isQueryFocused: $isQueryFocused,
                        chooseOutputDirectory: viewModel.chooseOutputDirectory
                    )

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
                            .controlSize(.large)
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
                .padding(30)

                if !viewModel.logText.isEmpty {
                    Divider()

                    DisclosureGroup {
                        LogPane(logText: viewModel.logText)
                    } label: {
                        Label("Details", systemImage: "terminal")
                            .font(.headline)
                    }
                    .padding(EdgeInsets(top: 14, leading: 30, bottom: 20, trailing: 30))
                }
            }
        }
        .frame(minWidth: 600, minHeight: 390)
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

private struct HeaderView: View {
    let artworkURL: URL?
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 16) {
            ArtworkShowcaseView(
                artworkURL: artworkURL,
                isRunning: isRunning
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("spotDL")
                    .font(.largeTitle.weight(.semibold))
                    .textSelection(.disabled)

                Text("Paste a Spotify link or search to download.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ArtworkShowcaseView: View {
    let artworkURL: URL?
    let isRunning: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.quaternary)

            if let artworkURL {
                AsyncImage(url: artworkURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        ArtworkPlaceholderView()
                    }
                }
            } else {
                ArtworkPlaceholderView()
            }

            LinearGradient(
                colors: [
                    .black.opacity(0),
                    .black.opacity(isRunning ? 0.18 : 0.08),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack {
                Spacer()
                HStack {
                    Image(systemName: isRunning ? "arrow.down" : "music.note")
                        .font(.system(size: 12, weight: .bold))
                    Spacer()
                    Text(isRunning ? "DL" : "ART")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(.white)
                .padding(8)
            }
        }
        .frame(width: 82, height: 82)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }
    }
}

private struct ArtworkPlaceholderView: View {
    private let columns = Array(repeating: GridItem(.fixed(6), spacing: 3), count: 8)

    var body: some View {
        ZStack {
            Color.accentColor.opacity(0.12)

            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(0..<64, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(index.isMultiple(of: 5) ? Color.accentColor : Color.secondary.opacity(0.35))
                        .frame(width: 6, height: 6)
                }
            }
        }
    }
}

private struct DownloadInputPanel: View {
    @Binding var query: String
    let outputDirectory: URL
    let isRunning: Bool
    let isQueryFocused: FocusState<Bool>.Binding
    let chooseOutputDirectory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "link")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)

                TextField("Spotify URL or search", text: $query, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.title3)
                    .textFieldStyle(.plain)
                    .disabled(isRunning)
                    .focused(isQueryFocused)
            }
            .padding(18)
            .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isQueryFocused.wrappedValue ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isQueryFocused.wrappedValue ? 2 : 1)
            }

            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(Color.accentColor)

                Text(outputDirectory.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 12)

                Button("Choose...") {
                    chooseOutputDirectory()
                }
                .disabled(isRunning)
            }
            .font(.callout)
            .padding(12)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct StatusView: View {
    let statusText: String
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isRunning ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isRunning ? Color.accentColor : .secondary)

            Text(statusText)
                .foregroundStyle(isRunning ? .primary : .secondary)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary, in: Capsule())
    }
}

private struct DownloadProgressPane: View {
    let progressFraction: Double
    let summary: String
    let downloads: [DownloadProgressItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(summary)
                    .font(.headline)
                Spacer()
                Text(progressFraction, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(downloads.first?.name ?? "Preparing download")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            ProgressView(value: progressFraction)
                .progressViewStyle(.linear)
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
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
