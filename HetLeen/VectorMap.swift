import SwiftUI
@preconcurrency import MapLibre

@MainActor extension MLNStyle {
    func setWalkingLayers(visible:Bool) {
        for id in ["walk-net","walking_junctions-disc","walking_junctions-ref"] {
            layer(withIdentifier:"area-0-"+id)?.isVisible = visible
        }
    }
}

/// One translucent centre for the entire route. Progress changes the edges
/// only, so riding over a road never adds a second wash of colour to it.
struct CyclingStroke {
    enum Part { case center, edge, riddenEdge }
    static let centerWidth = 6.6
    let color: Int
    let opacity: Double
    let width: Double
    let gap: Double

    init(_ part: Part, theme: MapTheme) {
        let dark = theme == .night, contrast = theme == .contrast
        switch part {
        case .center:
            color = dark ? 0x28E9B5 : contrast ? 0x007D58 : 0x00AF83
            opacity = contrast ? 0.67 : 0.53
            width = Self.centerWidth
            gap = 0
        case .edge, .riddenEdge:
            let done = part == .riddenEdge
            color = done ? (dark ? 0x79928D : 0x8C9C9E) : (dark ? 0x70FFD0 : 0x00684F)
            opacity = done || contrast ? 1 : 0.86
            width = contrast ? 1.85 : 1.35
            gap = Self.centerWidth
        }
    }
}

@MainActor extension VectorStyle {
    func addCyclingStroke(_ part:CyclingStroke.Part, in style:MLNStyle, source:MLNShapeSource, name:String) {
        let ink = CyclingStroke(part, theme:theme)
        let layer = MLNLineStyleLayer(identifier:name,source:source)
        layer.lineColor = NSExpression(forConstantValue:UIColor(Color(hex:ink.color)))
        layer.lineOpacity = NSExpression(forConstantValue:ink.opacity)
        layer.lineWidth = NSExpression(forConstantValue:ink.width)
        if ink.gap > 0 { layer.lineGapWidth = NSExpression(forConstantValue:ink.gap) }
        layer.lineJoin = NSExpression(forConstantValue:"round")
        layer.lineCap = NSExpression(forConstantValue:"round")
        // Put the Atlas dots themselves above both strokes. Other themes
        // use a continuous highway line which stays underneath the tint.
        if theme == .atlas, highways, let dots = style.layer(withIdentifier:"area-0-f-highway") {
            style.insertLayer(layer,below:dots)
        } else { style.addLayer(layer) }
    }

    func installSymbols(in style:MLNStyle) {
        guard theme == .atlas, highways else { return }
        let badge = UIGraphicsImageRenderer(size:CGSize(width:36,height:22)).image { _ in
            let border = UIBezierPath(roundedRect:CGRect(x:0.7,y:0.7,width:34.6,height:20.6),cornerRadius:5)
            UIColor(Color(hex:MapTheme.atlas.cycling.highway)).setFill()
            border.fill()
            UIColor.white.setStroke()
            border.lineWidth = 1.4
            border.stroke()
        }
        style.setImage(badge,forName:VectorStyle.badgeName)
        let space = UIGraphicsImageRenderer(size:CGSize(width:12,height:12)).image { _ in }
        style.setImage(space,forName:VectorStyle.guideSpace)
    }

    // Reserve clearance in MapLibre's collision pass so the GPX cannot
    // cut a shield in half. The symbol itself is transparent.
    func reserveTrack(in style:MLNStyle, source:MLNShapeSource, name:String) {
        guard theme == .atlas, highways else { return }
        let space = MLNSymbolStyleLayer(identifier:name,source:source)
        space.iconImageName = NSExpression(forConstantValue:VectorStyle.guideSpace)
        space.symbolPlacement = NSExpression(forConstantValue:"line")
        space.symbolSpacing = NSExpression(forConstantValue:22)
        space.iconAllowsOverlap = NSExpression(forConstantValue:true)
        space.iconIgnoresPlacement = NSExpression(forConstantValue:false)
        style.addLayer(space)
    }
}

struct VectorMap: UIViewRepresentable {
    @Environment(\.scenePhase) private var phase
    let ride: Ride
    let style: VectorStyle
    var showSights = true
    let dial: NorthDial
    let wantsPhone: Bool
    let showsCourse: Bool
    var mode: ViewMode
    var pitch: Double
    var autoZoom: Bool
    var locked: Bool
    var zoom: Int
    // Read changing inputs in SwiftUI's observation scope.
    var reset: UUID
    var browsing: Bool
    var walking: Bool
    var includesParkWalk: Bool
    var showTrails: Bool
    var reduceMotion: Bool
    var progress: Double
    var position: Geo?
    var heading: Double
    var northUp: Bool
    var following: Bool
    var parking: Geo?
    var visited: Set<Int>
    var arrivals: [Int?] = []
    var routeRevision: Int
    var walkStopID: Int?
    var destination: WalkNearby.Destination? = nil
    var trailVersion = 0
    var saver = false
    var rejoinRevision = 0
    var onPitch: (Double) -> Void
    // A tick on the dashboard can invalidate the surrounding view without
    // changing a single map input. Keep these ticks away from the renderer.
    func hasSameScene(as other:VectorMap) -> Bool {
        ride === other.ride && reset == other.reset && routeRevision == other.routeRevision && walkStopID == other.walkStopID &&
        wantsPhone == other.wantsPhone && showsCourse == other.showsCourse &&
        showSights == other.showSights && showTrails == other.showTrails && reduceMotion == other.reduceMotion && destination == other.destination &&
        trailVersion == other.trailVersion && saver == other.saver && rejoinRevision == other.rejoinRevision &&
        browsing == other.browsing && walking == other.walking && includesParkWalk == other.includesParkWalk &&
        style == other.style && zoom == other.zoom &&
        following == other.following && position == other.position && progress == other.progress &&
        heading == other.heading && pitch == other.pitch && mode == other.mode &&
        northUp == other.northUp && locked == other.locked && autoZoom == other.autoZoom &&
        visited == other.visited && parking == other.parking && arrivals == other.arrivals
    }
    func makeUIView(context:Context) -> Atlas { Atlas(self) }
    func updateUIView(_ view: Atlas, context:Context) {
        // Keep the last rendered configuration while hidden. On foreground
        // refresh() compares it with the newest fix and catches up once.
        let visible = phase == .active && ride.tab == 0
        if visible { view.refresh(self) }
        view.setCompassActive(visible && wantsPhone && ride.panel == nil && ride.finishedRide == nil)
    }
    static func dismantleUIView(_ view: Atlas, coordinator: ()) { view.close() }
}

