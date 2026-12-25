import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Decides how many threads work on a scan.
struct ThreadPlan: Sendable {
    /// How many there are at the beginning.
    var start: Int
    /// The time between two decisions.
    var interval = DispatchTimeInterval.milliseconds(20)
    /// Returns how many there should be from now on, given how many there are and what they have been doing.
    var adjust: @Sendable (_ count: Int, _ load: Load) -> Int

    static func fixed(_ count: Int) -> ThreadPlan { ThreadPlan(start: max(1, count)) { count, _ in count } }

    /// One thread for each core, and more while the disk is what they're waiting for.
    ///
    /// What macOS hasn't read recently comes from the disk in many small pieces, and a thread has to wait for each one.
    /// With more threads, the others can go on in the meantime.
    static func automatic(cores: Int = coreCount) -> ThreadPlan {
        let isHasty = ProcessInfo.processInfo.environment["TEMP_HASTY"] != nil  // TEMP
        return ThreadPlan(start: cores) { count, load in
            // An SSD answers in less than a millisecond. If there are too few reads to explain why threads are waiting,
            // they're waiting for each other, and more of them would make that worse.
            let waiting = min(Double(count) - load.busyCores, load.readsPerSecond / 1000)
            let working = max(Double(count) - waiting, 1)
            let enough = Int((Double(cores * count) / working).rounded())
            // Disks sometimes pause for a moment. So there can be many more threads at once, but they only go away
            // little by little.
            if isHasty { return min(max(enough, cores), max(cores, 24)) }  // TEMP
            return min(max(enough, count - max(count / 8, 1), cores), max(cores, 24))
        }
    }

    /// The number of performance cores, up to eight. When more threads than that are busy, they mostly wait for each
    /// other inside the kernel and the scan gets slower. Efficiency cores don't help either.
    private static var coreCount: Int {
        #if canImport(Darwin)
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 {
            return min(max(Int(cores), 4), 8)
        }
        #endif
        return min(max(ProcessInfo.processInfo.activeProcessorCount, 2), 8)
    }

    /// How much this process has been using the processor and the disk.
    struct Load {
        var busyCores: Double
        /// Reads have the size of a block in APFS, because that's how folders come from the disk.
        var readsPerSecond: Double
    }
}

/// Measures the load between one call and the next.
struct LoadMeter {
    private var last = Self.usage

    mutating func measure() -> ThreadPlan.Load {
        let now = Self.usage
        defer { last = now }
        let seconds = (now.time - last.time) / .seconds(1)
        return ThreadPlan.Load(
            busyCores: (now.processorTime - last.processorTime) / seconds,
            readsPerSecond: (now.bytesRead - last.bytesRead) / 4096 / seconds)
    }

    private static var usage: (time: ContinuousClock.Instant, processorTime: Double, bytesRead: Double) {
        var usage = rusage()
        #if canImport(Darwin)
        getrusage(RUSAGE_SELF, &usage)
        var info = rusage_info_v2()
        withUnsafeMutablePointer(to: &info) { info in
            info.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                _ = proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0)
            }
        }
        let bytesRead = Double(info.ri_diskio_bytesread)
        #else
        getrusage(RUSAGE_SELF.rawValue, &usage)
        let bytesRead = Double(usage.ru_inblock) * 512
        #endif
        let processorTime = [usage.ru_utime, usage.ru_stime].reduce(0) {
            $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6
        }
        return (.now, processorTime, bytesRead)
    }
}
