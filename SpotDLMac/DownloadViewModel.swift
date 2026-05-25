import AppKit
import Foundation

@MainActor
final class DownloadViewModel: ObservableObject {
    @Published var query = ""
    @Published var outputDirectory: URL
    @Published var outputFormat: AudioFormat = .mp3
    @Published var bitrate: Bitrate = .kbps128
    @Published var skipExistingFiles = true
    @Published var simpleLogs = true
    @Published var runnerPreference: RunnerPreference = .automatic
    @Published var outputTemplate = "{artists} - {title}.{output-ext}"
    @Published var logText = ""
    @Published var statusText = "Ready"
    @Published var alertMessage = ""
    @Published var isShowingAlert = false
    @Published private(set) var progressFraction: Double?
    @Published private(set) var progressSummary = ""
    @Published private(set) var currentDownloads: [DownloadProgressItem] = []
    @Published private(set) var currentArtworkURL: URL?
    @Published private(set) var isRunning = false

    private static let maxLogCharacters = 24_000
    private static let progressUpdateInterval: UInt64 = 150_000_000

    let projectRoot: URL

    private var process: SpotDLProcess?
    private var outputBuffer = ""
    private var progressItems: [String: DownloadProgressItem] = [:]
    private var pendingProgressPayload: SpotDLProgressPayload?
    private var progressUpdateTask: Task<Void, Never>?

    var canStartDownload: Bool {
        !isRunning && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init() {
        projectRoot = Self.findProjectRoot()
        outputDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spotDL", isDirectory: true)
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
        process?.terminate()
        appendLog("\nCancelled.\n")
        finishRun(status: "Cancelled")
    }

    private func runSpotDL(arguments: [String], status: String, tracksProgress: Bool = false) {
        createOutputDirectoryIfNeeded()
        beginRun(status: status, tracksProgress: tracksProgress)

        do {
            let command = try SpotDLCommand.resolve(preference: runnerPreference, projectRoot: projectRoot)
            try startProcess(command: command, arguments: arguments, tracksProgress: tracksProgress)
        } catch {
            finishRun(status: "Failed")
            showAlert(error.localizedDescription)
        }
    }

    private func runCommand(command: SpotDLCommand, arguments: [String], status: String) {
        beginRun(status: status, tracksProgress: false)

        do {
            try startProcess(command: command, arguments: arguments, tracksProgress: false)
        } catch {
            finishRun(status: "Failed")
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
                self?.finishRun(status: status == 0 ? "Finished" : "Failed with exit code \(status)")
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
        isRunning = true
        outputBuffer = ""
        progressItems = [:]
        pendingProgressPayload = nil
        progressUpdateTask?.cancel()
        progressUpdateTask = nil
        currentDownloads = []
        currentArtworkURL = nil
        progressSummary = tracksProgress ? "Preparing downloads" : ""
        progressFraction = tracksProgress ? 0 : nil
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
        pendingProgressPayload = payload

        if payload.songProgress >= 100 || payload.songStatus == "Error" || payload.songStatus == "Skipped" {
            flushPendingProgressUpdate()
            return
        }

        guard progressUpdateTask == nil else { return }

        progressUpdateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.progressUpdateInterval)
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
            progressItems.removeValue(forKey: identifier)
        } else {
            progressItems[identifier] = item
        }

        currentDownloads = progressItems.values.sorted { lhs, rhs in
            lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func appendLog(_ text: String) {
        guard !text.isEmpty else { return }

        if logText.count + text.count <= Self.maxLogCharacters {
            logText += text
            return
        }

        logText = String((logText + text).suffix(Self.maxLogCharacters))
    }

    private func finishRun(status: String) {
        flushPendingProgressUpdate()

        if !outputBuffer.isEmpty {
            appendLog(outputBuffer)
            outputBuffer = ""
        }
        if status == "Finished", progressFraction != nil {
            progressFraction = 1
            progressSummary = "Complete"
            currentDownloads = []
            progressItems = [:]
        }
        statusText = status
        isRunning = false
        process = nil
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
}

enum Bitrate: String, CaseIterable, Identifiable {
    case auto
    case kbps128 = "128k"
    case kbps192 = "192k"
    case kbps256 = "256k"
    case kbps320 = "320k"
    case disable

    var id: String { rawValue }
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
