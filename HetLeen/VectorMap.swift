import SwiftUI
@preconcurrency import MapLibre

struct VectorMap: UIViewRepresentable {
    let ride: Ride
    let style: VectorStyle
    var mode: ViewMode
    var pitch: Double
    var autoZoom: Bool
    var locked: Bool
    var zoom: Int
    // Read changing inputs in SwiftUI's observation scope.
    var reset: UUID
    var walking: Bool
    var progress: Double
    var position: Geo?
    var heading: Double
    var northUp: Bool
    var following: Bool
    var parking: Geo?
    var visited: Set<Int>
    var tripID: UUID?
    var trailVersion = 0
    var saver = false
    var rejoinRevision = 0
    var onPitch: (Double) -> Void
    // A tick on the dashboard can invalidate the surrounding view without
    // changing a single map input. Keep these ticks away from the renderer.
    func hasSameScene(as other:VectorMap) -> Bool {
        ride === other.ride && reset == other.reset && tripID == other.tripID &&
        trailVersion == other.trailVersion && saver == other.saver && rejoinRevision == other.rejoinRevision &&
        walking == other.walking && style == other.style && zoom == other.zoom &&
        following == other.following && position == other.position && progress == other.progress &&
        heading == other.heading && pitch == other.pitch && mode == other.mode &&
        northUp == other.northUp && locked == other.locked && autoZoom == other.autoZoom &&
        visited == other.visited && parking == other.parking
    }
    func makeUIView(context:Context) -> Atlas { Atlas(self) }
    func updateUIView(_ view: Atlas, context:Context) { view.refresh(self) }
    static func dismantleUIView(_ view: Atlas, coordinator: ()) { view.close() }
}

@MainActor final class Atlas: UIView, @preconcurrency MLNMapViewDelegate {
    private let map: MLNMapView
    private var config: VectorMap
    private var ride: Ride { config.ride }
    private var files: [URL] = []
    private var ready = false
    private var framed = false
    private var progressSource: MLNShapeSource?
    private var lastProgress = -100.0
    private var lastPosition: Geo?
    private var manualZoom: Double?
    private var activePack: MapPack?
    private var buttons: [(Geo,UIButton,CGPoint)] = []
    private let dot = UIImageView()
    private let arrows = CAShapeLayer()
    private var anchors = ArrowCache()
    private var isTilting = false
    private var track: Track { config.walking ? (ride.walkTrack ?? ride.track) : ride.track }
    private var packs = MapPack.all()
    private let outside = UILabel()

