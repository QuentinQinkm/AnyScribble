import AVFoundation

// Run on a drawing or pinch UI test movie. Read timestamps only. This detects
// recurring recording stalls, without assuming the Mac video changes every frame.
guard CommandLine.arguments.count > 1 else {
    print("Usage: swift Tests/RecordingCadence.swift <take.mov> ...")
    exit(2)
}
var failed = false
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: url)
    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
          let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else {
        print("Could not read a finished video track in \(url.lastPathComponent)")
        exit(2)
    }
    var times = [Double]()
    repeat {
        times.append(cursor.presentationTimeStamp.seconds)
    } while cursor.stepInDecodeOrder(byCount: 1) == 1
    times.sort()
    // Allow the initial half-second for recorder startup. The 24 fps movie
    // should not repeatedly skip more than one interval during interaction.
    let steady = times.filter { $0 >= 0.5 }
    let gaps = zip(steady, steady.dropFirst()).map { $1 - $0 }
    let stalls = gaps.filter { $0 > 0.100 }.count
    let pass = (steady.last ?? 0) >= 2 && stalls < 2 && (gaps.max() ?? 0) < 0.25
    print(pass ? "PASS" : "FAIL", url.lastPathComponent, "gaps over 100 ms", stalls,
          "longest gap (ms)", Int(((gaps.max() ?? 0) * 1000).rounded()))
    if !pass { failed = true }
}
if failed { exit(1) }
