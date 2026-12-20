import SwiftUI

/// The GIF picker that fills the keyboard extension (about 285 pt high, sometimes 205; 320 to 951 pt wide).
///
/// Layouts:
/// - wide (>= 720 pt): one control row (keys, search, sections, kinds, attribution, pause) plus a topic strip.
/// - narrow: keys, search, attribution and pause on top; sections, kind menu and topics below.
/// - compact (< 240 pt high): one control row; topics fold away so two result rows still fit.
///
/// Results are a two-row `LazyHGrid` with fixed cells sized from the space that is left,
/// so tiles never overlap at any size. Each kind has its own accent, and switching kind moves the
/// whole surface to that accent.
struct CXGIFBrowser: View {
    @Bindable var model: CXGIFBrowserModel
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Namespace private var glow

    private var palette: CXGIFPalette { CXGIFPalette(kind: model.kind, scheme: scheme) }
    private var motion: Animation { reduceMotion ? .easeInOut(duration: 0.18) : .spring(duration: 0.34, bounce: 0.18) }
    private var feedKey: String {
        "\(model.provider.rawValue)|\(model.section.rawValue)|\(model.kind.rawValue)|\(model.query)"
    }
    private var searching: Bool { model.section == .explore && !model.query.isEmpty }

    var body: some View {
        GeometryReader { geo in
            let layout = CXGIFLayout(size: geo.size)
            VStack(spacing: layout.gap) {
                header(layout)
                results(layout)
            }
            .padding(.horizontal, 8)
            .padding(.top, layout.compact ? 5 : 7)
            .padding(.bottom, layout.compact ? 5 : 6)
        }
        .background(alignment: .topLeading) { ambient }
        .tint(palette.lead)
        .animation(motion, value: feedKey)
        .animation(motion, value: model.items.isEmpty)
        .animation(motion, value: model.loading)
        .animation(motion, value: model.toast)
        .animation(motion, value: model.error)
        .animation(motion, value: model.playing)
        .sensoryFeedback(.selection, trigger: model.kind)
        .sensoryFeedback(.selection, trigger: model.section)
        .onChange(of: model.toast) { _, toast in
            if let toast { AccessibilityNotification.Announcement(toast).post() }
        }
    }

