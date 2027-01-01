import ChannelScan
import SwiftUI
import TSCore

/// 番組表 window: one column per channel-list entry of a tuning space, one broadcast day
/// (04:00–翌04:00 JST) at a time.
struct ProgramGuideView: View {
    /// Called after a channel was picked to watch: iOS closes the guide, which covers the picture there.
    var onWatch: () -> Void = {}
    @Environment(AppModel.self) private var model
    @AppStorage("guideSpace") private var spaceName = ""
    @State private var dayOffset = 0
    @State private var selected: String?
    @State private var scrollTarget: Int?
    /// The search field, and what is searched for (a moment after typing stops).
    @State private var query = ""
    @State private var appliedQuery = ""
    /// Genre filter (content_nibble_level_1), -1 for all: dims other programmes in the grid and
    /// narrows the search results.
    @State private var genre = -1

    static let columnWidth: CGFloat = 156
    static let timeColumnWidth: CGFloat = 30
    static let headerHeight: CGFloat = 40
    static let pointsPerMinute: CGFloat = 3

    #if os(macOS)
    private static let spacePlacement = ToolbarItemPlacement.navigation
    private static let dayPlacement = ToolbarItemPlacement.automatic
    private static let genrePlacement = ToolbarItemPlacement.automatic
    #else
    // iOS: the tuning space switch in the navigation bar, the day controls in the bottom bar.
    private static let spacePlacement = ToolbarItemPlacement.principal
    private static let dayPlacement = ToolbarItemPlacement.bottomBar
    private static let genrePlacement = ToolbarItemPlacement.primaryAction
    #endif

    private var genreFilter: UInt8? { genre >= 0 ? UInt8(genre) : nil }
    private var search: EPGSearch { EPGSearch(query: appliedQuery, genre: genreFilter) }
    /// Showing search results instead of the grid.
    private var isSearching: Bool { !search.terms.isEmpty }

