import AppKit
import Darwin

/// Opt-in launch timing for scripts/measure-app.sh. Inactive unless VIPER_LAUNCH_METRICS=1 is set.
enum LaunchMetrics {
    private static var observer: NSObjectProtocol?

    /// Prints the time from process start until a window is first visible on screen and one more run-loop pass completes.
    /// Occlusion is used rather than key/main status, which a shell-launched app may never receive.
    static func startIfRequested() {
        guard ProcessInfo.processInfo.environment["VIPER_LAUNCH_METRICS"] == "1", let started = processStart() else { return }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { note in
            guard let token = observer, (note.object as? NSWindow)?.occlusionState.contains(.visible) == true else { return }
            NotificationCenter.default.removeObserver(token)
            observer = nil
            DispatchQueue.main.async {
                let elapsed = Date().timeIntervalSince(started) * 1_000
                print(String(format: "VIPER_LAUNCH_MS=%.1f", elapsed))
                fflush(stdout)
            }
        }
    }

    private static func processStart() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }
}
