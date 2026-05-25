import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: DownloadViewModel
    @FocusState private var isQueryFocused: Bool
    @State private var showCancelConfirmation = false

    private var screen: Screen {
        switch viewModel.runState {
        case .idle:
            return .intake
        case .running, .cancelling:
            return .active
        case .cancelled:
            return .cancelled
        case .completed, .failed:
            return .completion
        }
    }

    private enum Screen { case intake, active, completion, cancelled }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            VStack(spacing: 0) {
                ScrollView {
                    Group {
                        switch screen {
                        case .active:
                            ActiveDownloadScreen(
                                artworkURL: viewModel.currentArtworkURL,
                                progressFraction: viewModel.progressFraction ?? 0,
                                summary: viewModel.progressSummary,
                                statusText: viewModel.statusText,
                                downloads: viewModel.currentDownloads,
                                canCancel: viewModel.canCancel,
                                requestCancel: { showCancelConfirmation = true }
                            )
                        case .completion:
                            CompletionScreen(
                                runState: viewModel.runState,
                                downloaded: viewModel.reportDownloaded,
                                skipped: viewModel.reportSkipped,
                                failed: viewModel.reportFailed,
                                openOutputDirectory: viewModel.openOutputDirectory,
                                downloadAnother: {
                                    viewModel.prepareAnotherDownload()
                                    isQueryFocused = true
                                }
                            )
                        case .cancelled:
                            CancelledScreen(
                                openOutputDirectory: viewModel.openOutputDirectory,
                                downloadAnother: {
                                    viewModel.prepareAnotherDownload()
                                    isQueryFocused = true
                                }
                            )
                        case .intake:
                            IntakeScreen(
                                query: $viewModel.query,
                                bitrate: $viewModel.bitrate,
                                outputFormat: $viewModel.outputFormat,
                                outputDirectory: viewModel.outputDirectory,
                                validationHint: viewModel.queryValidationHint,
                                isQueryFocused: $isQueryFocused,
                                chooseOutputDirectory: viewModel.chooseOutputDirectory,
                                startDownload: viewModel.startDownload,
                                canStartDownload: viewModel.canStartDownload
                            )
                        }
                    }
                    .padding(30)
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                if viewModel.showDetails && !viewModel.logText.isEmpty {
                    Divider()

                    DisclosureGroup {
                        LogPane(
                            logText: viewModel.logText,
                            copyLog: viewModel.copyLogToClipboard,
                            clearLog: viewModel.clearLog
                        )
                    } label: {
                        Label("Details", systemImage: "terminal")
                            .font(.headline)
                    }
                    .padding(EdgeInsets(top: 14, leading: 30, bottom: 20, trailing: 30))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 540, idealHeight: 600)
        .navigationTitle(viewModel.windowTitle)
        .alert("spotDL", isPresented: $viewModel.isShowingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage)
        }
        .confirmationDialog(
            "Cancel this download?",
            isPresented: $showCancelConfirmation,
            titleVisibility: .visible
        ) {
            Button("Cancel Download", role: .destructive) { viewModel.cancel() }
            Button("Keep Downloading", role: .cancel) {}
        } message: {
            Text("Tracks already finished will remain in your output folder.")
        }
        .onAppear { isQueryFocused = true }
    }
}

private struct IntakeScreen: View {
    @Binding var query: String
    @Binding var bitrate: Bitrate
    @Binding var outputFormat: AudioFormat
    let outputDirectory: URL
    let validationHint: String?
    let isQueryFocused: FocusState<Bool>.Binding
    let chooseOutputDirectory: () -> Void
    let startDownload: () -> Void
    let canStartDownload: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HeaderView()

            DownloadInputPanel(
                query: $query,
                bitrate: $bitrate,
                outputFormat: $outputFormat,
                outputDirectory: outputDirectory,
                validationHint: validationHint,
                isQueryFocused: isQueryFocused,
                chooseOutputDirectory: chooseOutputDirectory
            )

            HStack {
                StatusView(statusText: "Ready", isRunning: false)

                Spacer()

                Button {
                    startDownload()
                } label: {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!canStartDownload)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Start download (⌘↩)")
            }
        }
    }
}

