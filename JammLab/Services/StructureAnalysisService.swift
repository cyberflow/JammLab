import Foundation
import Darwin

struct StructureAnalysisOutput: Sendable {
    var resultData: Data
    var artifactDirectory: URL
}

protocol StructureAnalyzing: Sendable {
    func analyze(audioURL: URL, stems: StemCacheMetadata?, progress: @escaping @Sendable (String) -> Void) async throws -> StructureAnalysisOutput
}

enum StructureWorkerError: LocalizedError {
    case missingHelper
    case busy
    case failed(String)
    case invalidCompletion

    var errorDescription: String? {
        switch self {
        case .missingHelper: return "The bundled music structure worker is missing. Rebuild or reinstall JammLab with JammLabStructureHelper."
        case .busy: return "Music structure analysis is already running."
        case .failed(let reason): return "Music structure worker failed: \(reason)"
        case .invalidCompletion: return "The structure worker returned an incomplete or incompatible result. Rebuild or reinstall JammLab."
        }
    }
}

/// Separate MLX runtime; follows the existing staged-file job convention without changing StemJobs.
actor StructureAnalysisService: StructureAnalyzing {
    static let protocolVersion = 2
    private let executableURL: URL
    private let storageRoot: URL
    private let executableArguments: [String]
    private var running = false

    init(executableURL: URL? = nil, storageRoot: URL? = nil, executableArguments: [String] = []) {
        self.executableArguments = executableArguments
        self.executableURL = executableURL ?? Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/JammLabStructureHelper/JammLabStructureHelper")
        self.storageRoot = storageRoot ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JammLab", isDirectory: true)
    }

    func analyze(audioURL: URL, stems: StemCacheMetadata?, progress: @escaping @Sendable (String) -> Void) async throws -> StructureAnalysisOutput {
        guard !running else { throw StructureWorkerError.busy }
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else { throw StructureWorkerError.missingHelper }
        running = true
        defer { running = false }
        let id = UUID().uuidString
        let job = storageRoot.appendingPathComponent("StructureJobs/v2/\(id)", isDirectory: true)
        let published = storageRoot.appendingPathComponent("StructureResults/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: job, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: job) }
        let process = Process()
        var outputPublished = false
        do {
            try Task.checkCancellation()
            progress("Preparing audio")
            let stagedAudio = job.appendingPathComponent("audio.\(audioURL.pathExtension.lowercased())")
            try copyInput(audioURL, to: stagedAudio)
            var stemsPath: String?
            if let stems, try Self.canReuse(stems, for: audioURL) {
                let directory = job.appendingPathComponent("stems", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                for stem in stems.stems {
                    try copyInput(stem.url, to: directory.appendingPathComponent(stem.type.canonicalStemFilename))
                }
                try JSONEncoder().encode(stems).write(to: directory.appendingPathComponent("metadata.json"), options: .atomic)
                stemsPath = "stems"
            }
            let request = Request(protocolVersion: Self.protocolVersion, jobID: id,
                                  audioRelativePath: stagedAudio.lastPathComponent, stemsRelativeDirectory: stemsPath)
            try JSONEncoder().encode(request).write(to: job.appendingPathComponent("request.json"), options: .atomic)
            let logURL = job.appendingPathComponent("worker.log")
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            let log = try FileHandle(forWritingTo: logURL)
            defer { try? log.close() }
            process.executableURL = executableURL
            process.arguments = executableArguments + ["--job", job.path]
            process.currentDirectoryURL = job
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": job.path, "TMPDIR": job.path,
                                   "PYTHONNOUSERSITE": "1", "PYTHONUNBUFFERED": "1", "HF_HUB_OFFLINE": "1"]
            process.standardOutput = log
            process.standardError = log
            try Task.checkCancellation()
            try process.run()
            let deadline = Date().addingTimeInterval(30 * 60)
            var lastMessage: String?
            while process.isRunning {
                try Task.checkCancellation()
                guard Date() < deadline else { throw StructureWorkerError.failed("Analysis timed out after 30 minutes.") }
                if let status = try? read(Status.self, from: job.appendingPathComponent("status.json")),
                   status.protocolVersion == Self.protocolVersion, status.jobID == id, status.message != lastMessage {
                    progress(status.message)
                    lastMessage = status.message
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            try Task.checkCancellation()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                let status = try? read(Status.self, from: job.appendingPathComponent("status.json"))
                throw StructureWorkerError.failed(status?.message ?? logTail(logURL))
            }
            let status = try read(Status.self, from: job.appendingPathComponent("status.json"))
            let result = try read(Completion.self, from: job.appendingPathComponent("result.json"))
            guard status.protocolVersion == Self.protocolVersion, result.protocolVersion == Self.protocolVersion,
                  status.jobID == id, result.jobID == id, status.phase == "completed",
                  result.resultRelativePath == "output/result.json" else { throw StructureWorkerError.invalidCompletion }
            let output = job.appendingPathComponent("output", isDirectory: true)
            for name in ["result.json", "raw_result.json", "artifacts.json", "metrics.json", "embeddings.npy"] {
                let file = output.appendingPathComponent(name)
                guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true,
                      file.resolvingSymlinksInPath().path.hasPrefix(job.resolvingSymlinksInPath().path + "/") else {
                    throw StructureWorkerError.invalidCompletion
                }
            }
            let data = try Data(contentsOf: output.appendingPathComponent("result.json"))
            // Worker v2 promises grouping; standalone legacy import permits its absence.
            guard (try? JSONDecoder().decode(GroupedResultHeader.self, from: data)) != nil else {
                throw StructureWorkerError.invalidCompletion
            }
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: published.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: output, to: published)
            outputPublished = true
            try Task.checkCancellation()
            return StructureAnalysisOutput(resultData: data, artifactDirectory: published)
        } catch {
            await Self.stopAndReap(process)
            if outputPublished { try? FileManager.default.removeItem(at: published) }
            throw error
        }
    }

    private struct GroupedResultHeader: Decodable {
        struct Grouping: Decodable { var schema_version: Int }
        var structural_grouping: Grouping
    }

    /// Legacy stems are reused only when the original source path/size/mtime all agree.
    /// Backend validation additionally checks layout, finite samples and duration; it never trims.
    static func canReuse(_ metadata: StemCacheMetadata, for audioURL: URL) throws -> Bool {
        guard metadata.modelName == "htdemucs.yaml", metadata.stems.count == 4,
              Set(metadata.stems.map(\.type)) == Set([StemType.bass, .drums, .other, .vocals]),
              URL(fileURLWithPath: metadata.sourceFingerprint.path).standardizedFileURL == audioURL.standardizedFileURL else { return false }
        let attributes = try FileManager.default.attributesOfItem(atPath: audioURL.path)
        guard let size = attributes[.size] as? NSNumber, let date = attributes[.modificationDate] as? Date else { return false }
        return size.int64Value == metadata.sourceFingerprint.fileSize
            && abs(date.timeIntervalSince1970 - metadata.sourceFingerprint.modificationTime) < 0.000_001
            && metadata.stems.allSatisfy { FileManager.default.isReadableFile(atPath: $0.url.path) }
    }

    private func copyInput(_ source: URL, to destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        while true {
            try Task.checkCancellation()
            let chunk = try input.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { return }
            try output.write(contentsOf: chunk)
        }
    }

    private static func stopAndReap(_ process: Process) async {
        guard process.isRunning else { return }
        // This task is deliberately uncancelled: owned process cleanup must finish before deleting its job.
        await Task.detached(priority: .utility) {
            process.terminate()
            for _ in 0..<20 {
                if !process.isRunning { return }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }.value
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private func logTail(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "No worker diagnostics available." }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 8192 ? size - 8192 : 0)
        return String(data: (try? handle.readToEnd()) ?? Data(), encoding: .utf8) ?? "Unable to decode worker diagnostics."
    }

    private struct Request: Encodable {
        var protocolVersion: Int
        var jobID: String
        var audioRelativePath: String
        var stemsRelativeDirectory: String?
    }
    private struct Status: Decodable { var protocolVersion: Int; var jobID: String; var phase: String; var message: String }
    private struct Completion: Decodable { var protocolVersion: Int; var jobID: String; var resultRelativePath: String }
}
