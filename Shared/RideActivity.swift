import ActivityKit
import SwiftUI

struct RideActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var mode: String
        var icon: String
        var destination: String
        var distance: String
        var detail: String
        var paused: Bool
    }
}

/// The same layout is used by the widget and its in-app preview.
struct RideBanner: View {
    var state: RideActivity.ContentState
    var stale = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: stale ? "clock.badge.exclamationmark" : state.icon)
                .font(.title2.bold()).frame(width: 48, height: 48)
                .foregroundStyle(Color(red:0.05,green:0.22,blue:0.19))
                .background(.mint, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(stale ? "Het Leen" : state.mode).font(.caption.bold()).foregroundStyle(.mint)
                Text(state.destination).font(.headline).lineLimit(1)
                Text(stale ? (Bundle.main.preferredLocalizations.first == "uk" ? "Відкрийте застосунок для оновлення" : "Open the app for an update") : state.detail)
                    .font(.caption).foregroundStyle(.white.opacity(0.78)).lineLimit(2)
            }
            Spacer(minLength: 0)
            if !stale { Text(state.distance).monospacedDigit().font(.headline.bold()).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .foregroundStyle(.white).padding(16).background(Color(red:0.03,green:0.19,blue:0.155))
    }
}