@MainActor final class Atlas: UIView, @preconcurrency MLNMapViewDelegate {
    private let map: MLNMapView
    private var config: VectorMap
    private var ride: Ride { config.ride }
    private var files: [URL] = []
    private var ready = false
    private var framed = false
    private var easeOnLayout = false
    private var cameraMove: UUID?
    private var progressSource: MLNShapeSource?
    // Retain the exact objects we update. A fresh style lookup may return
    // a different wrapper with a nil shape even while a line is rendered.
    private var liveSources: [String:MLNShapeSource] = [:]
    private var drawnWalkID: Int?
    private var lastProgress = -100.0
    private var lastPosition: Geo?
    private var manualZoom: Double?
    private var browseCamera: (center:Geo, zoom:Double)?
    private var activePack: MapPack?
    private typealias Pin = (Geo,UIButton,CGPoint,alternate:CGPoint?)
    private var buttons: [Pin] = []
    private var ridePins: [Pin] = []
    private var heritage: [(Geo,UIButton)] = []
    private var arrivalLabels: [(index:Int,pin:UIButton,label:UILabel)] = []
    private let dot = UIImageView()
    private let fan = BearingFan()
    private let compass = PhoneBearing()
    private var compassActive = false
    private let arrow = UIImage(systemName:"location.north.fill",withConfiguration:UIImage.SymbolConfiguration(pointSize:16,weight:.bold))
    private let arrows = CAShapeLayer()
    private var anchors = ArrowCache()
    private var isTilting = false
    private var track: Track { config.walking ? (ride.walkTrack ?? ride.track) : ride.track }
    private var packs = MapPack.all()
    private let outside = UILabel()

