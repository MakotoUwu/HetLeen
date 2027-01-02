import SwiftUI
import MapKit

struct Picture: Decodable,Identifiable {
    var id:String, title:String, author:String, license:String, source:String, licenseURL:String, changes:String
    static let all = (try? JSONDecoder().decode([Picture].self,from:Data(contentsOf:resource("Photos.json")))) ?? []
    static func lookup(_ key:String)->String? { all.contains(where:{$0.id==key}) ? key+".jpg" : nil }
    static func key(_ i:Int)->String {
        switch i {
        case 0,14: "park"
        case 3,4: "forest"
        case 6: "lieve"
        case 7: "bridge"
        case 9,10: "canal"
        default: "park"
        }
    }
}

enum ParkLandmark: Hashable {
    case tower, pond, arboretum
    var name: String {
        switch self {
        case .tower: t("Lookout tower","Оглядова вежа")
        case .pond: t("Pond","Ставок")
        case .arboretum: t("Arboretum","Дендропарк")
        }
    }
}

enum ParkData {
    struct Place {
        let name:String,point:Geo,icon:String,color:Color,kind:Panel
    }
    static let approach = try! GPX.read(Data(contentsOf:resource("Spoorwegpad.gpx")))
    static let rental = Geo(51.1809193,3.5747986)
    static let center = Geo(51.16699,3.57530)
    static let walk = try? GPX.read(Data(contentsOf:resource("Walk.gpx")))
    static let pois = [
        Place(name:ParkLandmark.tower.name,point:Geo(51.1667203,3.572399),icon:"binoculars.fill",color:.mango,kind:.landmark(.tower)),
        Place(name:ParkLandmark.pond.name,point:Geo(51.1660586,3.5777718),icon:"camera.fill",color:.mango,kind:.landmark(.pond)),
        Place(name:ParkLandmark.arboretum.name,point:Geo(51.1691904,3.5756918),icon:"leaf.fill",color:.pine,kind:.landmark(.arboretum)),
        Place(name:"De Bosserie",point:Geo(51.1665424,3.573474),icon:"fork.knife",color:.violet,kind:.lunch),
        Place(name:t("Bike racks","Велопарковка"),point:Geo(51.1672983,3.5734977),icon:"bicycle",color:.sea,kind:.checkpoint(12))
    ]
}

enum Web {
    static let route = "https://www.routen.be/het-leen-fietsroute"
    static let park = "https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/praktisch/openingsuren-en-toegang.html"
    static let menu = "https://www.debosserie.be/menu"
    static let contact = "https://www.debosserie.be/contact"
    static let backup = "https://brasserie-middenstandshuis.be/"
    static let bike = "https://blue-bike.be/en/help/"
    static let parkMap = "https://dms.oost-vlaanderen.be/download/8c83ff9e-8196-45a1-a92a-257f514e7faf/plattegrond%20Het%20Leen%20basiskaart.pdf"
    static let paths = "https://dms.oost-vlaanderen.be/download/4c33d92f-6850-49f3-8913-74ad857e7f46/het-leen-kabouterpad-routeyou.pdf"
}
struct ActionLink: View {
    let name:String, url:String
    var icon = "arrow.up.right.square"
    init(_ name:String,_ url:String,_ icon:String = "arrow.up.right.square") { self.name=name;self.url=url;self.icon=icon }
    var body: some View {
        if let destination = URL(string:url) {
            Link(destination:destination) { Label(name,systemImage:icon).font(.subheadline.bold()).frame(minHeight:34) }
        }
    }
}

