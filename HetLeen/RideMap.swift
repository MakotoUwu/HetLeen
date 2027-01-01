import SwiftUI

struct RideMap: View {
    let topInset: Double
    @Environment(Ride.self) var ride
    @AppStorage("pitch") private var pitch = 53.0
    @AppStorage("autoZoom") private var autoZoom = true
    @AppStorage("theme") var theme = MapTheme.explore
    @AppStorage("camera") var viewMode = ViewMode.perspective
    @AppStorage("highways") var highways = true
    @AppStorage("networks") var networks = true
    @AppStorage("surfaces") var surfaces = false
    @AppStorage("trails") var trails = false
    @AppStorage("amenities") var amenities = true
    @AppStorage("locked") var locked = false
    @AppStorage("packVersion") var version = 0
    @State private var zoom = 0
    @State private var browsingTilt = false
    var mode: ViewMode {
        if ride.follow && !ride.walkMap { return viewMode }
        return browsingTilt ? .perspective : .centered
    }
    var angled: Bool { mode == .perspective }
    var body: some View {
        GeometryReader { reader in
            ZStack {
                VectorMap(ride:ride,
                    style:VectorStyle(theme:theme,networks:networks,surfaces:surfaces,
                                      trails:trails || ride.walkMap,amenities:amenities,version:version,highways:highways),
                    mode:mode, pitch:pitch,autoZoom:autoZoom,locked:locked,zoom:zoom,reset:ride.resetMap,
                    walking:ride.walkMap,progress:ride.progress,position:ride.actualPosition,heading:ride.direction,
                    northUp:ride.northUp,following:ride.follow,parking:ride.bike,visited:ride.visited,tripID:ride.trip?.id,
                    trailVersion:ride.trailVersion,saver:ride.navigator.saver,rejoinRevision:ride.navigator.rejoinRevision,
                    onPitch:{ angle in
                        guard !locked else { return }
                        // Flattening keeps the last useful angle for the 3D button.
                        let tilted = angle >= 1
                        if tilted { pitch = angle }
                        browsingTilt = tilted
                        if ride.follow && !ride.walkMap { viewMode = tilted ? .perspective : .ahead }
                    })
                controls(top:max(topInset,reader.safeAreaInsets.top))
            }.frame(width:reader.size.width,height:reader.size.height).clipped()
             .onChange(of:ride.follow) { wasFollowing, isFollowing in
                 if wasFollowing && !isFollowing && !ride.walkMap && ride.focusPoint == nil { browsingTilt = viewMode == .perspective }
             }
             .onChange(of:ride.resetMap) { browsingTilt = false }
        }
    }
    private func button(_ symbol: String,_ name:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Disk(symbol:symbol,label:name) }.buttonStyle(.plain)
    }
    @ViewBuilder func controls(top: Double) -> some View {
        VStack {
            HStack(alignment:.top) {
                if ride.active && !ride.walkMap {
                    Guidance().padding(.trailing,3)
                } else {
                    Button { ride.panel = .settings } label: {
                        Disk(symbol:"slider.horizontal.3",label:t("Map settings","Налаштування"))
                    }.buttonStyle(.plain).accessibilityIdentifier("settings")
                    Spacer()
                    HStack(spacing:1) {
                        ForEach([false,true],id:\.self) { walk in
                            Button {
                                if walk { ride.walk() }
                                else if ride.mode == .walking { ride.panel = .parking } else { ride.returnToRide() }
                            } label:{
                                Label(walk ? t("Walk","Пішки") : t("Ride","Вело"),systemImage:walk ? "figure.walk" : "bicycle")
                                    .font(.system(size:14,weight:.bold,design:.rounded))
                                    .labelStyle(TightLabel()).padding(.horizontal,13).frame(height:36)
                                    .foregroundStyle(ride.walkMap == walk ? Color.white : Color.secondary)
                                    .background(ride.walkMap == walk ? Color.pine : Color.clear,in:.capsule)
                            }.buttonStyle(.plain).accessibilityIdentifier(walk ? "walkMode" : "rideMode")
                        }
                    }.padding(4).background(Color(uiColor:.systemBackground),in:.capsule)
                        .shadow(color:.black.opacity(0.12),radius:6,y:2)
                    Spacer()
                }
                Button {
                    if ride.follow && !ride.walkMap { viewMode = angled ? .ahead : .perspective }
                    else { browsingTilt.toggle() }
                } label: {
                    Text(angled ? "2D" : "3D").font(.system(size:16,weight:.heavy,design:.rounded))
                        .frame(width:46,height:46).foregroundStyle(angled ? Color.white : Color.primary)
                        .background(angled ? Color.pine : Color(uiColor:.systemBackground),in:Circle())
                        .shadow(color:.black.opacity(0.15),radius:6,y:2)
                }.buttonStyle(.plain).accessibilityIdentifier("perspective")
            }
            NavigationAccessory()
            Spacer(minLength:2)
            HStack(alignment:.bottom) {
                VStack(alignment:.leading,spacing:10) {
                    if ride.active && !ride.walkMap {
                        button("slider.horizontal.3",t("Map settings","Налаштування")) { ride.panel = .settings }
                        Button { ride.northUp.toggle() } label: {
                            Disk(symbol:"location.north.fill",label:t("North up","Північ вгорі"),selected:ride.northUp)
                                .rotationEffect(.degrees(ride.northUp ? 0 : -ride.direction))
                        }.buttonStyle(.plain)
                    }
                    if locked {
                        button("lock.fill",t("Unlock gestures","Розблокувати")) { locked = false }
                            .accessibilityIdentifier("unlockMap")
                    }
                    button("square.3.layers.3d",t("Map & layers","Карта та шари")) { ride.panel = .maps }
                        .accessibilityIdentifier("layers")
                    button("arrow.up.left.and.arrow.down.right",t("Full route","Увесь маршрут")) { ride.overview() }
                        .accessibilityIdentifier("overview")
                    Button { ride.panel = .sources } label: {
                        Text("© OpenStreetMap").font(.system(size:10,weight:.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal,6).padding(.vertical,4).background(.regularMaterial,in:.capsule)
                    }
                }
                Spacer()
                VStack(alignment:.trailing, spacing:10) {
                    if ride.active && !ride.walkMap && !ride.previewing {
                        Button { ride.parkAndExplore() } label: {
                            Label(ride.restoredWalking ? t("Continue walk","Далі пішки") : t("Park & Explore","Зупинка й прогулянка"),systemImage:"figure.walk")
                                .labelStyle(TightLabel())
                                .font(.system(.subheadline,design:.rounded,weight:.bold))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(.white).padding(.horizontal,16).frame(minHeight:46)
                                .background(Color.pine,in:.capsule)
                                .shadow(color:.black.opacity(0.17),radius:6,y:2)
                        }.buttonStyle(.plain).accessibilityIdentifier("quickWalk")
                    } else if ride.previewing && !ride.walkMap {
                        button("figure.walk",t("Switch to walking","Перейти до прогулянки")) { ride.walk() }.accessibilityIdentifier("quickWalk")
                    } else if !ride.active && !ride.walkMap {
                        button("folder",t("My routes","Мої маршрути")) { ride.tab = 4 }.accessibilityIdentifier("trips")
                    }
                    HStack(spacing:10) {
                    HStack(spacing:0) {
                        Button { zoom += 1 } label: { Image(systemName:"plus").frame(width:44,height:44) }
                            .accessibilityLabel(t("Zoom in","Збільшити")).accessibilityIdentifier("zoomIn")
                        Divider().frame(height:26)
                        Button { zoom -= 1 } label: { Image(systemName:"minus").frame(width:44,height:44) }
                            .accessibilityLabel(t("Zoom out","Зменшити")).accessibilityIdentifier("zoomOut")
                    }.font(.system(size:17,weight:.semibold)).foregroundStyle(.primary)
                        .background(Color(uiColor:.systemBackground),in:.capsule)
                        .shadow(color:.black.opacity(0.15),radius:6,y:2)
                    Button {
                        if ride.active && ride.mode != .paused {
                            ride.follow = true; ride.resetMap = UUID()
                        } else { ride.locate() }
                    } label: { Disk(symbol:ride.follow ? "location.fill" : "location", label:t("My location","Моє місце"),selected:ride.follow) }
                        .buttonStyle(.plain)
                    }
                }
            }
        }.padding(.horizontal,15).padding(.top,max(10,top+6)).padding(.bottom,43)
    }
}
struct TightLabel: LabelStyle {
    func makeBody(configuration:Configuration)->some View {
        HStack(spacing:6) { configuration.icon; configuration.title }
    }
}
