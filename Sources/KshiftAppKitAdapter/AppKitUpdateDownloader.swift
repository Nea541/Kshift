#if canImport(AppKit)
  import CryptoKit
  import Foundation
  import KshiftPresentation

  enum AppKitReleaseDownloader {
    static func download(
      _ url: URL,
      onProgress: @escaping KshiftUpdateService.DownloadProgressHandler
    ) async throws -> (Data, Int) {
      let resumeStore = AppKitDownloadResumeStore.shared
      if let resumeData = resumeStore.load(for: url), !resumeData.isEmpty {
        do {
          return try await AppKitReleaseDownloadAttempt.run(
            url: url,
            resumeData: resumeData,
            onProgress: onProgress
          )
        } catch {
          resumeStore.remove(for: url)
          if Task.isCancelled { throw CancellationError() }
        }
      }
      return try await AppKitReleaseDownloadAttempt.run(
        url: url,
        resumeData: nil,
        onProgress: onProgress
      )
    }
  }

  private final class AppKitDownloadResumeStore: @unchecked Sendable {
    static let shared = AppKitDownloadResumeStore()

    private let lock = NSLock()
    private let directory: URL

    private init() {
      let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory())
          .appendingPathComponent("Library/Application Support", isDirectory: true)
      directory = base
        .appendingPathComponent("Kshift", isDirectory: true)
        .appendingPathComponent("Updates", isDirectory: true)
        .appendingPathComponent("Resume", isDirectory: true)
    }

    func load(for url: URL) -> Data? {
      lock.lock()
      defer { lock.unlock() }
      return try? Data(contentsOf: fileURL(for: url))
    }

    func save(_ data: Data, for url: URL) {
      lock.lock()
      defer { lock.unlock() }
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL(for: url), options: .atomic)
      } catch {
        // Resume data is an optimization; a fresh download remains valid.
      }
    }

    func remove(for url: URL) {
      lock.lock()
      defer { lock.unlock() }
      try? FileManager.default.removeItem(at: fileURL(for: url))
    }

    private func fileURL(for url: URL) -> URL {
      let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        .map { String(format: "%02x", $0) }
        .joined()
      return directory.appendingPathComponent("\(digest).resume")
    }
  }

  private final class AppKitReleaseDownloadAttempt: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: KshiftUpdateService.DownloadProgressHandler
    private let resumeStore = AppKitDownloadResumeStore.shared
    private var continuation: CheckedContinuation<(Data, Int), Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var lastReportedPercent = -1
    private var lastReportedBucket: Int64 = -1

    private init(onProgress: @escaping KshiftUpdateService.DownloadProgressHandler) {
      self.onProgress = onProgress
    }

    static func run(
      url: URL,
      resumeData: Data?,
      onProgress: @escaping KshiftUpdateService.DownloadProgressHandler
    ) async throws -> (Data, Int) {
      let delegate = AppKitReleaseDownloadAttempt(onProgress: onProgress)
      return try await delegate.start(url: url, resumeData: resumeData)
    }

    private func start(url: URL, resumeData: Data?) async throws -> (Data, Int) {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
      configuration.timeoutIntervalForRequest = 60
      configuration.timeoutIntervalForResource = 600
      let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
      let task = resumeData.map { session.downloadTask(withResumeData: $0) }
        ?? session.downloadTask(with: url)
      lock.withLock {
        self.session = session
        self.task = task
      }

      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          lock.withLock {
            self.continuation = continuation
          }
          task.resume()
        }
      } onCancel: {
        self.cancelDownload()
      }
    }

    private func cancelDownload() {
      lock.lock()
      let task = self.task
      lock.unlock()
      task?.cancel()
    }

    func urlSession(
      _ session: URLSession,
      downloadTask: URLSessionDownloadTask,
      didWriteData bytesWritten: Int64,
      totalBytesWritten: Int64,
      totalBytesExpectedToWrite: Int64
    ) {
      let expected = max(0, totalBytesExpectedToWrite)
      let percent = expected > 0
        ? Int(min(100, totalBytesWritten.saturatingMultiply(100) / expected))
        : -1
      let bucket = totalBytesWritten / (512 * 1024)
      lock.lock()
      let shouldReport = percent != lastReportedPercent || bucket != lastReportedBucket
      if shouldReport {
        lastReportedPercent = percent
        lastReportedBucket = bucket
      }
      lock.unlock()
      guard shouldReport else { return }
      onProgress(
        KshiftUpdateDownloadProgress(
          receivedBytes: totalBytesWritten,
          totalBytes: expected
        )
      )
    }

    func urlSession(
      _ session: URLSession,
      downloadTask: URLSessionDownloadTask,
      didFinishDownloadingTo location: URL
    ) {
      let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
      do {
        let data = try Data(contentsOf: location)
        if let url = downloadTask.originalRequest?.url {
          resumeStore.remove(for: url)
        }
        finish(.success((data, status)), session: session)
      } catch {
        finish(.failure(error), session: session)
      }
    }

    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      didCompleteWithError error: Error?
    ) {
      guard let error else { return }
      if let url = task.originalRequest?.url,
         let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
        resumeStore.save(resumeData, for: url)
      }
      finish(.failure(error), session: session)
    }

    private func finish(
      _ result: Result<(Data, Int), Error>,
      session: URLSession
    ) {
      lock.lock()
      let continuation = self.continuation
      self.continuation = nil
      self.task = nil
      if self.session === session {
        self.session = nil
      }
      lock.unlock()
      guard let continuation else { return }
      session.finishTasksAndInvalidate()
      continuation.resume(with: result)
    }
  }

  private extension Int64 {
    func saturatingMultiply(_ other: Int64) -> Int64 {
      let (result, overflow) = multipliedReportingOverflow(by: other)
      return overflow ? .max : result
    }
  }
#endif
