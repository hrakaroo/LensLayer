# Working on LensLayer

LensLayer is a native macOS app with a SwiftUI editor, an AppKit graph canvas and a Core Media I/O camera extension.

## Start here

1. Open the LensLayer checkout containing this file and `LensLayer.xcodeproj`. Run `git rev-parse --show-toplevel`, `git status -sb` and `git log -5 --oneline`. Preserve unrelated edits. This checkout contains all the source needed to resume.
2. The last published baseline is [v1.2.0](https://github.com/hrakaroo/LensLayer/releases/tag/v1.2.0) at `3718e16`. The host and bundled extension are both **1.2.0 (14)**, with workflow schema **2**. Run `git diff --stat v1.2.0..HEAD` to see changes since release. [Check installed versions separately](DEVELOPMENT.md#check-installed-versions).
3. See [Resume work](DEVELOPMENT.md#resume-work) for the tested toolchain, verification status and first local run. Start with `./test.sh`. Use [the architecture map](DEVELOPMENT.md#architecture) to locate the relevant Swift files, [PROJECT.md](PROJECT.md) for UI behavior and [CHANGELOG.md](CHANGELOG.md) for compatibility history.
4. If resuming verification, the main open checks are a second Mac, a remote viewer and sustained recording under load. See [manual checks](DEVELOPMENT.md#manual-checks). Use the offline sample for routine edits.

## Product scope

One physical camera can feed many branches. Only the selected Video Out publishes to the single virtual camera. One **Record to File** branch can save a video-only H.264 MP4 independently. Snapshot saves PNGs and works with the camera-off sample. See the [toolbox](PROJECT.md#toolbox) for the supported tools.

## Iterate and verify

- Use `./test.sh` for the Swift integration suite. It needs a macOS graphics session, Python 3 and loopback access. Add new model or renderer files to the explicit compiler list in `test.sh` when needed.
- Use `./preview.sh` for the separate sandboxed preview. Quit an earlier **preview** before rebuilding it. Use the built-in landscape, logo and Static JSON for demonstrations. Keep the live app, saved workflows and camera extension undisturbed during ordinary development.
- For app, UI or extension changes, also check the [Xcode build](DEVELOPMENT.md#signed-build). The preview script and tests do not build the extension. For a local upgrade, check the version, back up the app and library, verify signatures and confirm that capture is idle before replacement.
- Report which checks ran, which were skipped and whether an installed build changed. Keep [README.md](README.md), the user guide and developer guide aligned with code changes. Refresh this handoff and the changelog when the release baseline changes.

## Invariants to preserve

- Capture and publishing are explicit actions. Only complete, processed frames on the chosen Video Out route may reach the shared channel. Never fall back to raw input on a render error. Leave the sample scene and Preview branches local.
- Preserve route-change safeguards in `Studio.apply`. A running timer, data refresh, styling edit or canvas movement must not rewire the graph or restart publishing. Closing the editor keeps the session alive and suspends preview rendering. Minimizing it keeps the timer panel usable. Quit must clean up the session even when no editor is open.
- Use `Workflow` for graph mutations, validation and routing. The purple Overlay socket is always `Socket.secondary`, regardless of its height. Drawing and hit testing use `WireLayout`. Watermark expands into Image and Overlay. Retain legacy decoding.
- Keep acquisition, parsing and badge creation off the per-frame path. Reuse unchanged graphics. Test new render operations with synthetic pixels, branches, transforms, bypass and missing inputs.
- Blur and Wallpaper use Apple Vision on the clean camera. Keep one in-flight analysis per quality, share masks across branches and apply upstream crop and reflection operations to the mask in graph order. Like Overlay, Wallpaper uses `Socket.secondary` for its optional image. Check the 1.2.0 rollback snapshot before switching to a previous build.
- Keep file destinations independent of Video Out. Dropping one on a wire should branch from its source. Encode away from the capture queue, bound buffered frames, keep recording with the editor closed and finalize on quit. Test MP4 and PNG outputs using temporary directories.
- Keep old workflow libraries readable. Add migration and recovery tests when the saved format changes. Use temporary directories in tests. Leave the user’s Application Support and App Group files alone.
- Treat signing IDs, camera identity and the shared frame format as coordinated host/extension settings. Update all consumers together if the task calls for changing them.

## Release checks

Read [the release procedure](DEVELOPMENT.md#release-procedure) before packaging. Keep both Xcode targets, `release.py` and release notes aligned. Use `python3 release.py prepare` to test the staged source ZIP and produce a private archive and local disk image. Keep signing, Apple submission and GitHub publication separate. Use a new version for each release. Preserve published tags and their downloads. Only share a disk image from `dist/` after notarization and a clean installation test. Never upload `local/` or an Xcode archive.

## Public materials

Use fictional samples and inspect the final PNGs. Do not commit personal footage, workflow exports, URLs with credentials, private signing material, installer backups or `.build/`. Keep the README credit to Benedikt Terhechte and the link to [Emyn](https://github.com/terhechte/Emyn). If adapting more code, update the [source credits](DEVELOPMENT.md#emyn-credits). Preserve [LICENSE](LICENSE) and [THIRD_PARTY_LICENSE.txt](THIRD_PARTY_LICENSE.txt) in source archives and in both app builds. Check those resources after packaging changes. Leave publication decisions to the repository owner.
