import SwiftUI
import AppKit

/// Bedienungsanleitung der App, angezeigt im Hilfemenü unter „Diashow Hilfe“.
struct HelpView: View {
    private var supportedFormats: String {
        String(localized: "help.formats")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                section(String(localized: "help.section.1")) {
                    Text(String(format: NSLocalizedString("help.section.1.p1", comment: ""), supportedFormats))
                    Text(String(localized: "help.section.1.p2"))
                    Text(String(localized: "help.section.1.p3"))
                }

                section(String(localized: "help.section.2")) {
                    Text(String(localized: "help.section.2.p1"))
                    Text(String(localized: "help.section.2.p2"))
                }

                section(String(localized: "help.section.3")) {
                    Text(String(localized: "help.section.3.p1"))
                    Text(String(localized: "help.section.3.p2"))
                }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "help.title"))
                .font(.largeTitle.bold())
            Text(String(localized: "help.manualTitle"))
                .font(.callout)
                .foregroundStyle(.secondary)
            if let version = UpdateChecker.currentVersion {
                Text(String(format: NSLocalizedString("help.version", comment: ""), version))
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
        panel.title = String(localized: "help.title")
        panel.identifier = NSUserInterfaceItemIdentifier("DiashowHelpWindow")
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 520, height: 400)
        panel.contentViewController = NSHostingController(rootView: HelpView())
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }
}
