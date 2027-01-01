import Dispatch
import Foundation
import Testing

@testable import InventoryCore

@Suite struct BackgroundTests {
    /// For example for a server that doesn't answer.
    @Test(.timeLimit(.minutes(2)))
    func waitingDoesNotKeepOthersFromWorking() async {
        let gate = DispatchSemaphore(value: 0)
        let count = ProcessInfo.processInfo.activeProcessorCount + 4
        let waiting = (0..<count).map { _ in Task { await inBackground { gate.wait() } } }
        for number in 0..<20 { #expect(await inBackground { number * 2 } == number * 2) }
        for _ in waiting { gate.signal() }
        for task in waiting { await task.value }
    }

    @Test(.timeLimit(.minutes(2)))
    func cancellingReachesTheWork() async {
        let task = Task {
            await inBackground {
                while !Task.isCancelled { usleep(1000) }
                return "stopped"
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        task.cancel()
        #expect(await task.value == "stopped")
    }
}
