# Changelog

## 1.0.5

- Fixed an issue where the screen saver could stay frozen on one display after the Mac woke from sleep.
- Palms now keep a clean silhouette up close. Overlapping leaves no longer create dark patches.
- Optimized palm rendering to reduce GPU work without losing detail or edge smoothing.
- On high-refresh-rate displays, the screen saver now adjusts its frame rate automatically to save power. Camera speed and resolution stay the same.

## 1.0.4

- Palm leaves have smoother edges on non-Retina displays, especially at the tips.
- Fixed a freeze when switching displays. The screen saver now animates on the MacBook display when you unplug external monitors and resumes on those monitors when you reconnect them.

## 1.0.3

- Check for updates directly from the setup window. You can also enable automatic checks while the app is open.
- The setup window is now available in 31 languages.
- The app and disk image have new icons inspired by the wallpaper. The app icon adapts to your macOS icon appearance.

If you’re using 1.0.2 or earlier, install 1.0.3 manually once. You can get future updates from the app.

## 1.0.2

- The screen saver now resumes animation if it stops drawing frames on the lock screen after waking from sleep.

## 1.0.1

- Fixed an issue where the desktop could keep the night sky after waking from sleep in Follow Local Time mode.

## 1.0.0

- Native macOS wallpaper and screen saver with a live Metal scene, 3D palms, and multi-display support.
- A two-second slowdown on unlock that holds the final camera position on the desktop.
- One Sky menu with six original procedural palettes and automatic modes that follow macOS appearance or local time.
- Local Time mode updates the sky on the desktop while the camera remains still.
- One-click setup for the wallpaper and screen saver, with backups of the previous wallpaper settings.
- Settings in 31 languages, an English installation guide, and screenshots rendered in Metal.
