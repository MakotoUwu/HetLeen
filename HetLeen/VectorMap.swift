import SwiftUI
@preconcurrency import MapLibre

struct VectorMap: UIViewRepresentable {
    @Environment(\.scenePhase) private var phase
    let ride: Ride
    let style: VectorStyle
    var mode: ViewMode
    var pitch: Double
    var autoZoom: Bool
    var locked: Bool
    var zoom: Int
    // Read changing inputs in SwiftUI's observation scope.
    var reset: UUID
    var browsing: Bool
    var walking: Bool
    var showTrails: Bool
    var reduceMotion: Bool
    var progress: Double
    var position: Geo?
    var heading: Double
    var northUp: Bool
    var following: Bool
    var parking: Geo?
    var visited: Set<Int>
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
        showTrails == other.showTrails && reduceMotion == other.reduceMotion && destination == other.destination &&
        trailVersion == other.trailVersion && saver == other.saver && rejoinRevision == other.rejoinRevision &&
        browsing == other.browsing && walking == other.walking && style == other.style && zoom == other.zoom &&
        following == other.following && position == other.position && progress == other.progress &&
        heading == other.heading && pitch == other.pitch && mode == other.mode &&
        northUp == other.northUp && locked == other.locked && autoZoom == other.autoZoom &&
        visited == other.visited && parking == other.parking
    }
    func makeUIView(context:Context) -> Atlas { Atlas(self) }
    func updateUIView(_ view: Atlas, context:Context) {
        // Keep the last rendered configuration while hidden. On foreground
        // refresh() compares it with the newest fix and catches up once.
        guard phase == .active, ride.tab == 0 else { return }
        view.refresh(self)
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
    private var drawnWalkID: Int?
    private var lastProgress = -100.0
    private var lastPosition: Geo?
    private var manualZoom: Double?
    private var browseCamera: (center:Geo, zoom:Double)?
    private var activePack: MapPack?
    private typealias Pin = (Geo,UIButton,CGPoint)
    private var buttons: [Pin] = []
    private var ridePins: [Pin] = []
    private let dot = UIImageView()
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
        map.isRotateEnabled = false
        addSubview(map)
        clipsToBounds = true
        arrows.fillColor = UIColor.clear.cgColor
        arrows.strokeColor = UIColor.white.cgColor
        arrows.lineWidth = 2.1
        arrows.lineJoin = .round
        arrows.lineCap = .round
        layer.addSublayer(arrows)
        dot.frame.size = CGSize(width:32,height:32)
        dot.image = UIImage(systemName:"location.north.fill",withConfiguration:UIImage.SymbolConfiguration(pointSize:16,weight:.bold))
        dot.backgroundColor = .systemBlue; dot.tintColor = .white; dot.layer.cornerRadius = 16
        dot.layer.borderColor = UIColor.white.cgColor; dot.layer.borderWidth = 3
        dot.contentMode = .center; dot.layer.shadowOpacity = 0.23; dot.layer.shadowRadius = 3
        addSubview(dot)
        outside.backgroundColor = .secondarySystemBackground; outside.font = .preferredFont(forTextStyle:.caption1)
        updateCoverageLabel()
        outside.layer.cornerRadius = 7; outside.clipsToBounds = true
        addSubview(outside)
        rebuildButtons()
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
    func close() {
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
            updateWalkingLayers(style)
        }
        let geometry = old.browsing != next.browsing || old.walking != next.walking ||
            old.routeRevision != next.routeRevision || old.walkStopID != next.walkStopID
        let destinationChanged = old.destination != next.destination
        let changed = geometry || next.reset != old.reset || destinationChanged
        if old.routeRevision != next.routeRevision { anchors = ArrowCache() }
        if old.routeRevision != next.routeRevision || next.visited != old.visited || next.browsing {
            ridePins.removeAll()
        }
        if geometry || destinationChanged || next.visited != old.visited || next.parking != old.parking { rebuildButtons() }
        if destinationChanged && !geometry, ready, let style = map.style { updateDestination(style) }
        if changed {
            // Resolve the destination against the final panel height. Starting
            // before layout would cause a second, abrupt camera reset on resize.
            requestFraming()
            manualZoom = nil
            if geometry, ready, let style = map.style {
                if next.browsing || old.browsing || old.routeRevision != next.routeRevision {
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
    // A walk is a layer change, not a new region. Keep vector tiles, glyphs
    // and labels resident across both directions of the switch.
    private func updateWalkingLayers(_ style:MLNStyle) {
        for id in ["walk-net","walking_junctions-disc","walking_junctions-ref"] {
            style.layer(withIdentifier:"area-0-"+id)?.isVisible = config.showTrails
        }
    }
    #if DEBUG && targetEnvironment(simulator)
    func mapViewDidFinishRenderingFrame(_ mapView:MLNMapView, fullyRendered:Bool) {
        SimulatorReview.mapFrame(walking:config.walking)
    }
    #endif
    func mapView(_ mapView:MLNMapView,didFinishLoading style:MLNStyle) {
        #if DEBUG && targetEnvironment(simulator)
        SimulatorReview.styleLoaded()
        #endif
        ready = true
        while files.count > 1 { try? FileManager.default.removeItem(at:files.removeFirst()) }
        updateWalkingLayers(style)
        drawTrack(style)
        updateCamera()
        project()
    }
    func mapView(_ mapView: MLNMapView, didFailLoadingMapWithError error:Error) {
        ride.message = t("Offline map error","Помилка офлайн-карти") + " · " + error.localizedDescription
    }
    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason:MLNCameraChangeReason, animated:Bool) {
        if !reason.intersection([.gestureTilt,.gesturePan,.gesturePinch,.gestureZoomIn,.gestureZoomOut,.gestureOneFingerZoom]).isEmpty {
            cameraMove = nil
        }
        if reason.contains(.gestureTilt) { isTilting = true }
        if !isTilting && config.following && !reason.intersection([.gesturePan,.gesturePinch,.gestureZoomIn,.gestureZoomOut,.gestureOneFingerZoom]).isEmpty {
            Task { @MainActor in self.ride.follow = false }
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
            } else if let point = ride.focusPoint ?? freeWalkCenter, (config.destination?.path?.count ?? 0) < 2 {
                showArea(point)
                let alt = MLNAltitudeForZoomLevel(config.walking ? 17:15.3,0,point.lat,bounds.size)
                camera = MLNMapCamera(lookingAtCenter:point.cl,altitude:alt,pitch:0,heading:0)
            } else {
                var points = track.points
                if let destination = config.destination, let path = destination.path, path.count > 1 {
                    points = path + [destination.point]
                } else if fitTrail { points = log + [ride.bike,config.position].compactMap { $0 } }
                else if config.walking, ride.trip == nil { points.append(contentsOf:ParkData.pois.map(\.point)) }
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
                camera = map.camera(flat,fitting:area,edgePadding:.init(top:v+extra,left:h,bottom:v*0.80,right:h))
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
        let walking = config.walking
        let legs = walking ? ride.walkSegments : ride.navigator.rejoin?.segments ?? []
        let returning = walking && ride.retracing ? ride.returnSegments : []
        let shapes = [legs, returning]
        for (i, key) in ["breadcrumb", "return"].enumerated() {
            guard let source = style.source(withIdentifier:key) as? MLNShapeSource else { continue }
            let lines = shapes[i].filter { $0.count >= 2 }
            if !lines.isEmpty { source.shape = shape(lines) }
            else if source.shape != nil { source.shape = nil }
        }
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
        show(["approach","active","walk-overlay","done","rejoin"],!walking)
        show(["rim"],!planned)
        show(["context"],walking && !planned)
        show(["foot-rim","foot-active"],planned)
        show(["trail","back"],walking)
        updateDestination(style)
        refreshDetours(style)
    }

    private func updateDestination(_ style:MLNStyle) {
        guard let s = style.source(withIdentifier:"nearby") as? MLNShapeSource else { return }
        if let path = config.destination?.path, path.count > 1 { s.shape = shape([path]) }
        else if s.shape != nil { s.shape = nil }
    }

    private func drawTrack(_ style:MLNStyle) {
        for name in ["done","active","rim","context","foot-rim","foot-active","approach","walk-overlay","trail-rim","trail","rejoin","back","nearby-rim","nearby-path"] {
            if let layer = style.layer(withIdentifier:name) { style.removeLayer(layer) }
        }
        for name in ["guide","foot-guide","progress","rental","side-tracks","breadcrumb","return","nearby"] {
            if let source = style.source(withIdentifier:name) { style.removeSource(source) }
        }
        progressSource = nil; lastProgress = -100; drawnWalkID = nil
        guard !config.browsing else { return }
        func line(_ name:String,_ source:MLNShapeSource,_ color:UIColor,_ width:Double,_ dash:Bool = false) {
            let layer = MLNLineStyleLayer(identifier:name,source:source)
            layer.lineColor = NSExpression(forConstantValue:color)
            layer.lineWidth = NSExpression(forConstantValue:width)
            layer.lineJoin = NSExpression(forConstantValue:"round")
            layer.lineCap = NSExpression(forConstantValue:"round")
            if dash { layer.lineDashPattern = NSExpression(forConstantValue:[1.4,1.4]) }
            style.addLayer(layer)
        }
        if ride.trip == nil {
            let s = MLNShapeSource(identifier:"rental",shape:shape(ParkData.approach.segments),options:nil)
            style.addSource(s); line("approach",s,UIColor(Color.sea),3,true)
        }
        let s = MLNShapeSource(identifier:"guide",shape:shape(ride.track.segments),options:nil)
        style.addSource(s)
        let night = config.style.theme == .night
        line("rim",s,night ? .black : .white,10)
        let cycling = night ? UIColor(Color(hex:0x26C891)) : UIColor(Color(hex:0x098663))
        line("active",s,cycling,6.6)
        line("context",s,UIColor(Color(hex:0x79978F)),4)
        let walking = MLNShapeSource(identifier:"foot-guide",shape:nil,options:nil)
        style.addSource(walking)
        line("foot-rim",walking,night ? .black : .white,10)
        line("foot-active",walking,UIColor(Color.violet),6.6,true)
        if let trip = ride.trip {
            let walks = trip.stops.compactMap(\.walk).flatMap(\.segments)
            if !walks.isEmpty {
                let foot = MLNShapeSource(identifier:"side-tracks",shape:shape(walks),options:nil)
                style.addSource(foot)
                line("walk-overlay",foot,UIColor(Color.violet),4.6,true)
            }
        }
        let p = MLNShapeSource(identifier:"progress",shape:nil,options:nil)
        style.addSource(p); progressSource = p
        line("done",p,UIColor(Color(hex:0x87A2A0)),6.6)
        updateProgress()
        let crumbs = MLNShapeSource(identifier:"breadcrumb",shape:nil,options:nil)
        let back = MLNShapeSource(identifier:"return",shape:nil,options:nil)
        style.addSource(crumbs)
        style.addSource(back)
        line("trail-rim",crumbs,night ? .black : .white,10)
        line("trail",crumbs,UIColor(Color.violet),6.5)
        line("rejoin",crumbs,UIColor(Color(hex:0xD7511A)),6.5)
        line("back",back,.white,3,true)
        let nearby = MLNShapeSource(identifier:"nearby",shape:nil,options:nil)
        style.addSource(nearby)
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
                     size:CGFloat = 32, color:UIColor = UIColor(Color.pine), image:UIImage? = nil, label:String? = nil) {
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
        buttons.append((point,b,offset))
    }
    private func rebuildButtons() {
        buttons.forEach { $0.1.removeFromSuperview() }; buttons.removeAll()
        guard !config.browsing else { return }
        if config.walking {
            if let place = config.destination {
                pin(place.point,place.title,"nearbyPin",.nearby,size:40,color:.systemBlue,image:UIImage(systemName:place.icon))
            }
            if let bike = ride.bike { pin(bike,t("Parked bikes","Парковка"),"bikePin",.parking,size:37,color:.systemBlue,image:UIImage(systemName:"bicycle")) }
            if ride.trip != nil, let point = ride.walkPoint, let id = ride.walkStopID {
                pin(point,ride.track.stops[id].title,"walkPin",.tripStop(id),size:36,color:UIColor(Color.violet),image:UIImage(systemName:"figure.walk"))
            }
            if ride.trip == nil, ride.walkStopID != nil {
                for p in ParkData.pois { pin(p.point,p.name,p.name,p.kind,color:UIColor(p.color),image:UIImage(systemName:p.icon)) }
            }
        } else if !ridePins.isEmpty {
            buttons = ridePins
            for (_,button,_) in buttons { insertSubview(button,belowSubview:dot) }
        } else {
            let isBuiltIn = ride.trip == nil
            let indices: [Int]
            if let trip = ride.trip {
                indices = trip.stops.indices.filter { trip.stops[$0].isWalk } + trip.stops.indices.filter { !trip.stops[$0].isWalk }
            } else { indices = [0,3,7,9,12,2,4,5,6,8,10,11,1,13] }
            for id in indices {
                let stop = ride.track.stops[id]
                let custom = ride.trip?.stops[id]
                if custom?.isWalk == true {
                    pin(stop.point,stop.title,"pin\(id)",.tripStop(id),size:38,
                        color:UIColor(Color.violet),image:UIImage(systemName:"figure.walk"))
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
        for (p,b,shift) in buttons {
            let xy = screen(p)+shift
            guard xy.x.isFinite, xy.y.isFinite else { b.isHidden = true; continue }
            guard box.contains(xy) else { b.isHidden = true; continue }
            if b.center != xy { b.center = xy }
            let frame = b.frame
            let hidden = used.contains(where:{$0.intersects(frame)})
            if b.isHidden != hidden { b.isHidden = hidden }
            if !hidden { used.append(frame.insetBy(dx:-2,dy:-2)) }
        }
        if let pos = config.position.map(screen), box.contains(pos) {
            dot.isHidden = false; dot.center = pos
            dot.transform = CGAffineTransform(rotationAngle:(config.heading-map.direction)*Double.pi/180)
        } else { dot.isHidden = true }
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
