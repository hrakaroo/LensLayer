# LensLayer user guide

[Overview](README.md) · [Build and test](DEVELOPMENT.md) · [Version history](CHANGELOG.md)

Use the built-in landscape to set up a workflow before you start your camera. The first workflow has **Camera → Overlay → Video Out**, with an **Image Source** connected to the Overlay. The workflow menu at the top left lets you create, duplicate, rename, switch and delete workflows.

## Watermark and stock quote

Here is a sample frame from the [editor screenshot](docs/images/lenslayer-editor.png). The landscape and logo ship with LensLayer. The quote is fictional and uses local sample data.

![Sample mountain scene with ACME $142.35 in the lower left and a translucent LensLayer logo in the lower right](docs/images/lenslayer-output.png)

### Build the two layers

1. Choose **JSON overlay example…** in the workflow menu. Enter `Market update` and save. The example already connects the data nodes to the purple input of an Overlay. Rename that Overlay `Stock quote` in the inspector.
2. In **Static JSON**, use the sample below. In **JSON Extract**, set the path to `$.price` and **Decimals** to `2`. In **Text**, set the template to `ACME  ${{value}}`, use **Mint** and enable **Dark background**. The symbol and dollar sign are literal text. Only the price comes from the selected field.
3. Drag **Watermark** onto the blue wire between **Camera** and **Stock quote**. Rename the inserted Overlay `Watermark` and keep the built-in logo in **Image Source**. Your blue path should now be **Camera → Watermark → Stock quote → Video Out**.
4. Select each Overlay and use the corner buttons and sliders below. To fine-tune placement, drag the graphic in the inspector or enlarged preview. Select **Video Out** to check both layers together.

```json
{
  "symbol": "ACME",
  "price": 142.35
}
```

| Overlay name | Purple input | Corner | Width | Opacity | Softness |
| --- | --- | --- | --- | --- | --- |
| Watermark | Image Source | Bottom right | About 20% | 74% | 0.4 px |
| Stock quote | Text | Bottom left | 27% | 100% | 0 px |

