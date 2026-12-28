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
            // Bedienungsanleitung.
            CommandGroup(replacing: .help) {
                Button("Diashow Help") {
                    HelpWindowController.shared.showHelp()
                }

                Divider()

                Button("Check for Updates") {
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
            Button(state.isAutoAdvancing ? "Pause" : "Resume") {
                state.toggleAutoAdvance()
            }
            // Im Vollbild bleibt das Menü hinter dem Vollbild versteckt;
            // der Bildwechsel geht dort per Klick, also Eintrag ausblenden.
            if !state.isFullScreen {
                Button("Next Image") {
                    state.goNext()
                }
            }
            Button("Stop") {
                state.stop()
            }
        } else {
            Button("Choose Folder…") {
                state.chooseFolder()
            }
            Button("Start Show") {
                state.startSelectedFolder()
            }
            .disabled(!state.canStartSelectedFolder)
        }

        Divider()

        Button(state.isWindowVisible ? "Hide Window" : "Show Window") {
            if state.isWindowVisible {
                state.hideMainWindow()
            } else {
                state.showMainWindow()
            }
        }

        Divider()

        Button("Quit Diashow") {
            NSApp.terminate(nil)
        }
    }
}
