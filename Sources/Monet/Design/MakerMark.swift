import SwiftUI

/// Who a model comes from, so it can be told apart at a glance.
struct Maker: Equatable {
    let name: String
    /// The organisation on Hugging Face whose picture stands for them.
    let organisation: String?

    static let apple = Maker(name: "Apple", organisation: "apple")
    static let nvidia = Maker(name: "NVIDIA", organisation: "nvidia")
    static let openAI = Maker(name: "OpenAI", organisation: "openai")
    static let qwen = Maker(name: "Qwen", organisation: "Qwen")
    static let moonshine = Maker(name: "Moonshine AI", organisation: "moonshine-ai")
    static let telegram = Maker(name: "Telegram", organisation: "TelegramMessenger")

    /// The people who trained the model, not whoever converted it for the Mac.
    static func of(repository: String, name: String) -> Maker {
        let lowered = "\(repository) \(name)".lowercased()
        if lowered.contains("whisper") { return .openAI }
        if lowered.contains("qwen") { return .qwen }
        if lowered.contains("parakeet") || lowered.contains("nemotron") || lowered.contains("canary") { return .nvidia }
        if lowered.contains("moonshine") { return .moonshine }
        if lowered.contains("tinyasr") { return .telegram }
        let author = String(repository.split(separator: "/").first ?? Substring(name))
        return Maker(name: author, organisation: author)
    }
}

/// Organisation pictures from Hugging Face, fetched once and kept on disk.
@MainActor
final class MakerPictures: ObservableObject {
    static let shared = MakerPictures()

    @Published private(set) var images: [String: NSImage] = [:]
    private var asked: Set<String> = []

    private var folder: URL {
        let folder = StorageLocations.root.appendingPathComponent("Makers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func load(_ organisation: String) {
        guard !asked.contains(organisation),
              let safe = organisation.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) else { return }
        asked.insert(organisation)
        let file = folder.appendingPathComponent(safe)
        if let image = NSImage(contentsOf: file) {
            images[organisation] = image
            return
        }
        Task {
            struct Avatar: Decodable { let avatarUrl: String }
            // Offline or unknown, the drawn letter stays, and it is asked again next launch.
            guard let api = URL(string: "https://huggingface.co/api/organizations/\(safe)/avatar"),
                  let (body, _) = try? await URLSession.shared.data(from: api),
                  let link = (try? JSONDecoder().decode(Avatar.self, from: body))?.avatarUrl,
                  let url = URL(string: link), url.scheme == "https",
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  data.count < 2_000_000, let image = NSImage(data: data) else { return }
            try? data.write(to: file, options: .atomic)
            images[organisation] = image
        }
    }
}

struct MakerMark: View {
    let maker: Maker
    var size: CGFloat = 36
    @ObservedObject private var pictures = MakerPictures.shared
    @Environment(\.tokens) private var tokens

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Group {
            if maker == .apple {
                Image(systemName: "apple.logo").font(.system(size: size * 0.5)).foregroundStyle(tokens.text)
                    .frame(width: size, height: size).background(shape.fill(tokens.sunken))
            } else if let organisation = maker.organisation, let image = pictures.images[organisation] {
                // Most of these are drawn for a white ground.
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: size, height: size).background(Color.white).clipShape(shape)
            } else {
                Text(maker.name.prefix(1).uppercased())
                    .font(tokens.ui(size * 0.45, weight: .bold)).foregroundStyle(tokens.accent)
                    .frame(width: size, height: size).background(shape.fill(tokens.accentSoft))
            }
        }
        .overlay(shape.strokeBorder(tokens.border))
        .onAppear { if maker != .apple, let organisation = maker.organisation { pictures.load(organisation) } }
        .accessibilityLabel("Made by \(maker.name)")
    }
}
