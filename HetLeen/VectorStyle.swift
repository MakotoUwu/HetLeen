import Foundation

/// Local MapLibre style. Lines and symbols read only local PMTiles and glyph ranges.
struct VectorStyle: Equatable {
    var theme: MapTheme
    var networks: Bool
    var surfaces: Bool
    var trails: Bool
    var amenities: Bool
    var version: Int
    var highways: Bool = true

    // On a shared road each OSM route relation has its own feature. Filter
    // the relation, so a local junction route on the same road stays visible.
    // The bundled tiles encode proposals and diversions in Dutch route names.
    private static func cycleFilters() -> (highway: [Any], other: [Any]) {
        let ref: [Any] = ["to-string", ["get", "ref"]]
        let name: [Any] = ["downcase", ["to-string", ["get", "name"]]]
        let numbered: [Any] = [
            "all", ["==", ["get", "network"], "ncn"],
            ["==", ["slice", ref, 0, 1], "F"],
            [">", ["to-number", ["slice", ref, 1], 0], 0]
        ]
        let highway: [Any] = [
            "all", numbered,
            ["==", ["index-of", "wenslijn", name], -1],
            ["==", ["index-of", "in aanleg", name], -1],
            ["==", ["index-of", "omleiding", name], -1]
        ]
        return (highway, ["!", numbered])
    }

