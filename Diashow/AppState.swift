import SwiftUI
import AppKit
import CoreGraphics
import Observation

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

/// Begrenzter In-Memory-Cache, damit große Ordner flüssig durchgeschaltet
/// werden. Bilder werden beim Laden auf die Anzeigegröße verkleinert
/// (längste Kante = `maxPixelDimension` Pixel, durch `AppState`
/// auf 2560 Pixel gedeckelt), statt in voller Originalauflösung gehalten
/// zu werden: Ein 24-MP-Foto belegt sonst ~96 MB unkomprimiert, auf
/// 2560er-Längste Kante reichen ~14 MB (16:9).
/// Ohne `totalCostLimit`/`countLimit` wuchs der Cache mit jeder gezeigten
/// Datei unbegrenzt weiter; `NSCache` räumt ohne Limits nur bei
/// System-Speicher Druck auf. Die Kosten werden aus der tatsächlichen
/// Pixelzahl berechnet (RGBA, 4 Byte/Pixel), damit das Limit auch bei
/// unterschiedlich großen Bildern greift. Die Limits sind auf das
/// Arbeits-Set zugeschnitten (aktuelles + unteres Überblendungsbild +
/// ein vorgefetchtes Bild): 128 MB decken 4 quadratische 2560er-Bilder
/// (~26 MB) ab, `countLimit` 4 verhindert, dass bei kleinen Bildern
/// mehr Einträge gehalten werden, als jemals gleichzeitig gebraucht
/// werden.
///
/// Es werden rohe `CGImage`s gehalten, nicht `NSImage`: Eine
/// `NSImage(cgImage:)`-Hülle erzeugt eine private Repräsentations-Klasse,
/// deren Raster nach Freigabe dauerhaft resident bleibt (gemessen: jede
/// gezeigte Datei addiert ~17 MB Footprint, auch nach
/// `removeAllObjects()` und Deallokation). Rohe `CGImage`s hingegen
/// geben ihre Seiten bei Freigabe zurück. Die Anzeige erfolgt daher
/// über eine `NSView`, die das `CGImage` direkt zeichnet.
enum ImageCache {
    private static let totalCostLimit = 128 * 1024 * 1024
    private static let countLimit = 4

