import Foundation
import Observation

public enum DownloadTaskState: String, Sendable {
    case waiting = "等待中"
    case preparing = "解析中"
    case downloading = "下载中"
    case merging = "合并中"
    case paused = "已暂停"
    case completed = "已完成"
    case failed = "失败"
}

public enum DownloadEngineKind: String, Sendable {
    case direct = "直链下载"
    case ytDlp = "视频解析 (yt-dlp)"

    public static func detect(for url: URL) -> DownloadEngineKind {
        guard let host = url.host?.lowercased() else { return .direct }
        let videoHosts = [
            "youtube.com",
            "youtu.be",
            "bilibili.com",
            "b23.tv",
            "vimeo.com",
            "tiktok.com",
            "douyin.com",
            "x.com",
            "twitter.com",
            "twitch.tv",
            "instagram.com"
        ]
        if videoHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
            return .ytDlp
        }
        return .direct
    }
}

public struct DownloadTaskItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var fileName: String
    public var urlString: String
    public var destinationDirectory: String
    public var destinationPath: String
    public var engine: DownloadEngineKind
    public var totalBytes: Int64
    public var downloadedBytes: Int64
    public var speedBytesPerSecond: Int64
    public var etaSeconds: Int?
    public var state: DownloadTaskState
    public var statusDetail: String
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        fileName: String,
        urlString: String,
        destinationDirectory: String,
        destinationPath: String,
        engine: DownloadEngineKind = .direct,
        totalBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        speedBytesPerSecond: Int64 = 0,
        etaSeconds: Int? = nil,
        state: DownloadTaskState = .waiting,
        statusDetail: String = "准备下载…",
        errorMessage: String? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.urlString = urlString
        self.destinationDirectory = destinationDirectory
        self.destinationPath = destinationPath
        self.engine = engine
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.speedBytesPerSecond = speedBytesPerSecond
        self.etaSeconds = etaSeconds
        self.state = state
        self.statusDetail = statusDetail
        self.errorMessage = errorMessage
    }

    public var progress: Double {
        if state == .completed { return 1.0 }
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(downloadedBytes) / Double(totalBytes), 0), 1)
    }

    public var formattedETA: String {
        guard let eta = etaSeconds, eta >= 0 else { return "--" }
        let hours = eta / 3600
        let minutes = (eta % 3600) / 60
        let seconds = eta % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

// MARK: - Thread-safe Line Buffer for Process Output

private final class LockedLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func appendAndDrainLines(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(data)
        var lines: [String] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newlineIndex]
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            if let str = String(data: lineData, encoding: .utf8) {
                lines.append(str.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return lines
    }

    func drainRemaining() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty else { return nil }
        let remaining = String(data: buffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer.removeAll()
        return remaining
    }
}

// MARK: - URLSession Delegate Bridge

private final class DirectDownloadDelegateBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var onProgress: (@Sendable (Int, Int64, Int64) -> Void)?
    var onFinished: (@Sendable (Int, URL) -> Void)?
    var onCompleted: (@Sendable (Int, Error?) -> Void)?

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress?(downloadTask.taskIdentifier, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // 必须同步把临时文件移动到安全位置，否则代理返回后系统立即删除 location
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("duobao-dl-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            onFinished?(downloadTask.taskIdentifier, tempCopy)
        } catch {
            onCompleted?(downloadTask.taskIdentifier, error)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        onCompleted?(task.taskIdentifier, error)
    }
}

// MARK: - Download Manager

/// 双引擎下载管理器：直链使用 URLSession（真实进度与断点续传），视频网站自动使用 yt-dlp 解析并实时回传进度
@MainActor
@Observable
public final class BackgroundDownloadManager {
    public static let backgroundSessionIdentifier = "com.yourname.duobao.downloader.background"

    public private(set) var tasks: [DownloadTaskItem] = []
    public var maxConcurrentDownloads: Int = 3

    private let delegateBridge = DirectDownloadDelegateBridge()
    private var urlSession: URLSession!

    private var activeURLTasks: [UUID: URLSessionDownloadTask] = [:]
    private var taskIDBySessionIdentifier: [Int: UUID] = [:]
    private var resumeDataByTaskID: [UUID: Data] = [:]
    private var lastSpeedSample: [UUID: (date: Date, bytes: Int64)] = [:]

    private var activeProcesses: [UUID: Process] = [:]
    private var manuallyPausedIDs: Set<UUID> = []

    public init() {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = true
        self.urlSession = URLSession(configuration: config, delegate: delegateBridge, delegateQueue: nil)
        bindDelegateCallbacks()
    }

    public func enqueue(urlString: String, destinationDirectory: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme == "http" || url.scheme == "https" else {
            return
        }

        let engine = DownloadEngineKind.detect(for: url)
        let defaultName: String
        if engine == .ytDlp {
            defaultName = "正在解析视频信息…"
        } else {
            let candidate = url.lastPathComponent
            defaultName = (candidate.isEmpty || candidate == "/")
                ? "download-\(Int(Date().timeIntervalSince1970))"
                : candidate
        }

        let destPath = (destinationDirectory as NSString).appendingPathComponent(defaultName)
        let item = DownloadTaskItem(
            fileName: defaultName,
            urlString: url.absoluteString,
            destinationDirectory: destinationDirectory,
            destinationPath: destPath,
            engine: engine,
            state: .preparing,
            statusDetail: engine == .ytDlp ? "正在解析视频链接…" : "正在连接服务器…"
        )
        tasks.insert(item, at: 0)
        startTask(id: item.id)
    }

    public func togglePause(id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        switch tasks[idx].state {
        case .downloading, .preparing, .waiting, .merging:
            pauseTask(id: id)
        case .paused, .failed:
            startTask(id: id)
        case .completed:
            break
        }
    }

    public func remove(id: UUID) {
        cancelRunningWork(for: id)
        resumeDataByTaskID.removeValue(forKey: id)
        manuallyPausedIDs.remove(id)
        tasks.removeAll { $0.id == id }
    }

    public func clearCompleted() {
        tasks.removeAll { $0.state == .completed }
    }

    // MARK: - Task Execution

    private func startTask(id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }),
              let url = URL(string: tasks[idx].urlString) else { return }

        manuallyPausedIDs.remove(id)
        tasks[idx].errorMessage = nil
        tasks[idx].speedBytesPerSecond = 0
        tasks[idx].etaSeconds = nil

        switch tasks[idx].engine {
        case .direct:
            startDirectDownload(id: id, url: url)
        case .ytDlp:
            startYtDlpDownload(id: id, url: url, destinationDirectory: tasks[idx].destinationDirectory)
        }
    }

    private func pauseTask(id: UUID) {
        manuallyPausedIDs.insert(id)

        if let urlTask = activeURLTasks.removeValue(forKey: id) {
            taskIDBySessionIdentifier.removeValue(forKey: urlTask.taskIdentifier)
            urlTask.cancel { [weak self] resumeData in
                Task { @MainActor [weak self] in
                    if let resumeData {
                        self?.resumeDataByTaskID[id] = resumeData
                    }
                }
            }
        }

        if let process = activeProcesses.removeValue(forKey: id) {
            if process.isRunning {
                process.terminate()
            }
        }

        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].state = .paused
            tasks[idx].speedBytesPerSecond = 0
            tasks[idx].etaSeconds = nil
            tasks[idx].statusDetail = "已暂停（支持断点续传）"
        }
    }

    private func cancelRunningWork(for id: UUID) {
        if let urlTask = activeURLTasks.removeValue(forKey: id) {
            taskIDBySessionIdentifier.removeValue(forKey: urlTask.taskIdentifier)
            urlTask.cancel()
        }
        if let process = activeProcesses.removeValue(forKey: id), process.isRunning {
            process.terminate()
        }
    }

    // MARK: - Direct URLSession Engine

    private func startDirectDownload(id: UUID, url: URL) {
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].state = .downloading
            tasks[idx].statusDetail = "正在下载…"
        }

        let downloadTask: URLSessionDownloadTask
        if let resumeData = resumeDataByTaskID.removeValue(forKey: id) {
            downloadTask = urlSession.downloadTask(withResumeData: resumeData)
        } else {
            downloadTask = urlSession.downloadTask(with: url)
        }

        activeURLTasks[id] = downloadTask
        taskIDBySessionIdentifier[downloadTask.taskIdentifier] = id
        lastSpeedSample[id] = (Date(), 0)
        downloadTask.resume()
    }

    private func bindDelegateCallbacks() {
        delegateBridge.onProgress = { [weak self] sessionTaskID, written, expected in
            Task { @MainActor [weak self] in
                self?.handleDirectProgress(
                    sessionTaskID: sessionTaskID,
                    written: written,
                    expected: expected
                )
            }
        }

        delegateBridge.onFinished = { [weak self] sessionTaskID, tempFileURL in
            Task { @MainActor [weak self] in
                self?.handleDirectFinished(sessionTaskID: sessionTaskID, tempFileURL: tempFileURL)
            }
        }

        delegateBridge.onCompleted = { [weak self] sessionTaskID, error in
            Task { @MainActor [weak self] in
                self?.handleDirectCompleted(sessionTaskID: sessionTaskID, error: error)
            }
        }
    }

    private func handleDirectProgress(sessionTaskID: Int, written: Int64, expected: Int64) {
        guard let taskID = taskIDBySessionIdentifier[sessionTaskID],
              let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }

        tasks[idx].state = .downloading
        tasks[idx].downloadedBytes = written
        if expected > 0 {
            tasks[idx].totalBytes = expected
        }

        let now = Date()
        if let sample = lastSpeedSample[taskID] {
            let elapsed = now.timeIntervalSince(sample.date)
            if elapsed >= 0.4 {
                let deltaBytes = max(0, written - sample.bytes)
                let speed = Int64(Double(deltaBytes) / elapsed)
                tasks[idx].speedBytesPerSecond = speed
                if speed > 0, expected > written {
                    tasks[idx].etaSeconds = Int((expected - written) / speed)
                }
                lastSpeedSample[taskID] = (now, written)
            }
        } else {
            lastSpeedSample[taskID] = (now, written)
        }

        if expected > 0 {
            let pct = Int((Double(written) / Double(expected) * 100).rounded())
            tasks[idx].statusDetail = "下载中 \(pct)%"
        } else {
            tasks[idx].statusDetail = "已下载 \(ByteCountFormatter.string(fromByteCount: written, countStyle: .file))"
        }
    }

    private func handleDirectFinished(sessionTaskID: Int, tempFileURL: URL) {
        guard let taskID = taskIDBySessionIdentifier[sessionTaskID],
              let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            try? FileManager.default.removeItem(at: tempFileURL)
            return
        }

        let destDir = URL(fileURLWithPath: tasks[idx].destinationDirectory, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let finalURL = uniqueDestinationURL(directory: destDir, fileName: tasks[idx].fileName)
            try FileManager.default.moveItem(at: tempFileURL, to: finalURL)

            let fileSize = (try? FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? Int64)
                ?? tasks[idx].downloadedBytes

            tasks[idx].destinationPath = finalURL.path
            tasks[idx].fileName = finalURL.lastPathComponent
            tasks[idx].totalBytes = max(tasks[idx].totalBytes, fileSize)
            tasks[idx].downloadedBytes = tasks[idx].totalBytes
            tasks[idx].speedBytesPerSecond = 0
            tasks[idx].etaSeconds = 0
            tasks[idx].state = .completed
            tasks[idx].statusDetail = "下载完成"
        } catch {
            try? FileManager.default.removeItem(at: tempFileURL)
            tasks[idx].state = .failed
            tasks[idx].errorMessage = "保存文件失败：\(error.localizedDescription)"
            tasks[idx].statusDetail = "保存失败"
        }
    }

    private func handleDirectCompleted(sessionTaskID: Int, error: Error?) {
        guard let taskID = taskIDBySessionIdentifier.removeValue(forKey: sessionTaskID) else { return }
        activeURLTasks.removeValue(forKey: taskID)
        lastSpeedSample.removeValue(forKey: taskID)

        guard let error else { return }
        if manuallyPausedIDs.contains(taskID) {
            return
        }
        if let idx = tasks.firstIndex(where: { $0.id == taskID }), tasks[idx].state != .completed {
            tasks[idx].state = .failed
            tasks[idx].speedBytesPerSecond = 0
            tasks[idx].etaSeconds = nil
            tasks[idx].errorMessage = error.localizedDescription
            tasks[idx].statusDetail = "下载失败"
        }
    }

    // MARK: - yt-dlp Video Engine

    private func startYtDlpDownload(id: UUID, url: URL, destinationDirectory: String) {
        guard let ytDlpPath = Self.locateExecutable(named: "yt-dlp") else {
            if let idx = tasks.firstIndex(where: { $0.id == id }) {
                tasks[idx].state = .failed
                tasks[idx].errorMessage = "未找到 yt-dlp，请先在终端执行 brew install yt-dlp 后重试。"
                tasks[idx].statusDetail = "缺少 yt-dlp"
            }
            return
        }

        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].state = .preparing
            tasks[idx].statusDetail = "正在解析视频格式与标题…"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ytDlpPath)

        var arguments: [String] = [
            "--newline",
            "--continue",
            "--no-playlist",
            "--merge-output-format", "mp4",
            "-f", "bestvideo[ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best",
            "--progress-template", "download:DUOBAO_PROG|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.title)s",
            "--print", "after_move:DUOBAO_DONE|%(filepath)s",
            "-o", (destinationDirectory as NSString).appendingPathComponent("%(title)s.%(ext)s"),
            url.absoluteString
        ]

        if let ffmpegPath = Self.locateExecutable(named: "ffmpeg") {
            let ffmpegDir = (ffmpegPath as NSString).deletingLastPathComponent
            arguments.insert(contentsOf: ["--ffmpeg-location", ffmpegDir], at: 0)
        }
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"]
        let currentPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = (extraPaths + [currentPath]).joined(separator: ":")
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBuffer = LockedLineBuffer()
        let stderrBuffer = LockedLineBuffer()

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let lines = stdoutBuffer.appendAndDrainLines(data)
            guard !lines.isEmpty else { return }
            Task { @MainActor [weak self] in
                for line in lines {
                    self?.handleYtDlpOutputLine(line, for: id)
                }
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let lines = stderrBuffer.appendAndDrainLines(data)
            guard !lines.isEmpty else { return }
            Task { @MainActor [weak self] in
                for line in lines {
                    self?.handleYtDlpErrorLine(line, for: id)
                }
            }
        }

        process.terminationHandler = { [weak self] terminated in
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil

            let trailingOut = stdoutBuffer.drainRemaining()
            let trailingErr = stderrBuffer.drainRemaining()
            let exitCode = terminated.terminationStatus

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let trailingOut, !trailingOut.isEmpty {
                    self.handleYtDlpOutputLine(trailingOut, for: id)
                }
                if let trailingErr, !trailingErr.isEmpty {
                    self.handleYtDlpErrorLine(trailingErr, for: id)
                }
                self.activeProcesses.removeValue(forKey: id)

                guard let idx = self.tasks.firstIndex(where: { $0.id == id }) else { return }
                if self.manuallyPausedIDs.contains(id) {
                    return
                }
                if exitCode == 0 {
                    self.tasks[idx].state = .completed
                    if self.tasks[idx].totalBytes > 0 {
                        self.tasks[idx].downloadedBytes = self.tasks[idx].totalBytes
                    }
                    self.tasks[idx].speedBytesPerSecond = 0
                    self.tasks[idx].etaSeconds = 0
                    self.tasks[idx].statusDetail = "下载完成"
                } else if self.tasks[idx].state != .completed {
                    self.tasks[idx].state = .failed
                    self.tasks[idx].speedBytesPerSecond = 0
                    self.tasks[idx].etaSeconds = nil
                    if self.tasks[idx].errorMessage == nil {
                        self.tasks[idx].errorMessage = "yt-dlp 退出码 \(exitCode)，请检查网络/代理连接或链接有效性。"
                    }
                    self.tasks[idx].statusDetail = "下载失败"
                }
            }
        }

        do {
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: destinationDirectory, isDirectory: true),
                withIntermediateDirectories: true
            )
            try process.run()
            activeProcesses[id] = process
        } catch {
            if let idx = tasks.firstIndex(where: { $0.id == id }) {
                tasks[idx].state = .failed
                tasks[idx].errorMessage = "启动 yt-dlp 失败：\(error.localizedDescription)"
                tasks[idx].statusDetail = "启动失败"
            }
        }
    }

    private func handleYtDlpOutputLine(_ line: String, for id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }

        if line.hasPrefix("DUOBAO_PROG|") {
            let parts = line.components(separatedBy: "|")
            guard parts.count >= 7 else { return }

            let downloaded = Self.parseInt64(parts[1]) ?? tasks[idx].downloadedBytes
            let total = Self.parseInt64(parts[2]) ?? Self.parseInt64(parts[3]) ?? tasks[idx].totalBytes
            let speed = Self.parseInt64(parts[4]) ?? 0
            let eta = Self.parseInt(parts[5])
            let title = parts[6...].joined(separator: "|").trimmingCharacters(in: .whitespacesAndNewlines)

            tasks[idx].state = .downloading
            tasks[idx].downloadedBytes = downloaded
            if total > 0 {
                tasks[idx].totalBytes = total
            }
            tasks[idx].speedBytesPerSecond = speed
            tasks[idx].etaSeconds = eta
            if !title.isEmpty, title != "NA" {
                tasks[idx].fileName = title
            }

            if total > 0 {
                let pct = Int((min(1.0, Double(downloaded) / Double(total)) * 100).rounded())
                tasks[idx].statusDetail = "下载中 \(pct)%"
            } else {
                tasks[idx].statusDetail = "下载中…"
            }
        } else if line.hasPrefix("DUOBAO_DONE|") {
            let finalPath = String(line.dropFirst("DUOBAO_DONE|".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !finalPath.isEmpty {
                tasks[idx].destinationPath = finalPath
                tasks[idx].fileName = (finalPath as NSString).lastPathComponent
                if let attrs = try? FileManager.default.attributesOfItem(atPath: finalPath),
                   let size = attrs[.size] as? Int64 {
                    tasks[idx].totalBytes = max(tasks[idx].totalBytes, size)
                    tasks[idx].downloadedBytes = tasks[idx].totalBytes
                }
            }
        } else if line.contains("[Merger]") || line.contains("Merging formats") {
            tasks[idx].state = .merging
            tasks[idx].speedBytesPerSecond = 0
            tasks[idx].statusDetail = "正在使用 ffmpeg 合并音视频…"
        }
    }

    private func handleYtDlpErrorLine(_ line: String, for id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        if line.contains("ERROR:") {
            tasks[idx].errorMessage = line.replacingOccurrences(of: "ERROR:", with: "").trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: - Helpers

    private static func locateExecutable(named name: String) -> String? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            NSHomeDirectory() + "/.local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func parseInt64(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "NA", trimmed != "None" else { return nil }
        if let direct = Int64(trimmed) { return direct }
        if let dbl = Double(trimmed) { return Int64(dbl.rounded()) }
        return nil
    }

    private static func parseInt(_ raw: String) -> Int? {
        guard let v = parseInt64(raw) else { return nil }
        return Int(v)
    }

    private func uniqueDestinationURL(directory: URL, fileName: String) -> URL {
        let fm = FileManager.default
        let baseURL = directory.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: baseURL.path) {
            return baseURL
        }
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension
        var counter = 1
        while true {
            let nextName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidate = directory.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }
}
