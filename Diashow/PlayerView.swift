import SwiftUI
import AppKit

/// Unsichtbare View als Backup-Tastaturempfänger:läuft sie an, weil der
/// lokale Event-Monitor in `AppState` verarbeitete Tasten verbraucht,
/// erreicht die Responder-Kette hier nie etwas Verarbeitetes — es kann also
/// nie zu Doppelauslösungen kommen.
private final class KeyCatcherView: NSView {
    var onKeyDown: ((NSEvent) -> Bool)?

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
}

/// Bindet die KeyCatcherView in die SwiftUI-Hierarchie ein.
private struct KeyCatcher: NSViewRepresentable {
    let onKeyDown: (NSEvent) -> Bool

    func makeNSView(context: Context) -> KeyCatcherView {
        let view = KeyCatcherView()
        view.onKeyDown = onKeyDown
        return view
    }

    func updateNSView(_ nsView: KeyCatcherView, context: Context) {
        nsView.onKeyDown = onKeyDown
    }
}

struct PlayerView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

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
        .background(KeyCatcher { event in
            state.handleKeyEvent(event)
        })
        .contentShape(Rectangle())
        .onTapGesture {
            state.goNext()
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > 40 else { return }
                    if dx < 0 {
                        state.goNext()
                    } else {
                        state.goPrevious()
                    }
                }
        )
        .overlay(alignment: .bottom) {
            counterHUD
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

    private var counterHUD: some View {
        Text("\(state.currentIndex + 1) / \(state.items.count)")
            .font(.system(size: 14, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.45), in: Capsule())
            .opacity(state.showCounter ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: state.showCounter)
            .padding(.bottom, 24)
    }
}