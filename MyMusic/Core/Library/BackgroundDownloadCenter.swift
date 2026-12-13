import Foundation
import UIKit

/// 后台下载中心：使用 `URLSessionConfiguration.background`，App 退到后台或进程被回收后，
/// 由系统继续下载；再次启动时用上次保存的 resumeData 断点续传。
final class BackgroundDownloadCenter: NSObject {
    static let shared = BackgroundDownloadCenter()

    struct Job: Codable {
        var song: Song
        var remoteURL: String
        var ext: String
        var targetPath: String
        var taskIdentifier: Int
        var receivedBytes: Int64
        var totalBytes: Int64
    }

    var onProgress: ((Song, Int64, Int64) -> Void)?
    var onComplete: ((Song, URL) -> Void)?
    var onFailure: ((Song, String) -> Void)?
    var backgroundEventsCompletion: (() -> Void)?

    private var session: URLSession!
    private var jobs: [String: Job] = [:]
    private var taskSongIDs: [Int: String] = [:]
    private var cancelledSongs = Set<String>()
    private let lock = NSLock()

    private let jobsURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("myMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("download-jobs.json")
    }()

    private var resumeDirectory: URL {
        jobsURL.deletingLastPathComponent().appendingPathComponent("resume", isDirectory: true)
    }

    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: "com.github.mytv.music.ios.downloads")
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 24
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        loadJobs()
    }

    var activeCount: Int {
        lock.lock(); defer { lock.unlock() }
        return jobs.count
    }

    var allJobs: [Job] {
        lock.lock(); defer { lock.unlock() }
        return Array(jobs.values)
    }

    func job(forSongID id: String) -> Job? {
        lock.lock(); defer { lock.unlock() }
        return jobs[id]
    }

    @discardableResult
    func start(song: Song, url: URL, ext: String) -> Bool {
        LocalLibrary.ensureDirectories()
        let resolvedExt = ext.isEmpty ? (url.pathExtension.isEmpty ? "mp3" : url.pathExtension) : ext
        let target = LocalLibrary.downloadsDirectory.appendingPathComponent(
            LocalLibrary.safeFileName("\(song.name) - \(song.artist)", ext: resolvedExt)
        )
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("myMusic-iOS/1.6", forHTTPHeaderField: "User-Agent")

        // 同一首已有旧任务时先停掉，避免两个任务写同一个文件。
        cancel(songID: song.id, keepState: true)
        let task = session.downloadTask(with: request)
        task.taskDescription = song.id
        let job = Job(song: song, remoteURL: url.absoluteString, ext: resolvedExt,
                      targetPath: target.path, taskIdentifier: task.taskIdentifier,
                      receivedBytes: 0, totalBytes: 0)
        lock.lock()
        jobs[song.id] = job
        taskSongIDs[task.taskIdentifier] = song.id
        cancelledSongs.remove(song.id)
        lock.unlock()
        saveJobs()
        task.resume()
        return true
    }

    func cancel(songID: String, keepState: Bool = false) {
        lock.lock()
        let job = jobs[songID]
        if !keepState { jobs[songID] = nil }
        if let job { taskSongIDs[job.taskIdentifier] = nil }
        cancelledSongs.insert(songID)
        lock.unlock()
        if let job {
            session.getAllTasks { tasks in
                for task in tasks where task.taskDescription == songID || task.taskIdentifier == job.taskIdentifier {
                    task.cancel()
                }
            }
        }
        try? FileManager.default.removeItem(at: resumeURL(for: songID))
        if !keepState { saveJobs() }
    }

    /// App 启动后恢复上次未完成的下载。
    func resumePending(completion: (() -> Void)? = nil) {
        loadJobs()
        let pending = allJobs.filter { FileManager.default.fileExists(atPath: $0.targetPath) == false }
        guard !pending.isEmpty else { completion?(); return }
        let group = DispatchGroup()
        for job in pending {
            group.enter()
            let resume = try? Data(contentsOf: resumeURL(for: job.song.id))
            let task: URLSessionDownloadTask
            if let resume, !resume.isEmpty,
               let restored = try? session.downloadTask(withResumeData: resume) {
                task = restored
            } else if let url = URL(string: job.remoteURL) {
                task = session.downloadTask(with: url)
            } else {
                group.leave(); continue
            }
            task.taskDescription = job.song.id
            lock.lock()
            var next = job
            next.taskIdentifier = task.taskIdentifier
            jobs[job.song.id] = next
            taskSongIDs[task.taskIdentifier] = job.song.id
            lock.unlock()
            task.resume()
            group.leave()
        }
        saveJobs()
        group.notify(queue: .main) { completion?() }
    }

    private func resumeURL(for songID: String) -> URL {
        try? FileManager.default.createDirectory(at: resumeDirectory, withIntermediateDirectories: true)
        let safe = songID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "track"
        return resumeDirectory.appendingPathComponent("\(safe).resume")
    }

    private func loadJobs() {
        guard let data = try? Data(contentsOf: jobsURL),
              let values = try? JSONDecoder().decode([Job].self, from: data) else { return }
        lock.lock()
        for job in values where jobs[job.song.id] == nil { jobs[job.song.id] = job }
        lock.unlock()
    }

    private func saveJobs() {
        lock.lock()
        let values = Array(jobs.values)
        lock.unlock()
        guard let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: jobsURL, options: .atomic)
    }

    private func finishJob(songID: String, success: Bool) {
        lock.lock()
        jobs[songID] = nil
        if let index = taskSongIDs.first(where: { $0.value == songID })?.key {
            taskSongIDs[index] = nil
        }
        lock.unlock()
        try? FileManager.default.removeItem(at: resumeURL(for: songID))
        if success { saveJobs() }
    }
}

extension BackgroundDownloadCenter: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let songID = downloadTask.taskDescription else { return }
        lock.lock()
        guard var job = jobs[songID], job.taskIdentifier == downloadTask.taskIdentifier else { lock.unlock(); return }
        job.receivedBytes = totalBytesWritten
        job.totalBytes = totalBytesExpectedToWrite
        let song = job.song
        jobs[songID] = job
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onProgress?(song, totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let songID = downloadTask.taskDescription else { return }
        lock.lock()
        let job = jobs[songID]
        lock.unlock()
        guard let job, job.taskIdentifier == downloadTask.taskIdentifier else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finishJob(songID: songID, success: false)
            DispatchQueue.main.async { self.onFailure?(job.song, "HTTP \(http.statusCode)") }
            return
        }
        let target = URL(fileURLWithPath: job.targetPath)
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: location, to: target)
            finishJob(songID: songID, success: true)
            DispatchQueue.main.async { self.onComplete?(job.song, target) }
        } catch {
            DispatchQueue.main.async { self.onFailure?(job.song, error.localizedDescription) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let songID = task.taskDescription else { return }
        lock.lock()
        let current = jobs[songID]
        lock.unlock()
        guard let current, current.taskIdentifier == task.taskIdentifier else { return }
        guard let error else {
            finishJob(songID: songID, success: false)
            return
        }
        let cancelled = cancelledSongs.contains(songID)
        if cancelled {
            cancelledSongs.remove(songID)
            finishJob(songID: songID, success: false)
            saveJobs()
            return
        }
        if let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? resume.write(to: resumeURL(for: songID), options: .atomic)
        }
        lock.lock()
        let song = jobs[songID]?.song
        lock.unlock()
        guard let song else { return }
        DispatchQueue.main.async { self.onFailure?(song, error.localizedDescription) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            self?.backgroundEventsCompletion?()
            self?.backgroundEventsCompletion = nil
        }
    }
}
