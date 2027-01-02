import Foundation

/// A named point in the bundled OpenStreetMap packs. These coordinates
/// describe centres, not municipal boundaries or stops on the route.
struct Settlement: Decodable, Equatable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case city, town, village, hamlet

        var radius: Double {
            switch self {
            case .city: 5_000
            case .town: 4_000
            case .village: 3_200
            case .hamlet: 850
            }
        }
    }

    let name: String
    let kind: Kind
    let lat: Double
    let lon: Double
    var center: Geo { Geo(lat,lon) }

    static let bundled: [Settlement] = {
        guard let data = try? Data(contentsOf:resource("Places.json")),
              let places = try? JSONDecoder().decode([Settlement].self,from:data) else { return [] }
        return places
    }()

    /// Only switch when the new centre is appreciably closer. Small GPS
    /// fluctuations at a midpoint shouldn't keep changing the displayed name.
    static func near(_ point:Geo?,keeping previous:Settlement? = nil) -> Settlement? {
        guard let point else { return nil }
        var best: Settlement?
        var limit = Double.infinity
        for place in bundled where abs(place.lat-point.lat) < 0.05 && abs(place.lon-point.lon) < 0.09 {
            let distance = point.meters(to:place.center)
            let margin = place == previous ? 150.0 : 0
            guard distance <= place.kind.radius + margin, distance - margin < limit else { continue }
            best = place
            limit = distance - margin
        }
        return best
    }
}
