import AppKit
import Foundation

enum MusicServiceError: Error, LocalizedError {
    case scriptFailed(String)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .scriptFailed(let message):
            "读取 Apple Music 失败：\(message)"
        case .malformedResponse:
            "Apple Music 返回了无法识别的数据。"
        }
    }
}

protocol MusicNowPlayingServicing: Sendable {
    func currentTrack() throws -> MusicTrack
    func artworkFileURL(for track: MusicTrack) -> URL?
    func togglePlayPause() throws
    func nextTrack() throws
    func previousTrack() throws
}

struct MusicNowPlayingService: MusicNowPlayingServicing, Sendable {
    private static let artworkCacheDirectoryName = "LosslessSwitcherArtwork"
    private static let maximumCachedArtworkCount = 96
    private static let maximumArtworkAge: TimeInterval = 30 * 24 * 60 * 60
    private static let fieldSeparator = "\u{1F}"

    init() {
        // Disk cleanup should not compete with the initial UI render.
        Task.detached(priority: .utility) {
            Self.pruneArtworkCache()
        }
    }

    func currentTrack() throws -> MusicTrack {
        let source = """
        tell application "Music"
            set fieldSeparator to character id 31
            if player state is stopped then
                return "stopped" & fieldSeparator & "" & fieldSeparator & "" & fieldSeparator & "" & fieldSeparator & "" & fieldSeparator & "" & fieldSeparator & ""
            end if

            set currentTrack to current track
            set trackName to ""
            set trackArtist to ""
            set trackAlbum to ""
            set trackSampleRate to ""
            set trackBitRate to ""
            set trackPersistentID to ""

            try
                set trackName to name of currentTrack as string
            end try
            try
                set trackArtist to artist of currentTrack as string
            end try
            try
                set trackAlbum to album of currentTrack as string
            end try
            try
                set trackSampleRate to sample rate of currentTrack as string
            end try
            try
                set trackBitRate to bit rate of currentTrack as string
            end try
            try
                set trackPersistentID to persistent ID of currentTrack as string
            end try

            return (player state as string) & fieldSeparator & trackName & fieldSeparator & trackArtist & fieldSeparator & trackAlbum & fieldSeparator & trackSampleRate & fieldSeparator & trackBitRate & fieldSeparator & trackPersistentID
        end tell
        """

        guard let script = NSAppleScript(source: source) else {
            throw MusicServiceError.malformedResponse
        }

        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "未知 AppleScript 错误"
            throw MusicServiceError.scriptFailed(message)
        }

        guard let output = descriptor.stringValue else {
            throw MusicServiceError.malformedResponse
        }

        let fields = output.components(separatedBy: Self.fieldSeparator)
        guard fields.count >= 7 else {
            throw MusicServiceError.malformedResponse
        }

        let playbackState = PlaybackState(rawValue: fields[0]) ?? .unknown
        guard playbackState != .stopped else {
            return .stopped
        }

        let title = Self.cleanedMetadata(fields[1], fallback: "未命名曲目")
        let artist = Self.cleanedMetadata(fields[2])
        let album = Self.cleanedMetadata(fields[3])
        let artworkURL = Self.cachedArtworkFileURL(
            persistentID: fields[6],
            title: title,
            artist: artist,
            album: album
        )

