import CoreAudio
import Foundation

/// Which apps are playing sound right now.
///
/// CoreAudio names the process that writes to the audio output. That is often a helper (Chrome
/// plays every tab through one shared audio-service process), so each such process is walked up
/// its parent chain to the first process that owns windows. The chain ends at the app: nothing
/// in it tells one window of that app from another, so every window of the owner counts.
enum AudioActivity {
    /// Longest parent chain followed before giving up.
    private static let maxHops = 16

    /// The one entry point the tracker uses. A more precise source (one that can name the exact
    /// window) can replace this without touching the scoring.
    static func pidsPlayingAudio(windowOwners: Set<pid_t>) -> Set<pid_t> {
        let audioPIDs = outputtingPIDs()
        guard !audioPIDs.isEmpty else { return [] }
        return owners(of: audioPIDs, windowOwners: windowOwners, parent: parentPID)
    }

    /// Walks each audio PID up `parent` until it reaches a PID in `windowOwners`. A chain that
    /// reaches launchd, has no parent, loops, or runs too long names no owner.
    static func owners(
        of audioPIDs: [pid_t], windowOwners: Set<pid_t>, parent: (pid_t) -> pid_t?
    ) -> Set<pid_t> {
        var result = Set<pid_t>()
        for start in audioPIDs {
            var pid = start
            for _ in 0...maxHops {
                if pid <= 1 { break }
                if windowOwners.contains(pid) {
                    result.insert(pid)
                    break
                }
                guard let next = parent(pid) else { break }
                pid = next
            }
        }
        return result
    }

    /// PIDs whose CoreAudio process object reports that it is running output.
    static func outputtingPIDs() -> [pid_t] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }

        var pids: [pid_t] = []
        for object in objects {
            guard let running: UInt32 = property(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)),
                  running != 0,
                  let pid: pid_t = property(object, kAudioProcessPropertyPID, pid_t(0)), pid > 0
            else { continue }
            pids.append(pid)
        }
        return pids
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    private static func parentPID(_ pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var length = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &length, nil, 0) == 0, length > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
