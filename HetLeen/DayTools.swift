import SwiftUI
import CoreImage.CIFilterBuiltins

struct TimeChange: Identifiable {
    enum Kind { case lunch, photo(Int) }
    var kind: Kind
    var before, after: Int
    var title: String {
        switch kind {
        case .lunch: t("Lunch","Обід")
        case let .photo(i): Track.loop.stops[i].title
        }
    }
    var id: String { title }
}

struct TimeProposal {
    let estimatedReturn: Int
    let target: Int
    var changes: [TimeChange] = []
    var revisedReturn: Int { estimatedReturn - changes.reduce(0) { $0 + $1.before - $1.after } }

    init(plan:Plan, estimatedReturn:Int, progress:Double, completed:Set<Int>, lunchAfterWalk:Bool = false) {
        self.estimatedReturn = estimatedReturn
        self.target = plan.returnBy
        var remaining = estimatedReturn - target
        guard remaining > 0 else { return }
        // Do not edit elapsed stops or take time from a walking excursion.
        func ahead(_ id:Int) -> Bool {
            Track.loop.stops[id].meters > progress + 45 && !completed.contains(id)
        }
        if (ahead(12) || lunchAfterWalk), plan.lunch > 30 {
            let trim = min(remaining, min(10,plan.lunch - 30))
            changes.append(TimeChange(kind:.lunch,before:plan.lunch,after:plan.lunch-trim))
            remaining -= trim
        }
        for i in [9,7,6,3] where remaining > 0 && ahead(i) && plan.stop(i) > 0 {
            let trim = min(remaining,plan.stop(i))
            changes.append(TimeChange(kind:.photo(i),before:plan.stop(i),after:plan.stop(i)-trim))
            remaining -= trim
        }
    }

    func adjusted(_ plan:Plan) -> Plan {
        var result = plan
        for change in changes {
            switch change.kind {
            case .lunch: result.lunch = change.after
            case .photo(let id): result.breaks[id] = change.after
            }
        }
        return result
    }
}

struct Meeting {
    let title:String
    let point:Geo
    let time:Int
    let groupSize:Int
    let custom:Bool
    var link:URL {
        var parts = URLComponents(string:"https://maps.apple.com/")!
        parts.queryItems = [URLQueryItem(name:"ll",value:"\(point.lat),\(point.lon)"),
                            URLQueryItem(name:"q",value:title)]
        return parts.url!
    }
    var invitation:String {
        let zone = custom ? t("route time","час маршруту") : t("Belgium time","за часом Бельгії")
        return t("Let’s meet at ","Зустріньмося біля ") + title + " · " + clock(time) + " (\(zone))\n" + link.absoluteString
    }
}

@MainActor @Observable final class RideStrategy {
    var meeting: Meeting?
    var previous: Plan?
    var applied: Plan?
    func clear() { meeting = nil; previous = nil; applied = nil }
    func adjust(_ ride:Ride) {
        let change = ride.proposal
        guard ride.trip == nil, !change.changes.isEmpty else { return }
        previous = ride.plan
        ride.plan = change.adjusted(ride.plan)
        applied = ride.plan
    }
    func undo(_ ride:Ride) {
        if let previous, applied == ride.plan { ride.plan = previous }
        previous = nil
        applied = nil
    }
}


extension Ride {
    var lunchPendingDuringWalk: Bool {
        trip == nil && walkStopID == 12 && (mode == .walking || restoredWalking) &&
        plan.lunchFirst == false && plan.lunch > 0 && workout.arrived[12] != nil
    }
    var proposal: TimeProposal {
        let live = active && !previewing
        let returning = live ? eta(Track.loop.stops.last!) + 10 : plan.finish + 10
        return TimeProposal(plan: plan,estimatedReturn:returning,progress:live ? progress : 0,
                            completed:live ? Set(workout.arrived.keys) : [],
                            lunchAfterWalk:live && lunchPendingDuringWalk)
    }
}

struct TimingAssistant: View {
    @Environment(Ride.self) var ride
    var body: some View {
        let change = ride.proposal
        let undo = ride.strategy.applied == ride.plan
        if !change.changes.isEmpty || undo {
            VStack(alignment:.leading,spacing:13) {
                Label(undo ? t("Timing updated","Час оновлено") : t("Make up time","Надолужити час"),
                      systemImage:undo ? "checkmark.circle.fill" : "clock.arrow.2.circlepath")
                    .font(.headline).foregroundStyle(Color.accent)
                HStack(alignment:.firstTextBaseline) {
                    Text(clock(change.estimatedReturn)).strikethrough(!change.changes.isEmpty).foregroundStyle(.secondary)
                    if !change.changes.isEmpty {
                        Image(systemName:"arrow.right").font(.body)
                        Text(clock(change.revisedReturn)).foregroundStyle(Color.accent)
                    }
                    Spacer()
                    Text(t("Bike return","Повернення")).font(.subheadline)
                }.font(.system(.title2,design:.rounded).bold()).monospacedDigit()
                ForEach(change.changes) { item in
                    HStack {
                        Text(item.title)
                        Spacer()
                        Text(duration(item.before) + " → " + (item.after == 0 ? t("Skip","Пропустити") : duration(item.after)))
                            .fontWeight(.semibold)
                    }.font(.subheadline)
                }
                if !change.changes.isEmpty {
                    Text(t("Your walk stays in the plan. Return target ","Прогулянка залишається в плані. Повернення до ") + clock(change.target))
                        .foregroundStyle(.secondary).font(.footnote)
                    Button(t("Apply changes","Застосувати")) { withAnimation(.snappy) { ride.strategy.adjust(ride) } }
                        .buttonStyle(Primary()).accessibilityIdentifier("applyTiming")
                }
                if undo {
                    Button(t("Undo changes","Скасувати зміни")) { withAnimation(.snappy) { ride.strategy.undo(ride) } }
                        .font(.subheadline.bold()).accessibilityIdentifier("undoTiming")
                }
            }.padding(17).background(Color.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:21))
        }
    }
}

