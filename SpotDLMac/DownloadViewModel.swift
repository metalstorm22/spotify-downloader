import AppKit
import Foundation

@MainActor
final class DownloadViewModel: ObservableObject {
    enum RunState: Equatable {
        case idle
        case running
        case cancelling
        case cancelled
        case completed
        case failed(String)
    }

    @Published var query = ""
    @Published var outputDirectory: URL {
        didSet { UserDefaults.standard.set(outputDirectory.path, forKey: Keys.outputDirectory) }
    }
    @Published var outputFormat: AudioFormat {
        didSet { UserDefaults.standard.set(outputFormat.rawValue, forKey: Keys.outputFormat) }
    }
    @Published var bitrate: Bitrate {
        didSet { UserDefaults.standard.set(bitrate.rawValue, forKey: Keys.bitrate) }
    }
    @Published var skipExistingFiles: Bool {
        didSet { UserDefaults.standard.set(skipExistingFiles, forKey: Keys.skipExisting) }
    }
    @Published var simpleLogs: Bool {
        didSet { UserDefaults.standard.set(simpleLogs, forKey: Keys.simpleLogs) }
    }
    @Published var showDetails: Bool {
        didSet { UserDefaults.standard.set(showDetails, forKey: Keys.showDetails) }
    }
    @Published var runnerPreference: RunnerPreference {
        didSet { UserDefaults.standard.set(runnerPreference.rawValue, forKey: Keys.runner) }
    }
    @Published var outputTemplate: String {
        didSet { UserDefaults.standard.set(outputTemplate, forKey: Keys.outputTemplate) }
    }
    @Published var logText = ""
    @Published var statusText = "Ready"
    @Published var alertMessage = ""
    @Published var isShowingAlert = false
    @Published private(set) var progressFraction: Double?
    @Published private(set) var progressSummary = ""
    @Published private(set) var currentDownloads: [DownloadProgressItem] = []
    @Published private(set) var currentArtworkURL: URL?
    @Published private(set) var runState: RunState = .idle
    @Published private(set) var reportDownloaded = 0
    @Published private(set) var reportSkipped = 0
    @Published private(set) var reportFailed = 0

    private enum Keys {
        static let outputDirectory = "spotdl.outputDirectory"
        static let outputFormat = "spotdl.outputFormat"
        static let bitrate = "spotdl.bitrate"
        static let skipExisting = "spotdl.skipExisting"
        static let simpleLogs = "spotdl.simpleLogs"
        static let showDetails = "spotdl.showDetails"
        static let runner = "spotdl.runner"
        static let outputTemplate = "spotdl.outputTemplate"
    }

    private static let maxLogCharacters = 24_000
    private static let progressUpdateInterval: UInt64 = 150_000_000

    let projectRoot: URL

    private var process: SpotDLProcess?
    private var outputBuffer = ""
    private var progressItems: [String: DownloadProgressItem] = [:]
    private var progressItemOrder: [String] = []
    private var reportedFinishedIDs = Set<String>()
    private var pendingProgressPayload: SpotDLProgressPayload?
    private var progressUpdateTask: Task<Void, Never>?
    private var lastRunTrackedProgress = false

    var isRunning: Bool { runState == .running || runState == .cancelling }