    // NSCache ist threadsicher, conformt aber nicht zu Sendable;
    // nonisolated(unsafe) dokumentiert, dass der Zugriff sichergestellt ist.
    private static nonisolated(unsafe) let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = totalCostLimit
        cache.countLimit = countLimit
        return cache
    }()

    /// Zählt bei jedem `removeAll()` hoch. Hintergrund-Dekodierungen
    /// (Prefetch) merken sich die Generation, in der sie gestartet wurden,
    /// und dürfen ihr Ergebnis nur dann einlagern, wenn der Cache seitdem
    /// nicht geleert wurde — sonst füllt ein zwischenzeitlich beendeter
    /// oder ausgeblendeter Zustand den frisch geleerten Cache wieder.
    private static let generationLock = NSLock()
    private static nonisolated(unsafe) var _generation = 0

    static var generation: Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return _generation
    }

    static func image(at url: URL, maxPixelDimension: Int, expectedGeneration: Int? = nil) -> CGImage? {
        let maxPixelDimension = max(1, maxPixelDimension)
        // Die Anzeigegröße im Schlüssel mitführen, damit ein
        // Auflösungswechsel keine Thumbnails der alten Größe liefert.
        let key = "\(url.path)@\(maxPixelDimension)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let loaded = load(at: url, maxPixelDimension: maxPixelDimension) else {
            return nil
        }
        // Dekodierung war in der Zwischenzeit durch `removeAll()` (z. B.
        // `stop()` / `hideMainWindow()`) überholt: nicht einlagern.
        if let expectedGeneration, expectedGeneration != Self.generation {
            return nil
        }
        cache.setObject(loaded.image, forKey: key, cost: loaded.cost)
        return loaded.image
    }

    /// Leert den Cache, z. B. beim Beenden der Diashow, beim Ausblenden
    /// des Fensters (keine Diashow, Idle-Wartezustand) oder bei Speicher
    /// Druck. Stärkere Referenzen an einzelnen Bildern (z. B.
    /// `outgoingImage`) bleiben unberührt; die starken Bitmap-Referenzen
    /// in `AppState` werden separat freigegeben.
    static func removeAll() {
        cache.removeAllObjects()
        generationLock.lock()
        _generation += 1
        generationLock.unlock()
    }

    /// Lädt das Bild auf höchstens `maxPixelDimension` Pixel längste Kante
    /// und gibt es samt Speicherkosten (Byte) zurück. Die eigentliche
    /// Dekodierung erfolgt direkt in Zielgröße, nicht erst in voller
    /// Auflösung und dann verkleinert.
    private static func load(at url: URL, maxPixelDimension: Int) -> (image: CGImage, cost: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return (cgImage, cgImage.width * cgImage.height * 4)
        }
        // Kein Thumbnail verfügbar (z. B. GIF) — nur den ersten Frame
        // laden und herunterrechnen.
        return loadFirstFrame(at: url, maxPixelDimension: maxPixelDimension)
    }

    /// Fallback für Formate ohne Thumbnail-Erzeugung: Nur der erste Frame
    /// wird dekodiert und bei Bedarf auf Anzeigegröße heruntergerechnet.
    /// `NSImage(contentsOf:)` wird bewusst nicht benutzt: Es dekodiert
    /// die volle Auflösung (und bei GIFs alle Frames), wodurch der
    /// Speicher-Spitzenbelegung und die Kostenberechnung aus der größten
    /// Repräsentation das Cache-Limit umgehen würden.
    private static func loadFirstFrame(at url: URL, maxPixelDimension: Int) -> (image: CGImage, cost: Int)? {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return downscaled(cgImage, maxPixelDimension: maxPixelDimension)
    }

    private static func downscaled(_ cgImage: CGImage, maxPixelDimension: Int) -> (image: CGImage, cost: Int)? {
        let longest = max(cgImage.width, cgImage.height)
        guard longest > maxPixelDimension else {
            return (cgImage, cgImage.width * cgImage.height * 4)
        }
        let scale = Double(maxPixelDimension) / Double(longest)
        let targetWidth = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let targetHeight = max(1, Int((Double(cgImage.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: targetWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let scaled = context.makeImage() else { return nil }
        return (scaled, scaled.width * scaled.height * 4)
    }
}

@MainActor
@Observable
final class AppState {
    /// Die einzige Instanz: Wird von `WindowGroup` und `MenuBarExtra` geteilt,
    /// damit die globalen Event-Monitore nur einmal registriert werden.
    static let shared = AppState()

    static let imageFileExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp",
    ]

    /// Globaler Tastatur-Monitor. Die Instanzen werden behalten, damit der
    /// Monitor-Token nie früher freigegeben wird als die App.
    private static var allInstances: [AppState] = []
    private var keyboardMonitor: Any?

    private init() {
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
        // auszublenden. Bei einer per Idle-Timer gestarteten Show beendet
        // jede Mausbewegung die Show (siehe `noteMouseActivity()`).
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { event in
            MainActor.assumeIsolated {
                Self.allInstances.forEach { $0.noteMouseActivity() }
            }
            return event
        }
        // Mausklicks beobachten, damit ein Klick eine per Idle-Timer
        // gestartete Show beendet statt nur zum nächsten Bild zu wechseln
        // (siehe `handleMouseClick()`). Lokaler Monitor wie bei der
        // Tastatur, damit keine Accessibility-Berechtigung nötig ist.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            let consumed = MainActor.assumeIsolated {
                Self.allInstances.contains { $0.handleMouseClick() }
            }
            return consumed ? nil : event
        }
        // Bildschirm geht aus (Inaktivität, Deckel zu, System-Sleep): eine
        // laufende Vollbild-Show pausieren, damit sie nach dem Aufwachen
        // nicht weiterläuft, während niemand hinschaut.
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            screenOffObservers.append(workspaceCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handleScreenOff()
                }
            })
        }
        // Speicher-Druck: `NSCache` räumt sich selbst, starke Referenzen
        // an Bitmaps (`lastImage`) aber nicht. Daher hier explizit freigeben.
        let pressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        pressureSource.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.handleMemoryPressure()
            }
        }
        pressureSource.activate()
        memoryPressureSource = pressureSource
        restoreSelectedFolder()
    }

    /// Stellt die in den Voreinstellungen gespeicherte Ordnerauswahl wieder
    /// her, damit der Idle-Auto-Start nach einem Neustart (z. B. als
    /// Anmeldeobjekt) ohne erneute Auswahl funktioniert. Ordner, die es
    /// nicht mehr gibt, werden verworfen.
    private func restoreSelectedFolder() {
        guard let path = UserDefaults.standard.string(forKey: Self.selectedFolderDefaultsKey) else { return }
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            UserDefaults.standard.removeObject(forKey: Self.selectedFolderDefaultsKey)
            return
        }
        selectedFolderURL = url
        selectedFolderHasImages = !Self.imageItems(in: url).isEmpty
        startIdlePoll()
    }

    /// Gibt Bitmaps frei, die `NSCache` nicht selbst räumen kann. Die
    /// Ordnerauswahl lädt das Hintergrundbild aus `lastImageURL` bei
    /// Bedarf neu, daher ist das Freigeben jederzeit sicher.
    func handleMemoryPressure() {
        ImageCache.removeAll()
        lastImage = nil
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
    /// stoppt die Diashow ebenfalls. Bei einer per Idle-Timer gestarteten
    /// Show beendet dagegen *jede* Taste (auch die Leertaste) die Show;
    /// `stop()` blendet das Fenster dann wieder aus statt die
    /// Ordnerauswahl zu zeigen.
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        // Ohne geöffneten Ordner (Willkommensbild) wird keine Taste verbraucht.
        guard isHandlingKeys else { return false }
        if startedAutomatically {
            stop()
            return true
        }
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

    /// Verarbeitet einen Mausklick. Gibt true zurück, wenn der Klick vom
    /// Programm verbraucht wurde. Nur bei einer per Idle-Timer gestarteten
    /// Show: Jeder Klick beendet die Show — statt wie bei einer manuellen
    /// Show per `onTapGesture` in `PlayerView` nur zum nächsten Bild zu
    /// wechseln. `stop()` blendet das Fenster dann wieder aus.
    func handleMouseClick() -> Bool {
        guard startedAutomatically, folderURL != nil else { return false }
        stop()
        return true
    }

    private(set) var folderURL: URL?
    /// Zuletzt gewählte Ordnerauswahl. Bleibt nach `stop()` erhalten, damit
    /// die Show nach Inaktivität erneut starten kann. Wird zusätzlich in
    /// den Voreinstellungen gespeichert, damit sie auch nach einem
    /// Neustart — z. B. als Anmeldeobjekt — für den Idle-Auto-Start
    /// verfügbar ist.
    private(set) var selectedFolderURL: URL?

    /// Voreinstellungs-Schlüssel für die gespeicherte Ordnerauswahl.
    private static let selectedFolderDefaultsKey = "selectedFolderURL"
    /// Ob der gewählte Ordner (bei Auswahl bzw. beim Startversuch) Bilder enthält.
    private(set) var selectedFolderHasImages: Bool = false
    private(set) var items: [SlideshowItem] = []
    private(set) var currentIndex: Int = 0
    private(set) var isAutoAdvancing = true
    /// Ob das Hauptfenster sichtbar ist (für die Menüleisten-Steuerung).
    private(set) var isWindowVisible: Bool = false
    /// Ob das Hauptfenster im Vollbildmodus ist (für die Menüleisten-Steuerung).
    private(set) var isFullScreen: Bool = false
    /// Ob gerade eine manuelle Update-Prüfung läuft (Hilfemenü-Eintrag deaktivieren).
    private(set) var isCheckingForUpdates = false

    /// Das vorherige Bild. Es bleibt deckend als untere Ebene stehen, während
    /// das neue Bild darüber einblendet (echte Überblendung statt Ausblenden
    /// ins Schwarze). Nach Ablauf der Überblendung wird es entfernt, damit es
    /// bei abweichendem Seitenverhältnis nicht dauerhaft in den Freiräumen
    /// des neuen Bildes durchscheint — so gibt es auch keine separate
    /// Ausblend-Animation, bei der die Helligkeit einbrechen könnte.
    private(set) var outgoingImage: CGImage?

    /// Das zuletzt gezeigte Bild, in Fenstergröße dekodiert, damit bei der
    /// Rückkehr zur Ordnerauswahl das letzte Bild im Fenster angezeigt
    /// werden kann. Es wird erst beim Einblenden der Ordnerauswahl aus
    /// `lastImageURL` geladen — nicht in Anzeigegröße vorgehalten, damit
    /// im Hintergrundbetrieb (Fenster ausgeblendet) kein großes Bitmap
    /// dauerhaft steckt. `NSCache`-Purging bei Speicher Druck greift
    /// hier nicht, daher wird die starke Referenz beim Ausblenden und
    /// bei Speicher Druck explizit freigegeben.
    private(set) var lastImage: CGImage?

    /// Datei des zuletzt gezeigten Bildes; bleibt erhalten, damit das
    /// Hintergrundbild der Ordnerauswahl in Fenstergröße nachgeladen
    /// werden kann, ohne das große Anzeigebitmap zu behalten.
    private var lastImageURL: URL?

    /// `true` zwischen dem ersten `hideMainWindow()`-Aufruf bei laufender
    /// Show und dem verzögerten zweiten Aufruf, der das Fenster wirklich
    /// ausblendet. In diesem Intervall darf das Willkommens-Hintergrundbild
    /// nicht nachgeladen werden: Es würde nur dekodiert, um 0,35 s später
    /// wieder freigegeben zu werden.
    private var hideInFlight = false

    /// Speicher-Druck-Quelle: gibt starke Bitmap-Referenzen frei, die
    /// `NSCache` nicht selbst räumen kann.
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private var timer: Timer?
    private var idlePollTimer: Timer?
    /// Zeitpunkt des letzten Auto-Start-Versuchs, damit ein leerer Ordner
    /// nicht bei jedem Poll-Tick neu gescannt wird.
    private var lastIdleStartAttempt: Date?
    private var mouseMonitor: Any?
    private var clickMonitor: Any?
    private var screenOffObservers: [NSObjectProtocol] = []
    private var hideCursorTask: Task<Void, Never>?
    private var cursorHidden = false
    private var mainWindowDelegate: MainWindowDelegate?

    /// Anzahl abgelehnter Vollbild-Eintrittsversuche (`windowDidFailToEnterFullScreen`)
    /// für die laufende Show. Verhindert, dass ein systematisch abgelehnter
    /// Eintritt (z. B. unter Stage Manager) endlos wiederholt wird.
    private var fullScreenEntryFailureCount = 0

    /// Nach dem Ende einer per Idle-Timer gestarteten Show soll das
    /// Fenster ausgeblendet werden - aber erst, wenn die
    /// Vollbild-Übergangsanimation abgeschlossen ist. Ein orderOut
    /// während der Animation wird vom System ignoriert und das Fenster
    /// erscheint dann nach der Animation als Willkommensbild.
    private var hideAfterFullScreenExit = false

    /// Nach einem automatischen Idle-Stop soll das Fenster auch dann
    /// noch ausgeblendet werden, wenn `windowDidExitFullScreen` erst
    /// nach dem ersten erfolgreichen `orderOut` eintrifft: Die
    /// Austrittsanimation nimmt das Ausblenden zurück und das Fenster
    /// steht bei der Benachrichtigung wieder sichtbar da.
    private var suppressWelcomeAfterAutomaticStop = false

    /// Wartezeit ohne Mausbewegung, nach der der Mauszeiger verschwindet.
    private static let cursorIdleInterval: TimeInterval = 3

    /// Systemweite Inaktivität, nach der eine gespeicherte Ordnerauswahl
    /// automatisch startet.
    private static let idleStartInterval: TimeInterval = 5 * 60

    /// Zufällige Lauf-Reihenfolge (Indizes in `items`). Innerhalb eines Laufs
    /// wird jedes Bild genau einmal gezeigt; danach wird neu gemischt.
    private var playOrder: [Int] = []
    private var playPosition = 0

    /// Ob die laufende Show automatisch per Idle-Timer gestartet wurde.
    /// Nach automatischem Start zeigt die Rückkehr kein Willkommen-Fenster:
    /// Das Fenster wird beim Beenden gleich wieder ausgeblendet (die Show
    /// ist eine inaktive Hintergrund-Funktion). Nur beim Erststart und
    /// nach manuellem Start bleibt die Ordnerauswahl sichtbar.
    private var startedAutomatically = false

    private static let autoAdvanceInterval: TimeInterval = 5

    private static let transitionDuration: TimeInterval = 0.5

    /// Höchste Längste Kante in Pixeln, in der ein Bild dekodiert wird.
    /// Auf 2560 gedeckelt, unabhängig von der Display-Auflösung: Ein
    /// 6K-Bild belegt sonst ~78 MB unkomprimiert, bei 2560 reichen
    /// ~14 MB (16:9). Bei einer 5-Sekunden-Diashow im `fit`-Modus ist
    /// der Unterschied am ganzen Bildschirm praktisch unsichtbar.
    private static let maxPixelDimensionCap = 2560

    /// Längste Kante in Pixeln des Hauptfensters (Punkte ×
    /// `backingScaleFactor`), auf `maxPixelDimensionCap` gedeckelt.
    /// Aus der Fenstergröße statt der Bildschirmgröße, damit ein
    /// verkleinertes Fenster keine übergroßen Bitmaps dekodiert; im
    /// Vollbildmodus ist Fenstergröße = Bildschirmgröße. Wird hier auf
    /// dem Main-Thread bestimmt und an `ImageCache` übergeben, damit
    /// dort kein `NSScreen`-Zugriff aus dem Hintergrund-Thread nötig ist.
    private var displayMaxPixelDimension: Int {
        let pixelDimension: Int
        if let window = mainWindow() {
            pixelDimension = Int((max(window.frame.width, window.frame.height) * window.backingScaleFactor).rounded())
        } else if let screen = NSScreen.main ?? NSScreen.screens.first {
            pixelDimension = Int((max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor).rounded())
        } else {
            return Self.maxPixelDimensionCap
        }
        return max(1, min(Self.maxPixelDimensionCap, pixelDimension))
    }

    /// Längste Kante für das Hintergrundbild der Ordnerauswahl: Fenster-
    /// größe, auf 1440 gedeckelt, da das Bild ohnehin abgedunkelt
    /// dargestellt wird.
    private var welcomeMaxPixelDimension: Int {
        guard let window = mainWindow() else { return 1024 }
        let pixelDimension = Int((max(window.frame.width, window.frame.height) * window.backingScaleFactor).rounded())
        return max(1, min(1440, pixelDimension))
    }

    /// Dekodiert das zuletzt gezeigte Bild in Fenstergröße für den
    /// Hintergrund der Ordnerauswahl. Nur bei Bedarf aufgerufen (Fenster
    /// einblenden / Ordnerauswahl erscheint), damit kein großes
    /// Anzeigebitmap vorgehalten wird.
    func loadWelcomeBackdrop() {
        guard !hideInFlight, lastImage == nil, let url = lastImageURL else { return }
        lastImage = ImageCache.image(at: url, maxPixelDimension: welcomeMaxPixelDimension)
    }

    /// Das aktuell anzuzeigende Bild.
    var currentImage: CGImage? {
        guard items.indices.contains(currentIndex) else { return nil }
        return ImageCache.image(at: items[currentIndex].url, maxPixelDimension: displayMaxPixelDimension)
    }

    /// Der Name der aktuell angezeigten Datei inklusive Endung.
    var currentFilename: String {
        guard items.indices.contains(currentIndex) else { return "" }
        return items[currentIndex].url.lastPathComponent
    }

    // MARK: - Abgeleitete Zustände (Menüleisten-Steuerung)

    /// Ob gerade eine Diashow läuft (Ordner geöffnet).
    var isPlaying: Bool {
        folderURL != nil
    }

    /// Ob die gespeicherte Auswahl gestartet werden kann.
    var canStartSelectedFolder: Bool {
        folderURL == nil && selectedFolderURL != nil && selectedFolderHasImages
    }

    /// Status-Zeile für das Menüleisten-Menü, z. B. „Läuft: Urlaub · 17 / 240“.
    var statusText: String {
        if let folderURL {
            let name = folderURL.lastPathComponent
            if progressText.isEmpty {
                return String(format: NSLocalizedString(
                    isAutoAdvancing ? "status.playing" : "status.paused",
                    comment: ""
                ), name)
            }
            return String(format: NSLocalizedString(
                isAutoAdvancing ? "status.playingPosition" : "status.pausedPosition",
                comment: ""
            ), name, progressText)
        }
        if let selectedFolderURL {
            let name = selectedFolderURL.lastPathComponent
            if selectedFolderHasImages {
                return String(format: NSLocalizedString("status.ready", comment: ""), name)
            }
            return String(format: NSLocalizedString("status.noImagesFolder", comment: ""), name)
        }
        return String(localized: "status.noFolder")
    }

    /// Symbol der Menüleisten-Schaltfläche je nach Zustand: Bilderstapel
    /// im Leerlauf, Play/Pause, solange eine Show läuft.
    var menuBarIconName: String {
        if isPlaying {
            return isAutoAdvancing ? "play.fill" : "pause.fill"
        }
        return "photo.stack.fill"
    }

    // MARK: - Fenster

    /// Ob das Fenster das echte Hauptfenster ist. Das von `MenuBarExtra`
    /// erzeugte `NSStatusBarWindow` ist kein `NSPanel`, steht aber in
    /// `NSApp.windows` vorne und hat Level `NSStatusWindowLevel` sowie
    /// keine Titelleiste; der `NSOpenPanel` ist ein `NSPanel`. Nur ein
    /// Fenster mit normalem Level und Titelleiste ist das Hauptfenster.
    /// Im Vollbild kann `.titled` aus der `styleMask` entfallen (die
    /// Titelleiste wird nicht mehr gezeichnet) - daher zaehlt auch ein
    /// Vollbild-Fenster als Hauptfenster, sonst finden `exitFullScreen()`
    /// und das Ausblenden nach automatischem Stop das Fenster nicht mehr.
    private static func isMainWindow(_ window: NSWindow) -> Bool {
        window.level == NSWindow.Level.normal
            && !(window is NSPanel)
            && (window.styleMask.contains(.titled) || window.styleMask.contains(.fullScreen))
    }

    private func mainWindow() -> NSWindow? {
        NSApp.windows.first { Self.isMainWindow($0) }
    }

    private func visibleMainWindow() -> NSWindow? {
        NSApp.windows.first { Self.isMainWindow($0) && $0.isVisible }
    }

    /// Blendet das Hauptfenster ein, z. B. aus dem Menüleisten-Menü oder beim
    /// Idle-Auto-Start. Erhält das Fensterobjekt, das durch Ausblenden
    /// (`orderOut`) erhalten bleibt.
    func showMainWindow() {
        hideInFlight = false
        hideAfterFullScreenExit = false
        suppressWelcomeAfterAutomaticStop = false
        attachMainWindowDelegateIfNeeded()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        if let window = mainWindow() {
            window.makeKeyAndOrderFront(nil)
            isWindowVisible = true
        }
        // Ausgeblendet wurde das Hintergrundbild freigegeben; bei
        // Rückkehr zur Ordnerauswahl in Fenstergröße nachladen.
        if folderURL == nil {
            loadWelcomeBackdrop()
        }
    }

    /// Blendet das Hauptfenster aus, ohne es zu schließen: Der `AppState`
    /// (inkl. Idle-Polling) und das Fenster bleiben erhalten. Im
    /// Hintergrundbetrieb läuft die App ohne Dock-Symbol weiter.
    ///
    /// Läuft eine Diashow, wird sie zuerst beendet — wie beim Schließen
    /// des Fensters. Ohne das würde der 5-Sekunden-Timer im ausgeblendeten
    /// Fenster weiterlaufen und `goNext()` Bilder dekodieren, die niemand
    /// sieht; der Cache füllt sich dann bis auf `countLimit`/`totalCostLimit`
    /// (~100 MB), obwohl nichts angezeigt wird. Kurz warten, bis die
    /// Vollbild-Übergangsanimation von `exitFullScreen()` abgeschlossen ist.
    func hideMainWindow(_ window: NSWindow? = nil) {
        if folderURL != nil {
            hideInFlight = true
            stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.hideMainWindow(window)
            }
            return
        }
        // Hintergrundbild freigeben: Die Datei bleibt in `lastImageURL`,
        // bei der nächsten Einblendung wird es in Fenstergröße neu
        // dekodiert. Auch den `ImageCache` leeren: Ohne Diashow und
        // ausgeblendetes Fenster wird nichts angezeigt, die dekodierten
        // Bilder (Willkommens-Hintergrund) wären sonst bis zum
        // App-Ende im statischen Cache vorgehalten, obwohl sie bei der
        // nächsten Einblendung ohnehin neu dekodiert werden.
        hideInFlight = false
        lastImage = nil
        ImageCache.removeAll()
        Self.metadataCache.removeAllObjects()
        (window ?? mainWindow())?.orderOut(nil)
        isWindowVisible = false
        NSApp.setActivationPolicy(.accessory)
    }

    func refreshWindowVisibility() {
        if let window = mainWindow() {
            isWindowVisible = window.isVisible
            isFullScreen = window.styleMask.contains(.fullScreen)
        }
    }

    /// Wird gerufen, wenn das Hauptfenster den Vollbildmodus betritt.
    func handleFullScreenEnter() {
        isFullScreen = true
        fullScreenEntryFailureCount = 0
    }

    /// Wird gerufen, wenn `toggleFullScreen` abgelehnt wurde. Das passiert,
    /// wenn das System gerade eine andere Animation/Geste abarbeitet —
    /// unter Stage Manager z. B. das Einrasten des Fensters in der
    /// Bühne. Ohne erneuten Versuch bliebe die Show dann als Kachel in
    /// der Stage-Manager-Ansicht stehen statt randlos. Daher wird der
    /// Eintritt nach kurzer Pause erneut versucht, begrenzt auf 3 Runden;
    /// `enterFullScreen()` prüft nochmals, ob die Show läuft und das
    /// Fenster noch nicht im Vollbild ist.
    func handleFullScreenEntryFailed() {
        guard folderURL != nil else { return }
        guard fullScreenEntryFailureCount < 3 else { return }
        fullScreenEntryFailureCount += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.enterFullScreen()
        }
    }

    /// Wird gerufen, wenn das Hauptfenster den Vollbildmodus verlässt.
    /// Läuft noch eine Show, war der Abbruch mit hoher Wahrscheinlichkeit
    /// ESC: Das System interpretiert ESC im Vollbild als Vollbild-Abbruch
    /// und leitet das Event gar nicht erst an die App weiter. Der Abbruch
    /// selbst ist dann das Signal, die Show zu beenden. Beim eigenen
    /// `exitFullScreen()` aus `stop()` ist `folderURL` bereits `nil`, also
    /// greift dieser Zweig dort nicht ein.
    func handleFullScreenExit() {
        isFullScreen = false
        if suppressWelcomeAfterAutomaticStop, folderURL == nil {
            // Der stop() einer automatisch gestarteten Show hat den
            // Austritt bereits veranlasst. Ein früheres orderOut
            // während der Animation wurde vom System zurückgenommen:
            // Bei dieser Benachrichtigung steht das Fenster wieder
            // sichtbar da (im Debug-Log belegt). Deshalb erneut
            // ausblenden und verifizieren - auch wenn die
            // Poll-Schleife schon als fertig gemeldet hat.
            suppressWelcomeAfterAutomaticStop = false
            hideAfterFullScreenExit = true
            hideAfterFullScreenExit(attempt: 0)
            return
        }
        if folderURL != nil {
            stop()
        }
    }

    /// Wird gerufen, wenn der Bildschirm ausgeht (`screensDidSleep`) oder das
    /// System in den Schlaf geht (`willSleep`, z. B. Deckel zu). Nur eine
    /// laufende Show im Vollbild wird pausiert — Fenster im normalen Modus
    /// bleiben unberührt. Es wird bewusst nicht automatisch fortgesetzt:
    /// Nach dem Aufwachen entscheidet der Nutzer über Leertaste bzw.
    /// Menüleiste. Der Vollbildstatus wird am Fenster selbst geprüft, nicht
    /// nur am (ggf. veralteten) `isFullScreen`-Flag.
    func handleScreenOff() {
        guard folderURL != nil, isAutoAdvancing else { return }
        guard mainWindow()?.styleMask.contains(.fullScreen) ?? isFullScreen else { return }
        pause()
    }

    /// Markiert das Hauptfenster als primäres Fenster für Vollbild und
    /// Stage Manager. Ohne diese Angabe bleibt das Fenster unter Stage
    /// Manager in der Bühne (als Kachel am Bildrand) hängen, wenn der
    /// Vollbild-Eintritt zur ungünstigen Zeit versucht wird; als
    /// `.primary`/`fullScreenPrimary` wird es auf einen eigenen
    /// Vollbild-Space gezogen. Vorhandene, unverträgliche Rollen werden
    /// entfernt, neutrale Verhaltensweisen (z. B. `.managed`) bleiben.
    private func configureMainWindow(_ window: NSWindow) {
        var behavior = window.collectionBehavior
        behavior.remove([.auxiliary, .canJoinAllApplications, .fullScreenAuxiliary, .fullScreenNone])
        behavior.insert([.primary, .fullScreenPrimary])
        window.collectionBehavior = behavior
    }

    /// Setzt den Window-Delegate, der Schließen in Ausblenden umwandelt.
    func attachMainWindowDelegateIfNeeded() {
        guard let window = mainWindow() else { return }
        configureMainWindow(window)
        if let delegate = mainWindowDelegate, window.delegate === delegate { return }
        let delegate = MainWindowDelegate()
        delegate.state = self
        mainWindowDelegate = delegate
        window.delegate = delegate
        isWindowVisible = window.isVisible
    }

    /// Schließen des Hauptfensters: Schließ-Request immer abfangen und
    /// stattdessen ausblenden. Läuft eine Show, wird sie zuerst beendet,
    /// sodass beim nächsten Einblenden die Ordnerauswahl gezeigt wird.
    /// Gibt immer `false` zurück (Fenster wird nicht geschlossen).
    func handleMainWindowCloseRequest(window: NSWindow) -> Bool {
        if folderURL != nil {
            hideInFlight = true
            stop()
            // `exitFullScreen()` läuft asynchron; kurz warten, bis die
            // Vollbild-Übergangsanimation abgeschlossen ist.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.hideMainWindow(window)
            }
        } else {
            hideMainWindow(window)
        }
        return false
    }

    // MARK: - Ordner öffnen

    func chooseFolder() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = String(localized: "folderPanel.prompt")
        panel.message = String(localized: "folderPanel.message")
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
        // In den Voreinstellungen speichern, damit die Auswahl nach einem
        // Neustart (z. B. als Anmeldeobjekt) wiederhergestellt wird.
        UserDefaults.standard.set(url.path, forKey: Self.selectedFolderDefaultsKey)
        startIdlePoll()
    }

    /// Startet die gespeicherte Auswahl. Leere Ordner werden nicht gestartet
    /// (auch nicht per Button). Das frische Scannen erkennt Bilder, die erst
    /// nach der Auswahl in den Ordner gelegt wurden.
    func startSelectedFolder(automatically: Bool = false) {
        guard let url = selectedFolderURL, folderURL == nil else { return }
        let scanned = Self.imageItems(in: url)
        selectedFolderHasImages = !scanned.isEmpty
        guard !scanned.isEmpty else { return }
        open(url, items: scanned, automatically: automatically)
    }

    func open(_ url: URL) {
        open(url, items: Self.imageItems(in: url), automatically: false)
    }

    private func open(_ url: URL, items: [SlideshowItem], automatically: Bool) {
        startedAutomatically = automatically
        fullScreenEntryFailureCount = 0
        stopIdlePoll()
        // Hintergrundbild der Ordnerauswahl freigeben, während die Show läuft.
        lastImage = nil
        folderURL = url
        self.items = items
        startNewPass()
        restartTimer()
        scheduleCursorHide()
        // Erst einblenden, dann Vollbild: `enterFullScreen()` läuft im
        // nächsten RunLoop-Durchlauf und findet so auch ein vorher
        // ausgeblendetes Fenster (z. B. beim Idle-Auto-Start).
        showMainWindow()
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
        startSelectedFolder(automatically: true)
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
    ///
    /// `toggleFullScreen` wirkt nur auf ein sichtbares Key-Fenster. Beim
    /// Start aus dem Menüleisten-Menü (oder dem Idle-Auto-Start) war das
    /// Fenster vorher ausgeblendet und die App im Hintergrundmodus
    /// (`.accessory`): `makeKeyAndOrderFront` und die Aktivierung laufen
    /// asynchron, sodass ein einmaliger Versuch zu früh scheitern und still
    /// abbrechen kann. Unter Stage Manager dauert das Einrasten des
    /// Fensters in der Bühne zusätzlich, und ein zu früher
    /// `toggleFullScreen`-Aufruf wird vom System mit
    /// `windowDidFailToEnterFullScreen` abgelehnt (siehe
    /// `handleFullScreenEntryFailed()`). Daher wird so lange wiederholt,
    /// bis das Fenster sichtbar und Key-Fenster ist — höchstens ca. 5 s,
    /// und nur solange die Show noch läuft. Blieb das Fenster sichtbar,
    /// aber nie Key-Fenster, wird als letzter Versuch trotzdem einmal
    /// auf das sichtbare Fenster umgeschaltet.
    private func enterFullScreen(attempt: Int = 0) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.folderURL != nil else { return }
            guard let window = self.mainWindow(),
                  !window.styleMask.contains(.fullScreen) else { return }
            self.configureMainWindow(window)
            if window.isVisible && window.isKeyWindow {
                window.toggleFullScreen(nil)
                return
            }
            if attempt >= 50 {
                if window.isVisible {
                    window.toggleFullScreen(nil)
                }
                return
            }
            // Sichtbarmachung noch nicht abgeschlossen: erneut anfordern
            // und in 100 ms noch einmal versuchen.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.enterFullScreen(attempt: attempt + 1)
            }
        }
    }

    /// Verlässt den Vollbildmodus wieder, z. B. bei der Rückkehr zur
    /// Ordnerauswahl.
    private func exitFullScreen() {
        guard let window = visibleMainWindow() else { return }
        guard window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
    }

    /// Blendet das Hauptfenster nach dem Ende einer automatisch
    /// gestarteten Show aus - erst, wenn der Vollbildmodus wirklich
    /// verlassen wurde. orderOut während der Austrittsanimation wird
    /// ignoriert, sodass ein sofortiges Ausblenden zu einem sichtbaren
    /// Willkommensbild führt. handleFullScreenExit() startet den Vorgang
    /// neu, sobald die Animation vorbei ist; dieses Polling prüft in jedem
    /// Durchlauf, ob das Fenster wirklich unsichtbar ist. Ist das Fenster
    /// gar nicht im Vollbild (z. B. weil der
    /// Eintritt unter Stage Manager abgelehnt wurde), wird sofort
    /// ausgeblendet.
    private func hideAfterFullScreenExit(attempt: Int = 0) {
        guard hideAfterFullScreenExit, folderURL == nil else { return }
        guard let window = mainWindow() else {
            hideAfterFullScreenExit = false
            return
        }
        if !window.isVisible {
            hideAfterFullScreenExit = false
            return
        }
        if window.styleMask.contains(.fullScreen) {
            // Vollbild-Austritt noch nicht abgeschlossen (oder der
            // erste toggleFullScreen-Aufruf wurde abgelehnt): warten
            // und alle 10 Versuche erneut anfordern.
            if attempt > 0, attempt % 10 == 0 {
                window.toggleFullScreen(nil)
            }
        } else {
            // Nicht mehr im Vollbild, aber noch sichtbar: Ausblenden
            // versuchen und im nächsten Durchlauf prüfen, ob es
            // tatsächlich geklappt hat - ein orderOut während der
            // Austrittsanimation wird sonst unbemerkt ignoriert.
            hideMainWindow(window)
        }
        guard attempt < 200 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.hideAfterFullScreenExit(attempt: attempt + 1)
        }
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

    private static nonisolated(unsafe) let metadataCache: NSCache<NSString, MetadataBox> = {
        let cache = NSCache<NSString, MetadataBox>()
        // Begrenzt: Bei sehr großen Ordnern würde ein unbegrenzter Cache
        // sonst alle je angezeigten Dateien festhalten (klein pro Eintrag,
        // aber unbeschränkt viele).
        cache.countLimit = 512
        cache.totalCostLimit = 1024 * 1024
        return cache
    }()

    private static func metadata(for url: URL) -> ImageMetadata {
        let key = url.path as NSString
        if let cached = metadataCache.object(forKey: key) {
            return cached.value
        }
        let metadata = loadMetadata(for: url)
        metadataCache.setObject(MetadataBox(metadata), forKey: key, cost: 512)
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
        let wasAutomatic = startedAutomatically
        startedAutomatically = false
        // Nur die Datei des zuletzt gezeigten Bildes merken, damit es bei
        // der Rückkehr zur Ordnerauswahl in Fenstergröße nachgeladen
        // werden kann — das Anzeigebitmap selbst wird nicht vorgehalten.
        lastImageURL = items.indices.contains(currentIndex) ? items[currentIndex].url : nil
        lastImage = nil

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
        // `playOrder`/`playPosition` ebenfalls zurücksetzen: Ein bereits
        // gestarteter Timer-Task kann nach dem Invalidieren noch einmal
        // `goNext()` aufrufen und würde sonst auf die leere `items`-Liste
        // indizieren.
        playOrder = []
        playPosition = 0

        // Bild-Cache leeren: Er ist statisch und würde sonst bis zum
        // App-Ende alle jemals gezeigten Bilder behalten. Das
        // Hintergrundbild der Ordnerauswahl wird aus `lastImageURL`
        // in Fenstergröße neu dekodiert, daher ist das sicher.
        ImageCache.removeAll()

        if wasAutomatic {
            // Nach automatischem Idle-Start kein Willkommen-Fenster: Das
            // Fenster gleich wieder ausblenden (und erneut nach 0,35 s,
            // falls die Vollbild-Übergangsanimation das erste Ausblenden
            // vereitelt). `folderURL` ist bereits `nil`, also läuft
            // `hideMainWindow()` direkt in den Ausblend-Zweig.
            // Erst ausblenden, wenn der Vollbild-Austritt wirklich
            // abgeschlossen ist - sonst erscheint das Willkommensbild.
            hideAfterFullScreenExit = true
            suppressWelcomeAfterAutomaticStop = true
            hideAfterFullScreenExit()
        }

        // Die Auswahl bleibt gespeichert: nach erneuter Inaktivität startet
        // die Show von selbst wieder.
        startIdlePoll()
    }

    /// Wechselt entlang der aktuellen (zufälligen) Reihenfolge zum nächsten
    /// Bild. Wird das Ende des Laufs erreicht, wird neu gemischt.
    func goNext() {
        // Auch nach `stop()`: Ein Timer-Task, der vor dem Beenden gestartet
        // wurde, darf keine leere Show weiterführen.
        guard folderURL != nil, !playOrder.isEmpty else { return }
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
    private func scheduleOutgoingClear(for image: CGImage) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((Self.transitionDuration + 0.05) * 1_000_000_000))
            if let current = self.outgoingImage, current === image {
                self.outgoingImage = nil
            }
        }
    }

    /// Lädt das Bild in Hintergrund, das direkt auf das aktuelle folgt,
    /// damit der Übergang nicht reißt.
    ///
    /// Die Reihenfolge steht nach dem Shuffle in `playOrder` fest. Geladen
    /// wird daher das Bild, das in dieser Reihenfolge direkt auf das
    /// aktuelle folgt — nicht die Nachbarschaft im `items`-Array, die von der
    /// Anzeige Reihenfolge unabhängig ist. Nur ein Bild vorzuladen reicht
    /// bei 5 s Intervall und direkter Thumbnail-Dekodierung, und hält das
    /// Arbeits-Set (aktuelles + unteres Bild + Prefetch) klein.
    private func prefetchAdjacent() {
        let deltas = [1]
        var needed: [URL] = []
        for d in deltas {
            let pos = playPosition + d
            guard playOrder.indices.contains(pos), items.indices.contains(playOrder[pos]) else { continue }
            needed.append(items[playOrder[pos]].url)
        }
        guard !needed.isEmpty else { return }
        // Ausgeblendetes Fenster: nicht vorladen, was niemand sieht.
        guard visibleMainWindow() != nil else { return }
        // Anzeigegröße vorher auf dem Main-Thread bestimmen; im
        // Hintergrund-Thread wird nur noch dekodiert.
        let maxPixelDimension = displayMaxPixelDimension
        // Generation zum Startzeitpunkt merken: Wird die Show während der
        // Dekodierung beendet oder das Fenster ausgeblendet, verwirft
        // `ImageCache` das Ergebnis statt den geleerten Cache zu füllen.
        let expectedGeneration = ImageCache.generation
        let urlsToPrefetch = needed
        DispatchQueue.global(qos: .userInitiated).async {
            guard expectedGeneration == ImageCache.generation else { return }
            for url in urlsToPrefetch {
                _ = ImageCache.image(at: url, maxPixelDimension: maxPixelDimension, expectedGeneration: expectedGeneration)
            }
        }
    }

    // MARK: - Mauszeiger

    /// Reagiert auf eine Mausbewegung (oder ein Ziehen): Bei einer per
    /// Idle-Timer gestarteten Show beendet jede Bewegung die Show —
    /// `stop()` blendet das Fenster dann wieder aus. Sonst blendet die
    /// Bewegung den Zeiger ein und startet den 3-Sekunden-Zähler für das
    /// erneute Ausblenden neu.
    private func noteMouseActivity() {
        if startedAutomatically, folderURL != nil {
            stop()
            return
        }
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

    /// Prüft manuell gegen die neueste GitHub-Release und meldet das Ergebnis per Dialog.
    func checkForUpdates() {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        Task { @MainActor in
            defer { isCheckingForUpdates = false }
            switch await UpdateChecker.checkForUpdate() {
            case .upToDate(let current, let latest):
                _ = presentUpdateAlert(
                    messageText: String(localized: "update.upToDate.title"),
                    informativeText: String(format: NSLocalizedString("update.upToDate.info", comment: ""), latest, current),
                    buttons: ["OK"]
                )
            case .updateAvailable(let current, let latest, let releaseURL):
                let response = presentUpdateAlert(
                    messageText: String(localized: "update.available.title"),
                    informativeText: String(format: NSLocalizedString("update.available.info", comment: ""), latest, current),
                    buttons: [String(localized: "Download"), String(localized: "Later")]
                )
                if response == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(releaseURL)
                }
            case .failed(let error):
                print("Update-Prüfung fehlgeschlagen: \(error)")
                _ = presentUpdateAlert(
                    messageText: String(localized: "update.failed.title"),
                    informativeText: String(localized: "update.failed.info"),
                    buttons: ["OK"]
                )
            }
        }
    }

    private func presentUpdateAlert(messageText: String, informativeText: String, buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = messageText
        alert.informativeText = informativeText
        for title in buttons {
            alert.addButton(withTitle: title)
        }
        return alert.runModal()
    }
}

/// Fängt Schließen des Hauptfensters ab und wandelt es in Ausblenden um
/// (siehe `AppState.handleMainWindowCloseRequest`).
@MainActor
final class MainWindowDelegate: NSObject, NSWindowDelegate {
    weak var state: AppState?

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        state?.handleMainWindowCloseRequest(window: sender) ?? false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        state?.refreshWindowVisibility()
    }

    func windowDidResignKey(_ notification: Notification) {
        state?.refreshWindowVisibility()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        state?.handleFullScreenEnter()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        state?.handleFullScreenEntryFailed()
    }


    func windowDidExitFullScreen(_ notification: Notification) {
        state?.handleFullScreenExit()
    }
}
