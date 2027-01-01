import Dispatch

/// Runs work that would take too long for the main thread. Cancelling the current task cancels the work, too.
public func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    let task = Task.detached(executorPreference: WaitingRoom.shared, priority: .userInitiated, operation: work)
    return await withTaskCancellationHandler {
        await task.value
    } onCancel: {
        task.cancel()
    }
}

/// Has a free thread even if many others are waiting.
///
/// Usually, Swift runs tasks on as many threads as the processor has cores. Some of the work asks a disk, and a server that
/// doesn't answer makes that wait for a long time. Soon, all other work would wait as well.
private final class WaitingRoom: TaskExecutor {
    static let shared = WaitingRoom()

    private let queue = DispatchQueue(label: "Background work", qos: .userInitiated, attributes: .concurrent)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