        return MusicTrack(
            playbackState: playbackState,
            persistentID: fields[6],
            title: title,
            artist: artist,
            album: album,
            sampleRate: Self.parseSampleRate(fields[4]),
            bitRate: Self.parseBitRate(fields[5]),
            artworkFileURL: artworkURL
        )
    }

    func artworkFileURL(for track: MusicTrack) -> URL? {
        guard track.playbackState != .stopped else {
            return nil
        }

        return exportArtwork(
            persistentID: track.persistentID,
            title: track.title,
            artist: track.artist,
            album: track.album
        )
        .fileURL
    }

    func togglePlayPause() throws {
        try runCommand("playpause")
    }

    func nextTrack() throws {
        try runCommand("next track")
    }

    func previousTrack() throws {
        try runCommand("previous track")
    }

    private func runCommand(_ command: String) throws {
        let source = """
        tell application "Music"
            \(command)
        end tell
        """

        guard let script = NSAppleScript(source: source) else {
            throw MusicServiceError.malformedResponse
        }

        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "未知 AppleScript 错误"
            throw MusicServiceError.scriptFailed(message)
        }
    }

    private enum ArtworkExportResult {
        case available(URL)
        case missing
        case trackChanged

        var fileURL: URL? {
            guard case .available(let url) = self else {
                return nil
            }
            return url
        }
    }

    private func exportArtwork(
        persistentID: String,
        title: String,
        artist: String,
        album: String
    ) -> ArtworkExportResult {
        let directory = Self.artworkCacheDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .missing
        }

        let fileName = Self.artworkFileName(
            persistentID: persistentID,
            title: title,
            artist: artist,
            album: album
        )
        let fileURL = directory.appendingPathComponent(fileName)

        if Self.hasArtworkData(at: fileURL) {
            return .available(fileURL)
        }

        let escapedPath = Self.escapeForAppleScript(fileURL.path)
        let escapedPersistentID = Self.escapeForAppleScript(persistentID)
        let escapedTitle = Self.escapeForAppleScript(title)
        let escapedArtist = Self.escapeForAppleScript(artist)
        let escapedAlbum = Self.escapeForAppleScript(album)

        let source = """
        tell application "Music"
            try
                set currentTrack to current track
                set livePersistentID to ""
                set liveTitle to ""
                set liveArtist to ""
                set liveAlbum to ""

                try
                    set livePersistentID to persistent ID of currentTrack as string
                end try
                try
                    set liveTitle to name of currentTrack as string
                end try
                try
                    set liveArtist to artist of currentTrack as string
                end try
                try
                    set liveAlbum to album of currentTrack as string
                end try

                if "\(escapedPersistentID)" is not "" then
                    if livePersistentID is not "\(escapedPersistentID)" then
                        return "changed"
                    end if
                else if liveTitle is not "\(escapedTitle)" or liveArtist is not "\(escapedArtist)" or liveAlbum is not "\(escapedAlbum)" then
                    return "changed"
                end if

                if (count of artworks of currentTrack) is 0 then
                    return "missing"
                end if

                set artworkData to data of artwork 1 of currentTrack
                set targetFile to POSIX file "\(escapedPath)"
                set fileRef to open for access targetFile with write permission
                set eof fileRef to 0
                write artworkData to fileRef
                close access fileRef
                return "ok"
            on error
                try
                    close access POSIX file "\(escapedPath)"
                end try
                return "missing"
            end try
        end tell
        """

        guard let script = NSAppleScript(source: source) else {
            return .missing
        }

        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        guard error == nil else {
            return .missing
        }

        switch descriptor.stringValue {
        case "changed":
            return .trackChanged
        case "ok" where Self.hasArtworkData(at: fileURL):
            return .available(fileURL)
        default:
            return .missing
        }
    }

    private static var artworkCacheDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(artworkCacheDirectoryName, isDirectory: true)
    }

    private static func cachedArtworkFileURL(
        persistentID: String,
        title: String,
        artist: String,
        album: String
    ) -> URL? {
        let fileURL = artworkCacheDirectory
            .appendingPathComponent(
                artworkFileName(
                    persistentID: persistentID,
                    title: title,
                    artist: artist,
                    album: album
                )
            )

        return hasArtworkData(at: fileURL) ? fileURL : nil
    }

    private static func hasArtworkData(at fileURL: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = attributes[.size] as? NSNumber else {
            return false
        }

        return fileSize.intValue > 0
    }

    private static func pruneArtworkCache() {
        let fileManager = FileManager.default
        let directory = artworkCacheDirectory
        let resourceKeys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .isRegularFileKey
        ]

        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let cutoffDate = Date().addingTimeInterval(-maximumArtworkAge)
        var retainedFiles: [(url: URL, modificationDate: Date)] = []

        for fileURL in files {
            guard let values = try? fileURL.resourceValues(forKeys: resourceKeys),
                  values.isRegularFile == true else {
                continue
            }

            let modificationDate = values.contentModificationDate ?? .distantPast
            if modificationDate < cutoffDate {
                try? fileManager.removeItem(at: fileURL)
            } else {
                retainedFiles.append((fileURL, modificationDate))
            }
        }

        let excessFiles = retainedFiles
            .sorted { $0.modificationDate > $1.modificationDate }
            .dropFirst(maximumCachedArtworkCount)
        for file in excessFiles {
            try? fileManager.removeItem(at: file.url)
        }
    }

    private static func artworkFileName(persistentID: String, title: String, artist: String, album: String) -> String {
        guard !persistentID.isEmpty else {
            // Sanitising non-Latin metadata used to collapse unrelated tracks into
            // one cache filename, which could show the wrong cover artwork.
            let metadataIdentity = "\(title)\u{1F}\(artist)\u{1F}\(album)"
            return "artwork-v3-\(stableFileKey(for: metadataIdentity)).img"
        }

        let identity = persistentID
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let sanitized = identity.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "-"
        }
        .joined()
        .trimmingCharacters(in: CharacterSet(charactersIn: "-"))

        return "artwork-v2-\(sanitized.isEmpty ? "current" : sanitized).img"
    }

    private static func stableFileKey(for value: String) -> String {
        // FNV-1a stays stable between launches, unlike Swift's hashValue.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(hash, radix: 16, uppercase: false)
    }

    private static func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func cleanedMetadata(_ value: String, fallback: String = "") -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholders: Set<String> = [
            "unknown",
            "未知",
            "<unknown>",
            "missing value"
        ]

        guard !trimmed.isEmpty else {
            return fallback
        }

        return placeholders.contains(trimmed.lowercased()) ? fallback : trimmed
    }

    private static func parseSampleRate(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if let number = Double(trimmed), number > 0 {
            return number
        }

        let lowercased = trimmed.lowercased()
        let numeric = lowercased
            .replacingOccurrences(of: "khz", with: "")
            .replacingOccurrences(of: "hz", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let number = Double(numeric), number > 0 else {
            return nil
        }

        return lowercased.contains("khz") ? number * 1000 : number
    }

    private static func parseBitRate(_ value: String) -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if let number = Int(trimmed), number > 0 {
            return number
        }

        let numeric = trimmed
            .lowercased()
            .replacingOccurrences(of: "kbps", with: "")
            .replacingOccurrences(of: "kbit/s", with: "")
            .replacingOccurrences(of: "bit/s", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let number = Double(numeric), number > 0 else {
            return nil
        }

        return Int(number.rounded())
    }
}
