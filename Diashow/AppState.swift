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

/// Metadaten einer Bilddatei (Maße und Aufnahmedatum), ausgelesen per ImageIO.
struct ImageMetadata {
    let dimensions: String?
    let takenDate: String?
}

/// Speicher, damit `ImageMetadata` in `NSCache` abgelegt werden kann.
private final class MetadataBox: NSObject {
    let value: ImageMetadata

    init(_ value: ImageMetadata) {
        self.value = value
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
    /// fort. Die ESC-Taste kehrt zur Ordnerauswahl zurück. Jede andere Taste
    /// stoppt die Diashow ebenfalls.
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        // Ohne geöffneten Ordner (Willkommensbild) wird keine Taste verbraucht.
        guard isHandlingKeys else { return false }
        if event.keyCode == 53 { // ESC: zurück zur Ordnerauswahl
            stop()
            return true
        }
        if event.keyCode == 49 { // Leertaste: anhalten / fortsetzen
            toggleAutoAdvance()
            return true
        }
        stop()
        return true
    }

    @Published private(set) var folderURL: URL?
    /// Zuletzt gewählte Ordnerauswahl. Bleibt nach `stop()` erhalten, damit
    /// die Show nach Inaktivität erneut starten kann.
    @Published private(set) var selectedFolderURL: URL?
    /// Ob der gewählte Ordner (bei Auswahl bzw. beim Startversuch) Bilder enthält.
    @Published private(set) var selectedFolderHasImages: Bool = false
    @Published private(set) var items: [SlideshowItem] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var isAutoAdvancing = true

    /// Das vorherige Bild. Es bleibt deckend als untere Ebene stehen, während
    /// das neue Bild darüber einblendet (echte Überblendung statt Ausblenden
    /// ins Schwarze). Nach Ablauf der Überblendung wird es entfernt, damit es
    /// bei abweichendem Seitenverhältnis nicht dauerhaft in den Freiräumen
    /// des neuen Bildes durchscheint — so gibt es auch keine separate
    /// Ausblend-Animation, bei der die Helligkeit einbrechen könnte.
    @Published private(set) var outgoingImage: NSImage?

    /// Das zuletzt gezeigte Bild. Bleibt erhalten, damit bei der Rückkehr zur
    /// Ordnerauswahl das letzte Bild im Fenster angezeigt werden kann.
    @Published private(set) var lastImage: NSImage?

    private var timer: Timer?
    private var idlePollTimer: Timer?
    /// Zeitpunkt des letzten Auto-Start-Versuchs, damit ein leerer Ordner
    /// nicht bei jedem Poll-Tick neu gescannt wird.
    private var lastIdleStartAttempt: Date?
    private var mouseMonitor: Any?
    private var hideCursorTask: Task<Void, Never>?
    private var cursorHidden = false

    /// Wartezeit ohne Mausbewegung, nach der der Mauszeiger verschwindet.
    private static let cursorIdleInterval: TimeInterval = 3

    /// Systemweite Inaktivität, nach der eine gespeicherte Ordnerauswahl
    /// automatisch startet.
    private static let idleStartInterval: TimeInterval = 5 * 60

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

