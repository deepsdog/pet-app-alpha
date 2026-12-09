# Kumpaw branding

Logo, app icons and splash assets for Kumpaw. `scripts/bootstrap.sh` / `bootstrap.ps1` copy them into the generated `android/`, `ios/` and `web/` folders, so they survive regeneration.

| Path | Used for |
|---|---|
| `android-res/` | Launcher icons (mipmap mdpi–xxxhdpi, round, adaptive foreground + `#46BCC0` background) → `android/app/src/main/res/` |
| `ios-AppIcon.appiconset/` | iPhone/iPad/App Store icons → `ios/Runner/Assets.xcassets/AppIcon.appiconset/` |
| `launch/` | Launch screen logo: Android `drawable/launch_logo.png`, iOS `LaunchImage.imageset` |
| `play-store/` | Google Play icon 512 and feature graphic 1024×500 (upload manually) |
| `splash/` | Full-screen splash/marketing images (iPhone, Android, iPad) |
| `web/` | Copied over the generated `web/` folder: index.html (title, loading screen), favicon, PWA icons, manifest |
| `source/` | Editable SVG sources, 2048 px logo, wordmark |

Colours: teal `#46BCC0` (gradient `#5CD0CF` → `#2FA7B0`), red `#E5533D`, outline `#3B2A20`. Wordmark font: Inter Black.
In-app logo: `assets/branding/kumpaw_logo.png` (1x/2x/3x).
