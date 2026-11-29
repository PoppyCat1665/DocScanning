# DocScanning

**100% Offline Native Mobile Document Scanner** built with Flutter and on-device OpenCV (`opencv_dart`).  
Zero cloud APIs, zero internet calls, zero API keys — `android.permission.INTERNET` is not even requested.

<p align="left">
  <a href="https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.6/DocScanning-v1.1.6.apk">
    <img src="https://img.shields.io/badge/Download_APK-v1.1.6-00E5FF?style=for-the-badge&logo=android&logoColor=white" alt="Download APK" />
  </a>
  <a href="https://github.com/PoppyCat1665/DocScanning/releases">
    <img src="https://img.shields.io/badge/Releases-v1.1.6-00E676?style=for-the-badge" alt="Releases" />
  </a>
</p>

---

## Versions

| Version | Date | Platform | Status | Download | Notes |
| --- | --- | --- | --- | --- | --- |
| **v1.1.6** | 2026-11-29 | Android 7.0+ (API 24+) / iOS | Latest | [Download `DocScanning-v1.1.6.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.6/DocScanning-v1.1.6.apk) | Added 2s batch scan cooldown, `ResolutionPreset.max` + `INTER_LANCZOS4` + anti-aliased Crisp B&W for cleaner non-pixelated text, and Page Size scale selector (`Auto` default, `A4`, `A3`, `US Letter`, `US Legal`) |
| **v1.1.5** | 2026-11-29 | Android 7.0+ (API 24+) / iOS | Archived | [Download `DocScanning-v1.1.5.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.5/DocScanning-v1.1.5.apk) | Fixed Smart Color (morphological dilation illumination ceiling + chroma boost so shadows lift without washing out colors) and fixed Remove Handwriting (protects illustrations, logos, colored banners, and printed titles) |
| **v1.1.4** | 2026-11-29 | Android 7.0+ (API 24+) / iOS | Archived | [Download `DocScanning-v1.1.4.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.4/DocScanning-v1.1.4.apk) | Improved up-close book/page detection (`convexHull` + `RETR_LIST` + `minAreaRect` fallback) and fixed Smart Color filter using gentle LAB CLAHE blending so colors stay rich without washing out to white |
| **v1.1.3** | 2026-11-28 | Android 7.0+ (API 24+) / iOS | Archived | [Download `DocScanning-v1.1.3.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.3/DocScanning-v1.1.3.apk) | Shutter flash fires only after frame is stored in memory + background batch processing so camera can move freely; added document-wide lighting/filter & handwriting cleaning bar on all pages |
| **v1.1.2** | 2026-11-28 | Android 7.0+ (API 24+) / iOS | Archived | [Download `DocScanning-v1.1.2.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.2/DocScanning-v1.1.2.apk) | Restored v1.1.0 signing compatibility, auto Batch mode + auto Crisp B&W, instant batch preview scaling to bottom-right thumbnail, EXIF-aligned paper edge detection & overlay, and improved handwriting removal |
| **v1.1.0** | 2026-11-28 | Android 7.0+ (API 24+) / iOS | Archived | [Download `DocScanning-v1.1.0.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.1.0/DocScanning-v1.1.0.apk) | Main menu library with past scans, Annotate mode, Single/Batch toggle, higher-res scans, faster shutter capture, patterned-background edge stability, camera resume fix, and GitHub auto-update check |
| **v1.0.0** | 2026-11-28 | Android 7.0+ (API 24+) / iOS | Archived | [Download `DocScanning-v1.0.0.apk`](https://github.com/PoppyCat1665/DocScanning/releases/download/v1.0.0/DocScanning-v1.0.0.apk) | Initial release: LAB paper detection, 4-corner loupe cropper, paper-safe filters, 2-stage offline handwriting removal + touch-up brush, multi-page PDF export |

---

## Core Features (100% On-Device)

1. **Native Camera & Multi-Page Session**
   - Full-screen rear camera viewfinder (`camera`) with tap-to-focus, flash toggle (`off` / `auto` / `torch`), auto-capture stability detection, and gallery import (`image_picker`).
   - Reorderable bottom multi-page tray with per-page editing, deletion, and single-PDF export/sharing (`pdf` + `share_plus`).

2. **On-Device Smart Paper & Table Edge Detection (`opencv_dart`)**
   - Persistent background Dart `Isolate` (`LiveEdgeDetectorIsolate`) keeps the UI at 60fps.
   - LAB-space edge detection (L-channel shadow edges for white-on-white paper + A/B chromatic edges for colored/pastel paper) with `MORPH_CLOSE` border bridging.
   - Interactive 4-corner perspective cropper with a zoomed-in circular loupe magnifier near your finger before `getPerspectiveTransform` + `warpPerspective`.

3. **Color-Safe Enhancement Filters**
   - **Original** — untouched flattened scan.
   - **Smart Color (Paper-Safe)** — LAB illumination normalization / background division that removes uneven shadows while preserving pastel/colored paper and crisp gridlines.
   - **Crisp B&W** — adaptive thresholding with horizontal/vertical morphological line preservation so thin table borders stay unbroken.

4. **100% Offline Handwriting Removal & Touch-Up**
   - **Stage 1 (Protection & Isolation):** Locks straight horizontal/vertical table gridlines (`MORPH_RECT`), separates uniform-stroke printed text via `connectedComponentsWithStats` + `distanceTransform`, and isolates colored pen ink (HSV) and graphite pencil (LAB `L`).
   - **Stage 2 (Inpainting):** Subtracts protected table/printed-text masks and fills handwriting regions using `cv.inpaint(..., INPAINT_TELEA)`.
   - **Interactive Controls:** Before / After split-slider comparison and a local **Erase / Restore** brush touch-up tool with undo.

---

## Project Structure

```text
lib/
├── main.dart
├── models/
│   └── scan_page.dart
├── screens/
│   ├── scanner_screen.dart
│   ├── crop_screen.dart
│   └── edit_screen.dart
├── services/
│   ├── vision_service.dart
│   ├── offline_cleaner_service.dart
│   └── pdf_export_service.dart
└── widgets/
    ├── document_overlay_painter.dart
    ├── loupe_magnifier.dart
    ├── before_after_slider.dart
    └── page_tray.dart
```

---

## Build from Source

```powershell
flutter pub get
flutter test
flutter build apk --release
```