    /// Der Name der aktuell angezeigten Datei inklusive Endung.
    var currentFilename: String {
        guard items.indices.contains(currentIndex) else { return "" }
        return items[currentIndex].url.lastPathComponent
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
            selectFolder(url)
        }
    }

    /// Speichert die Auswahl, ohne die Show sofort zu starten. Sie startet
    /// automatisch nach systemweiter Inaktivität (siehe Idle-Polling) oder
    /// per „Jetzt starten“-Button.
    func selectFolder(_ url: URL) {
        selectedFolderURL = url
        selectedFolderHasImages = !Self.imageItems(in: url).isEmpty
        startIdlePoll()
    }

    /// Startet die gespeicherte Auswahl. Leere Ordner werden nicht gestartet
    /// (auch nicht per Button). Das frische Scannen erkennt Bilder, die erst
    /// nach der Auswahl in den Ordner gelegt wurden.
    func startSelectedFolder() {
        guard let url = selectedFolderURL, folderURL == nil else { return }
        let scanned = Self.imageItems(in: url)
        selectedFolderHasImages = !scanned.isEmpty
        guard !scanned.isEmpty else { return }
        open(url, items: scanned)
    }

    func open(_ url: URL) {
        open(url, items: Self.imageItems(in: url))
    }

    private func open(_ url: URL, items: [SlideshowItem]) {
        stopIdlePoll()
        folderURL = url
        self.items = items
        startNewPass()
        restartTimer()
        scheduleCursorHide()
        enterFullScreen()
    }

    // MARK: - Idle-Auto-Start

    /// Prüft in kurzen Abständen systemweit (alle Apps, auch im Hintergrund),
    /// ob seit der letzten Eingabe `idleStartInterval` vergangen ist, und
    /// startet dann die gespeicherte Auswahl. Polling statt Event-Monitoren,
    /// weil lokale Monitore nur Eingaben an diese App sehen und globale
    /// Tastatur-Monitore Accessibility-Berechtigung erfordern.
    private func startIdlePoll() {
        stopIdlePoll()
        guard selectedFolderURL != nil, folderURL == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkIdleStart()
            }
        }
        idlePollTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func stopIdlePoll() {
        idlePollTimer?.invalidate()
        idlePollTimer = nil
    }

    private func checkIdleStart() {
        guard selectedFolderURL != nil, folderURL == nil else {
            stopIdlePoll()
            return
        }
        let idleSeconds = Self.systemIdleSeconds()
        guard idleSeconds >= Self.idleStartInterval else { return }
        // Während im Vordergrund ein Video läuft, warten: Der Idle-Zähler
        // wird nicht neu gestartet, sodass die Show sofort startet, sobald
        // das Video endet oder pausiert. Der „Jetzt starten“-Button umgeht
        // dieses Gate, weil er `startSelectedFolder()` direkt aufruft.
        if VideoPlaybackDetector.isVideoPlayingInFrontmostApp() { return }
        // Bei leeren Ordnern den Versuch drosseln, damit nicht jede Sekunde
        // gescannt wird; ein später hinzugefügtes Bild wird beim nächsten
        // Versuch (nach 10 s) trotzdem erkannt.
        if !selectedFolderHasImages,
           let last = lastIdleStartAttempt, Date().timeIntervalSince(last) < 10 {
            return
        }
        lastIdleStartAttempt = Date()
        startSelectedFolder()
    }

    /// Sekunden seit der letzten Eingabe, systemweit über alle Apps. Es zählt
    /// die kürzeste Zeit über Tastatur, Maus und Scroll, damit eine Eingabe
    /// in irgendeiner App den Zähler zurücksetzt.
    private static func systemIdleSeconds() -> TimeInterval {
        let eventTypes: [CGEventType] = [
            .keyDown,
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .mouseMoved,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .scrollWheel,
        ]
        return eventTypes.map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }.min() ?? 0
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

    /// Metadaten (Maße und Aufnahmedatum) der aktuell angezeigten Datei.
    var currentMetadata: ImageMetadata {
        guard items.indices.contains(currentIndex) else {
            return ImageMetadata(dimensions: nil, takenDate: nil)
        }
        return Self.metadata(for: items[currentIndex].url)
    }

    /// Abspielposition und Gesamtzahl der Bilder, z. B. "17 / 240".
    var progressText: String {
        guard !items.isEmpty else { return "" }
        return "\(min(playPosition + 1, items.count)) / \(items.count)"
    }

    // MARK: - Bild-Metadaten

    private static let metadataCache = NSCache<NSString, MetadataBox>()

    private static func metadata(for url: URL) -> ImageMetadata {
        let key = url.path as NSString
        if let cached = metadataCache.object(forKey: key) {
            return cached.value
        }
        let metadata = loadMetadata(for: url)
        metadataCache.setObject(MetadataBox(metadata), forKey: key)
        return metadata
    }

    /// Liest Maße und Aufnahmedatum per ImageIO aus, decoding die Pixeldaten
    /// dabei nicht — das ist auch bei großen Ordnern schnell.
    private static func loadMetadata(for url: URL) -> ImageMetadata {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return ImageMetadata(dimensions: nil, takenDate: nil)
        }

        var dimensions: String?
        if let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            dimensions = "\(width) × \(height)"
        }

        var takenDate: String?
        if let rawValue = exifDate(from: properties),
           let parsed = Self.exifDateFormatter.date(from: rawValue) {
            takenDate = Self.displayDateFormatter.string(from: parsed)
        }

        return ImageMetadata(dimensions: dimensions, takenDate: takenDate)
    }

    /// Sucht das Aufnahmedatum in den Bilddaten: zuerst EXIF
    /// "DateTimeOriginal", als Rückfall TIFF "DateTime".
    private static func exifDate(from properties: [CFString: Any]) -> String? {
        let exif = properties[kCGImagePropertyExifDictionary] as? [String: Any]
        if let value = exif?["DateTimeOriginal"] as? String {
            return value
        }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [String: Any]
        return tiff?["DateTime"] as? String
    }

    /// Das einzige von der EXIF-Norm erlaubte Format "yyyy:MM:dd HH:mm:ss".
    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    /// Anzeigeformat des Datums, an die Regionaleinstellungen angepasst.
    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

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
        outgoingImage = nil
        hideCursorTask?.cancel()
        hideCursorTask = nil
        unhideCursor()
        isAutoAdvancing = true

        // Vollbild wieder verlassen, damit die Ordnerauswahl im Fenster steht.
        exitFullScreen()

        folderURL = nil
        items = []
        currentIndex = 0

        // Die Auswahl bleibt gespeichert: nach erneuter Inaktivität startet
        // die Show von selbst wieder.
        startIdlePoll()
    }

    /// Wechselt entlang der aktuellen (zufälligen) Reihenfolge zum nächsten
    /// Bild. Wird das Ende des Laufs erreicht, wird neu gemischt.
    func goNext() {
        guard !playOrder.isEmpty else { return }
        // Das alte Bild als untere Ebene stehen lassen, damit beide Bilder
        // während der Überblendung gleichzeitig sichtbar sind.
        let outgoing = currentImage
        playPosition += 1
        if playPosition >= playOrder.count {
            // Alle Bilder waren dran -> neu mischen.
            startNewPass()
        }
        let index = playOrder[playPosition]
        if index != currentIndex, items.indices.contains(index) {
            // Das alte Bild bleibt deckend als untere Ebene stehen; nur das neue
            // blendet darüber ein. Die additive Überblendung hält die
            // Helligkeit konstant, damit beim Crossfade nicht kurz dunkel wird.
            outgoingImage = outgoing
            withAnimation(.easeInOut(duration: Self.transitionDuration)) {
                currentIndex = index
            }
            if let outgoing {
                scheduleOutgoingClear(for: outgoing)
            }
        }
        prefetchAdjacent()
        restartTimer()
    }



    /// Entfernt das untere Bild, sobald die Überblendung abgeschlossen ist.
    /// Läuft in der Zwischenzeit ein weiterer Wechsel, gehört das untere
    /// Bild bereits dem neueren Übergang — dann darf die ältere Aufgabe
    /// es nicht entfernen.
    private func scheduleOutgoingClear(for image: NSImage) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((Self.transitionDuration + 0.05) * 1_000_000_000))
            if let current = self.outgoingImage, current === image {
                self.outgoingImage = nil
            }
        }
    }

    /// Lädt die Bilder in Hintergrund, die direkt auf das aktuelle folgen,
    /// damit der Übergang nicht reißt.
    ///
    /// Die Reihenfolge steht nach dem Shuffle in `playOrder` fest. Geladen
    /// werden daher die beiden Bilder, die in dieser Reihenfolge direkt auf das
    /// aktuelle folgen — nicht die Nachbarschaft im `items`-Array, die von der
    /// Anzeige Reihenfolge unabhängig ist.
    private func prefetchAdjacent() {
        let deltas = [1, 2]
        var needed: [URL] = []
        for d in deltas {
            let pos = playPosition + d
            guard playOrder.indices.contains(pos) else { continue }
            needed.append(items[playOrder[pos]].url)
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
