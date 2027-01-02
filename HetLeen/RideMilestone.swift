import SwiftUI

enum RideMilestone {
    /// Compare actual metres before rounding the display to tenths of a km.
    static func crossing(from start: Double, to end: Double, after lastKM: Int?) -> Int? {
        guard start >= 0, end > start, end.isFinite else { return nil }
        let completed = (end / 5_000).rounded(.down)
        guard completed > 0, start < completed * 5_000,
              let km = Int(exactly:completed * 5), km > (lastKM ?? 0) else { return nil }
        return km
    }
}

/// Replaces just the odometer for a moment. The surrounding dashboard never
/// changes size, and the map and its controls don't receive animation ticks.
struct MilestoneCelebration: ViewModifier {
    @Environment(Ride.self) private var ride
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("distanceMilestones") private var enabled = true
    @State private var showing: Int?
    let ending: Bool

    private var eligible: Bool {
        enabled && phase == .active && !ending && ride.tab == 0 && ride.panel == nil &&
        !ride.walkMap && (ride.mode == .live || (ride.previewing && ride.playing))
    }

    func body(content: Content) -> some View {
        let still = reduceMotion || ride.navigator.saver
        content
            .opacity(showing == nil ? 1 : 0)
            .animation(showing == nil ? .easeIn(duration:0.12).delay(0.12) : .easeOut(duration:0.08),
                       value:showing)
            .overlay {
                if let km = showing {
                    KilometrePatch(km:km,still:still)
                        .padding(.horizontal,-6).padding(.vertical,-6)
                        .allowsHitTesting(false)
                        .accessibilityElement(children:.ignore)
                        .accessibilityLabel("\(km)" + t(" kilometres cycled"," км велосипедом"))
                        .accessibilityIdentifier("cyclingMilestone")
                        .id(km)
                        .transition(still ? .opacity : .asymmetric(
                            insertion:.scale(scale:0.65).combined(with:.opacity),
                            removal:.scale(scale:0.95).combined(with:.opacity)))
                }
            }
            .onChange(of:ride.milestoneKM) { _,km in
                guard let km, eligible else { showing = nil; return }
                withAnimation(still ? .easeIn(duration:0.18) : .spring(duration:0.42,bounce:0.22)) {
                    showing = km
                }
            }
            .onChange(of:eligible) { _,canShow in if !canShow { showing = nil } }
            .onDisappear { showing = nil }
            .task(id:showing) {
                guard let km = showing else { return }
                do { try await Task.sleep(for:.seconds(2.6)) } catch { return }
                guard showing == km else { return }
                withAnimation(.easeOut(duration:0.24)) { showing = nil }
            }
    }
}

/// A small forest scene based on the app icon. Every second patch has a
/// blue twilight sky. There is no frame timer after the sunrise settles.
private struct KilometrePatch: View {
    let km: Int
    let still: Bool
    @State private var started = false

    var body: some View {
        if still {
            patch(1)
        } else {
            KeyframeAnimator(initialValue:0.0,trigger:started) { time in
                patch(time)
            } keyframes: { _ in
                LinearKeyframe(1.0,duration:1.45)
            }
            .onAppear { started = true }
        }
    }

