import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct KshiftVersion: Codable, Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let preview: Int?

    public init(_ value: String) throws {
        let parts = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true)
        let core = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(core.count),
              let major = Int(core[0]),
              let minor = Int(core[1]),
              core.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              major >= 0, minor >= 0
        else {
            throw KshiftUpdateError.invalidManifest("invalid version: \(value)")
        }
        let patch = core.count == 3 ? Int(core[2]) : 0
        guard let patch, patch >= 0 else {
            throw KshiftUpdateError.invalidManifest("invalid version: \(value)")
        }
        var preview: Int?
        if parts.count == 2 {
            let suffix = parts[1]
            guard suffix.hasPrefix("preview."),
                  let number = Int(suffix.dropFirst("preview.".count)),
                  number >= 0
            else {
                throw KshiftUpdateError.invalidManifest("invalid version: \(value)")
            }
            preview = number
        }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.preview = preview
    }

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.preview = nil
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        return preview.map { "\(core)-preview.\($0)" } ?? core
    }

    public static func < (lhs: KshiftVersion, rhs: KshiftVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.preview, rhs.preview) {
        case let (left?, right?): return left < right
        case (nil, nil): return false
        case (nil, _?): return false
        case (_?, nil): return true
        }
    }
}

public enum KshiftUpdatePlatform: String, Codable, Sendable {
    case macOS = "macos"
    case iOS = "ios"
}

public struct KshiftInstalledAppInfo: Equatable, Sendable {
    public let version: KshiftVersion
    public let build: String

    public init(version: KshiftVersion, build: String) {
        self.version = version
        self.build = build
    }
}

public struct KshiftUpdateConfiguration: Sendable {
    public let manifestURL: URL
    public let releaseBaseURL: URL
    public let platform: KshiftUpdatePlatform
    public let architecture: String
    public let operatingSystemVersion: KshiftVersion
    public let installed: KshiftInstalledAppInfo

    public init(
        manifestURL: URL,
        releaseBaseURL: URL,
        platform: KshiftUpdatePlatform,
        architecture: String,
        operatingSystemVersion: KshiftVersion,
        installed: KshiftInstalledAppInfo
    ) {
        self.manifestURL = manifestURL
        self.releaseBaseURL = releaseBaseURL
        self.platform = platform
        self.architecture = architecture
        self.operatingSystemVersion = operatingSystemVersion
        self.installed = installed
    }

    public static func from(
        platform: KshiftPlatform,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main
    ) -> KshiftUpdateConfiguration {
        let architecture: String = {
            #if arch(arm64)
            return "arm64"
            #elseif arch(x86_64)
            return "x86_64"
            #else
            return "unknown"
            #endif
        }()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = KshiftVersion(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion)
        let versionValue = environment["KSHIFT_APP_VERSION"]
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? "0.0.0"
        let version = (try? KshiftVersion(versionValue)) ?? KshiftVersion(major: 0, minor: 0, patch: 0)
        let build = environment["KSHIFT_APP_BUILD"]
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            ?? "0"
        let manifestURL = URL(string: environment["KSHIFT_UPDATE_MANIFEST_URL"]
            ?? "https://github.com/Nea541/Kshift/releases/latest/download/release-manifest.json")!
        let releaseBaseURL = URL(string: environment["KSHIFT_UPDATE_RELEASE_BASE_URL"]
            ?? "https://github.com/Nea541/Kshift/releases")!
        return KshiftUpdateConfiguration(
            manifestURL: manifestURL,
            releaseBaseURL: releaseBaseURL,
            platform: platform == .iOS ? .iOS : .macOS,
            architecture: architecture,
            operatingSystemVersion: osVersion,
            installed: KshiftInstalledAppInfo(version: version, build: build)
        )
    }
}

public enum KshiftReleaseAssetPlatform: String, Codable, Sendable {
    case macOS = "macos"
    case iOS = "ios"
    case server
    case source
}

