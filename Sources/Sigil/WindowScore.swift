import CoreGraphics
import Foundation

// ─────────────────────────────────────────────────────────────────────────────────────────────
// Window switcher ranking — tune here.
//
// score = recencyWeight × recency + audioWeight × audio + contentWeight × content
//       + titleWeight × title            (every value is 0…1)
//
// Windows are first split into "visible" and "covered"; the score only orders windows inside
// each part.
// ─────────────────────────────────────────────────────────────────────────────────────────────
enum WindowScoreConfig {
    /// Last interacted. The most recently used window (other than the current one) gets the
    /// full weight; each step further back multiplies by `recencyStep`.
    static let recencyWeight = 50.0
    /// The window's app is writing to an audio output.
    static let audioWeight = 20.0
    /// Share of recent samples in which the window's picture changed.
    static let contentWeight = 15.0
    /// The window's title changed recently; fades to nothing over `titleFadeSeconds`.
    static let titleWeight = 10.0

    /// Recency falloff per step back in the most-recently-used list (1.0, 0.8, 0.64, …).
    static let recencyStep = 0.8
    /// Seconds over which a title change fades from full value to zero.
    static let titleFadeSeconds = 120.0
    /// How many recent picture comparisons the content share is taken over.
    static let contentSampleWindow = 5
    /// Content share above which the green ● marker shows.
    static let contentMarkerThreshold = 0.2

    /// Share of a window's area that must be showing for it to count as "visible".
    static let visibleAreaThreshold = 0.25

    /// Seconds between background samples (titles, front window, pictures). At most 3.
    static let sampleInterval: TimeInterval = 2.0
    /// Whether the tracker takes background pictures of windows. Off removes the content
    /// criterion and cached previews; previews are then captured only when the switcher opens.
    static let backgroundSampling = false
}

/// Which half of the list a window belongs to. Visible windows always come first.
enum WindowPart: Int {
    case visible = 0
    case covered = 1
}

/// What the tracker knows about one window at the moment the switcher opens.
struct WindowSignals: Equatable {
    /// 0 = most recently used window other than the current one; nil = never used.
    var recencyRank: Int?
    var audio: Bool
    /// 0…1.
    var contentChangeShare: Double
    /// nil = the title has not changed while Sigil was watching.
    var secondsSinceTitleChange: Double?
}

struct WindowCandidate: Equatable {
    let id: CGWindowID
    let part: WindowPart
    /// The window the user is in right now.
    let isCurrent: Bool
    /// 0 = frontmost.
    let zIndex: Int
    let signals: WindowSignals
}

enum WindowScore {
    static func score(_ s: WindowSignals) -> Double {
        WindowScoreConfig.recencyWeight * recencyValue(s)
            + WindowScoreConfig.audioWeight * (s.audio ? 1 : 0)
            + WindowScoreConfig.contentWeight * min(max(s.contentChangeShare, 0), 1)
            + WindowScoreConfig.titleWeight * titleValue(s)
    }

    /// Which green markers a tile shows: ♪ for audio, ● for content or title activity.
    static func markers(_ s: WindowSignals) -> (audio: Bool, activity: Bool) {
        (s.audio, s.contentChangeShare > WindowScoreConfig.contentMarkerThreshold || titleValue(s) > 0)
    }

    /// Visible before covered; the current window last in its part; then score, then the more
    /// recently used window, then front-to-back.
    static func sorted(_ candidates: [WindowCandidate]) -> [WindowCandidate] {
        candidates.sorted { a, b in
            if a.part != b.part { return a.part.rawValue < b.part.rawValue }
            if a.isCurrent != b.isCurrent { return !a.isCurrent }
            let scoreA = score(a.signals), scoreB = score(b.signals)
            if abs(scoreA - scoreB) > 1e-9 { return scoreA > scoreB }
            let rankA = a.signals.recencyRank ?? Int.max, rankB = b.signals.recencyRank ?? Int.max
            if rankA != rankB { return rankA < rankB }
            return a.zIndex < b.zIndex
        }
    }

    /// The ranked list the switcher shows. Empty when the only window is the one the user is
    /// already in: there is nowhere to switch to.
    static func listable(_ candidates: [WindowCandidate]) -> [WindowCandidate] {
        guard candidates.contains(where: { !$0.isCurrent }) else { return [] }
        return sorted(candidates)
    }

    private static func recencyValue(_ s: WindowSignals) -> Double {
        guard let rank = s.recencyRank, rank >= 0 else { return 0 }
        return pow(WindowScoreConfig.recencyStep, Double(rank))
    }

    private static func titleValue(_ s: WindowSignals) -> Double {
        guard let seconds = s.secondsSinceTitleChange else { return 0 }
        return min(max(1 - seconds / WindowScoreConfig.titleFadeSeconds, 0), 1)
    }
}
