# Working on LensLayer

LensLayer is a native macOS app with a SwiftUI editor, an AppKit graph canvas and a Core Media I/O camera extension. This repository is self-contained. Run commands from the directory containing `LensLayer.xcodeproj`.

## Start here

- Read [README.md](README.md) for the product, [PROJECT.md](PROJECT.md) for exact UI behavior and [DEVELOPMENT.md](DEVELOPMENT.md) for the architecture and recovery procedure. [CHANGELOG.md](CHANGELOG.md) records version history and migration details.
- Check `git status -sb` and `git log -5 --oneline`. Preserve unrelated edits. A clean checkout and the docs should be sufficient to resume work without previous chats, temporary scripts or a sibling project.
- The 1.2.0 baseline has one physical input and one virtual camera with selectable branches. The next unverified items are a real second-viewer call and sustained performance under load. See [manual checks](DEVELOPMENT.md#manual-checks).

## Iterate and verify

- Use `./test.sh` for the Swift integration suite. It needs a macOS graphics session, Python 3 and loopback access. Add new model or renderer files to the explicit compiler list in `test.sh` when needed.
- Use `./preview.sh` for the separate sandboxed preview. Quit an earlier **preview** before rebuilding it. Use the built-in landscape, logo and Static JSON for demonstrations. Keep the live app, saved workflows and camera extension undisturbed during ordinary development.
- For app, UI or extension changes, also check the [Xcode build](DEVELOPMENT.md#signed-build). The preview script and tests do not build the extension. For a local upgrade, check the version, back up the app and library, verify signatures and confirm that capture is idle before replacement.
- Report which checks ran, which were skipped and whether an installed build changed. Keep setup steps, examples and release notes aligned with code changes.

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

Read [the release procedure](DEVELOPMENT.md#release-procedure) before packaging. Keep both Xcode targets, `release.py` and release notes aligned. Use `python3 release.py prepare` to test the staged source ZIP and produce a private archive and local disk image. Keep signing, Apple submission and GitHub publication separate. Only share a disk image from `dist/` after notarization and a clean installation test. Never upload `local/` or an Xcode archive.

## Public materials

Use fictional samples and inspect the final PNGs. Do not commit personal footage, workflow exports, URLs with credentials, private signing material, installer backups or `.build/`. Keep the README credit to Benedikt Terhechte and the link to [Emyn](https://github.com/terhechte/Emyn). If adapting more code, update the [source credits](DEVELOPMENT.md#emyn-credits). Preserve [LICENSE](LICENSE) and [THIRD_PARTY_LICENSE.txt](THIRD_PARTY_LICENSE.txt) in source archives and in both app builds. Check those resources after packaging changes. Leave publication decisions to the repository owner.