Try changing `price` to `99.5`. The badge should read **ACME $99.50**. The logo should stay in place. To update the price automatically, replace **Static JSON** with a [file or HTTP source](#data-sources) that provides the same field.

### What is a shortcut?

A shortcut adds a small group of connected nodes in one action. **Watermark** creates an **Image Source** and an **Overlay** with opacity and softness already set. You can edit or replace either node independently. One Undo removes the pair immediately after insertion.

**Image Source** supplies the artwork. Choose a transparent PNG for a custom logo. **Overlay** combines one blue video input with one purple graphic. The graphic can come from Image Source, Text, Countdown or an image transform. Chain Overlays to add more graphics. The last Overlay draws on top.

- Use **Visible** to hide a layer without disconnecting it. **Reset** restores placement and appearance while keeping the source.
- Use **Softness** sparingly on small lettering. It blurs the whole graphic.
- Connect one image to several Overlays to share artwork with different positions and styles. **Edit source** opens the image and lists its consumers. Duplicate the source for an independent copy.
- A visible overlay with missing imported artwork blocks the affected output. Choose the image again or hide the layer before publishing.

## Canvas controls

| Wire | Carries | Example |
| --- | --- | --- |
| Blue | Video | Camera → Overlay → Video Out |
| Green | JSON document | JSON File → JSON Extract |
| Lime | Single value | JSON Extract → Text |
| Purple | Graphic with transparency | Text → Overlay |

Drag between matching ports in either direction, or select a source in the inspector. Each input accepts one source. Drag from the same output again to branch. The editor rejects loops and incompatible connections. One workflow supports one physical camera and up to 128 nodes.

**Follow the color of the dot.** Overlay can swap the heights of its connected inputs while you move nodes. Longer wires can bend around other cards when space allows. The layout does not change the connections. Crowded graphs may still have crossings.

| Action | Control |
| --- | --- |
| Place a tool | Drag from the toolbox. Click a tool to add near the selection and arrange the graph. |
| Insert on a wire | Drop a compatible tool on it or right-click the wire. |
| Pan, zoom or fit | Drag the background, pinch or hold Command while scrolling, or press **F** to fit. |
| Reorganize | **Arrange** lays out the graph from left to right. |
| Enlarge a preview | Double-click a node or select it and press **Space** on the canvas. |
| Disconnect or remove | Click a wire or node and press **Delete**. Removing a node disconnects downstream inputs. |
| Undo or redo | Use the arrows above the canvas. Switching workflows clears this history. |

## Speaker countdown

1. Drag **Countdown** onto the blue wire before **Video Out** to add a timer and its Overlay in the upper right. Click **Position in Overlay** to adjust its size and placement. Dropping Countdown on empty canvas creates only a timer. Leave it disconnected for private timing.
2. Select Countdown. Set **Duration**, **Yellow at** and **Red at** in whole minutes or `MM:SS`. Choose **Apply & Reset**. The default starts green at `05:00`, turns yellow at `01:00` remaining and holds red at `00:00`. Duration must exceed yellow, which must exceed red. The maximum duration is `99:59`.
3. Click **Pop out** and minimize the builder using its yellow window button. Use **Start**, **Pause**, **Resume**, **Reset** or **Restart**. The sliders button edits the same preset. **Dock** restores the builder and selects the timer.

Closing the floating window leaves the timer running. Closing the editor also closes the floating controls while the countdown continues. Minimize the editor to keep the controls visible. The virtual camera receives the graphic. Desktop sharing can also reveal visible controls.

Timers run independently. Connect one timer to several Overlays to synchronize them. Applying a preset resets that timer. Switching workflows or reopening the app restores saved presets in the ready state. Starting, pausing and resetting keep the publishing route intact.

## Mirror and flip

**Mirror** swaps left and right. **Flip Vertical** swaps top and bottom. Chain both for a 180° rotation. Use **Enabled** to compare the live result with the original.

- For a mirrored camera with readable labels, use **Camera → Mirror → Overlay → Video Out**. To reflect the complete composition, put Mirror after the last Overlay.
- Drop a transform onto a purple wire to change only the graphic and preserve transparency. A disconnected transform lets you choose **Video** or **Image** in the inspector.
- On a split path, drop onto a specific wire to affect only that branch. A transform before the split affects every downstream node.

## Data sources

Choose a source and connect its green output to **JSON Extract**. Each source can feed several extractors.

| Source | Setup | Refresh |
| --- | --- | --- |
| Static JSON | Paste a small JSON document into the editor. | When edited |
| JSON File | Click **Choose file…** and select a local UTF-8 JSON file. | On a timer or **Refresh now** |
| HTTP Request | Enter a public GET URL and click **Apply URL and fetch**. Prefer HTTPS. | On a timer or **Refresh now** |

**JSON Extract** accepts `$` for a scalar root, dotted paths such as `$.items[0].price` and JSON Pointer paths such as `/items/0/price`. **Choose field…** shows up to 80 choices. Select a string, number or boolean. Choose original precision or 0–8 decimal places for numbers.

**Text** replaces `{{value}}` with the selected value. Omit the placeholder for a fixed caption. A label is one line of up to 160 characters and may be truncated to fit. Connect its purple output to the image port of an Overlay.

- File and HTTP reads start when their workflow opens, even when disconnected or with the camera off. Set the interval from 1 to 86,400 seconds. The default is 30 seconds, measured after each read finishes.
- **Pause** stops reads from one source. Switching workflows or quitting LensLayer stops reads for the current workflow. A read or extraction failure hides the dynamic label and leaves other layers intact. Polling retries at the next interval.
- Use UTF-8 JSON up to 1 MiB. The JSON preview shows the first 4,000 bytes. Replace files atomically where possible. Choose the file again if access is lost.
- HTTP uses a 15-second resource timeout, declines redirects and uses no cookie store, saved credentials or response cache. For a feed requiring authentication, have a separate process write just the display values to a local JSON file.

## Branches and outputs

Choose **Two-output example…** in the workflow menu. Both branches share the first overlay. One adds a second copy of the logo in the opposite corner. A single Image Source supplies both overlays.

Use **Preview** to inspect a local branch. For a publishable branch, add **Video Out**, select it and click **Use this output** or choose it in the bottom menu. All Video Out nodes share one virtual camera. Only the selected path can publish.

## Publish to a calling app

1. Open the [full app](README.md#install-lenslayer-110) from `/Applications`. If you upgraded, update the camera extension too. Open **Setup → Install or update camera**. Follow the macOS prompt and approve LensLayer. On systems with [Login Items & Extensions](https://support.apple.com/guide/mac-help/mtusr003/mac), look under **System Settings → General → Login Items & Extensions → Camera Extensions**. The prompt can vary by macOS version.
2. Select **Camera**, choose a built-in or connected webcam and click **Start camera**. Allow camera access if asked. Stop the camera before switching devices.
3. Check the selected Video Out. Click **Publish video** and choose **LensLayer Virtual Camera** as the camera in Zoom. Set your microphone separately. A publishing indicator means LensLayer is writing frames. Verify the result with another participant.
4. **Stop publishing** keeps the local preview. **Stop camera** returns to the landscape. The sample scene cannot be published. **Setup → Remove camera** requests deactivation of the extension.

**Before a call**, finish wiring the selected path. Changing its connections or switching outputs stops publishing for review. Changing visibility, opacity or position, toggling a transform, refreshing data or controlling a timer can all happen live. Switching workflows stops capture.

| Symptom | What to check |
| --- | --- |
| The status says **Not publishing** | Your video stays local until you click **Publish video**. |
| Setup and Publish are disabled | LensLayer Preview only runs the local editor. Use the signed app to publish. |
| The camera is absent from Zoom | Check extension approval and reopen the calling app. Follow a macOS restart prompt if shown. |
| The selected camera shows black | Confirm live input, a connected Video Out and **Publishing**. Check for missing artwork or a recent route change. The extension sends black when frames expire. |
| A quote disappears | Inspect the source for an error, pause state or stale file access. Verify the field path and the Text template. |

## Menu bar controls

**Closing the editor keeps your session running.** Click the red close button or press **⌘W** in the editor. Any active camera, published video, countdowns and data feeds continue. In 1.0.0, minimize the editor instead.

Click the stacked layers icon in the macOS menu bar to check the camera status. The icon fills in while publishing.

| Action | Result |
| --- | --- |
| **Show LensLayer** | Bring back the editor with the same workflow and session. |
| **Stop Publishing** | Stop the virtual camera feed and keep the physical camera on for local use. |
| **Stop Camera** | End capture and publishing. Timers and data feeds continue. |
| **Quit LensLayer** | Save changes, stop capture, publishing and data feeds, and exit. |

The stop commands appear while their respective functions are active. Reopening the editor never starts capture or publishing. After quitting and relaunching, use **Start camera** and **Publish video** again.

## Privacy and local storage

Workflows autosave in the app container. They include local file bookmarks, URLs, static JSON and settings. Keep passwords and API keys out of URLs and samples. Data previews can appear in the editor during screen sharing. Only the graphics connected to the published video path appear in the virtual camera.

Imported artwork is copied locally. Deleting a node leaves its stored image in place. Deleting a workflow cannot be undone. Quit the app before [backing up the library](DEVELOPMENT.md#workflow-compatibility-and-recovery).

The app and extension share a file containing one replaceable video frame. A normal stop clears it. A crash can leave the last frame on disk, although the extension rejects frames at least half a second old. LensLayer does not record audio or capture your desktop.
