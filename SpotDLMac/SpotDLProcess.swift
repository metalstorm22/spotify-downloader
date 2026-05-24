import Foundation

struct SpotDLCommand {
    let executableURL: URL
    let prefixArguments: [String]

    func displayCommand(arguments: [String]) -> String {
        ([executableURL.lastPathComponent] + prefixArguments + arguments)
            .map(shellQuoted)
            .joined(separator: " ")
    }

    static func resolve(preference: RunnerPreference, projectRoot: URL) throws -> SpotDLCommand {
        switch preference {
        case .automatic:
            if let projectPython = projectPython(projectRoot: projectRoot), canImportSpotDLDependencies(python: projectPython) {
                return SpotDLCommand(executableURL: projectPython, prefixArguments: ["-m", "spotdl"])
            }

            if let uv = findExecutable(named: "uv") {
                return SpotDLCommand(executableURL: uv, prefixArguments: ["run", "spotdl"])
            }

            if let python = findExecutable(named: "python3"), canImportSpotDLDependencies(python: python) {
                return SpotDLCommand(executableURL: python, prefixArguments: ["-m", "spotdl"])
            }

            throw SpotDLError.missingRunner
        case .projectVenv:
            guard let python = projectPython(projectRoot: projectRoot) else {
                throw SpotDLError.executableNotFound(".venv/bin/python")
            }
            guard canImportSpotDLDependencies(python: python) else {
                throw SpotDLError.missingPythonDependencies
            }
            return SpotDLCommand(executableURL: python, prefixArguments: ["-m", "spotdl"])
        case .uv:
            guard let uv = findExecutable(named: "uv") else {
                throw SpotDLError.executableNotFound("uv")
            }
            return SpotDLCommand(executableURL: uv, prefixArguments: ["run", "spotdl"])
        case .python3:
            guard let python = findExecutable(named: "python3") else {
                throw SpotDLError.executableNotFound("python3")
            }
            guard canImportSpotDLDependencies(python: python) else {
                throw SpotDLError.missingPythonDependencies
            }
            return SpotDLCommand(executableURL: python, prefixArguments: ["-m", "spotdl"])
        }
    }

    static func dependencyInstaller(projectRoot: URL) -> SpotDLCommand {
        let script = """
        python3 -m venv .venv
        .venv/bin/python -m pip install --upgrade pip
        .venv/bin/python -m pip install -e .
        """

        return SpotDLCommand(executableURL: URL(fileURLWithPath: "/bin/zsh"), prefixArguments: ["-lc", script])
    }

    private static func findExecutable(named name: String) -> URL? {
        let paths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]

        for path in paths {
            let url = URL(fileURLWithPath: path).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }

        return nil
    }

    private static func projectPython(projectRoot: URL) -> URL? {
        let python = projectRoot.appendingPathComponent(".venv/bin/python")
        return FileManager.default.isExecutableFile(atPath: python.path) ? python : nil
    }

    private static func canImportSpotDLDependencies(python: URL) -> Bool {
        let process = Process()
        process.executableURL = python
        process.arguments = ["-c", "import yt_dlp, spotipy, fastapi"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func shellQuoted(_ value: String) -> String {
        if value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
            return value
        }

        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

final class SpotDLProcess {
    var onOutput: ((String) -> Void)?
    var onTermination: ((Int32) -> Void)?

    private static let outputFlushInterval: TimeInterval = 0.1

    private let command: SpotDLCommand
    private let arguments: [String]
    private let workingDirectory: URL
    private let environmentOverrides: [String: String]
    private let process = Process()
    private let outputPipe = Pipe()
    private let outputQueue = DispatchQueue(label: "app.spotdl.process-output")
    private var pendingOutput = ""
    private var isOutputFlushScheduled = false

    init(
        command: SpotDLCommand,
        arguments: [String],
        workingDirectory: URL,
        environmentOverrides: [String: String] = [:]
    ) {
        self.command = command
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environmentOverrides = environmentOverrides
    }

    func start() throws {
        process.executableURL = command.executableURL
        process.arguments = command.prefixArguments + arguments
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        process.environment = environment()

        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            self?.enqueueOutput(text)
        }

        process.terminationHandler = { [weak self] process in
            guard let self else { return }

            self.outputPipe.fileHandleForReading.readabilityHandler = nil
            let remainingData = self.outputPipe.fileHandleForReading.availableData
            if !remainingData.isEmpty, let text = String(data: remainingData, encoding: .utf8) {
                self.enqueueOutput(text)
            }

            self.flushOutput {
                self.onTermination?(process.terminationStatus)
            }
        }

        try process.run()
    }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
    }

    private func enqueueOutput(_ text: String) {
        outputQueue.async { [weak self] in
            guard let self else { return }

            self.pendingOutput += text

            guard !self.isOutputFlushScheduled else { return }
            self.isOutputFlushScheduled = true

            self.outputQueue.asyncAfter(deadline: .now() + Self.outputFlushInterval) { [weak self] in
                self?.flushOutput()
            }
        }
    }

    private func flushOutput(completion: (() -> Void)? = nil) {
        outputQueue.async { [weak self] in
            guard let self else {
                completion?()
                return
            }

            let text = self.pendingOutput
            self.pendingOutput = ""
            self.isOutputFlushScheduled = false

            if !text.isEmpty {
                self.onOutput?(text)
            }

            completion?()
        }
    }

    private func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ].joined(separator: ":")
        environment["PATH"] = [extraPaths, environment["PATH"]].compactMap { $0 }.joined(separator: ":")
        environment["PYTHONUNBUFFERED"] = "1"
        environmentOverrides.forEach { key, value in
            environment[key] = value
        }
        return environment
    }
}

enum SpotDLError: LocalizedError {
    case missingRunner
    case missingPythonDependencies
    case executableNotFound(String)

    var errorDescription: String? {
        switch self {
        case .missingRunner:
            return "Could not find a usable spotDL Python environment. Install uv, or use Settings > Install Python Dependencies to create a local .venv."
        case .missingPythonDependencies:
            return "This Python runner is missing spotDL dependencies such as yt-dlp. Use Settings > Install Python Dependencies, or select a runner with the project dependencies installed."
        case .executableNotFound(let name):
            return "Could not find \(name)."
        }
    }
}