    init(_ state: VectorMap) {
        config = state
        let location = state.browsing ? Self.browseCenter(state.ride,packs:packs) : state.ride.focusPoint ?? state.ride.track.points[0]
        activePack = Self.nearest(location, in:packs)
        let url = try? state.style.write(packs:activePack.map { [$0] } ?? [])
        map = MLNMapView(frame:CGRect(x:0,y:0,width:390,height:570),styleURL:url)
        super.init(frame:.zero)
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorReview.reviewsMap { Self.reviewMap = self }
        #endif
        if let url { files.append(url) }
        map.delegate = self
        map.automaticallyAdjustsContentInset = false
        map.maximumPitch = 70
        map.preferredFramesPerSecond = state.saver && !state.walking ? .lowPower : .default
        map.prefetchesTiles = !state.saver || state.walking
        map.maximumZoomLevel = 20
        map.minimumZoomLevel = 1
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        map.compassView.isHidden = true
        map.isPitchEnabled = !state.locked
        map.isScrollEnabled = !state.locked
        map.isZoomEnabled = !state.locked
        map.isRotateEnabled = !state.locked
        map.toleranceForSnappingToNorth = 3
        state.dial.map = map
        state.dial.reduceMotion = state.reduceMotion
        addSubview(map)
        clipsToBounds = true
        arrows.fillColor = UIColor.clear.cgColor
        arrows.strokeColor = UIColor.white.cgColor
        arrows.lineWidth = 2.1
        arrows.lineJoin = .round
        arrows.lineCap = .round
        layer.addSublayer(arrows)
        dot.frame.size = CGSize(width:32,height:32)
        dot.image = arrow
        addSubview(fan)
        compass.changed = { [weak self] in self?.pointIndicator(sensorChange:true) }
        dot.backgroundColor = .systemBlue; dot.tintColor = .white; dot.layer.cornerRadius = 16
        dot.layer.borderColor = UIColor.white.cgColor; dot.layer.borderWidth = 3
        dot.contentMode = .center; dot.layer.shadowOpacity = 0.23; dot.layer.shadowRadius = 3
        addSubview(dot)
        outside.backgroundColor = .secondarySystemBackground; outside.font = .preferredFont(forTextStyle:.caption1)
        updateCoverageLabel()
        outside.layer.cornerRadius = 7; outside.clipsToBounds = true
        addSubview(outside)
        rebuildButtons()
        rebuildSights()
    }
    required init?(coder:NSCoder) { fatalError() }
    private func updateCoverageLabel() {
        outside.text = config.browsing
            ? t("  Outside saved maps  ","  Поза збереженими картами  ")
            : t("  GPX only · Outside offline maps  ","  Лише GPX · Поза офлайн-картами  ")
        outside.sizeToFit()
    }
    static func browseCenter(_ ride:Ride, packs:[MapPack]) -> Geo {
        // An imported GPX can be anywhere. Never open to an empty tile set.
        for point in [ride.focusPoint, ride.trip?.track.points.first].compactMap({ $0 }) {
            if packs.contains(where:{ $0.contains(point) }) { return point }
        }
        return Track.loop.points[0]
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        compass.setActive(window != nil && compassActive)
    }
    func setCompassActive(_ active:Bool) {
        guard compassActive != active else { return }
        compassActive = active
        compass.setActive(active && window != nil)
    }
    func close() {
        compass.changed = nil
        setCompassActive(false)
        config.dial.map = nil
        cameraMove = nil
        map.delegate = nil
        for file in files { try? FileManager.default.removeItem(at:file) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let changed = map.frame.size != bounds.size
        map.frame = bounds
        // A resize must not reset the user's pan, zoom or tilt in Explore.
        if changed && !config.browsing { framed = false }
        let ease = easeOnLayout
        easeOnLayout = false
        updateCamera(ease:ease)
        project()
    }
    // Only one regional source at a time. Adjacent archives share tile
    // coordinates at low zoom. Rendering their clips together can hide streets.
    private static func nearest(_ location:Geo, in packs:[MapPack]) -> MapPack? {
        let matching = packs.filter { $0.contains(location) }
        return (matching.isEmpty ? packs : matching).min { location.meters(to:$0.center) < location.meters(to:$1.center) }
    }
    private func showArea(_ point: Geo, force: Bool = false) {
        if !force, activePack?.contains(point) == true { return }
        let area = Self.nearest(point,in:packs)
        guard force || area?.id != activePack?.id else { return }
        do {
            let url = try config.style.write(packs:area.map { [$0] } ?? [])
            activePack = area
            files.append(url); ready = false; progressSource = nil
            liveSources.removeAll()
            map.styleURL = url
        } catch {
            Task { @MainActor in self.ride.message = error.localizedDescription }
        }
    }
    func refresh(_ next: VectorMap) {
        let old = config
        config = next
        guard !next.hasSameScene(as:old) else { return }
        if (next.saver && !next.walking) != (old.saver && !old.walking) {
            map.preferredFramesPerSecond = next.saver && !next.walking ? .lowPower : .default
            map.prefetchesTiles = !next.saver || next.walking
        }
        next.dial.reduceMotion = next.reduceMotion
        if map.isRotateEnabled == next.locked { map.isRotateEnabled = !next.locked }
        if map.isPitchEnabled == next.locked { map.isPitchEnabled = !next.locked }
        if map.isScrollEnabled == next.locked { map.isScrollEnabled = !next.locked }
        if map.isZoomEnabled == next.locked { map.isZoomEnabled = !next.locked }
        if next.style != old.style {
            packs = MapPack.all()
            let c = map.centerCoordinate
            showArea(Geo(c.latitude,c.longitude),force:true)
        }
        if old.browsing != next.browsing {
            updateCoverageLabel()
            if old.browsing && framed {
                let center = map.centerCoordinate
                browseCamera = (Geo(center.latitude,center.longitude),map.zoomLevel)
            }
        }
        if old.showTrails != next.showTrails, ready, let style = map.style {
            style.setWalkingLayers(visible:config.showTrails)
        }
        let routeChanged = old.routeRevision != next.routeRevision || old.includesParkWalk != next.includesParkWalk
        let geometry = old.browsing != next.browsing || old.walking != next.walking ||
            routeChanged || old.walkStopID != next.walkStopID
        let destinationChanged = old.destination != next.destination
        let changed = geometry || next.reset != old.reset || destinationChanged
        if old.routeRevision != next.routeRevision { anchors = ArrowCache() }
        let timingChanged = old.arrivals.isEmpty != next.arrivals.isEmpty
        if routeChanged || next.visited != old.visited || next.browsing || timingChanged || next.parking != old.parking {
            ridePins.removeAll()
        }
        if old.showSights != next.showSights || geometry { rebuildSights() }
        if geometry || destinationChanged || next.visited != old.visited || next.parking != old.parking || timingChanged {
            rebuildButtons()
        } else if old.arrivals != next.arrivals { updateArrivalLabels() }
        if destinationChanged && !geometry && ready { updateDestination() }
        if changed {
            // Resolve the destination against the final panel height. Starting
            // before layout would cause a second, abrupt camera reset on resize.
            requestFraming()
            manualZoom = nil
            if geometry, ready, let style = map.style {
                if next.browsing || old.browsing || routeChanged {
                    drawTrack(style)
                } else {
                    updateTrackMode(style)
                }
            }
        }
        if !geometry && (next.trailVersion != old.trailVersion || next.rejoinRevision != old.rejoinRevision), ready, let style = map.style {
            refreshDetours(style)
        }
        if old.zoom != next.zoom {
            cameraMove = nil
            manualZoom = min(20,max(1,map.zoomLevel + 0.82*Double(next.zoom-old.zoom)))
            map.setZoomLevel(manualZoom!, animated:!next.reduceMotion)
        }
        if old.mode != next.mode || next.northUp != old.northUp || next.pitch != old.pitch || next.autoZoom != old.autoZoom {
            lastPosition = nil
            if next.following && !changed {
                requestFraming()
            } else if !changed {
                applyOverviewPitch()
            }
        }
        updateCamera()
        updateProgress()
        project()
    }
    #if DEBUG && targetEnvironment(simulator)
    // Keep the same geographic extent for visual checks across themes.
    static weak var reviewMap: Atlas?
    func reviewCamera(at point: Geo, zoom: Double, pitch: Double, heading: Double = 0, animated: Bool = false) {
        guard SimulatorReview.reviewsMap else { return }
        showArea(point)
        framed = true
        let altitude = MLNAltitudeForZoomLevel(zoom,pitch,point.lat,map.bounds.size)
        let camera = MLNMapCamera(lookingAtCenter:point.cl,altitude:altitude,pitch:pitch,heading:heading)
        let token = UUID()
        cameraMove = token
        map.setCamera(camera,withDuration:animated ? 1.6 : 0,
                      animationTimingFunction:CAMediaTimingFunction(name:.easeInEaseOut),
                      edgePadding:.zero) { [weak self] in
            guard let self, self.cameraMove == token else { return }
            self.cameraMove = nil
        }
        config.onPitch(pitch)
    }
    var reviewPosition: String {
        "\(map.zoomLevel) \(map.camera.pitch) \(map.centerCoordinate.latitude) \(map.centerCoordinate.longitude)"
    }
    func mapViewDidFinishRenderingFrame(_ mapView:MLNMapView, fullyRendered:Bool) {
        SimulatorReview.mapFrame(walking:config.walking)
    }
    #endif
    func mapView(_ mapView:MLNMapView,didFinishLoading style:MLNStyle) {
        #if DEBUG && targetEnvironment(simulator)
        SimulatorReview.styleLoaded()
        #endif
        config.style.installSymbols(in:style)
        ready = true
        while files.count > 1 { try? FileManager.default.removeItem(at:files.removeFirst()) }
        style.setWalkingLayers(visible:config.showTrails)
        drawTrack(style)
        updateCamera()
        project()
    }
    func mapView(_ mapView: MLNMapView, didFailLoadingMapWithError error:Error) {
        ride.message = t("Offline map error","Помилка офлайн-карти") + " · " + error.localizedDescription
    }
    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason:MLNCameraChangeReason, animated:Bool) {
        if !reason.intersection([.gestureTilt,.gestureRotate,.gesturePan,.gesturePinch,.gestureZoomIn,.gestureZoomOut,.gestureOneFingerZoom]).isEmpty {
            cameraMove = nil
        }
        if reason.contains(.gestureTilt) { isTilting = true }
        let freeGesture = reason.contains(.gestureRotate) || (!isTilting &&
            !reason.intersection([.gesturePan,.gesturePinch,.gestureZoomIn,.gestureZoomOut,.gestureOneFingerZoom]).isEmpty)
        if freeGesture && config.following && !config.locked {
            let reset = config.reset
            Task { @MainActor [weak self] in
                guard let self, self.config.reset == reset else { return }
                self.ride.follow = false
            }
        }
    }
    func mapViewRegionIsChanging(_ mapView: MLNMapView) { project() }
    func mapView(_ mapView:MLNMapView,regionDidChangeWith reason:MLNCameraChangeReason, animated:Bool) {
        if isTilting || reason.contains(.gestureTilt) {
            isTilting = false
            if !config.locked {
                let pitch = map.camera.pitch
                // Commit once, after the native two-finger gesture ends. Writing
                // AppStorage on each frame would fight the gesture and wake SwiftUI.
                let reset = config.reset
                Task { @MainActor [weak self] in
                    guard let self, self.config.reset == reset else { return }
                    self.config.onPitch(pitch)
                }
            }
        }
        let c = map.centerCoordinate
        if framed { showArea(Geo(c.latitude,c.longitude)) }
        project()
    }

