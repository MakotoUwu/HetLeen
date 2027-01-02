import AVKit
import SwiftUI
import UniformTypeIdentifiers

// Keep the file alive through the last presentation and release it with the card.
final class CardMedia: Sendable {
    private let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    let url: URL
    init(type: UTType) throws {
        url = folder.appendingPathComponent("Het-Leen",conformingTo:type)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
    }

    @MainActor static func still(_ image:UIImage) throws -> CardMedia {
        guard let png = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
        let file = try CardMedia(type:.png)
        try png.write(to:file.url,options:.atomic)
        return file
    }
    deinit { try? FileManager.default.removeItem(at:folder) }
}

@MainActor enum CardClipboard {
    static func copy(_ image:UIImage, to board:UIPasteboard) -> Bool {
        guard let png = image.pngData() else { return false }
        board.setItems([[UTType.png.identifier:png]],options:[.localOnly:true])
        return true
    }
}

private enum CardAction: Identifiable {
    case send(CardMedia), save(CardMedia)
    var id: Int {
        switch self { case .send: 0; case .save: 1 }
    }
}

// Give third-party extensions a single, already rendered media item.
// No delayed providers, second text item, tracking file or journal attachment.
private struct CardActivity: UIViewControllerRepresentable {
    let action: CardAction
    let finish: @MainActor @Sendable (Bool) -> Void

    func makeUIViewController(context:Context) -> UIViewController {
        let file: CardMedia
        switch action {
        case .send(let media): file = media
        case .save(let clip): return UIDocumentPickerViewController(forExporting:[clip.url],asCopy:true)
        }
        let sheet = UIActivityViewController(activityItems:[file.url],applicationActivities:nil)
        sheet.completionWithItemsHandler = { [finish] _,_,_,error in
            let failed = error != nil
            Task { @MainActor in finish(failed) }
        }
        return sheet
    }

    func updateUIViewController(_ controller:UIViewController, context:Context) {}
}

struct MemoryShare: View {
    let source: MemorySource
    let drawing: MemoryDrawing
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Background { case illustration, map }
    private struct Card {
        let artwork: RideCardArtwork
        let image: UIImage
        var stillFile: CardMedia?
        var clip: CardMedia?
    }
    @State private var background = Background.illustration
    // Each background owns its preview and both of its completed files.
    // Switching back reuses those files without running the encoder again.
    @State private var cards: [Background:Card] = [:]
    @State private var outsideCoverage = false
    private var image: UIImage? { cards[background]?.image }
    private var clip: CardMedia? { cards[background]?.clip }
    @State private var movie = false
    @State private var action: CardAction?
    @State private var copied = false
    @State private var failed = false
    @State private var shareFailed = false
    @State private var retry = false
    private struct RenderKey: Equatable {
        let background: Background
        let movie: Bool
        let retry: Bool
    }

