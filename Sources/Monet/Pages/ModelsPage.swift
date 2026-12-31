import SwiftUI

extension ModelEntry {
    /// What people call it, without the version numbers.
    var shortName: String {
        switch id {
        case "hf:mlx-community/whisper-large-v3-turbo-asr-8bit": return "Whisper Turbo"
        case "hf:mlx-community/Qwen3-ASR-0.6B-8bit": return "Qwen Small"
        case "hf:mlx-community/Qwen3-ASR-1.7B-8bit": return "Qwen Large"
        case "hf:selcukkubur/parakeet-ultra-mlx": return "Parakeet Ultra"
        case "parakeet-tdt-0.6b-v2": return "Parakeet"
        case "parakeet-tdt-0.6b-v3": return "Parakeet Europe"
        default:
            if case .tiny(let pack) = backend { return "TinyASR \(pack.languageNames.first ?? "")" }
            return name.replacingOccurrences(of: "Moonshine Streaming", with: "Moonshine")
        }
    }

    /// What sets this one apart, in one line.
    var plainSummary: String {
        switch id {
        case "apple-speech": return "Built into macOS. Nothing to download, and it learns your vocabulary."
        case "moonshine-medium-streaming": return "The all-rounder for English. Words appear as you talk."
        case "moonshine-small-streaming": return "Lighter than Medium, a little less accurate."
        case "moonshine-base-streaming": return "Fast, and at its best in a quiet room."
        case "moonshine-tiny-streaming": return "The quickest to respond, and the least accurate."
        case "parakeet-tdt-0.6b-v2": return "Very accurate English with clean punctuation."
        case "parakeet-tdt-0.6b-v3": return "Picks out which European language you’re speaking."
        case "hf:mlx-community/whisper-large-v3-turbo-asr-8bit": return "The widest language coverage, for switching between tongues."
        case "hf:mlx-community/Qwen3-ASR-0.6B-8bit": return "Unusually accurate for its size."
        case "hf:mlx-community/Qwen3-ASR-1.7B-8bit": return "The most accurate one here, and the biggest."
        case "hf:selcukkubur/parakeet-ultra-mlx": return "Parakeet, tuned for a little more accuracy."
        default:
            if case .tiny(let pack) = backend { return "Tiny download for \(pack.languageNames.formatted(.list(type: .and)))." }
            return summary
        }
    }

    var maker: Maker {
        if case .appleSpeech = backend { return .apple }
        if case .tiny = backend { return .telegram }
        if case .moonshine = backend { return .moonshine }
        return .of(repository: mlxRepository ?? "", name: name)
    }

    /// How many languages it hears, where that is known.
    var languageCount: Int? {
        switch id {
        case "parakeet-tdt-0.6b-v2": return 1
        case "parakeet-tdt-0.6b-v3": return 25
        case "hf:mlx-community/Qwen3-ASR-0.6B-8bit", "hf:mlx-community/Qwen3-ASR-1.7B-8bit": return 30
        default:
            switch backend {
            case .moonshine: return 1
            case .tiny(let pack): return pack.languages.count
            default: return nil
            }
        }
    }
}

struct ModelsPage: View {
    let context: AppContext
    @ObservedObject private var dictation: DictationController
    @ObservedObject private var hub = HubCatalog.shared
    @ObservedObject private var store = ModelStore.shared
    @State private var query = ""
    @State private var filter = Filter.recommended
    @Environment(\.tokens) private var tokens

    enum Filter: Hashable { case recommended, all, installed }

    init(context: AppContext) {
        self.context = context
        dictation = context.dictation
    }

    fileprivate struct Item: Identifiable {
        let id: String
        var hub: HubModel?
        var entry: ModelEntry?
    }

    private static let recommended = [
        "apple-speech", "moonshine-medium-streaming", "parakeet-tdt-0.6b-v2", "hf:mlx-community/Qwen3-ASR-0.6B-8bit",
        "hf:mlx-community/whisper-large-v3-turbo-asr-8bit", "tinyasr-en-ru-uk", "tinyasr-hi-mr-ur", "moonshine-small-streaming",
    ]