    var canStartDownload: Bool {
        !isRunning && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canCancel: Bool { runState == .running }

    var reportTotal: Int {
        reportDownloaded + reportSkipped + reportFailed
    }

    var queryValidationHint: String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") && !trimmed.contains("spotify") {
            return "That doesn’t look like a Spotify link. spotDL accepts Spotify URLs or search queries."
        }
        return nil
    }

    var windowTitle: String {
        switch runState {
        case .idle:
            return "spotDL"
        case .running:
            if !progressSummary.isEmpty {
                return "spotDL — \(progressSummary)"
            }
            return "spotDL — Downloading"
        case .cancelling:
            return "spotDL — Cancelling…"
        case .cancelled:
            return "spotDL — Cancelled"
        case .completed:
            return "spotDL — Done"
        case .failed:
            return "spotDL — Failed"
        }
    }

    init() {
        projectRoot = Self.findProjectRoot()
        let defaults = UserDefaults.standard

        if let path = defaults.string(forKey: Keys.outputDirectory) {
            outputDirectory = URL(fileURLWithPath: path)
        } else {
            outputDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("spotDL", isDirectory: true)
        }

        outputFormat = defaults.string(forKey: Keys.outputFormat)
            .flatMap(AudioFormat.init(rawValue:)) ?? .mp3
        bitrate = defaults.string(forKey: Keys.bitrate)
            .flatMap(Bitrate.init(rawValue:)) ?? .auto
        skipExistingFiles = defaults.object(forKey: Keys.skipExisting) as? Bool ?? true
        simpleLogs = defaults.object(forKey: Keys.simpleLogs) as? Bool ?? true
        showDetails = defaults.object(forKey: Keys.showDetails) as? Bool ?? false
        runnerPreference = defaults.string(forKey: Keys.runner)
            .flatMap(RunnerPreference.init(rawValue:)) ?? .automatic
        outputTemplate = defaults.string(forKey: Keys.outputTemplate) ?? "{artists} - {title}.{output-ext}"
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = outputDirectory
        panel.prompt = "Choose"

        if panel.runModal() == .OK, let url = panel.url {
            outputDirectory = url
        }
    }

    func openOutputDirectory() {
        createOutputDirectoryIfNeeded()
        NSWorkspace.shared.open(outputDirectory)
    }

    func clearLog() {
        logText = ""
    }

    func copyLogToClipboard() {
        guard !logText.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(logText, forType: .string)
    }

    func prepareAnotherDownload() {
        query = ""
        resetRunState()
        runState = .idle
    }

    func startDownload() {
        guard canStartDownload else { return }
        runSpotDL(arguments: downloadArguments(), status: "Downloading", tracksProgress: true)
    }

    func installFFmpeg() {
        runSpotDL(arguments: ["--download-ffmpeg"], status: "Installing FFmpeg")
    }

    func installDependencies() {
        runCommand(
            command: .dependencyInstaller(projectRoot: projectRoot),
            arguments: [],
            status: "Installing Python dependencies"
        )
    }

    func cancel() {
        guard runState == .running else { return }
        runState = .cancelling
        statusText = "Cancelling…"
        progressUpdateTask?.cancel()
        progressUpdateTask = nil
        process?.terminate()
        appendLog("\nCancelled.\n")
    }

    private func runSpotDL(arguments: [String], status: String, tracksProgress: Bool = false) {
        createOutputDirectoryIfNeeded()
        beginRun(status: status, tracksProgress: tracksProgress)

        do {
            let command = try SpotDLCommand.resolve(preference: runnerPreference, projectRoot: projectRoot)
            try startProcess(command: command, arguments: arguments, tracksProgress: tracksProgress)
        } catch {
            finishRun(status: "Failed", terminationCode: -1, error: error.localizedDescription)
            showAlert(error.localizedDescription)
        }
    }

    private func runCommand(command: SpotDLCommand, arguments: [String], status: String) {
        beginRun(status: status, tracksProgress: false)

        do {
            try startProcess(command: command, arguments: arguments, tracksProgress: false)
        } catch {
            finishRun(status: "Failed", terminationCode: -1, error: error.localizedDescription)
            showAlert(error.localizedDescription)
        }
    }

    private func startProcess(command: SpotDLCommand, arguments: [String], tracksProgress: Bool) throws {
        appendLog("$ \(command.displayCommand(arguments: arguments))\n\n")

        let process = SpotDLProcess(
            command: command,
            arguments: arguments,
            workingDirectory: projectRoot,
            environmentOverrides: tracksProgress ? ["SPOTDL_PROGRESS_JSON": "1"] : [:]
        )
        self.process = process

        process.onOutput = { [weak self] text in
            Task { @MainActor in
                self?.handleProcessOutput(text)
            }
        }

        process.onTermination = { [weak self] status in
            Task { @MainActor in
                self?.finishRun(
                    status: status == 0 ? "Finished" : "Failed with exit code \(status)",
                    terminationCode: status,
                    error: nil
                )
            }
        }

        try process.start()
    }

    private func downloadArguments() -> [String] {
        var arguments = [
            "download",
            query.trimmingCharacters(in: .whitespacesAndNewlines),
            "--output",
            outputDirectory.appendingPathComponent(outputTemplate).path,
            "--format",
            outputFormat.rawValue,
            "--bitrate",
            bitrate.rawValue,
            "--overwrite",
            skipExistingFiles ? "skip" : "force",
        ]

        if simpleLogs {
            arguments.append("--simple-tui")
        }

        return arguments
    }

    private func beginRun(status: String, tracksProgress: Bool) {
        logText = ""
        statusText = status
        runState = .running
        lastRunTrackedProgress = tracksProgress
        outputBuffer = ""
        progressItems = [:]
        progressItemOrder = []
        reportedFinishedIDs = []
        pendingProgressPayload = nil
        progressUpdateTask?.cancel()
        progressUpdateTask = nil
        currentDownloads = []
        currentArtworkURL = nil
        reportDownloaded = 0
        reportSkipped = 0
        reportFailed = 0
        progressSummary = tracksProgress ? "Preparing downloads" : ""
        progressFraction = tracksProgress ? 0 : nil
    }

    private func resetRunState() {
        progressFraction = nil
        progressSummary = ""
        currentDownloads = []
        currentArtworkURL = nil
        reportDownloaded = 0
        reportSkipped = 0
        reportFailed = 0
        progressItems = [:]
        progressItemOrder = []
        reportedFinishedIDs = []
    }

    private func handleProcessOutput(_ text: String) {
        outputBuffer += text

        let hasTrailingNewline = outputBuffer.hasSuffix("\n")
        var lines = outputBuffer
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        if hasTrailingNewline {
            outputBuffer = ""
            if lines.last == "" {
                lines.removeLast()
            }
        } else {
            outputBuffer = lines.popLast() ?? ""
        }

        var logChunk = ""
        for line in lines {
            handleProcessOutputLine(line, logChunk: &logChunk)
        }

        if !logChunk.isEmpty {
            appendLog(logChunk)
        }
    }

    private func handleProcessOutputLine(_ line: String, logChunk: inout String) {
        let progressPrefix = "SPOTDL_PROGRESS "
        guard line.hasPrefix(progressPrefix) else {
            logChunk += line + "\n"
            return
        }

        let payloadText = String(line.dropFirst(progressPrefix.count))
        guard let data = payloadText.data(using: .utf8),
              let payload = try? JSONDecoder().decode(SpotDLProgressPayload.self, from: data)
        else {
            return
        }

        scheduleProgressUpdate(payload)
    }

    private func scheduleProgressUpdate(_ payload: SpotDLProgressPayload) {
        guard runState == .running else { return }
        pendingProgressPayload = payload

        if payload.songProgress >= 100 || payload.songStatus == "Error" || payload.songStatus == "Skipped" {
            flushPendingProgressUpdate()
            return
        }

        guard progressUpdateTask == nil else { return }

        progressUpdateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.progressUpdateInterval)
            guard !Task.isCancelled else { return }
            self?.flushPendingProgressUpdate()
        }
    }

    private func flushPendingProgressUpdate() {
        progressUpdateTask?.cancel()
        progressUpdateTask = nil

        guard let payload = pendingProgressPayload else { return }
        pendingProgressPayload = nil
        updateProgress(with: payload)
    }

    private func updateProgress(with payload: SpotDLProgressPayload) {
        guard runState == .running else { return }

        let overallProgress = payload.overallProgress.clamped(to: 0...100)
        progressFraction = Double(overallProgress) / 100

        let completed = payload.overallCompleted
        let count = payload.songCount
        if count > 1 {
            progressSummary = "\(completed)/\(count) complete"
        } else {
            progressSummary = payload.songStatus
        }

        let identifier = payload.songURL ?? payload.songName
        let coverURL = payload.coverURL.flatMap(URL.init(string:))
        let item = DownloadProgressItem(
            id: identifier,
            name: payload.songName,
            coverURL: coverURL,
            progress: Double(payload.songProgress.clamped(to: 0...100)) / 100,
            status: payload.songStatus
        )

        if let coverURL {
            currentArtworkURL = coverURL
        }

        if item.isFinished {
            recordFinishedItem(identifier: identifier, status: item.status)
        }

        let isNew = progressItems[identifier] == nil
        progressItems[identifier] = item
        if isNew {
            progressItemOrder.append(identifier)
        }

        currentDownloads = progressItemOrder.compactMap { progressItems[$0] }
    }

    private func appendLog(_ text: String) {
        guard !text.isEmpty else { return }

        let combined = logText + text
        if combined.count <= Self.maxLogCharacters {
            logText = combined
            return
        }

        let cut = combined.suffix(Self.maxLogCharacters)
        if let firstNewline = cut.firstIndex(of: "\n") {
            logText = String(cut[cut.index(after: firstNewline)...])
        } else {
            logText = String(cut)
        }
    }

    private func finishRun(status: String, terminationCode: Int32, error: String?) {
        flushPendingProgressUpdate()
        progressUpdateTask?.cancel()
        progressUpdateTask = nil

        if !outputBuffer.isEmpty {
            appendLog(outputBuffer)
            outputBuffer = ""
        }

        let previousState = runState

        switch previousState {
        case .cancelling:
            runState = .cancelled
            statusText = "Cancelled"
            progressSummary = "Cancelled"
        case .running:
            if terminationCode == 0 {
                if lastRunTrackedProgress, progressFraction != nil {
                    progressFraction = 1
                    progressSummary = "Complete"
                }
                statusText = "Finished"
                runState = .completed
            } else {
                statusText = status
                runState = .failed(error ?? status)
                showDetails = true
            }
        default:
            statusText = status
        }

        process = nil
    }

    private func recordFinishedItem(identifier: String, status: String) {
        guard !reportedFinishedIDs.contains(identifier) else { return }
        reportedFinishedIDs.insert(identifier)

        switch status {
        case "Done":
            reportDownloaded += 1
        case "Skipped":
            reportSkipped += 1
        case "Error":
            reportFailed += 1
        default:
            break
        }
    }

    private func showAlert(_ message: String) {
        alertMessage = message
        isShowingAlert = true
    }

    private func createOutputDirectoryIfNeeded() {
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            showAlert("Could not create output folder: \(error.localizedDescription)")
        }
    }

    private static func findProjectRoot() -> URL {
        if let configuredRoot = Bundle.main.object(forInfoDictionaryKey: "SpotDLProjectRoot") as? String {
            let url = URL(fileURLWithPath: configuredRoot)
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("pyproject.toml").path) {
                return url
            }
        }

        var url = Bundle.main.bundleURL

        for _ in 0..<8 {
            let candidate = url.appendingPathComponent("pyproject.toml")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return url
            }
            url.deleteLastPathComponent()
        }

        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }
}

