import AppKit
import Observation

/// Something that people expect to happen even if they quit the app right after they've asked for it, such as a file that's
/// being written.
@MainActor
final class Errand {
    /// Without this, macOS slows the app down as soon as other windows cover its own.
    private let activity: any NSObjectProtocol

    init(_ reason: String) {
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: reason)
        Quitting.shared.errands.insert(ObjectIdentifier(self))
    }

    /// - Parameter hasFailed: If so, the app doesn't quit, because nobody would get to know what went wrong.
    func end(hasFailed: Bool = false) {
        guard Quitting.shared.errands.remove(ObjectIdentifier(self)) != nil else { return }
        ProcessInfo.processInfo.endActivity(activity)
        Quitting.shared.goOn(hasFailed: hasFailed)
    }
}

/// Lets the app quit as soon as it has done everything that people have asked for.
@MainActor @Observable
final class Quitting {
    static let shared = Quitting()

    /// Everything that isn't done yet.
    @ObservationIgnored fileprivate var errands: Set<ObjectIdentifier> = []
    /// When someone wanted to quit the app, although it still had something to do.
    private var request: ContinuousClock.Instant?
    /// Makes sure that macOS gets an answer. It's there as long as it waits for one, for example before the Mac restarts.
    @ObservationIgnored private var limit: Task<Void, Never>?
    /// How long macOS may have to wait. After 45 seconds, it gives up by itself, but still doesn't let anyone quit the app.
    @ObservationIgnored var patience = Duration.seconds(40)

    /// Whether the app will quit as soon as it can.
    var isWanted: Bool { request != nil }

    /// Someone wants to quit the app. If there's still something to do, it quits by itself after that. Whoever asks again
    /// after a few seconds doesn't want to wait any longer, for example for a server that doesn't answer.
    ///
    /// - Parameter isForSystem: Whether the Mac is about to shut down or restart, or the person logs out.
    func ask(isForSystem: Bool, at now: ContinuousClock.Instant = .now) -> NSApplication.TerminateReply {
        guard !errands.isEmpty else { return .terminateNow }
        if isForSystem, limit == nil {
            // A no would put an end to that, and the person would have to do it again.
            request = request ?? now
            limit = Task {
                try? await Task.sleep(for: patience)
                if !Task.isCancelled { answer(false) }
            }
            return .terminateLater
        }
        guard let first = request else {
            // The app doesn't let macOS wait here, because then it would be impossible to ask again.
            request = now
            return .terminateCancel
        }
        return now - first < .seconds(3) ? .terminateCancel : .terminateNow
    }

    fileprivate func goOn(hasFailed: Bool) {
        guard request != nil, hasFailed || errands.isEmpty else { return }
        request = nil
        if limit != nil { answer(!hasFailed) } else if !hasFailed { NSApp.terminate(nil) }
    }

    private func answer(_ isQuitting: Bool) {
        limit?.cancel()
        limit = nil
        NSApp.reply(toApplicationShouldTerminate: isQuitting)
    }
}