    var body: some View {
        Page("Models", note: "A model turns your voice into text. Each one runs on this Mac.") {
            if let error = hub.error {
                Notice(text: error) { Button("Try again") { hub.refresh() }.buttonStyle(BlockButtonStyle(small: true)) }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Segments(options: [(.recommended, "Recommended"), (.all, "All"), (.installed, "Downloaded")], selection: $filter)
                    Spacer(minLength: 0)
                    Field(prompt: "Search", text: $query, icon: .search).frame(maxWidth: 220)
                }
                let shown = searching ? results : filtered
                let activeID = dictation.activeModel.id
                if shown.isEmpty {
                    EmptyState(icon: .search,
                               title: searching ? (hub.isLoading ? "Searching Hugging Face" : "No matches") : "Nothing downloaded yet",
                               text: searching ? (hub.isLoading ? "This takes a moment." : "Try a shorter name, or a language.") : "Models you download show up here.")
                        .frame(maxWidth: .infinity)
                } else {
                    Card {
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { item in
                                ModelRow(hubModel: item.hub, entry: item.entry, isActive: item.entry?.id == activeID, readiness: dictation.readiness)
                                if item.id != shown.last?.id { Hairline() }
                            }
                        }
                    }
                }
            }
            Text("Accuracy is the share of English words the original model gets right on the Open ASR Leaderboard, December 2026. It is shown where measured.")
                .font(tokens.ui(11)).foregroundStyle(tokens.subtleText).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { hub.refreshIfStale(); store.refreshAll() }
        .onChange(of: query) { hub.search(query) }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private func hubModel(_ id: String) -> HubModel? {
        id.hasPrefix(ModelCatalog.hubPrefix) ? hub.model(repo: String(id.dropFirst(ModelCatalog.hubPrefix.count))) : nil
    }

    /// Everything that can dictate: ours, the Hub picks, and whatever was fetched by search.
    private var everything: [Item] {
        let known = ModelCatalog.all.filter { $0.roles.contains(.dictation) }.map(\.id)
        let picks = ModelCatalog.hubPicks.map { ModelCatalog.hubPrefix + $0 }
        var items = (known + picks).compactMap { id in ModelCatalog.entry(id: id).map { Item(id: id, hub: hubModel(id), entry: $0) } }
        let fetched = hub.installed.values.sorted { $0.id < $1.id }.compactMap { model in ModelCatalog.entry(for: model).map { Item(id: $0.id, hub: model, entry: $0) } }
        items += fetched.filter { item in !items.contains { $0.id == item.id } }
        return items
    }

    /// The model in use always comes first.
    private var filtered: [Item] {
        let all = everything
        let active = dictation.activeModel.id
        let list: [Item] = switch filter {
        case .recommended: ([active] + Self.recommended.filter { $0 != active }).compactMap { id in all.first { $0.id == id } }
        case .all: all
        case .installed: all.filter { item in item.entry.map(store.isInstalled) == true }
        }
        return list.filter { $0.id == active } + list.filter { $0.id != active }
    }

    private var results: [Item] {
        let query = query.trimmingCharacters(in: .whitespaces)
        // TinyASR packs answer to the languages they cover.
        let local = ModelCatalog.all.filter { $0.roles.contains(.dictation) && "\($0.name) \($0.vendor) \($0.summary)".localizedCaseInsensitiveContains(query) }
        let repos = Set(local.compactMap(\.mlxRepository))
        return local.map { Item(id: $0.id, entry: $0) }
            + hub.searchResults.filter { !repos.contains($0.id) }.map { Item(id: $0.id, hub: $0, entry: ModelCatalog.entry(for: $0)) }
    }
}

// MARK: - Rows

@MainActor
private struct Facts {
    let entry: ModelEntry?
    let hubModel: HubModel?

    var name: String { entry?.shortName ?? hubModel?.displayName ?? "" }
    var summary: String { entry?.plainSummary ?? hubModel?.summary ?? "" }
    var maker: Maker { entry?.maker ?? Maker.of(repository: hubModel?.id ?? "", name: hubModel?.name ?? "") }

    var languages: String? {
        let count = entry?.languageCount ?? hubModel.flatMap { $0.languages.isEmpty ? nil : $0.languages.count }
        guard let count else { return nil }
        if count == 1 {
            if case .tiny(let pack)? = entry?.backend { return pack.languageNames.first }
            return entry == nil ? "1 language" : "English"
        }
        return "\(count) languages"
    }
}