    static let jst = TimeZone(identifier: "Asia/Tokyo")!
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = jst
        return c
    }()

    /// Start (04:00 JST) of the broadcast day containing `date`.
    static func broadcastDay(_ date: Date) -> Date { AribTime.broadcastDayStart(for: date) }

    private var now: Date { Self.clock(model) }

    /// The broadcast clock, or without one (not connected, no TOT yet) this Mac's clock, both to
    /// the minute: work keyed on it (the search) must not see a new value on every redraw.
    static func clock(_ model: AppModel) -> Date {
        model.programClock ?? Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
    }
    private var dayStart: Date { Self.calendar.date(byAdding: .day, value: dayOffset, to: Self.broadcastDay(now))! }
    private var dayEnd: Date { dayStart.addingTimeInterval(24 * 3600) }

    private static func spaces(_ entries: [AppModel.ScannedEntry]) -> [String] {
        entries.map(\.channel.spaceName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    private func currentSpace(_ spaces: [String]) -> String? { spaces.contains(spaceName) ? spaceName : spaces.first }

    /// Days that have data, from today. The last event's end is exclusive: a programme ending at
    /// 04:00 does not open another (empty) broadcast day.
    private var dayCount: Int {
        guard let last = model.epgLastEnd else { return 1 }
        let days = Self.calendar.dateComponents([.day], from: Self.broadcastDay(now),
                                                to: Self.broadcastDay(last.addingTimeInterval(-1))).day ?? 0
        return max(1, min(days + 1, 9))
    }

    var body: some View {
        // Computed once per update (each is a pass over the channel list / the whole guide).
        let entries = model.visibleEntries
        let spaces = Self.spaces(entries)
        let currentSpace = currentSpace(spaces)
        let dayCount = dayCount
        VStack(spacing: 0) {
            if entries.isEmpty {
                ContentUnavailableView("チャンネルがありません", systemImage: "list.bullet.rectangle",
                                       description: Text("番組表にはチャンネルスキャンの結果を使います。"))
            } else if isSearching {
                // Every tuning space.
                GuideSearchResults(search: search, entries: entries, watch: watch)
            } else {
                grid(entries.filter { $0.channel.spaceName == currentSpace })
            }
            Divider()
            GuideStatusBar()
        }
        #if os(macOS)
        .searchable(text: $query, prompt: "番組を検索")
        #else
        // Always shown: the grid opens scrolled to the current hour, so a drawer would stay hidden.
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "番組を検索")
        #endif
        .task(id: query) {
            // Searching every programme on each key press would be wasted work while typing.
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            appliedQuery = query
        }
        .toolbar {
            ToolbarItem(placement: Self.spacePlacement) {
                Picker("チューニング空間", selection: Binding(get: { currentSpace ?? "" }, set: { spaceName = $0 })) {
                    ForEach(spaces, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(isSearching)
            }
            ToolbarItem(placement: Self.genrePlacement) { genreMenu }
            ToolbarItemGroup(placement: Self.dayPlacement) {
                if !isSearching {
                Button { dayOffset = max(0, dayOffset - 1) } label: { Label("前の日", systemImage: "chevron.left") }
                    .disabled(dayOffset == 0)
                Picker("日付", selection: $dayOffset) {
                    ForEach(0..<max(dayCount, dayOffset + 1), id: \.self) { i in
                        Text(EventFormat.day.string(from: Self.calendar.date(byAdding: .day, value: i, to: Self.broadcastDay(now))!)).tag(i)
                    }
                }
                .labelsHidden()
                .frame(width: 96)
                Button { dayOffset += 1 } label: { Label("次の日", systemImage: "chevron.right") }
                    .disabled(dayOffset + 1 >= dayCount)
                Button {
                    dayOffset = 0
                    scrollTarget = nowScrollHour
                } label: { Label("現在", systemImage: "clock") }
                    .help("現在の時刻へ移動")
                }
            }
        }
        .navigationTitle("番組表")
    }

    private var genreMenu: some View {
        Menu {
            Picker("ジャンル", selection: $genre) {
                Text("すべてのジャンル").tag(-1)
                ForEach(ProgramGenre.names.indices, id: \.self) { i in
                    Text(ProgramGenre.names[i]).tag(i)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(genre >= 0 ? ProgramGenre.names[genre] : "ジャンル",
                  systemImage: genre >= 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        #if os(macOS)
        .labelStyle(.titleAndIcon)
        #endif
        .help("ジャンルで絞り込み（番組表ではほかのジャンルを薄く表示）")
    }

    private func grid(_ entries: [AppModel.ScannedEntry]) -> some View {
        let height = 24 * 60 * Self.pointsPerMinute
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        // Lazy: only the columns scrolled into view are built.
                        LazyHStack(alignment: .top, spacing: 0) {
                            timeColumn(height: height)
                            ForEach(entries) { e in
                                column(e, height: height)
                                Divider()
                            }
                        }
                    } header: {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: Self.timeColumnWidth)
                            ForEach(entries) { e in
                                header(e)
                                Divider()
                            }
                        }
                        .frame(height: Self.headerHeight)
                        .background(.bar)
                        .overlay(alignment: .bottom) { Divider() }
                    }
                }
            }
            .onAppear {
                // Open around the current hour.
                DispatchQueue.main.async { proxy.scrollTo(hourID(nowScrollHour), anchor: .topLeading) }
            }
            .onChange(of: scrollTarget) { _, h in
                guard let h else { return }
                DispatchQueue.main.async { withAnimation { proxy.scrollTo(hourID(h), anchor: .topLeading) } }
                scrollTarget = nil
            }
        }
    }

    private func hourID(_ hour: Int) -> String { "hour-\(hour)" }

    /// Top row when jumping to "now": one hour before the current hour, so the
    /// now line sits a little below the header. Never before the 04:00 day start.
    private var nowScrollHour: Int {
        let hour = Self.calendar.component(.hour, from: now)
        return hour == 4 ? 4 : (hour + 23) % 24
    }

    private func timeColumn(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { i in
                let hour = (i + 4) % 24
                Text("\(hour)")
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .padding(.top, 2)
                    .frame(width: Self.timeColumnWidth, height: 60 * Self.pointsPerMinute, alignment: .top)
                    .background(i % 2 == 0 ? Color.secondary.opacity(0.10) : Color.secondary.opacity(0.18))
                    .id(hourID(hour))
            }
        }
        .frame(height: height, alignment: .top)
    }

    private func watch(_ e: AppModel.ScannedEntry) {
        guard !model.isScanning else { return }
        model.tune(e.tuningChannel, service: e.service.serviceID)
        onWatch()
    }

    private func header(_ e: AppModel.ScannedEntry) -> some View {
        Button {
            watch(e)
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    StationLogo(originalNetworkID: e.channel.originalNetworkID, serviceID: e.service.serviceID, height: 12)
                    if let n = e.numberText { Text(n).font(.caption2).monospacedDigit().foregroundStyle(.secondary) }
                }
                Text(e.service.displayName).font(.callout.weight(.semibold)).lineLimit(1)
            }
            .frame(width: Self.columnWidth - 1, height: Self.headerHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(e.service.displayName) を視聴")
    }

    private func column(_ e: AppModel.ScannedEntry, height: CGFloat) -> some View {
        let events = model.epgKey(e).map { model.epg.events(for: $0, from: dayStart, to: dayEnd) } ?? []
        return ZStack(alignment: .topLeading) {
            // Hour lines.
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Rectangle().fill(.clear).frame(height: 60 * Self.pointsPerMinute)
                        .overlay(alignment: .top) { Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 0.5) }
                }
            }
            ForEach(events, id: \.eventID) { ev in
                let s = max(ev.start!, dayStart), en = min(ev.end!, dayEnd)
                let y = s.timeIntervalSince(dayStart) / 60 * Self.pointsPerMinute
                let h = max(en.timeIntervalSince(s) / 60 * Self.pointsPerMinute, 1)
                let id = "\(e.id)-\(ev.eventID)"
                EventBlock(event: ev, past: ev.end! <= now, onAir: ev.start! <= now && now < ev.end!,
                           dimmed: genreFilter.map { ev.genre != $0 } ?? false)
                    .frame(width: Self.columnWidth - 1, height: h, alignment: .topLeading)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { watch(e) }
                    .onTapGesture { selected = id }
                    .popover(isPresented: Binding(get: { selected == id }, set: { if !$0 { selected = nil } }), arrowEdge: .trailing) {
                        EventDetail(event: ev, entry: e, watch: watch)
                            .presentationCompactAdaptation(.popover)
                    }
                    .offset(y: y)
            }
            if now >= dayStart && now < dayEnd {
                Rectangle().fill(.red).frame(height: 1.5)
                    .offset(y: now.timeIntervalSince(dayStart) / 60 * Self.pointsPerMinute)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: Self.columnWidth - 1, height: height, alignment: .topLeading)
    }
}

