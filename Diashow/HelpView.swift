import SwiftUI
import AppKit

/// Bedienungsanleitung der App, angezeigt im Hilfemenü unter „Diashow Hilfe“.
struct HelpView: View {
    private static let supportedFormats = "JPG, JPEG, PNG, HEIC, HEIF, TIFF, GIF, BMP und WebP"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                section("1. Ordner wählen") {
                    Text("Klicken Sie auf „Ordner öffnen…“, um einen Ordner mit Bildern zu wählen. Bei einem bereits gewählten Ordner steht „Anderer Ordner…“ zur Verfügung.")
                    Text("Unterstützt werden die Formate \(Self.supportedFormats). Auch Bilder in Unterordnern des gewählten Ordners werden eingeschlossen.")
                    Text("Die Auswahl wird nur gespeichert – die Show startet noch nicht sofort. Enthält der Ordner keine unterstützten Bilder, wird keine Show gestartet.")
                }

                section("2. Show starten") {
                    Text("„Show jetzt starten“ startet die Show sofort im Vollbild.")
                    Text("Andernfalls startet die Show automatisch, nachdem Sie 5 Minuten lang in keiner App eine Eingabe gemacht haben – auch dann, wenn Diashow im Hintergrund läuft.")
                    Text("Läuft im Vordergrund gerade ein Video (z. B. in einem Videoplayer oder Browser), wartet der automatische Start, bis das Video endet oder pausiert. Der manuelle Start mit „Show jetzt starten“ wartet nicht.")
                    Text("Nach dem Stoppen bleibt der Ordner gespeichert: Die Show startet nach weiteren 5 Minuten ohne Eingabe von selbst wieder.")
                }

                section("3. Während der Show") {
                    Text("Die Bilder werden in zufälliger Reihenfolge gezeigt. Jedes Bild kommt genau einmal pro Durchlauf; danach wird die Reihenfolge neu gemischt.")
                    Text("Die Show wechselt automatisch alle 5 Sekunden mit einer Überblendung zum nächsten Bild.")
                    Text("Klicken Sie auf das Bild, um sofort zum nächsten Bild zu wechseln.")
                    Text("Der Mauszeiger verschwindet nach 3 Sekunden ohne Bewegung und erscheint wieder, sobald Sie die Maus bewegen.")
                }

                section("4. Pause und Bildinformationen") {
                    Text("Die Leertaste hält die Show an oder setzt sie fort. Beim Fortsetzen wechselt die Show sofort zum nächsten Bild und fährt dann wieder mit dem automatischen Wechsel fort.")
                    Text("Solange die Show pausiert ist, zeigt eine Anzeige unten den Dateinamen, die Bildmaße, das Aufnahmedatum (aus den EXIF-Daten, sofern vorhanden) und die Position, z. B. „17 / 240“.")
                }

                section("5. Show beenden") {
                    Text("ESC oder eine beliebige andere Taste beendet die Show und kehrt zur Ordnerauswahl zurück.")
                    Text("Das Schließen des Fensters (⌘W) beendet eine laufende Show ebenfalls zuerst und blendet das Fenster danach aus.")
                    Text("Im Menüleisten-Menü steht zusätzlich der Eintrag „Stoppen“ zur Verfügung.")
                }

                section("6. Hintergrundbetrieb und Menüleiste") {
                    Text("Das Schließen des Fensters beendet Diashow nicht: Die App läuft im Hintergrund weiter, ohne Dock-Symbol, und bleibt über das Symbol in der Menüleiste erreichbar.")
                    Text("Dort stehen der aktuelle Status, „Ordner wählen…“, „Show starten“, „Pause“ / „Fortsetzen“, „Nächstes Bild“ (außer im Vollbild), „Stoppen“, „Fenster einblenden“ / „Fenster ausblenden“ und „Diashow beenden“ zur Verfügung.")
                    Text("Der automatische Start nach 5 Minuten ohne Eingabe läuft auch im Hintergrund weiter.")
                }

                section("7. Updates prüfen") {
                    Text("Updates werden nur manuell geprüft: Hilfemenü → „Nach Updates suchen“. Beim Start und im Hintergrund findet keine Prüfung statt.")
                    Text("Ist eine neuere Version verfügbar, öffnet der „Download“-Button im Dialog die Release-Seite im Browser. Den Download und die Installation nehmen Sie dort selbst vor.")
                }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Bedienungsanleitung")
                .font(.largeTitle.bold())
            Text("Diashow – zufällige Bildershow ohne Wiederholungen pro Durchlauf")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let version = UpdateChecker.currentVersion {
                Text("Version \(version)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.bold())
            content()
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Öffnet die Bedienungsanleitung in einem eigenen, wiederverwendeten Fenster.
///
/// Als `NSPanel` angelegt, damit `AppState` es nicht mit dem Hauptfenster
/// verwechselt (das nur normale, nicht-Panels erkennt).
final class HelpWindowController {
    static let shared = HelpWindowController()

    private var panel: NSPanel?

    private init() {}

    func showHelp() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Diashow Hilfe"
        panel.identifier = NSUserInterfaceItemIdentifier("DiashowHelpWindow")
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 520, height: 400)
        panel.contentViewController = NSHostingController(rootView: HelpView())
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }
}
