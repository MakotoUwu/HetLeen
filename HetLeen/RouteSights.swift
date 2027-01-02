import SwiftUI

/// Optional places in the Flemish heritage inventory. A pin marks a site,
/// not a public entrance or a waypoint in the GPS recording.
struct RouteSight: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case church, priory, shrine, mill, memorial, house, barn

        var icon: String {
            switch self {
            case .church: "building.columns.fill"
            case .priory: "building.2.fill"
            case .shrine: "tree.fill"
            case .mill: "gearshape.fill"
            case .memorial: "flame.fill"
            case .house: "house.fill"
            case .barn: "shippingbox.fill"
            }
        }
        var tint: Color {
            switch self {
            case .church, .shrine, .priory: Color(hex:0x69479A)
            case .memorial: Color(hex:0x405678)
            default: Color(hex:0xA54E23)
            }
        }
    }

    let id: Int
    let kind: Kind
    let point: Geo
    let title: String
    let address: String
    let story: String
    let tip: String

    var source: URL { URL(string:"https://inventaris.onroerenderfgoed.be/erfgoedobjecten/\(id)")! }
    var nearest: Match { Track.loop.match(point) }
    var location: String {
        let match = nearest
        let metres = max(10,(match.offset / 10).rounded() * 10)
        let along = match.meters < 50 ? t("Start","Старт") : km(match.meters)
        return along + "  ·  " + distanceText(metres) + t(" off route"," від треку")
    }
    static let all: [RouteSight] = [
        RouteSight(id:47941,kind:.church,point:Geo(51.180906,3.581192),title:"Oostveldkerk",
            address:"Oostveldstraat · Eeklo",
            story:t("This former church opposite Heldenpark dates from the 1960s. Its light brickwork makes a striking contrast with the trees.",
                    "Цю колишню церкву навпроти парку Heldenpark збудували в 1960-х роках. Світла цегла вирізняється на тлі дерев."),
            tip:t("From the street, look for the long row of windows high up on the wall.",
                  "З вулиці зверни увагу на довгий ряд вікон під самим дахом.")),
        RouteSight(id:33268,kind:.priory,point:Geo(51.159735,3.607852),title:"Onze-Lieve-Vrouw-ten-Hove",
            address:"Kapellestraat 53–55 · Waarschoot",
            story:t("A monastery was founded here in 1444. Part of its moat and the old prior’s house survive on the estate.",
                    "Монастир заснували тут у 1444 році. На території збереглися частина рову й будинок настоятеля."),
            tip:t("Look for the little brick shrine beside the road. Stay outside the grounds.",
                  "Знайди невелику цегляну капличку край дороги. На територію не заходь.")),
        RouteSight(id:131580,kind:.shrine,point:Geo(51.168146,3.638112),title:"Bevende Hazelaar",
            address:"Meistraatje · Waarschoot",
            story:t("The tiny wooden shrine hangs on a linden tree. When the old tree fell in 2005, the shrine was moved to its replacement.",
                    "На липі висить маленька дерев’яна капличка. Коли у 2005 році старе дерево впало, капличку перенесли на молоду липу."),
            tip:t("Look up along the sandy lane. Include the trunk and the path in the frame.",
                  "На піщаній стежці поглянь угору. Спробуй узяти в кадр і стовбур, і стежку.")),
        RouteSight(id:33243,kind:.mill,point:Geo(51.141683,3.647266),title:t("Bauwens mill","Млин Bauwens"),
            address:"Daasdonk 1 · Waarschoot",
            story:t("A. Bauwens built this mill in 1883 to grind grain and press oil. The mill building and the iron gate still stand.",
                    "У 1883 році А. Баувенс збудував тут млин і олійницю. Будівля млина й залізна брама збереглися."),
            tip:t("From the street, spot the initials A B and the date picked out in yellow brick.",
                  "З вулиці пошукай ініціали A B та рік, викладені жовтою цеглою.")),
        RouteSight(id:212481,kind:.memorial,point:Geo(51.149115,3.608700),
            title:t("Waarschoot memorial","Меморіал у Waarschoot"),address:"Hovingen · Waarschoot",
            story:t("Jules Vits designed this memorial, unveiled in 1928. It commemorates soldiers and civilians lost in both world wars.",
                    "Меморіал скульптора Жуля Вітса відкрили 1928 року. Він увічнює пам’ять військових і цивільних, загиблих у двох світових війнах."),
            tip:t("Look for the bronze leaves on the two stone pillars. This is also a burial site.",
                  "На двох кам’яних стовпах видно бронзове листя. Тут також є військове поховання.")),
        RouteSight(id:33232,kind:.house,point:Geo(51.138694,3.602320),title:"Villa De Schepper",
            address:"Beke 3 · Waarschoot",
            story:t("The De Schepper brewing family built this villa in 1904. The entrance rises into a little tower above the orange and yellow brick façade.",
                    "Родина пивоварів Де Схеппер збудувала віллу 1904 року. Над входом височіє вежа з жовтої та помаранчевої цегли."),
            tip:t("From the pavement, look for D S in the iron gate and the weather vane above.",
                  "З тротуару пошукай літери D S на брамі та флюгер над вежею.")),
        RouteSight(id:33694,kind:.church,point:Geo(51.132303,3.602306),title:"Sint-Mauruskerk",
            address:"Oude Staatsbaan 66 · Beke",
            story:t("The brick church was dedicated in 1933. Today the former church is an event venue known as Bekekerk.",
                    "Цегляну церкву освятили 1933 року. Зараз у колишньому храмі працює простір для подій Bekekerk."),
            tip:t("Frame the façade from across the forecourt. Indoor access depends on the event.",
                  "Сфотографуй фасад з іншого краю площі. Доступ усередину залежить від події.")),
        RouteSight(id:33235,kind:.barn,point:Geo(51.135693,3.599404),title:"Hoeve De Haven",
            address:"Beke 55 · Waarschoot",
            story:t("A long brick warehouse recalls the days when goods changed hands by the Lieve. It is part of a private farm today.",
                    "Довга цегляна комора нагадує про часи, коли біля каналу Ліве перевантажували товари. Сьогодні це приватна садиба."),
            tip:t("Look for traces of three bricked-up arches from the road. Stay outside the gate.",
                  "З дороги пошукай сліди трьох замурованих арок. За браму не заходь.")),
        RouteSight(id:47643,kind:.house,point:Geo(51.175792,3.578734),title:"Villa des Acacias",
            address:"Gentsesteenweg 30 · Eeklo",
            story:t("Built in 1927, this yellow brick villa combines cottage-style timber detailing with three-sided bay windows.",
                    "На фасаді вілли 1927 року жовта цегла поєднується з декоративними балками й тригранними еркерами."),
            tip:t("From the street, follow the zigzag of the red tile roofs. The garden is private.",
                  "З вулиці простеж поглядом за ламаною лінією червоних дахів. Сад приватний."))
    ].sorted { $0.nearest.meters < $1.nearest.meters }
}

