import SwiftUI
import UniformTypeIdentifiers

struct MapPack: Identifiable, Sendable {
    var url: URL
    var id: String { url.lastPathComponent }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var bounds: (west:Double,south:Double,east:Double,north:Double)
    var bytes: Int
    var removable: Bool { url.deletingLastPathComponent().standardizedFileURL == Self.directory.standardizedFileURL }
    var center: Geo { Geo((bounds.south+bounds.north)/2, (bounds.west+bounds.east)/2) }
    func contains(_ p:Geo) -> Bool { (bounds.south...bounds.north).contains(p.lat) && (bounds.west...bounds.east).contains(p.lon) }

    static var directory: URL { URL.applicationSupportDirectory.appending(path:"MapPacks",directoryHint:.isDirectory) }
    static func all() -> [MapPack] {
        let files = [Bundle.main.bundleURL.appendingPathComponent("Maps"),directory].flatMap {
            (try? FileManager.default.contentsOfDirectory(at:$0,includingPropertiesForKeys:nil)) ?? []
        }
        return ([resource("Eeklo.pmtiles")] + files.sorted{$0.lastPathComponent < $1.lastPathComponent})
            .filter { $0.pathExtension.lowercased() == "pmtiles" }.compactMap { try? MapPack($0) }
    }
    // The renderer displays one archive at a time. A single rectangle
    // covering all vertices also covers the segments between those points.
    static func covers(_ ride:Track, walks:[Track], in packs:[MapPack]) -> Bool {
        packs.contains { pack in
            ride.points.allSatisfy(pack.contains) && walks.allSatisfy { $0.points.allSatisfy(pack.contains) }
        }
    }
    enum Problem: LocalizedError {
        case format, address, duplicate
        var errorDescription: String? {
            switch self {
            case .format: t("Choose a complete Het Leen vector pack in PMTiles v3 format, up to 150 MB.","Оберіть повний векторний пакет Het Leen у форматі PMTiles v3 до 150 МБ.")
            case .address: t("Enter a direct HTTPS link to a .pmtiles file.","Введіть пряме HTTPS-посилання на файл .pmtiles.")
            case .duplicate: t("A map with this name is already installed.","Карта з такою назвою вже є.")
            }
        }
    }
    init(_ file:URL) throws {
        let handle = try FileHandle(forReadingFrom:file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset:0)
        guard size > 127, size <= 150_000_000, let data = try handle.read(upToCount:127), data.count == 127,
              data.prefix(8) == Data("PMTiles\u{3}".utf8), data[99] == 1, data[100] <= data[101], data[101] <= 30
        else { throw Problem.format }
        func u64(_ i:Int) -> UInt64 { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:i, as:UInt64.self).littleEndian } }
        func coordinate(_ i:Int) -> Double { Double(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:i,as:Int32.self).littleEndian })/1e7 }
        for offset in [8,24,40,56] {
            let start = u64(offset), count = u64(offset+8)
            guard start <= size, count <= size-start, count == 0 || start >= 127 else { throw Problem.format }
        }
        guard u64(16)>0, u64(64)>0 else { throw Problem.format }
        let w = coordinate(102),s = coordinate(106),e = coordinate(110),n = coordinate(114)
        guard w < e, s < n, s >= -90, n <= 90, w >= -180, e <= 180 else { throw Problem.format }
        url = file; bytes = Int(size); bounds = (w,s,e,n)
    }
    static func install(_ url: URL) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "pmtiles", !url.lastPathComponent.hasPrefix(".") else { throw Problem.address }
        let fm = FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        let target = directory.appendingPathComponent(url.lastPathComponent)
        guard !all().contains(where:{ $0.id.localizedCaseInsensitiveCompare(target.lastPathComponent) == .orderedSame }) else { throw Problem.duplicate }
        let file: URL
        if url.isFileURL { file = url }
        else {
            guard url.scheme == "https", url.host != nil, url.user == nil else { throw Problem.address }
            let (tmp,response) = try await URLSession.shared.download(from:url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else { throw Problem.address }
            file = tmp
        }
        _ = try MapPack(file)
        let staging = directory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:staging) }
        try fm.copyItem(at:file,to:staging)
        _ = try MapPack(staging)
        try fm.moveItem(at:staging,to:target)
    }
}

