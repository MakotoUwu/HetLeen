import SwiftUI
@preconcurrency import MapLibre

struct BuilderMap: UIViewRepresentable {
    let pack: MapPack
    let style: VectorStyle
    let showTrails: Bool
    let graph: BuilderGraph
    let draft: BuilderDraft
    let result: BuilderResult
    let recenter: Int
    let isBusy: Bool
    var place: (Geo, BuilderPin?) -> Void
    var select: (BuilderPin) -> Void
    var failure: (String) -> Void

    func makeUIView(context:Context) -> EditorMap { EditorMap(self) }
    func updateUIView(_ map:EditorMap, context:Context) { map.refresh(self) }
    static func dismantleUIView(_ map:EditorMap, coordinator:()) { map.close() }
}

/// Use the same local vector maps as on a ride, with north up and a
/// separate gesture target for each movable marker.
@MainActor final class EditorMap: UIView, @preconcurrency MLNMapViewDelegate {
    private let map: MLNMapView
    private var state: BuilderMap
    private let file: URL?
    private var lines = [MLNShapeSource]()
    private var pins = [BuilderPin:UIButton]()
    private var dragging: BuilderPin?
    private var framed = false

    init(_ config: BuilderMap) {
        state = config
        file = try? config.style.write(packs:[config.pack])
        map = MLNMapView(frame:CGRect(x:0,y:0,width:390,height:490),styleURL:file)
        super.init(frame:.zero)
        clipsToBounds = true
        map.delegate = self
        map.minimumZoomLevel = 10.75
        map.maximumZoomLevel = 19
        map.automaticallyAdjustsContentInset = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.logoView.isHidden = true
        map.compassView.isHidden = true
        map.attributionButton.isHidden = true
        map.accessibilityIdentifier = "builderMap"
        addSubview(map)
        let press = UILongPressGestureRecognizer(target:self,action:#selector(add(_:)))
        press.minimumPressDuration = 0.42
        let tap = UITapGestureRecognizer(target:self,action:#selector(add(_:)))
        for gesture in map.gestureRecognizers ?? [] {
            if let other = gesture as? UITapGestureRecognizer, other.numberOfTapsRequired > 1 {
                tap.require(toFail:other)
            }
        }
        map.addGestureRecognizer(tap)
        map.addGestureRecognizer(press)
        rebuild()
    }
    required init?(coder:NSCoder) { nil }

    func close() {
        map.delegate = nil
        if let file { try? FileManager.default.removeItem(at:file) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        if !framed, bounds.width > 80, bounds.height > 80 {
            framed = true
            fit(animated:false)
        }
        project()
    }

    func refresh(_ next: BuilderMap) {
        let old = state
        state = next
        if old.showTrails != next.showTrails { map.style?.setWalkingLayers(visible:next.showTrails) }
        if old.draft != next.draft { rebuild() }
        if old.draft.activeWalk != next.draft.activeWalk || old.recenter != next.recenter { fit(animated:true) }
    }

    private func fit(animated: Bool) {
        let graph = state.graph
        var points: [Geo] = []
        if let i = state.draft.activeWalk {
            points = state.result.walks[i]?.points ?? [graph.point(state.draft.stops[i].bike)]
        } else if let trip = state.result.trip {
            points = trip.track.points + state.result.walks.values.flatMap(\.points)
        } else if let first = state.draft.stops.first { points = [graph.point(first.bike)] }
        if points.count < 2 {
            let start: Geo
            switch state.pack.name {
            case "Eeklo": start = Geo(51.1723,3.581)
            case "Gent": start = Geo(51.051,3.726)
            default: start = Geo(51.026,4.48)
            }
            map.setCenter((points.first ?? start).cl,zoomLevel:state.draft.activeWalk == nil ? 12.9 : 14.6,animated:animated)
        } else {
            let lat = points.map(\.lat), lon = points.map(\.lon)
            let area = MLNCoordinateBounds(sw:Geo(lat.min()!,lon.min()!).cl,ne:Geo(lat.max()!,lon.max()!).cl)
            let padding = UIEdgeInsets(top:88,left:54,bottom:78,right:58)
            map.setVisibleCoordinateBounds(area,edgePadding:padding,animated:animated,completionHandler:nil)
        }
    }

    func mapView(_ mapView:MLNMapView,didFinishLoading style:MLNStyle) {
        lines.removeAll()
        state.style.installSymbols(in:style)
        style.setWalkingLayers(visible:state.showTrails)
        let night = state.style.theme == .night
        for name in ["ride","walk"] {
            let source = MLNShapeSource(identifier:name,shape:nil,options:nil)
            style.addSource(source)
            lines.append(source)
            if name == "ride" {
                state.style.addCyclingStroke(.edge,in:style,source:source,name:"ride-rim")
                state.style.addCyclingStroke(.center,in:style,source:source,name:"ride-line")
                state.style.reserveTrack(in:style,source:source,name:"ride-space")
                continue
            }
            for rim in [true,false] {
                let layer = MLNLineStyleLayer(identifier:name+(rim ? "-rim" : "-line"),source:source)
                layer.lineColor = NSExpression(forConstantValue:rim ? (night ? UIColor.black : .white) : UIColor(Color.violet))
                layer.lineWidth = NSExpression(forConstantValue:rim ? 9.5 : 6)
                layer.lineCap = NSExpression(forConstantValue:"round")
                layer.lineJoin = NSExpression(forConstantValue:"round")
                if !rim { layer.lineDashPattern = NSExpression(forConstantValue:[1.1,1.6]) }
                style.addLayer(layer)
            }
            state.style.reserveTrack(in:style,source:source,name:name+"-space")
        }
        draw()
    }

    func mapView(_ mapView:MLNMapView,didFailLoadingMapWithError error:Error) { state.failure(error.localizedDescription) }
    func mapViewRegionIsChanging(_ mapView:MLNMapView) { project() }
    func mapView(_ mapView:MLNMapView,regionDidChangeWith reason:MLNCameraChangeReason,animated:Bool) { project() }

    private func draw() {
        guard lines.count == 2 else { return }
        let tracks = [state.result.trip.map { [$0.track] } ?? [], Array(state.result.walks.values)]
        for (source, tracks) in zip(lines, tracks) {
            let shapes = tracks.map { track in
                var points = track.points.map(\.cl)
                return MLNPolyline(coordinates:&points,count:UInt(points.count))
            }
            source.shape = shapes.isEmpty ? nil : MLNMultiPolyline(polylines:shapes)
        }
    }

    @objc private func add(_ gesture: UIGestureRecognizer) {
        let isTap = gesture is UITapGestureRecognizer
        guard !state.isBusy, gesture.state == (isTap ? .ended : .began) else { return }
        let c = map.convert(gesture.location(in:map),toCoordinateFrom:map)
        state.place(Geo(c.latitude,c.longitude),nil)
    }

    private func rebuild() {
        draw()
        for pin in pins.values { pin.removeFromSuperview() }
        pins.removeAll()
        let stops = state.draft.stops
        for (i,stop) in stops.enumerated() {
            let walk = !stop.walk.isEmpty || state.draft.activeWalk == i
            let color = walk ? Color.violet : i == 0 ? .pine : i == stops.count-1 ? .mango : .trail
            let label = state.draft.title(at:i,graph:state.graph)
            marker(BuilderPin(stop:i),color:color,text:"\(i+1)",name:label,walking:walk)
            if state.draft.activeWalk == i {
                for j in stop.walk.indices {
                    marker(BuilderPin(stop:i,via:j),color:.violet,text:"\(j+1)",
                           name:t("Walking point","Точка прогулянки") + " \(j+1)",walking:false)
                }
            }
        }
        project()
    }

    private func marker(_ pin:BuilderPin,color:Color,text:String,name:String,walking:Bool) {
        let button = UIButton(type:.custom)
        button.bounds.size = CGSize(width:44,height:44)
        let width: CGFloat = pin.via == nil ? 34 : 26
        let badge = UILabel(frame:CGRect(x:22-width/2,y:22-width/2,width:width,height:width))
        badge.backgroundColor = UIColor(color)
        badge.textAlignment = .center
        badge.font = .systemFont(ofSize:width*0.45,weight:.heavy)
        badge.textColor = .white
        badge.text = text
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = 2.5
        badge.layer.cornerRadius = width/2
        badge.clipsToBounds = true
        button.addSubview(badge)
        if walking {
            let icon = UIImageView(frame:CGRect(x:26,y:0,width:21,height:21))
            icon.image = UIImage(systemName:"figure.walk",withConfiguration:UIImage.SymbolConfiguration(pointSize:12,weight:.bold))
            icon.contentMode = .center
            icon.tintColor = UIColor(Color.violet)
            icon.backgroundColor = .white
            icon.layer.cornerRadius = 10.5
            icon.clipsToBounds = true
            button.addSubview(icon)
        }
        button.layer.shadowOpacity = 0.25
        button.layer.shadowRadius = 3
        button.layer.shadowOffset = CGSize(width:0,height:2)
        button.accessibilityLabel = name
        button.accessibilityIdentifier = "builderPin-\(pin.stop)-\(pin.via ?? -1)"
        button.addAction(UIAction { [weak self] _ in
            guard let self, !state.isBusy else { return }
            state.select(pin)
        },for:.touchUpInside)
        button.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(dragPin(_:))))
        pins[pin] = button
        addSubview(button)
    }

    private func project() {
        for (pin,button) in pins where pin != dragging {
            let stop = state.draft.stops[pin.stop]
            let id = pin.via.map { stop.walk[$0] } ?? stop.bike
            button.center = map.convert(state.graph.point(id).cl,toPointTo:map)
        }
    }

    @objc private func dragPin(_ gesture: UIPanGestureRecognizer) {
        guard let button = gesture.view, let key = pins.first(where:{ $0.value === button })?.key else { return }
        switch gesture.state {
        case .began:
            guard !state.isBusy else { return }
            dragging = key
            bringSubviewToFront(button)
            button.transform = CGAffineTransform(scaleX:1.2,y:1.2)
        case .changed where dragging == key:
            button.center = gesture.location(in:self)
        case .ended, .failed, .cancelled:
            guard dragging == key else { return }
            dragging = nil
            button.transform = .identity
            if gesture.state == .ended, !state.isBusy {
                let c = map.convert(gesture.location(in:map),toCoordinateFrom:map)
                state.place(Geo(c.latitude,c.longitude),key)
            }
            project()
        default: break
        }
    }
}