    private func patch(_ time: Double) -> some View {
        let night = km.isMultiple(of:10)
        let edge = RoundedRectangle(cornerRadius:21,style:.continuous)
        let sun = Color(hex:night ? 0xFFE7A0 : 0xFFD066)
        return ZStack {
            edge.fill(LinearGradient(colors:night
                ? [Color(hex:0x202C5A), Color(hex:0x465B92)]
                : [Color(hex:0x044537), Color(hex:0x118368)],
                startPoint:.top,endPoint:.bottom))
                .shadow(color:.black.opacity(0.13),radius:4,y:2)
            Canvas { context, size in
                let w = size.width, h = size.height
                let rise = 1 - pow(1-min(time*1.8,1),3)
                let slide = 1 - pow(1-time,3)
                let disc = CGRect(x:w*0.78-7,y:h*(0.6-0.36*rise),width:14,height:14)
                context.fill(Path(ellipseIn:disc.insetBy(dx:-4,dy:-4)),with:.color(sun.opacity(0.14)))
                context.fill(Path(ellipseIn:disc),with:.color(sun))
                if night {
                    context.fill(Path(ellipseIn:disc.offsetBy(dx:-4,dy:-3)),with:.color(Color(hex:0x303E70)))
                }
                // Layers travel in from opposite sides at different speeds.
                for side in [0,1] {
                    var bank = context
                    if side == 1 {
                        bank.translateBy(x:w,y:0)
                        bank.scaleBy(x:-1,y:1)
                    }
                    bank.translateBy(x:-(1-slide)*w*0.16,y:0)
                    var hill = Path()
                    hill.move(to:CGPoint(x:0,y:h*0.48))
                    hill.addQuadCurve(to:CGPoint(x:w*0.58,y:h),control:CGPoint(x:w*0.18,y:h*0.5))
                    hill.addLine(to:CGPoint(x:0,y:h))
                    hill.closeSubpath()
                    bank.fill(hill,with:.color(Color(hex:night ? 0x778CBE : 0x35BC8D)))
                    for n in 0..<3 {
                        let x = w * [0.22,0.13,0.04][n]
                        let height = h * (side == 0 ? [0.47,0.7,0.5][n] : [0.45,0.56,0.63][n])
                        let y = h * 0.91 - height * (0.6+0.4*rise)
                        let radius = min(w*0.085,height*0.27)
                        var pine = Path()
                        for tier in 0..<3 {
                            let top = y + CGFloat(tier) * height * 0.23
                            let r = radius * (0.62 + 0.19 * CGFloat(tier))
                            pine.move(to:CGPoint(x:x,y:top))
                            pine.addLine(to:CGPoint(x:x-r,y:top+height*0.44))
                            pine.addLine(to:CGPoint(x:x+r,y:top+height*0.44))
                            pine.closeSubpath()
                        }
                        let ink = night ? [0xAFCBEC,0x30466F,0x132345] : [0x95E8BB,0x09775D,0x032E29]
                        bank.fill(pine,with:.color(Color(hex:ink[n])))
                    }
                    bank.translateBy(x:-(1-rise)*12,y:h*0.81)
                    bank.fill(Path(ellipseIn:CGRect(x:-w*0.35,y:0,width:w*0.82,height:h*0.56)),
                              with:.color(Color(hex:night ? 0x192E57 : 0x053E33)))
                }
                for i in 0..<5 {
                    let x = w * [0.14,0.25,0.32,0.70,0.93][i]
                    let y = h * [0.19,0.33,0.13,0.22,0.37][i]
                    let pulse = sin(.pi * max(0,min(1,(time-0.08*Double(i))*1.65)))
                    let r = CGFloat(i.isMultiple(of:2) ? 2.5 : 1.4) + 2*pulse
                    var star = Path()
                    for j in 0..<8 {
                        let a = CGFloat(j) * .pi/4
                        let d = j.isMultiple(of:2) ? r : r*0.33
                        let p = CGPoint(x:x+cos(a)*d,y:y+sin(a)*d)
                        if j == 0 { star.move(to:p) } else { star.addLine(to:p) }
                    }
                    star.closeSubpath()
                    context.fill(star,with:.color(.white.opacity(0.88)))
                }
            }.clipShape(edge)
            VStack(spacing:-3) {
                Text("\(km)").font(.system(size:33,weight:.heavy,design:.rounded))
                    .lineLimit(1).minimumScaleFactor(0.56).foregroundStyle(.white)
                Text(t("KM","КМ")).font(.system(size:11,weight:.heavy,design:.rounded))
                    .tracking(1).foregroundStyle(sun)
            }
            .frame(maxWidth:.infinity).padding(.horizontal,21)
            .shadow(color:.black.opacity(0.22),radius:1,y:1)
            .scaleEffect(1 + 0.1*sin(.pi * min(1,time*2.7)))
        }
    }
}
