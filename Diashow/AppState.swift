import SwiftUI
import AppKit
import CoreGraphics

/// Ein einzelnes Bild in der Diashow.
struct SlideshowItem: Identifiable {
    let url: URL

    var id: String { url.path }

    var name: String {
        url.deletingPathExtension().lastPathComponent
    }
}

/// Kleiner In-Memory-Cache, damit große Ordner flüssig durchgeschaltet werden.
enum ImageCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(at url: URL) -> NSImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let image = NSImage(contentsOf: url)
        if let image {
            cache.setObject(image, forKey: key)
        }
        return image
    }
}

@MainActor
final class AppState: ObservableObject {
    static let imageFileExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp",
    ]

    /// Globaler Tastatur-Monitor. Die Instanzen werden behalten, damit der
    /// Monitor-Token nie früher freigegeben wird als die App.
    private static var allInstances: [AppState] = []
    private var keyboardMonitor: Any?

    init() {
        Self.allInstances.append(self)
        // Tastatureingaben appweit abfangen, unabhängig davon, welche View
        // gerade den erstenResponder ist. Verarbeitete Tasten werden verbraucht;
        // unbekannte Tasten laufen an die Responder-Kette weiter (Piepton).
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let consumed = MainActor.assumeIsolated {
                Self.allInstances.contains { $0.handleKeyEvent(event) }
            }
            return consumed ? nil : event
        }
        // Mausbewegungen beobachten, um den Zeiger bei Inaktivität wieder
        // auszublenden.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { event in
            MainActor.assumeIsolated {
                Self.allInstances.forEach { $0.noteMouseActivity() }
            }
            return event
        }
    }

    /// Ob gerade eine Diashow läuft (Ordner geöffnet). Nur dann steuert
    /// die Tastatur.
    private var isHandlingKeys: Bool {
        folderURL != nil
    }

    /// Verarbeitet ein Tastendruck-Ereignis. Gibt true zurück, wenn die Taste
    /// vom Programm verbraucht wurde.
    ///
    /// Tastatursteuerung: Die Leertaste hält die Diashow an oder setzt sie
    /// fort. Jede andere Taste stoppt die Diashow und kehrt zur
    /// Ordnerauswahl zurück.
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard isHandlingKeys else { return false }
        if event.keyCode == 49 { // Leertaste: anhalten / fortsetzen
            toggleAutoAdvance()
            return true
        }
        stop()
        return true
    }

    @Published private(set) var folderURL: URL?
    @Published private(set) var items: [SlideshowItem] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var isAutoAdvancing = true
    @Published private(set) var showCounter = false

    /// Das zuletzt gezeigte Bild. Bleibt erhalten, damit bei der Rückkehr zur
    /// Ordnerauswahl das letzte Bild im Fenster angezeigt werden kann.
    @Published private(set) var lastImage: NSImage?

    private var timer: Timer?
    private var hideCounterTask: Task<Void, Never>?
    private var mouseMonitor: Any?
    private var hideCursorTask: Task<Void, Never>?
    private var cursorHidden = false

    /// Wartezeit ohne Mausbewegung, nach der der Mauszeiger verschwindet.
    private static let cursorIdleInterval: TimeInterval = 3

    /// Zufällige Lauf-Reihenfolge (Indizes in `items`). Innerhalb eines Laufs
    /// wird jedes Bild genau einmal gezeigt; danach wird neu gemischt.
    private var playOrder: [Int] = []
    private var playPosition = 0

    private static let autoAdvanceInterval: TimeInterval = 5

    private static let transitionDuration: TimeInterval = 0.5

    /// Das aktuell anzuzeigende Bild.
    var currentImage: NSImage? {
        guard items.indices.contains(currentIndex) else { return nil }
        return ImageCache.image(at: items[currentIndex].url)
    }

    // MARK: - Ordner öffnen

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Öffnen"
        panel.message = "Wähle einen Ordner mit Bildern aus."
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    func open(_ url: URL) {
        folderURL = url
        items = Self.imageItems(in: url)
        startNewPass()
        restartTimer()
        showCounterBriefly()
        scheduleCursorHide()
        enterFullScreen()
    }

    /// Schaltet das Hauptfenster in den Vollbildmodus, damit die Diashow
    /// randlos über den ganzen Bildschirm läuft.
    private func enterFullScreen() {
        DispatchQueue.main.async {
            // NSOpenPanel ist eine NSPanel-Unterklasse und wird so übersprungen.
            guard let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) else { return }
            guard !window.styleMask.contains(.fullScreen) else { return }
            window.toggleFullScreen(nil)
        }
    }

    /// Verlässt den Vollbildmodus wieder, z. B. bei der Rückkehr zur
    /// Ordnerauswahl.
    private func exitFullScreen() {
        // NSOpenPanel ist eine NSPanel-Unterklasse und wird so übersprungen.
        guard let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) else { return }
        guard window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
    }

    /// Mischt die Reihenfolge neu und beginnt einen neuen Lauf.
    private func startNewPass() {
        guard !items.isEmpty else {
            playOrder = []
            playPosition = 0
            return
        }
        playOrder = Array(items.indices).shuffled()
        playPosition = 0
        currentIndex = playOrder[0]
    }

    /// Blendet den Bildzähler kurz ein und wieder aus.
    func showCounterBriefly() {
        showCounter = true
        hideCounterTask?.cancel()
        hideCounterTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.showCounter = false
        }
    }

    private static func imageItems(in folder: URL) -> [SlideshowItem] {
        let fm = FileManager.default
        guard
            let enumerator = fm.enumerator(
                at: folder,
                includingPropertiesForKeys: [.isRegularFileKey],
                errorHandler: { _, _ in true }
            )
        else { return [] }

        var result: [SlideshowItem] = []
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            guard imageFileExtensions.contains(ext) else { continue }
            result.append(SlideshowItem(url: fileURL))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Navigation

    /// Beendet die Diashow, stoppt den Timer und kehrt zur Ordnerauswahl zurück.
    func stop() {
        // Das zuletzt gezeigte Bild merken, damit es bei der Rückkehr zur
        // Ordnerauswahl noch angezeigt werden kann.
        lastImage = currentImage

        timer?.invalidate()
        timer = nil
        hideCounterTask?.cancel()
        hideCounterTask = nil
        hideCursorTask?.cancel()
        hideCursorTask = nil
        unhideCursor()
        showCounter = false
        isAutoAdvancing = true

        // Vollbild wieder verlassen, damit die Ordnerauswahl im Fenster steht.
        exitFullScreen()

        folderURL = nil
        items = []
        currentIndex = 0
    }

    func goNext() {
        move(by: 1)
    }

    func goPrevious() {
        move(by: -1)
    }

    /// Wechselt das Bild entlang der aktuellen (zufälligen) Reihenfolge.
    /// Wird das Ende des Laufs erreicht, wird neu gemischt.
    private func move(by step: Int) {
        guard !playOrder.isEmpty else { return }
        if step > 0 {
            playPosition += 1
            if playPosition >= playOrder.count {
                // Alle Bilder waren dran -> neu mischen.
                startNewPass()
            }
        } else {
            playPosition -= 1
            if playPosition < 0 {
                playPosition = playOrder.count - 1
            }
        }
        let index = playOrder[playPosition]
        if index != currentIndex, items.indices.contains(index) {
            withAnimation(.easeInOut(duration: Self.transitionDuration)) {
                currentIndex = index
            }
        }
        prefetchAdjacent()
        restartTimer()
        showCounterBriefly()
    }

    /// Lädt Nachbarbilder im Hintergrund, damit der Übergang nicht reißt.
    private func prefetchAdjacent() {
        let deltas = [-2, -1, 1, 2]
        let idx = currentIndex
        var needed: [URL] = []
        for d in deltas {
            let i = idx + d
            guard items.indices.contains(i) else { continue }
            needed.append(items[i].url)
        }
        guard !needed.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            for url in needed {
                _ = ImageCache.image(at: url)
            }
        }
    }

    // MARK: - Mauszeiger

    /// Reagiert auf eine Mausbewegung: blendet den Zeiger ein und startet
    /// den 3-Sekunden-Zähler für das erneute Ausblenden neu.
    private func noteMouseActivity() {
        unhideCursor()
        scheduleCursorHide()
    }

    /// Blendet den Mauszeiger nach 3 Sekunden ohne Mausbewegung aus.
    /// Läuft keine Diashow, bleibt der Zeiger dauerhaft sichtbar.
    private func scheduleCursorHide() {
        hideCursorTask?.cancel()
        hideCursorTask = nil
        guard folderURL != nil else { return }
        hideCursorTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.cursorIdleInterval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hideCursor()
        }
    }

    private func hideCursor() {
        guard !cursorHidden else { return }
        cursorHidden = true
        CGDisplayHideCursor(CGMainDisplayID())
    }

    private func unhideCursor() {
        guard cursorHidden else { return }
        cursorHidden = false
        CGDisplayShowCursor(CGMainDisplayID())
    }

    // MARK: - Auto-Advance

    func toggleAutoAdvance() {
        if isAutoAdvancing {
            pause()
        } else {
            // Fortsetzen: sofort aufs nächste Bild wechseln und dann
            // wieder mit dem Auto-Timer weitermachen.
            isAutoAdvancing = true
            goNext()
        }
    }

    /// Hält die Diashow an, ohne den Ordner zu verlassen.
    func pause() {
        isAutoAdvancing = false
        timer?.invalidate()
        timer = nil
    }

    private func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard isAutoAdvancing else { return }
        let t = Timer(timeInterval: Self.autoAdvanceInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.goNext()
            }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
}