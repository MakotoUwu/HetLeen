import XCTest
import UIKit
@preconcurrency import MapLibre
import CoreLocation
@testable import HetLeen

final class MapTests: XCTestCase {
    @MainActor func testRecordedWalkNeverBecomesACyclingDetour() async throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ride = Ride(testFile:file)
        ride.showRoute()
        ride.start()
        let stop = ride.track.stops[12]
        let dial = NorthDial()
        func scene() -> VectorMap {
            VectorMap(ride:ride, style:VectorStyle(theme:.atlas,networks:true,surfaces:false,
                trails:false,amenities:true,version:0),dial:dial,wantsPhone:false,showsCourse:false,
                mode:.centered,pitch:0,autoZoom:false,locked:false,zoom:0,reset:ride.resetMap,
                browsing:false,walking:ride.walkMap,includesParkWalk:true,showTrails:false,
                reduceMotion:true,progress:ride.progress,position:ride.position,heading:0,
                northUp:true,following:false,parking:ride.bike,visited:ride.visited,
                routeRevision:ride.routeRevision,walkStopID:ride.walkStopID,
                trailVersion:ride.trailVersion,rejoinRevision:ride.navigator.rejoinRevision,onPitch:{ _ in })
        }
        let atlas = Atlas(scene())
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene:windowScene)
        window.rootViewController = UIViewController()
        atlas.frame = window.bounds
        window.rootViewController?.view.addSubview(atlas)
        window.isHidden = false
        defer {
            atlas.close()
            window.isHidden = true
            ride.pause()
            try? FileManager.default.removeItem(at:file)
        }
        for _ in 0..<100 where dial.map?.style?.layer(withIdentifier:"trail") == nil {
            try await Task.sleep(for:.milliseconds(50))
        }
        let style = try XCTUnwrap(dial.map?.style)
        func layer(_ id:String) throws -> MLNLineStyleLayer {
            try XCTUnwrap(style.layer(withIdentifier:id) as? MLNLineStyleLayer,id)
        }
        func fix(_ point:Geo,_ seconds:Double) {
            ride.receive(CLLocation(coordinate:point.cl,altitude:5,horizontalAccuracy:3,verticalAccuracy:3,
                course:0,speed:1.5,timestamp:Date().addingTimeInterval(seconds)))
        }
        fix(stop.point,-10)
        ride.walk(stopID:12)
        fix(Geo(stop.point.lat+0.00012,stop.point.lon),0)
        ride.retrace()
        atlas.refresh(scene())
        let walkSource = try XCTUnwrap(style.source(withIdentifier:"breadcrumb") as? MLNShapeSource)
        XCTAssertNotNil(walkSource.shape)
        XCTAssertTrue(try layer("trail").isVisible)
        XCTAssertTrue(try layer("back").isVisible)
        XCTAssertFalse(try layer("rejoin").isVisible)
        XCTAssertNotEqual(try layer("trail").sourceIdentifier,try layer("rejoin").sourceIdentifier)
        let total = try XCTUnwrap(ride.workout.walks?.total)
        XCTAssertGreaterThan(total,10)
        ride.resumeCycling()
        atlas.refresh(scene())
        for name in ["trail","trail-rim","back","rejoin"] {
            XCTAssertFalse(try layer(name).isVisible,name)
        }
        XCTAssertNil(walkSource.shape)
        XCTAssertTrue(try layer("walk-overlay").isVisible)
        XCTAssertEqual(ride.workout.walks?.total,total)
        ride.undoLastAction()
        atlas.refresh(scene())
        XCTAssertNotNil(walkSource.shape)
        XCTAssertTrue(try layer("trail").isVisible)
        XCTAssertTrue(try layer("back").isVisible)

        // A real cycling detour still works and is removed on pause.
        ride.resumeCycling()
        ride.position = Geo(51.18288,3.601905)
        ride.workout.progress = ride.track.stops[2].meters
        ride.deviation = 128
        ride.lastFix = Date()
        ride.navigator.update(ride)
        for _ in 0..<200 where ride.navigator.calculating {
            try await Task.sleep(for:.milliseconds(20))
        }
        XCTAssertNotNil(ride.navigator.rejoin)
        atlas.refresh(scene())
        XCTAssertTrue(try layer("rejoin").isVisible)
        XCTAssertTrue(try layer("rejoin-rim").isVisible)
        XCTAssertFalse(try layer("trail").isVisible)
        XCTAssertNil(walkSource.shape)
        ride.pause()
        atlas.refresh(scene())
        XCTAssertFalse(try layer("rejoin").isVisible)
        XCTAssertFalse(try layer("rejoin-rim").isVisible)
        XCTAssertTrue(try layer("walk-overlay").isVisible)
    }

    func testNearbyNamesFollowActualLocationsInsideAllBundledMaps() throws {
        let places = Settlement.bundled
        XCTAssertFalse(places.isEmpty)
        XCTAssertEqual(Set(places.map(\.center)).count,places.count)
        XCTAssertTrue(places.allSatisfy { !$0.name.isEmpty })
        for (metres,name) in [(0.0,"Eeklo"),(5_000,"Waarschoot"),(10_000,"Eeksken"),
                              (14_100,"Beke"),(17_200,"Ronsele"),(19_250,"Oostwinkel")] {
            XCTAssertEqual(Settlement.near(Track.loop.at(metres))?.name,name)
        }
        XCTAssertEqual(Settlement.near(Geo(51.054,3.725))?.name,"Gent")
        XCTAssertEqual(Settlement.near(Geo(51.028,4.48))?.name,"Mechelen")
        let eeklo = try XCTUnwrap(Settlement.near(Track.loop.at(0)))
        XCTAssertNil(Settlement.near(nil,keeping:eeklo))
        XCTAssertNil(Settlement.near(Geo(50.84,4.35),keeping:eeklo))
    }

    func testNearbyNameIsStableAroundAMidpoint() throws {
        let town = try XCTUnwrap(Settlement.bundled.first { $0.name == "Eeklo" })
        let village = try XCTUnwrap(Settlement.bundled.first { $0.name == "Waarschoot" })
        let justPast = town.center.interpolate(village.center,0.505)
        XCTAssertEqual(Settlement.near(justPast),village)
        XCTAssertEqual(Settlement.near(justPast,keeping:town),town)
        XCTAssertEqual(Settlement.near(town.center.interpolate(village.center,0.6),keeping:town),village)
        XCTAssertEqual(Settlement.near(town.center,keeping:village),town)
    }

    func testPlaceNamesAppearBeforeStreetsAndStayUprightAcrossThemes() throws {
        typealias JSON = [String:Any]
        let pack = try XCTUnwrap(MapPack.all().first)
        for theme in MapTheme.allCases {
            let style = VectorStyle(theme:theme,networks:false,surfaces:false,trails:false,amenities:false,version:0)
            let url = try style.write(packs:[pack])
            defer { try? FileManager.default.removeItem(at:url) }
            let spec = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? JSON)
            let layers = try XCTUnwrap(spec["layers"] as? [JSON])
            func label(_ key:String) throws -> JSON {
                try XCTUnwrap(layers.first { ($0["id"] as? String) == "area-0-" + key })
            }
            let street = try XCTUnwrap(label("streets")["minzoom"] as? Int)
            for key in ["cities","towns","villages","localities"] {
                let layer = try label(key)
                XCTAssertEqual(layer["source-layer"] as? String,"places")
                XCTAssertLessThan(try XCTUnwrap(layer["minzoom"] as? Int),street)
                let layout = try XCTUnwrap(layer["layout"] as? JSON)
                XCTAssertEqual(layout["text-pitch-alignment"] as? String,"viewport")
                XCTAssertEqual(layout["text-rotation-alignment"] as? String,"viewport")
            }
        }
    }

    func testPhoneDirectionIsSeparateFromCourse() {
        XCTAssertEqual(Bearing.validHeading(trueNorth:359,magnetic:2,accuracy:14,age:1),359)
        XCTAssertEqual(Bearing.validHeading(trueNorth:-1,magnetic:2,accuracy:14,age:1),2)
        XCTAssertNil(Bearing.validHeading(trueNorth:-1,magnetic:-1,accuracy:14,age:1))
        XCTAssertNil(Bearing.validHeading(trueNorth:37,magnetic:33,accuracy:-1,age:1))
        XCTAssertNil(Bearing.validHeading(trueNorth:12,magnetic:10,accuracy:61,age:1))
        XCTAssertNil(Bearing.validHeading(trueNorth:12,magnetic:10,accuracy:2,age:60))
        XCTAssertEqual(Bearing.difference(1,359),2)
        XCTAssertEqual(Bearing.difference(359,1),-2)
        XCTAssertTrue(Bearing.needsHeading(realPosition:true,following:false,walking:false,moving:true))
        XCTAssertTrue(Bearing.needsHeading(realPosition:true,following:true,walking:false,moving:false))
        XCTAssertTrue(Bearing.needsHeading(realPosition:true,following:true,walking:true,moving:true))
        XCTAssertFalse(Bearing.needsHeading(realPosition:true,following:true,walking:false,moving:true))
        XCTAssertFalse(Bearing.needsHeading(realPosition:false,following:false,walking:false,moving:false))
    }

    func testDirectionInRotatedAndTiltedViews() {
        let dot = CGPoint(x:55,y:97)
        XCTAssertEqual(Bearing.angle(from:dot,toward:CGPoint(x:55,y:90),fallback:90),0,accuracy:0.001)
        XCTAssertEqual(Bearing.angle(from:dot,toward:CGPoint(x:65,y:97),fallback:0),.pi/2,accuracy:0.001)
        XCTAssertEqual(Bearing.angle(from:dot,toward:CGPoint(x:45,y:87),fallback:0),-.pi/4,accuracy:0.001)
        XCTAssertEqual(Bearing.angle(from:dot,toward:dot,fallback:-45),-.pi/4,accuracy:0.001)
    }

    @MainActor func testLandmarksAreOfflineAndIndependentOfTimedJunctions() throws {
        let route = Track.loop
        let area = try XCTUnwrap(MapPack.all().first { $0.name == "Eeklo" })
        let sites = RouteSight.all
        XCTAssertEqual(sites.count,9)
        XCTAssertEqual(Set(sites.map(\.id)).count,sites.count)
        XCTAssertEqual(sites.map { $0.nearest.meters },sites.map { $0.nearest.meters }.sorted())
        for site in sites {
            XCTAssertTrue(area.contains(site.point))
            XCTAssertNotNil(UIImage(systemName:site.kind.icon),site.kind.icon)
            XCTAssertLessThan(site.nearest.offset,1150)
            XCTAssertEqual(site.source.host,"inventaris.onroerenderfgoed.be")
            XCTAssertFalse(site.tip.isEmpty || site.story.isEmpty)
        }
        let mill = try XCTUnwrap(sites.first { $0.id == 33243 })
        XCTAssertEqual(mill.nearest.offset,37,accuracy:3)
        XCTAssertEqual(route.stops.map(\.number),[98,62,88,5,11,60,24,13,9,59,56,54,57,58,98])
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let before = ride.schedule.finish
        ride.showOnMap(mill.point)
        XCTAssertEqual(ride.focusPoint,mill.point)
        XCTAssertEqual(ride.schedule.finish,before)
        XCTAssertNil(ride.trip)
        XCTAssertFalse(ride.walkMap)
    }

    func testCyclingTintLeavesTheRoadVisibleAcrossThemesAndProgress() {
        for theme in MapTheme.allCases {
            let body = CyclingStroke(.center,theme:theme)
            let edge = CyclingStroke(.edge,theme:theme)
            let completed = CyclingStroke(.riddenEdge,theme:theme)
            XCTAssertTrue((0.45...0.70).contains(body.opacity))
            XCTAssertEqual(edge.gap,body.width)
            XCTAssertEqual(completed.gap,body.width)
            XCTAssertEqual(edge.width,completed.width)
            XCTAssertNotEqual(edge.color,completed.color)
        }
    }

    func testOfflineCoverage() throws {
        let packed = MapPack.all()
        XCTAssertTrue(Set(["Eeklo","Gent","Mechelen"]).isSubset(of:Set(packed.map(\.name))))
        let home = try XCTUnwrap(packed.first { $0.name == "Eeklo" })
        XCTAssertFalse(home.removable)
        for track in [Track.loop,ParkData.approach,try XCTUnwrap(ParkData.walk)] {
            XCTAssertTrue(track.points.allSatisfy(home.contains))
        }
        XCTAssertFalse(home.contains(Geo(51.0277,4.4817)))
        XCTAssertTrue(packed.contains { $0.contains(Geo(51.0277,4.4817)) })
    }

    func testRejectsTruncatedFilesAndOutOfBoundsOffsets() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pmtiles")
        defer { try? FileManager.default.removeItem(at:url) }
        let sample = try Data(contentsOf:resource("Eeklo.pmtiles"))
        try sample.prefix(126).write(to:url)
        XCTAssertThrowsError(try MapPack(url))
        try sample.prefix(130).write(to:url)
        XCTAssertThrowsError(try MapPack(url))
        var bad = sample
        bad.replaceSubrange(56..<64,with:Array(repeating:UInt8(255),count:8))
        try bad.write(to:url)
        XCTAssertThrowsError(try MapPack(url))
    }

    @MainActor func testInstallLocalPackAndRejectDuplicate() async throws {
        let temp = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pmtiles")
        let target = MapPack.directory.appendingPathComponent(temp.lastPathComponent)
        try FileManager.default.copyItem(at:resource("Eeklo.pmtiles"),to:temp)
        defer {
            try? FileManager.default.removeItem(at:temp)
            try? FileManager.default.removeItem(at:target)
        }
        try await MapPack.install(temp)
        let pack = try XCTUnwrap(MapPack.all().first { $0.id == temp.lastPathComponent })
        XCTAssertTrue(pack.removable)
        do { try await MapPack.install(temp); XCTFail("An existing pack was replaced") }
        catch MapPack.Problem.duplicate {}
        do { try await MapPack.install(URL(string:"http://example.invalid/map.pmtiles")!); XCTFail("Unencrypted URL accepted") }
        catch MapPack.Problem.address {}
    }

    func testEachThemeUsesLocalSourcesAndOptionalLayers() throws {
        let packs = MapPack.all()
        for theme in MapTheme.allCases {
            for extra in [true,false] {
                let style = VectorStyle(theme:theme,networks:true,surfaces:extra,trails:extra,amenities:true,version:0)
                let url = try style.write(packs:packs)
                defer { try? FileManager.default.removeItem(at:url) }
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
                XCTAssertTrue((json["glyphs"] as? String)?.hasPrefix("file://") == true)
                let sources = try XCTUnwrap(json["sources"] as? [String:[String:String]])
                XCTAssertEqual(sources.count,packs.count)
                for source in sources.values { XCTAssertTrue(source["url"]?.hasPrefix("pmtiles://file://") == true) }
                let layers = try XCTUnwrap(json["layers"] as? [[String:Any]])
                let ids = layers.compactMap{$0["id"] as? String}
                XCTAssertEqual(Set(ids).count, layers.count)
                XCTAssertEqual(ids.contains("area-0-gravel"),extra)
                XCTAssertEqual(ids.contains("area-0-walk-net"),extra)
                XCTAssertTrue(ids.contains("area-0-bike-net"))
            }
        }
    }

    func testCycleHighwaysAndOtherNetworksToggleIndependently() throws {
        typealias JSON = [String:Any]
        let pack = try XCTUnwrap(MapPack.all().first { $0.name == "Mechelen" })
        for theme in MapTheme.allCases {
            for (highways, networks) in [(true,true), (true,false), (false,true), (false,false)] {
                let style = VectorStyle(theme:theme, networks:networks, surfaces:true, trails:true,
                                        amenities:false, version:0, highways:highways)
                let url = try style.write(packs:[pack])
                defer { try? FileManager.default.removeItem(at:url) }
                let spec = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? JSON)
                let layers = try XCTUnwrap(spec["layers"] as? [JSON])
                func layer(_ key: String) -> JSON? {
                    layers.first { ($0["id"] as? String) == "area-0-" + key }
                }
                XCTAssertEqual(layer("bike-net") != nil, networks)
                XCTAssertEqual(layer("junctions-ref") != nil, networks)
                if theme == .atlas {
                    for key in ["bike-local", "bike-national", "national-ref"] {
                        XCTAssertEqual(layer(key) != nil, networks, key)
                    }
                    // Infrastructure and surface data remain useful with both overlays off.
                    XCTAssertNotNil(layer("bike"))
                    XCTAssertNotNil(layer("gravel"))
                }
                XCTAssertNotNil(layer("walk-net"))
                XCTAssertNotNil(layer("access"))
                for suffix in ["-rim", "", "-ref"] {
                    XCTAssertEqual(layer("f-highway" + suffix) != nil, highways)
                }
                guard highways else { continue }
                let line = try XCTUnwrap(layer("f-highway"))
                let rim = try XCTUnwrap(layer("f-highway-rim"))
                let ref = try XCTUnwrap(layer("f-highway-ref"))
                let layout = try XCTUnwrap(ref["layout"] as? JSON)
                XCTAssertEqual(layout["text-field"] as? String, "{ref}")
                XCTAssertEqual(layout["text-font"] as? [String], ["Noto"])
                let paint = try XCTUnwrap(line["paint"] as? JSON)
                let expected: String = switch theme {
                case .explore, .ride: "#0874BA"
                case .night: "#69C7FF"
                case .atlas: "#EE2639"
                case .blueprint: "#1647CC"
                case .contrast: "#FFB526"
                }
                XCTAssertEqual(paint["line-color"] as? String, expected)
                let filter = try XCTUnwrap(line["filter"] as? NSArray)
                for component in [line,rim,ref] {
                    XCTAssertEqual(component["source-layer"] as? String, "routes")
                    XCTAssertEqual(component["filter"] as? NSArray, filter)
                }
            }
        }
    }

    func testCyclingStylesKeepHighwaysReadableAndAccessWarningsAboveThem() throws {
        typealias JSON = [String:Any]
        let pack = try XCTUnwrap(MapPack.all().first { $0.name == "Mechelen" })
        for theme in [MapTheme.atlas,.blueprint,.contrast] {
            let style = VectorStyle(theme:theme,networks:true,surfaces:true,trails:true,amenities:false,version:0)
            let url = try style.write(packs:[pack])
            defer { try? FileManager.default.removeItem(at:url) }
            let spec = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? JSON)
            let layers = try XCTUnwrap(spec["layers"] as? [JSON])
            func index(_ key: String) throws -> Int {
                try XCTUnwrap(layers.firstIndex { ($0["id"] as? String) == "area-0-" + key })
            }
            func paint(_ key: String) throws -> JSON {
                let layer = layers[try index(key)]
                return try XCTUnwrap(layer["paint"] as? JSON)
            }
            func widths(_ key: String) throws -> [Double] {
                let values = try XCTUnwrap(paint(key)["line-width"] as? JSON)
                let stops = try XCTUnwrap(values["stops"] as? [[Double]])
                XCTAssertEqual(stops.map { $0[0] }, [9,12,15,18])
                return stops.map { $0[1] }
            }
            let routes = theme == .atlas ? ["bike-local","bike-net","bike-national"] : ["bike-net"]
            let order = try (["bike"] + routes + ["f-highway-rim","f-highway","gravel","access"]).map(index)
            XCTAssertEqual(order,order.sorted())
            let cycleway = try widths("bike")
            let highway = try widths("f-highway")
            let rim = try widths("f-highway-rim")
            if theme == .atlas {
                let lines = try (routes + ["f-highway"]).map(widths)
                for (smaller, larger) in zip(lines, lines.dropFirst()) {
                    for (a, b) in zip(smaller, larger) { XCTAssertLessThan(a,b) }
                }
            }
            for i in highway.indices {
                XCTAssertLessThan(cycleway[i],highway[i])
                if theme == .atlas {
                    // The dots sit on a fine continuous line in Atlas.
                    XCTAssertLessThan(rim[i],highway[i])
                } else {
                    XCTAssertLessThan(highway[i],rim[i])
                }
                XCTAssertLessThan(highway[i],CyclingStroke.centerWidth)
            }
            let inks = theme.cycling
            let casing = theme == .atlas ? 0xFF9389 : inks.rim
            for (layer,color) in [("bike",inks.cycleway),("bike-net",inks.network),("walk-net",inks.walking),
                                  ("f-highway",inks.highway),("f-highway-rim",casing)] {
                XCTAssertEqual(try paint(layer)["line-color"] as? String,String(format:"#%06X",color))
            }
            XCTAssertEqual(try paint("bike-net")["line-dasharray"] as? [Double],inks.networkDash)
            let ref = try XCTUnwrap(layers[index("f-highway-ref")]["layout"] as? JSON)
            XCTAssertEqual(ref["text-pitch-alignment"] as? String,"viewport")
            XCTAssertEqual(ref["text-rotation-alignment"] as? String,"viewport")
        }
    }

    func testAtlasDistinguishesRoutesFromInfrastructureAtEveryScale() throws {
        typealias JSON = [String:Any]
        let pack = try XCTUnwrap(MapPack.all().first { $0.name == "Mechelen" })
        let style = VectorStyle(theme:.atlas,networks:true,surfaces:true,trails:true,amenities:false,version:0)
        let url = try style.write(packs:[pack])
        defer { try? FileManager.default.removeItem(at:url) }
        let spec = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? JSON)
        let layers = try XCTUnwrap(spec["layers"] as? [JSON])
        func layer(_ key:String) throws -> JSON {
            try XCTUnwrap(layers.first { $0["id"] as? String == "area-0-" + key },key)
        }
        func paint(_ key:String) throws -> JSON {
            try XCTUnwrap(layer(key)["paint"] as? JSON,key)
        }
        let signs = [
            ("bike-local","#367CCD",CyclingInk.localDots), ("bike-net","#7746B6",MapTheme.atlas.cycling.networkDash),
            ("bike-national","#B13D76",CyclingInk.nationalDots), ("f-highway","#EE2639",CyclingInk.highwayDots)
        ]
        for (key, color, dots) in signs {
            let path = try layer(key)
            XCTAssertEqual(path["source-layer"] as? String,"routes",key)
            let layout = try XCTUnwrap(path["layout"] as? JSON)
            XCTAssertEqual(layout["line-cap"] as? String,"round",key)
            let stroke = try paint(key)
            XCTAssertEqual(stroke["line-color"] as? String,color,key)
            XCTAssertEqual(stroke["line-dasharray"] as? [Double],dots,key)
        }
        XCTAssertEqual(try layer("bike-local")["filter"] as? [String],["==","network","lcn"])
        XCTAssertEqual(try layer("bike-net")["filter"] as? [String],["==","network","rcn"])
        // The national overlay must exclude the same numbered relations as the F layer includes.
        let highway = try XCTUnwrap(layer("f-highway")["filter"] as? NSArray)
        let ncn: NSArray = ["==",["get","network"],"ncn"]
        let icn: NSArray = ["==",["get","network"],"icn"]
        let numbered = try XCTUnwrap(highway.compactMap { $0 as? NSArray }.first { $0.contains(ncn) })
        XCTAssertTrue(numbered.contains(["==",["slice",["to-string",["get","ref"]],0,1],"F"] as NSArray))
        let national = try XCTUnwrap(layer("bike-national")["filter"] as? NSArray)
        XCTAssertTrue(national.contains(["!",numbered] as NSArray))
        XCTAssertTrue(national.contains(["any",ncn,icn] as NSArray))
        XCTAssertEqual(try layer("f-highway")["minzoom"] as? Int,9)
        XCTAssertNil(try paint("f-highway-rim")["line-dasharray"])
        let badge = try XCTUnwrap(layer("f-highway-ref")["layout"] as? JSON)
        XCTAssertEqual(badge["icon-image"] as? String,VectorStyle.badgeName)
        XCTAssertEqual(badge["icon-rotation-alignment"] as? String,"viewport")
        XCTAssertEqual(badge["icon-pitch-alignment"] as? String,"viewport")
        for road in ["service","minor","major"] {
            XCTAssertEqual(try paint(road)["line-color"] as? String,"#FFFFFF")
            XCTAssertEqual(try paint(road+"-rim")["line-color"] as? String,"#A8ABB0")
        }
        XCTAssertEqual(try layer("bike")["minzoom"] as? Int,11)
        XCTAssertEqual(try layer("bike")["source-layer"] as? String,"roads")
        XCTAssertEqual(try paint("bike")["line-color"] as? String,"#155E9B")
        XCTAssertNil(try paint("bike")["line-dasharray"])
        let bike = try XCTUnwrap(layer("bike")["filter"] as? NSArray)
        XCTAssertTrue(bike.contains(["==","class","cycleway"] as NSArray))
        XCTAssertTrue(bike.contains(["!in","bicycle","no","dismount"] as NSArray))
        XCTAssertEqual(try layer("access")["filter"] as? [String],["in","bicycle","no","dismount"])
        XCTAssertEqual(try layer("access")["minzoom"] as? Int,14)
        XCTAssertEqual(try paint("access")["line-color"] as? String,"#A44C32")
        XCTAssertEqual(try layer("bike-local")["minzoom"] as? Int,11)
        XCTAssertEqual(try layer("bike-net")["minzoom"] as? Int,9)
        XCTAssertEqual(try layer("gravel")["minzoom"] as? Int,12)
        XCTAssertTrue(MapTheme.atlas.defaultSurfaces)
        XCTAssertFalse(MapTheme.explore.defaultSurfaces)
        XCTAssertEqual(try layer("gravel")["source-layer"] as? String,"roads")
        XCTAssertEqual(try paint("gravel")["line-color"] as? String,"#98602D")
        XCTAssertEqual(try paint("gravel")["line-dasharray"] as? [Double],CyclingInk.gravelDashes)
        XCTAssertEqual(try layer("gravel")["filter"] as? [String],["in","surface","gravel","unpaved"])
    }

    @MainActor func testActivityKeepsParkingAndCyclingSeparate() {
        let draft = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:draft) }
        let ride = Ride(testFile:draft)
        ride.start()
        ride.workout.progress = Track.loop.stops[12].meters
        ride.lastFix = Date(); ride.position = ParkData.pois[4].point; ride.accuracy = 6
        XCTAssertEqual(ride.bannerState.icon,"bicycle")
        ride.walk()
        XCTAssertEqual(ride.bannerState.icon,"figure.walk")
        XCTAssertNotNil(ride.bike)
        ride.pause()
        XCTAssertTrue(ride.bannerState.paused)
        ride.resume()
        XCTAssertEqual(ride.bannerState.icon,"figure.walk")
        ride.resumeCycling()
        XCTAssertEqual(ride.bannerState.icon,"bicycle")
        XCTAssertNil(ride.bike)
    }
}