extension Checkpoint {
    var notes:String {
        switch id {
        case 0: t("Start the loop here. Follow the green signs toward 62, then 88. If Gentsesteenweg is closed, follow the signs via Spoorwegpad and the car park.", "Звідси їдьте за зеленими вказівниками на 62, потім 88. Якщо на Gentsesteenweg тривають роботи, дотримуйтеся об’їзду через Spoorwegpad і парковку.")
        case 3,4: t("Between 5 and 11, look for the entrance to Kwadenbos, also called Bellebargiebos. Leave the bikes at a permitted spot and walk a little way under the oaks. Use the tree trunks to frame a portrait.", "Між 5 і 11 знайдіть вхід до Kwadenbos, також відомого як Bellebargiebos. Залиште велосипеди в дозволеному місці й прогуляйтеся між дубами. Зробіть спільне фото на алеї.")
        case 6: t("The old waterway once linked Ghent to the sea. Look along the towpath for reflections of the rows of trees. Save your group portrait for the bridge ahead.", "Старий канал колись з’єднував Гент із морем. Пошукайте віддзеркалення дерев біля води, а спільне фото зробіть біля мосту.")
        case 7: t("Look for the bridge about 100 m before 13. Step off the towpath. Try a photo looking along the narrow canal, with the bridge and your bikes in the foreground. Keep the crossing clear.", "Міст приблизно за 100 м до вузла 13. Зійдіть із велодоріжки. Сфотографуйте канал із мостом та велосипедами на передньому плані. Не перекривайте проїзд.")
        case 9,10: t("At Stoktevijver the small Lieve meets a much wider canal. Follow 59 → 56 → 54 for an open stretch beside the poplars. Pull over away from the water for a wide shot.", "Біля Stoktevijver канал Ліве зустрічається з широким каналом. Їдьте 59 → 56 → 54 вздовж тополь. Для панорами зупиніться осторонь води.")
        case 11: t("Follow the central road into Het Leen. On weekends and public holidays this is the only road in the park open to bicycles.", "В’їжджайте до Het Leen центральною дорогою. На вихідні та свята лише вона відкрита для велосипедів.")
        case 12: t("Lock your bike by the visitor centre. If you rented a Blue-bike, pause the rental in the app. Order lunch first, then try the short loop past the tower, ponds and arboretum.", "Замкніть велосипед біля центру. Якщо користуєтесь Blue-bike, призупиніть оренду в застосунку. Спочатку замовте обід, потім рушайте до вежі, ставків і дендропарку.")
        case 13: t("Leave via the central avenue. If Gentsesteenweg is closed, follow the posted diversion via Spoorwegpad back to Blue-bike.", "Виїжджайте центральною алеєю. Якщо Gentsesteenweg перекрито, дотримуйтеся об’їзду через Spoorwegpad до Blue-bike.")
        case 14: t("The loop ends here. If you rented a Blue-bike, ride back to Koningin Astridplein 1. End the rental and check the confirmation.", "Коло завершено. Якщо користуєтесь Blue-bike, поверніться на Koningin Astridplein 1. Завершіть оренду та перевірте підтвердження.")
        default: t("Check the next green junction sign and stay on the highlighted track. Watch for traffic when crossing roads.", "Звірте номер на зеленому вказівнику з виділеним треком. Будьте уважні на перехрестях.")
        }
    }
}
struct GalleryPhoto: View {
    let key:String
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            Photo(key:key).frame(height:215).clipShape(RoundedRectangle(cornerRadius:22))
                .overlay(alignment:.bottomTrailing) {
                    Image(systemName:"arrow.up.left.and.arrow.down.right").font(.subheadline.bold()).padding(10)
                        .background(.ultraThinMaterial,in:.circle).padding(10)
                }
        }.buttonStyle(.plain).accessibilityLabel(t("Enlarge photo","Збільшити фото"))
        .fullScreenCover(isPresented:$open) {
            ZStack(alignment:.topTrailing) {
                Color.black.ignoresSafeArea()
                VStack {
                    Spacer()
                    if let image = UIImage(contentsOfFile:resource(key+".jpg").path) { Image(uiImage:image).resizable().scaledToFit() }
                    Spacer()
                    if let p = Picture.all.first(where:{$0.id == key}) {
                        Link(p.title + " · " + p.author + " · " + p.license,destination:URL(string:p.source)!)
                            .font(.footnote).foregroundStyle(.white).padding()
                    }
                }
                Button { open = false } label:{ Disk(symbol:"xmark",label:t("Close","Закрити")) }.padding()
            }
        }
    }
}

