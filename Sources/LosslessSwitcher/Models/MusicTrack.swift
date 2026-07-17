import Foundation

enum PlaybackState: String, Sendable {
    case playing
    case paused
    case stopped
    case unknown

    var label: String {
        switch self {
        case .playing: "正在播放"
        case .paused: "已暂停"
        case .stopped: "已停止"
        case .unknown: "未知"
        }
    }
}

struct MusicTrack: Equatable, Sendable {
    var playbackState: PlaybackState
    var persistentID: String
    var title: String
    var artist: String
    var album: String
    var sampleRate: Double?
    var bitRate: Int?
    var artworkFileURL: URL?

    var playbackIdentity: String {
        if !persistentID.isEmpty {
            return persistentID
        }

        return "\(title)\u{1F}\(artist)\u{1F}\(album)"
    }

    static let stopped = MusicTrack(
        playbackState: .stopped,
        persistentID: "",
        title: "没有曲目",
        artist: "",
        album: "",
        sampleRate: nil,
        bitRate: nil,
        artworkFileURL: nil
    )
}