    private func requestFraming() {
        cameraMove = nil
        easeOnLayout = true
        framed = false
        setNeedsLayout()
    }

    // Tapping 3D mid-zoom should tilt the destination. Using the intermediate
    // camera here would cancel the move and strand the map between routes.
    private func applyOverviewPitch() {
        guard !config.following, framed, cameraMove == nil, !isTilting, !map.isGestureInProgress else { return }
        let target = config.mode == .perspective ? config.pitch : 0
        let camera = map.camera
        guard abs(camera.pitch-target) > 0.1 else { return }
        camera.pitch = target
        map.setCamera(camera,animated:!config.reduceMotion)
    }

    private func move(_ camera:MLNMapCamera, padding:UIEdgeInsets = .zero, ease:Bool, followDuration:Double = 0) {
        guard ease, ready, !config.reduceMotion else {
            map.setCamera(camera,withDuration:followDuration,animationTimingFunction:CAMediaTimingFunction(name:.linear),
                          edgePadding:padding,completionHandler:nil)
            return
        }
        let token = UUID()
        cameraMove = token
        map.setCamera(camera,withDuration:0.46,animationTimingFunction:CAMediaTimingFunction(name:.easeInEaseOut),
                      edgePadding:padding) { [weak self] in
            guard let self, self.cameraMove == token else { return }
            self.cameraMove = nil
            self.updateCamera()
            self.applyOverviewPitch()
        }
    }

    private func updateCamera(ease:Bool = false) {
        // GPS and the 10 Hz preview keep updating during a mode change. Let
        // the native camera complete its move, then follow the newest fix.
        guard !easeOnLayout, cameraMove == nil, bounds.width > 110, bounds.height > 130,
              !map.isGestureInProgress, !isTilting else { return }
        if config.following, let pos = config.position {
            showArea(pos)
            let initial = !framed || lastPosition == nil
            let angle = config.northUp || config.walking ? 0 : config.heading
            guard initial || pos != lastPosition || abs(map.direction-angle)>1 else { return }
            let turnZoom = ride.turnCue.map { min(0.82,(125-$0.distance)*0.01) } ?? 0
            let z = manualZoom ?? (config.walking ? 17.1 : config.autoZoom ? max(14.15,16.55-ride.currentSpeed*0.054) + turnZoom : 15.7)
            let tilt = config.mode == .perspective ? config.pitch : 0
            let pad = config.mode == .centered ? 0 : bounds.height * 0.33
            let altitude = MLNAltitudeForZoomLevel(z,tilt,pos.lat,map.bounds.size)
            let camera = MLNMapCamera(lookingAtCenter:pos.cl, altitude:altitude,pitch:tilt,heading:angle)
            lastPosition = pos; framed = true
            move(camera,padding:UIEdgeInsets(top:pad,left:0,bottom:0,right:0),ease:ease,
                 followDuration:initial ? 0 : ride.previewing ? 0.10 : 0.55)
        } else if !framed {
            framed = true; lastPosition = nil
            let camera: MLNMapCamera
            let log = config.walking && ride.focusPoint == nil ? ride.walkSegments.flatMap { $0 } : []
            let fitTrail = log.count > 1 && (ride.retracing || ride.walkTrack == nil)
            let freeWalkCenter:Geo? = config.walking && ride.walkTrack == nil && !fitTrail
                ? ride.bike ?? ride.walkPoint ?? config.position ?? ride.track.at(ride.progress) : nil
            let inspection = ride.inspectedWalkID.flatMap { ride.plannedWalk(at:$0, includingSkipped:true) }
            if config.browsing {
                var point = Self.browseCenter(ride,packs:packs)
                var zoom = ride.focusPoint == nil ? 13.5 : 15.3
                if ride.focusPoint == nil, let saved = browseCamera, packs.contains(where:{ $0.contains(saved.center) }) {
                    point = saved.center
                    zoom = saved.zoom
                }
                showArea(point)
                let altitude = MLNAltitudeForZoomLevel(zoom,0,point.lat,bounds.size)
                camera = MLNMapCamera(lookingAtCenter:point.cl,altitude:altitude,pitch:0,heading:0)
            } else if let point = ride.focusPoint ?? freeWalkCenter, inspection?.path == nil,
                      (config.destination?.path?.count ?? 0) < 2 {
                showArea(point)
                let alt = MLNAltitudeForZoomLevel(config.walking ? 17:15.3,0,point.lat,bounds.size)
                camera = MLNMapCamera(lookingAtCenter:point.cl,altitude:alt,pitch:0,heading:0)
            } else {
                var points = track.points
                if let destination = config.destination, let path = destination.path, path.count > 1 {
                    points = path + [destination.point]
                } else if let inspection, let walk = inspection.path {
                    // An explicit Show walk request takes priority over the recorded
                    // trail. The user's retrace stays available through Full route.
                    points = walk.points + [inspection.stop.point]
                } else if fitTrail { points = log + [ride.bike,config.position].compactMap { $0 } }
                else if config.walking, ride.trip == nil { points.append(contentsOf:ParkData.pois.map(\.point)) }
                else if !config.walking {
                    for walk in ride.plannedWalks {
                        if let path = walk.path { points.append(contentsOf:path.points) }
                    }
                }
                guard let first = points.first else { return }
                var sw = first, ne = first
                for p in points.dropFirst() {
                    sw.lat = min(sw.lat,p.lat); sw.lon = min(sw.lon,p.lon)
                    ne.lat = max(ne.lat,p.lat); ne.lon = max(ne.lon,p.lon)
                }
                let area = MLNCoordinateBounds(sw:sw.cl,ne:ne.cl)
                let v = min(130,bounds.height*0.24), h = fitTrail ? min(86,bounds.width*0.22) : min(50,bounds.width*0.14)
                showArea(Geo((area.sw.latitude+area.ne.latitude)/2,(area.sw.longitude+area.ne.longitude)/2))
                let flat = map.camera
                flat.heading = 0
                flat.pitch = 0
                let extra = config.destination == nil ? 0 : min(62,bounds.height*0.12)
                var padding = UIEdgeInsets(top:v+extra,left:h,bottom:v*0.80,right:h)
                if inspection != nil && !config.walking {
                    // Leave room for both guidance rows, the map buttons
                    // and the cycling controls above the panel.
                    padding = UIEdgeInsets(top:min(258,bounds.height*0.48),left:min(84,bounds.width*0.22),
                                           bottom:min(124,bounds.height*0.24),right:min(58,bounds.width*0.15))
                }
                camera = map.camera(flat,fitting:area,edgePadding:padding)
            }
            move(camera,ease:ease)
        }
    }
    private func shape(_ legs:[[Geo]]) -> MLNShape {
        let lines: [MLNPolyline] = legs.compactMap { leg in
            guard leg.count > 1 else { return nil }
            var coordinates = leg.map(\.cl)
            return MLNPolyline(coordinates:&coordinates,count:UInt(coordinates.count))
        }
        return MLNMultiPolyline(polylines:lines)
    }
    private func refreshDetours(_ style:MLNStyle) {
        // A recording and a cycling detour must never share geometry, even
        // for a single frame during a mode switch or a pending tile update.
        func update(_ key:String, _ legs:[[Geo]], layers:[String]) {
            guard let source = liveSources[key] else { return }
            let visible = legs.contains { $0.count > 1 }
            if visible { source.shape = shape(legs) }
            else if source.shape != nil { source.shape = nil }
            for name in layers {
                guard let layer = style.layer(withIdentifier:name), layer.isVisible != visible else { continue }
                layer.isVisible = visible
            }
        }
        let walking = config.walking
        update("breadcrumb", walking ? ride.walkSegments : [], layers:["trail-rim","trail"])
        update("return", walking && ride.retracing ? ride.returnSegments : [], layers:["back"])
        update("rejoin-path", walking ? [] : ride.navigator.rejoin?.segments ?? [], layers:["rejoin-rim","rejoin"])
    }

