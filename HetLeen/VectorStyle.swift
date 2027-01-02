import Foundation

/// Shared by the local style, the theme swatches and the map key.
struct CyclingInk {
    let highway, rim, cycleway, network, walking: Int
    let networkDash: [Double]
    var legendDash: [CGFloat] { networkDash.map { CGFloat($0 * 4) } }
    static let local = 0x367CCD, national = 0xB13D76, gravel = 0x98602D
    static let highwayDots = [0.04, 2.84]
    static let localDots = [0.05, 2.80]
    static let nationalDots = [0.08, 2.56]
    static let gravelDashes = [2.15, 2.10]
}

extension MapTheme {
    var cycling: CyclingInk {
        switch self {
        case .atlas:
            CyclingInk(highway:0xEE2639, rim:0xFFFFFF, cycleway:0x155E9B, network:0x7746B6,
                       walking:0x7375A9, networkDash:[0.05,2.86])
        case .blueprint:
            CyclingInk(highway:0x1647CC, rim:0xFFFFFF, cycleway:0x008EAE, network:0x8645B6,
                       walking:0x746475, networkDash:[1.65,2.1])
        case .contrast:
            CyclingInk(highway:0xFFB526, rim:0x362339, cycleway:0x176589, network:0x823AA6,
                       walking:0x706D73, networkDash:[0.1,2.5])
        case .explore, .ride:
            CyclingInk(highway:0x0874BA, rim:0xFFFFFF, cycleway:self == .ride ? 0x259282 : 0x5BA99F,
                       network:0xDD4540, walking:0x5969B1, networkDash:[0.16,3.4])
        case .night:
            CyclingInk(highway:0x69C7FF, rim:0x082238, cycleway:0x66BCAD, network:0xFF9280,
                       walking:0xB6B5FF, networkDash:[0.16,3.4])
        }
    }

    var cycleEmphasis: Bool { self == .atlas || self == .blueprint || self == .contrast }
}

/// Local MapLibre style. Lines and symbols read only local PMTiles and glyph ranges.
struct VectorStyle: Equatable {
    var theme: MapTheme
    var networks: Bool
    var surfaces: Bool
    var trails: Bool
    var amenities: Bool
    var version: Int
    var highways: Bool = true
    var rideCard: Bool = false

    // On a shared road each OSM route relation has its own feature. Filter
    // the relation, so a local junction route on the same road stays visible.
    // The bundled tiles encode proposals and diversions in Dutch route names.
    static let badgeName = "atlas-f-badge"
    static let guideSpace = "atlas-guide-space"
    private static func cycleFilters() -> (highway: [Any], other: [Any], national: [Any]) {
        let ref: [Any] = ["to-string", ["get", "ref"]]
        let name: [Any] = ["downcase", ["to-string", ["get", "name"]]]
        let numbered: [Any] = [
            "all", ["==", ["get", "network"], "ncn"],
            ["==", ["slice", ref, 0, 1], "F"],
            [">", ["to-number", ["slice", ref, 1], 0], 0]
        ]
        let current: [Any] = [
            "all",
            ["==", ["index-of", "wenslijn", name], -1],
            ["==", ["index-of", "in aanleg", name], -1],
            ["==", ["index-of", "omleiding", name], -1]
        ]
        let other: [Any] = ["!", numbered]
        let national: [Any] = ["all", current, other,
            ["any", ["==",["get","network"],"ncn"], ["==",["get","network"],"icn"]]]
        return (["all",numbered,current], other, national)
    }

