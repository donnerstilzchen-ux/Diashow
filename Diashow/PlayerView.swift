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

            // Untere Ebene: das alte Bild bleibt deckend stehen und dient als
            // inaktive Basis. Das neue blendet oben *darauf* ein (0 auf 1),
            // dadurch ergibt sich beim Überblenden eine konstante Helligkeit
            // ((1-t)·alt + t·neu) statt eines dunklen Knicks in der Mitte.
            if let outgoing = state.outgoingImage {
                Image(nsImage: outgoing)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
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
            ZStack(alignment: .bottomTrailing) {
                infoHUD
                counterHUD
            }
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

    /// Info-Leiste unten: Dateiname, Maße und Aufnahmedatum, mittig.
    /// Sichtbar nur, solange die Diashow angehalten ist.
    private var infoHUD: some View {
        VStack(alignment: .center, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "pause.fill")
                Text(state.currentFilename)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(.white.opacity(0.85))

            if let dimensions = state.currentMetadata.dimensions {
                Text(dimensions)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
            }

            if let takenDate = state.currentMetadata.takenDate {
                Text(takenDate)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: .infinity, alignment: .center)
        .opacity(state.isAutoAdvancing ? 0 : 1)
        .animation(.easeInOut(duration: 0.25), value: state.isAutoAdvancing)
        .padding(.bottom, 24)
    }

    /// Abspielposition unten rechts, z. B. "17 / 240". Sichtbar nur, solange
    /// die Diashow angehalten ist.
    private var counterHUD: some View {
        Text(state.progressText)
            .font(.system(size: 14, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.85))
            .opacity(state.isAutoAdvancing ? 0 : 1)
            .animation(.easeInOut(duration: 0.25), value: state.isAutoAdvancing)
            .padding(.trailing, 24)
            .padding(.bottom, 24)
    }
}