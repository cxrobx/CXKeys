import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct CXGIFPane: View {
    let selection: String
    let fullAccess: Bool
    let insert: (String) -> Void
    @State private var query = ""
    @State private var matches = [CXGIFSearch.Result]()
    @State private var message = "Select a short phrase in your app or choose a topic above."
    @State private var copied = false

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
                Text(copied ? "GIF copied. Paste it in your app." : "Tap a topic to search Wikimedia Commons")
                    .font(.footnote).foregroundStyle(.secondary)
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
                        LazyHStack {
                            ForEach(matches) { match in
                                CXGIFCard(match: match, insert: insert) { copied = true }
                            }
                        }.padding(.horizontal, 12)
                    }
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
    let insert: (String) -> Void
    let copied: () -> Void
    @State private var preview: UIImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                guard let data = Self.cache.object(forKey: match.url as NSURL) else {
                    failed = true
                    return
                }
                UIPasteboard.general.setData(data as Data, forPasteboardType: UTType.gif.identifier)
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
            .disabled(preview == nil || failed)
            Menu("Share link") {
                Button("Insert GIF link") { insert(match.url.absoluteString) }
                Button("Insert source and license link") { insert(match.source.absoluteString) }
            }.frame(height: 44)
        }
        .frame(width: 124)
        .task(id: match.id) {
            do {
                let session = URLSession(configuration: .ephemeral)
                defer { session.invalidateAndCancel() }
                let (data, _) = try await session.data(for: CXGIFSearch.request(match.url))
                try Task.checkCancellation()
                guard data.count <= 3_000_000, data.starts(with: "GIF8".utf8),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) > 1,
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 240
                      ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
                Self.cache.setObject(data as NSData, forKey: match.url as NSURL, cost: data.count)
                preview = UIImage(cgImage: thumbnail)
                failed = false
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private static let cache: NSCache<NSURL, NSData> = {
        let cache = NSCache<NSURL, NSData>()
        cache.totalCostLimit = 9_000_000
        return cache
    }()
}
