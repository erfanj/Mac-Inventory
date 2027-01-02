import AppKit

/// Something that people expect to happen even if they quit the app right after they've asked for it, such as a file that's
/// being written.
@MainActor
final class Errand {
    private static var unfinished: Set<ObjectIdentifier> = []
    private static var isQuitting = false

    /// Without this, macOS slows the app down as soon as other windows cover its own.
    private let activity: any NSObjectProtocol

    init(_ reason: String) {
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: reason)
        Self.unfinished.insert(ObjectIdentifier(self))
    }

    /// - Parameter hasFailed: If so, the app doesn't quit, because nobody would get to know what went wrong.
    func end(hasFailed: Bool = false) {
        guard Self.unfinished.remove(ObjectIdentifier(self)) != nil else { return }
        ProcessInfo.processInfo.endActivity(activity)
        guard Self.isQuitting, hasFailed || Self.unfinished.isEmpty else { return }
        Self.isQuitting = false
        NSApp.reply(toApplicationShouldTerminate: !hasFailed)
    }

    /// Lets the app quit as soon as nothing is left to do.
    static func quit() -> NSApplication.TerminateReply {
        isQuitting = !unfinished.isEmpty
        return isQuitting ? .terminateLater : .terminateNow
    }
}
