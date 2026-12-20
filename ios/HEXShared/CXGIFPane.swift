import SwiftUI
import UniformTypeIdentifiers

struct CXGIFPane: View {
    let selection: String
    let fullAccess: Bool
    let insert: (String) -> Void
    @State private var query = ""
    @State private var matches = [CXGIFSearch.Result]()
    @State private var message = "Select a short phrase in your app or choose a topic above."
    @State private var copied = false
    @Environment(\.accessibilityPlayAnimatedImages) private var autoplay
    @State private var playOverride: Bool?
    private var playing: Bool { playOverride ?? autoplay }

    private var topics: [String] {
        let selected = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = ["Cat", "Dance", "Laugh", "Applause", "Dog", "Fireworks", "Heart", "Space"]
        return selected.isEmpty || selected.count > 60 || terms.contains(selected) ? terms : [selected] + terms
    }

    var body: some View {
        if !fullAccess {
            Text("Allow Full Access for CXKeys to search Wikimedia Commons and copy GIFs.").padding()
        } else {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text(copied ? "GIF copied. Paste it in your app." :
                         (matches.isEmpty ? "Tap a topic to search Wikimedia Commons" : "Tap a GIF to copy it"))
                        .font(.footnote).foregroundStyle(.secondary)
                    if !matches.isEmpty {
                        Button {
                            playOverride = !playing
                        } label: {
                            Image(systemName: playing ? "pause.circle" : "play.circle")
                                .frame(width: 44, height: 28)
                        }
                        .accessibilityLabel(playing ? "Pause GIFs" : "Play GIFs")
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(topics, id: \.self) { topic in
                            Button(topic) { query = topic }.lineLimit(1).buttonStyle(.bordered)
                        }
                    }.padding(.horizontal, 12)
                }.fixedSize(horizontal: false, vertical: true)
                if matches.isEmpty {
                    if message.isEmpty { ProgressView() }
                    else { Text(message).foregroundStyle(.secondary).padding(8) }
                } else {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(matches) { match in
                                CXGIFCard(match: match, playing: playing, insert: insert) { copied = true }
                            }
                        }.padding(.horizontal, 12)
                    }
                    .accessibilityIdentifier("cx.gif.results")
                }
            }
            .padding(.top, 4)
            .task(id: query) {
                guard !query.isEmpty else { return }
                matches = []
                message = ""
                copied = false
                do {
                    let found = try await CXGIFSearch.search(query)
                    try Task.checkCancellation()
                    matches = found
                    message = "No small animated GIFs found. Try another topic."
                } catch {
                    if !Task.isCancelled {
                        query = ""
                        message = "Search unavailable. Tap a topic to retry."
                    }
                }
            }
        }
    }
}

private struct CXGIFCard: View {
    let match: CXGIFSearch.Result
    let playing: Bool
    let insert: (String) -> Void
    let copied: () -> Void
    @State private var visible = false
    @State private var original: Data?
    @State private var preview: UIImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                guard let original else { return }
                UIPasteboard.general.setData(original, forPasteboardType: UTType.gif.identifier)
                copied()
            } label: {
                if let preview, !failed {
                    Image(uiImage: preview).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                } else if failed { Text("Unavailable") }
                else { ProgressView() }
            }
            .frame(maxHeight: .infinity)
            .accessibilityLabel("Copy GIF, \(match.title)")
            .disabled(original == nil || preview == nil || failed)
            Menu("Share link") {
                Button("Insert GIF link") { insert(match.url.absoluteString) }
                Button("Insert source and license link") { insert(match.source.absoluteString) }
            }.frame(height: 44)
        }
        .frame(width: 124)
        .onGeometryChange(for: Bool.self) { card in
            guard let viewport = card.bounds(of: .scrollView(axis: .horizontal)) else { return false }
            return viewport.intersects(CGRect(origin: .zero, size: card.size))
        } action: { visible = $0 }
        // Keep loading and playback in one task so that scrolling or toggling
        // playback during a download cannot leave a visible card waiting.
        .task(id: playback) {
            guard visible else {
                original = nil
                preview = nil
                return
            }
            if !playing && preview != nil { return }
            failed = false
            do {
                let bytes: Data
                if let original {
                    bytes = original
                } else {
                    bytes = try await Self.load(match.url)
                    try Task.checkCancellation()
                    original = bytes
                }
                let decoder = try await CXGIFDecoder(data: bytes, playing: playing)
                let clock = ContinuousClock()
                repeat {
                    let start = clock.now
                    let frame = try await decoder.next()
                    try Task.checkCancellation()
                    preview = UIImage(cgImage: frame.image)
                    if !playing { break }
                    try await clock.sleep(until: start + .seconds(frame.delay))
                } while !Task.isCancelled
            } catch {
                // A damaged later frame should not prevent copying a valid original.
                if !Task.isCancelled && preview == nil { failed = true }
            }
        }
    }

    private enum Playback { case offscreen, still, animated }

    private var playback: Playback {
        guard visible else { return .offscreen }
        return playing ? .animated : .still
    }

    private static func load(_ url: URL) async throws -> Data {
        #if DEBUG
        if url.scheme == "cxkeys-fixture" { return CXGIFSample.data() }
        #endif
        if let bytes = cache.object(forKey: url as NSURL) { return bytes as Data }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.data(for: CXGIFSearch.request(url))
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              bytes.count <= CXGIFDecoder.maxBytes, bytes.starts(with: "GIF8".utf8)
        else { throw URLError(.cannotDecodeContentData) }
        cache.setObject(bytes as NSData, forKey: url as NSURL, cost: bytes.count)
        return bytes
    }

    private static let cache: NSCache<NSURL, NSData> = {
        let cache = NSCache<NSURL, NSData>()
        cache.totalCostLimit = 9_000_000
        return cache
    }()
}

#if DEBUG
extension CXGIFPane {
    /// A local strip for simulator UI tests. Each tile has two distinct frames.
    static func fixture() -> Self {
        let results = (0..<10).map { index in
            let url = URL(string: "cxkeys-fixture://gif/\(index)")!
            return CXGIFSearch.Result(url: url, source: url, title: "Sample \(index)")
        }
        var pane = Self(selection: "", fullAccess: true, insert: { _ in })
        pane._matches = State(initialValue: results)
        return pane
    }
}
#endif
