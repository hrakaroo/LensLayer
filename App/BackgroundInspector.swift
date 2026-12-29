import SwiftUI

struct BackgroundInspector: View {
    @ObservedObject var studio: Studio
    let node: Node

    private func binding<T>(_ key: WritableKeyPath<BackgroundSettings, T>, group: String? = nil) -> Binding<T>
    {
        Binding(
            get: { node.effect[keyPath: key] },
            set: { value in
                studio.change(node.id, group: group) { $0.effect[keyPath: key] = value }
            })
    }

    var body: some View {
        HStack {
            SectionTitle(node.kind.title)
            Spacer()
            Toggle("Enabled", isOn: binding(\.enabled)).toggleStyle(.switch).controlSize(.small)
        }
        if node.kind == .replaceBackground {
            replacement
        } else {
            slider("Blur strength", \.blur, 0...40, step: 1)
        }
        Divider()
        HStack {
            SectionTitle("Person outline")
            Spacer()
            Button("Reset") {
                studio.change(node.id) { $0.effect = BackgroundSettings() }
            }.buttonStyle(.plain).foregroundStyle(Color.jade).help(
                "Restore effect settings and keep the image")
        }
        slider("Edge tightness", \.edge, -12...12, step: 1)
        HStack {
            Text("Wider")
            Spacer()
            Text("Tighter")
        }.font(.caption).foregroundStyle(Color.quiet).padding(.top, -9)
        slider("Feather", \.feather, 0...12, step: 0.5)
        slider("Smoothing", \.smoothing, 0...1, step: 0.05)
            .help("Blend with the previous mask to reduce flicker. Lower this for faster movement.")
        Picker("Vision quality", selection: binding(\.quality)) {
            ForEach(BackgroundSettings.Quality.allCases, id: \.self) { level in
                Text(level.rawValue.capitalized).tag(level)
            }
        }.pickerStyle(.segmented).labelsHidden()
        Text("Fast follows movement closely. Higher quality can lag behind quick gestures.")
            .font(.caption).foregroundStyle(Color.quiet)
        if !studio.running {
            Label("Start the camera to see how the outline fits you.", systemImage: "video")
                .font(.callout).foregroundStyle(Color.quiet)
        }
        if studio.graph.path(to: node.id)?.contains(where: { studio.graph.node($0)?.kind == .overlay })
            == true
        {
            Label(
                "Move this effect before Overlay to keep graphics sharp.", systemImage: "arrow.triangle.swap"
            )
            .font(.callout).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var replacement: some View {
        if let source = studio.graph.node(node.imageInput) {
            Button("Edit \(source.title)") { studio.focus = source.id }
                .buttonStyle(.plain).foregroundStyle(Color.jade).lineLimit(1)
            Text("The purple input supplies the background. Switch the Image menu back to use a photo here.")
                .font(.caption).foregroundStyle(Color.quiet)
        } else {
            HStack {
                Button("Choose image…") { studio.chooseImage(for: node.id) }
                Spacer()
                if node.asset != nil {
                    Button("Use landscape") {
                        studio.change(node.id) {
                            $0.asset = nil
                            $0.imageName = nil
                        }
                    }.buttonStyle(.plain).foregroundStyle(Color.jade)
                }
            }
            Text(node.imageName ?? "Built-in landscape").lineLimit(1).truncationMode(.middle)
                .font(.callout).foregroundStyle(Color.quiet)
        }
        if studio.images.blocks(node) {
            Text("Background image unavailable. Choose another image.").foregroundStyle(.orange)
        }
    }

    private func slider(
        _ title: String, _ key: WritableKeyPath<BackgroundSettings, Double>,
        _ range: ClosedRange<Double>, step: Double
    ) -> some View {
        let value = node.effect[keyPath: key]
        let label =
            key == \.smoothing
            ? "\(Int((value * 100).rounded()))%"
            : String(format: step == 1 ? "%.0f px" : "%.1f px", value)
        return VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label).foregroundStyle(Color.quiet).monospacedDigit()
            }
            Slider(value: binding(key, group: title), in: range, step: step)
                .controlSize(.small).accessibilityLabel(title).accessibilityValue(label)
        }
    }
}
