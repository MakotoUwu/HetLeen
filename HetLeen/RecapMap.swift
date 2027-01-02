import SwiftUI
import MapKit
@preconcurrency import MapLibre

struct RecapMap: UIViewRepresentable {
    let replay: MemoryReplay
    let frame: MemoryReplay.Frame
    let moments: [RideMoment]
    let selected: Int?
    let onSelect: (RideMoment) -> Void
    let fallback: () -> Void

    func makeUIView(context:Context) -> RecapCanvas {
        RecapCanvas(self, dark:context.environment.colorScheme == .dark)
    }
    func updateUIView(_ view:RecapCanvas, context:Context) { view.refresh(self) }
    static func dismantleUIView(_ view:RecapCanvas, coordinator:()) { view.close() }
}

/// Keep one Mercator path for each activity. North-up with zero pitch lets
/// a single scale and translation project every vertex after a pan or zoom.
@MainActor private final class RecapTrail {
    private let path = CGMutablePath()
    private let halo = CAShapeLayer(), full = CAShapeLayer(), played = CAShapeLayer()
    private let length: Double

    init(_ track:Track, origin:MKMapPoint, ink:UIColor, dark:Bool, in layer:CALayer) {
        length = track.length
        for line in track.segments where line.count > 1 {
            for (i,geo) in line.enumerated() {
                let p = MKMapPoint(geo.cl)
                let local = CGPoint(x:p.x-origin.x,y:p.y-origin.y)
                if i == 0 { path.move(to:local) } else { path.addLine(to:local) }
            }
        }
        for stroke in [halo,full,played] {
            stroke.fillColor = nil
            stroke.lineWidth = stroke === halo ? 7.2 : 4.6
            stroke.lineCap = .round
            stroke.lineJoin = .round
            layer.addSublayer(stroke)
        }
        halo.strokeColor = (dark ? UIColor.black : .white).withAlphaComponent(0.88).cgColor
        full.strokeColor = ink.withAlphaComponent(0.35).cgColor
        played.strokeColor = ink.cgColor
    }

    func project(_ transform:CGAffineTransform) {
        var matrix = transform
        let projected = path.copy(using:&matrix)
        halo.path = projected
        full.path = projected
        played.path = projected
    }

    func advance(_ metres:Double) { played.strokeEnd = CGFloat(min(1,max(0,metres / length))) }
}

/// Keep the circles small and leave a 44 pt target under each one.
@MainActor private final class RecapPin: UIButton {
    override func point(inside point:CGPoint,with event:UIEvent?) -> Bool {
        let margin = max(0,(44 - bounds.width) / 2)
        return bounds.insetBy(dx:-margin,dy:-margin).contains(point)
    }
}

@MainActor final class RecapCanvas: UIView, @preconcurrency MLNMapViewDelegate {
    private var state: RecapMap
    private var map: MLNMapView?
    private var file: URL?
    private var bike: RecapTrail?, walk: RecapTrail?
    private var pins: [(moment:RideMoment,button:UIButton)] = []
    private let origin: Geo
    private var area: MLNCoordinateBounds
    private let rider = UIView()
    private let credit = UILabel()
    private let reset = UIButton(type:.system)
    private var priorSize = CGSize.zero
    private var closed = false
    private var failed = false

