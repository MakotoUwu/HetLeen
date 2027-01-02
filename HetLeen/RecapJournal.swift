import SwiftUI
import SwiftData
import PhotosUI

/// Only the journal is updated when a photo is edited. It never becomes part
/// of the GPX, the reusable route or the share card.
struct RideAlbum: Codable, Sendable {
    struct Photo: Identifiable, Codable, Sendable {
        let id: UUID
        let moment: Int
        let jpeg: Data
    }

    enum Issue: LocalizedError {
        case unreadable, full, duplicate, save
        var errorDescription: String? {
            switch self {
            case .unreadable:
                t("Couldn’t open the saved photos. Your recording is still available.",
                  "Не вдалося відкрити збережені фото. Запис поїздки залишається доступним.")
            case .full:
                t("This ride’s album is full. Remove a photo or try a smaller selection.",
                  "Альбом поїздки заповнений. Вилучіть фото або виберіть менше знімків.")
            case .duplicate:
                t("These photos are already here.", "Ці фото вже додано.")
            case .save:
                t("Couldn’t save the changes. Check your iPhone storage and try again.",
                  "Не вдалося зберегти зміни. Перевірте вільне місце на iPhone і повторіть спробу.")
            }
        }
    }

    static let maxCount = 24
    static let wholeRide = -1
    private static let maxBytes = 16_000_000
    private var version = 1
    private(set) var photos = [Photo]()

    init() {}

    init(data: Data?) throws {
        guard let data else { return }
        guard data.count <= Self.maxBytes + 32768,
              let loaded = try? PropertyListDecoder().decode(Self.self,from:data),
              loaded.version == 1, loaded.photos.count <= Self.maxCount,
              Set(loaded.photos.map(\.id)).count == loaded.photos.count,
              loaded.photos.allSatisfy({ $0.jpeg.count <= 2_000_000 && $0.jpeg.starts(with:[0xff,0xd8]) })
        else { throw Issue.unreadable }
        self = loaded
    }

    mutating func add(_ source: Data, to moment: Int) throws {
        guard photos.count < Self.maxCount else { throw Issue.full }
        let jpeg = try TripPhoto.prepare(source)
        if photos.contains(where:{ $0.moment == moment && $0.jpeg == jpeg }) { return }
        guard photos.reduce(jpeg.count,{ $0 + $1.jpeg.count }) <= Self.maxBytes else { throw Issue.full }
        photos.append(Photo(id:UUID(),moment:moment,jpeg:jpeg))
    }

    mutating func remove(_ id: UUID) {
        photos.removeAll { $0.id == id }
    }

    func data() throws -> Data? {
        guard !photos.isEmpty else { return nil }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }

    // Restore only this field on failure. Rolling back the shared context
    // would discard unrelated edits to other rides.
    @MainActor static func commit(_ data:Data?, to saved:SavedRide) throws {
        guard let context = saved.modelContext, !saved.isDeleted else { throw Issue.save }
        let before = saved.journal
        saved.journal = data
        do { try context.save() }
        catch { saved.journal = before; throw Issue.save }
    }
}

struct RecapJournal: View {
    let saved: SavedRide
    let moments: [RideMoment]
    let onSelect: (RideMoment) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var album = RideAlbum()
    @State private var ready = false
    @State private var unreadable = false
    @State private var target = RideAlbum.wholeRide
    @State private var picking = false
    @State private var picked = [PhotosPickerItem]()
    @State private var saving = false
    @State private var added = 0
    @State private var viewer: RideAlbum.Photo?
    @State private var issue: String?