    init(_ state: VectorMap) {
        config = state
        let location = state.ride.focusPoint ?? state.ride.track.points[0]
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
        outside.text = t("  GPX only · Outside offline maps  ","  Лише GPX · Поза офлайн-картами  ")
        outside.sizeToFit(); outside.layer.cornerRadius = 7; outside.clipsToBounds = true
        addSubview(outside)
        rebuildButtons()
    }
    required init?(coder:NSCoder) { fatalError() }
    func close() {
        map.delegate = nil
        for file in files { try? FileManager.default.removeItem(at:file) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let changed = map.frame.size != bounds.size
        map.frame = bounds
        if changed { framed = false }
        updateCamera()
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
        if next.saver != old.saver || old.walking != next.walking {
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
        let changed = old.walking != next.walking || old.tripID != next.tripID || next.reset != old.reset
        if old.tripID != next.tripID { anchors = ArrowCache() }
        if changed || next.visited != old.visited || next.parking != old.parking { rebuildButtons() }
        if changed {
            framed = false; manualZoom = nil
            if ready, let style = map.style { drawTrack(style) }
        }
        if !changed && (next.trailVersion != old.trailVersion || next.rejoinRevision != old.rejoinRevision), ready, let style = map.style {
            refreshDetours(style)
        }
        if old.zoom != next.zoom {
            manualZoom = min(20,max(1,map.zoomLevel + 0.82*Double(next.zoom-old.zoom)))
            map.setZoomLevel(manualZoom!, animated:true)
        }
        if old.mode != next.mode || next.northUp != old.northUp || next.pitch != old.pitch || next.autoZoom != old.autoZoom {
            lastPosition = nil
            let targetPitch = next.mode == .perspective ? next.pitch : 0
            if !next.following && !changed && !isTilting && abs(map.camera.pitch-targetPitch) > 0.1 {
                let camera = map.camera
                camera.pitch = targetPitch
                map.setCamera(camera,animated:true)
            }
        }
        updateCamera()
        updateProgress()
        project()
    }
    func mapView(_ mapView:MLNMapView,didFinishLoading style:MLNStyle) {
        ready = true
        while files.count > 1 { try? FileManager.default.removeItem(at:files.removeFirst()) }
        drawTrack(style)
        updateCamera()
        project()
    }
    func mapView(_ mapView: MLNMapView, didFailLoadingMapWithError error:Error) {
        ride.message = t("Offline map error","Помилка офлайн-карти") + " · " + error.localizedDescription
    }
    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason:MLNCameraChangeReason, animated:Bool) {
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
                Task { @MainActor [weak self] in self?.config.onPitch(pitch) }
            }
        }
        let c = map.centerCoordinate
        if framed { showArea(Geo(c.latitude,c.longitude)) }
        project()
    }

    private func updateCamera() {
        guard bounds.width > 110, bounds.height > 130, !map.isGestureInProgress, !isTilting else { return }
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
            map.setCamera(camera,withDuration:initial ? 0 : ride.previewing ? 0.10 : 0.55,
                          animationTimingFunction:CAMediaTimingFunction(name:.linear),
                          edgePadding:UIEdgeInsets(top:pad,left:0,bottom:0,right:0),completionHandler:nil)
        } else if !framed {
            framed = true; lastPosition = nil
            let camera: MLNMapCamera
            let log = config.walking && ride.focusPoint == nil ? ride.walkSegments.flatMap { $0 } : []
            let fitTrail = log.count > 1 && (ride.retracing || ride.walkTrack == nil)
            let freeWalkCenter:Geo? = config.walking && ride.walkTrack == nil && !fitTrail
                ? ride.bike ?? ride.walkPoint ?? config.position ?? ride.track.at(ride.progress) : nil
            if let point = ride.focusPoint ?? freeWalkCenter {
                showArea(point)
                let alt = MLNAltitudeForZoomLevel(config.walking ? 17:15.3,0,point.lat,bounds.size)
                camera = MLNMapCamera(lookingAtCenter:point.cl,altitude:alt,pitch:0,heading:0)
            } else {
                var points = track.points
                if fitTrail { points = log + [ride.bike,config.position].compactMap { $0 } }
                else if config.walking, ride.trip == nil { points.append(contentsOf:ParkData.pois.map(\.point)) }
                let lat = points.map(\.lat), lon = points.map(\.lon)
                let area = MLNCoordinateBounds(sw:Geo(lat.min()!,lon.min()!).cl,ne:Geo(lat.max()!,lon.max()!).cl)
                let v = min(130,bounds.height*0.24), h = fitTrail ? min(86,bounds.width*0.22) : min(50,bounds.width*0.14)
                showArea(Geo((area.sw.latitude+area.ne.latitude)/2,(area.sw.longitude+area.ne.longitude)/2))
                camera = map.cameraThatFitsCoordinateBounds(area,edgePadding:.init(top:v,left:h,bottom:v*0.80,right:h))
                camera.heading = 0
                camera.pitch = 0
            }
            map.setCamera(camera,withDuration:0,animationTimingFunction:nil,edgePadding:.zero,completionHandler:nil)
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
            source.shape = lines.isEmpty ? nil : shape(lines)
        }
    }

    private func drawTrack(_ style:MLNStyle) {
        for name in ["done","active","rim","approach","walk-overlay","trail-rim","trail","back"] {
            if let layer = style.layer(withIdentifier:name) { style.removeLayer(layer) }
        }
        for name in ["guide","progress","rental","side-tracks","breadcrumb","return"] {
            if let source = style.source(withIdentifier:name) { style.removeSource(source) }
        }
        func line(_ name:String,_ source:MLNShapeSource,_ color:UIColor,_ width:Double,_ dash:Bool = false) {
            let layer = MLNLineStyleLayer(identifier:name,source:source)
            layer.lineColor = NSExpression(forConstantValue:color)
            layer.lineWidth = NSExpression(forConstantValue:width)
            layer.lineJoin = NSExpression(forConstantValue:"round")
            layer.lineCap = NSExpression(forConstantValue:"round")
            if dash { layer.lineDashPattern = NSExpression(forConstantValue:[1.4,1.4]) }
            style.addLayer(layer)
        }
        if ride.trip == nil && !config.walking {
            let s = MLNShapeSource(identifier:"rental",shape:shape(ParkData.approach.segments),options:nil)
            style.addSource(s); line("approach",s,UIColor(Color.sea),3,true)
        }
        let s = MLNShapeSource(identifier:"guide",shape:shape(track.segments),options:nil)
        style.addSource(s)
        let night = config.style.theme == .night
        line("rim",s,night ? .black : .white,10)
        let cycling = night ? UIColor(Color(hex:0x26C891)) : UIColor(Color(hex:0x098663))
        if config.walking, ride.walkTrack == nil {
            // During a free walk, the bike line is background context only.
            line("active",s,UIColor(Color(hex:0x79978F)),4)
        } else {
            line("active",s,config.walking ? UIColor(Color.violet) : cycling,6.6,config.walking)
        }
        if !config.walking, let trip = ride.trip {
            let walks = trip.stops.compactMap(\.walk).flatMap(\.segments)
            if !walks.isEmpty {
                let foot = MLNShapeSource(identifier:"side-tracks",shape:shape(walks),options:nil)
                style.addSource(foot)
                line("walk-overlay",foot,UIColor(Color.violet),4.6,true)
            }
        }
        progressSource = nil; lastProgress = -100
        if !config.walking {
            let p = MLNShapeSource(identifier:"progress",shape:nil,options:nil)
            style.addSource(p); progressSource = p
            line("done",p,UIColor(Color(hex:0x87A2A0)),6.6)
            updateProgress()
        }
        let crumbs = MLNShapeSource(identifier:"breadcrumb",shape:nil,options:nil)
        let back = MLNShapeSource(identifier:"return",shape:nil,options:nil)
        style.addSource(crumbs)
        style.addSource(back)
        line("trail-rim",crumbs,night ? .black : .white,10)
        line("trail",crumbs,config.walking ? UIColor(Color.violet) : UIColor(Color(hex:0xD7511A)),6.5)
        line("back",back,.white,3,true)
        refreshDetours(style)
    }
    private func updateProgress() {
        let meters = config.progress
        guard let source = progressSource, abs(meters-lastProgress) > 3 || meters == 0 && lastProgress != 0 else { return }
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
        if config.walking {
            if let bike = ride.bike { pin(bike,t("Parked bikes","Парковка"),"bikePin",.parking,size:37,color:.systemBlue,image:UIImage(systemName:"bicycle")) }
            if ride.trip != nil, let point = ride.walkPoint, let id = ride.walkStopID {
                pin(point,ride.track.stops[id].title,"walkPin",.tripStop(id),size:36,color:UIColor(Color.violet),image:UIImage(systemName:"figure.walk"))
            }
            if ride.trip == nil, ride.walkStopID != nil {
                for p in ParkData.pois { pin(p.point,p.name,p.name,p.kind,color:UIColor(p.color),image:UIImage(systemName:p.icon)) }
            }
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
        }
    }
    private func project() {
        guard bounds.width>10, bounds.height>10 else { return }
        func screen(_ point:Geo) -> CGPoint { map.convert(point.cl,toPointTo:map) }
        let box = bounds.insetBy(dx:-22,dy:-22)
        var used = [CGRect]()
        for (p,b,shift) in buttons {
            let xy = screen(p)+shift
            guard xy.x.isFinite, xy.y.isFinite else { b.isHidden = true; continue }
            b.center = xy
            b.isHidden = !box.contains(xy) || used.contains(where:{$0.intersects(b.frame)})
            if !b.isHidden { used.append(b.frame.insetBy(dx:-2,dy:-2)) }
        }
        dot.isHidden = true
        if let pos = config.position, box.contains(screen(pos)) {
            dot.isHidden = false; dot.center = screen(pos)
            dot.transform = CGAffineTransform(rotationAngle:(config.heading-map.direction)*Double.pi/180)
        }
        let center = map.centerCoordinate
        outside.isHidden = packs.contains { $0.contains(Geo(center.latitude,center.longitude)) }
        outside.center = CGPoint(x:bounds.midX,y:bounds.minY+165)
        // Anchor each arrow to a distance along the original track, never to the moving rider.
        let path = UIBezierPath()
        if !config.walking {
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
        }
        CATransaction.begin(); CATransaction.setDisableActions(true); arrows.path = path.cgPath; CATransaction.commit()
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
