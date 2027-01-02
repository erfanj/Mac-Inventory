import AppKit

/// Something that people expect to happen even if they quit the app right after they've asked for it, such as a file that's
/// being written.
@MainActor
final class Errand {
    private static var unfinished: Set<ObjectIdentifier> = []
    /// When someone wanted to quit the app, while it's waiting for that.
    private static var quitRequest: ContinuousClock.Instant?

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
        guard Self.quitRequest != nil, hasFailed || Self.unfinished.isEmpty else { return }
        Self.quitRequest = nil
        NSApp.reply(toApplicationShouldTerminate: !hasFailed)
    }

    /// Lets the app quit as soon as nothing is left to do. Someone who asks again after a few seconds doesn't want to wait
    /// any longer, for example for a server that doesn't answer.
    static var isWaiting: Bool { quitRequest != nil }

    static func quit(at now: ContinuousClock.Instant = .now) -> NSApplication.TerminateReply {
        print("  applicationShouldTerminate, \(unfinished.count) unfinished, \(quitRequest == nil ? "the first time" : "again")")
        guard !unfinished.isEmpty else { return .terminateNow }
        guard let first = quitRequest else {
            quitRequest = now
            return .terminateLater
        }
        // Some people press the keys twice. It's waiting already, so there's nothing else to do.
        return now - first < .seconds(3) ? .terminateCancel : .terminateNow
    }
}