struct StopSheet: View {
    @Environment(Ride.self) var ride
    let stop: Checkpoint
    var body: some View {
        let id = stop.id
        let visited = ride.visited.contains(id)
        let schedule = ride.schedule
        let time = schedule.time(stop)
        let status = schedule.status(stop)
        let passed = schedule.passed(stop)
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                if stop.highlight || [4,10].contains(id) { GalleryPhoto(key:Picture.key(id)) }
                HStack {
                    NumberBadge(number:stop.number,size:40,filled:true)
                    Text(stop.title).font(.system(.title2,design:.rounded).bold())
                    Spacer()
                    if stop.highlight { Image(systemName:"star.fill").foregroundStyle(.orange) }
                }
                HStack {
                    metric(status,time)
                    if schedule.live && id != 0 {
                        metric(t("Initial ETA","На старті"),clock(schedule.baseline(stop)))
                    }
                    metric(t("From start","Від старту"),km(stop.meters))
                    metric(t("Left","Залишок"),km(ride.track.length-stop.meters))
                }
                if schedule.live, id > 0, ride.workout.arrived[id] == nil, !passed {
                    Label(schedule.paceLabel,systemImage:"speedometer")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.accent)
                }
                Text(stop.notes).lineSpacing(4)
                NearbyPlaces(point:stop.point)
                if id == 12 {
                    Button { ride.showWalkRoute(at:12) } label:{ Label(t("Open walking map","Пішохідна карта"),systemImage:"figure.walk") }
                        .buttonStyle(Primary()).accessibilityIdentifier("walkHere")
                    NavigationLink { Lunch() } label: { Label(t("Lunch at De Bosserie","Обід у De Bosserie"),systemImage:"fork.knife") }
                    NavigationLink { ParkGuide() } label: { Label(t("Tower, ponds & arboretum","Вежа, ставки й дендропарк"),systemImage:"tree") }
                }
                if id == 0 || id == 14 {
                    NavigationLink { Rental() } label:{ Label(t("Bike rental","Прокат"),systemImage:"bicycle") }
                }
                if id < 14 {
                    let next = Track.loop.stops[id+1]
                    HStack {
                        Text(t("Next junction","Далі")).font(.headline)
                        NumberBadge(number:next.number,size:28)
                        Spacer()
                        VStack(alignment:.trailing,spacing:2) {
                            Text(distanceText(next.meters-stop.meters))
                            if schedule.live {
                                Text(schedule.status(next) + " " + schedule.time(next))
                                    .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Color.accent)
                            }
                        }
                    }.padding().background(Color.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:16))
                }
                if stop.highlight {
                    NavigationLink { ScheduleEditor() } label:{
                        Label(t("Stop time · ","Тривалість · ") + duration(ride.plan.stop(id)),systemImage:"clock")
                    }
                }
                let pin = "https://maps.apple.com/?ll=\(stop.point.lat),\(stop.point.lon)&q=\(stop.point.lat),\(stop.point.lon)"
                let timing = passed ? "" : " · " + status + " " + time + " · " + t("Belgium time","за часом Бельгії")
                ShareLink(item:stop.title + timing + "\n" + pin) {
                    Label(passed ? t("Share pin","Поділитися місцем") : t("Share pin and time","Поділитися місцем і часом"),systemImage:"square.and.arrow.up")
                }.accessibilityIdentifier("meetup")
                Button {
                    if id == 12, ride.includesParkWalk { ride.showWalkRoute(at:id) }
                    else { ride.showOnMap(stop.point) }
                } label:{
                    Label(t("Show on map","На карті"),systemImage:"map.fill")
                }.buttonStyle(Primary(secondary:true))
                Button {
                    if visited { ride.visited.remove(id) } else { ride.visited.insert(id) }
                } label: {
                    Label(visited ? t("Visited · Undo","Відвідано · Скасувати") : t("Mark as visited","Позначити відвіданим"),
                          systemImage:visited ? "checkmark.circle.fill" : "circle")
                }.accessibilityIdentifier("visit")
                ActionLink(t("Open in Apple Maps","Відкрити в Картах Apple"),"https://maps.apple.com/?daddr=\(stop.point.lat),\(stop.point.lon)")
            }.padding(.horizontal,20).padding(.bottom,32)
        }.navigationTitle(stop.junction)
    }
    func metric(_ title:String,_ value:String)->some View {
        VStack(alignment:.leading) {
            Text(title).foregroundStyle(.secondary).font(.caption)
            Text(value).font(.subheadline.bold()).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct ParkGuide: View {
    @Environment(Ride.self) var ride
    var landmark: ParkLandmark? = nil
    var body: some View {
        ScrollViewReader { scroll in
            routeGuide.onAppear {
                if let landmark, landmark != .tower { scroll.scrollTo(landmark,anchor:.top) }
            }
        }.navigationTitle(landmark?.name ?? t("Forest walk","Лісова прогулянка"))
    }
    private var routeGuide: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                GalleryPhoto(key:"tower").id(ParkLandmark.tower)
                Text("Kabouterpad · 1.7 km").font(.title2.bold())
                Text(t("Allow about an hour with photo stops. On weekends and public holidays, keep bikes on the central road. Check park hours and tower access before you visit.", "На прогулянку з фотозупинками відведіть близько години. У вихідні та свята велосипедом можна їхати лише центральною дорогою. Перед візитом перевірте години роботи парку й доступ до вежі."))
                Button { ride.showWalkRoute(at:12) } label: { Label(t("Show walk","Карта прогулянки"),systemImage:"figure.walk") }.buttonStyle(Primary())
                if !ride.previewing {
                    Button { ride.panel = .parking } label: {
                        Label(ride.canSaveBike ? t("Save bike position here","Зберегти місце велосипеда") : t("Locate me for parking","Визначити місце стоянки"),systemImage:"bicycle")
                    }
                    if ride.bike != nil {
                        Button { ride.findBike() } label:{ Label(t("Find parked bikes","Знайти велосипеди"),systemImage:"mappin.circle.fill") }
                    }
                }
                step(1,t("Tower & visitor centre","Вежа й центр"),t("Cycling 57 is walking 10. Walk southwest along the avenue to the tower opposite the visitor centre. Only climb if access is open.", "Велосипедний 57 відповідає пішому 10. Ідіть алеєю на південний захід до вежі навпроти центру. Піднімайтеся лише якщо відчинено."))
                step(2,t("Turn at walking 11","Поворот на пішому 11"),t("Turn left by the red gnome. Pass the little pond on your left. Turn left at the end, then follow markers 4–7 beside the long pond.", "Поверніть ліворуч біля червоного гнома. Малий ставок залишається ліворуч. У кінці знову ліворуч, потім за позначками 4–7 біля довгого ставка."))
                    .id(ParkLandmark.pond)
                GalleryPhoto(key:"pond")
                step(3,t("Arboretum & return","Дендропарк і повернення"),t("After 8, cross the central avenue to the arboretum. Follow 9–10 through the winding paths and turn right on the avenue to return. Look for red maple stems against the evergreens.", "Після 8 перейдіть центральну алею до дендропарку. Ідіть за 9–10 звивистими стежками та поверніть праворуч на алею до велосипедів. Шукайте червоні пагони клена серед вічнозелених рослин."))
                    .id(ParkLandmark.arboretum)
                Text(t("The purple line follows mapped paths matched to the park guide. Follow signs and the official sheet if they differ.", "Фіолетова лінія проходить нанесеними стежками за схемою парку. При розбіжностях керуйтеся вказівниками та офіційною схемою.")).font(.footnote).foregroundStyle(.secondary)
                Text(t("Online resources","Онлайн-ресурси")).font(.headline)
                ActionLink(t("Official walk sheet","Офіційна схема прогулянки"),Web.paths)
                    .accessibilityIdentifier("walkSheetLink")
                ActionLink(t("Full park map","Повна карта парку"),Web.parkMap)
                    .accessibilityIdentifier("parkMapLink")
                ActionLink(t("Check park access","Доступ до парку"),Web.park)
            }.padding(20)
        }
    }
    func step(_ n:Int,_ title:String,_ caption:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            Label(title,systemImage:"\(n).circle.fill").font(.headline).foregroundStyle(Color.accent)
            Text(caption).lineSpacing(3)
        }
    }
}
struct Lunch: View {
    @Environment(Ride.self) var ride
    var body: some View {
        List {
            Section("De Bosserie · 57") {
                Text(t("Lunch by the park entrance","Обід біля входу в парк")).font(.title2.bold())
                Text(t("You’ll find De Bosserie near the bike racks at Gentsesteenweg 80F. Check the kitchen hours for your visit before deciding whether to eat or walk first.", "De Bosserie розташована біля велопарковки за адресою Gentsesteenweg 80F. Перевірте графік роботи кухні, щоб вирішити, з чого почати — з обіду чи прогулянки."))
                ActionLink(t("Menu","Меню"),Web.menu)
                ActionLink(t("Opening hours & contact","Години роботи й контакти"),Web.contact)
                Button(t("Show lunch on map","Обід на карті")) { ride.showOnMap(ParkData.pois[3].point,walk:true) }
                    .accessibilityIdentifier("showLunch")
            }
            Section(t("If running late","Якщо запізнюєтесь")) {
                Text(t("Pack sandwiches and a flask. For a hot meal after returning the bikes try Brasserie Middenstandshuis, Markt 2, Eeklo. Call ahead to check the kitchen is open.", "Візьміть бутерброди й термос. Після повернення велосипедів можна зайти в Brasserie Middenstandshuis, Markt 2, Екло. Заздалегідь уточніть час роботи кухні."))
                ActionLink("Brasserie Middenstandshuis",Web.backup)
            }
        }.navigationTitle(t("Lunch","Обід"))
    }
}