struct SightBadge: View {
    let kind: RouteSight.Kind
    var body: some View {
        Image(systemName:kind.icon).font(.system(size:18,weight:.semibold))
            .foregroundStyle(.white).frame(width:42,height:42)
            .background(kind.tint,in:RoundedRectangle(cornerRadius:14))
            .accessibilityHidden(true)
    }
}

struct SightsList: View {
    var body: some View {
        List {
            Section {
                ForEach(RouteSight.all) { sight in
                    NavigationLink { SightDetail(sight:sight) } label: {
                        HStack(spacing:12) {
                            SightBadge(kind:sight.kind)
                            VStack(alignment:.leading,spacing:4) {
                                Text(sight.title).font(.headline)
                                Text(sight.location).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical,5)
                    }.accessibilityIdentifier("sightRow-\(sight.id)")
                }
            } header: {
                Text(t("Distances are measured straight from the nearest point on the loop. Detours can be longer. These places don’t change your trip.",
                       "Відстань по прямій від найближчої точки маршруту. Дорогою може бути довше. Ці місця не змінюють план поїздки."))
                    .textCase(nil).padding(.bottom,6)
            }
        }.navigationTitle(t("Along the loop","Поруч із маршрутом"))
    }
}

struct SightDetail: View {
    let sight: RouteSight
    @Environment(Ride.self) private var ride
    @AppStorage("heritagePins") private var showSights = true
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack(spacing:12) {
                    SightBadge(kind:sight.kind)
                    VStack(alignment:.leading,spacing:3) {
                        Text(sight.title).font(.system(.title2,design:.rounded).bold())
                        Text(sight.address).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment:.leading,spacing:4) {
                    Label(sight.location,systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                        .font(.subheadline.bold())
                    Text(t("Straight-line distance from the loop. Access may be farther.",
                           "По прямій від маршруту. Дорогою може бути довше."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text(sight.story).fixedSize(horizontal:false,vertical:true)
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"eye.fill").foregroundStyle(sight.kind.tint)
                    Text(sight.tip).font(.callout).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(15)
                    .background(sight.kind.tint.opacity(0.10),in:RoundedRectangle(cornerRadius:18))
                Button {
                    showSights = true
                    ride.showOnMap(sight.point)
                } label: {
                    Label(t("Show on map","Показати на карті"),systemImage:"map.fill")
                }.buttonStyle(Primary()).accessibilityIdentifier("showSight")
                Link(destination:sight.source) {
                    Label(t("Flemish heritage register · NL","Реєстр спадщини Фландрії · NL"),
                          systemImage:"arrow.up.right.square").font(.footnote.weight(.medium))
                        .frame(maxWidth:.infinity,minHeight:38)
                }
            }.padding(.horizontal,22).padding(.bottom,24)
        }.navigationTitle(t("Landmark","Пам’ятка"))
    }
}