struct DownloadProgressItem: Identifiable, Equatable {
    let id: String
    let name: String
    let coverURL: URL?
    let progress: Double
    let status: String

    var isFinished: Bool {
        progress >= 1 || status == "Done" || status == "Skipped" || status == "Error"
    }
}

private struct SpotDLProgressPayload: Decodable {
    let songURL: String?
    let songName: String
    let coverURL: String?
    let songProgress: Int
    let songStatus: String
    let overallProgress: Int
    let overallCompleted: Int
    let songCount: Int

    enum CodingKeys: String, CodingKey {
        case songURL = "song_url"
        case songName = "song_name"
        case coverURL = "cover_url"
        case songProgress = "song_progress"
        case songStatus = "song_status"
        case overallProgress = "overall_progress"
        case overallCompleted = "overall_completed"
        case songCount = "song_count"
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

enum AudioFormat: String, CaseIterable, Identifiable {
    case mp3
    case m4a
    case opus
    case flac
    case wav

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mp3: return "MP3"
        case .m4a: return "M4A (AAC)"
        case .opus: return "Opus"
        case .flac: return "FLAC (lossless)"
        case .wav: return "WAV (lossless)"
        }
    }
}

enum Bitrate: String, CaseIterable, Identifiable {
    case auto
    case kbps128 = "128k"
    case kbps192 = "192k"
    case kbps256 = "256k"
    case kbps320 = "320k"
    case disable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .kbps128: return "128 kbps"
        case .kbps192: return "192 kbps"
        case .kbps256: return "256 kbps"
        case .kbps320: return "320 kbps"
        case .disable: return "Source quality"
        }
    }
}

enum RunnerPreference: String, CaseIterable, Identifiable {
    case automatic
    case projectVenv
    case uv
    case python3

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic:
            return "Automatic"
        case .projectVenv:
            return ".venv"
        case .uv:
            return "uv"
        case .python3:
            return "python3"
        }
    }
}
