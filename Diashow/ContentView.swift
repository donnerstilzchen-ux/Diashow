import SwiftUI
import CoreGraphics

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
        .onAppear {
            // Schließen dieses Fensters wird ab hier in Ausblenden umgewandelt.
            state.attachMainWindowDelegateIfNeeded()
        }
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
                    Text("Diashow Special")
                        .font(.largeTitle.bold())
                    Text("Random order, no repeats per pass")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(titleColor)

                selectionControls

                Spacer()

                Text("Space bar pauses. Click changes the image.")
                    .font(.caption)
                    .foregroundStyle(hintColor)
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            adoptSquareWindowProportions()
            // Hintergrundbild in Fenstergröße nachladen (wurde beim
            // Ausblenden bzw. Beenden der Show freigegeben).
            state.loadWelcomeBackdrop()
        }
    }

    @ViewBuilder
    private var selectionControls: some View {
        if let selected = state.selectedFolderURL, state.selectedFolderHasImages {
            VStack(spacing: 12) {
                Text(selected.lastPathComponent)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Starts automatically after 5 minutes without input")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                startButton
                chooseOtherFolderButton
            }
            .contrastCard()
        } else if let selected = state.selectedFolderURL {
            VStack(spacing: 12) {
                Text(selected.lastPathComponent)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("No images in folder")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.85))
                chooseOtherFolderButton
            }
            .contrastCard()
        } else {
            Button {
                state.chooseFolder()
            } label: {
                Label("Open Folder…", systemImage: "folder")
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .foregroundStyle(.black)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.white))
            }
            .buttonStyle(.plain)
            .contrastCard()
        }
    }

    /// Primär-Button: weißer Hintergrund, schwarze Schrift — lesbar
    /// unabhängig vom Hintergrundbild.
    private var startButton: some View {
        Button {
            state.startSelectedFolder()
        } label: {
            Label("Start Show Now", systemImage: "play.fill")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .foregroundStyle(.black)
                .background(RoundedRectangle(cornerRadius: 10).fill(.white))
        }
        .buttonStyle(.plain)
    }

    /// Sekundär-Button: hell umrandeter, leicht aufgehellter Hintergrund
    /// auf der dunklen Karte.
    private var chooseOtherFolderButton: some View {
        Button {
            state.chooseFolder()
        } label: {
            Label("Different Folder…", systemImage: "folder")
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .foregroundStyle(.white)
                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.18)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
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
    /// Auf 512 Pixel heruntergerechnet: `NSImage(contentsOfFile:)`
    /// würde sonst alle Icon-Repräsentationen dauerhaft im statischen
    /// Speicher behalten, obwohl nur die Fenstergröße gebraucht wird.
    private static let appIconImage: NSImage? = {
        guard
            let path = Bundle.main.path(forResource: "Harlekin", ofType: "icns"),
            let image = NSImage(contentsOfFile: path),
            let cgImage = image.representations
                .compactMap({ $0 as? NSBitmapImageRep })
                .max(by: { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh })?.cgImage
        else { return nil }
        let longest = max(cgImage.width, cgImage.height)
        guard longest > 512 else { return image }
        let scale = Double(512) / Double(longest)
        let targetWidth = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let targetHeight = max(1, Int((Double(cgImage.height) * scale).rounded()))
        guard
            let context = CGContext(
                data: nil,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: targetWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return image }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let scaled = context.makeImage() else { return image }
        return NSImage(cgImage: scaled, size: NSSize(width: CGFloat(targetWidth), height: CGFloat(targetHeight)))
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

/// Dunkle, leicht undurchsichtige Karte hinter der Auswahl, damit Text und
/// Buttons unabhängig vom Hintergrundbild (Foto/App-Icon) lesbar bleiben.
private struct ContrastCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.25), lineWidth: 1))
    }
}

private extension View {
    func contrastCard() -> some View {
        modifier(ContrastCardModifier())
    }
}