struct MeetupButton:View {
    @Environment(Ride.self) var ride
    var body: some View {
        Button { ride.panel = .meetup } label: {
            HStack {
                Image(systemName:"person.2.fill")
                if let meeting = ride.strategy.meeting {
                    Text(meeting.title).lineLimit(1)
                    Spacer()
                    Text(clock(meeting.time)).monospacedDigit()
                } else {
                    Text(t("Ride together","Поїхали разом"))
                    Spacer()
                    Text(t("Choose a meetup","Місце зустрічі")).fontWeight(.regular)
                }
                Image(systemName:"chevron.right").font(.caption.bold())
            }.font(.subheadline.bold()).padding(14)
                .background(Color.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:17))
        }.accessibilityIdentifier("meetupPlan")
    }
}

struct MeetupView: View {
    @Environment(Ride.self) private var ride
    @State private var selection = 0
    @State private var count = 3
    @State private var offset = 0
    @State private var invite: Meeting?
    @State private var code: UIImage?
    private var point: Checkpoint { ride.track.stops[ride.track.stops.indices.contains(selection) ? selection : 0] }
    private var time: Int { max(0,ride.eta(point)+offset) }
    private func create() {
        let meeting = Meeting(title:point.title,point:point.point,time:time,groupSize:count,custom:ride.trip != nil)
        ride.strategy.meeting = meeting
        generateExisting(meeting)
        withAnimation(.snappy) { invite = meeting }
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if let invite {
                    HStack {
                        Label(t("Meeting point","Місце зустрічі"),systemImage:"person.2.fill")
                        Spacer()
                        Text("\(invite.groupSize) " + t("riders","учасн."))
                    }.foregroundStyle(Color.accent).font(.subheadline.bold())
                    Text(invite.title).font(.system(.largeTitle,design:.rounded).bold())
                    Text(clock(invite.time) + " · " + (invite.custom ? t("Route time","Час маршруту") : t("Belgium time","Час Бельгії")))
                        .font(.title3.weight(.medium))
                    if let code {
                        Image(uiImage:code).interpolation(.none).resizable().scaledToFit().frame(width:185,height:185)
                            .padding(24).background(.white,in:RoundedRectangle(cornerRadius:24))
                            .frame(maxWidth:.infinity).accessibilityLabel(t("QR code for Apple Maps","QR-код для Apple Maps"))
                    }
                    Text(t("Scan for the pin in Apple Maps. Share the invite for the time and location. Your live position stays private.","Код відкриває місце в Apple Maps. Поділіться запрошенням із часом і місцем. Ваша геолокація не передається."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    ShareLink(item:invite.invitation) { Label(t("Share invitation","Поділитися"),systemImage:"square.and.arrow.up") }
                        .buttonStyle(Primary())
                    Button(t("Change meetup","Змінити зустріч")) { self.invite = nil }
                        .frame(maxWidth:.infinity)
                    Button(t("End meetup","Завершити зустріч"),role:.destructive) { ride.strategy.meeting = nil; ride.panel = nil }
                        .frame(maxWidth:.infinity)
                } else {
                    if ride.trip == nil, point.highlight || point.id == 0 {
                        Photo(key:Picture.key(point.id)).frame(height:166).clipShape(RoundedRectangle(cornerRadius:22))
                    }
                    Text(t("Meet along the route","Зустріч на маршруті")).font(.system(.title2,design:.rounded).bold())
                    Picker(t("Meeting point","Місце"),selection:$selection) {
                        ForEach(ride.track.stops) { s in Text(s.title).tag(s.id) }
                    }.pickerStyle(.menu).frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("meetPoint")
                    Divider()
                    Stepper(t("Riders","Учасників") + "  ·  \(count)",value:$count,in:2...20)
                    Stepper(t("Meet at ","Зустріч о ") + clock(time),value:$offset,in:-min(60,ride.eta(point))...120,step:5)
                    Text(t("Times follow the day plan until you create an invitation. This meetup lasts for the current session.","Час за планом дня до створення запрошення. Зустріч активна протягом цього сеансу."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button { create() } label: { Label(t("Create invitation","Створити запрошення"),systemImage:"qrcode") }
                        .buttonStyle(Primary()).accessibilityIdentifier("createMeetup")
                }
            }.padding(22)
        }
        .navigationTitle(t("Ride together","Поїхали разом"))
        .onAppear {
            if let m = ride.strategy.meeting {
                invite = m; count = m.groupSize
                selection = ride.track.stops.first(where:{$0.title == m.title && $0.point == m.point})?.id ?? 0
                offset = max(-min(60,ride.eta(point)), min(120, m.time - ride.eta(point)))
                generateExisting(m)
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("reviewMeeting"))) { note in
            if let value = note.object as? Int { withAnimation { selection = value } } else { create() }
        }
        #endif
    }
    private func generateExisting(_ meeting: Meeting) {
        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(meeting.link.absoluteString.utf8)
        if let result = qr.outputImage?.transformed(by:CGAffineTransform(scaleX:7,y:7)),
           let bitmap = CIContext().createCGImage(result,from:result.extent) { code = UIImage(cgImage:bitmap) }
    }
}