private struct ActiveDownloadScreen: View {
    let artworkURL: URL?
    let progressFraction: Double
    let summary: String
    let statusText: String
    let downloads: [DownloadProgressItem]
    let canCancel: Bool
    let requestCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top, spacing: 22) {
                ArtworkShowcaseView(artworkURL: artworkURL, size: 148)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 10) {
                    StatusView(statusText: statusText, isRunning: true)

                    Text("Building your library")
                        .font(.largeTitle.weight(.semibold))
                        .textSelection(.disabled)

                    Text(downloads.last?.name ?? "Preparing the queue")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    ProgressView(value: progressFraction)
                        .progressViewStyle(.linear)
                        .accessibilityLabel("Overall progress")
                        .accessibilityValue("\(Int(progressFraction * 100)) percent")

                    HStack {
                        Text(summary.isEmpty ? "Preparing downloads" : summary)
                            .foregroundStyle(.secondary)

                        Spacer()

                        Text(progressFraction, format: .percent.precision(.fractionLength(0)))
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                    }
                    .font(.callout)
                }
            }

            DownloadArtworkGrid(downloads: downloads)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    requestCancel()
                } label: {
                    Label(canCancel ? "Cancel" : "Cancelling…", systemImage: "stop.fill")
                }
                .disabled(!canCancel)
                .help("Stop the current download")
            }
        }
    }
}

private struct CompletionScreen: View {
    let runState: DownloadViewModel.RunState
    let downloaded: Int
    let skipped: Int
    let failed: Int
    let openOutputDirectory: () -> Void
    let downloadAnother: () -> Void

    private var headline: String {
        if case .failed = runState { return "Download failed" }
        return "Download report"
    }

    private var subhead: String {
        if case .failed(let message) = runState {
            return message
        }
        return "Review this run, then open the folder or start another playlist."
    }

    private var statusLabel: String {
        if case .failed = runState { return "Failed" }
        return "Finished"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                StatusView(statusText: statusLabel, isRunning: false)

                Text(headline)
                    .font(.largeTitle.weight(.semibold))
                    .textSelection(.disabled)

                Text(subhead)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            HStack(spacing: 12) {
                SummaryMetric(title: "Downloaded", value: downloaded, color: .green)
                SummaryMetric(title: "Skipped", value: skipped, color: .orange)
                SummaryMetric(title: "Issues", value: failed, color: .red)
            }

            HStack {
                Button {
                    openOutputDirectory()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                }
                .help("Reveal the output folder in Finder (⇧⌘O)")

                Spacer()

                Button {
                    downloadAnother()
                } label: {
                    Label("Download Another", systemImage: "arrow.clockwise")
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }
}

private struct CancelledScreen: View {
    let openOutputDirectory: () -> Void
    let downloadAnother: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                StatusView(statusText: "Cancelled", isRunning: false)

                Text("Download cancelled")
                    .font(.largeTitle.weight(.semibold))
                    .textSelection(.disabled)

                Text("Any tracks that already finished are saved in your output folder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button {
                    openOutputDirectory()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                }

                Spacer()

                Button {
                    downloadAnother()
                } label: {
                    Label("Start Another", systemImage: "arrow.clockwise")
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }
}

private struct HeaderView: View {
    var body: some View {
        HStack(spacing: 16) {
            ArtworkShowcaseView(artworkURL: nil)
                .accessibilityHidden(true)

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
    var size: CGFloat = 82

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
        }
        .frame(width: size, height: size)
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
    @Binding var bitrate: Bitrate
    @Binding var outputFormat: AudioFormat
    let outputDirectory: URL
    let validationHint: String?
    let isQueryFocused: FocusState<Bool>.Binding
    let chooseOutputDirectory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "link")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)

                    TextField("Spotify URL or search", text: $query, axis: .vertical)
                        .lineLimit(3...6)
                        .font(.title3)
                        .textFieldStyle(.plain)
                        .focused(isQueryFocused)
                        .accessibilityLabel("Spotify URL or search query")
                }
                .padding(18)
                .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isQueryFocused.wrappedValue ? Color.accentColor : Color.primary.opacity(0.12),
                            lineWidth: isQueryFocused.wrappedValue ? 2 : 1
                        )
                }

                if let validationHint {
                    Label(validationHint, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.leading, 4)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                Picker("Format", selection: $outputFormat) {
                    ForEach(AudioFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .pickerStyle(.menu)
                .help("Output audio format")

                Picker("Quality", selection: $bitrate) {
                    ForEach(Bitrate.allCases) { bitrate in
                        Text(bitrate.title).tag(bitrate)
                    }
                }
                .pickerStyle(.menu)
                .help("Audio bitrate")

                Divider()
                    .frame(height: 20)

                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(Color.accentColor)

                    Text(outputDirectory.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(outputDirectory.path)

                    Spacer(minLength: 12)

                    Button("Choose…") {
                        chooseOutputDirectory()
                    }
                    .help("Pick the folder downloads are saved to")
                }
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(statusText)")
    }
}

private struct DownloadArtworkGrid: View {
    let downloads: [DownloadProgressItem]
    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 12)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Queue")
                    .font(.headline)
                Spacer()
                if !downloads.isEmpty {
                    Text("\(downloads.count) tracked")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if downloads.isEmpty {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.quaternary)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 150)
                            .overlay {
                                Image(systemName: "music.note")
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(downloads) { download in
                        DownloadTile(download: download)
                    }
                }
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
    }
}

