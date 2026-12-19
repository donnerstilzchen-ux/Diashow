import SwiftUI
import AppKit

/// Unsichtbare View als Backup-Tastaturempfänger:läuft sie an, weil der
/// lokale Event-Monitor in `AppState` verarbeitete Tasten verbraucht,
/// erreicht die Responder-Kette hier nie etwas Verarbeitetes — es kann also
/// nie zu Doppelauslösungen kommen.
private final class KeyCatcherView: NSView {
    var onKeyDown: ((NSEvent) -> Bool)?
    /// Wird aufgerufen, wenn macOS die ESC-Taste als „Cancel"-Aktivierung
    //  in die Responder-Kette umleitet (der Standardweg der ESC-Taste).
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Diese View wird erste Responderin, damit sie Tastendrücke erhält.
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true {
            super.keyDown(with: event) // unbekannte Taste -> System-Piepton
        }
    }

    // macOS leitet die ESC-Taste systemseitig als „cancelOperation:"-Aktivierung
    // in die Responder-Kette um, bevor sie als normaler keyDown (keyCode 53)
    // ankommt. Darum wird ESC hier zusätzlich direkt abgefangen.
    override func cancelOperation(_ sender: Any?) {
        if let onCancel {
            onCancel()
        } else {
            super.cancelOperation(sender)
        }
    }
}

/// Bindet die KeyCatcherView in die SwiftUI-Hierarchie ein.
private struct KeyCatcher: NSViewRepresentable {
    let onKeyDown: (NSEvent) -> Bool
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyCatcherView {
        let view = KeyCatcherView()
        view.onKeyDown = onKeyDown
        view.onCancel = onCancel
        return view
    }

    func updateNSView(_ nsView: KeyCatcherView, context: Context) {
        nsView.onKeyDown = onKeyDown
        nsView.onCancel = onCancel
    }
}

struct PlayerView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            // Untere Ebene: das alte Bild, blendet synchronous zur Überblendung
            // von 1 auf 0 aus, damit beide Bilder gleichzeitig sichtbar sind
            // und das alte nicht hart abgeschnitten wird.
            if let outgoing = state.outgoingImage {
                Image(nsImage: outgoing)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .opacity(state.outgoingOpacity)
            }

            // Obere Ebene: das neue Bild, blendet von 0 auf 1 ein.
            if let image = state.currentImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .id(state.currentIndex)
                    .transition(.opacity)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .background(KeyCatcher(onKeyDown: { event in
            state.handleKeyEvent(event)
        }, onCancel: {
            state.stop()
        }))
        .contentShape(Rectangle())
        .onTapGesture {
            state.goNext()
        }
        .overlay(alignment: .bottom) {
            filenameHUD
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Keine Bilder im Ordner")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Lege JPG-, PNG-, HEIC-, TIFF-, GIF-, BMP- oder WebP-Dateien in den Ordner.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
    }

    private var filenameHUD: some View {
        Text(state.currentFilename)
            .font(.system(size: 14, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.45), in: Capsule())
            .opacity(state.showFilename ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: state.showFilename)
            .padding(.bottom, 24)
    }
}