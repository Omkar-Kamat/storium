---
name: flutter-desktop-linux
description: >-
  Guides how Storium (storage_keeper) structures its Linux desktop window,
  pure-Dart services, abstract interfaces, and Dart isolates for background work.
  Use when adding or modifying Linux runner configuration, desktop windows,
  core/feature services, or isolate-based file/media processing.
---

# Flutter Desktop Linux Architecture (`storage_keeper`)

Use this skill when working on Linux windowing, service architecture, or background isolates in Storium.

## 1. Window & Runner Structure

- **Native Linux Runner:** `linux/runner/my_application.cc` hosts a `GtkApplication` with a `GtkWindow` (`1280x720` default size, title `"Storage Keeper"`) embedding `FlView`. The window is revealed on `first-frame` via `first_frame_cb`.
- **Flutter Entrypoint:** `lib/main.dart` boots `StorageKeeperApp` (`lib/app/app.dart`), which configures `MaterialApp` with `debugShowCheckedModeBanner: false` and `ColorScheme.fromSeed(seedColor: Colors.blueGrey)`.
- Keep native GTK/C++ changes minimal and focused in `linux/runner/`. Prefer Dart-side abstractions for application logic.

## 2. Layered Feature & Service Boundaries

Follow `lib/core/` and `lib/features/<feature>/{data,domain,ui}/`:

- **`ui/` (Presentation):** Widgets, pages, and view models. Must **never** import `dart:io` or reference filesystem paths, directories, or OS commands directly.
- **`domain/` (Contracts & Models):** Pure Dart entities, value objects, and abstract repository/service interfaces. No `package:flutter/widgets.dart` or `BuildContext`.
- **`data/` & `core/services/` (Implementations):** Concrete filesystem, SQLite, FFmpeg, and OS process integrations. Implement abstract interfaces from `domain/` or `core/services/` so `ui/` and `domain/` remain unit-testable with fakes/mocks.

## 3. Background Isolates

Offload CPU- or I/O-heavy work from the UI isolate so the desktop window never drops frames:

- **What belongs in an isolate:** Directory tree scanning, file hashing/deduplication, EXIF/media metadata extraction, thumbnail generation, and batch staging/restore operations.
- **How to structure isolates:**
  - Place isolate entrypoints and message types in `core/services/` or `features/<feature>/data/` (pure Dart, no Flutter imports).
  - Pass only sendable data across isolate boundaries (primitive values, `String` paths, `Uint8List`, immutable DTOs) — never `BuildContext`, `ReceivePort`, or UI objects.
  - Use `Isolate.run(...)` for one-shot tasks (e.g., computing a file hash or scanning a single folder) and long-lived `Isolate.spawn(...)` + `SendPort`/`ReceivePort` with progress/cancellation support for long scans.
  - Always handle errors and cancellation cleanly so worker isolates do not leak when a user leaves a screen.

## 4. Verification Checklist

1. Confirm no `dart:io` imports exist under `lib/**/ui/`.
2. Confirm no `package:flutter/widgets.dart` imports exist under `lib/**/data/`, `lib/**/domain/`, or `lib/core/services/`.
3. Run `flutter analyze` and `flutter test`.
4. Smoke-test on Linux with `flutter run -d linux` when windowing or isolate lifecycle changes.
