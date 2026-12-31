# Diashow

A small macOS slideshow app: pick a folder, and it shows the images in
shuffled order — without repeats within a pass — in full screen.

Most random shows ignore what's already been shown. Once you've seen as
many images as there are in the folder, about 37% will be duplicates.

## Features

- Auto-starts after 5 minutes without input (any app, even in the background)
  or immediately via „Show jetzt starten“; waits while a video is playing
- Shuffled playback, no repeats until every image has been shown once
- Auto-advance every 5 seconds with a smooth crossfade
- Pause overlay with filename, pixel dimensions, EXIF date, and position
- Pauses automatically when the screen or system goes to sleep
- Cursor hides after 3 seconds without mouse movement
- Supported formats: JPG, PNG, HEIC/HEIF, TIFF, GIF, BMP, WebP
- Stays in the background with menu bar control; update check via the Help menu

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