struct Rental: View {
    @Environment(Ride.self) var ride
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                Text("Blue-bike · Eeklo").font(.title2.bold())
                Text("Koningin Astridplein 1, Eeklo").foregroundStyle(.secondary)
                Text(t("Check availability and rental limits in Blue-bike before setting out. Keep Bluetooth and mobile data on for the locks.", "Перед виїздом перевірте наявність велосипедів і умови оренди в Blue-bike. Для замків потрібні Bluetooth та мобільний інтернет."))
                Text(t("From the square, find the signed Spoorwegpad cycle path. Follow it southeast for about 690 m to junction 98. The blue dashed line starts on the path, a short walk from the rental point.", "Від площі знайдіть велодоріжку Spoorwegpad. Їдьте на південний схід близько 690 м до вузла 98. Синя пунктирна лінія починається на велодоріжці за кілька кроків від прокату."))
                Button { ride.showOnMap(ParkData.approach.at(310)) } label:{ Label(t("Show access path","Шлях до старту"),systemImage:"bicycle") }.buttonStyle(Primary())
                Text(t("The loop starts at 98","Початок кільця на 98")).font(.headline)
                Text(ride.track.stops[0].notes)
                Button { ride.showOnMap(ride.track.stops[0].point) } label:{ Label(t("Show junction 98","Вузол 98 на карті"),systemImage:"map") }
                Text(t("The ride to the start is outside the 23.4 km loop. At the park, pause each rental. Back here, select End ride for each bike and check the confirmation.", "Під’їзд до кільця не входить у 23,4 км. У парку призупиніть кожну оренду. У пункті прокату завершіть кожну та перевірте підтвердження."))
                ActionLink("Blue-bike",Web.bike)
                ActionLink(t("Check route works","Перевірити дорожні роботи"),Web.route)
            }.padding(20)
        }.navigationTitle(t("Bike rental","Прокат"))
    }
}
