import SwiftUI
import CoreLocation
@preconcurrency import MapLibre

/// Heading describes the top of the phone. Course describes the rider's path.
/// Only course is used for navigation, saved tracks and the follow camera.
enum Bearing {
    static func validHeading(trueNorth:Double, magnetic:Double, accuracy:Double, age:Double) -> Double? {
        guard (0...45).contains(accuracy), (-2...8).contains(age) else { return nil }
        if (0..<360).contains(trueNorth) { return trueNorth }
        return (0..<360).contains(magnetic) ? magnetic : nil
    }

    static func difference(_ target:Double, _ origin:Double) -> Double {
        (target-origin+540).truncatingRemainder(dividingBy:360)-180
    }

    static func needsHeading(realPosition:Bool, following:Bool, walking:Bool, moving:Bool) -> Bool {
        realPosition && (!following || walking || !moving)
    }

    static func angle(from a:CGPoint, toward b:CGPoint, fallback:Double) -> CGFloat {
        let dx = b.x-a.x, dy = b.y-a.y
        guard dx.isFinite, dy.isFinite, hypot(dx,dy) > 0.01 else { return fallback * .pi / 180 }
        return atan2(dx,-dy)
    }
}

/// Separate foreground sensor. Stopping it never touches the ride recorder.
@MainActor final class PhoneBearing: NSObject, @preconcurrency CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private(set) var degrees: Double?
    var changed: (() -> Void)?

    func setActive(_ wanted:Bool) {
        guard wanted else {
            if let manager {
                manager.stopUpdatingHeading()
                manager.delegate = nil
                self.manager = nil
                clear()
            }
            return
        }
        guard manager == nil, CLLocationManager.headingAvailable() else { return }
        let source = CLLocationManager()
        guard source.authorizationStatus == .authorizedAlways || source.authorizationStatus == .authorizedWhenInUse else { return }
        manager = source
        source.delegate = self
        source.headingOrientation = .portrait
        source.headingFilter = 2
        source.startUpdatingHeading()
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { false }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted { setActive(false) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if manager === self.manager { clear() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        guard manager === self.manager else { return }
        guard let angle = Bearing.validHeading(trueNorth:heading.trueHeading,magnetic:heading.magneticHeading,
                                               accuracy:heading.headingAccuracy,age:-heading.timestamp.timeIntervalSinceNow)
        else { clear(); return }
        degrees = angle
        changed?()
    }

    private func clear() {
        guard degrees != nil else { return }
        degrees = nil
        changed?()
    }
}

@MainActor final class BearingFan: UIView {
    init() {
        super.init(frame:CGRect(x:0,y:0,width:144,height:144))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        isHidden = true
        let gradient = CAGradientLayer()
        gradient.frame = bounds
        gradient.startPoint = CGPoint(x:0.5,y:0.44)
        gradient.endPoint = CGPoint(x:0.5,y:0)
        let blue = UIColor.systemBlue
        gradient.colors = [blue.withAlphaComponent(0.50).cgColor,blue.withAlphaComponent(0.23).cgColor,
                           blue.withAlphaComponent(0).cgColor]
        let mask = CAShapeLayer()
        let path = UIBezierPath()
        path.move(to:CGPoint(x:72,y:72))
        path.addArc(withCenter:CGPoint(x:72,y:72),radius:72,startAngle:-.pi/2-0.48,endAngle:-.pi/2+0.48,clockwise:true)
        path.close()
        mask.path = path.cgPath
        gradient.mask = mask
        layer.addSublayer(gradient)
    }
    required init?(coder:NSCoder) { nil }
}

/// The dial follows MapLibre directly during a gesture, without sending each
/// camera frame through SwiftUI or moving the centre on a north reset.
@MainActor final class NorthDial {
    weak var map: MLNMapView?
    weak var button: UIButton?
    var reduceMotion = false

    func update() {
        guard let button, let map else { return }
        let direction = map.direction
        button.imageView?.transform = CGAffineTransform(rotationAngle:-direction * .pi / 180)
        button.accessibilityValue = "\(Int(direction.rounded()) % 360)°"
    }
}

struct NorthButton: UIViewRepresentable {
    let dial: NorthDial
    func makeUIView(context:Context) -> UIButton {
        let button = UIButton(type:.custom)
        button.backgroundColor = .systemBackground
        button.layer.cornerRadius = 23
        button.layer.shadowOpacity = 0.15
        button.layer.shadowRadius = 6
        button.layer.shadowOffset = CGSize(width:0,height:2)
        let image = UIGraphicsImageRenderer(size:CGSize(width:30,height:30)).image { _ in
            for top in [true,false] {
                let path = UIBezierPath()
                path.move(to:CGPoint(x:9.5,y:15))
                path.addLine(to:CGPoint(x:15,y:top ? 1 : 29))
                path.addLine(to:CGPoint(x:20.5,y:15))
                path.close()
                (top ? UIColor.systemRed : UIColor.systemGray).setFill()
                path.fill()
            }
        }
        button.setImage(image.withRenderingMode(.alwaysOriginal),for:.normal)
        button.accessibilityLabel = t("Reset map to north","Повернути карту на північ")
        button.accessibilityIdentifier = "resetNorth"
        button.addAction(UIAction { [weak dial] _ in
            guard let dial else { return }
            dial.map?.setDirection(0,animated:!dial.reduceMotion)
        },for:.touchUpInside)
        dial.button = button
        dial.update()
        return button
    }
    func updateUIView(_ view:UIButton,context:Context) { dial.update() }
}
