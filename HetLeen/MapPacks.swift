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
    case explore, ride, night
    var title: String {
        switch self {
        case .explore: t("Explore","Огляд")
        case .ride: t("Ride","Вело")
        case .night: t("Night","Ніч")
        }
    }
    var icon: String { self == .explore ? "leaf.fill" : self == .ride ? "bicycle" : "moon.stars.fill" }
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

struct MapOptions: View {
    @Environment(Ride.self) var ride
    @AppStorage("theme") var theme = MapTheme.explore
    @AppStorage("camera") var camera = ViewMode.perspective
    @AppStorage("highways") var highways = true
    @AppStorage("networks") var networks = true
    @AppStorage("surfaces") var surfaces = false
    @AppStorage("trails") var trails = false
    @AppStorage("amenities") var amenities = true
    @AppStorage("locked") var locked = false
    var body: some View {
        Form {
            Section {
                HStack(spacing:8) {
                    ForEach(MapTheme.allCases,id:\.self) { style in
                        Button { theme = style } label: {
                            VStack(spacing:6) {
                                Image(systemName:style.icon).font(.title3.bold())
                                Text(style.title).font(.subheadline.bold())
                            }.frame(maxWidth:.infinity,minHeight:70)
                                .foregroundStyle(style == .night ? .mint : Color.pine)
                                .background(style == .night ? Color(hex:0x10342F) : style == .ride ? Color(hex:0xECF2EA) : Color(hex:0xDCEAC5),in:RoundedRectangle(cornerRadius:15))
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
                Text(t("Slide two fingers up or down to tilt the map.","Проведіть двома пальцями вгору чи вниз для нахилу карти."))
            }
            Section(t("Layers","Шари")) {
                Toggle(t("Cycle highways · F routes","Веломагістралі · F"),isOn:$highways).accessibilityIdentifier("highways")
                Toggle(t("Signed cycle routes","Веломаршрути"),isOn:$networks)
                Toggle(t("Road surfaces","Дорожнє покриття"),isOn:$surfaces)
                Toggle(t("Walking network","Пішохідна мережа"),isOn:$trails)
                Toggle(t("Water, cafés & services","Вода, кафе й сервіси"),isOn:$amenities)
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

struct MapKey: View {
    var body: some View {
        List {
            key(0x098663,[],t("Cycling track","Велотрек"))
            key(0x8362CE,[6,4],t("Walking track","Піший трек"))
            key(0x0874BA,[],t("Cycle highway · F1, F42…","Веломагістраль · F1, F42…"))
            key(0xE64F49,[2,6],t("Signed cycle route","Позначений веломаршрут"))
            key(0x5969B1,[2,5],t("Walking network","Пішохідна мережа"))
            key(0xDB8D34,[6,4],t("Gravel or unpaved","Гравій або ґрунт"))
            key(0x9B5A4D,[2,3],t("Cobbles","Бруківка"))
            key(0xBD445C,[7,2],t("Dismount or cycling prohibited","Зійти з велосипеда або рух заборонено"))
            Text(t("Surface and access tags may be missing. Check local signs. Your GPX stays fixed if you leave the route.","Дані про покриття й доступ можуть бути неповні. Стежте за знаками. При відхиленні GPX не змінюється."))
                .font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle(t("Map key","Легенда карти"))
    }
    func key(_ color:Int,_ dash:[CGFloat],_ title:String) -> some View {
        HStack(spacing:14) {
            Path { p in p.move(to:.init(x:0,y:10)); p.addLine(to:.init(x:50,y:10)) }
                .stroke(Color(hex:color),style:.init(lineWidth:4,lineCap:.round,dash:dash)).frame(width:50,height:20)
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
