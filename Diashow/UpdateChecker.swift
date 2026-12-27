import Foundation

/// Ergebnis einer manuellen Update-Prüfung gegen die GitHub-Releases.
enum UpdateCheckOutcome {
    case upToDate(currentVersion: String, latestVersion: String)
    case updateAvailable(currentVersion: String, latestVersion: String, releaseURL: URL)
    case failed(Error)
}

enum UpdateCheckError: Error {
    /// Die installierte Version konnte nicht aus der Info.plist gelesen werden.
    case unknownLocalVersion
    /// Der Server hat nicht mit HTTP 200 geantwortet.
    case serverError
}

/// Prüft die neueste GitHub-Release der App gegen die installierte Version.
/// Nur manuell aufgerufen (Hilfemenü) — kein automatisches Polling.
enum UpdateChecker {
    private static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/donnerstilzchen-ux/Diashow/releases/latest"
    )!

    /// Aus `MARKETING_VERSION` generiert (`CFBundleShortVersionString`).
    static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Prüft, ob `latest` neuer als `current` ist. Akzeptiert ein optionales
    /// führendes „v“ und fehlende Komponenten („1.0“ gilt als „1.0.0“).
    static func isNewer(_ latest: String, than current: String) -> Bool {
        let latestParts = versionComponents(latest)
        let currentParts = versionComponents(current)
        for index in 0..<max(latestParts.count, currentParts.count) {
            let latestValue = index < latestParts.count ? latestParts[index] : 0
            let currentValue = index < currentParts.count ? currentParts[index] : 0
            if latestValue != currentValue {
                return latestValue > currentValue
            }
        }
        return false
    }

    static func checkForUpdate() async -> UpdateCheckOutcome {
        guard let current = currentVersion else {
            return .failed(UpdateCheckError.unknownLocalVersion)
        }
        do {
            let release = try await fetchLatestRelease(currentVersion: current)
            let latest = release.tagName.trimmingPrefix("v")
            if isNewer(latest, than: current) {
                return .updateAvailable(
                    currentVersion: current,
                    latestVersion: latest,
                    releaseURL: release.htmlURL
                )
            }
            return .upToDate(currentVersion: current, latestVersion: latest)
        } catch {
            return .failed(error)
        }
    }

    private static func fetchLatestRelease(currentVersion: String) async throws -> LatestRelease {
        var request = URLRequest(url: latestReleaseURL)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Diashow/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw UpdateCheckError.serverError
        }
        return try JSONDecoder().decode(LatestRelease.self, from: data)
    }

    private static func versionComponents(_ version: String) -> [Int] {
        version
            .trimmingCharacters(in: .whitespaces)
            .trimmingPrefix("v")
            .split(separator: "-").first?
            .split(separator: ".")
            .compactMap { Int($0) } ?? []
    }

    private struct LatestRelease: Decodable {
        let tagName: String
        let htmlURL: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }
}

private extension String {
    func trimmingPrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }
}
