import SwiftUI

struct Timeline: View {
    @Environment(Ride.self) var ride
    var live:Bool { ride.active && !ride.previewing }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    VStack(alignment:.leading,spacing:9) {
                        Text(t("RIDE & WALK","ВЕЛОСИПЕДОМ І ПІШКИ")).font(.caption.weight(.heavy)).tracking(1)
                        HStack {
                            Text("Eeklo · Het Leen").font(.system(.title,design:.rounded).bold())
                            Spacer()
                            Image(systemName:"bicycle").font(.title)
                        }
                        Text(t("All times are local to Belgium","Місцевий час у Бельгії")).font(.subheadline)
                    }.padding(20).foregroundStyle(.white).background(Color.pine.gradient,in:RoundedRectangle(cornerRadius:24))
                    Button { ride.panel = .plan } label: {
                        HStack {
                            Label(t("Adjust timing","Змінити час"),systemImage:"slider.horizontal.3")
                            Spacer()
                            Text(clock(ride.plan.departure)+" – "+clock(ride.plan.finish))
                            Image(systemName:"chevron.right").font(.caption.bold())
                        }.font(.subheadline.bold())
                    }.accessibilityIdentifier("editTiming")
                    TimingAssistant()
                    MeetupButton()
                    warnings
                    VStack(spacing:0) {
                        trip(clock(ride.plan.departure-15),"bicycle","Blue-bike",t("Optional bike rental","Прокат за бажанням"))
                        ForEach(Track.loop.stops) { s in
                            stopRow(s)
                            if s.id == 12 {
                                let base = ride.eta(s)
                                if ride.plan.lunchFirst == false { walkRow(base) }
                                if ride.plan.lunch > 0 {
                                    trip(clock(base+ride.plan.lunchOffset),"fork.knife","De Bosserie",duration(ride.plan.lunch),.lunch)
                                }
                                if ride.plan.lunchFirst != false { walkRow(base) }
                            }
                        }
                        trip(clock(finish + 10),"lock.fill",t("Return the bikes","Повернення велосипедів"),"Blue-bike · Eeklo")
                    }
                }.padding(.horizontal,20).padding(.bottom,40)
            }
            .navigationTitle(t("Day plan","План дня"))
            .toolbar { ToolbarItem(placement:.topBarTrailing) {
                Button { ride.panel = .rental } label:{ Image(systemName:"bicycle") }.accessibilityLabel(t("Rental details","Про прокат"))
            } }
        }
    }
    @ViewBuilder func walkRow(_ base:Int) -> some View {
        if ride.plan.walkMinutes > 0 {
            trip(clock(base+ride.plan.walkOffset),"figure.walk","Kabouterpad","1.7 km · "+duration(ride.plan.walkMinutes),.park)
        }
    }
    var finish:Int { live ? ride.eta(Track.loop.stops.last!) : ride.plan.finish }
    @ViewBuilder var warnings: some View {
        let lunch = live ? ride.eta(Track.loop.stops[12]) : ride.plan.planned(Track.loop.stops[12])
        if lunch + ride.plan.lunchOffset >= 830 && ride.plan.lunch > 0 {
            warning(t("Planning a late lunch? Check the kitchen hours at De Bosserie.","Плануєте пізній обід? Перевірте графік роботи кухні De Bosserie."))
        }
        if finish+10 > ride.plan.returnBy {
            warning(t("You may miss your bike return target. Adjust breaks or the return time.","Можете запізнитися з поверненням велосипедів. Змініть тривалість зупинок."))
        }
        if finish > 1020 { warning(t("Check when the park closes. Hours vary by season.","Перевірте час закриття парку. Він залежить від сезону.")) }
    }
    func warning(_ body:String)->some View {
        Label(body,systemImage:"exclamationmark.triangle.fill").font(.footnote.weight(.medium))
            .padding(12).frame(maxWidth:.infinity,alignment:.leading).background(Color.mango.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
    }
    func trip(_ time:String,_ symbol:String,_ name:String,_ sub:String,_ action:Panel = .rental)->some View {
        Button { ride.panel = action } label: {
            row(time,nil,symbol:symbol,name:name,sub:sub)
        }.buttonStyle(.plain)
    }
    func stopRow(_ s: Checkpoint)->some View {
        let stay = ride.plan.stop(s.id)
        let info = km(s.meters) + (stay == 0 ? "" : "  ·  " + duration(stay))
        return Button { ride.panel = .checkpoint(s.id) } label: {
            row(clock(ride.plan.planned(s)),s,symbol:"",name:s.title,sub:info)
        }.buttonStyle(.plain).accessibilityIdentifier("stop\(s.id)")
    }
    func row(_ time:String,_ s:Checkpoint?,symbol:String,name:String,sub:String)->some View {
        HStack(spacing:12) {
            VStack(alignment:.trailing,spacing:4) {
                Text(time).font(.system(.subheadline,design:.rounded).bold()).monospacedDigit()
                if live, let s, ride.workout.arrived[s.id] != nil || ride.progress <= s.meters+35 {
                    Text(clock(ride.eta(s))).font(.caption.bold()).foregroundStyle(Color.accent)
                }
            }.frame(width:49)
            ZStack {
                Rectangle().fill(Color.accent.opacity(0.17)).frame(width:2)
                if let s { NumberBadge(number:s.number,size:32,filled:s.highlight || s.id == 0 || s.id == 14) }
                else {
                    Image(systemName:symbol).font(.system(size:14,weight:.bold)).foregroundStyle(symbol=="figure.walk" ? Color.violet : Color.accent)
                        .frame(width:34,height:34).background(Color(uiColor:.systemBackground),in:Circle())
                }
            }.frame(width:36)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(.body,design:.rounded).weight(.semibold))
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical,11)
            Spacer(minLength:0)
            if let s, ride.visited.contains(s.id) {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.accent)
            } else if let s, s.highlight {
                Photo(key:Picture.key(s.id)).frame(width:46,height:46).clipShape(RoundedRectangle(cornerRadius:12))
            } else { Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary) }
        }.contentShape(Rectangle())
    }
}

