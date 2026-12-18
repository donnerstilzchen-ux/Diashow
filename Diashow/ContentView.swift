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
                    Text("Diashow")
                        .font(.largeTitle.bold())
                    Text("Wähle einen Ordner mit Bildern,\num die Diashow zu starten.")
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

                Text("Leertaste für Pause. Klicken wechselt das Bild.")
                    .font(.caption)
                    .foregroundStyle(hintColor)
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Das zuletzt gezeigte Bild als Hintergrund; ohne Bild (erster Start)
    /// erscheint stattdessen das neutrale Platzhalter-Symbol.
    @ViewBuilder
    private var backgroundLayer: some View {
        if let image = state.lastImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .aspectRatio(contentMode: .fill)
                .overlay(.black.opacity(0.35)) // Abdunkeln, damit der Text lesbar bleibt
        } else {
            Color(nsColor: .windowBackgroundColor)
        }
    }

    private var titleColor: some ShapeStyle {
        state.lastImage == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white)
    }

    private var hintColor: some ShapeStyle {
        state.lastImage == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.white.opacity(0.7))
    }
}