    // Keep the bike GPX and the most recently selected walk in their native
    // sources. A mode switch only changes visibility and live detours.
    private func updateTrackMode(_ style:MLNStyle) {
        let walking = config.walking
        let planned = walking && ride.walkTrack != nil
        if planned, drawnWalkID != config.walkStopID, let walk = ride.walkTrack,
           let source = style.source(withIdentifier:"foot-guide") as? MLNShapeSource {
            source.shape = shape(walk.segments)
            drawnWalkID = config.walkStopID
        }
        func show(_ names:[String],_ visible:Bool) {
            for name in names {
                guard let layer = style.layer(withIdentifier:name), layer.isVisible != visible else { continue }
                layer.isVisible = visible
            }
        }
        show(["approach","rim","active","done"],!walking)
        // A free walk has no foot-guide. Keep the saved paths underneath
        // the recorded trail until a specific guide is selected.
        show(["walk-outline","walk-overlay"],!planned)
        show(["context-rim","context"],walking && !planned)
        show(["foot-rim","foot-active"],planned)
        show(["guide-space"],!planned)
        show(["foot-space"],planned)
        updateDestination()
        refreshDetours(style)
    }

    private func updateDestination() {
        guard let s = liveSources["nearby"] else { return }
        if let path = config.destination?.path, path.count > 1 { s.shape = shape([path]) }
        else if s.shape != nil { s.shape = nil }
    }

    private func drawTrack(_ style:MLNStyle) {
        liveSources.removeAll()
        for name in ["done","active","rim","context-rim","context","foot-rim","foot-active","approach","walk-outline","walk-overlay","trail-rim","trail","rejoin-rim","rejoin","back","nearby-rim","nearby-path","guide-space","foot-space"] {
            if let layer = style.layer(withIdentifier:name) { style.removeLayer(layer) }
        }
        for name in ["guide","foot-guide","progress","rental","side-tracks","breadcrumb","return","rejoin-path","nearby"] {
            if let source = style.source(withIdentifier:name) { style.removeSource(source) }
        }
        progressSource = nil; lastProgress = -100; drawnWalkID = nil
        guard !config.browsing else { return }
        func line(_ name:String,_ source:MLNShapeSource,_ color:UIColor,_ width:Double,_ dash:Bool = false, dashLength:Double? = nil) {
            let layer = MLNLineStyleLayer(identifier:name,source:source)
            layer.lineColor = NSExpression(forConstantValue:color)
            layer.lineWidth = NSExpression(forConstantValue:width)
            layer.lineJoin = NSExpression(forConstantValue:"round")
            layer.lineCap = NSExpression(forConstantValue:"round")
            if dash || dashLength != nil {
                let unit = dashLength.map { $0 / width } ?? 1.4
                layer.lineDashPattern = NSExpression(forConstantValue:[unit,unit])
            }
            style.addLayer(layer)
        }
        if ride.trip == nil {
            let s = MLNShapeSource(identifier:"rental",shape:shape(ParkData.approach.segments),options:nil)
            style.addSource(s); line("approach",s,UIColor(Color.sea),3,true)
        }
        let s = MLNShapeSource(identifier:"guide",shape:shape(ride.track.segments),options:nil)
        style.addSource(s)
        let night = config.style.theme == .night
        config.style.addCyclingStroke(.edge,in:style,source:s,name:"rim")
        config.style.addCyclingStroke(.center,in:style,source:s,name:"active")
        line("context-rim",s,night ? .black : .white,10)
        line("context",s,UIColor(Color(hex:0x79978F)),4)
        let walking = MLNShapeSource(identifier:"foot-guide",shape:nil,options:nil)
        style.addSource(walking)
        line("foot-rim",walking,night ? .black : .white,10)
        line("foot-active",walking,UIColor(Color.violet),6.6,true)
        config.style.reserveTrack(in:style,source:s,name:"guide-space")
        config.style.reserveTrack(in:style,source:walking,name:"foot-space")
        let p = MLNShapeSource(identifier:"progress",shape:nil,options:nil)
        style.addSource(p); progressSource = p
        config.style.addCyclingStroke(.riddenEdge,in:style,source:p,name:"done")
        updateProgress()
        // Planned paths stay independent of the general walking network.
        // Match the dash spacing across both widths so shared roads show through.
        let walks = ride.visibleWalks.compactMap(\.path).flatMap(\.segments)
        if !walks.isEmpty {
            let foot = MLNShapeSource(identifier:"side-tracks",shape:shape(walks),options:nil)
            style.addSource(foot)
            line("walk-outline",foot,night ? .black : .white,7.6,dashLength:10)
            line("walk-overlay",foot,UIColor(Color(hex:night ? 0xC7A6FF : 0x7543C7)),5,dashLength:10)
        }
        func liveSource(_ id:String) -> MLNShapeSource {
            let source = MLNShapeSource(identifier:id,shape:nil,options:nil)
            style.addSource(source)
            liveSources[id] = source
            return source
        }
        let crumbs = liveSource("breadcrumb")
        let back = liveSource("return")
        let rejoin = liveSource("rejoin-path")
        line("trail-rim",crumbs,night ? .black : .white,10)
        line("trail",crumbs,UIColor(Color.violet),6.5)
        line("rejoin-rim",rejoin,night ? .black : .white,10)
        line("rejoin",rejoin,UIColor(Color(hex:0xD7511A)),6.5)
        line("back",back,.white,3,true)
        let nearby = liveSource("nearby")
        line("nearby-rim",nearby,night ? .black : .white,8)
        line("nearby-path",nearby,.systemBlue,5,true)
        updateTrackMode(style)
    }
    private func updateProgress() {
        let meters = config.progress
        guard !config.walking, let source = progressSource, abs(meters-lastProgress) > 3 || meters == 0 && lastProgress != 0 else { return }
        lastProgress = meters
        guard meters > 0 else { source.shape = nil; return }
        let route = track
        var legs = [[Geo]]()
        for (i,start) in route.segmentStarts.enumerated() where route.chain[start] < meters {
            let segment = route.segments[i]
            if route.chain[start+segment.count-1] <= meters { legs.append(segment) }
            else {
                let end = route.segment(meters)
                if end >= start {
                    legs.append(Array(route.points[start...min(start+segment.count-1,end)]) + [route.at(meters)])
                }
            }
        }
        source.shape = legs.isEmpty ? nil : shape(legs)
    }