enum MapTheme: String, CaseIterable {
    case atlas, blueprint, contrast, explore, ride, night
    var defaultSurfaces: Bool { self == .atlas }
    var title: String {
        switch self {
        case .explore: t("Explore","Огляд")
        case .ride: t("Ride","Вело")
        case .night: t("Night","Ніч")
        case .atlas: t("Atlas","Атлас")
        case .blueprint: t("Blueprint","Лазур")
        case .contrast: t("Contrast","Контраст")
        }
    }
    var icon: String? {
        switch self {
        case .explore: "leaf.fill"
        case .ride: "bicycle"
        case .night: "moon.stars.fill"
        case .atlas, .blueprint, .contrast: nil
        }
    }
    var swatch: Int {
        switch self {
        case .explore: 0xDCEAC5
        case .ride: 0xECF2EA
        case .night: 0x10342F
        case .atlas: 0xF9F4DD
        case .blueprint: 0xDDEEF8
        case .contrast: 0xECEAED
        }
    }
}

enum ViewMode: String, CaseIterable {
    case centered, ahead, perspective
    var title: String {
        switch self {
        case .centered: t("Centred","По центру")
        case .ahead: t("Look ahead","Вперед")
        case .perspective: t("Perspective","Перспектива")
        }
    }
}

/// The map and route editor use the same persisted choices. Keep walking
/// layers loaded so switching modes needs only a visibility change.
struct MapLayerSettings: DynamicProperty {
    @AppStorage("theme") var theme = MapTheme.atlas
    @AppStorage("highways") var highways = true
    @AppStorage("networks") var networks = true
    @AppStorage("surfaces") var surfaces: Bool?
    @AppStorage("trails") var trails = false
    @AppStorage("amenities") var amenities = true
    @AppStorage("heritagePins") var showSights = true
    @AppStorage("packVersion") var version = 0

    var style: VectorStyle {
        VectorStyle(theme:theme,networks:networks,surfaces:surfaces ?? theme.defaultSurfaces,
                    trails:true,amenities:amenities,version:version,highways:highways)
    }
}

struct MapOptions: View {
    @Environment(Ride.self) var ride
    @AppStorage("theme") var theme = MapTheme.atlas
    @AppStorage("camera") var camera = ViewMode.perspective
    @AppStorage("highways") var highways = true
    @AppStorage("networks") var networks = true
    @AppStorage("surfaces") var surfaces: Bool?
    @AppStorage("trails") var trails = false
    @AppStorage("amenities") var amenities = true
    @AppStorage("heritagePins") var showSights = true
    @AppStorage("locked") var locked = false
    var body: some View {
        Form {
            Section {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8) {
                    ForEach(MapTheme.allCases,id:\.self) { style in
                        Button { theme = style } label: {
                            VStack(spacing:6) {
                                if let icon = style.icon {
                                    Image(systemName:icon).font(.title3.bold())
                                } else {
                                    CyclingSwatch(style:style).accessibilityHidden(true)
                                }
                                Text(style.title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                            }.frame(maxWidth:.infinity,minHeight:65)
                                .foregroundStyle(style == .night ? .mint : Color.pine)
                                .background(Color(hex:style.swatch),in:RoundedRectangle(cornerRadius:15))
                                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(Color.accent,lineWidth:theme == style ? 3 : 0))
                        }.buttonStyle(.plain).accessibilityIdentifier(style.rawValue)
                        .accessibilityAddTraits(theme == style ? .isSelected : [])
                    }
                }
                Picker(t("Follow camera","Камера"),selection:$camera) {
                    ForEach(ViewMode.allCases,id:\.self) { mode in Text(mode.title).tag(mode) }
                }.pickerStyle(.segmented)
                Toggle(t("Lock map gestures","Заблокувати жести"),isOn:$locked).accessibilityIdentifier("lockMap")
            } footer: {
                Text(t("Twist two fingers to rotate. Slide them up or down to tilt. Tap the compass to face north.","Поверни два пальці, щоб обернути карту. Проведи ними вгору або вниз для нахилу. Торкнися компаса, щоб повернути північ угору."))
            }
            Section(t("Layers","Шари")) {
                Toggle(t("Cycle highways · F routes","Веломагістралі · F"),isOn:$highways).accessibilityIdentifier("highways")
                Toggle(t("Signed cycle routes","Веломаршрути"),isOn:$networks)
                Toggle(t("Road surfaces","Дорожнє покриття"),isOn:Binding(
                    get:{ surfaces ?? theme.defaultSurfaces },set:{ surfaces = $0 }))
                    .accessibilityIdentifier("roadSurfaces")
                Toggle(t("Walking network","Пішохідна мережа"),isOn:$trails)
                Toggle(t("Water, cafés & services","Вода, кафе й сервіси"),isOn:$amenities)
                if ride.trip == nil {
                    Toggle(t("Het Leen landmarks","Пам’ятки Het Leen"),isOn:$showSights)
                        .accessibilityIdentifier("heritagePins")
                }
            }
            Section {
                NavigationLink { PacksView() } label: { Label(t("Offline maps","Офлайн-карти"),systemImage:"arrow.down.circle") }
                    .accessibilityIdentifier("offlineMaps")
                NavigationLink { MapKey() } label: { Label(t("Map key","Легенда карти"),systemImage:"list.bullet.rectangle") }
                    .accessibilityIdentifier("mapKey")
            }
        }.navigationTitle(t("Map & layers","Карта та шари"))
    }
}