    var body: some View {
        let key = RenderKey(background:background,movie:movie,retry:retry)
        NavigationStack {
            ScrollView {
                VStack(spacing:12) {
                    Picker(t("Card format","Формат картки"),selection:$movie) {
                        Text(t("Still","Фото")).tag(false)
                        Text(t("Motion","Відео")).tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("cardFormat")
                    Picker(t("Background","Тло"),selection:$background) {
                        Text(t("Illustration","Ілюстрація")).tag(Background.illustration)
                        Text(t("Map","Карта")).tag(Background.map)
                    }.pickerStyle(.segmented).accessibilityIdentifier("cardBackground")
                    if let image {
                        ZStack {
                            Image(uiImage:image).resizable().scaledToFit()
                                .accessibilityLabel(source.title + " · " + distanceText(source.bikeMeters + (source.walkMeters ?? 0)))
                            if movie, let clip {
                                CardPlayback(clip:clip,autoplay:!reduceMotion).id(clip.url)
                            } else if movie && !failed {
                                ProgressView(t("Preparing video…","Готуємо відео…"))
                                    .padding(18).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:20))
                    } else if !failed && !outsideCoverage {
                        RoundedRectangle(cornerRadius:20).fill(Color.secondary.opacity(0.08))
                            .aspectRatio(0.8,contentMode:.fit)
                            .overlay { ProgressView() }
                    }
                    if outsideCoverage {
                        ContentUnavailableView {
                            Label(t("Map unavailable","Немає карти"),systemImage:"map")
                        } description: {
                            Text(t("Choose Illustration or add an offline map covering the entire ride and walk in Map & layers.",
                                   "Оберіть ілюстрацію або додайте офлайн-карту всієї поїздки й прогулянки в розділі «Карта та шари»."))
                        } actions: {
                            Button(t("Use illustration","Обрати ілюстрацію")) { background = .illustration }
                        }
                    } else if failed {
                        Text(t("Couldn’t prepare the card.","Не вдалося підготувати картку."))
                        Button(t("Try again","Спробувати ще")) { retry.toggle() }
                    } else if shareFailed {
                        Text(movie ? t("Sharing failed. Try Save video and attach it from Files.","Не вдалося поділитись. Збережіть відео та додайте його з програми «Файли».")
                                   : t("Sharing failed. Copy the image and paste it into your chat.","Не вдалося поділитись. Скопіюйте зображення та вставте його в чат."))
                    } else if background == .map {
                        if image != nil {
                            Text(t("The map shows your route and nearby places. Check your start and finish before sharing.",
                                   "На карті видно маршрут і місця поблизу. Перед поширенням перевірте старт і фініш."))
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                .accessibilityIdentifier("cardMapNotice")
                        }
                    } else {
                        Text(movie ? t("7-second video · No sound, GPX or journal photos.","Відео на 7 секунд без звуку, GPX чи фото зі щоденника.")
                                   : t("Only this image is shared. You can also copy it and paste it into a chat.","Ви ділитеся лише цим зображенням. Його також можна скопіювати й вставити в чат."))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }.padding(.horizontal,20).padding(.vertical,12)
            }
            .safeAreaInset(edge:.bottom) { actions }
            .navigationTitle(t("Your ride card","Картка поїздки"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(t("Done","Готово")) { dismiss() }.accessibilityIdentifier("cardDone")
                }
            }
            .sheet(item:$action) { request in
                CardActivity(action:request) { error in
                    shareFailed = error
                    action = nil
                }
            }
            .onChange(of:key) { copied = false; shareFailed = false }
            .task(id:copied) {
                guard copied else { return }
                try? await Task.sleep(for:.seconds(3))
                if !Task.isCancelled { copied = false }
            }
            .task(id:key) { await prepare(key) }
        }
    }

    @ViewBuilder private var actions: some View {
        if let image {
            HStack(spacing:10) {
                if movie {
                    Button { if let clip { action = .save(clip) } } label: {
                        Label(t("Save video","Зберегти"),systemImage:"folder")
                    }.buttonStyle(Primary(secondary:true)).accessibilityIdentifier("saveRideVideo")
                    Button { if let clip { action = .send(clip) } } label: {
                        Label(t("Share video","Поділитися"),systemImage:"square.and.arrow.up")
                    }.buttonStyle(Primary()).accessibilityIdentifier("shareRideVideo")
                } else {
                    Button {
                        copied = CardClipboard.copy(image,to:.general)
                        shareFailed = !copied
                    } label: {
                        Label(copied ? t("Copied","Скопійовано") : t("Copy image","Скопіювати"),
                              systemImage:copied ? "checkmark" : "doc.on.doc")
                    }.buttonStyle(Primary(secondary:true)).accessibilityIdentifier("copyRideImage")
                    Button {
                        do {
                            let file = try cards[background]?.stillFile ?? CardMedia.still(image)
                            cards[background]?.stillFile = file
                            action = .send(file)
                        } catch { shareFailed = true }
                    } label: {
                        Label(t("Share image","Поділитися"),systemImage:"square.and.arrow.up")
                    }.buttonStyle(Primary()).accessibilityIdentifier("shareRideImage")
                }
            }
            .disabled(movie && clip == nil).opacity(movie && clip == nil ? 0.45 : 1)
            .padding(.horizontal,16).padding(.vertical,10).background(.bar)
        }
    }

    private func prepare(_ key:RenderKey) async {
        guard !Task.isCancelled else { return }
        failed = false
        outsideCoverage = false
        let style = key.background
        do {
            if cards[style] == nil {
                let map = style == .map ? try await RideCardMap.render(drawing.replay) : nil
                try Task.checkCancellation()
                guard let art = RideCardArtwork(source:source,drawing:drawing,map:map),
                      let poster = art.still() else { throw RideCardMap.Failure.rendering }
                cards[style] = Card(artwork:art,image:UIImage(cgImage:poster))
            }
            guard key.movie, let card = cards[style], card.clip == nil else { return }
            let file = try CardMedia(type:.mpeg4Movie)
            try await card.artwork.export(to:file.url)
            try Task.checkCancellation()
            cards[style]?.clip = file
        } catch RideCardMap.Failure.outsideCoverage {
            if !Task.isCancelled { outsideCoverage = true }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

private struct CardPlayback: View {
    let clip: CardMedia
    let autoplay: Bool
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player:player)
            .onAppear {
                let playback = AVPlayer(url:clip.url)
                playback.isMuted = true
                player = playback
                if autoplay { playback.play() }
            }
            .onDisappear { player?.pause(); player = nil }
    }
}
