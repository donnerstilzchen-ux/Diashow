# Diashow

A small macOS slideshow app: pick a folder, and it shows the images in
shuffled order — without repeats within a pass — in full screen.

## Features

- Shuffled playback, no repeats until every image has been shown once
- Auto-advance every 5 seconds, with a smooth crossfade between images
- Click to show the next image
- Pause with the space bar; while paused, an overlay shows the filename,
  pixel dimensions, EXIF capture date, and the position (e.g. `17 / 240`)
- Cursor hides automatically after 3 seconds without mouse movement
- Supported formats: JPG, PNG, HEIC/HEIF, TIFF, GIF, BMP, WebP

## Controls

| Input | Action |
|---|---|
| Click | Next image |
| Space | Pause / resume auto-advance |
| ESC (or any other key) | Stop and return to folder selection |

## Requirements

- macOS 14.0 or later
- Xcode (Swift 5)

## Build & run

Open `Diashow.xcodeproj` in Xcode and run the **Diashow** scheme, or use
the script, which builds into a predictable location:

```sh
./build.sh   # produces build/Diashow.app
```

Note: the project currently uses automatic code signing with no team
configured and the placeholder bundle ID `com.example.Diashow`. Set both
in the project settings before distributing the app.
