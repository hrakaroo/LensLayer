# LensLayer version history

The app and the camera extension have independent version numbers. The [developer guide](DEVELOPMENT.md#workflow-compatibility-and-recovery) describes workflow backups and compatibility.

## 1.2.0 · December 29, 2026

- Added **Record to File** for video-only H.264 MP4s and **Snapshot** for full-size PNGs. Branch off a blue wire, choose a folder and control each output from the inspector or menu bar. The app now has write access to user-selected locations.
- Added **Crop & Zoom** with draggable framing and **Color Correction** with brightness, contrast, saturation and warmth. The Vision mask follows upstream crops and reflections.
- The toolbox starts with Sources and ends with Destinations. The Shortcuts section follows Layers, and Transforms comes after Data. The toolbox, canvas and inspector now use **Image**, **Blur** and **Wallpaper**. Previous default names update when you open a workflow, including numbered names. Search also accepts the old names.
- Added **Blur** and **Wallpaper** with Apple Vision. Adjust edge tightness, feathering, smoothing and quality independently on each node. Choose a replacement photo or connect a purple image source.
- Added a one-time pre-1.2.0 workflow snapshot. Earlier versions cannot open a library once it contains the new background, adjustment or file destination nodes. The app and camera extension are both 1.2.0 (14). The camera identity, shared video format and workflow schema 2 are unchanged. See the [release notes](docs/releases/v1.2.0.md).
- Published [v1.2.0](https://github.com/hrakaroo/LensLayer/releases/tag/v1.2.0) from `3718e16`. The universal disk image is Developer ID signed, notarized and stapled. Verified Gatekeeper on the build Mac and checked the public DMG and source ZIP against `SHA256SUMS`.
- Verified synthetic camera branches, person masks, all 20 toolbox drops, MP4 playback and PNG snapshots. A remote viewer, a second Mac and sustained recording under load remain unverified.

## 1.1.0 · December 29, 2026

- Added a layers icon in the macOS menu bar. Check camera status, reopen the editor, stop publishing, stop the camera or quit.
- Closing the editor now keeps live video, countdowns and data feeds running. Hidden previews stop rendering. Quitting still ends the session.
- The app and camera extension are 1.1.0 (9). Workflow schema 2 and the shared frame format are unchanged. See the [release notes](docs/releases/v1.1.0.md).

## 1.0.0 · December 28, 2026

- Prepared the first full release of LensLayer for macOS 14 and later. See the [release notes](docs/releases/v1.0.0.md) for features and installation.
- Set the app and camera extension to 1.0.0 (8). The virtual camera IDs, shared frame format and workflow schema 2 are unchanged. Update the extension from Setup when upgrading.
- Changed the idle status in the full app to **Not publishing**. **Preview only** identifies the separate developer preview.
- Added universal Release builds from the source ZIP, signature and entitlement checks, disk image packaging and a separate notarization step.

- Added an MIT license for LensLayer, credited Benedikt Terhechte for [Emyn](https://github.com/terhechte/Emyn) and included both MIT notices in the app and preview bundles.
- Added a README, a two-overlay screenshot and sample output, a user walkthrough and development handoff notes.
- Switched the built-in JSON example and its test to a fictional ACME quote. Explicitly saved JSON and custom templates remain unchanged.

## 0.7 · December 28, 2026

- Added Countdown graphics, configurable green, yellow and red timing, and a floating control panel that works with the builder minimized.
- Added one-step countdown insertion on a video wire. Presets persist and running state resets on workflow changes.
- Kept extension 0.1 and workflow schema 2. Older builds cannot load a library after a Countdown is saved.

## 0.6 · December 28, 2026

- Overlay automatically orders connected ports to reduce crossings. Longer wires can route around cards. Selection and drawing share the same geometry.

## 0.5 · December 26, 2026

- Added Mirror and Flip Vertical to video and image branches, with live bypass and preservation of image transparency.

## 0.4 · December 26, 2026

- Unified image and text compositing in Overlay. Watermark became a shortcut that adds an Image Source and an Overlay. Migrated existing watermark nodes and preserved a rollback copy.

## 0.3 · December 25, 2026

- Added HTTP and JSON file polling, Static JSON, JSON Extract, Text and color-coded connections.

## 0.2 · December 25, 2026

- Introduced saved node workflows, branching, selectable outputs and the macOS app icon.

## 0.1 · December 24, 2026

- Introduced webcam preview, watermark compositing and the 720p virtual camera extension.
