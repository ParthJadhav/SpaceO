import Foundation

/// Whether a newer SpaceO release exists, from the same `/releases/latest` redirect `install.sh`
/// uses. Only `spaceo doctor` runs this; the daemon, MCP server, Viewer and setup never do.
///
/// It is advice, never a finding: any failure is nil, and nothing here downloads or stores
/// anything or affects doctor's result.
public struct UpdateCheck: Sendable, Equatable {
    public static let upgradeCommand =
        "curl -fsSL https://raw.githubusercontent.com/ParthJadhav/SpaceO/main/install.sh | bash"
    static let latestReleaseURL = URL(string: "https://github.com/ParthJadhav/SpaceO/releases/latest")!
    static let releaseTagPrefix = "https://github.com/ParthJadhav/SpaceO/releases/tag/v"
    static let deadline: TimeInterval = 3

    public let latestVersion: String
    public let isNewer: Bool

    public var releaseNotesURL: String { Self.releaseTagPrefix + latestVersion }

    /// Looks up the latest release once, waiting at most `deadline`.
    public static func run() -> UpdateCheck? {
        UpdateCheck(location: redirectLocation(of: latestReleaseURL, within: deadline),
                    cliVersion: SpaceOVersion.current)
    }

    /// `location` comes from the network and ends up in a terminal, so only this repository's
    /// exact release address is accepted, and only the parsed numbers are kept.
    init?(location: String?, cliVersion: String) {
        guard let location, location.hasPrefix(Self.releaseTagPrefix),
              let latest = Self.components(String(location.dropFirst(Self.releaseTagPrefix.count))),
              let current = Self.components(cliVersion) else { return nil }
        latestVersion = latest.map(String.init).joined(separator: ".")
        isNewer = current.lexicographicallyPrecedes(latest)
    }

    /// Exactly `N.N.N`. The round trip through `UInt` refuses signs, leading zeros and overflow.
    private static func components(_ version: String) -> [UInt]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in UInt(part).flatMap { String($0) == part ? $0 : nil } }
        return parts.count == 3 && numbers.count == 3 ? numbers : nil
    }

    /// The `update` object in `doctor --json`. `available` is null when the check was skipped or
    /// got no answer, which is different from being up to date.
    public static func payload(_ update: UpdateCheck?) -> [String: Any] {
        let newer = update.flatMap { $0.isNewer ? $0 : nil }
        return [
            "available": update?.isNewer as Any? ?? NSNull(),
            "latestVersion": update?.latestVersion as Any? ?? NSNull(),
            "upgradeCommand": newer.map { _ in upgradeCommand } as Any? ?? NSNull(),
            "releaseNotesURL": newer?.releaseNotesURL as Any? ?? NSNull(),
        ]
    }

    // MARK: - Request

    /// Sends one HEAD request and returns where it redirects, without following it.
    static func redirectLocation(of url: URL, within deadline: TimeInterval) -> String? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = deadline
        configuration.timeoutIntervalForResource = deadline

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        // URLSession's defaults name the OS build and the user's languages.
        request.setValue("SpaceO", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")

        let redirect = RefusedRedirect()
        let session = URLSession(configuration: configuration, delegate: redirect, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()
        // URLSession's own timeouts restart with activity; this wait is the actual bound.
        _ = redirect.finished.wait(timeout: .now() + deadline)
        return redirect.location
    }

    private final class RefusedRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let finished = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var stored: String?
        var location: String? { lock.withLock { stored } }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            lock.withLock { stored = response.value(forHTTPHeaderField: "Location") }
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            finished.signal()
        }
    }
}
