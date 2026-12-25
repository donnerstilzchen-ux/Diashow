import AppKit
import IOKit.pwr_mgt

/// Erkennt, ob in der Vordergrund-App gerade ein Video läuft.
///
/// Die Erkennung läuft über Power Assertions: Videoplayer und Browser setzen
/// bei Wiedergabe eine Assertion, um die Anzeige wach zu halten. Geprüft
/// wird nur die Vordergrund-App und nur deren eigene PID — Assertions
/// anderer Prozesse (z. B. OpenCode oder Handoff) zählen nicht.
///
/// Zählen für Videoplayer: `PreventUserIdleDisplaySleep`,
/// `PreventUserIdleSystemSleep` und `NoDisplaySleepAssertion` (VLC setzt
/// bei Wiedergabe nur letztere). Browser setzen bei Wiedergabe
/// Assertions mit den Namen `video-playing` bzw. `audio-playing` —
/// unabhängig vom Typ, daher zählt für alle Apps der Name (siehe unten).
/// Für Browser zählen zusätzlich die beiden Anzeigetypen, damit reine
/// `PreventUserIdleSystemSleep`-Assertions (z. B. Downloads) den
/// Auto-Start nicht verzögern. `UserIsActive` zählt nicht: VLC hält
/// sie auch bei Pause, `NoDisplaySleepAssertion` gibt es dagegen bei
/// Pause frei. Schlägt die Abfrage fehl, gilt es als „kein Video“
/// (fail-open), damit ein Fehler in der Erkennung den Auto-Start nicht
/// dauerhaft blockiert.
enum VideoPlaybackDetector {
    private enum AppKind {
        case videoPlayer
        case browser
    }

    private static let whitelisted: [String: AppKind] = [
        // Videoplayer: alle drei Assertion-Typen.
        "com.apple.QuickTimePlayerX": .videoPlayer,
        "com.apple.TV": .videoPlayer,
        "org.videolan.vlc": .videoPlayer,
        "com.eltima.elmedia6.mas": .videoPlayer,
        "com.eltima.elmedia6": .videoPlayer,
        "io.github.iina.iina": .videoPlayer,
        "com.plexapp.plex": .videoPlayer,
        // Browser: nur die beiden Anzeigetypen, nicht PreventUserIdleSystemSleep.
        "com.apple.Safari": .browser,
        "org.mozilla.firefox": .browser,
        "net.librewolf.librewolf": .browser,
        "com.google.Chrome": .browser,
        "com.microsoft.Edge": .browser,
        "com.brave.Browser": .browser,
        "company.thebrowser.Browser": .browser,
        "com.operasoftware.Opera": .browser,
        "com.vivaldi.Vivaldi": .browser,
        "org.chromium.Chromium": .browser,
    ]

    /// Wert von `kIOPMAssertPreventUserIdleDisplaySleep`.
    private static let displaySleepAssertion = "PreventUserIdleDisplaySleep"
    /// Wert von `kIOPMAssertPreventUserIdleSystemSleep`.
    private static let systemSleepAssertion = "PreventUserIdleSystemSleep"
    /// Wert von `kIOPMAssertionTypeNoDisplaySleep`.
    private static let noDisplaySleepAssertion = "NoDisplaySleepAssertion"

    static func isVideoPlayingInFrontmostApp() -> Bool {
        guard
            let frontmost = NSWorkspace.shared.frontmostApplication,
            let bundleID = frontmost.bundleIdentifier,
            let kind = whitelisted[bundleID]
        else { return false }

        var assertionsByPID: Unmanaged<CFDictionary>?
        guard
            IOPMCopyAssertionsByProcess(&assertionsByPID) == kIOReturnSuccess,
            let unmanaged = assertionsByPID
        else { return false }
        // takeRetainedValue übergibt die Verantwortung an ARC; danach gilt
        // normale Swift-Speicherverwaltung, kein manueller CFRelease.
        let raw = unmanaged.takeRetainedValue()

        guard
            let byPID = raw as? [AnyHashable: Any],
            let entries = byPID[NSNumber(value: frontmost.processIdentifier)] as? [Any]
        else { return false }

        for entry in entries {
            guard
                let assertion = entry as? [String: Any],
                let type = assertion["AssertType"] as? String,
                let level = assertion["AssertLevel"] as? NSNumber,
                level.int32Value == Int32(kIOPMAssertionLevelOn)
            else { continue }

            // Browser (und ggf. Player) benennen Wiedergabe-Assertions
            // `video-playing` / `audio-playing`, unabhängig vom Typ —
            // z. B. setzt LibreWolf `NoIdleSleepAssertion` für Audio.
            // Bei Pause werden diese Assertions freigegeben.
            if let name = assertion["AssertName"] as? String {
                let lowered = name.lowercased()
                if lowered.contains("video-playing") || lowered.contains("audio-playing") {
                    return true
                }
            }

            switch kind {
            case .videoPlayer:
                if type == displaySleepAssertion
                    || type == systemSleepAssertion
                    || type == noDisplaySleepAssertion {
                    return true
                }
            case .browser:
                if type == displaySleepAssertion || type == noDisplaySleepAssertion {
                    return true
                }
            }
        }
        return false
    }
}