    private var general: [RideAlbum.Photo] {
        let ids = Set(moments.map(\.id))
        return album.photos.filter { $0.moment == RideAlbum.wholeRide || !ids.contains($0.moment) }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(t("Ride journal","Щоденник поїздки"))
                    .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength:6)
                addButton(for:nil)
            }
            if unreadable {
                Text(RideAlbum.Issue.unreadable.localizedDescription).font(.footnote).foregroundStyle(.secondary)
            } else if !general.isEmpty {
                strip(general)
            } else if album.photos.isEmpty && ready {
                Text(moments.isEmpty
                     ? t("Add photos from your day.", "Додайте фото цього дня.")
                     : t("Tap a place to revisit it on the map. Add photos beside each stop.",
                         "Торкніться місця, щоб побачити його на мапі. Додайте фото до кожної зупинки."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(spacing:0) {
                ForEach(moments) { moment in
                    row(moment, last:moment.id == moments.last?.id)
                        .id("moment-\(moment.id)")
                }
            }
        }
        .task(id:saved.persistentModelID) {
            ready = false
            unreadable = false
            let data = saved.journal
            do {
                let existing = try await Task.detached { try RideAlbum(data:data) }.value
                guard !Task.isCancelled else { return }
                album = existing
                ready = true
            } catch { unreadable = true }
        }
        .photosPicker(isPresented:$picking,selection:$picked,
                      maxSelectionCount:max(1,min(6,RideAlbum.maxCount - album.photos.count)),
                      selectionBehavior:.ordered,matching:.images)
        .task(id:picked) {
            guard !picked.isEmpty else { return }
            await add(picked,to:target)
        }
        .sensoryFeedback(.success,trigger:added)
        #if DEBUG && targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("recapDemoOpen"))) { note in
            if let id = note.object as? Int { viewer = album.photos.first { $0.moment == id } }
            else { viewer = album.photos.first }
        }
        #endif
        .fullScreenCover(item:$viewer) { photo in
            let moment = moments.first { $0.id == photo.moment }
            JournalViewer(title:moment?.title ?? saved.title ?? t("Ride","Поїздка"),
                          photos:moment == nil ? general : album.photos.filter { $0.moment == photo.moment },
                          first:photo.id, remove:remove)
        }
        .alert(t("Ride photos","Фото поїздки"),isPresented:Binding(
            get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("OK",role:.cancel) {}
        } message: { Text(issue ?? "") }
    }

    private func addButton(for moment:RideMoment?) -> some View {
        let id = moment?.id ?? RideAlbum.wholeRide
        let label = t("Add photos","Додати фото")
        return Button {
            guard album.photos.count < RideAlbum.maxCount else {
                issue = RideAlbum.Issue.full.localizedDescription
                return
            }
            target = id
            picking = true
        } label: {
            Group {
                if saving && target == id { ProgressView() }
                else if moment == nil {
                    Label(label,systemImage:"plus").font(.subheadline.bold())
                        .padding(.horizontal,12).frame(minHeight:35)
                        .background(Color.accent.opacity(0.1),in:.capsule)
                } else {
                    Image(systemName:"photo.badge.plus").font(.body.weight(.medium))
                        .frame(width:36,height:36).background(Color.accent.opacity(0.09),in:.circle)
                }
            }
            .frame(minWidth:44,minHeight:44)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Color.accent).disabled(!ready || saving)
            .accessibilityLabel(label + (moment.map { " · " + $0.title } ?? ""))
            .accessibilityIdentifier("recapAddPhoto-\(id)")
    }

    private func row(_ moment:RideMoment,last:Bool) -> some View {
        let symbol = switch moment.kind {
        case .walk: "figure.walk"
        case .stop: "pause.fill"
        case .place: "mappin"
        case .ride: "bicycle"
        }
        let ink = moment.kind == .walk ? Color.violet : Color.accent
        let photos = album.photos.filter { $0.moment == moment.id }
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                Button { onSelect(moment) } label: {
                    HStack(spacing:12) {
                        Image(systemName:symbol).font(.subheadline.bold())
                            .foregroundStyle(ink).frame(width:34,height:34)
                            .background(ink.opacity(0.11),in:.circle)
                        VStack(alignment:.leading,spacing:3) {
                            Text(moment.title).font(.headline).lineLimit(2)
                            HStack(spacing:5) {
                                Text(moment.date,style:.time)
                                if moment.duration > 0 {
                                    Text("·")
                                    Text(recapTime(moment.duration))
                                }
                            }.font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength:2)
                        Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                    }.frame(minHeight:48).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityHint(t("Show on map","Показати на мапі"))
                    .accessibilityIdentifier("recapMoment-\(moment.id)")
                addButton(for:moment)
            }
            if !photos.isEmpty { strip(photos).padding(.leading,46) }
        }
        .padding(.bottom,last ? 0 : 17)
        .background(alignment:.topLeading) {
            if !last {
                Capsule().fill(Color.accent.opacity(0.22))
                    .frame(width:2).padding(.leading,16).padding(.top,46).padding(.bottom,-2)
            }
        }
    }

    private func strip(_ photos:[RideAlbum.Photo]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing:8) {
                ForEach(photos) { photo in
                    Button { viewer = photo } label: {
                        StopThumbnail(data:photo.jpeg).frame(width:148,height:107)
                            .clipShape(RoundedRectangle(cornerRadius:16))
                    }.buttonStyle(.plain).disabled(saving).accessibilityLabel(t("View photo","Відкрити фото"))
                        .accessibilityIdentifier("recapPhoto-\(photo.moment)")
                }
            }.scrollTargetLayout()
        }.frame(height:107).scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
    }

    private func add(_ items:[PhotosPickerItem],to id:Int) async {
        saving = true
        defer { saving = false; picked = [] }
        do {
            var updated = album
            // Load one original at a time. A partially failed selection never
            // replaces the previous album with an incomplete batch.
            for item in items {
                try Task.checkCancellation()
                guard let data = try await item.loadTransferable(type:Data.self) else { throw TripIssue.photo }
                updated = try await Task.detached(priority:.userInitiated) { [updated] in
                    var next = updated
                    try next.add(data,to:id)
                    return next
                }.value
            }
            guard updated.photos.count != album.photos.count else { throw RideAlbum.Issue.duplicate }
            let blob = try await Task.detached { [updated] in try updated.data() }.value
            try Task.checkCancellation()
            try RideAlbum.commit(blob,to:saved)
            withAnimation(reduceMotion ? nil : .snappy(duration:0.32)) { album = updated }
            added += 1
        } catch is CancellationError { return }
        catch {
            issue = (error as? RideAlbum.Issue)?.localizedDescription ??
                t("Couldn’t import this selection. Try a smaller photo or check that it’s available on this iPhone.",
                  "Не вдалося додати вибрані фото. Спробуйте менше фото або перевірте, чи воно доступне на цьому iPhone.")
        }
    }

    private func remove(_ id:UUID) throws {
        var updated = album
        updated.remove(id)
        try RideAlbum.commit(updated.data(),to:saved)
        album = updated
    }

    #if DEBUG && targetEnvironment(simulator)
    static func seed(_ saved:SavedRide, photos:[(Int,Data)]) {
        var album = RideAlbum()
        for (id,data) in photos { try? album.add(data,to:id) }
        saved.journal = try? album.data()
    }
    #endif
}

