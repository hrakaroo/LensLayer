# LensLayer

LensLayer is a native macOS app for composing live video. Crop your webcam feed, blur or replace the background, then add a watermark, a countdown or a label driven by JSON. Send the result to Zoom through **LensLayer Virtual Camera** and record a clean copy from a separate branch. Recordings are video-only. Your microphone stays in the calling app.

Thank you to [Benedikt Terhechte](https://github.com/terhechte) for sharing [Emyn](https://github.com/terhechte/Emyn) under the MIT License. We adapted Emyn’s Core Media I/O camera provider, extension entry point and parts of its Xcode project for LensLayer.

![LensLayer editor with a camera feeding two overlays and Video Out. A built-in logo supplies the watermark. Static JSON, JSON Extract and Text supply an ACME quote.](docs/images/lenslayer-editor.png)

*The editor above uses the built-in landscape, a translucent LensLayer watermark and a fictional ACME quote. [View the full 1280 × 720 frame](docs/images/lenslayer-output.png).*

## Install LensLayer 1.2.0

LensLayer runs on **macOS 14 or later** on Apple silicon and Intel Macs. The universal app and its virtual camera extension are signed with Developer ID. Apple has notarized the disk image.

1. Download [LensLayer-1.2.0.dmg](https://github.com/hrakaroo/LensLayer/releases/download/v1.2.0/LensLayer-1.2.0.dmg). The [GitHub release](https://github.com/hrakaroo/LensLayer/releases/tag/v1.2.0) includes checksums and source for [building with Xcode](DEVELOPMENT.md#signed-build).
2. Drag **LensLayer** to **Applications** and open it there. Upgrading from an earlier build? Quit the old app and [back up your workflows](DEVELOPMENT.md#workflow-compatibility-and-recovery) first. Previous versions cannot open a workflow library containing the new tools.
3. Choose **Setup → Install or update camera** and follow the macOS approval prompt. See [camera setup and troubleshooting](PROJECT.md#publish-to-a-calling-app).

## Use the virtual camera

Select your physical camera, click **Start camera**, check **Video Out**, then click **Publish video**. Pick **LensLayer Virtual Camera** in your calling app.

LensLayer provides **one 720p, 30 fps virtual camera**. You can branch the input into several Video Out nodes and switch which one publishes. Changing the active route stops publishing for review. **Not publishing** means video stays local. **Stop publishing** leaves the local preview and any recording running. **Stop camera** finishes the recording and returns to the sample scene.

**Closing the editor keeps your session running.** Your camera, recording, timers and data feeds stay active. Click the layers icon in the macOS menu bar to [reopen the editor or stop the camera](PROJECT.md#menu-bar-controls). Look for a record symbol during recording. Quit LensLayer with **⌘Q** to finish the take and end the session.

## Try the editor

Open the full app to explore the sample scene without starting your camera. Developers can also run `./preview.sh` from the source directory with a recent full Xcode installation. This builds **LensLayer Preview**, a separate editor with its own workflows and no virtual camera installation or publishing. It requires no developer account.

### Recreate the screenshot

1. Open the workflow menu at the top left and choose **JSON overlay example…**. Name it **Market update**.
2. Drag **Watermark** from **Shortcuts** onto the blue wire between **Camera** and **Overlay**. LensLayer inserts an **Image** node and a second **Overlay** together.
3. Keep the logo at bottom right and the quote at bottom left. Select **Static JSON** and change `price` to see the label update. Select **Video Out** and press **Space** on the canvas to enlarge the result.

The two Overlay nodes are named *Watermark* and *Stock quote* in the screenshot. The [walkthrough](PROJECT.md#watermark-and-stock-quote) includes the exact settings and explains how to replace the sample with a JSON file or HTTP feed.

## Other workflows

- [Crop, zoom and adjust color](PROJECT.md#framing-and-color).
- [Record video and take snapshots](PROJECT.md#recordings-and-snapshots). Save a clean MP4 while sending a watermarked feed to Zoom.
- [Blur or replace the background](PROJECT.md#background-effects). Put the effect before Overlay to keep graphics sharp and turn off background effects in Zoom.
- [Run a speaker countdown](PROJECT.md#speaker-countdown) with green, yellow and red cues. Pop out the controls and minimize the builder.
- [Mirror the camera](PROJECT.md#mirror-and-flip) before adding text so the label stays readable.
- [Compare two outputs](PROJECT.md#branches-and-outputs) or use a Preview node for a private branch.
- [Read a changing value](PROJECT.md#data-sources) from a JSON file or an HTTP endpoint. Configured feeds can run while the camera is off. [Review what gets saved](PROJECT.md#privacy-and-local-storage) before using a real source.

## Project notes

[User guide](PROJECT.md) · [Toolbox reference](PROJECT.md#toolbox) · [1.2.0 release notes](docs/releases/v1.2.0.md) · [Version history](CHANGELOG.md)

Returning to development? Start with [AGENTS.md](AGENTS.md) and the [developer guide](DEVELOPMENT.md#resume-work) for the last verified build, test commands and remaining manual checks.

## License

LensLayer is available under the [MIT License](LICENSE).

See the [Emyn copyright and permission notice](THIRD_PARTY_LICENSE.txt) and [source credits](DEVELOPMENT.md#emyn-credits) for the files we adapted.
