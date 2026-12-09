# Vice City Screensaver

A real-time Metal screen saver and matching desktop wallpaper for macOS. Glide through rows of 3D palms under a tropical sky. When you return to your desktop, the camera eases to a stop and the wallpaper holds the final frame.

![Animated preview of Vice City Screensaver gliding through 3D palms at sunset](docs/preview.webp)

[Download the 9-second demo (MP4)](docs/preview.mp4?raw=true)

## System requirements

- **macOS 26.0 (Tahoe) or later**
- **A Metal-capable Mac** with Apple silicon (`arm64`) or Intel (`x86_64`). The DMG includes both architectures.

Tested on Apple silicon with macOS 27.2.1 and two displays. Intel hardware testing is pending.

## Install

1. Download **Vice-City-Screensaver.dmg** from the [latest release](https://github.com/iswitch/vice-city-screensaver/releases/latest).
2. Open the disk image and drag **Vice City Screensaver** to **Applications**.
3. Open **Vice City Screensaver** from Applications and click **Use Wallpaper & Screen Saver**. This applies Vice City Screensaver to all displays and Spaces and saves a backup of the previous wallpaper settings.

You can also select **Vice City Screensaver** in **System Settings → Wallpaper**, then open **Screen Saver** from that pane and select **Automatic** to pair it with the desktop.

### Updates

In version 1.0.3 and later, open **Vice City Screensaver** from Applications and click **Check for Updates…**. You can also opt in to automatic checks while the setup app is open. Sparkle shows the release notes and installs the signed update in place. If you have version 1.0.2 or earlier, replace it manually with the first update-enabled release.

### Install from source

Install and open the full Xcode app once. In Terminal, from the project folder, run:

```sh
./install.sh
```

This builds the app locally, installs it in your user Applications folder, and opens setup. The first build downloads a checksum-verified copy of Sparkle. Later builds reuse the cached archive.

## Sky

| Sky | What it does |
| --- | --- |
| **Follow macOS Appearance** | Uses a warm blend in light appearance and a dusk-to-night blend in dark appearance. |
| **Follow Local Time** | Changes the sky with your local clock, including on the desktop with the camera held still. |
| **Dawn, Day, Golden Hour, Sunset, Blue Hour, Night** | Keeps the selected sky in both light and dark appearance. |

Choose a preset in **System Settings → Wallpaper → Vice City Screensaver → Sky**. The screen saver animates in Metal. After the two-second slowdown, the desktop keeps the last camera position. Follow Local Time updates the sky about every 30 seconds during its gradual palette transitions. The camera, palms, clouds, and sky are rendered live.

| Dawn | Day | Golden Hour |
| --- | --- | --- |
| ![Periwinkle sky at dawn](docs/screenshots/dawn.jpg) | ![Turquoise daytime sky](docs/screenshots/day.jpg) | ![Golden hour with coral clouds](docs/screenshots/golden-hour.jpg) |
| **Sunset** | **Blue Hour** | **Night** |
| ![Pink and orange sunset behind palms](docs/screenshots/sunset.jpg) | ![Electric blue and violet sky](docs/screenshots/blue-hour.jpg) | ![Dark palm silhouettes below the stars](docs/screenshots/night.jpg) |

The screenshots are frames from the Metal renderer. The settings are available in 31 languages.

## Troubleshooting

- If Vice City Screensaver doesn’t appear in Wallpaper, open the copy in Applications, click **Open Wallpaper Settings**, and reopen the Wallpaper pane if needed.
- If another screen saver plays, open **Screen Saver** from Wallpaper settings and select **Automatic**.
- To remove Vice City Screensaver, first choose a different wallpaper and screen saver, then move the app from Applications to the Trash. Automatic setup keeps wallpaper backups in `~/Library/Application Support/Vice City Screensaver/Backups`.

Vice City Screensaver integrates with the native wallpaper picker through Apple’s private wallpaper framework. A macOS update can affect registration or the transition from screen saver to desktop.

## Build and package

Run `./tools/build.sh` to build the universal app into `dist/`. Run `./tools/package.sh` to build a disk image. Local builds use an ad hoc signature. For a public build, set `DEVELOPER_ID_APPLICATION` to a Developer ID Application signing identity when packaging, then [notarize and staple the disk image](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) before uploading it to Releases.

### Publish an update

After notarizing and stapling the final **Vice-City-Screensaver.dmg**, put it in a fresh directory with the approved release notes in **Vice-City-Screensaver.md**. From the project root, generate the signed feed using the same Sparkle distribution as the app. Set `release_dir` to that directory.

```sh
version=$(plutil -extract CFBundleShortVersionString raw AppInfo.plist)
tar -xf Build/Sparkle-2.10.1.tar.xz -C Build ./bin/generate_appcast
Build/bin/generate_appcast --account vice-city-screensaver --maximum-deltas 0 \
  --download-url-prefix "https://github.com/iswitch/vice-city-screensaver/releases/download/v$version/" \
  --embed-release-notes "$release_dir"
```

Upload **appcast.xml** and the exact DMG it signs to the same GitHub release. The application follows the latest release for the feed, and each feed entry links to its version-specific DMG. The private signing key stays in the maintainer’s macOS Keychain.

## Credits

An independent fan project inspired by the color and atmosphere of Vice City. The models and procedural gradients in this project are original. The wallpaper settings bridge is based on [Phosphene](https://github.com/kageroumado/phosphene), with its [MIT notice](Extension/LICENSE-Phosphene) included. See the [project license](LICENSE).