private struct JournalViewer: View {
    let title:String
    let photos:[RideAlbum.Photo]
    let first:UUID
    let remove:(UUID) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var page:UUID?
    @State private var asking = false
    @State private var failed = false

    var body: some View {
        let selected = page ?? first
        VStack(spacing:8) {
            HStack {
                Button { dismiss() } label: { Image(systemName:"xmark").frame(width:44,height:44) }
                    .accessibilityLabel(t("Close","Закрити")).accessibilityIdentifier("recapPhotoClose")
                Spacer()
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Button { asking = true } label: { Image(systemName:"trash").frame(width:44,height:44) }
                    .accessibilityLabel(t("Remove photo","Вилучити фото")).accessibilityIdentifier("recapRemovePhoto")
                    .confirmationDialog(t("Remove from this ride?","Вилучити з поїздки?"),
                                        isPresented:$asking,titleVisibility:.visible) {
                        Button(t("Remove photo","Вилучити фото"),role:.destructive) {
                            do { try remove(selected); dismiss() } catch { failed = true }
                        }
                    } message: {
                        Text(t("The original stays in Photos.", "Оригінал залишиться в програмі «Фотографії»."))
                    }
            }.font(.body.bold()).padding(.horizontal,12)
            TabView(selection:Binding(get:{ selected },set:{ page = $0 })) {
                ForEach(photos) { photo in
                    Group {
                        if let image = UIImage(data:photo.jpeg) {
                            Image(uiImage:image).resizable().scaledToFit()
                        } else { Image(systemName:"photo") }
                    }.tag(photo.id)
                }
            }.tabViewStyle(.page(indexDisplayMode:.never))
            if let index = photos.firstIndex(where:{ $0.id == selected }), photos.count > 1 {
                Text("\(index + 1) / \(photos.count)").font(.subheadline.monospacedDigit()).padding(.bottom,12)
            }
        }.foregroundStyle(.white).background(Color.black.ignoresSafeArea()).environment(\.colorScheme,.dark)
            .statusBarHidden(true)
            #if DEBUG && targetEnvironment(simulator)
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("recapDemoClose"))) { _ in
                dismiss()
            }
            #endif
            .alert(t("Photo unchanged","Фото не змінено"),isPresented:$failed) {
                Button("OK",role:.cancel) {}
            } message: { Text(RideAlbum.Issue.save.localizedDescription) }
    }
}
