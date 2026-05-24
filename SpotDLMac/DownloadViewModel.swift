import AppKit
import Foundation

@MainActor
final class DownloadViewModel: ObservableObject {
    @Published var selectedSection: AppSection? = .download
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
    @Published private(set) var isRunning = false

    let projectRoot: URL

    private var process: SpotDLProcess?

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
        runSpotDL(arguments: downloadArguments(), status: "Downloading")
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

    private func runSpotDL(arguments: [String], status: String) {
        createOutputDirectoryIfNeeded()
        logText = ""
        statusText = status
        isRunning = true

        do {
            let command = try SpotDLCommand.resolve(preference: runnerPreference, projectRoot: projectRoot)
            try startProcess(command: command, arguments: arguments)
        } catch {
            finishRun(status: "Failed")
            showAlert(error.localizedDescription)
        }
    }

    private func runCommand(command: SpotDLCommand, arguments: [String], status: String) {
        logText = ""
        statusText = status
        isRunning = true

        do {
            try startProcess(command: command, arguments: arguments)
        } catch {
            finishRun(status: "Failed")
            showAlert(error.localizedDescription)
        }
    }

    private func startProcess(command: SpotDLCommand, arguments: [String]) throws {
        appendLog("$ \(command.displayCommand(arguments: arguments))\n\n")

        let process = SpotDLProcess(
            command: command,
            arguments: arguments,
            workingDirectory: projectRoot
        )
        self.process = process

        process.onOutput = { [weak self] text in
            Task { @MainActor in
                self?.appendLog(text)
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

    private func appendLog(_ text: String) {
        logText += text
    }

    private func finishRun(status: String) {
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
