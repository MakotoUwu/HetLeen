import SwiftUI

struct RecapStats: View {
    let saved: SavedRide
    let summary: RideSummary?
    private var elapsed: TimeInterval { max(saved.moving,saved.end.timeIntervalSince(saved.date)) }
    private var timeOnFoot: TimeInterval { summary?.walking ?? 0 }
    private var timeAtRest: TimeInterval { summary?.stopped ?? 0 }
    private var remaining: TimeInterval { max(0,elapsed-saved.moving-timeOnFoot-timeAtRest) }
    private var average: String {
        saved.moving > 0 ? String(format:"%.1f",saved.distance * 3.6 / saved.moving) + t(" km/h"," км/год") : "—"
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:10) {
                if !saved.walkingOnly {
                    metric(t("Cycled","Велосипедом"),"bicycle",distanceText(saved.distance),.accent)
                }
                if let distance = saved.walkingDistance, distance > 0 {
                    metric(t("Walked","Пішки"),"figure.walk",distanceText(distance),.violet)
                } else {
                    metric(t("Average","Середня"),"speedometer",average,.secondary)
                }
                if let summary {
                    metric(t("Stops","Зупинки"),"pause.circle",String(summary.stops.count),.orange)
                } else {
                    metric(t("Ascent","Підйом"),"mountain.2",distanceText(saved.gain),.secondary)
                }
            }
            VStack(alignment:.leading,spacing:12) {
                HStack(alignment:.firstTextBaseline) {
                    Text(t("Total time","Увесь час")).font(.headline)
                    Spacer()
                    Text(recapTime(elapsed)).font(.system(.title3,design:.rounded).bold()).monospacedDigit()
                }
                GeometryReader { geo in
                    let scale = geo.size.width / max(elapsed,saved.moving+timeOnFoot+timeAtRest,1)
                    HStack(spacing:0) {
                        Rectangle().fill(Color.accent).frame(width:scale*saved.moving)
                        Rectangle().fill(Color.violet).frame(width:scale*timeOnFoot)
                        Rectangle().fill(Color.orange).frame(width:scale*timeAtRest)
                        Rectangle().fill(Color.secondary.opacity(0.22))
                    }.clipShape(Capsule())
                }.frame(height:10).accessibilityHidden(true)
                if !saved.walkingOnly { segment(t("Cycling","Їзда"),saved.moving,.accent) }
                if timeOnFoot > 0 { segment(t("Walking","Ходьба"),timeOnFoot,.violet) }
                if timeAtRest > 0 { segment(t("At stops","На зупинках"),timeAtRest,.orange) }
                if remaining >= 1 { segment(t("Other time","Інший час"),remaining,.secondary.opacity(0.42)) }
                if summary != nil {
                    Divider()
                    Text(t("Stops need 90 seconds of steady GPS at one spot. Other time includes short rests, manual pauses and gaps in GPS.",
                           "Зупинка — щонайменше 90 секунд стабільного GPS в одному місці. Інший час включає короткі зупинки, паузи та перерви GPS."))
                        .foregroundStyle(.secondary).font(.footnote).fixedSize(horizontal:false,vertical:true)
                } else if saved.walkGPX != nil {
                    Text(t("This older recording includes walking in other time.",
                           "У цьому ранньому записі час прогулянки входить до іншого часу."))
                        .foregroundStyle(.secondary).font(.footnote)
                }
            }.padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:21))
            HStack(spacing:10) {
                if !saved.walkingOnly && (saved.walkingDistance ?? 0) > 0 {
                    Label(average,systemImage:"speedometer")
                        .accessibilityLabel(t("Cycling average ","Середня швидкість ")+average)
                }
                if !saved.walkingOnly {
                    Label(distanceText(saved.gain),systemImage:"mountain.2")
                        .accessibilityLabel(t("Ascent ","Підйом ")+distanceText(saved.gain))
                }
                Spacer(minLength:0)
                Text("\(saved.date,style:.time) – \(saved.end,style:.time)")
            }.font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.73)
        }
    }
    private func metric(_ label:String,_ icon:String,_ value:String,_ color:Color) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Label(label,systemImage:icon).font(.subheadline.weight(.medium)).foregroundStyle(color)
            Text(value).font(.system(.title2,design:.rounded).bold()).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading).lineLimit(1).minimumScaleFactor(0.62)
            .accessibilityElement(children:.combine)
    }
    private func segment(_ label:String,_ time:TimeInterval,_ color:Color) -> some View {
        HStack(spacing:9) {
            Circle().fill(color).frame(width:9,height:9)
            Text(label)
            Spacer()
            Text(recapTime(time)).fontWeight(.semibold).monospacedDigit()
        }.font(.subheadline).accessibilityElement(children:.combine)
    }
}
