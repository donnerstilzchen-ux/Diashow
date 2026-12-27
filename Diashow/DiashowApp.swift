import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Beim Schließen des Fensters soll die App im Hintergrund weiterlaufen
    /// (Menüleisten-Symbol, Idle-Auto-Start) statt beendet zu werden.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

}

@main
struct DiashowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
        }
        .defaultSize(width: 720, height: 720)
        .commands {
            // Ersetzt den Standard-Eintrag „Diashow Help“ durch die
            // deutsche Bedienungsanleitung.
            CommandGroup(replacing: .help) {
                Button("Diashow Hilfe") {
                    HelpWindowController.shared.showHelp()
                }

                Divider()

                Button("Nach Updates suchen") {
                    state.checkForUpdates()
                }
                .disabled(state.isCheckingForUpdates)
            }
        }

        MenuBarExtra {
            MenuBarContent(state: state)
        } label: {
            MenuBarLabel(state: state)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Symbol in der Menüleiste: Bilderstapel, wenn keine Show läuft, sonst
/// Play/Pause je nach Auto-Advance.
private struct MenuBarLabel: View {
    @ObservedObject var state: AppState

    var body: some View {
        Image(systemName: state.menuBarIconName)
    }
}

/// Menü der Menüleisten-Schaltfläche: Status, Steuerung und Fenster.
private struct MenuBarContent: View {
    @ObservedObject var state: AppState

    var body: some View {
        Text(state.statusText)
            .disabled(true)

        Divider()

        if state.isPlaying {
            Button(state.isAutoAdvancing ? "Pause" : "Fortsetzen") {
                state.toggleAutoAdvance()
            }
            // Im Vollbild bleibt das Menü hinter dem Vollbild versteckt;
            // der Bildwechsel geht dort per Klick, also Eintrag ausblenden.
            if !state.isFullScreen {
                Button("Nächstes Bild") {
                    state.goNext()
                }
            }
            Button("Stoppen") {
                state.stop()
            }
        } else {
            Button("Ordner wählen…") {
                state.chooseFolder()
            }
            Button("Show starten") {
                state.startSelectedFolder()
            }
            .disabled(!state.canStartSelectedFolder)
        }

        Divider()

        Button(state.isWindowVisible ? "Fenster ausblenden" : "Fenster einblenden") {
            if state.isWindowVisible {
                state.hideMainWindow()
            } else {
                state.showMainWindow()
            }
        }

        Divider()

        Button("Diashow beenden") {
            NSApp.terminate(nil)
        }
    }
}
