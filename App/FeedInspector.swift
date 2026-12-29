import SwiftUI

struct DataPreview: View {
    @ObservedObject var studio: Studio
    let node: Node
    var body: some View {
        let data = studio.feeds.status[node.id]
        ZStack {
            Color.black.opacity(0.34)
            if node.kind == .image || node.transformsImage {
                // A subtle checkerboard makes transparency visible without changing the video.
                Canvas { context, size in
                    let tile = 12
                    for row in 0...Int(size.height) / tile {
                        for col in 0...Int(size.width) / tile where (row + col).isMultiple(of: 2) {
                            let box = CGRect(x: col * tile, y: row * tile, width: tile, height: tile)
                            context.fill(Path(box), with: .color(.white.opacity(0.065)))
                        }
                    }
                }
            }
            if let image = studio.images.image(for: node) {
                Image(decorative: image, scale: 1).resizable().scaledToFit().padding(12)
            } else if node.kind == .image {
                Label("Missing image", systemImage: "photo.badge.exclamationmark").foregroundStyle(.orange)
            } else if node.transformsImage {
                Text(node.input == nil ? "Connect an image" : "Waiting for image").foregroundStyle(Color.quiet)
            } else if let message = data?.error {
                Text(message).foregroundStyle(.orange).padding(12)
            } else {
                ScrollView {
                    Text(data?.preview ?? "Refreshing…")
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

struct FeedInspector: View {
    @ObservedObject var studio: Studio
    let node: Node
    @State private var draft = ""
    @State private var validation = ""
    private func bind<T>(_ key: WritableKeyPath<FeedSettings, T>, _ property: String) -> Binding<T> {
        Binding(
            get: { node.options[keyPath: key] },
            set: { value in
                studio.change(node.id, group: property) { $0.options[keyPath: key] = value }
            })
    }
    var body: some View {
        switch node.kind {
        case .http, .file:
            SectionTitle(node.kind == .http ? "HTTP GET" : "Local JSON")
            if node.kind == .http {
                TextField("https://example.com/quote", text: $draft, axis: .vertical)
                    .lineLimit(1...5).textFieldStyle(.roundedBorder)
                    .onAppear { draft = node.options.endpoint }
                    .onChange(of: node.options.endpoint) { _, url in draft = url }
                Button("Apply URL and fetch") {
                    let url = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    do {
                        _ = try JSONReader.endpoint(url)
                        validation = ""
                        if url == node.options.endpoint && !node.options.paused {
                            studio.readNow(node.id)
                        } else {
                            studio.change(node.id) {
                                $0.options.endpoint = url
                                $0.options.paused = false
                            }
                        }
                    } catch { validation = error.localizedDescription }
                }
                if !validation.isEmpty { Text(validation).foregroundStyle(.orange) }
                Text(
                    "Use a public endpoint. URLs are saved in the workflow. Keep passwords and API keys out of the URL."
                ).font(.caption).foregroundStyle(Color.quiet)
            } else {
                HStack {
                    Text(node.options.filename.isEmpty ? "No file" : node.options.filename).lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose file…") { studio.chooseJSON(node.id) }
                }
            }
            let interval = bind(\.interval, "interval")
            HStack {
                Text("Every")
                TextField(
                    "Seconds",
                    value: Binding(
                        get: { interval.wrappedValue }, set: { interval.wrappedValue = min(86400, max(1, $0)) }),
                    format: .number.grouping(.never)
                )
                .multilineTextAlignment(.trailing).frame(width: 64)
                Stepper("Seconds", value: interval, in: 1...86400).labelsHidden()
                Text("seconds")
            }
            HStack {
                Button(node.options.paused ? "Resume" : "Pause") {
                    studio.change(node.id) { $0.options.paused.toggle() }
                }
                Button("Refresh now") { studio.readNow(node.id) }.disabled(node.options.paused)
            }
            if let time = studio.feeds.status[node.id]?.updated {
                Text("Last read \(time.formatted(date:.omitted,time:.standard))").font(.caption).foregroundStyle(
                    Color.quiet)
            }
            Text(
                "Connect the green port to JSON Extract. If reading fails, its label is hidden until the next successful refresh."
            )
            .font(.callout).foregroundStyle(Color.quiet)
        case .sample:
            SectionTitle("Edit sample JSON")
            TextEditor(text: bind(\.sample, "sample")).font(.system(.callout, design: .monospaced))
                .frame(height: 125).border(Color.tile)
            Text("This local sample is saved with your workflow.").font(.caption).foregroundStyle(Color.quiet)
        case .extract:
            SectionTitle("JSON field")
            let paths = node.input.flatMap { studio.feeds.status[$0]?.document?.fields } ?? []
            Menu("Choose field…") {
                ForEach(paths, id: \.self) { path in
                    Button(path) { studio.change(node.id) { $0.options.path = path } }
                }
            }.disabled(paths.isEmpty)
            TextField("$.items[0].price", text: bind(\.path, "path")).textFieldStyle(.roundedBorder)
            Text(
                "Use $ for a root value, dotted keys and [index] for arrays, or a JSON Pointer such as /items/0/price."
            )
            .font(.callout).foregroundStyle(Color.quiet)
            Picker("Decimals", selection: bind(\.decimals, "decimals")) {
                Text("Original").tag(Int?.none)
                ForEach(0...8, id: \.self) { Text(String($0)).tag(Optional($0)) }
            }
        case .text:
            SectionTitle("Text template")
            TextField("{{value}}", text: bind(\.template, "template")).textFieldStyle(.roundedBorder)
            Text("Use {{value}} for the incoming field, or type a fixed label.").font(.callout).foregroundStyle(
                Color.quiet)
            Picker("Color", selection: bind(\.color, "color")) {
                ForEach(["Mint", "White", "Gold", "Coral"], id: \.self) { Text($0).tag($0) }
            }
            Toggle("Dark background", isOn: bind(\.background, "background"))
            Text("Connect to the purple input of Overlay. Adjust position and size on that node.").foregroundStyle(
                Color.quiet)
        default: EmptyView()
        }
    }
}