/// One programme in the grid.
private struct EventBlock: View {
    let event: EventInfo
    let past: Bool
    let onAir: Bool
    /// Not of the genre filtered for.
    var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(event.start.map { String(format: "%02d", ProgramGuideView.calendar.component(.minute, from: $0)) } ?? "")
                    .font(.caption2.weight(.bold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(event.title).font(.caption.weight(.semibold))
            }
            if !event.text.isEmpty {
                Text(event.text).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(GenreColor.color(event.genre).opacity(past ? 0.10 : 0.28))
        .overlay(alignment: .top) { Rectangle().fill(Color.secondary.opacity(0.45)).frame(height: 0.5) }
        .overlay { if onAir { Rectangle().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        .opacity((past ? 0.6 : 1) * (dimmed ? 0.3 : 1))
    }
}

/// Search results: programmes from now on, of every channel in the list, by start time, under
/// a heading per broadcast day.
private struct GuideSearchResults: View {
    @Environment(AppModel.self) private var model
    let search: EPGSearch
    let entries: [AppModel.ScannedEntry]
    let watch: (AppModel.ScannedEntry) -> Void
    @State private var selected: String?
    /// The last search: run again only when what it depends on changes, not on every redraw
    /// (opening a popover, the status bar's progress, …).
    @State private var result: (key: Key, hits: [EPGSearch.Hit], days: [Date: [EPGSearch.Hit]])?

    static let limit = 500

    private struct Key: Equatable {
        var search: EPGSearch
        var entries: [String]
        var revision: Int
        var now: Date
    }

    var body: some View {
        // To the minute: with `Date()` here, each result would redraw with a new key and search again.
        let now = ProgramGuideView.clock(model)
        let key = Key(search: search, entries: entries.map(\.id), revision: model.epgRevision, now: now)
        Group {
            // The previous result stays until the task below replaces it (no blank frame each time
            // the guide is updated), unless it indexes another channel list.
            if let result, result.key.entries == key.entries {
                list(result.hits, result.days, now: now)
            } else {
                Color.clear
            }
        }
        .task(id: key) {
            let hits = model.epg.search(search, services: entries.map(model.epgKey), from: now, limit: Self.limit)
            result = (key, hits, Dictionary(grouping: hits) { ProgramGuideView.broadcastDay($0.event.start!) })
        }
    }

    @ViewBuilder
    private func list(_ hits: [EPGSearch.Hit], _ days: [Date: [EPGSearch.Hit]], now: Date) -> some View {
        if hits.isEmpty {
            ContentUnavailableView.search(text: search.terms.joined(separator: " "))
        } else {
            List {
                Section {
                    Text(hits.count >= Self.limit ? "\(Self.limit) 件以上（先頭の \(Self.limit) 件）" : "\(hits.count) 件")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(days.keys.sorted(), id: \.self) { day in
                    Section(EventFormat.day.string(from: day)) {
                        ForEach(days[day]!) { hit in
                            row(hit, now: now)
                        }
                    }
                }
            }
        }
    }

    private func row(_ hit: EPGSearch.Hit, now: Date) -> some View {
        let e = entries[hit.service], ev = hit.event
        let id = "\(e.id)-\(ev.eventID)"
        return Button { selected = id } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(EventFormat.timeRange(ev)).monospacedDigit()
                    StationLogo(originalNetworkID: e.channel.originalNetworkID, serviceID: e.service.serviceID, height: 12)
                    Text([e.numberText, e.service.displayName].compactMap { $0 }.joined(separator: " ")).lineLimit(1)
                    if ev.start! <= now {
                        Text("放送中").foregroundStyle(.red)
                    }
                    Spacer(minLength: 4)
                    if let g = ProgramGenre.name(ev.genre) {
                        Text(g).font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(GenreColor.color(ev.genre).opacity(0.35), in: Capsule())
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text(ev.title).font(.body.weight(.semibold)).lineLimit(2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Rows span the window: below the row rather than beside it.
        .popover(isPresented: Binding(get: { selected == id }, set: { if !$0 { selected = nil } }), arrowEdge: .bottom) {
            EventDetail(event: ev, entry: e, watch: watch)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Popover with the full programme information.
private struct EventDetail: View {
    @Environment(AppModel.self) private var model
    let event: EventInfo
    let entry: AppModel.ScannedEntry
    let watch: (AppModel.ScannedEntry) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    StationLogo(originalNetworkID: entry.channel.originalNetworkID, serviceID: entry.service.serviceID, height: 14)
                    Text(entry.service.displayName).font(.caption.weight(.semibold))
                    if let g = ProgramGenre.name(event.genre) {
                        Text(g).font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(GenreColor.color(event.genre).opacity(0.35), in: Capsule())
                    }
                    Spacer(minLength: 8)
                    // At the top so it is reachable without scrolling long descriptions.
                    Button("このチャンネルを視聴") { watch(entry) }
                        .controlSize(.small)
                        .disabled(model.isScanning)
                }
                if let s = event.start {
                    Text("\(EventFormat.day.string(from: s)) \(EventFormat.timeRange(event))").font(.caption).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(event.title).font(.headline).textSelection(.enabled)
                if !event.text.isEmpty { Text(event.text).font(.callout).textSelection(.enabled) }
                ForEach(Array(event.extended.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        if !item.heading.isEmpty { Text(item.heading).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                        Text(item.text).font(.callout).textSelection(.enabled)
                    }
                }
            }
            .padding(14)
            .frame(width: 340, alignment: .leading)
        }
        .frame(maxHeight: 420)
    }
}

/// Acquisition status and controls at the bottom of the guide.
private struct GuideStatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            if let g = model.epgGrab, g.isRunning {
                ProgressView(value: Double(g.index), total: Double(max(g.total, 1)))
                    .frame(width: 120)
                Text("番組表を取得中 \(min(g.index + 1, g.total))/\(g.total)  \(g.current)").lineLimit(1)
                Spacer()
                Button("中止") { model.cancelEPGGrab() }
            } else {
                if let err = model.epgGrab?.error ?? model.epgGrab?.warning {
                    Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(1)
                } else if let last = [model.epgLastGrab, model.epgSharedLastGrab].compactMap({ $0 }).max() {
                    let elsewhere = last != model.epgLastGrab
                    Text("最終取得: \(EventFormat.day.string(from: last)) \(EventFormat.time.string(from: last))\(elsewhere ? " (他の端末)" : "")")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("番組表はまだ取得していません").foregroundStyle(.secondary)
                }
                Spacer()
                #if os(macOS)
                // iOS has this in the settings screen; the guide's bottom bar is too narrow.
                Toggle("自動取得", isOn: $model.epgAutoGrab).toggleStyle(.checkbox)
                    .help("接続中、6時間ごとに番組表を取得します")
                #endif
                Button("番組表を取得") { model.startEPGGrab() }
                    .disabled(model.state != .connected || model.isScanning || model.scannedChannels.isEmpty)
                    .help("別の接続でチャンネルを切り替えながら全局の番組表を取得します。地上波・BS・CS の BonDriver が別のサーバー設定に分かれていれば、ほかのバンドも取得します (空きチューナーが必要です)")
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

/// ARIB STD-B10 content_nibble_level_1.
enum GenreColor {
    private static let hues: [Double] = [0.58, 0.33, 0.12, 0.95, 0.80, 0.08, 0.0, 0.88, 0.50, 0.70, 0.22, 0.45]

    static func color(_ genre: UInt8?) -> Color {
        guard let g = genre, Int(g) < hues.count else { return Color.gray }
        return Color(hue: hues[Int(g)], saturation: 0.6, brightness: 0.85)
    }
}