/// One model on one line: who made it, what it is for, and what to do with it.
private struct ModelRow: View {
    let hubModel: HubModel?
    let entry: ModelEntry?
    let isActive: Bool
    let readiness: DictationController.Readiness
    @ObservedObject private var store = ModelStore.shared
    @State private var confirmsRemoval = false
    @State private var showsDetails = false
    @Environment(\.tokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: ModelStore.State { entry.map(store.state(for:)) ?? .notInstalled }
    private var facts: Facts { Facts(entry: entry, hubModel: hubModel) }
    private var bytes: Int64? {
        if case .installed(let bytes) = state, bytes > 0 { return bytes }
        return hubModel?.bytes ?? entry?.approximateBytes
    }
    private var hasFiles: Bool { if case .installed(let bytes) = state { bytes > 0 } else { false } }
    private var isInstalled: Bool { if case .installed = state { true } else { false } }

    var body: some View {
        let facts = facts
        HStack(spacing: 12) {
            MakerMark(maker: facts.maker, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(facts.name).font(tokens.ui(13.5, weight: .semibold)).foregroundStyle(tokens.text).lineLimit(1)
                    if entry?.isStreaming == true { Chip(text: "Live", emphasised: true).help("Words appear as you talk") }
                }
                Text(facts.summary).font(tokens.ui(12)).foregroundStyle(tokens.secondaryText)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let warning {
                    Text(warning).font(tokens.ui(11.5)).foregroundStyle(tokens.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                if let languages = facts.languages { Text(languages).foregroundStyle(tokens.prose) }
                if let bytes { Text(Formatters.bytes(bytes)).foregroundStyle(tokens.subtleText) }
            }
            .font(tokens.ui(11.5)).lineLimit(1)
            .frame(width: 92, alignment: .trailing)
            accuracy.frame(width: 54, alignment: .trailing)
            HStack(spacing: 6) { control }
                .frame(width: 92, alignment: .trailing)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.65), value: isActive)
            MoreMenu(title: "More about \(facts.name)") {
                Button("Details") { showsDetails = true }
                if let url = hubModel?.pageURL ?? entry?.pageURL { Button("Open its web page") { NSWorkspace.shared.open(url) } }
                if let entry, hasFiles {
                    Button("Show in Finder") { reveal(entry) }
                    if !isActive {
                        Divider()
                        Button("Remove from this Mac…", role: .destructive) { confirmsRemoval = true }
                    }
                }
            }
            .popover(isPresented: $showsDetails, arrowEdge: .bottom) { details }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .confirmationDialog("Remove \(facts.name)?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) { if let entry { store.remove(entry) } }
        } message: {
            Text("This deletes its files from this Mac. You can download it again.")
        }
    }

    /// Blank when nobody has measured it.
    @ViewBuilder private var accuracy: some View {
        if let rate = entry.flatMap({ ModelCatalog.errorRate(of: $0.id) }) {
            let right = Int((100 - rate).rounded())
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(right)%").font(tokens.ui(13, weight: .semibold)).foregroundStyle(tokens.text)
                Text("accurate").font(tokens.ui(10.5)).foregroundStyle(tokens.subtleText)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("About \(right) in 100 English words right")
        } else {
            Color.clear.frame(height: 1)
        }
    }

    @ViewBuilder private var control: some View {
        if let entry {
            switch state {
            case .installed:
                if isActive {
                    DoneLabel(readiness == .loading ? "Loading" : "In use").transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    Button("Use") { Preferences.shared.dictationModelID = entry.id }.buttonStyle(BlockButtonStyle(small: true)).accessibilityLabel("Use \(facts.name)")
                }
            case .downloading(let info):
                ProgressLine(fraction: info.fraction).frame(width: 40)
                Button("Cancel") { store.cancel(entry) }.buttonStyle(LinkButtonStyle())
            case .notInstalled, .failed:
                Button { store.install(entry) } label: {
                    HStack(spacing: 5) { Icon(.download, size: 13); Text("Get") }
                }
                .buttonStyle(BlockButtonStyle(small: true)).accessibilityLabel("Download \(facts.name)")
            }
        } else {
            Text("Can’t run here").font(tokens.ui(11)).foregroundStyle(tokens.subtleText)
        }
    }

    private var warning: String? {
        if let blocker = hubModel?.blocker { return blocker }
        if case .failed(let message) = state { return message }
        if hubModel?.gated == true, !isInstalled { return "Accept its terms on its web page, then add your token in Settings, under Privacy." }
        // Weights past half the Mac's memory will swap.
        if entry != nil, !isInstalled, (bytes ?? 0) > Int64(ProcessInfo.processInfo.physicalMemory / 2) { return "Large for this Mac’s memory. Expect it to be slow." }
        return nil
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry?.name ?? facts.name).font(tokens.headingFont).foregroundStyle(tokens.text)
            VStack(spacing: 6) {
                ForEach(rows, id: \.0) { title, value in
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).foregroundStyle(tokens.secondaryText)
                        Spacer(minLength: 20)
                        Text(value).foregroundStyle(tokens.text).multilineTextAlignment(.trailing)
                    }
                }
            }
            .font(tokens.ui(12.5))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private var rows: [(String, String)] {
        var rows: [(String, String)] = []
        if let entry { rows.append(("Text appears", entry.isStreaming ? "As you talk" : "Every few seconds")) }
        if let bytes { rows.append(("Size", Formatters.bytes(bytes))) }
        if let publisher = hubModel?.author ?? entry?.vendor { rows.append(("Published by", publisher)) }
        if let license = hubModel?.license ?? entry?.license { rows.append(("Licence", license)) }
        if let date = hubModel?.lastModified { rows.append(("Updated", date.formatted(date: .abbreviated, time: .omitted))) }
        return rows
    }

    private func reveal(_ entry: ModelEntry) {
        let url = entry.mlxRepository.flatMap(store.huggingFaceSnapshot(for:)) ?? store.directory(for: entry)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
