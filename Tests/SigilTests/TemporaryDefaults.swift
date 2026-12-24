import XCTest

extension XCTestCase {
    /// Empty `UserDefaults` for one test, stored in a temporary directory that is deleted afterwards.
    ///
    /// A plain suite name would leave a file in ~/Library/Preferences on every run:
    /// `removePersistentDomain` empties the domain, but macOS still keeps an empty plist for it.
    /// An absolute path as the suite name puts that plist where the test can delete it.
    func makeTemporaryDefaults() throws -> UserDefaults {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SigilTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try XCTUnwrap(UserDefaults(suiteName: directory.appendingPathComponent("defaults").path))
    }
}
