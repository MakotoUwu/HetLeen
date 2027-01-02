import SwiftUI
import UniformTypeIdentifiers
import Synchronization

enum TripLibrary {
    struct Summary: Identifiable, Sendable {
        let id: UUID
        let title: String
        let length: Double
        let stopCount: Int
        let modified: Date
        let walkLength: Double
        let walkCount: Int
        let minutes: Int
        let outline: RouteOutline
        let offline: Bool
        let keywords: String

        init(id:UUID, trip:Trip?, modified:Date, packs:[MapPack]) {
            self.id = id
            self.modified = modified
            title = trip?.title ?? t("Unreadable route","Не вдалося прочитати маршрут")
            length = trip?.track.length ?? 0
            stopCount = max(0,(trip?.stops.count ?? 0)-2)
            walkCount = trip?.stops.filter(\.isWalk).count ?? 0
            let walks = trip?.stops.compactMap(\.walk) ?? []
            walkLength = walks.reduce(0) { $0 + $1.length }
            minutes = trip.map { $0.endOfDay - $0.departure } ?? 0
            outline = RouteOutline(trip)
            offline = trip.map { MapPack.covers($0.track,walks:walks,in:packs) } ?? false
            keywords = ([title] + (trip?.stops.map(\.title) ?? [])).joined(separator:" ")
        }
    }
    // Keep only the small row model. The full photo data and dense GPS paths
    // are released after the first read, and never decoded on a tab switch.
    private struct Cached: Sendable {
        let summary: Summary
        let mapVersion: Int
    }
    private static let cache = Mutex<[UUID:Cached]>([:])


    static let directory: URL = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-isolatedTrips") {
            return URL.temporaryDirectory.appending(path:UUID().uuidString, directoryHint:.isDirectory)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path:"Trips", directoryHint:.isDirectory)
    }()
    static func url(_ id: UUID) -> URL { directory.appending(path:id.uuidString+".hetleen") }

    static func save(_ trip: Trip) throws {
        let bytes = try trip.data()
        do {
            try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
            try bytes.write(to:url(trip.id), options:[.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            cache.withLock { $0[trip.id] = nil }
        } catch { throw TripIssue.storage }
    }

    static func read(_ id: UUID) throws -> Trip {
        let result = try JSONDecoder().decode(Trip.self, from:Data(contentsOf:url(id)))
        guard result.id == id else { throw TripIssue.document }
        return result
    }

    static func remove(_ id: UUID) throws {
        try FileManager.default.removeItem(at:url(id))
        cache.withLock { $0[id] = nil }
    }

    static func summaries() throws -> [Summary] {
        let fm = FileManager.default
        guard fm.fileExists(atPath:directory.path) else { return [] }
        let version = UserDefaults.standard.integer(forKey:"packVersion")
        let packs = MapPack.all()
        return try fm.contentsOfDirectory(at:directory, includingPropertiesForKeys:[.contentModificationDateKey])
            .compactMap { file -> Summary? in
                guard file.pathExtension == "hetleen",
                      let id = UUID(uuidString:file.deletingPathExtension().lastPathComponent) else { return nil }
                let date = try file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate ?? .distantPast
                if let current = cache.withLock({ $0[id] }), current.summary.modified == date,
                   current.mapVersion == version { return current.summary }
                let row = Summary(id:id,trip:try? read(id),modified:date,packs:packs)
                if row.length > 0 { cache.withLock { $0[id] = Cached(summary:row,mapVersion:version) } }
                return row
            }.sorted { $0.modified > $1.modified }
    }

    private static func contents(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw TripIssue.document }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys:[.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw TripIssue.document }
        guard let size = values.fileSize, size > 0, size <= limit else { throw TripIssue.size }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount:limit + 1), data.count <= limit else { throw TripIssue.size }
        return data
    }

    static func loadTrack(_ url: URL) throws -> Track {
        guard url.pathExtension.lowercased() == "gpx" else { throw TripIssue.route }
        let data = try contents(url,limit:12_000_000)
        do { return try GPX.readWalking(data) }
        catch { throw TripIssue.route }
    }

    static func loadFile(_ url: URL) throws -> Trip {
        switch url.pathExtension.lowercased() {
        case "hetleen": return try Trip.imported(contents(url,limit:24_000_000))
        case "gpx":
            let name = url.deletingPathExtension().lastPathComponent
            return try Trip.fromGPX(contents(url,limit:12_000_000),title:String(name.prefix(100)))
        default: throw TripIssue.document
        }
    }

    static func copyOfGuide(plan: Plan = Plan()) throws -> Trip {
        let track = Track.loop
        let stops = track.stops.map {
            TripStop(title:$0.title, note:$0.notes, meters:$0.meters, minutes:plan.stop($0.id),
                     walk:$0.id == 12 && plan.walkMinutes > 0 ? ParkData.walk : nil)
        }
        return try Trip(title:t("My Het Leen loop","Моє коло Het Leen"),track:track, stops:stops,
                        departure:plan.departure, pace:plan.pace, returnBy:plan.returnBy)
    }
}

