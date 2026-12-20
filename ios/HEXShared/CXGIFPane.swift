import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct CXGIFPane: View {
    let fullAccess: Bool
    let close: () -> Void
    @Environment(\.accessibilityPlayAnimatedImages) private var autoplay
    @State private var model: CXGIFBrowserModel?

    init(selection: String, fullAccess: Bool, insert: @escaping (String) -> Void,
         close: @escaping () -> Void, fixture: Bool = false) {
        self.fullAccess = fullAccess
        self.close = close
        // Defer key and settings access until this tool is actually mounted.
        self.makeModel = {
            let prefs = fixture ? CXGIFPreferences(defaults: UserDefaults(suiteName: "cx.gif.fixture")!) : CXGIFPreferences()
            if fixture {
                prefs.clear(.favorites)
                prefs.clear(.recent)
            }
            return CXGIFBrowserModel(selection: selection, preferences: prefs, fixture: fixture, insert: insert)
        }
    }
    private let makeModel: () -> CXGIFBrowserModel

    var body: some View {
        Group {
            if !fullAccess {
                VStack(spacing: 12) {
                    Label("GIF search needs Full Access", systemImage: "keyboard")
                        .font(.headline)
                    Text("Enable Full Access for CXKeys in Settings → General → Keyboard → Keyboards.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Back to keyboard", action: close).buttonStyle(.bordered)
                }.padding()
            } else if let model {
                if model.editing {
                    @Bindable var editor = model
                    CXGIFSearchPad(text: $editor.draft, placeholder: model.provider.placeholder,
                                   suggestions: model.completions, submit: model.search, cancel: model.cancelSearch)
                        .task(id: model.draft) { await model.suggest() }
                } else {
                    CXGIFBrowser(model: model, close: close)
                }
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard fullAccess else { return }
            if model == nil { model = makeModel() }
            model?.start(autoplay: autoplay)
        }
        .onChange(of: autoplay) { _, allowed in model?.updateAutoplay(allowed) }
        .onDisappear { model?.stop() }
    }

    #if DEBUG
    static func fixture() -> Self {
        Self(selection: "", fullAccess: true, insert: { _ in }, close: {}, fixture: true)
    }
    #endif
}

struct CXGIFAttribution: View {
    let provider: CXGIFProvider
    private static let giphyMark = Bundle.main.url(forResource: "CXGiphyMark", withExtension: "png")
        .flatMap { UIImage(contentsOfFile: $0.path) }

    var body: some View {
        switch provider {
        case .giphy:
            if let mark = Self.giphyMark {
                Image(uiImage: mark).renderingMode(.original).resizable().scaledToFit()
                    .background(.black, in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityLabel("Powered by GIPHY")
            } else {
                Text("Powered by GIPHY").font(.system(size: 10, weight: .bold))
            }
        case .klipy:
            Text("Powered by KLIPY").font(.system(size: 10, weight: .bold))
        case .commons:
            Label("Commons", systemImage: "globe").font(.caption.bold())
        }
    }
}

enum CXGIFMedia {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    static func load(_ url: URL) async throws -> Data {
        #if DEBUG
        if url.scheme == "cxkeys-fixture" { return CXGIFSample.data(size: 120) }
        #endif
        let request = url.host == "upload.wikimedia.org" ? CXGIFSearch.request(url) : URLRequest(url: url)
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...CXGIFDecoder.maxBytes).contains(size) else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    @CXGIFWork
    static func contentType(_ data: Data, kind: CXGIFKind) throws -> String {
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(image) == .statusComplete, CGImageSourceGetCount(image) > 0,
              let type = CGImageSourceGetType(image) as String?,
              kind == .meme ? [UTType.png.identifier, UTType.webP.identifier].contains(type) :
                  type == UTType.gif.identifier else { throw URLError(.cannotDecodeContentData) }
        return type
    }

    @CXGIFWork
    static func still(_ data: Data) throws -> CGImage {
        try Task.checkCancellation()
        _ = try contentType(data, kind: .meme)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        return image
    }
}

struct CXGIFTile: View {
    let item: CXGIFItem
    let model: CXGIFBrowserModel
    @State private var visible = false
    @State private var preview: UIImage?
    @State private var failed = false
    @State private var retry = 0
    private var saved: Bool { model.favorites.contains(item.id) }
    private var favoriteAction: String { saved ? "Remove from Favorites" : "Add to Favorites" }

    var body: some View {
        Button {
            if failed { retry += 1 }
            else { model.copy(item) }
        } label: {
            ZStack {
                Color.secondary.opacity(0.12)
                if let preview {
                    GeometryReader { box in
                        Image(uiImage: preview).resizable()
                            .aspectRatio(contentMode: item.kind == .gif ? .fill : .fit)
                            .frame(width: box.size.width, height: box.size.height)
                    }
                } else if failed { Image(systemName: "arrow.clockwise") }
                else { ProgressView().controlSize(.small) }
                if saved {
                    Image(systemName: "heart.fill").font(.caption.bold()).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.55), in: Circle()).padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                if !item.credit.isEmpty && item.credit != item.provider.title {
                    Text(item.credit).font(.system(size: 10, weight: .medium)).lineLimit(1)
                        .foregroundStyle(.white).padding(.horizontal, 6).padding(.bottom, 4).padding(.top, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                if model.copying == item.id {
                    ProgressView().tint(.white).padding(8).background(.black.opacity(0.6), in: Circle())
                }
            }.clipShape(.rect(cornerRadius: 12, style: .continuous))
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(failed ? "Retry, \(item.title)" : "Copy GIF, \(item.title)")
        .accessibilityHint("Touch and hold for favorites and links")
        .accessibilityAction(named: Text(favoriteAction)) { model.favorite(item) }
        .disabled(preview == nil && !failed)
        .contextMenu {
            Button(favoriteAction, systemImage: saved ? "heart.slash" : "heart") { model.favorite(item) }
            Button("Insert link", systemImage: "link") { model.insertLink(item.original) }
            Button(item.provider == .commons ? "Source and license" : "Insert source link", systemImage: "globe") {
                model.insertLink(item.source)
            }
        }
        .onGeometryChange(for: Bool.self) { card in
            guard let viewport = card.bounds(of: .scrollView(axis: .horizontal)) else { return false }
            return viewport.intersects(CGRect(origin: .zero, size: card.size))
        } action: { visible = $0 }
        .task(id: Playback(visible: visible, playing: model.playing, retry: retry)) {
            guard visible else { preview = nil; return }
            if preview != nil && (!model.playing || item.kind == .meme) { return }
            failed = false
            do {
                let bytes = try await CXGIFMedia.load(item.preview)
                if item.kind == .meme {
                    let image = try await CXGIFMedia.still(bytes)
                    try Task.checkCancellation()
                    preview = UIImage(cgImage: image)
                    return
                }
                let animate = model.playing
                let decoder = try await CXGIFDecoder(data: bytes, playing: animate)
                let clock = ContinuousClock()
                repeat {
                    let start = clock.now
                    let frame = try await decoder.next()
                    try Task.checkCancellation()
                    preview = UIImage(cgImage: frame.image)
                    if !animate { break }
                    try await clock.sleep(until: start + .seconds(frame.delay))
                } while !Task.isCancelled
            } catch {
                if !Task.isCancelled && preview == nil { failed = true }
            }
        }
    }

    private struct Playback: Equatable {
        let visible: Bool
        let playing: Bool
        let retry: Int
    }
}
