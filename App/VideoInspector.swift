import SwiftUI

struct AdjustmentInspector: View {
    @ObservedObject var studio: Studio
    let node: Node
    private var crop: Bool { node.kind == .cropZoom }

    private func binding<T>(_ path: WritableKeyPath<Node, T>, group: String? = nil) -> Binding<T> {
        Binding(
            get: { node[keyPath: path] },
            set: { value in studio.change(node.id, group: group) { $0[keyPath: path] = value } })
    }

    var body: some View {
        HStack {
            SectionTitle(node.kind.title)
            Spacer()
            Toggle("Enabled", isOn: binding(crop ? \.framing.enabled : \.correction.enabled))
                .toggleStyle(.switch).controlSize(.small)
        }
        if crop {
            slider("Zoom", \.framing.zoom, 1...4, step: 0.01)
            Group {
                slider("Horizontal", \.framing.x, 0...1)
                slider("Vertical", \.framing.y, 0...1)
            }.disabled(node.framing.zoom == 1)
            Text("Zoom in, then drag the preview to frame your shot. Double-click the node for a larger view.")
                .font(.callout).foregroundStyle(Color.quiet)
        } else {
            slider("Brightness", \.correction.brightness, -0.5...0.5)
            slider("Contrast", \.correction.contrast, 0...2)
            slider("Saturation", \.correction.saturation, 0...2)
            slider("Warmth", \.correction.warmth, -1...1)
            HStack {
                Text("Cooler")
                Spacer()
                Text("Warmer")
            }.font(.caption).foregroundStyle(Color.quiet).padding(.top, -9)
        }
        HStack {
            if crop {
                Button("Center") {
                    studio.change(node.id) { $0.framing.x = 0.5; $0.framing.y = 0.5 }
                }
            }
            Spacer()
            Button("Reset") {
                studio.change(node.id) {
                    if crop { $0.crop = nil } else { $0.color = nil }
                }
            }.buttonStyle(.plain).foregroundStyle(Color.jade)
        }
        Divider()
        Text("Place before Overlay to leave logos and text unchanged.").foregroundStyle(Color.quiet)
    }

    private func slider(
        _ label: String, _ key: WritableKeyPath<Node, Double>, _ range: ClosedRange<Double>, step: Double = 0.01
    ) -> some View {
        let value = node[keyPath: key]
        let display = key == \.framing.zoom
            ? String(format: "%.2f×", value) : "\(Int((value * 100).rounded()))%"
        return VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(display).foregroundStyle(Color.quiet).monospacedDigit()
            }
            Slider(value: binding(key, group: label), in: range, step: step)
                .controlSize(.small).accessibilityLabel(label).accessibilityValue(display)
        }
    }
}

struct FileInspector: View {
    @ObservedObject var studio: Studio
    let node: Node
    private var movie: Bool { node.kind == .record }
    private var recording: Bool { studio.recordingID == node.id }
    private var busy: Bool { studio.finishingID == node.id || studio.snapshotID == node.id }

    var body: some View {
        HStack {
            SectionTitle(movie ? "MP4 · H.264" : "PNG image")
            Spacer()
            Text("1280 × 720").font(.caption).foregroundStyle(Color.quiet)
        }
        if movie {
            Text("Video only · Up to 30 fps").foregroundStyle(Color.quiet)
        }
        HStack {
            Label(node.folder?.name ?? "Save to", systemImage: "folder")
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(node.folder == nil ? "Choose folder…" : "Change…") { studio.chooseFolder(for: node.id) }
                .disabled(recording || busy)
        }
        if recording {
            HStack {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(studio.startedRecording, style: .timer).monospacedDigit()
                Spacer()
                Button("Stop recording") { studio.stopRecording() }.buttonStyle(.borderedProminent).tint(.red)
            }
        } else if busy {
            HStack {
                ProgressView().controlSize(.small)
                Text(movie ? "Finishing recording…" : "Saving snapshot…")
            }
        } else {
            Button {
                studio.captureFile(node.id)
            } label: {
                Label(movie ? "Start recording" : "Take snapshot", systemImage: movie ? "record.circle" : "camera")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(!studio.canCapture(node))
        }
        if let url = studio.savedFiles[node.id], !recording && !busy {
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                Label("Show last file in Finder", systemImage: "magnifyingglass")
            }.buttonStyle(.plain).foregroundStyle(Color.jade).help(url.lastPathComponent)
        }
        Divider()
        if !studio.ready(node.id) {
            Text("Connect a complete video branch and check any missing images.")
        } else if movie && !studio.running {
            Text("Start the camera to record. Publishing is optional.")
        } else if movie && !recording && (studio.recordingID != nil || studio.finishingID != nil) {
            Text("Finish the other recording first.")
        } else if !movie && !studio.running {
            Text("Camera off. A snapshot saves the sample scene.")
        } else {
            Text(movie
                ? "Recording continues when the editor closes. Use the menu bar to stop. Rewiring this branch ends the recording."
                : "Save this branch at full resolution, including its effects and overlays.")
                .foregroundStyle(Color.quiet)
        }
    }
}
