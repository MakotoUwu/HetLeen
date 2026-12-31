import Foundation
import ImageIO
import UniformTypeIdentifiers

enum TripIssue: LocalizedError {
    case route, document, size, photo, stops, version, storage, tooManyStops

    var errorDescription: String? {
        switch self {
        case .route: t("Choose a GPX track or route with at least two valid points.", "Виберіть трек або маршрут GPX із принаймні двома коректними точками.")
        case .document: t("This trip is incomplete or unreadable. Try sharing it again.", "Файл поїздки неповний або пошкоджений. Спробуйте надіслати його знову.")
        case .size: t("Use a GPX up to 12 MB or a Het Leen trip up to 24 MB. Each path can contain up to 60,000 points in 1,000 segments.", "Виберіть GPX до 12 МБ або файл Het Leen до 24 МБ. Кожна траєкторія може містити до 60 000 точок у 1000 сегментах.")
        case .tooManyStops: t("A trip can include up to 100 stops including start and finish.", "Поїздка може містити до 100 зупинок включно зі стартом і фінішем.")
        case .photo: t("Choose a smaller still photo or remove another photo from this trip.", "Виберіть меншу світлину або видаліть інше фото з цієї поїздки.")
        case .stops: t("Give the trip and each stop a name. Place stops at different distances along the route.", "Дайте назву поїздці й кожній зупинці. Розмістіть зупинки на різних відстанях уздовж маршруту.")
        case .version: t("Update Het Leen to open this trip format.", "Оновіть Het Leen, щоб відкрити цей формат поїздки.")
        case .storage: t("Couldn’t save this trip. Check the available storage on your iPhone.", "Не вдалося зберегти поїздку. Перевірте вільне місце на iPhone.")
        }
    }
}

struct TripStop: Identifiable, Sendable, Codable {
    var id: UUID = UUID()
    var title: String
    var note: String = ""
    var meters: Double
    var minutes: Int = 0
    var walk: Track?
    var photo: Data?
    var freeWalk: Bool? = nil

    var isWalk: Bool { walk != nil || freeWalk == true }

    var typeIcon: String {
        if isWalk { return "figure.walk" }
        if photo != nil { return "camera.fill" }
        return "mappin"
    }
}

// Store the planned geometry, never a workout, visited flags, time stamps or
// the parked bike. Rebuild the distance index and checkpoints on every read.
struct Trip: Identifiable, Codable, Sendable {
    var id: UUID
    var title: String
    private(set) var track: Track
    private(set) var stops: [TripStop]
    var departure: Int
    var pace: Int
    var returnBy: Int

    init(id: UUID = UUID(), title: String, track: Track, stops supplied: [TripStop]? = nil,
         departure: Int = 600, pace: Int = 15, returnBy: Int = 1020) throws {
        self.id = id
        self.title = title
        self.departure = departure
        self.pace = pace
        self.returnBy = returnBy
        self.track = track
        var stops: [TripStop]
        if let supplied {
            stops = supplied
        } else {
            // Some GPX files repeat the same waypoint at a segment boundary.
            var distances = Set<Double>()
            stops = track.stops.filter { distances.insert($0.meters).inserted }.map {
                TripStop(title: $0.customTitle ?? $0.junction, meters: $0.meters)
            }
        }
        stops.sort { $0.meters < $1.meters }
        if stops.first?.meters != 0 {
            stops.insert(TripStop(title:t("Start", "Старт"), meters:0), at:0)
        }
        if stops.last?.meters != track.length {
            stops.append(TripStop(title:t("Finish", "Фініш"), meters:track.length))
        }
        self.stops = stops
        try rebuild()
    }

    mutating func update(_ stop: TripStop) throws {
        var next = self
        next.stops.removeAll { $0.id == stop.id }
        next.stops.append(stop)
        try next.rebuild()
        self = next
    }

    mutating func removeStop(_ id: UUID) throws {
        var next = self
        next.stops.removeAll { $0.id == id }
        try next.rebuild()
        self = next
    }

    private mutating func rebuild() throws {
        stops.sort { $0.meters < $1.meters }
        guard track.segments.count <= 1000, track.points.count <= 60_000,
              stops.allSatisfy({ ($0.walk?.segments.count ?? 0) <= 1000 && ($0.walk?.points.count ?? 0) <= 60_000 })
        else { throw TripIssue.size }
        guard stops.count <= 100 else { throw TripIssue.tooManyStops }
        guard (2...100).contains(stops.count), Set(stops.map(\.id)).count == stops.count,
              stops.first?.meters == 0, stops.last?.meters == track.length,
              (0..<1440).contains(departure), (0..<1440).contains(returnBy), (5...50).contains(pace)
        else { throw TripIssue.stops }
        var last = -1.0
        var bytes = 0
        var points = track.points.count
        var marks: [Checkpoint] = []
        for (index, stop) in stops.enumerated() {
            guard stop.meters.isFinite, stop.meters > last, !stop.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  stop.title.count <= 100, stop.note.count <= 2000, (0...720).contains(stop.minutes) else { throw TripIssue.stops }
            last = stop.meters
            bytes += stop.photo?.count ?? 0
            points += stop.walk?.points.count ?? 0
            guard bytes <= 12_000_000 else { throw TripIssue.photo }
            guard points <= 120_000 else { throw TripIssue.size }
            marks.append(Checkpoint(id:index, number:index+1, point:track.at(stop.meters),
                                    meters:stop.meters, customTitle:stop.title))
        }
        track = track.replacingStops(marks)
    }