public struct KshiftReleaseAsset: Codable, Equatable, Sendable {
    public let name: String
    public let platform: KshiftReleaseAssetPlatform
    public let architecture: String
    public let role: String
    public let sizeBytes: Int
    public let sha256: String
    public let signingStatus: String

    public init(
        name: String,
        platform: KshiftReleaseAssetPlatform,
        architecture: String,
        role: String,
        sizeBytes: Int,
        sha256: String,
        signingStatus: String
    ) {
        self.name = name
        self.platform = platform
        self.architecture = architecture
        self.role = role
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
        self.signingStatus = signingStatus
    }

    enum CodingKeys: String, CodingKey {
        case name
        case platform
        case architecture
        case role
        case sizeBytes = "size_bytes"
        case sha256
        case signingStatus = "signing_status"
    }
}

public struct KshiftReleaseManifest: Decodable, Equatable, Sendable {
    public let schemaVersion: String
    public let product: String
    public let version: KshiftVersion
    public let channel: String
    public let tag: String
    public let sourceCommit: String
    public let generatedAt: Date
    public let minimumOS: [KshiftUpdatePlatform: KshiftVersion]
    public let assets: [KshiftReleaseAsset]
    public let signingStatus: String
    public let releaseStatus: String
    public let releaseNotes: String?
    public let releaseURL: URL?

