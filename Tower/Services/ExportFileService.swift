import Foundation

struct ExportFileService {
    /// Exported configurations contain every node password, UUID and subscription
    /// derived credential in cleartext, so they get the same protection class as
    /// the persisted snapshot and are purged instead of accumulating in `tmp`.
    static let folderName = "TowerExports"

    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func write(_ configuration: GeneratedConfiguration) throws -> URL {
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent(Self.folderName, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        purge(in: folder)

        let url = folder.appendingPathComponent(configuration.fileName, isDirectory: false)
        try Data(configuration.content.utf8).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// How long a written file is left alone for a share sheet or a receiving
    /// app that may still be reading it.
    static let sharingGracePeriod: TimeInterval = 300

    /// Every folder Tower writes shareable credentials into: exported
    /// configurations and node QR code images.
    static func temporaryShareFolders(in temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> [URL] {
        [folderName, QRCodeShareArtifactBuilder.folderName].map {
            temporaryDirectory.appendingPathComponent($0, isDirectory: true)
        }
    }

    /// Clears both share folders. Launch and reset pass no grace period
    /// (nothing from an earlier process or a reset configuration can still be
    /// in a share sheet); going to the background keeps recent files, since
    /// the share sheet or the app it handed a file to may still be reading.
    func purgeTemporaryShareFiles(
        olderThan gracePeriod: TimeInterval,
        now: Date = .now,
        temporaryDirectory: URL? = nil
    ) {
        for folder in Self.temporaryShareFolders(in: temporaryDirectory ?? fileManager.temporaryDirectory) {
            purge(in: folder, olderThan: gracePeriod, now: now)
        }
    }

    /// Removes previously shared configurations. The share sheet still reads the
    /// file while it is presented, so only files older than the grace period go.
    func purge(in folder: URL, olderThan gracePeriod: TimeInterval = sharingGracePeriod, now: Date = .now) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in contents {
            let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            guard let modifiedAt else { continue }
            let age = now.timeIntervalSince(modifiedAt)
            // With no grace period everything written up to `now` goes; a file
            // written after `now` (launch cleanup running late) stays.
            guard gracePeriod == 0 ? age >= 0 : age > gracePeriod else { continue }
            try? fileManager.removeItem(at: url)
        }
    }
}