    private func pin(_ point:Geo,_ title:String,_ id:String,_ action:Panel,_ offset:CGPoint = .zero,
                     alternate:CGPoint? = nil, size:CGFloat = 32, color:UIColor = UIColor(Color.pine), image:UIImage? = nil, label:String? = nil) {
        let b = UIButton(type:.custom)
        b.accessibilityLabel = title; b.accessibilityIdentifier = id
        b.frame.size = CGSize(width:size,height:size)
        b.layer.cornerRadius = size/2; b.backgroundColor = color
        b.layer.borderWidth = 2.4; b.layer.borderColor = UIColor.white.cgColor
        b.layer.shadowOpacity = 0.18; b.layer.shadowRadius = 2; b.layer.shadowOffset = .init(width:0,height:1)
        b.layer.shadowPath = UIBezierPath(ovalIn:b.bounds).cgPath
        b.tintColor = .white
        if let image {
            b.setImage(image,for:.normal)
            if !image.isSymbolImage {
                b.imageView?.contentMode = .scaleAspectFill
                b.clipsToBounds = true
            }
        }
        if let label {
            b.setTitle(label,for:.normal); b.titleLabel?.font = .systemFont(ofSize:size*0.44,weight:.heavy)
            b.titleLabel?.adjustsFontSizeToFitWidth = true
        }
        b.addAction(UIAction { [weak self] _ in self?.ride.panel = action },for:.touchUpInside)
        insertSubview(b,belowSubview:dot)
        buttons.append((point,b,offset,alternate))
    }
    // Project optional landmarks last so they never displace navigation pins or ETAs.
    private func rebuildSights() {
        for (_,button) in heritage { button.removeFromSuperview() }
        heritage.removeAll(keepingCapacity:true)
        guard config.showSights, !config.browsing, ride.trip == nil else { return }
        let symbol = UIImage.SymbolConfiguration(pointSize:15,weight:.semibold)
        for sight in RouteSight.all {
            let button = UIButton(type:.custom)
            button.bounds.size = CGSize(width:44,height:44)
            let mark = UIImageView(frame:CGRect(x:6,y:6,width:32,height:32))
            mark.contentMode = .center
            mark.image = UIImage(systemName:sight.kind.icon,withConfiguration:symbol)
            mark.tintColor = .white
            mark.backgroundColor = UIColor(sight.kind.tint)
            mark.layer.cornerRadius = 11
            mark.layer.cornerCurve = .continuous
            mark.layer.borderWidth = 2
            mark.layer.borderColor = UIColor.white.cgColor
            mark.layer.shadowOpacity = 0.15
            mark.layer.shadowRadius = 2
            mark.layer.shadowOffset = .init(width:0,height:1)
            mark.layer.shadowPath = UIBezierPath(roundedRect:mark.bounds,cornerRadius:11).cgPath
            button.addSubview(mark)
            button.accessibilityIdentifier = "sight-\(sight.id)"
            button.accessibilityLabel = sight.title
            button.accessibilityValue = sight.location
            button.addAction(UIAction { [weak self] _ in self?.ride.panel = .sight(sight) },for:.touchUpInside)
            button.isHidden = true
            insertSubview(button,belowSubview:dot)
            heritage.append((sight.point,button))
        }
    }

    private func parkingPin(_ bike:Geo) {
        // The parking fix and rider often coincide. Keep the button clear
        // of the blue dot and tether it to the exact parked coordinate.
        let shift = CGPoint(x:-45,y:17)
        pin(bike,t("Parked bikes","Парковка"),"bikePin",.parking,shift,
            size:42,color:.systemBlue,image:UIImage(systemName:"bicycle"))
        guard let badge = buttons.last?.1 else { return }
        let tip = CGPoint(x:badge.bounds.midX-shift.x, y:badge.bounds.midY-shift.y)
        let stem = UIBezierPath()
        stem.move(to:CGPoint(x:badge.bounds.maxX-2,y:badge.bounds.midY-7))
        stem.addLine(to:tip)
        for (color,width) in [(UIColor.white,CGFloat(5)),(.systemBlue,CGFloat(2.5))] {
            let line = CAShapeLayer()
            line.path = stem.cgPath
            line.lineCap = .round
            line.lineWidth = width
            line.strokeColor = color.cgColor
            badge.layer.addSublayer(line)
            let anchor = CAShapeLayer()
            let radius = width + 1
            anchor.path = UIBezierPath(ovalIn:CGRect(x:tip.x-radius,y:tip.y-radius,width:2*radius,height:2*radius)).cgPath
            anchor.fillColor = color.cgColor
            badge.layer.addSublayer(anchor)
        }
    }