    func write(packs:[MapPack]) throws -> URL {
        typealias JSON = [String:Any]
        let dark = theme == .night, focus = theme == .ride
        func ink(_ light:String,_ night:String) -> String { dark ? night : light }
        let base = ink(focus ? "#f3f4ef":"#f7f5e8","#142926")
        let text = ink("#364740","#D2E5DA")
        var layers: [JSON] = [["id":"background","type":"background","paint":["background-color":base]]]
        var sources: JSON = [:]
        for (i,pack) in packs.enumerated() {
            let source = "area-\(i)"
            sources[source] = ["type":"vector","url":"pmtiles://"+pack.url.absoluteString]
            func add(_ layer:String,_ name:String,_ type:String,_ paint:JSON, layout:JSON = [:], zoom:Int = 8, filter:[Any] = []) {
                var spec:JSON = ["id":source+"-"+name,"source":source,"source-layer":layer,"type":type,"paint":paint,"minzoom":zoom]
                if !layout.isEmpty { spec["layout"] = layout }
                if !filter.isEmpty { spec["filter"] = filter }
                layers.append(spec)
            }
            let fills = [("farmland","#f1f1d9","#1C3029"),("grass","#e4edca","#22392F"),("residential","#f4efe6","#293838"),
                         ("industrial","#e9e5df","#343F3E"),("park","#cee5b4","#254835"),("wood","#badaaf","#204533"),
                         ("water","#a2d5e8","#195372"),("building","#dfd9ce","#40514F")]
            for (kind,day,night) in fills {
                let muted = focus && kind != "water"
                add("land",kind,"fill",["fill-color":ink(day,night),"fill-opacity":muted ? 0.43 : 1.0],zoom:kind == "building" ? 14 : 8,filter:["==","class",kind])
            }
            func line(_ group:String,_ key:String,_ color:String,_ width:Double,_ z:Int,_ filter:[Any] = [],_ dash:[Double] = [],_ alpha:Double = 1) {
                let stops:[[Double]] = [[10,width*0.25],[13,width*0.65],[16,width*1.3],[19,width*2.4]]
                var paint:JSON = ["line-color":color,"line-width":["base":1.35,"stops":stops] as JSON,"line-opacity":alpha]
                if !dash.isEmpty { paint["line-dasharray"] = dash }
                add(group,key,"line",paint,layout:["line-join":"round","line-cap":"round"],zoom:z,filter:filter)
            }
            line("waterway","rivers",ink("#8ec9df","#236184"),6,9,["in","class","canal","river"])
            line("waterway","streams",ink("#a0cfe0","#235372"),1.5,12,["in","class","stream","ditch"])
            line("roads","rail",ink("#afaaa5","#657272"),1.5,11,["==","class","rail"],[4,3])
            let roads = [("service",2.7,13),("minor",4.0,10),("major",6.0,9),("motorway",7.0,9)]
            for (kind,w,z) in roads {
                line("roads",kind+"-rim",ink("#c9c6b9","#132523"),w+1.5,z,["==","class",kind])
            }
            for (kind,w,z) in roads {
                line("roads",kind,ink(kind == "motorway" ? "#f6d1ac":"#fffefa","#475956"),w,z,["==","class",kind])
            }
            line("roads","paths",ink("#968f7d","#8C9F95"),1.25,13,["in","class","footway","track","path"],[2,2])
            line("roads","bike",ink(focus ? "#259282":"#5BA99F","#66BCAD"),focus ? 3:2,11,["==","class","cycleway"])
            let cycle = Self.cycleFilters()
            let casing = ink("#FFFFFF","#082238")
            if highways {
                // Keep the casing visible at overview zooms, below the GPX,
                // road surface, junction network and access overlays.
                for (key, color, extra) in [("f-highway-rim",casing,1.0),("f-highway",ink("#0874BA","#69C7FF"),0.0)] {
                    let widths: [[Double]] = [[9,1.2+1.8*extra],[12,2.1+2.3*extra],[15,3.6+2.8*extra],[18,5.6+3*extra]]
                    add("routes",key,"line",["line-color":color,"line-width":["stops":widths]],
                        layout:["line-join":"round","line-cap":"round"],zoom:9,filter:cycle.highway)
                }
            }
            if surfaces {
                line("roads","gravel","#DB8D34",2.3,12,["in","surface","gravel","unpaved"],[2.2,1.8])
                line("roads","cobbles",ink("#9B5A4D","#F3AC92"),2.3,12,["==","surface","cobble"],[0.5,1.7])
            }
            if networks {
                line("routes","bike-line",ink("#E64F49","#FF9280"),1.15,10,cycle.other,[],0.6)
                line("routes","bike-net",ink("#DD4540","#FF9280"),3,10,cycle.other,[0.16,3.4])
            }
            if trails { line("walking_routes","walk-net",ink("#5969B1","#B6B5FF"),2.8,11,[],[0.15,2.65]) }
            line("roads","access",ink("#BD445C","#FF7899"),1.7,15,["in","bicycle","no","dismount"],[3.3,1.7])
            func labels(_ group:String,_ key:String,_ field:String,_ size:Double,_ z:Int,_ filter:[Any] = [],_ color:String? = nil,_ along:Bool = false) {
                var layout:JSON = ["text-field":field,"text-font":["Noto"],"text-size":size,"text-padding":4,"text-max-width":14]
                if along { layout["symbol-placement"] = "line"; layout["symbol-spacing"] = 280 }
                add(group,key,"symbol",["text-color":color ?? text,"text-halo-color":base,"text-halo-width":1.6],layout:layout,zoom:z,filter:filter)
            }
            labels("roads","streets","{name}",11.5,focus ? 15:14,["has","name"],nil,true)
            if amenities {
                for (kind,caption) in [("cafe","Café"),("drinking_water",t("Water","Вода")),("toilets","WC"),("bicycle_parking","P"),("restaurant",t("Food","Їжа")),("bicycle_repair_station",t("Repair","Ремонт")),("bicycle_rental",t("Bikes","Прокат")),("viewpoint",t("View","Огляд"))] {
                    labels("poi","poi-"+kind,caption,11,15,["==","class",kind],ink("#92541C","#FFCE92"))
                }
            }
            for (group,enabled,color) in [("junctions",networks,ink("#B13C36","#FF9982")),("walking_junctions",trails,ink("#5059A5","#ACBFFF"))] where enabled {
                add(group,group+"-disc","circle",["circle-radius":10,"circle-stroke-color":color,"circle-stroke-width":1.25,"circle-color":base],zoom:14,filter:["has","ref"])
                labels(group,group+"-ref","{ref}",11,14,["has","ref"],color)
            }
            labels("places","villages","{name}",13,12,["in","class","village","suburb","hamlet"])
            labels("places","towns","{name}",17,8,["in","class","city","town"])
            if highways {
                add("routes","f-highway-ref","symbol",[
                    "text-color":ink("#054875","#B3E7FF"),"text-halo-color":casing,"text-halo-width":2.2
                ],layout:[
                    "text-field":"{ref}","text-font":["Noto"],"text-size":13.5,"text-padding":5,
                    "symbol-placement":"line","symbol-spacing":210,"text-offset":[0,-0.92],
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