/// Preview the relative weights and colours used on the map.
private struct CyclingSwatch: View {
    let style: MapTheme
    var body: some View {
        let inks = style.cycling
        Canvas { ctx, size in
            var path = Path()
            path.move(to:CGPoint(x:2,y:5))
            path.addCurve(to:CGPoint(x:65,y:18),control1:CGPoint(x:23,y:2),control2:CGPoint(x:40,y:20))
            ctx.stroke(path,with:.color(Color(hex:inks.cycleway)),style:.init(lineWidth:2.3,lineCap:.round))
            var dots = Path()
            dots.move(to:CGPoint(x:4,y:19))
            dots.addLine(to:CGPoint(x:62,y:6))
            ctx.stroke(dots,with:.color(Color(hex:inks.network)),style:.init(lineWidth:3.6,lineCap:.round,dash:inks.legendDash))
            var road = Path()
            road.move(to:CGPoint(x:3,y:14))
            road.addLine(to:CGPoint(x:24,y:14))
            road.addLine(to:CGPoint(x:42,y:4))
            road.addLine(to:CGPoint(x:64,y:4))
            ctx.stroke(road,with:.color(Color(hex:style == .atlas ? 0xFF9389 : inks.rim)),
                       style:.init(lineWidth:style == .atlas ? 1.4 : 7,lineCap:.round,lineJoin:.round))
            ctx.stroke(road,with:.color(Color(hex:inks.highway)),
                       style:.init(lineWidth:style == .atlas ? 5 : 4,lineCap:.round,lineJoin:.round,
                                   dash:style == .atlas ? [0.2,11] : []))
        }.frame(width:68,height:23)
    }
}

