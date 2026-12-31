import Foundation

// Compare identical fixes against the original and optimized Track implementations.
// The generated long track exercises GPX files near the app's point limit.
func bench(_ track:Track, count:Int) {
    let queries = (0..<count).map { i in
        let m = track.length * Double(i) / Double(count)
        var point = track.at(m)
        point.lat += Double(i % 17 - 8) * 0.00001
        return (point,m)
    }
    var samples = [Double](), checksum = 0.0
    for _ in 0..<5 {
        let start = DispatchTime.now().uptimeNanoseconds
        for (p,m) in queries {
            let match = track.match(p,near:m)
            checksum += match.meters + match.offset
        }
        samples.append(Double(DispatchTime.now().uptimeNanoseconds-start) / 1e3 / Double(count))
    }
    print("\(track.points.count) points, \(count) fixes, median \(samples.sorted()[2]) µs/fix, checksum \(checksum)")
}
let loop = try GPX.read(Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
bench(loop,count:2000)
let line = (0..<59_990).map { i -> Geo in
    let fraction = Double(i) / 59990
    return Geo(51 + 0.05*sin(fraction*50), 3 + fraction)
}
bench(try Track(points:line),count:400)
