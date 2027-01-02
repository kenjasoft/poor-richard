import Foundation

/// Pauses the media of other apps. A protocol, so tests do not stop the music of the developer.
@MainActor public protocol MediaPausing: AnyObject {
    func pause()
}

/// Sends the system command "pause" to the player that the play key of the keyboard controls. The command never starts media.
///
/// Limit: if two apps play at the same time, only the newest one stops. macOS lets only Apple apps select another player.
@MainActor final class MediaPauser: MediaPausing {
    private typealias Send = @convention(c) (Int, CFDictionary?) -> Bool
    private static let pauseCommand = 1 // kMRPause
    private let send: Send?

    init() {
        let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        send = library.flatMap { dlsym($0, "MRMediaRemoteSendCommand") }.map { unsafeBitCast($0, to: Send.self) }
        if send == nil { appLog.error("the pause command is not available") }
    }

    func pause() { _ = send?(Self.pauseCommand, nil) }
}
