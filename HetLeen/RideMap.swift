import SwiftUI

struct RideMap: View {
    let topInset: Double
    var layers = MapLayerSettings()
    @Environment(Ride.self) var ride
    @AppStorage("pitch") private var pitch = 53.0
    @AppStorage("autoZoom") private var autoZoom = true
    @AppStorage("camera") var viewMode = ViewMode.perspective
    @AppStorage("locked") var locked = false
    @AppStorage("suggestRide") private var suggestRide = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let segmentWidth: CGFloat = 86
    @State private var zoom = 0
    @State private var dial = NorthDial()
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
                    style:layers.style,showSights:layers.showSights,dial:dial,
                    wantsPhone:Bearing.needsHeading(realPosition:!ride.previewing && ride.actualPosition != nil && !ride.denied,
                                                    following:ride.follow,walking:ride.walkMap,moving:ride.movingCourse),
                    showsCourse:ride.previewing || ride.movingCourse,
                    mode:mode, pitch:pitch,autoZoom:autoZoom,locked:locked,zoom:zoom,reset:ride.resetMap,
                    browsing:ride.browsing,walking:ride.walkMap,includesParkWalk:ride.includesParkWalk || ride.inspectingParkWalk,
                    showTrails:layers.trails || ride.walkMap,
                    reduceMotion:reduceMotion,progress:ride.progress,position:ride.actualPosition,heading:ride.direction,
                    northUp:ride.northUp,following:ride.follow,parking:ride.bike,visited:ride.visited,
                    arrivals:ride.active && !ride.previewing && !ride.walkMap ? ride.schedule.mapTimes : [],
                    routeRevision:ride.routeRevision,walkStopID:ride.walkStopID,destination:ride.walkMap ? ride.nearbyDestination : nil,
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
                    .animation(reduceMotion ? nil : .smooth(duration:0.32),value:ride.walkMap)
                    .animation(reduceMotion ? nil : .smooth(duration:0.30),value:ride.browsing)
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
    private func modeLabel(_ walking: Bool) -> some View {
        Label(walking ? t("Walk","Пішки") : t("Ride","Вело"),systemImage:walking ? "figure.walk" : "bicycle")
            .font(.system(size:14,weight:.bold,design:.rounded))
            .labelStyle(TightLabel()).lineLimit(1).minimumScaleFactor(0.85)
            .frame(width:segmentWidth,height:36)
    }
    private var modePicker: some View {
        HStack(spacing:0) {
            ForEach([false,true],id:\.self) { walk in
                Button {
                    if walk && ride.walkMap {
                        if let id = ride.walkStopID, ride.walkTrack != nil {
                            ride.showWalkRoute(at:id)
                        } else if let nearest = ride.mappedWalks.min(by:{
                            abs($0.stop.meters-ride.progress) < abs($1.stop.meters-ride.progress)
                        }) { ride.showWalkRoute(at:nearest.stop.id) }
                        else { ride.overview() }
                        return
                    }
                    guard ride.walkMap != walk else { return }
                    if walk { ride.walk() }
                    else if ride.mode == .walking { ride.panel = .parking }
                    else { ride.returnToRide() }
                } label:{
                    modeLabel(walk).foregroundStyle(.secondary)
                        .contentShape(Rectangle().inset(by:-4))
                }.buttonStyle(.plain)
                 .accessibilityAddTraits(ride.walkMap == walk ? .isSelected : [])
                 .accessibilityIdentifier(walk ? "walkMode" : "rideMode")
            }
        }
        .overlay {
            // Keep the text fixed. A single moving mask reveals white ink
            // exactly where the green selection passes under either label.
            HStack(spacing:0) { modeLabel(false); modeLabel(true) }
                .foregroundStyle(.white).background(Color.pine)
                .mask(alignment:.leading) {
                    Capsule().frame(width:segmentWidth)
                        .offset(x:ride.walkMap ? segmentWidth : 0)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(4).background(Color(uiColor:.systemBackground),in:.capsule)
        .shadow(color:.black.opacity(0.12),radius:6,y:2)
    }
    private func togglePerspective() {
        if ride.follow && !ride.walkMap { viewMode = angled ? .ahead : .perspective }
        else { browsingTilt.toggle() }
    }

    private var perspectiveLabel: some View {
        Text(angled ? "2D" : "3D").font(.system(size:16,weight:.heavy,design:.rounded))
    }

    @ViewBuilder func controls(top: Double) -> some View {
        VStack {
            if ride.active && !ride.walkMap {
                HStack(spacing:0) {
                    Guidance()
                    Rectangle().fill(.white.opacity(0.27)).frame(width:1).padding(.vertical,14)
                    Button(action:togglePerspective) {
                        perspectiveLabel.foregroundStyle(.white)
                            .frame(width:61).frame(maxHeight:.infinity)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("perspective")
                }
                .fixedSize(horizontal:false,vertical:true)
                .background(ride.offRoute ? Color(hex:0xA84419) : Color(hex:0x075841),in:RoundedRectangle(cornerRadius:22))
                .shadow(color:.black.opacity(0.2),radius:5,y:2)
            } else {
                HStack {
                    if ride.browsing {
                        settings
                        Spacer()
                    } else {
                        if ride.active {
                            settings
                        } else {
                            button("xmark",t("Close route","Закрити маршрут")) { ride.browseMap() }
                                .accessibilityIdentifier("closeRoute")
                        }
                        Spacer()
                        modePicker
                        Spacer()
                    }
                    Button(action:togglePerspective) {
                        perspectiveLabel.frame(width:46,height:46)
                            .foregroundStyle(angled ? Color.white : Color.primary)
                            .background(angled ? Color.pine : Color(uiColor:.systemBackground),in:Circle())
                            .shadow(color:.black.opacity(0.15),radius:6,y:2)
                    }.buttonStyle(.plain).accessibilityIdentifier("perspective")
                }
            }
            NavigationAccessory()
            if ride.walkMap, let place = ride.nearbyDestination {
                HStack(spacing:10) {
                    Image(systemName:place.icon).foregroundStyle(Color.pine)
                    VStack(alignment:.leading,spacing:2) {
                        Text(place.title).font(.headline)
                        Text(place.minutes.map { String($0) + t(" min walk"," хв пішки") + " · " + distanceText(place.meters) }
                             ?? (distanceText(place.meters) + t(" · straight line"," · по прямій")))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength:0)
                    Button { ride.overview() } label: {
                        Image(systemName:"xmark").frame(width:44,height:44)
                    }.accessibilityLabel(t("Close place","Закрити місце")).accessibilityIdentifier("closePlace")
                }.padding(.leading,16).padding(.vertical,6).padding(.trailing,4)
                    .background(Color(uiColor:.systemBackground),in:RoundedRectangle(cornerRadius:20))
                    .shadow(color:.black.opacity(0.1),radius:6,y:2)
            }
            Spacer(minLength:2)
            HStack(alignment:.bottom) {
                VStack(alignment:.leading,spacing:10) {
                    if !ride.browsing && !(ride.active && ride.walkMap) { settings }
                    if !ride.follow {
                        NorthButton(dial:dial).frame(width:46,height:46)
                    } else if ride.active && !ride.walkMap {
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
                    if !ride.browsing {
                        button("arrow.up.left.and.arrow.down.right",t("Full route","Увесь маршрут")) { ride.overview() }
                            .accessibilityIdentifier("overview")
                    }
                    Button { ride.panel = .sources } label: {
                        Text("© OpenStreetMap").font(.system(size:10,weight:.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal,6).padding(.vertical,4).background(.regularMaterial,in:.capsule)
                    }
                }
                Spacer()
                VStack(alignment:.trailing, spacing:10) {
                    if ride.walkMap {
                        Button { ride.panel = .nearby } label: {
                            Label(t("Nearby","Поруч"),systemImage:"binoculars.fill")
                                .font(.subheadline.bold()).foregroundStyle(Color.pine)
                                .padding(.horizontal,16).frame(minHeight:46)
                                .background(Color(uiColor:.systemBackground),in:.capsule)
                                .shadow(color:.black.opacity(0.12),radius:6,y:2)
                        }.buttonStyle(.plain).accessibilityLabel(t("Explore nearby","Що поруч"))
                            .accessibilityIdentifier("nearby")
                    } else if ride.active && !ride.previewing && !ride.restoredWalking && !ride.showingSavedWalkAction {
                        Button { ride.parkAndExplore() } label: {
                            Label(t("Park & Explore","Зупинка й прогулянка"),systemImage:"figure.walk")
                                .labelStyle(TightLabel())
                                .font(.system(.subheadline,design:.rounded,weight:.bold))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(.white).padding(.horizontal,16).frame(minHeight:46)
                                .background(Color.pine,in:.capsule)
                                .shadow(color:.black.opacity(0.17),radius:6,y:2)
                        }.buttonStyle(.plain).accessibilityIdentifier("quickWalk")
                    } else if ride.previewing && !ride.walkMap {
                        button("figure.walk",t("Switch to walking","Перейти до прогулянки")) { ride.walk() }.accessibilityIdentifier("quickWalk")
                    } else if !ride.active && !ride.walkMap && !ride.browsing {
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
                            ride.recenterRide()
                        } else { ride.locate() }
                    } label: { Disk(symbol:ride.follow ? "location.fill" : "location", label:t("My location","Моє місце"),selected:ride.follow) }
                        .buttonStyle(.plain).accessibilityIdentifier("locate")
                    }
                }
            }
            if ride.browsing && suggestRide {
                suggestion.padding(.top,6)
                    .transition(.move(edge:.bottom).combined(with:.opacity))
            }
        }.padding(.horizontal,15).padding(.top,max(10,top+6)).padding(.bottom,ride.browsing ? 15 : 43)
    }

    private var settings: some View {
        button("slider.horizontal.3",t("Map settings","Налаштування")) { ride.panel = .settings }
            .accessibilityIdentifier("settings")
    }

    private var suggestion: some View {
        HStack(spacing:0) {
            Button { ride.showRoute() } label: {
                HStack(spacing:12) {
                    if ride.trip == nil {
                        Photo(key:"park").frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:14))
                    } else {
                        Image(systemName:"bicycle").font(.title3.bold()).foregroundStyle(Color.accent)
                            .frame(width:48,height:48).background(Color.accent.opacity(0.1),in:RoundedRectangle(cornerRadius:14))
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(ride.trip?.title ?? "Het Leen")
                            .font(.system(.headline,design:.rounded)).foregroundStyle(.primary)
                        Text((ride.trip == nil ? t("Suggested ride","Пропонуємо маршрут") : t("Last route","Останній маршрут"))
                             + " · " + km(ride.track.length))
                            .font(.subheadline).foregroundStyle(.secondary).minimumScaleFactor(0.78)
                    }.lineLimit(1)
                    Spacer(minLength:0)
                    Image(systemName:"chevron.right").font(.subheadline.bold()).foregroundStyle(Color.accent)
                }.padding(.trailing,12).contentShape(Rectangle())
            }.accessibilityIdentifier("openSuggestion")
            Divider().frame(height:26)
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { suggestRide = false }
            } label: {
                Image(systemName:"xmark").font(.subheadline.bold()).foregroundStyle(.secondary)
                    .frame(width:44,height:48).contentShape(Rectangle())
            }.accessibilityLabel(t("Hide ride suggestions","Приховати пропозиції маршрутів"))
             .accessibilityIdentifier("hideSuggestion")
        }.buttonStyle(.plain)
         .padding(.vertical,10).padding(.leading,10).padding(.trailing,7)
         .background(Color(uiColor:.systemBackground),in:RoundedRectangle(cornerRadius:23))
         .shadow(color:.black.opacity(0.14),radius:8,y:3)
    }
}
struct TightLabel: LabelStyle {
    func makeBody(configuration:Configuration)->some View {
        HStack(spacing:6) { configuration.icon; configuration.title }
    }
}