    func write(packs:[MapPack]) throws -> URL {
        typealias JSON = [String:Any]
        let dark = theme == .night, focus = theme == .ride
        func ink(_ light:String,_ night:String) -> String { dark ? night : light }
        let atlas = theme == .atlas, emphasis = theme.cycleEmphasis, inks = theme.cycling
        func hex(_ value:Int) -> String { String(format:"#%06X", value) }
        let base, text, roadEdge, water: String
        let landOpacity: Double
        switch theme {
        case .atlas:
            (base,text,roadEdge,water) = ("#FCFBF0","#32333D","#A8ABB0","#A6D4F0")
            landOpacity = 0.56
        case .blueprint:
            (base,text,roadEdge,water) = ("#F2F7FB","#28405A","#B0C1D1","#A9D9ED")
            landOpacity = 0.32
        case .contrast:
            (base,text,roadEdge,water) = ("#F7F7F6","#2C2A36","#C4C3C6","#BBD8E3")
            landOpacity = 0.19
        default:
            base = rideCard ? "#102730" : ink(focus ? "#f3f4ef":"#f7f5e8","#142926")
            text = ink("#364740","#D2E5DA")
            roadEdge = ink("#c9c6b9","#132523")
            water = rideCard ? "#297E9B" : ink("#a2d5e8","#195372")
            landOpacity = focus ? 0.43 : 1
        }
        var layers: [JSON] = [["id":"background","type":"background","paint":["background-color":base]]]
        var sources: JSON = [:]
        for (i,pack) in packs.enumerated() {
            let source = "area-\(i)"
            sources[source] = ["type":"vector","url":"pmtiles://"+pack.url.absoluteString]
            func add(_ layer:String,_ name:String,_ type:String,_ paint:JSON, layout:JSON = [:], zoom:Int = 8, filter:[Any] = []) {
                // Leave navigation overlays out of the exported map. The two
                // saturated lines on the card belong to the recording.
                if rideCard && ["bike","access","rail"].contains(name) { return }
                var spec:JSON = ["id":source+"-"+name,"source":source,"source-layer":layer,"type":type,"paint":paint,"minzoom":zoom]
                if !layout.isEmpty { spec["layout"] = layout }
                if !filter.isEmpty { spec["filter"] = filter }
                layers.append(spec)
            }
            let fills = [("farmland","#f1f1d9","#1C3029"),("grass","#e4edca","#22392F"),("residential","#f4efe6","#293838"),
                         ("industrial","#e9e5df","#343F3E"),("park","#cee5b4","#254835"),("wood","#badaaf","#204533"),
                         ("water","#a2d5e8","#195372"),("building","#dfd9ce","#40514F")]
            for (kind,day,night) in fills {
                let fill = kind == "water" ? water : ink(day,night)
                let opacity = kind == "water" ? 1.0 : landOpacity
                add("land",kind,"fill",["fill-color":fill,"fill-opacity":opacity],zoom:kind == "building" ? 14 : 8,filter:["==","class",kind])
            }
            func line(_ group:String,_ key:String,_ color:String,_ width:Double,_ z:Int,_ filter:[Any] = [],_ dash:[Double] = [],_ alpha:Double = 1) {
                let stops:[[Double]] = [[10,width*0.25],[13,width*0.65],[16,width*1.3],[19,width*2.4]]
                var paint:JSON = ["line-color":color,"line-width":["base":1.35,"stops":stops] as JSON,"line-opacity":alpha]
                if !dash.isEmpty { paint["line-dasharray"] = dash }
                add(group,key,"line",paint,layout:["line-join":"round","line-cap":"round"],zoom:z,filter:filter)
            }
            // Keep cycling strokes legible at overview scale without letting
            // them overtake the 6.6 pt active GPX as the map zooms in.
            func stroke(_ group:String, _ key:String, _ color:String, _ widths:[Double],
                        _ z:Int, _ filter:[Any], _ dash:[Double] = []) {
                let stops = zip([9.0,12,15,18],widths).map { [$0.0,$0.1] }
                var paint:JSON = ["line-color":color,"line-width":["stops":stops]]
                if !dash.isEmpty { paint["line-dasharray"] = dash }
                add(group,key,"line",paint,layout:["line-join":"round","line-cap":"round"],zoom:z,filter:filter)
            }
            line("waterway","rivers",emphasis ? water : ink("#8ec9df","#236184"),6,9,["in","class","canal","river"])
            line("waterway","streams",ink("#a0cfe0","#235372"),1.5,12,["in","class","stream","ditch"])
            line("roads","rail",emphasis ? "#AAA9A9" : ink("#afaaa5","#657272"),emphasis ? 1.1 : 1.5,11,["==","class","rail"],[4,3])
            let roads = [("service",2.7,13),("minor",4.0,10),("major",6.0,9),("motorway",7.0,9)]
            for (kind,w,z) in roads {
                line("roads",kind+"-rim",roadEdge,emphasis ? w*0.82+1.3 : w+1.5,z,["==","class",kind])
            }
            for (kind,w,z) in roads {
                let fill = emphasis ? (kind == "motorway" ? "#EAE4DE" : "#FFFFFF") : ink(kind == "motorway" ? "#f6d1ac":"#fffefa","#475956")
                line("roads",kind,fill,emphasis ? w*0.82 : w,z,["==","class",kind])
            }
            line("roads","paths",atlas ? "#949591" : ink("#968f7d","#8C9F95"),1.25,13,["in","class","footway","track","path"],[2,2])
            let cycle = Self.cycleFilters()
            let casing = hex(inks.rim)
            if emphasis {
                let path:[Any] = ["all",["==","class","cycleway"],["!in","bicycle","no","dismount"]]
                stroke("roads","bike-rim","#FFFFFF",atlas ? [2.9,3.9,5.1,6.6] : [2.4,3.3,4.6,5.4],11,path)
                stroke("roads","bike",hex(inks.cycleway),atlas ? [1.3,2.3,3.2,4.3] : [1.1,1.9,2.8,3.6],11,path)
                if networks && atlas {
                    // Route relations are independent of the road beneath.
                    // Leave gaps between dots so shared paths remain legible.
                    stroke("routes","bike-local",hex(CyclingInk.local),[1.35,2.55,3.45,4.0],11,
                           ["==","network","lcn"],CyclingInk.localDots)
                    stroke("routes","bike-net",hex(inks.network),[1.85,3.35,4.45,5.1],9,
                           ["==","network","rcn"],inks.networkDash)
                    stroke("routes","bike-national",hex(CyclingInk.national),[2.1,3.65,4.8,5.35],9,
                           cycle.national,CyclingInk.nationalDots)
                } else if networks {
                    // Signed itineraries can share a way with a numbered
                    // highway. Draw the F line last so its number stays clear.
                    stroke("routes","bike-line","#FFFFFF",[1.8,2.8,3.7,4.4],10,cycle.other)
                    stroke("routes","bike-net",hex(inks.network),[1.4,2.5,3.7,4.3],10,cycle.other,inks.networkDash)
                }
            } else {
                line("roads","bike",hex(inks.cycleway),focus ? 3:2,11,["==","class","cycleway"])
            }
            if highways && atlas {
                stroke("routes","f-highway-rim","#FF9389",[1.05,1.35,1.65,1.95],9,cycle.highway)
                stroke("routes","f-highway",hex(inks.highway),[3.25,4.95,6.10,6.5],9,cycle.highway,CyclingInk.highwayDots)
            } else if highways {
                let rim:[Double] = emphasis ? [4.2,5.8,7.1,8.1] : [3.0,4.4,6.4,8.6]
                let core:[Double] = emphasis ? [2.2,3.5,4.8,5.8] : [1.2,2.1,3.6,5.6]
                stroke("routes","f-highway-rim",casing,rim,9,cycle.highway)
                stroke("routes","f-highway",hex(inks.highway),core,9,cycle.highway)
            }
            if surfaces {
                if atlas {
                    stroke("roads","gravel",hex(CyclingInk.gravel),[1.35,1.8,2.6,3.15],12,
                           ["in","surface","gravel","unpaved"],CyclingInk.gravelDashes)
                } else {
                    line("roads","gravel","#DB8D34",2.3,12,["in","surface","gravel","unpaved"],[2.2,1.8])
                }
                line("roads","cobbles",ink("#9B5A4D","#F3AC92"),2.3,12,["==","surface","cobble"],[0.5,1.7])
            }
            if networks && !emphasis {
                line("routes","bike-line",ink("#E64F49","#FF9280"),1.15,10,cycle.other,[],0.6)
                line("routes","bike-net",hex(inks.network),3,10,cycle.other,inks.networkDash)
            }
            if trails {
                line("walking_routes","walk-net",hex(inks.walking),emphasis ? 2.0 : 2.8,11,[],[0.15,2.65])
            }
            line("roads","access",atlas ? "#A44C32" : ink("#BD445C","#FF7899"),1.7,atlas ? 14 : 15,
                 ["in","bicycle","no","dismount"],atlas ? [4.6,2.1] : [3.3,1.7])
            func labels(_ group:String,_ key:String,_ field:String,_ size:Double,_ z:Int,_ filter:[Any] = [],_ color:String? = nil,_ along:Bool = false) {
                var layout:JSON = ["text-field":field,"text-font":["Noto"],"text-size":size,"text-padding":4,"text-max-width":14]
                if along { layout["symbol-placement"] = "line"; layout["symbol-spacing"] = 280 }
                add(group,key,"symbol",["text-color":color ?? text,"text-halo-color":base,"text-halo-width":1.6],layout:layout,zoom:z,filter:filter)
            }
            labels("roads","streets","{name}",atlas ? 12.0 : 11.5,focus ? 15:14,["has","name"],nil,true)
            if amenities {
                for (kind,caption) in [("cafe","Café"),("drinking_water",t("Water","Вода")),("toilets","WC"),("bicycle_parking","P"),("restaurant",t("Food","Їжа")),("bicycle_repair_station",t("Repair","Ремонт")),("bicycle_rental",t("Bikes","Прокат")),("viewpoint",t("View","Огляд"))] {
                    labels("poi","poi-"+kind,caption,11,15,["==","class",kind],ink("#92541C","#FFCE92"))
                }
            }
            let bikeRef = emphasis ? (atlas ? "#61379B" : "#613186") : ink("#B13C36","#FF9982")
            let walkRef = emphasis ? hex(inks.walking) : ink("#5059A5","#ACBFFF")
            for (group,enabled,color) in [("junctions",networks,bikeRef),("walking_junctions",trails,walkRef)] where enabled {
                add(group,group+"-disc","circle",["circle-radius":10,"circle-stroke-color":color,"circle-stroke-width":1.25,"circle-color":base],zoom:14,filter:["has","ref"])
                labels(group,group+"-ref","{ref}",11,14,["has","ref"],color)
            }
            // Place names stay horizontal as the rider tilts or rotates the
            // map. Give them priority over street names in the collision pass.
            func settlement(_ key:String,_ classes:[String],_ zoom:Int,_ size:Double,_ major:Bool = false) {
                let color = theme == .blueprint ? "#113B79" : ink("#064C3D","#ACF6DC")
                let sizes:[[Double]] = [[9,size-2],[12,size],[15,size+2]]
                add("places",key,"symbol",[
                    "text-color":color, "text-halo-color":ink("#FFFFFC","#102720"),
                    "text-halo-width":major ? 2.7 : 2.1
                ],layout:[
                    "text-field":"{name}","text-font":["Noto"],"text-size":["stops":sizes],
                    "text-transform":major ? "uppercase" : "none",
                    "text-letter-spacing":major ? 0.08 : 0.025, "text-padding":5,
                    "text-variable-anchor":["center","top","bottom","left","right"],
                    "text-radial-offset":0.55,"text-max-width":13,
                    "text-pitch-alignment":"viewport","text-rotation-alignment":"viewport"
                ],zoom:zoom,filter:["in","class"] + classes)
            }
            settlement("localities",["suburb","hamlet"],13,13)
            settlement("villages",["village"],11,15.5)
            settlement("towns",["town"],9,18.5,true)
            settlement("cities",["city"],9,21,true)
            if atlas && networks {
                labels("routes","national-ref","{ref}",12.0,12,
                       ["all",cycle.national,["has","ref"]],"#873356",true)
            }
            if highways && atlas {
                // A local stretchable shield stays upright even under pitch.
                add("routes","f-highway-ref","symbol",["text-color":"#FFFFFF"],layout:[
                    "text-field":"{ref}","text-font":["Noto"],"text-size":13.0,"text-padding":6,
                    "symbol-placement":"line","symbol-spacing":325,"symbol-avoid-edges":false,
                    "text-rotation-alignment":"viewport","text-pitch-alignment":"viewport",
                    "icon-image":Self.badgeName,"icon-text-fit":"both","icon-text-fit-padding":[3,5,3,5],
                    "icon-rotation-alignment":"viewport","icon-pitch-alignment":"viewport","icon-padding":20
                ],zoom:9,filter:cycle.highway)
            } else if highways {
                add("routes","f-highway-ref","symbol",[
                    "text-color":emphasis ? "#FFFFFF" : ink("#054875","#B3E7FF"),
                    "text-halo-color":emphasis && theme != .contrast ? hex(inks.highway) : casing,
                    "text-halo-width":emphasis ? 3.6 : 2.2
                ],layout:[
                    "text-field":"{ref}","text-font":["Noto"],"text-size":emphasis ? 15.5 : 13.5,"text-padding":5,
                    "symbol-placement":"line","symbol-spacing":emphasis ? 185 : 210,"text-offset":[0,-0.92],
                    "text-rotation-alignment":"viewport","text-pitch-alignment":"viewport"
                ],zoom:10,filter:cycle.highway)
            }
        }
        let glyphs = resource("Fonts").absoluteString + "/{fontstack}/{range}.pbf"
        let style:JSON = ["version":8,"name":"Het Leen · "+theme.rawValue,"sources":sources,"glyphs":glyphs,"layers":layers]
        let target = URL.temporaryDirectory.appendingPathComponent("leen-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject:style,options:.withoutEscapingSlashes).write(to:target,options:.atomic)
        return target
    }
}