    func planned(_ point: Checkpoint) -> Int {
        let pauses = stops.prefix(point.id).reduce(0) { $0 + $1.minutes }
        return departure + Int((point.meters * 0.06 / Double(pace)).rounded()) + pauses
    }

    var finish: Int { track.stops.last.map(planned) ?? departure }
    // Arrival at the last checkpoint and the end of a walk there can differ.
    var endOfDay: Int { finish + (stops.last?.minutes ?? 0) }

    private struct PlanFile: Codable {
        var version: Int
        var id: UUID
        var title: String
        var segments: [[Geo]]
        var stops: [StopFile]
        var departure: Int
        var pace: Int
        var returnBy: Int
    }

    private struct StopFile: Codable {
        var id: UUID
        var title: String
        var note: String
        var meters: Double
        var minutes: Int
        var walk: [[Geo]]?
        var photo: Data?
        var freeWalk: Bool?
    }

    func encode(to encoder: Encoder) throws {
        guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, title.count <= 100 else { throw TripIssue.stops }
        let items = stops.map {
            StopFile(id:$0.id, title:$0.title, note:$0.note, meters:$0.meters, minutes:$0.minutes,
                     walk:$0.walk?.segments, photo:$0.photo, freeWalk:$0.freeWalk)
        }
        try PlanFile(version:1, id:id, title:title, segments:track.segments, stops:items,
                     departure:departure, pace:pace, returnBy:returnBy).encode(to:encoder)
    }

    init(from decoder: Decoder) throws {
        let file = try PlanFile(from:decoder)
        guard file.version == 1 else { throw TripIssue.version }
        guard (2...100).contains(file.stops.count),
              !file.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              file.title.count <= 100 else { throw TripIssue.document }
        let route = try Self.path(file.segments)
        guard file.stops.first?.meters == 0, let last = file.stops.last, abs(last.meters - route.length) < 0.01 else {
            throw TripIssue.stops
        }
        var stops = try file.stops.map { item in
            TripStop(id:item.id, title:item.title, note:item.note, meters:item.meters,
                     minutes:item.minutes, walk:try item.walk.map(Self.path), photo:item.photo, freeWalk:item.freeWalk)
        }
        // Distances recomputed on another CPU can differ by a fraction of a millimetre.
        stops[stops.count - 1].meters = route.length
        try self.init(id:file.id, title:file.title, track:route, stops:stops, departure:file.departure,
                      pace:file.pace, returnBy:file.returnBy)
    }

    private static func path(_ segments: [[Geo]]) throws -> Track {
        guard !segments.isEmpty, segments.count <= 1000,
              segments.reduce(0, { $0 + $1.count }) <= 60_000,
              segments.allSatisfy({ segment in
                  !segment.isEmpty && segment.allSatisfy {
                      (-90...90).contains($0.lat) && (-180...180).contains($0.lon)
                  }
              }) else { throw TripIssue.route }
        return try Track(segments:segments)
    }

    func data() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= 24_000_000 else { throw TripIssue.size }
        return data
    }

    static func imported(_ data: Data) throws -> Trip {
        guard data.count <= 24_000_000 else { throw TripIssue.size }
        var trip = try JSONDecoder().decode(Trip.self, from:data)
        trip.id = UUID()  // Opening a friend's revision must never overwrite a local trip.
        for i in trip.stops.indices {
            trip.stops[i].id = UUID()
            if let photo = trip.stops[i].photo { trip.stops[i].photo = try TripPhoto.prepare(photo) }
        }
        try trip.rebuild()
        return trip
    }
}

enum TripPhoto {
    // Downsample before decoding the full source and write pixels into a fresh
    // JPEG. In particular, do not carry EXIF location into the shared plan.
    static func prepare(_ data: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:1280
        ]
        guard data.count <= 32_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to:.image) == true,
              let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { throw TripIssue.photo }
        let result = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString,1,nil) else { throw TripIssue.photo }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality:0.8] as CFDictionary)
        guard CGImageDestinationFinalize(target), result.length <= 2_000_000 else { throw TripIssue.photo }
        return result as Data
    }
}
