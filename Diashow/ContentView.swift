import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Group {
            if state.folderURL == nil {
                WelcomeView()
            } else {
                PlayerView()
            }
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}

private struct WelcomeView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ZStack {
            backgroundLayer

            VStack(spacing: 24) {
                Spacer()

                VStack(spacing: 8) {
                    Text("Diashow Spezial")
                        .font(.largeTitle.bold())
                    Text("Zufall ohne Wiederholungen pro Durchlauf")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(titleColor)

                Button {
                    state.chooseFolder()
                } label: {
                    Label("Ordner öffnen…", systemImage: "folder")
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
                .controlSize(.large)

                Spacer()

                Text("Leertaste für Pause. Mausklick wechselt das Bild.")
                    .font(.caption)
                    .foregroundStyle(hintColor)
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            adoptSquareWindowProportions()
        }
    }

    /// Bringt die Fensterproportionen auf quadratisch, damit das
    /// (quadratische) Icon ohne übermäßigen Beschnitt passt.
    private func adoptSquareWindowProportions() {
        guard let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) else { return }
        window.contentAspectRatio = NSSize(width: 1, height: 1)
        let side = max(window.frame.width, window.frame.height)
        window.setContentSize(NSSize(width: side, height: side))
    }

    /// Das App-Icon (aus dem Icon-Asset "Harlekin") als Hintergrundbild.
    private static let appIconImage: NSImage? = {
        guard let path = Bundle.main.path(forResource: "Harlekin", ofType: "icns") else { return nil }
        return NSImage(contentsOfFile: path)
    }()

    @ViewBuilder
    private var backgroundLayer: some View {
        if let image = state.lastImage {
            // Rückkehr zur Ordnerauswahl: das zuletzt gezeigte Bild.
            backgroundImage(image)
        } else if let icon = Self.appIconImage {
            // Erster Start der App: das App-Icon.
            backgroundImage(icon)
        } else {
            Color(nsColor: .windowBackgroundColor)
        }
    }

    /// Füllt ein Bild als Hintergrund und dimmt es, damit der Text lesbar bleibt.
    private func backgroundImage(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .aspectRatio(contentMode: .fill)
            .overlay(.black.opacity(0.35))
    }

    private var titleColor: some ShapeStyle {
        state.lastImage == nil && Self.appIconImage == nil
            ? AnyShapeStyle(.secondary)
            : AnyShapeStyle(.white)
    }

    private var hintColor: some ShapeStyle {
        state.lastImage == nil && Self.appIconImage == nil
            ? AnyShapeStyle(.tertiary)
            : AnyShapeStyle(.white.opacity(0.7))
    }
}
