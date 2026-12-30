import SwiftUI
import AppKit

/// Zeichnet ein rohes `CGImage` direkt in eine `NSView`, ohne eine
/// `NSImage`-Hülle zu erzeugen. `Image(nsImage:)` / `NSImage(cgImage:)`
/// halten das Raster nach Freigabe dauerhaft resident (siehe
/// `ImageCache`), daher diese eigene Anzeige für Diashow und
/// Willkommens-Hintergrund.
enum CGImageContentMode {
    case fit
    case fill
}

struct CGImageView: NSViewRepresentable {
    let cgImage: CGImage
    var contentMode: CGImageContentMode

    func makeNSView(context: Context) -> CGImageDrawingView {
        let view = CGImageDrawingView()
        view.contentMode = contentMode
        view.cgImage = cgImage
        return view
    }

    func updateNSView(_ nsView: CGImageDrawingView, context: Context) {
        nsView.contentMode = contentMode
        if nsView.cgImage !== cgImage {
            nsView.cgImage = cgImage
        }
    }
}

final class CGImageDrawingView: NSView {
    var contentMode: CGImageContentMode = .fit {
        didSet { needsDisplay = true }
    }

    var cgImage: CGImage? {
        didSet {
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let cgImage, let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .high
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let rect: CGRect
        switch contentMode {
        case .fit:
            rect = CGRect.fit(imageSize: imageSize, in: bounds)
        case .fill:
            rect = CGRect.fill(imageSize: imageSize, in: bounds)
        }
        context.draw(cgImage, in: rect)
    }
}

private extension CGRect {
    /// Größtes Rechteck mit Seitenverhältnis `imageSize`, ganz in `in`.
    static func fit(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(origin: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), size: size)
    }

    /// Kleinstes Rechteck mit Seitenverhältnis `imageSize`, das `in` bedeckt.
    static func fill(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(origin: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), size: size)
    }
}
