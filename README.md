# Diashow

A small macOS slideshow app: pick a folder, and it shows the images in
shuffled order — without repeats within a pass — in full screen.

Most random shows ignore what's already been shown. Once you've seen as
many images as there are in the folder, about 37% will be duplicates.

## Features

- Picking a folder only stores the selection: the show starts automatically
  after 5 minutes without any input (in any app, even while the app is in the
  background), or immediately via the „Show jetzt starten“ button. Empty
  folders are never started. After stopping, the folder stays selected and
  the show starts again after another 5 idle minutes. While a video is
  playing in the foreground app (video player or browser, detected via its
  power assertion), the automatic start waits instead of interrupting it;
  the „Show jetzt starten“ button starts immediately regardless
- Shuffled playback, no repeats until every image has been shown once
- Auto-advance every 5 seconds, with a smooth crossfade between images
- Click to show the next image
- Pause with the space bar; while paused, an overlay shows the filename,
  pixel dimensions, EXIF capture date, and the position (e.g. `17 / 240`).
  A full-screen show also pauses automatically when the screen goes to
  sleep (or the system sleeps); resume it with the space bar or the menu bar
- Cursor hides automatically after 3 seconds without mouse movement
- Supported formats: JPG, PNG, HEIC/HEIF, TIFF, GIF, BMP, WebP
- Closing the window does not quit the app: it hides in the background
  (no Dock icon) and stays controllable via the menu bar icon — status,
  folder selection, start, pause/resume, next image, stop, show/hide the
  window, and quit. Closing the window during a show first stops the show,
  so the next time the window is shown it displays the folder selection
  again. The idle auto-start keeps working while hidden.
- Help menu → „Nach Updates suchen“ checks the GitHub Releases page for a
  newer version and offers to open the release page for the download.

## Controls

| Input | Action |
|---|---|
| Click | Next image |
| Space | Pause / resume auto-advance |
| ESC (or any other key) | Stop and return to folder selection |
| Close window (⌘W) | Stop the show if one is running, then hide in the background |
| Menu bar icon | Status, folder selection, start, pause/resume, next image, stop, show/hide window, quit |

## Requirements

- macOS 14.0 or later
- Xcode (Swift 5)

## Download

A prebuilt universal build (Apple Silicon and Intel) is attached to the
[GitHub Releases](https://github.com/donnerstilzchen-ux/Diashow/releases)
page — download the `Diashow-<version>-universal.zip`, unzip it, and drag
`Diashow.app` into `/Applications`.

> Note: the prebuilt app is signed with a free Personal Team, not notarized,
> so macOS Gatekeeper will block the first launch. Right-click the app and
> choose **Open** to allow it. A Developer ID-signed, notarized build will
> open with a normal double-click.

## Build & run

Open `Diashow.xcodeproj` in Xcode and run the **Diashow** scheme, or use
the script, which builds into a predictable location:

```sh
./build.sh    # produces build/Diashow.app (Debug)
./release.sh  # produces build/Diashow-<version>-universal.zip (Release)
```

Note: the project uses automatic code signing with a free Personal Team
and the bundle ID `com.donnerstilzchen.Diashow`. That is enough for local
builds; distribution or App Store publishing requires an Apple Developer
Program membership and a matching team.