    public init(data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: value) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an ISO 8601 timestamp.")
        }
        self = try decoder.decode(Self.self, from: data)
        try validate()
    }

    public init(
        schemaVersion: String = "1",
        product: String = "Kshift",
        version: KshiftVersion,
        channel: String,
        tag: String,
        sourceCommit: String,
        generatedAt: Date = .now,
        minimumOS: [KshiftUpdatePlatform: KshiftVersion],
        assets: [KshiftReleaseAsset],
        signingStatus: String,
        releaseStatus: String,
        releaseNotes: String? = nil,
        releaseURL: URL? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.product = product
        self.version = version
        self.channel = channel
        self.tag = tag
        self.sourceCommit = sourceCommit
        self.generatedAt = generatedAt
        self.minimumOS = minimumOS
        self.assets = assets
        self.signingStatus = signingStatus
        self.releaseStatus = releaseStatus
        self.releaseNotes = releaseNotes
        self.releaseURL = releaseURL
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case product
        case version
        case channel
        case tag
        case sourceCommit = "source_commit"
        case generatedAt = "generated_at"
        case minimumOS = "minimum_os"
        case assets
        case signing
        case database
        case sbom
        case provenance
        case gates
        case limitations
        case rollback
        case releaseStatus = "release_status"
        case promotion
        case releaseNotes = "release_notes"
        case releaseURL = "release_url"
    }

    enum SigningKeys: String, CodingKey {
        case status
        case identity
        case notarization
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(String.self, forKey: .schemaVersion)
        product = try container.decode(String.self, forKey: .product)
        version = try KshiftVersion(container.decode(String.self, forKey: .version))
        channel = try container.decode(String.self, forKey: .channel)
        tag = try container.decode(String.self, forKey: .tag)
        sourceCommit = try container.decode(String.self, forKey: .sourceCommit)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        let database = try container.decode(ReleaseDatabase.self, forKey: .database)
        guard database.engine == "postgresql", database.major == 18,
              !database.exactVersion.isEmpty, !database.schemaVersion.isEmpty,
              database.migrationDigest.count == 64,
              database.migrationDigest.allSatisfy({ $0.isHexDigit })
        else { throw KshiftUpdateError.invalidManifest("database metadata is invalid") }
        let sbom = try container.decode(ReleaseSBOM.self, forKey: .sbom)
        guard ["spdx-json", "cyclonedx-json"].contains(sbom.format),
              !sbom.file.isEmpty, sbom.sha256.count == 64,
              sbom.sha256.allSatisfy({ $0.isHexDigit })
        else { throw KshiftUpdateError.invalidManifest("SBOM metadata is invalid") }
        let provenance = try container.decode(ReleaseProvenance.self, forKey: .provenance)
        guard !provenance.workflow.isEmpty, !provenance.runID.isEmpty,
              provenance.runAttempt > 0, !provenance.artifactID.isEmpty
        else { throw KshiftUpdateError.invalidManifest("provenance metadata is invalid") }
        let gates = try container.decode([ReleaseGate].self, forKey: .gates)
        guard !gates.isEmpty, gates.allSatisfy({ ["passed", "failed", "skipped"].contains($0.status) && !$0.name.isEmpty && !$0.evidence.isEmpty })
        else { throw KshiftUpdateError.invalidManifest("gates metadata is invalid") }
        _ = try container.decode([String].self, forKey: .limitations)
        let rollback = try container.decode(ReleaseRollback.self, forKey: .rollback)
        guard ["new-patch-release", "restore-backup", "manual"].contains(rollback.strategy), !rollback.notes.isEmpty
        else { throw KshiftUpdateError.invalidManifest("rollback metadata is invalid") }
        let promotion = try container.decodeIfPresent(ReleasePromotion.self, forKey: .promotion)
        let os = try container.decode([String: String].self, forKey: .minimumOS)
        minimumOS = Dictionary(uniqueKeysWithValues: os.compactMap { key, value in
            guard let platform = KshiftUpdatePlatform(rawValue: key), let version = try? KshiftVersion(value) else { return nil }
            return (platform, version)
        })
        assets = try container.decode([KshiftReleaseAsset].self, forKey: .assets)
        let signing = try container.nestedContainer(keyedBy: SigningKeys.self, forKey: .signing)
        signingStatus = try signing.decode(String.self, forKey: .status)
        _ = try signing.decodeIfPresent(String.self, forKey: .identity)
        _ = try signing.decode(String.self, forKey: .notarization)
        releaseStatus = try container.decode(String.self, forKey: .releaseStatus)
        guard releaseStatus != "promoted" || promotion != nil else {
            throw KshiftUpdateError.invalidManifest("promoted release has no promotion record")
        }
        releaseNotes = try container.decodeIfPresent(String.self, forKey: .releaseNotes)
        releaseURL = try container.decodeIfPresent(URL.self, forKey: .releaseURL)
    }

    public func validate() throws {
        guard schemaVersion == "1", product == "Kshift" else { throw KshiftUpdateError.invalidManifest("unsupported schema or product") }
        guard tag == "v\(version)", sourceCommit.count == 40, sourceCommit.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            throw KshiftUpdateError.invalidManifest("invalid release identity")
        }
        guard channel == "stable" || channel == "preview" || channel == "hotfix" else { throw KshiftUpdateError.invalidManifest("invalid release channel") }
        guard minimumOS[.macOS] != nil, minimumOS[.iOS] != nil else { throw KshiftUpdateError.invalidManifest("minimum_os is incomplete") }
        guard !assets.isEmpty else { throw KshiftUpdateError.invalidManifest("assets is empty") }
        var names = Set<String>()
        for asset in assets {
            guard names.insert(asset.name).inserted,
                  asset.name.first?.isLetter == true || asset.name.first?.isNumber == true,
                  asset.sizeBytes > 0,
                  asset.sha256.count == 64,
                  asset.sha256.allSatisfy({ $0.isHexDigit })
            else { throw KshiftUpdateError.invalidManifest("invalid or duplicate asset metadata") }
        }
        guard ["signed", "testflight", "ad-hoc", "unsigned"].contains(signingStatus) else {
            throw KshiftUpdateError.invalidManifest("invalid signing status")
        }
        guard ["draft", "promoted", "failed"].contains(releaseStatus) else { throw KshiftUpdateError.invalidManifest("invalid release status") }
    }
}

private struct ReleaseDatabase: Decodable {
    let engine: String
    let major: Int
    let exactVersion: String
    let schemaVersion: String
    let migrationDigest: String
    enum CodingKeys: String, CodingKey {
        case engine, major
        case exactVersion = "exact_version"
        case schemaVersion = "schema_version"
        case migrationDigest = "migration_digest"
    }
}

