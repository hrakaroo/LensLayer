# Developing LensLayer

[README](README.md) · [User guide](PROJECT.md) · [Version history](CHANGELOG.md) · [AGENTS.md](AGENTS.md)

## Resume work

The 1.2.0 source baseline builds both the host and extension as **1.2.0 (14)** using workflow schema **2**. See [release notes](docs/releases/v1.2.0.md) and [version history](CHANGELOG.md). Check the versions actually installed before upgrading. No sibling repository, running server or previous build directory is needed.

1. From the repository root, check `git status -sb` and `git log -5 --oneline`. Compare the code with the last working version before touching signing or storage.
2. On macOS, check `xcodebuild -version`, `xcrun swiftc --version` and `python3 --version`. Select a full Xcode installation that supports the `.icon` asset in `App/`. Both targets have a macOS 14 deployment target. The last local build used Xcode 27.3 and Swift 6.4.4 on Apple silicon. Earlier toolchains have not been verified.
3. Run `./test.sh`. For UI work, run `./preview.sh` and [recreate the sample](PROJECT.md#watermark-and-stock-quote). This avoids replacing a working camera installation.
4. Pick a small change and add a regression test at the nearest boundary. Check the [manual scenarios](#manual-checks) relevant to that change before switching builds.

### Local editor and tests

| Command | Result |
| --- | --- |
| `./preview.sh` | Compiles the app sources with Swift, builds the icon, signs the preview ad hoc and opens `.build/LensLayer Preview.app`. Quit any existing preview first. |
| `./test.sh` | Compiles the explicitly listed Swift files, runs `Tests/main.swift` and starts a temporary Python 3 server on loopback for HTTP tests. |
| `mkdir -p .build && ./test.sh "$PWD/.build/composite.png"` | Also exports the suite’s sample watermark frame. The documentation screenshot uses a separate two-overlay workflow. |

Use a macOS graphics session for AppKit and Core Image. The tests exercise graph validation, wire hit testing, migrations, rendering, shared frames, timers and feeds with temporary files and synthetic images. They leave the physical camera and installed extension alone. A sandbox that blocks listening on loopback will prevent the HTTP fixture from starting.

The preview uses a separate bundle ID and container. The preview script removes the shared app group and system extension install entitlements. The editor can still open a webcam or poll configured feeds. Use a fresh sample workflow for screenshots.

## Signed build

The Xcode project contains the app and a Core Media I/O camera extension. The project includes the original signing identifiers. For an independent build, select your own team and provisioning in **Signing & Capabilities** for both targets. Apple’s [camera extension guide](https://developer.apple.com/documentation/coremediaio/creating-a-camera-extension-with-core-media-i-o) covers the host, shared group and extension setup.

Keep the following values consistent when changing the signing identity. Search for the current values across the project before editing.

| Setting | Locations |
| --- | --- |
| Team, app ID, extension ID, embedded product | `LensLayer.xcodeproj/project.pbxproj`, both Debug and Release. The extension product name contains its identifier. |
| Extension activation and removal | The identifier used by `Installer.request` in `App/Studio.swift` must match the extension bundle ID. |
| Shared App Group | `App/LensLayer.entitlements`, `Camera/Camera.entitlements` and `SharedFrameConfiguration.group` in `Shared/FrameChannel.swift`. Both targets need access to the same group. |
| Extension Mach service | `CMIOExtensionMachServiceName` in `Camera/Info.plist`. Check the team prefix and extension ID. |
| Device and stream identity | `VirtualCameraIDs` in `Camera/Provider.swift`. Preserve stable identifiers across upgrades. Choose distinct device, stream and legacy IDs for a separate camera that must coexist. |
| Local preview identity | `preview.sh` and `Studio.previewOnly` in `App/Studio.swift` must agree. Keep the preview separate from the signed host. |

Build from the repository root with the configured signing team.

```sh
xcodebuild -project LensLayer.xcodeproj -scheme LensLayer \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath .build/Xcode build

app=".build/Xcode/Build/Products/Release/LensLayer.app"
codesign --verify --deep --strict "$app"
codesign --verify --strict "$app"/Contents/Library/SystemExtensions/*.systemextension
```

For a local installation, end any live session, wait for **Saved** and quit the old app. Back up the app outside `/Applications` and [preserve the workflow library](#workflow-compatibility-and-recovery). Copy the verified app to `/Applications`. Open that copy and follow the [camera setup steps](PROJECT.md#publish-to-a-calling-app). Check `systemextensionsctl list` for the LensLayer extension if approval is unclear. A local signing check does not establish that a binary is ready for public distribution.

## Release procedure

Run commands from the LensLayer repository on a Mac with Xcode, Python 3.9 or later, a graphics session and the signing setup described under [Signed build](#signed-build). The app and extension each use Hardened Runtime. The release script expects the same version and build number on both. For the next release, update both targets in Debug and Release, `VERSION` and `BUILD` in [release.py](release.py), the changelog and the versioned notes under `docs/releases/`. Review the staged files, including the notices and sample images.

### Prepare locally

```sh
python3 release.py prepare
```

This uses the Git index. Review `git diff --cached` before preparing a new commit. Unstaged changes and untracked files block the build. From an existing tag, use a clean checkout. Each run needs a fresh version directory. Move a previous run aside first to preserve its archive and notarization record.

The script extracts the exact source ZIP, runs `./test.sh`, archives the universal Release scheme and verifies both binaries, entitlements and license resources. It creates the following under `.build/release/1.2.0/`.

| Path | Purpose |
| --- | --- |
| `LensLayer.xcarchive` | Private Xcode archive for distribution export. Keep it with its debug symbols. |
| `local/` | Private build products, a development-signed app in a `LOCAL-ONLY.dmg`, and later the signed submission and Apple response. |
| `release-notes.md` | Copy of the [release text](docs/releases/v1.2.0.md) to use on GitHub. |
| `dist/` | Source ZIP and SHA-256 checksums. The public disk image appears only after notarization passes. |

Commit the verified tree and tag that commit `v1.2.0`. Packaging and notarization require the same tree, tag and source ZIP. A successful local build alone does not qualify the app for distribution.

### Sign for direct distribution

Use the project team’s [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). The Account Holder can create it in [Xcode’s certificate manager](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates) under Settings → Apple Accounts → team → Manage Certificates → +. Store the private key securely and keep it out of Git. Check for a usable identity on the build Mac.

```sh
security find-identity -v -p codesigning | grep 'Developer ID Application'
python3 release.py package
```

Xcode exports the app and embedded camera extension for Developer ID distribution. The app needs a distribution profile authorizing system extension installation. If signing resources are missing, check both targets and the team in Xcode. To let Xcode contact Apple and manage provisioning resources, run `python3 release.py package --provision`. The script checks both signatures and timestamps before creating and signing a disk image. Signing uses Apple’s timestamp service.

### Notarize and publish

Create a named Keychain profile once per build Mac. Enter credentials only in the interactive prompt. With an Apple Account, use an app-specific password. The second command sends the signed disk image to [Apple’s notary service](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

```sh
xcrun notarytool store-credentials LensLayer
python3 release.py notarize LensLayer
cd .build/release/1.2.0/dist
shasum -a 256 -c SHA256SUMS
```

The script waits for acceptance, staples and validates the ticket, checks Gatekeeper and updates the final checksums. If Apple rejects a submission, inspect `local/notary.json` and retrieve the log with `xcrun notarytool log SUBMISSION_ID --keychain-profile LensLayer`. Fix the reported issue and prepare a new build. Preserve the original records.

Before publishing, test the downloaded image on a separate Mac. Check a fresh install, extension approval, upgrade from the previous app, the [manual checks](#manual-checks) and a remote viewer. Record the actual test results and remaining limitations. Push the reviewed commit and tag to the intended repository, then create a regular GitHub release for that tag. Use `release-notes.md` for the description and attach only the final contents of `dist/`. The script never pushes to GitHub or replaces an installed app.

## Emyn credits

LensLayer’s virtual camera builds on [Emyn](https://github.com/terhechte/Emyn) by [Benedikt Terhechte](https://github.com/terhechte). The links below point to the [revision used for the initial adaptation](https://github.com/terhechte/Emyn/tree/2464f017b9bc7ad216641c25b0746625dd854c59). LensLayer uses its own frame channel and builds without a separate Emyn checkout.

| LensLayer file | Original Emyn source |
| --- | --- |
| [Camera/Provider.swift](Camera/Provider.swift) | [EmynVirtualCameraExtension/EmynVirtualCameraProvider.swift](https://github.com/terhechte/Emyn/blob/2464f017b9bc7ad216641c25b0746625dd854c59/EmynVirtualCameraExtension/EmynVirtualCameraProvider.swift) |
| [Camera/main.swift](Camera/main.swift) | [EmynVirtualCameraExtension/main.swift](https://github.com/terhechte/Emyn/blob/2464f017b9bc7ad216641c25b0746625dd854c59/EmynVirtualCameraExtension/main.swift) |
| [LensLayer.xcodeproj/project.pbxproj](LensLayer.xcodeproj/project.pbxproj) | [Emyn.xcodeproj/project.pbxproj](https://github.com/terhechte/Emyn/blob/2464f017b9bc7ad216641c25b0746625dd854c59/Emyn.xcodeproj/project.pbxproj) |

Keep the [original MIT notice](THIRD_PARTY_LICENSE.txt) with these adaptations.

## Architecture

The app owns capture, editing and rendering. The extension consumes the latest complete frame. The editor can render a sample scene without either a camera session or an extension connection.

| Area | Files and behavior |
| --- | --- |
| Editor | `App/LensLayer.swift` defines the editor window, toolbox and menu bar controls. `LensLayerDelegate` owns one `Studio` for the lifetime of the app and shuts it down on quit. `App/Inspector.swift` and `App/FeedInspector.swift` handle node settings and previews. |
| Graph and persistence | `App/Workflow.swift` defines typed nodes, links, validation, example graphs, insertion, arrangement, `Library` and `WorkflowStore`. Each input stores the upstream node ID. Nodes may feed multiple receivers. |
| Canvas | `App/Canvas.swift` handles AppKit drawing and input. `App/WireLayout.swift` calculates ports and curves from live positions. Drawing, selecting, dropping and reconnecting use the same paths. |
| Runtime | `App/Studio.swift` coordinates edits, undo, autosave, camera selection, AVFoundation capture, configuration and publishing. Watch `apply`, `configure`, `updateGraphics` and `display` when debugging a stale preview. |
| Graphics | `App/Renderer.swift` resolves purple sources in `SourceImages`, builds a source-first `RenderPlan` and caches scaled stamps. Shared upstream stages render once per frame. Placement can change without rebuilding a stamp. |
| Video files | `App/FileOutput.swift` owns security-scoped output folders, full-resolution PNGs and the H.264 writer. `App/VideoInspector.swift` provides controls for both file outputs and adjustments. `Tests/VideoTests.swift` checks the branches, masks, image pixels and decoded recording. |
| Backgrounds | `App/Background.swift` shares Apple Vision masks, refines edges and caches fitted photos. `App/BackgroundInspector.swift` owns the controls. `Tests/BackgroundTests.swift` substitutes synthetic masks to test the compositor deterministically. |
| Feeds | `App/Feeds.swift` handles scoped file reads, HTTP, extraction, text and image caching. Jobs belong to the active workflow and run independently of capture. |
| Countdown | `App/Countdown.swift` stores presets separately from monotonic deadlines and badge images. `App/CountdownControls.swift` shares the runtime between the inspector and the floating panel. |
| Camera | `Shared/FrameChannel.swift` is compiled into both processes. `Camera/main.swift` starts the provider. `Camera/Provider.swift` exposes the device and schedules output frames. |

### Follow a frame

1. `Studio` dispatches camera frames and renderer configuration on the serial capture queue. The camera-off path renders `Samples.scene` for local inspection.
2. `Renderer` composes video in graph order. Preview frames include all connected branches. UI updates are throttled to roughly 15 fps and skipped when the UI is busy. With the editor closed, `Studio.display` skips thumbnails and renders the union of the published path, active recording path and any requested snapshot path. Opening the editor restores previews without restarting feeds or timers.
3. During publication the host writes only the selected output. A failed frame must never substitute the raw input. A graph edit that changes `publishingRoute` stops publication for review. Repositioning a card, a data refresh or a countdown tick leaves that route intact.
4. The app group contains `live.bgra`. Its layout is an 8-byte `Double` timestamp in seconds since the reference date followed by one 1280 × 720 BGRA frame at four bytes per pixel. Reader and writer lock the mapped file during transfer. The extension emits black if the frame is unavailable or its age is outside `0..<0.5` seconds. A normal stop clears the file. A crash can leave pixels on disk.

Changing the frame dimensions, timestamp, pixel format or file layout is a cross-process change. Update and test the host and extension together, including how an older installed extension behaves.

### Background processing

For each enabled quality level, the first live frame seeds a stateful `VNGeneratePersonSegmentationRequest`. Subsequent frames use the latest completed result while one request at a time runs on a worker queue. The renderer shares a mask between branches of the same quality, mirrors or flips it with the upstream video and blends at most two masks for smoothing. Stopping capture drops the session. The camera-off landscape skips Vision.

Blur excludes the person before blurring the room to reduce color bleed, then composites the sharp foreground. Replacement caches a centered, aspect-fill image until its source changes. Place both effects upstream of Overlay. Test a moving subject as well as static edges, because video cadence and mask update cadence can differ.

### File destinations

The capture queue attaches one movie writer and consumes each still request once. The movie writer keeps at most four buffers in flight. Encoding runs on its own queue and uses camera presentation times on a 30 fps timeline. A slow encoder may drop frames. PNG encoding runs off the capture queue too. Only the selected Video Out path can write to the shared channel.

Folder bookmarks require user-selected read/write access in the app sandbox. Keep each grant open through finalization. Never persist a running state. On a route edit, compare `Workflow.route(to:)` for each active destination. On quit, wait for outstanding file writes before replying to AppKit. Closing the editor keeps recording active.

### Adding a node

1. Define its ports and defaults in `Workflow.swift`. Use `NodeKind.title` for both the toolbox label and the default node name. Check validation, duplication, insertion, layout, capacity and decoding old JSON. A toolbox shortcut can create ordinary nodes, as Watermark does.
2. Add toolbox/search entries, icon, tint, status and inspector controls. Preserve the socket semantics when changing the drawing.
3. Resolve a graphic through `SourceImages` or a video operation through `RenderPlan`. Keep file I/O and network access off the capture path. Preserve bypass, missing-source behavior and shared branches.
4. Update `test.sh` if a new Swift file is needed by the standalone tests. Check both the preview script and Xcode target membership. Add coverage for undo, persistence and a visible output change.

## Workflow compatibility and recovery

The signed host and standalone preview each use their own sandbox container. Inside its `Data/Library/Application Support/LensLayer/` directory, `Workflows.json` holds the active library. UUID-named PNGs hold imported graphics. The shared app group stores the frame separately.

Quit the app before copying or restoring the **whole** library directory. Keep backups private. Restoring JSON alone may lose the artwork it references. File bookmarks may need to be selected again, especially after a signing or container change.

| Version | Compatibility |
| --- | --- |
| 0.1 | A fresh library can import the legacy logo and saved placement. The originals stay in place. |
| 0.2–0.3 | Schema 1. The 0.4 migration expands legacy Watermarks into Image and Overlay while retaining the original layer IDs, style and connections. It saves `Workflows-before-0.4.json` before writing schema 2. |
| 0.4 | Schema 2. A compatible pre-transform library gets a one-time `Workflows-before-0.5.json` backup. |
| 0.5–0.6 | Transform nodes require 0.5 or later. Wire paths in 0.6 are calculated at display time. |
| 0.7 | Countdown nodes require 0.7. Opening a compatible existing library creates `Workflows-before-0.7.json` once. Runtime deadlines and panel state are transient. |
| 1.0.0 | Same workflow format as 0.7. The camera extension version changes from 0.1 (1) to 1.0.0 (8) with stable IDs and shared channel. |
| 1.1.0 | App and extension 1.1.0 (9). Existing 1.0.0 workflows and the shared channel remain compatible. Quit from the menu bar before upgrading or restoring the library. |
| 1.2.0 | App and extension 1.2.0 (14). Same schema and frame channel. Opening an existing compatible library makes `Workflows-before-1.2.0.json` once. 1.1.0 cannot decode background, crop, color or file destination nodes. Earlier 1.2.0 test builds also need a compatible library when rolling back. The optional `usesShortTitles` flag lets older libraries update exact default names and numbered variants once. Later renames survive a reload. |

For rollback, first preserve the current directory separately. Restore the matching older snapshot as `Workflows.json` alongside its assets, then launch the matching app. The automatic snapshots are one-time copies. They can predate later edits. If the editor reports a read-only library, keep the original files and investigate decoding or validation before saving anything.

## Manual checks

- **File outputs** — Test a cropped and color-adjusted branch before Overlay and a snapshot after it. Reopen the app to verify output folder access. Record with the editor closed and publishing off, then while publishing. Test the menu bar, a disconnected camera, revoked folder access, a full disk and quit during a take. Check playback and confirm the watermark appears only where connected.
- **Backgrounds** — Start the camera. Try both effects before a watermark with Zoom effects off. Check a still subject, hand movement, hair, an empty room, the tightness and feather controls, and toggling the effect. Compare a portrait photo with a wired image. Check a mirrored branch, close and reopen the editor while publishing, and switch cameras after stopping capture.
- **Sample scene** — Recreate the [watermark and quote](PROJECT.md#watermark-and-stock-quote). Change `price`, then try an invalid path. The quote should disappear while the watermark remains. Restore the path. Move Text above and below the video source and check that port colors, selection and reconnecting still work.
- **Timer** — Drop Countdown on a blue wire. Try a six-second duration with yellow at four seconds and red at one second. Pop it out, minimize the builder, pause, resume and dock. Check the red hold at zero. Reopen the workflow and check the preset is ready.
- **Branches** — Open the two-output example, hide one layer and confirm that both branches still render. Check Mirror before and after a label. Verify transforms preserve alpha on an image branch.
- **Live session** — In a controlled call, verify the remote view with a second participant. Check input selection, output switching, re-publishing, a disconnected source, graceful stop and recovery. Confirm that a stopped feed turns black. Synthetic tests do not validate a real calling app.
- **Menu bar** — Check camera off, local capture and publishing. Close the editor with the red button and ⌘W during a call with a countdown and changing quote. Confirm both update remotely. Choose **Show LensLayer** after closing and minimizing. Verify one editor returns. Try **Stop Publishing**, then **Stop Camera**. Publish again, close the editor, quit from the menu bar and check that output clears. Relaunch with capture and publishing off.
- **Long session** — Profile dropped frames, CPU and memory with several overlays, a polling source and a running countdown. Compare preview-only and publishing modes.

## Publishing and future work

Before sharing the source, review the staged diff and Git history for personal data, local paths and credentials. Keep signing keys, workflow libraries, imported graphics, generated apps, app backups and live frames out of the repository. Include both the [LensLayer MIT license](LICENSE) and the [third-party MIT notice](THIRD_PARTY_LICENSE.txt) with source and binary distributions. The Xcode host target and standalone preview copy both files into the app’s `Contents/Resources/` directory.

For documentation images, use the built-in scene, logo and fictional Static JSON in a clean preview. Capture only the editor window and the rendered frame. Keep the quote above the blue route, its logo source below and the Stock quote inspector selected. For the video tools screenshot use the built-in landscape and branch off before and after the logo. Verify the PNGs in `docs/images/` and their Markdown links after replacing them.

For a release, record the app and extension versions independently, the exact checks completed and any migration requirements in [CHANGELOG.md](CHANGELOG.md). Keep a known-good Git reference and a local app backup.

The next useful verification is a long call with both branches and an independent viewer. Possible future changes include a rolling chart fed by a numeric value, authenticated feeds with credentials kept outside workflow JSON, and independent virtual devices. Multiple devices would need distinct device identities, frame channels and publishing state. Multiple Video Out nodes currently select a single device.