struct MapKey: View {
    @AppStorage("theme") var theme = MapTheme.atlas
    var body: some View {
        let inks = theme.cycling
        List {
            key(theme == .night ? 0x26C891 : 0x098663,[],t("Cycling track","Велотрек"))
            key(0x8258C9,[7,7],t("Walking track","Піший трек"))
            if theme == .atlas {
                key(inks.highway,[0.2,15],t("Cycle highway · F1, F42…","Веломагістраль · F1, F42…"),width:6)
                key(CyclingInk.national,[0.3,12],t("National or international route","Національний або міжнародний маршрут"),width:4.7)
                key(inks.network,inks.legendDash,t("Regional cycle route","Регіональний веломаршрут"))
                key(CyclingInk.local,[0.2,8.5],t("Local cycle route","Місцевий веломаршрут"),width:3.1)
            } else {
                key(inks.highway,[],t("Cycle highway · F1, F42…","Веломагістраль · F1, F42…"),rim:inks.rim)
                key(inks.network,inks.legendDash,t("Signed cycle route","Позначений веломаршрут"))
            }
            key(inks.cycleway,[],t("Cycleway","Велодоріжка"),width:2.5)
            key(inks.walking,[1,5],t("Walking network","Пішохідна мережа"),width:2.5)
            key(theme == .atlas ? CyclingInk.gravel : 0xDB8D34,[6,6],t("Gravel or unpaved","Гравій або ґрунт"),width:2.8)
            // Rounded ends consume one line width of each gap.
            key(theme == .night ? 0xF3AC92 : 0x9B5A4D,[1.3,5],t("Cobbles","Бруківка"),width:2.6)
            key(theme == .atlas ? 0xA44C32 : theme == .night ? 0xFF7899 : 0xBD445C,
                theme == .atlas ? [9.2,4.2] : [6.6,3.4],
                t("Dismount or cycling prohibited","Зійти з велосипеда або рух заборонено"),width:2)
            if theme == .atlas {
                Text(t("Dots show signed routes. These can follow streets shared with cars. Solid blue marks a mapped cycleway.",
                       "Крапки позначають веломаршрути, які можуть проходити вулицями з автівками. Синя лінія позначає велодоріжку."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(t("Surface and access tags may be missing. Check local signs. Your GPX stays fixed if you leave the route.","Дані про покриття й доступ можуть бути неповні. Стежте за знаками. При відхиленні GPX не змінюється."))
                .font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle(t("Map key","Легенда карти"))
    }
    func key(_ color:Int,_ dash:[CGFloat],_ title:String,rim:Int? = nil,width:CGFloat = 4) -> some View {
        HStack(spacing:14) {
            let path = Path { p in p.move(to:.init(x:0,y:10)); p.addLine(to:.init(x:50,y:10)) }
            ZStack {
                if let rim { path.stroke(Color(hex:rim),style:.init(lineWidth:width+3,lineCap:.round)) }
                path.stroke(Color(hex:color),style:.init(lineWidth:width,lineCap:.round,dash:dash))
            }.frame(width:50,height:20)
            Text(title)
        }
    }
}

struct PacksView: View {
    @Environment(Ride.self) var ride
    @AppStorage("packVersion") var version = 0
    @State var packs = MapPack.all()
    @State var picker = false
    @State var address = ""
    @State var problem: String?
    @State var busy = false
    var body: some View {
        List {
            Section {
                ForEach(packs) { pack in
                    Button {
                        ride.frame(pack.center); ride.panel = nil; ride.tab = 0
                    } label: {
                        HStack {
                            Image(systemName:"map.fill")
                            VStack(alignment:.leading) {
                                Text(pack.name).font(.headline)
                                Text(ByteCountFormatter.string(fromByteCount:Int64(pack.bytes),countStyle:.file) + " · " + (pack.removable ? t("Saved","Збережено") : t("Included","У комплекті")))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"checkmark.circle.fill")
                        }
                    }.accessibilityIdentifier("pack-"+pack.name)
                    .swipeActions {
                        if pack.removable {
                            Button(role:.destructive) {
                                do { try FileManager.default.removeItem(at:pack.url); reload() }
                                catch { problem = error.localizedDescription }
                            } label: { Label(t("Remove","Видалити"),systemImage:"trash") }
                        }
                    }
                }
            } header: { Text(t("Available offline","Доступні офлайн")) }
            footer: {
                if ride.browsing {
                    Text(t("Tap a region to explore its map offline.","Торкніться регіону, щоб переглянути його карту офлайн."))
                } else {
                    Text(MapPack.covers(ride.track, walks:ride.trip?.stops.compactMap(\.walk) ?? [ParkData.walk].compactMap { $0 }, in:packs)
                         ? t("Ride and walking tracks fall within a saved map’s bounds.","Велотрек і прогулянки в межах збереженої карти.")
                         : t("Outside these areas you’ll see the GPX without street detail.","Поза цими ділянками видно лише GPX без деталей вулиць."))
                }
            }
            Section {
                Button { picker = true } label: { Label(t("Import from Files","Імпорт із Файлів"),systemImage:"folder") }
                TextField("https://…/region.pmtiles",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button { if let url = URL(string:address) { install(url) } else { problem = MapPack.Problem.address.localizedDescription } } label: {
                    Label(t("Download map","Завантажити карту"),systemImage:"arrow.down.circle")
                }.disabled(address.isEmpty || busy)
                if busy { ProgressView() }
                if let problem { Text(problem).foregroundStyle(.red).font(.footnote) }
            } footer: { Text(t("Use a trusted Het Leen PMTiles pack with the same layers. Other map formats won’t display correctly.","Використовуйте пакет PMTiles Het Leen з тими ж шарами з надійного джерела. Інші формати відображатимуться неправильно.")) }
        }.navigationTitle(t("Offline maps","Офлайн-карти"))
        .fileImporter(isPresented:$picker,allowedContentTypes:[.item]) { result in
            if case let .success(url) = result { install(url) }
        }
    }
    func reload() { packs = MapPack.all(); version += 1 }
    func install(_ url:URL) {
        guard !busy else { return }
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do { try await MapPack.install(url); address = ""; reload() }
            catch { problem = error.localizedDescription }
        }
    }
}