private struct ReleaseSBOM: Decodable {
    let format: String
    let file: String
    let sha256: String
}

private struct ReleaseProvenance: Decodable {
    let workflow: String
    let runID: String
    let runAttempt: Int
    let artifactID: String
    enum CodingKeys: String, CodingKey {
        case workflow
        case runID = "run_id"
        case runAttempt = "run_attempt"
        case artifactID = "artifact_id"
    }
}

private struct ReleaseGate: Decodable {
    let name: String
    let status: String
    let evidence: String
}

private struct ReleaseRollback: Decodable {
    let strategy: String
    let notes: String
}

private struct ReleasePromotion: Decodable {
    let approvedBy: String
    let approvedAt: Date
    let runID: String
    enum CodingKeys: String, CodingKey {
        case approvedBy = "approved_by"
        case approvedAt = "approved_at"
        case runID = "run_id"
    }
}

public struct KshiftUpdateDownloadProgress: Equatable, Sendable {
    public let receivedBytes: Int64
    public let totalBytes: Int64

    public init(receivedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.receivedBytes = max(0, receivedBytes)
        self.totalBytes = max(0, totalBytes)
    }

    public var fraction: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, max(0, Double(receivedBytes) / Double(totalBytes)))
    }

    public var percent: Int? {
        fraction.map { Int(($0 * 100).rounded(.down)) }
    }

    public func clamped(toExpectedBytes expectedBytes: Int) -> Self {
        let expected = max(0, Int64(expectedBytes))
        guard expected > 0 else { return self }
        return Self(
            receivedBytes: min(receivedBytes, expected),
            totalBytes: expected
        )
    }
}

public struct KshiftUpdateCandidate: Equatable, Sendable {
    public let manifest: KshiftReleaseManifest
    public let manifestData: Data?
    public let asset: KshiftReleaseAsset
    public let assetURL: URL
    public let releaseNotesURL: URL?
    public let distributionURL: URL
    public let releaseNotes: String?

    public init(
        manifest: KshiftReleaseManifest,
        manifestData: Data? = nil,
        asset: KshiftReleaseAsset,
        assetURL: URL,
        releaseNotesURL: URL?,
        distributionURL: URL,
        releaseNotes: String?
    ) {
        self.manifest = manifest
        self.manifestData = manifestData
        self.asset = asset
        self.assetURL = assetURL
        self.releaseNotesURL = releaseNotesURL
        self.distributionURL = distributionURL
        self.releaseNotes = releaseNotes
    }

    public var version: KshiftVersion { manifest.version }
}

public enum KshiftUpdateCheckResult: Equatable, Sendable {
    case available(KshiftUpdateCandidate)
    case noUpdate(installed: KshiftInstalledAppInfo)
    case incompatible(version: KshiftVersion, reason: String)
    case failed(String)
}

public enum KshiftUpdateState: Equatable, Sendable {
    case idle
    case checking
    case available(KshiftUpdateCandidate)
    case downloading(KshiftUpdateCandidate, KshiftUpdateDownloadProgress)
    case ready(KshiftUpdateCandidate)
    case noUpdate
    case incompatible(version: KshiftVersion, reason: String)
    case failed(String)
    case installing
    case opened
    case installed

