# Environment Report

**Date:** 2026-12-19  
**Workspace:** `/home/rythm/Desktop/storium`

## Operating System

- **Distribution:** Ubuntu 26.04.1 LTS (`resolute`)
- **Kernel:** `7.0.0-48-generic`

## Base Tools & Runtimes

| Tool | Status | Version | Path |
| --- | --- | --- | --- |
| Git | Installed | `2.53.0` | `/usr/bin/git` |
| curl | Installed | `8.18.0` | `/usr/bin/curl` |
| unzip | Installed | `6.00` | `/usr/bin/unzip` |
| FFmpeg | Installed | `8.0.1-3ubuntu2` | `/usr/bin/ffmpeg` |
| SQLite (`sqlite3`) | Installed | `3.46.1` | `/usr/bin/sqlite3` |

## Flutter SDK & Linux Desktop Build Dependencies

- **Flutter SDK:** `3.50.3` (`stable` channel, revision `493b58a7f9`) at `/home/rythm/flutter`
- **Dart:** `3.14.3`
- **DevTools:** `2.61.0`
- **Linux Desktop Enabled:** `enable-linux-desktop: true`

| Package / Tool | Status | Version |
| --- | --- | --- |
| `clang` | Installed | `21.1.8` (`Ubuntu clang version 21.1.8 (6ubuntu1)`) |
| `cmake` | Installed | `4.2.3` |
| `ninja` | Installed | `1.13.2` |
| `pkg-config` | Installed | `2.5.1` |
| GTK 3 dev (`gtk+-3.0` / `libgtk-3-dev`) | Installed | `3.24.52` |

## `flutter doctor -v` Output

```text
[✓] Flutter (Channel stable, 3.50.3, on Ubuntu 26.04.1 LTS 7.0.0-48-generic,
    locale en_US.UTF-8) [33ms]
    • Flutter version 3.50.3 on channel stable at /home/rythm/flutter
    • Upstream repository https://github.com/flutter/flutter.git
    • Framework revision 493b58a7f9 (9 days ago), 2026-12-10 11:52:49 -0800
    • Engine revision 9512202666
    • Dart version 3.14.3
    • DevTools version 2.61.0
    • Feature flags: enable-web, enable-linux-desktop, enable-macos-desktop,
      enable-windows-desktop, enable-android, enable-ios, cli-animations,
      enable-native-assets, enable-record-use, enable-swift-package-manager,
      omit-legacy-version-file, enable-lldb-debugging, enable-uiscene-migration

[✗] Android toolchain - develop for Android devices [23ms]
    ✗ Unable to locate Android SDK.
      Install Android Studio from:
      https://developer.android.com/studio/index.html
      On first launch it will assist you in installing the Android SDK
      components.
      (or visit https://flutter.dev/to/linux-android-setup for detailed
      instructions).
      If the Android SDK has been installed to a custom location, please use
      `flutter config --android-sdk` to update to that location.


[✓] Chrome - develop for the web [11ms]
    • Chrome at google-chrome

[✓] Linux toolchain - develop for Linux desktop [428ms]
    • Ubuntu clang version 21.1.8 (6ubuntu1)
    • cmake version 4.2.3
    • ninja version 1.13.2
    • pkg-config version 2.5.1
    • OpenGL core renderer: Mesa Intel(R) UHD Graphics (CML GT2)
    • OpenGL core version: 4.6 (Core Profile) Mesa 26.2.4-1ubuntu1~26.04.1
    • OpenGL core shading language version: 4.60
    • OpenGL ES renderer: Mesa Intel(R) UHD Graphics (CML GT2)
    • OpenGL ES version: OpenGL ES 3.2 Mesa 26.2.4-1ubuntu1~26.04.1
    • OpenGL ES shading language version: OpenGL ES GLSL ES 3.20
    • GL_EXT_framebuffer_blit: yes
    • GL_EXT_texture_format_BGRA8888: yes

[✓] Connected device (2 available) [92ms]
    • Linux (desktop) • linux  • linux-x64      • Ubuntu 26.04.1 LTS
      7.0.0-48-generic
    • Chrome (web)    • chrome • web-javascript • Google Chrome 159.0.8154.107

[✓] Network resources [1,859ms]
    • All expected network resources are available.

! Doctor found issues in 1 category.
```

> **Note:** Only the Android toolchain check is marked `[✗]`, which is not required for Flutter Linux desktop development. All Linux desktop toolchain, device, and network checks passed.