private struct DownloadTile: View {
    let download: DownloadProgressItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary)

                if let coverURL = download.coverURL {
                    AsyncImage(url: coverURL) { phase in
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

                Text(download.status)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .padding(8)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 150)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(download.name)
                .font(.caption)
                .lineLimit(1)
                .help(download.name)

            ProgressView(value: download.progress)
                .progressViewStyle(.linear)
                .accessibilityLabel("\(download.name) progress")
                .accessibilityValue("\(Int(download.progress * 100)) percent, \(download.status)")
        }
    }
}

private struct SummaryMetric: View {
    let title: String
    let value: Int
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value, format: .number)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
}

struct SpotDLSettingsView: View {
    @ObservedObject var viewModel: DownloadViewModel

    var body: some View {
        Form {
            Section("Output") {
                Picker("Format", selection: $viewModel.outputFormat) {
                    ForEach(AudioFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .disabled(viewModel.isRunning)

                Picker("Quality", selection: $viewModel.bitrate) {
                    ForEach(Bitrate.allCases) { bitrate in
                        Text(bitrate.title).tag(bitrate)
                    }
                }
                .disabled(viewModel.isRunning)

                Toggle("Skip existing files", isOn: $viewModel.skipExistingFiles)
                    .disabled(viewModel.isRunning)

                Toggle("Use simple logs", isOn: $viewModel.simpleLogs)
                    .disabled(viewModel.isRunning)
                    .help("Less verbose terminal output from spotDL")

                Toggle("Show details section", isOn: $viewModel.showDetails)
                    .help("Display the live log pane during downloads")

                TextField("Filename template", text: $viewModel.outputTemplate)
                    .textFieldStyle(.roundedBorder)
                    .disabled(viewModel.isRunning)
                    .help("spotDL template tokens, e.g. {artists} - {title}.{output-ext}")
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
                        .help(viewModel.projectRoot.path)
                }

                HStack {
                    Button {
                        viewModel.installDependencies()
                    } label: {
                        Label("Install Python Dependencies", systemImage: "shippingbox")
                    }
                    .disabled(viewModel.isRunning)
                    .help("Create a .venv in the project root and install spotDL")

                    if viewModel.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                Button {
                    viewModel.installFFmpeg()
                } label: {
                    Label("Install FFmpeg", systemImage: "wrench.and.screwdriver")
                }
                .disabled(viewModel.isRunning)
                .help("Run spotDL’s built-in FFmpeg installer")

                if viewModel.isRunning {
                    Label("Running: \(viewModel.statusText)", systemImage: "hourglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 480, height: 460)
    }
}

private struct LogPane: View {
    let logText: String
    let copyLog: () -> Void
    let clearLog: () -> Void

    @State private var autoFollow = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle("Follow output", isOn: $autoFollow)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Spacer()

                Button {
                    copyLog()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
                .disabled(logText.isEmpty)
                .help("Copy log to clipboard")

                Button {
                    clearLog()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .controlSize(.small)
                .disabled(logText.isEmpty)
                .help("Clear the log buffer")
            }
            .padding(.horizontal, 4)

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
                    guard autoFollow else { return }
                    withAnimation(.linear(duration: 0.1)) {
                        proxy.scrollTo("log-bottom", anchor: .bottom)
                    }
                }
            }
        }
    }
}