private struct MixedAttachment: Transferable {
    let trip: Trip
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType:UTType(importedAs:"com.topografix.gpx")) { $0.trip.mixedGPX() }
            .suggestedFileName("Ride and walks.gpx")
    }
}

private struct PlanAttachment: Transferable {
    let trip: Trip
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(exportedAs:"app.hetleen.trip")) { value in
            try value.trip.data()
        }.suggestedFileName("Trip.hetleen")
    }
}

private struct GPXAttachment: Transferable {
    let track: Track
    let title: String
    let walking: Bool
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(importedAs:"com.topografix.gpx")) { value in
            value.track.gpx(title:value.title, walking:value.walking)
        }.suggestedFileName("Route.gpx")
    }
}

struct TripGPXButton: View {
    var track: Track
    var title: String
    var walking = false
    var body: some View {
        ShareLink(item:GPXAttachment(track:track, title:title, walking:walking),preview:SharePreview(title)) {
            Label(t("Export GPX","Експорт GPX"),systemImage:"square.and.arrow.up")
        }
    }
}

struct TripShareButton: View {
    let trip: Trip
    @State private var sharing = false
    var body: some View {
        Button { sharing = true } label: {
            Label(t("Share trip","Поділитися поїздкою"),systemImage:"square.and.arrow.up")
        }.accessibilityIdentifier("tripShare")
        .sheet(isPresented:$sharing) {
            NavigationStack {
                List {
                    Section {
                        ShareLink(item:PlanAttachment(trip:trip), preview:SharePreview(trip.title)) {
                            Label(t("Interactive trip","Інтерактивна поїздка"),systemImage:"map.fill")
                        }.accessibilityIdentifier("tripShareFile")
                    } footer: {
                        Text(t("Open the .hetleen file in Het Leen to edit a copy. It includes the planned paths, schedule, notes and photos. GPS activity and bike parking stay private.", "Файл .hetleen можна відкрити в Het Leen і змінити свою копію. Він містить маршрути, план, нотатки та фото. Записи GPS і місце стоянки залишаються на пристрої."))
                    }
                    Section {
                        if trip.stops.contains(where: { $0.walk != nil }) {
                            ShareLink(item:MixedAttachment(trip:trip),preview:SharePreview(trip.title)) {
                                Label(t("Ride & walks · GPX","Вело й піші треки · GPX"),systemImage:"figure.walk")
                            }.accessibilityIdentifier("shareMixed")
                        }
                        TripGPXButton(track:trip.track, title:trip.title)
                    } footer: {
                        Text(t("Export GPX includes the bike track and stops. Ride & walks adds separate walking tracks. Use the interactive trip for free walks, timing and photos.", "Експорт GPX містить велотрек і зупинки. Другий формат GPX додає окремі піші треки. Для вільних прогулянок, часу й фото оберіть інтерактивну поїздку."))
                    }
                }.navigationTitle(trip.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Button(t("Done","Готово")) { sharing = false }.accessibilityIdentifier("tripShareDone")
                }
            }.presentationDetents([.medium,.large])
        }
    }
}

// The Files integration previews content first. Imported plans always get a new
// identity and require an explicit save, even if a user opens the same file twice.
@MainActor @Observable final class TripInbox {
    static let shared = TripInbox()
    var pending: Trip?
}

@MainActor func openTripFile(_ url: URL, ride: Ride) async {
    guard !ride.active, TripInbox.shared.pending == nil else {
        ride.message = t("Finish the current ride or edit before importing.", "Завершіть поїздку або редагування перед імпортом.")
        return
    }
    do {
        let trip = try await Task.detached(priority:.userInitiated) { try TripLibrary.loadFile(url) }.value
        guard !ride.active, TripInbox.shared.pending == nil else { return }
        TripInbox.shared.pending = trip
        ride.panel = nil
        ride.tab = 4
    } catch { ride.message = error.localizedDescription }
}