struct ScheduleEditor:View {
    @Environment(Ride.self) var ride
    var body: some View {
        @Bindable var ride = ride
        Form {
            Section {
                Stepper(t("Start","Старт")+"  "+clock(ride.plan.departure),value:$ride.plan.departure,in:360...870,step:5)
                Stepper(t("Return by","Повернути до")+"  "+clock(ride.plan.returnBy),value:$ride.plan.returnBy,in:480...1380,step:5)
                Stepper(t("Pace","Темп")+"  \(ride.plan.pace) "+t("km/h","км/год"),value:$ride.plan.pace,in:8...24)
            }
            Section("Het Leen · \(clock(ride.plan.planned(Track.loop.stops[12])))") {
                Picker(t("Order","Порядок"),selection:Binding(get:{ride.plan.lunchFirst != false},set:{ride.plan.lunchFirst = $0})) {
                    Text(t("Walk first","Спочатку пішки")).tag(false)
                    Text(t("Lunch first","Спочатку обід")).tag(true)
                }.pickerStyle(.segmented)
                Toggle(t("Include walk","Додати прогулянку"),isOn:Binding(get:{ride.plan.skipWalk != true},set:{ride.plan.skipWalk = !$0; if $0 && ride.plan.walk == 0 { ride.plan.walk = 60 }}))
                    .accessibilityIdentifier("includeWalk")
                Toggle(t("Include lunch","Додати обід"),isOn:Binding(get:{ride.plan.lunch > 0},set:{ride.plan.lunch = $0 ? 55 : 0}))
                    .accessibilityIdentifier("includeLunch")
                if ride.plan.lunch > 0 {
                Stepper(t("Lunch","Обід")+"  "+duration(ride.plan.lunch),value:$ride.plan.lunch,in:5...120,step:5)
                }
                if ride.plan.skipWalk != true {
                Stepper(t("Walk","Прогулянка")+"  "+duration(ride.plan.walk),value:$ride.plan.walk,in:0...120,step:5)
                }
                LabeledContent(t("Back at 98","Повернення до 98"),value:clock(ride.plan.finish))
                if ride.plan.finish+10 > ride.plan.returnBy {
                    Text(t("Later than your return target.","Пізніше запланованого часу.")).foregroundStyle(Color.mango)
                }
            }
            Section(t("Photo stops","Фотозупинки")) {
                ForEach([3,6,7,9],id:\.self) { i in
                    Stepper(value:Binding(get:{ride.plan.breaks[i, default:0]},set:{ride.plan.breaks[i] = $0}),in:0...45,step:5) {
                        VStack(alignment:.leading) {
                            Text(Track.loop.stops[i].title)
                            Text(clock(ride.plan.planned(Track.loop.stops[i]))+" · "+duration(ride.plan.stop(i)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Button(t("Reset timing","Скинути розклад")) { ride.plan = Plan() }
        }.navigationTitle(t("Ride timing","Час поїздки"))
    }
}

struct Highlights: View {
    @Environment(Ride.self) var ride
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:20) {
                    Text(t("Photo ideas and stops along the loop. The photos show the surrounding area in different seasons.","Фотозупинки на кільці. Знімки показують місцевість у різні пори року."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(Checkpoint.highlights,id:\.self) { i in
                        let s = Track.loop.stops[i]
                        Button { ride.panel = .checkpoint(i) } label:{
                            Photo(key:Picture.key(i)).frame(height:213)
                                .overlay(LinearGradient(colors:[.clear,.black.opacity(0.78)],startPoint:.center,endPoint:.bottom))
                                .overlay(alignment:.topLeading) {
                                    NumberBadge(number:s.number,size:37).padding(14)
                                }
                                .overlay(alignment:.bottomLeading) {
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(s.title).font(.system(.title2,design:.rounded).bold())
                                        Label(clock(ride.plan.planned(s))+"  ·  "+km(s.meters),systemImage:i == 12 ? "figure.walk" : "camera.fill")
                                            .font(.subheadline.bold())
                                    }.padding(17).foregroundStyle(.white)
                                }.clipShape(RoundedRectangle(cornerRadius:24))
                        }.buttonStyle(.plain).accessibilityIdentifier("high\(i)")
                    }
                    Button { ride.panel = .lunch } label:{ Label(t("Where to eat","Де поїсти"),systemImage:"fork.knife") }.buttonStyle(Primary())
                    Button { ride.panel = .park } label:{ Label(t("Walk guide","Гід прогулянкою"),systemImage:"figure.walk") }.buttonStyle(Primary(secondary:true))
                    Button(t("Photo credits","Автори світлин")) { ride.panel = .sources }
                }.padding(.horizontal,20).padding(.bottom,36)
            }.navigationTitle(t("Highlights","Цікаві місця"))
        }
    }
}
