import Foundation
import KshiftPresentation

public struct KshiftUpdateStore: @unchecked Sendable {
    private let root: URL
    private let pendingDirectory: URL
    private let fileManager: FileManager

    public init(
        root: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        let resolvedRoot = root ?? Self.defaultRoot(fileManager: fileManager)
        self.root = resolvedRoot
        self.pendingDirectory = resolvedRoot.appendingPathComponent("Pending", isDirectory: true)
    }

    public static func defaultRoot(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("Kshift", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    public var persistedRoot: URL { root }

    public func save(candidate: KshiftUpdateCandidate, data: Data) throws {
        guard let manifestData = candidate.manifestData, !manifestData.isEmpty else {
            throw KshiftUpdateError.installationFailed("更新 manifest 不可用，无法保存待安装更新。")
        }
        let assetName = try safeAssetName(candidate.asset.name)
        let temporary = root.appendingPathComponent("Pending-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temporary) }
        try fileManager.createDirectory(at: temporary, withIntermediateDirectories: true)
        try manifestData.write(
            to: temporary.appendingPathComponent("manifest.json"),
            options: .atomic
        )
        try data.write(
            to: temporary.appendingPathComponent(assetName),
            options: .atomic
        )
        if fileManager.fileExists(atPath: pendingDirectory.path) {
            try fileManager.removeItem(at: pendingDirectory)
        }
        try fileManager.moveItem(at: temporary, to: pendingDirectory)
    }

    public func load(service: KshiftUpdateService) -> (candidate: KshiftUpdateCandidate, data: Data)? {
        let manifestURL = pendingDirectory.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let candidate = try? service.restoreCandidate(manifestData: manifestData),
              let assetName = try? safeAssetName(candidate.asset.name)
        else {
            clear()
            return nil
        }
        let assetURL = pendingDirectory.appendingPathComponent(assetName)
        guard let data = try? Data(contentsOf: assetURL),
              (try? service.verifyDownloadedData(data, for: candidate)) != nil
        else {
            clear()
            return nil
        }
        return (candidate, data)
    }

    public func clear() {
        for directory in [pendingDirectory, root.appendingPathComponent("Resume", isDirectory: true)] {
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            try? fileManager.removeItem(at: directory)
        }
    }

    private func safeAssetName(_ name: String) throws -> String {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              name == URL(fileURLWithPath: name).lastPathComponent
        else {
            throw KshiftUpdateError.installationFailed("更新包文件名不安全。")
        }
        return name
    }
}