    /// A soft wash of the kind's accent in the corner, so the picker feels lit by what you're browsing.
    private var ambient: some View {
        RadialGradient(colors: [palette.lead.opacity(scheme == .dark ? 0.16 : 0.10), .clear],
                       center: .topLeading, startRadius: 0, endRadius: 320)
            .overlay(alignment: .topTrailing) {
                RadialGradient(colors: [palette.trail.opacity(scheme == .dark ? 0.10 : 0.06), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 260)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ layout: CXGIFLayout) -> some View {
        switch (layout.wide, layout.compact) {
        case (true, false):
            VStack(spacing: layout.gap) {
                HStack(spacing: 6) {
                    backKey
                    searchField.frame(maxWidth: 360)
                    sectionControl
                    if model.availableKinds.count > 1 { kindPills }
                    Spacer(minLength: 2)
                    attribution
                    pauseKey
                }
                strip
            }
        case (false, false):
            VStack(spacing: layout.gap) {
                HStack(spacing: 6) {
                    backKey
                    searchField
                    attribution
                    pauseKey
                }
                HStack(spacing: 6) {
                    sectionControl
                    if model.availableKinds.count > 1 { kindMenu }
                    strip
                }
            }
        case (true, true):
            HStack(spacing: 6) {
                backKey
                searchField.frame(maxWidth: 320)
                sectionControl
                if model.availableKinds.count > 1 { kindPills }
                Spacer(minLength: 2)
                attribution
                pauseKey
            }
        case (false, true):
            HStack(spacing: 6) {
                backKey
                searchField
                filterMenu
                attribution
                pauseKey
            }
        }
    }

    private var backKey: some View {
        Button(action: close) {
            Text("ABC")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(.primary)
                .frame(width: 46, height: CXGIFMetrics.key)
                .cxGIFCap(palette, radius: 9)
        }
        .buttonStyle(CXGIFPressStyle())
        .accessibilityLabel("Back to keyboard")
    }

    private var pauseKey: some View {
        Button { model.togglePlayback() } label: {
            Image(systemName: model.playing ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(model.playing ? AnyShapeStyle(.primary) : AnyShapeStyle(palette.lead))
                .frame(width: CXGIFMetrics.key, height: CXGIFMetrics.key)
                .cxGIFCap(palette, radius: 9)
        }
        .buttonStyle(CXGIFPressStyle())
        .accessibilityLabel(model.playing ? "Pause GIFs" : "Play GIFs")
    }

    private var attribution: some View {
        CXGIFAttribution(provider: model.provider)
            .frame(width: 96, height: 20)
    }

    private var searchField: some View {
        HStack(spacing: 0) {
            Button { model.beginSearch() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(searching ? AnyShapeStyle(palette.lead) : AnyShapeStyle(.secondary))
                    Text(model.query.isEmpty ? model.provider.placeholder : model.query)
                        .font(.system(size: 14, weight: model.query.isEmpty ? .medium : .semibold, design: .rounded))
                        .foregroundStyle(model.query.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(model.query.isEmpty ? 0.75 : 1)
                        .truncationMode(.head)
                        .contentTransition(.opacity)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 11)
                .padding(.trailing, model.query.isEmpty ? 11 : 2)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(CXGIFPressStyle(scale: 0.98))
            .accessibilityLabel("Search GIFs")
            .accessibilityValue(model.query)

            if !model.query.isEmpty {
                Button { model.search("") } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: CXGIFMetrics.key)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CXGIFPressStyle())
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("search.clear")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(minWidth: 96, maxWidth: .infinity)
        .frame(height: CXGIFMetrics.key)
        .background {
            Capsule().fill(palette.well)
        }
        .overlay {
            Capsule()
                .strokeBorder(palette.gradient, lineWidth: 1.5)
                .opacity(searching ? 1 : 0)
                .shadow(color: palette.lead.opacity(searching ? 0.35 : 0), radius: 6)
        }
        .overlay {
            Capsule().strokeBorder(palette.hairline, lineWidth: 0.75).opacity(searching ? 0 : 1)
        }
    }

    private var sectionControl: some View {
        HStack(spacing: 2) {
            ForEach(CXGIFSegment.allCases) { segment in
                let active = isActive(segment)
                Button { pick(segment) } label: {
                    Image(systemName: segment.icon)
                        .font(.system(size: 13, weight: .bold))
                        .symbolVariant(active ? .fill : .none)
                        .foregroundStyle(active ? AnyShapeStyle(palette.ink) : AnyShapeStyle(.secondary))
                        .frame(width: 34, height: CXGIFMetrics.segment)
                        .background {
                            if active {
                                Capsule()
                                    .fill(palette.gradient)
                                    .shadow(color: palette.lead.opacity(0.45), radius: 6, y: 2)
                                    .matchedGeometryEffect(id: "segment", in: glow)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(CXGIFPressStyle())
                .accessibilityLabel(segment.label)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(palette.well))
        .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
    }

    private var kindPills: some View {
        HStack(spacing: 2) {
            ForEach(model.availableKinds, id: \.self) { kind in
                let active = kind == model.kind
                let tone = CXGIFPalette(kind: kind, scheme: scheme)
                Button { model.selectKind(kind) } label: {
                    Text(kind.title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(active ? AnyShapeStyle(tone.ink) : AnyShapeStyle(.secondary))
                        .padding(.horizontal, 12)
                        .frame(height: CXGIFMetrics.segment)
                        .background {
                            if active {
                                Capsule()
                                    .fill(tone.gradient)
                                    .shadow(color: tone.lead.opacity(0.45), radius: 6, y: 2)
                                    .matchedGeometryEffect(id: "kind", in: glow)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(CXGIFPressStyle())
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(palette.well))
        .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
    }

    private var kindBinding: Binding<CXGIFKind> {
        Binding(get: { model.kind }, set: { model.selectKind($0) })
    }

    private var kindMenu: some View {
        Menu {
            Picker("Type", selection: kindBinding) {
                ForEach(model.availableKinds, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(palette.gradient).frame(width: 7, height: 7)
                Text(model.kind.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.opacity)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(height: CXGIFMetrics.segment + 4)
            .background(Capsule().fill(palette.well))
            .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
        }
        .accessibilityLabel("Type")
        .accessibilityValue(model.kind.title)
    }

    /// Used only at the smallest size: sections and kinds share one menu.
    private var filterMenu: some View {
        Menu {
            Section {
                ForEach(CXGIFSegment.allCases) { segment in
                    Button { pick(segment) } label: {
                        Label(segment.label, systemImage: isActive(segment) ? "checkmark" : segment.icon)
                    }
                    .accessibilityLabel(segment.label)
                }
            }
            if model.availableKinds.count > 1 {
                Section {
                    Picker("Type", selection: kindBinding) {
                        ForEach(model.availableKinds, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
        } label: {
            Image(systemName: currentSegment?.icon ?? "magnifyingglass")
                .symbolVariant(.fill)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.ink)
                .frame(width: CXGIFMetrics.key, height: CXGIFMetrics.key)
                .background(Capsule().fill(palette.gradient))
                .shadow(color: palette.lead.opacity(0.4), radius: 5, y: 2)
        }
        .accessibilityLabel("Browse")
        .accessibilityValue(currentSegment?.label ?? "Search")
    }

    /// Topic chips while exploring; a quiet caption in Favorites and Recent.
    @ViewBuilder
    private var strip: some View {
        if model.section == .explore && !model.topics.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.topics, id: \.self) { topic in
                        chip(topic)
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(height: CXGIFMetrics.strip)
            .mask(CXGIFEdgeFade(inset: 10))
            .transition(.opacity)
        } else {
            HStack(spacing: 6) {
                Image(systemName: currentSegment?.icon ?? "magnifyingglass")
                    .symbolVariant(.fill)
                    .foregroundStyle(palette.gradient)
                Text(caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: CXGIFMetrics.strip, maxHeight: CXGIFMetrics.strip)
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }

    private func chip(_ topic: String) -> some View {
        let selected = model.section == .explore && model.query.caseInsensitiveCompare(topic) == .orderedSame
        return Button {
            model.search(selected ? "" : topic)
        } label: {
            HStack(spacing: 4) {
                Text(topic)
                    .lineLimit(1)
                    .fixedSize()
                if selected {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .heavy))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(selected ? AnyShapeStyle(palette.ink) : AnyShapeStyle(.primary))
            .padding(.horizontal, 11)
            .frame(height: CXGIFMetrics.strip - 2)
            .background {
                if selected {
                    Capsule()
                        .fill(palette.gradient)
                        .shadow(color: palette.lead.opacity(0.4), radius: 5, y: 2)
                        .matchedGeometryEffect(id: "chip", in: glow)
                } else {
                    Capsule().fill(palette.well)
                        .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.75))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(CXGIFPressStyle())
        .accessibilityLabel(topic)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "Shows trending again" : "Searches this topic")
    }

    private var caption: String {
        switch model.section {
        case .favorites: model.items.isEmpty ? "Favorites" : "Favorites · \(model.items.count)"
        case .recent: "Recently copied"
        case .explore: model.query.isEmpty ? (model.provider == .commons ? "Featured" : "Trending now") : "Results for “\(model.query)”"
        }
    }

    // MARK: Sections

    private var currentSegment: CXGIFSegment? {
        CXGIFSegment.allCases.first(where: isActive)
    }

    private func isActive(_ segment: CXGIFSegment) -> Bool {
        switch segment {
        case .trending: model.section == .explore && model.query.isEmpty
        case .favorites: model.section == .favorites
        case .recent: model.section == .recent
        }
    }

    private func pick(_ segment: CXGIFSegment) {
        switch segment {
        case .trending:
            if model.section != .explore { model.selectSection(.explore) }
            if !model.query.isEmpty { model.search("") }
        case .favorites:
            model.selectSection(.favorites)
        case .recent:
            model.selectSection(.recent)
        }
    }

    // MARK: Results

    private func results(_ layout: CXGIFLayout) -> some View {
        GeometryReader { geo in
            let cellHeight = max(36, floor((geo.size.height - CXGIFMetrics.spacing) / 2))
            let cellWidth = floor(cellHeight * model.kind.cellAspect)
            ZStack {
                if !model.items.isEmpty {
                    grid(cellWidth: cellWidth, cellHeight: cellHeight)
                        .id(feedKey)
                        .transition(feedTransition)
                } else if model.loading {
                    CXGIFSkeleton(cellWidth: cellWidth, cellHeight: cellHeight, palette: palette)
                        .transition(.opacity)
                } else if let error = model.error {
                    CXGIFErrorCard(message: error, palette: palette, compact: layout.compact) { model.retry() }
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    CXGIFEmptyCard(model: model, palette: palette, compact: layout.compact)
                        .id(feedKey)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .bottom) { banner }
        }
    }

    private var feedTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(x: 24)),
            removal: .opacity.combined(with: .offset(x: -12))
        )
    }

    private func grid(cellWidth: CGFloat, cellHeight: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(
                rows: [
                    GridItem(.fixed(cellHeight), spacing: CXGIFMetrics.spacing),
                    GridItem(.fixed(cellHeight), spacing: CXGIFMetrics.spacing),
                ],
                spacing: CXGIFMetrics.spacing
            ) {
                ForEach(model.items) { item in
                    CXGIFTile(item: item, model: model)
                        .frame(width: cellWidth, height: cellHeight)
                }
                if model.hasMore {
                    CXGIFMoreTile(loading: model.loading, palette: palette) {
                        if !model.loading { model.more() }
                    }
                    .frame(width: cellWidth, height: cellHeight)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .accessibilityIdentifier("cx.gif.results")
        .mask(CXGIFEdgeFade(inset: 8))
    }

    /// An error with results still on screen, otherwise the toast.
    @ViewBuilder
    private var banner: some View {
        if let error = model.error, !model.items.isEmpty {
            CXGIFBanner(text: error, icon: "exclamationmark.triangle.fill", tint: CXGIFPalette.danger,
                        action: ("Retry", { model.retry() }))
                .padding(.bottom, 6)
                .transition(bannerTransition)
        } else if let toast = model.toast {
            CXGIFBanner(text: toast, icon: "checkmark.circle.fill", tint: palette.lead, action: nil)
                .padding(.bottom, 6)
                .id(toast)
                .transition(bannerTransition)
        }
    }

    private var bannerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.9, anchor: .bottom))
    }
}

// MARK: - Layout

struct CXGIFLayout {
    let compact: Bool
    let wide: Bool
    let gap: CGFloat

    init(size: CGSize) {
        compact = size.height < 240 && size.width >= 414
        wide = size.width >= 720
        gap = compact ? 5 : 6
    }
}

enum CXGIFMetrics {
    static let key: CGFloat = 34
    static let segment: CGFloat = 28
    static let strip: CGFloat = 30
    static let spacing: CGFloat = 6
}

enum CXGIFSegment: String, CaseIterable, Identifiable {
    case trending, favorites, recent
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .trending: "flame"
        case .favorites: "heart"
        case .recent: "clock"
        }
    }

    /// Exact English labels: VoiceOver and the UI tests depend on these.
    var label: String {
        switch self {
        case .trending: "Trending"
        case .favorites: "Favorites"
        case .recent: "Recent"
        }
    }
}

extension CXGIFKind {
    /// Width over height for a result cell.
    var cellAspect: CGFloat {
        switch self {
        case .gif: 1.34
        case .sticker: 1.0
        case .meme: 1.16
        }
    }
}