    init(_ config:RecapMap, dark:Bool) {
        state = config
        let replay = config.replay
        origin = replay.origin
        var sw = origin, ne = origin
        for track in [replay.bike,replay.walk].compactMap({ $0 }) {
            for p in track.points {
                sw.lat = min(sw.lat,p.lat); sw.lon = min(sw.lon,p.lon)
                ne.lat = max(ne.lat,p.lat); ne.lon = max(ne.lon,p.lon)
            }
        }
        area = MLNCoordinateBounds(sw:sw.cl,ne:ne.cl)
        super.init(frame:.zero)
        clipsToBounds = true
        let style = VectorStyle(theme:dark ? .night : .ride,networks:false,surfaces:false,
                                trails:false,amenities:false,version:0,highways:false)
        guard let pack = MapPack.all().first(where:{ $0.contains(sw) && $0.contains(ne) }),
              let url = try? style.write(packs:[pack]) else { fail(); return }
        file = url
        let map = MLNMapView(frame:CGRect(x:0,y:0,width:360,height:250),styleURL:url)
        self.map = map
        map.delegate = self
        map.automaticallyAdjustsContentInset = false
        map.minimumZoomLevel = 9
        map.maximumZoomLevel = 18
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.prefetchesTiles = false
        map.logoView.isHidden = true
        map.compassView.isHidden = true
        map.attributionButton.isHidden = true
        map.accessibilityIdentifier = "recapMap"
        addSubview(map)
        let anchor = MKMapPoint(origin.cl)
        let green = UIColor(Color(hex:dark ? 0x46DBA6 : 0x047A57))
        let purple = UIColor(Color(hex:dark ? 0xCFACFD : 0x8446D9))
        if let trail = replay.bike { bike = RecapTrail(trail,origin:anchor,ink:green,dark:dark,in:layer) }
        if let trail = replay.walk { walk = RecapTrail(trail,origin:anchor,ink:purple,dark:dark,in:layer) }
        for moment in state.moments {
            let pin = RecapPin(type:.custom)
            let symbol = switch moment.kind {
            case .place: "mappin"
            case .stop: "pause.fill"
            case .walk: "figure.walk"
            case .ride: "bicycle"
            }
            pin.setImage(UIImage(systemName:symbol,withConfiguration:UIImage.SymbolConfiguration(pointSize:12,weight:.bold)),for:.normal)
            pin.tintColor = .white
            pin.backgroundColor = moment.kind == .walk ? UIColor(Color(hex:0x7846CC)) : UIColor(Color(hex:0x084E40))
            pin.bounds.size = CGSize(width:25,height:25)
            pin.layer.cornerRadius = 12.5
            pin.layer.borderWidth = 2
            pin.layer.shadowOpacity = 0.21
            pin.layer.shadowRadius = 2
            pin.layer.shadowOffset = CGSize(width:0,height:1)
            pin.accessibilityLabel = moment.title
            pin.accessibilityValue = moment.date.formatted(date:.omitted,time:.shortened)
            pin.accessibilityIdentifier = "recapPin-\(moment.id)"
            pin.addAction(UIAction { [weak self] _ in self?.state.onSelect(moment) },for:.touchUpInside)
            pins.append((moment,pin))
            addSubview(pin)
        }
        rider.bounds.size = CGSize(width:15,height:15)
        rider.isUserInteractionEnabled = false
        rider.layer.cornerRadius = 7.5
        rider.layer.borderWidth = 2.5
        rider.layer.borderColor = UIColor.white.cgColor
        rider.layer.shadowOpacity = 0.28
        rider.layer.shadowRadius = 3
        rider.layer.shadowOffset = CGSize(width:0,height:1)
        rider.backgroundColor = UIColor(Color(hex:0xF58A1A))
        addSubview(rider)
        credit.text = "  © OpenStreetMap  "
        credit.font = .systemFont(ofSize:10,weight:.medium)
        credit.backgroundColor = .systemBackground.withAlphaComponent(0.91)
        credit.layer.cornerRadius = 6
        credit.clipsToBounds = true
        credit.sizeToFit()
        addSubview(credit)
        reset.setImage(UIImage(systemName:"arrow.up.left.and.arrow.down.right"),for:.normal)
        reset.backgroundColor = .systemBackground
        reset.tintColor = .label
        reset.layer.cornerRadius = 17
        reset.isHidden = true
        reset.accessibilityLabel = t("Show full ride","Показати всю поїздку")
        reset.addAction(UIAction { [weak self] _ in self?.fit() },for:.touchUpInside)
        addSubview(reset)
    }
    required init?(coder:NSCoder) { nil }

    func close() {
        closed = true
        map?.delegate = nil
        if let file { try? FileManager.default.removeItem(at:file) }
    }

