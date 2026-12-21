import Foundation

enum AppleScriptError: Error, CustomStringConvertible {
    case failed(String)
    var description: String {
        switch self { case .failed(let m): return m }
    }
}

enum AppleScriptRunner {
    /// Seconds one Apple event may wait for the target app. AppleScript's own default is two
    /// minutes per event, which would leave a workspace switch hanging on a frozen app.
    static let eventTimeout = 15

    static func withTimeout(_ source: String, seconds: Int) -> String {
        "with timeout of \(seconds) seconds\n\(source)\nend timeout"
    }

    @discardableResult
    static func run(_ source: String) throws -> NSAppleEventDescriptor {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: withTimeout(source, seconds: eventTimeout)) else {
            throw AppleScriptError.failed("could not compile script")
        }
        let result = script.executeAndReturnError(&error)
        if let error {
            let msg = error[NSAppleScript.errorMessage] as? String ?? "\(error)"
            throw AppleScriptError.failed(msg)
        }
        return result
    }

    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