    public var isRetryable: Bool {
        if case .failed = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    public var hasUpdateNotice: Bool {
        switch self {
        case .available, .downloading, .ready: true
        default: false
        }
    }

    public var candidate: KshiftUpdateCandidate? {
        switch self {
        case let .available(candidate), let .downloading(candidate, _), let .ready(candidate):
            candidate
        default:
            nil
        }
    }
}

public enum KshiftUpdateError: LocalizedError, Equatable, Sendable {
    case invalidManifest(String)
    case network(String)
    case httpStatus(Int)
    case checksumMismatch(expected: String, actual: String)
    case signatureInvalid(String)
    case installationFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidManifest(message): return "更新清单无效：\(message)"
        case let .network(message): return "检查更新失败：\(message)"
        case let .httpStatus(status): return "检查更新失败（HTTP \(status)）。"
        case .checksumMismatch: return "更新包完整性校验失败（大小或 SHA-256 不匹配），请重试。"
        case let .signatureInvalid(message): return "更新包签名校验失败：\(message)"
        case let .installationFailed(message): return "安装更新失败：\(message)"
        }
    }
}

private enum KshiftUpdateResolutionError: Error {
    case incompatible(String)
}

public struct KshiftUpdateService: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> (Data, Int)
    public typealias DownloadProgressHandler = @Sendable (KshiftUpdateDownloadProgress) -> Void
    public typealias Download = @Sendable (
        URL,
        @escaping DownloadProgressHandler
    ) async throws -> (Data, Int)

    public let configuration: KshiftUpdateConfiguration
    private let fetch: Fetch
    private let download: Download

    public init(
        configuration: KshiftUpdateConfiguration,
        fetch: @escaping Fetch,
        download: Download? = nil
    ) {
        self.configuration = configuration
        self.fetch = fetch
        self.download = download ?? { url, progress in
            let (data, status) = try await fetch(url)
            let count = Int64(data.count)
            progress(KshiftUpdateDownloadProgress(receivedBytes: count, totalBytes: count))
            return (data, status)
        }
    }

    public func checkForUpdates() async -> KshiftUpdateCheckResult {
        do {
            let (data, status) = try await fetch(configuration.manifestURL)
            guard (200..<300).contains(status) else { throw KshiftUpdateError.httpStatus(status) }
            let manifest = try KshiftReleaseManifest(data: data)
            guard manifest.releaseStatus == "promoted", manifest.channel == "stable" else {
                return .incompatible(version: manifest.version, reason: "该发布不是已发布的 Stable 版本。")
            }
            guard manifest.version > configuration.installed.version else {
                return .noUpdate(installed: configuration.installed)
            }
            do {
                return .available(try resolveCandidate(manifest: manifest, manifestData: data))
            } catch let KshiftUpdateResolutionError.incompatible(reason) {
                return .incompatible(version: manifest.version, reason: reason)
            }
        } catch let error as KshiftUpdateError {
            return .failed(error.localizedDescription)
        } catch {
            return .failed(KshiftUpdateError.network(error.localizedDescription).localizedDescription)
        }
    }

    public func restoreCandidate(manifestData: Data) throws -> KshiftUpdateCandidate {
        let manifest = try KshiftReleaseManifest(data: manifestData)
        guard manifest.releaseStatus == "promoted", manifest.channel == "stable" else {
            throw KshiftUpdateError.invalidManifest("persisted release is not a promoted stable release")
        }
        guard manifest.version > configuration.installed.version else {
            throw KshiftUpdateError.invalidManifest("persisted release is not newer than the installed version")
        }
        return try resolveCandidate(manifest: manifest, manifestData: manifestData)
    }

    private func resolveCandidate(
        manifest: KshiftReleaseManifest,
        manifestData: Data
    ) throws -> KshiftUpdateCandidate {
        let platform = configuration.platform
        guard let minimum = manifest.minimumOS[platform], minimum <= configuration.operatingSystemVersion else {
            throw KshiftUpdateResolutionError.incompatible("该版本需要更新的操作系统。")
        }
        let compatible = manifest.assets
            .filter {
                $0.platform.rawValue == platform.rawValue
                    && $0.role == "application"
                    && isArchitectureCompatible($0.architecture)
            }
            .sorted { lhs, rhs in
                assetPriority(lhs, for: platform) < assetPriority(rhs, for: platform)
            }
        guard let asset = compatible.first else {
            throw KshiftUpdateResolutionError.incompatible("该版本没有适用于此设备的应用资产。")
        }
        let signingAllowed: Bool
        switch platform {
        case .macOS:
            let developerID = ["signed", "notarized"].contains(asset.signingStatus) && manifest.signingStatus == "signed"
            let adHoc = asset.signingStatus == "ad-hoc" && manifest.signingStatus == "ad-hoc"
            signingAllowed = developerID || adHoc
        case .iOS:
            signingAllowed = ["signed", "testflight"].contains(asset.signingStatus) && ["signed", "testflight"].contains(manifest.signingStatus)
        }
        guard signingAllowed else {
            throw KshiftUpdateResolutionError.incompatible("该版本的签名状态不被此平台允许。")
        }
        let distributionURL = manifest.releaseURL
            ?? configuration.releaseBaseURL.appendingPathComponent("tag").appendingPathComponent(manifest.tag)
        let downloadBase = configuration.releaseBaseURL.appendingPathComponent("download").appendingPathComponent(manifest.tag)
        let assetURL = downloadBase.appendingPathComponent(asset.name)
        let notesAsset = manifest.assets.first { $0.role == "notes" }
        let notesURL = notesAsset.map { downloadBase.appendingPathComponent($0.name) }
        return KshiftUpdateCandidate(
            manifest: manifest,
            manifestData: manifestData,
            asset: asset,
            assetURL: assetURL,
            releaseNotesURL: notesURL,
            distributionURL: distributionURL,
            releaseNotes: manifest.releaseNotes
        )
    }

    public func downloadAndVerify(
        _ candidate: KshiftUpdateCandidate,
        onProgress: @escaping DownloadProgressHandler = { _ in }
    ) async throws -> Data {
        let expectedBytes = Int64(candidate.asset.sizeBytes)
        let (data, status) = try await download(candidate.assetURL) { progress in
            let reported = KshiftUpdateDownloadProgress(
                receivedBytes: progress.receivedBytes,
                totalBytes: progress.totalBytes > 0 ? progress.totalBytes : expectedBytes
            ).clamped(toExpectedBytes: candidate.asset.sizeBytes)
            onProgress(reported)
        }
        guard (200..<300).contains(status) else { throw KshiftUpdateError.httpStatus(status) }
        try verifyDownloadedData(data, for: candidate)
        onProgress(KshiftUpdateDownloadProgress(
            receivedBytes: expectedBytes,
            totalBytes: expectedBytes
        ))
        return data
    }

    public func verifyDownloadedData(_ data: Data, for candidate: KshiftUpdateCandidate) throws {
        guard data.count == candidate.asset.sizeBytes else {
            throw KshiftUpdateError.checksumMismatch(expected: candidate.asset.sha256, actual: "文件大小不匹配")
        }
        let digest = SHA256Digest.hex(data)
        guard digest == candidate.asset.sha256.lowercased() else {
            throw KshiftUpdateError.checksumMismatch(expected: candidate.asset.sha256, actual: digest)
        }
    }

    private func isArchitectureCompatible(_ assetArchitecture: String) -> Bool {
        assetArchitecture == configuration.architecture || assetArchitecture == "universal" || assetArchitecture == "all"
    }

    private func assetPriority(_ asset: KshiftReleaseAsset, for platform: KshiftUpdatePlatform) -> Int {
        guard platform == .macOS else { return 0 }
        let name = asset.name.lowercased()
        if name.hasSuffix(".zip") { return 0 }
        if name.hasSuffix(".app") { return 1 }
        if name.hasSuffix(".dmg") { return 2 }
        if name.hasSuffix(".pkg") { return 3 }
        return 4
    }
}

private enum SHA256Digest {
    static func hex(_ data: Data) -> String {
        #if canImport(CryptoKit)
        importCryptoKit(data)
        #else
        data.map { String(format: "%02x", $0) }.joined()
        #endif
    }

    #if canImport(CryptoKit)
    private static func importCryptoKit(_ data: Data) -> String {
        CryptoKit.SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    #endif
}