    private func fail() {
        guard !failed else { return }
        failed = true
        Task { @MainActor [weak self] in
            guard let self, !self.closed else { return }
            self.state.fallback()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard priorSize != bounds.size, bounds.width > 100, bounds.height > 100 else { return }
        priorSize = bounds.size
        map?.frame = bounds
        credit.frame = CGRect(x:14,y:bounds.height-24,width:credit.bounds.width,height:17)
        reset.frame = CGRect(x:bounds.width-46,y:12,width:34,height:34)
        fit()
    }

    private func fit() {
        reset.isHidden = true
        map?.setVisibleCoordinateBounds(area,edgePadding:UIEdgeInsets(top:42,left:31,bottom:33,right:31),
                                        animated:false,completionHandler:nil)
        project()
    }

    func mapView(_ mapView:MLNMapView,didFinishLoading style:MLNStyle) {
        for id in ["bike","access","rail"] { style.layer(withIdentifier:"area-0-"+id)?.isVisible = false }
        if priorSize != .zero { fit() }
    }
    func mapView(_ mapView:MLNMapView,didFailLoadingMapWithError error:Error) { fail() }
    func mapViewRegionIsChanging(_ mapView:MLNMapView) { project() }
    func mapView(_ mapView:MLNMapView, regionDidChangeWith reason:MLNCameraChangeReason, animated:Bool) {
        if !reason.intersection([.gesturePan,.gesturePinch,.gestureZoomIn,.gestureZoomOut,.gestureOneFingerZoom]).isEmpty {
            reset.isHidden = false
        }
        project()
    }

    func refresh(_ config:RecapMap) {
        let changed = config.selected != state.selected
        state = config
        guard let map, priorSize != .zero else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if changed {
            if let chosen = pins.first(where:{ $0.moment.id == config.selected }),
               !bounds.insetBy(dx:22,dy:30).contains(chosen.button.center) { fit() }
            else { placePins(map) }
        }
        advance(map)
    }

    private func advance(_ map:MLNMapView) {
        bike?.advance(state.frame.bikeMeters)
        walk?.advance(state.frame.walkMeters)
        let p = map.convert(state.frame.point.cl,toPointTo:map)
        if p.x.isFinite && p.y.isFinite { rider.center = p }
    }

    private func project() {
        guard let map, priorSize != .zero else { return }
        let start = map.convert(origin.cl,toPointTo:map)
        let east = Geo(origin.lat,origin.lon + (origin.lon > 179.9 ? -0.01 : 0.01)).cl
        let scale = (map.convert(east,toPointTo:map).x - start.x) / (MKMapPoint(east).x - MKMapPoint(origin.cl).x)
        guard scale.isFinite, scale > 0, start.y.isFinite else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let matrix = CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:start.x,ty:start.y)
        bike?.project(matrix)
        walk?.project(matrix)
        placePins(map)
        advance(map)
    }

    private func placePins(_ map:MLNMapView) {
        var occupied = [credit.frame]
        if !reset.isHidden { occupied.append(reset.frame) }
        for (moment,button) in pins.sorted(by:{ priority($0.moment) > priority($1.moment) }) {
            let p = map.convert(moment.point.cl,toPointTo:map)
            let chosen = moment.id == state.selected
            guard p.x.isFinite,p.y.isFinite else { button.isHidden = true; continue }
            button.center = CGPoint(x:p.x,y:p.y-16)
            button.transform = chosen ? CGAffineTransform(scaleX:1.22,y:1.22) : .identity
            button.layer.borderColor = (chosen ? UIColor.systemOrange : .white).cgColor
            button.isSelected = chosen
            let box = button.frame
            button.isHidden = !bounds.intersects(box) || occupied.contains(where:{ $0.intersects(box) })
            if !button.isHidden { occupied.append(box.insetBy(dx:-4,dy:-4)) }
        }
    }

    private func priority(_ moment:RideMoment) -> Int {
        if moment.id == state.selected { return 3 }
        return moment.kind == .walk ? 2 : moment.kind == .stop ? 1 : 0
    }
}