    private func rebuildButtons() {
        for item in arrivalLabels { item.label.removeFromSuperview() }
        arrivalLabels.removeAll(keepingCapacity:true)
        buttons.forEach { $0.1.removeFromSuperview() }; buttons.removeAll()
        guard !config.browsing else { return }
        defer { if !config.arrivals.isEmpty && !config.walking { addArrivalLabels() } }
        if config.walking {
            if let place = config.destination {
                pin(place.point,place.title,"nearbyPin",.nearby,size:40,color:.systemBlue,image:UIImage(systemName:place.icon))
            }
            if let bike = config.parking { parkingPin(bike) }
            if ride.trip != nil, let point = ride.walkPoint, let id = ride.walkStopID {
                pin(point,ride.track.stops[id].title,"walkPin",.tripStop(id),size:36,color:UIColor(Color.violet),image:UIImage(systemName:"figure.walk"))
            }
            if ride.trip == nil, ride.walkStopID != nil {
                for p in ParkData.pois { pin(p.point,p.name,p.name,p.kind,color:UIColor(p.color),image:UIImage(systemName:p.icon)) }
            }
        } else if !ridePins.isEmpty {
            buttons = ridePins
            for (_,button,_,_) in buttons { insertSubview(button,belowSubview:dot) }
        } else {
            // Finding a parked bicycle can also be requested from a paused
            // recording. Keep the marker tappable without entering Walk.
            if let bike = config.parking { parkingPin(bike) }
            let isBuiltIn = ride.trip == nil
            var indices: [Int]
            if let trip = ride.trip {
                indices = Array(trip.stops.indices)
            } else { indices = [0,3,7,9,12,2,4,5,6,8,10,11,1,13] }
            // A loop shares its pin. Once riding, tapping it should open the finish.
            if !config.arrivals.isEmpty && ride.track.isLoop {
                let end = ride.track.stops.count - 1
                indices.removeAll { $0 == 0 || $0 == end }
                // Don't hide a saved walk at the start of a loop.
                let shared = ride.plannedWalk(at:0) != nil && ride.plannedWalk(at:end) == nil ? 0 : end
                indices.insert(shared,at:0)
            }
            let walks = Dictionary(uniqueKeysWithValues:ride.visibleWalks.map { ($0.stop.id,$0) })
            // Reserve the start (or shared finish) first. At overview zoom a
            // nearby walking pin can otherwise hide the start of the ride.
            let rest = indices.dropFirst()
            indices = Array(indices.prefix(1)) + rest.filter { walks[$0] != nil } + rest.filter { walks[$0] == nil }
            for id in indices {
                let stop = ride.track.stops[id]
                let custom = ride.trip?.stops[id]
                if let walk = walks[id] {
                    let name = t("Walk","Прогулянка") + " · " + walk.subtitle
                    pin(stop.point,name,"pin\(id)",isBuiltIn ? .checkpoint(id) : .tripStop(id),CGPoint(x:0,y:-24),
                        alternate:CGPoint(x:-26,y:4),size:38,color:UIColor(Color.violet),image:UIImage(systemName:"figure.walk"))
                    continue
                }
                let photo = isBuiltIn && [3,7,9,12].contains(id) ? UIImage(named:"Offline/"+Picture.key(id)+".jpg") : custom?.photo.flatMap{UIImage(data:$0)}
                let shift: CGPoint
                if isBuiltIn && id == 12 { shift = CGPoint(x:-26,y:4) }
                else if isBuiltIn && id == 9 { shift = CGPoint(x:10,y:17) }
                else { shift = photo != nil ? CGPoint(x:0,y:-20) : .zero }
                let color = id == 0 || config.visited.contains(id) ? UIColor(Color.pine) : UIColor(Color(hex:0x267E68))
                pin(stop.point,stop.title,"pin\(id)",isBuiltIn ? .checkpoint(id):.tripStop(id),shift,
                    size:photo == nil ? (id == 0 ? 35 : 28) : 49,color:color,image:photo,label:photo == nil ? String(stop.number) : nil)
            }
            if isBuiltIn { pin(ParkData.rental,"Eeklo · Blue-bike","rental",.rental,color:UIColor(Color.sea),image:UIImage(systemName:"bicycle")) }
            ridePins = buttons
        }
    }
    private func addArrivalLabels() {
        for (_,button,_,_) in buttons {
            guard let key = button.accessibilityIdentifier, key.hasPrefix("pin"),
                  let index = Int(key.dropFirst(3)) else { continue }
            let label = UILabel(frame:CGRect(x:0,y:0,width:52,height:23))
            label.font = .monospacedDigitSystemFont(ofSize:13,weight:.bold)
            label.textColor = UIColor(Color(hex:0x075841))
            label.backgroundColor = .white
            label.textAlignment = .center
            label.layer.cornerRadius = 9
            label.layer.borderWidth = 1
            label.layer.borderColor = label.textColor.withAlphaComponent(0.32).cgColor
            label.clipsToBounds = true
            label.isAccessibilityElement = false
            label.isHidden = true
            label.isUserInteractionEnabled = true
            label.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(openArrival(_:))))
            insertSubview(label,belowSubview:dot)
            arrivalLabels.append((index,button,label))
        }
        updateArrivalLabels()
    }

    @objc private func openArrival(_ tap: UITapGestureRecognizer) {
        arrivalLabels.first { $0.label === tap.view }?.pin.sendActions(for:.touchUpInside)
    }

    private func updateArrivalLabels() {
        for (index,button,label) in arrivalLabels {
            let text = config.arrivals.indices.contains(index) ? config.arrivals[index].map(clock) : nil
            if label.text != text { label.text = text }
            button.accessibilityValue = text.map { t("ETA ","Прогноз ") + $0 }
        }
    }

    // Project a short ray through the camera, so the cone also points along
    // the right street when the map is tilted or the rider is off-centre.
    private func relativeAngle(_ degrees:Double, at p:Geo) -> CGFloat {
        let a = degrees * .pi / 180
        let target = Geo(p.lat + cos(a)*12/111195,
                         p.lon + sin(a)*12/(111195*max(0.01,cos(p.lat * .pi / 180))))
        return Bearing.angle(from:dot.center,toward:map.convert(target.cl,toPointTo:map),
                             fallback:Bearing.difference(degrees,map.direction))
    }

    private func pointIndicator(sensorChange:Bool = false) {
        guard !dot.isHidden, let point = config.position else { fan.isHidden = true; return }
        let phone = config.wantsPhone ? compass.degrees : nil
        let hasArrow = config.showsCourse || phone != nil
        if (dot.image != nil) != hasArrow { dot.image = hasArrow ? arrow : nil }
        let animate = sensorChange && !fan.isHidden && !config.reduceMotion
        fan.isHidden = phone == nil
        if let phone {
            fan.center = dot.center
            let turn = CGAffineTransform(rotationAngle:relativeAngle(phone,at:point))
            let update = {
                self.fan.transform = turn
                if !self.config.showsCourse { self.dot.transform = turn }
            }
            if animate {
                UIView.animate(withDuration:0.14,delay:0,options:[.beginFromCurrentState,.curveLinear,.allowUserInteraction],animations:update)
            } else { update() }
        }
        if config.showsCourse {
            dot.transform = CGAffineTransform(rotationAngle:relativeAngle(config.heading,at:point))
        } else if phone == nil { dot.transform = .identity }
    }

    private func project() {
        guard bounds.width>10, bounds.height>10 else { return }
        // Only the map animates. Projected pins and the rider must stay glued
        // to their coordinates, even inside a SwiftUI animation transaction.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        func screen(_ point:Geo) -> CGPoint { map.convert(point.cl,toPointTo:map) }
        let box = bounds.insetBy(dx:-22,dy:-22)
        var used = [CGRect]()
        used.reserveCapacity(buttons.count)
        for (p,b,shift,alternate) in buttons {
            let anchor = screen(p)
            var xy = anchor + shift
            guard xy.x.isFinite, xy.y.isFinite else { b.isHidden = true; continue }
            if let alternate {
                let marker = b.bounds.offsetBy(dx:xy.x-b.bounds.midX,dy:xy.y-b.bounds.midY)
                if used.contains(where: { $0.intersects(marker) }) {
                    xy = anchor + alternate
                }
            }
            guard box.contains(xy) else { b.isHidden = true; continue }
            if b.center != xy { b.center = xy }
            let frame = b.frame
            let hidden = used.contains(where:{$0.intersects(frame)})
            if b.isHidden != hidden { b.isHidden = hidden }
            if !hidden { used.append(frame.insetBy(dx:-2,dy:-2)) }
        }
        if let pos = config.position.map(screen), box.contains(pos) {
            dot.isHidden = false; dot.center = pos
        } else { dot.isHidden = true }
        pointIndicator()
        config.dial.update()
        // Reserve every marker first. Drop the time before hiding a tappable
        // stop or covering the rider. No text layout in the camera callbacks.
        if !arrivalLabels.isEmpty {
            if !dot.isHidden { used.append(dot.frame) }
            let safe = bounds.insetBy(dx:4,dy:4)
            for (_,button,label) in arrivalLabels {
                var visible = false
                if !button.isHidden && label.text != nil && (dot.isHidden || !dot.frame.intersects(button.frame)) {
                    let frame = button.frame
                    for x in [frame.maxX + 3,frame.minX - 3 - label.bounds.width] {
                        let rect = CGRect(origin:CGPoint(x:x,y:frame.midY - label.bounds.midY),size:label.bounds.size)
                        if safe.contains(rect) && !used.contains(where: { $0.intersects(rect) }) {
                            if label.frame != rect { label.frame = rect }
                            used.append(rect)
                            visible = true
                            break
                        }
                    }
                }
                if label.isHidden == visible { label.isHidden = !visible }
            }
        }
        if !heritage.isEmpty {
            let window = map.visibleCoordinateBounds
            for (point,button) in heritage {
                if window.sw.longitude < window.ne.longitude &&
                    (point.lon < window.sw.longitude || point.lon > window.ne.longitude ||
                     point.lat < window.sw.latitude || point.lat > window.ne.latitude) {
                    button.isHidden = true
                    continue
                }
                let xy = screen(point)
                guard xy.x.isFinite, xy.y.isFinite, bounds.contains(xy) else { button.isHidden = true; continue }
                if button.center != xy { button.center = xy }
                let frame = button.frame
                let hidden = (!dot.isHidden && dot.frame.intersects(frame)) || used.contains { $0.intersects(frame) }
                if button.isHidden != hidden { button.isHidden = hidden }
                if !hidden { used.append(frame) }
            }
        }
        let center = map.centerCoordinate
        outside.isHidden = packs.contains { $0.contains(Geo(center.latitude,center.longitude)) }
        outside.center = CGPoint(x:bounds.midX,y:bounds.minY+165)
        // Anchor each arrow to a distance along the original track, never to the moving rider.
        guard !config.walking && !config.browsing else {
            if arrows.path != nil { arrows.path = nil }
            return
        }
        let path = UIBezierPath()
        let route = track
        let window = map.visibleCoordinateBounds
        let candidates = anchors.visible(on:route, progress:config.progress, zoom:map.zoomLevel)
        for mark in candidates {
            // Skip offscreen candidates before projecting through MapLibre.
            let point = mark.point
            if window.sw.longitude < window.ne.longitude && window.sw.latitude < window.ne.latitude &&
                (point.lat < window.sw.latitude-0.0005 || point.lat > window.ne.latitude+0.0005 ||
                 point.lon < window.sw.longitude-0.0008 || point.lon > window.ne.longitude+0.0008) { continue }
            let a = screen(point)
            guard box.contains(a), !used.contains(where:{$0.contains(a)}) else { continue }
            let v = screen(mark.end)-screen(mark.start)
            let angle = atan2(v.y,v.x)
            path.move(to:a + CGPoint(x:-3.2,y:-2.7).turned(angle))
            path.addLine(to:a + CGPoint(x:1,y:0).turned(angle))
            path.addLine(to:a + CGPoint(x:-3.2,y:2.7).turned(angle))
        }
        arrows.path = path.cgPath
    }
}

// Distances are fixed to the original GPX. Camera frames only reproject
// nearby arrow vertices instead of binary-searching the entire route again.
struct ArrowCache {
    struct Mark {
        let point:Geo, start:Geo, end:Geo
    }
    private var step = 0.0
    private var origin = -1
    private var marks = [Mark]()
    mutating func visible(on track:Track, progress:Double, zoom:Double) -> [Mark] {
        let spacing:Double = zoom < 13 ? 1800 : zoom < 15 ? 450 : zoom < 17 ? 112.5 : 56.25
        let chunk = track.length > 120000 ? max(0,Int(progress/10000)) : 0
        if spacing != step || chunk != origin {
            step = spacing
            origin = chunk
            let lo = track.length > 120000 ? max(0,Double(chunk)*10000-25000) : 0
            let hi = track.length > 120000 ? min(track.length,Double(chunk)*10000+35000) : track.length
            let first = max(spacing,ceil(lo/spacing)*spacing)
            marks = stride(from:first,through:hi,by:spacing).compactMap { d in
                let a = track.at(max(0,d-6)), b = track.at(min(track.length,d+6))
                guard a.meters(to:b) <= 13 else { return nil }
                return Mark(point:track.at(d),start:a,end:b)
            }
        }
        return marks
    }
}
