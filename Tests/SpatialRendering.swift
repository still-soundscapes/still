import AVFoundation
import NoiseDSP

// Tests the actual AudioModel graph through its final stereo output, rather than
// channel labels upstream of an unobserved system downmix.
@main struct SpatialRendering {
 @MainActor static func render(direction: Int, rate: Double, variedScene: Bool = false) throws -> [Float] {
  let model = AudioModel()
  model.settings = ListeningSettings()
  model.settings.spatialEnabled = true
  model.settings.directionMotion = false
  model.settings.volume = 0.7
  if variedScene {
   model.settings.color = 2; model.settings.highpass = 800; model.settings.lowpass = 1000
   model.settings.warmth = 9; model.settings.presence = -9; model.settings.width = 1
   model.settings.spatialSources = (0..<8).map { SpatialSource(texture: $0 % 6, level: Double($0)/8, moving: true) }
  }
  try model.startOffline(sampleRate: rate)
  defer { model.finishOffline() }
  model.checkDirection(direction)
  precondition(model.headphoneRenderingConfigured && model.automaticRenderingConfigured)
  var result: [Float] = []
  for block in 0..<72 {
   let buffer = try model.renderOffline()
   let actual = model.spatialDisplay.referencePosition!
   let fixed = AudioModel.spatialPositions[direction]
   precondition(actual.x == fixed.x && actual.y == fixed.y && actual.z == fixed.z,
                "Directional comparisons must use fixed positions, not moving cues")
   if block < 32 { continue } // Settle filter, volume and startup ramps.
   for frame in 0..<Int(buffer.frameLength) {
    for channel in 0..<2 { result.append(buffer.floatChannelData![channel][frame]) }
   }
  }
  precondition(result.allSatisfy { $0.isFinite && abs($0) < 1 })
  precondition(result.contains { abs($0) > 0.0001 })
  return result
 }
 static func power(_ values: [Float], channel: Int) -> Double {
  stride(from: channel, to: values.count, by: 2).reduce(0) { $0 + Double(values[$1] * values[$1]) }
 }
 static func residual(_ a: [Float], _ b: [Float]) -> Double {
  let aa = a.reduce(0.0) { $0 + Double($1)*Double($1) }
  let ab = zip(a,b).reduce(0.0) { $0 + Double($1.0)*Double($1.1) }
  let bb = b.reduce(0.0) { $0 + Double($1)*Double($1) }
  // Reject simple gain/pan differences: fit a separate gain to each ear.
  let gain = ab/aa
  let error = zip(a,b).reduce(0.0) { $0 + pow(Double($1.1)-gain*Double($1.0),2) }
  return sqrt(error/bb)
 }
 @MainActor static func checkRoomAmbience() throws {
  // Run the production graph twice with identical samples; change only ambience
  // live, in both a full scene and the dedicated reference path.
  for reference in [false, true] {
   var outputs = [[Float]]()
   for useRoom in [false, true] {
    let model = AudioModel()
    model.settings = ListeningSettings()
    model.settings.spatialEnabled = true
    model.settings.directionMotion = false
    model.settings.volume = 1
    try model.startOffline(sampleRate: 48000)
    if reference { model.checkDirection(2) }
    var result = [Float]()
    for block in 0..<300 {
     if block == 50 { model.settings.roomAmbience = useRoom }
     if block == 180 { model.settings.roomAmbience = false }
     let buffer = try model.renderOffline()
     for frame in 0..<Int(buffer.frameLength) { for channel in 0..<2 {
      let value = buffer.floatChannelData![channel][frame]
      precondition(value.isFinite && abs(value) < 1, "Room toggle produced invalid output")
      if (100..<150).contains(block) || (250..<300).contains(block) { result.append(value) }
     } }
    }
    model.finishOffline()
    outputs.append(result)
   }
   let split = outputs[0].count / 2
   let dry = Array(outputs[0].prefix(split)), wet = Array(outputs[1].prefix(split))
   let difference = residual(dry, wet)
   precondition(difference > 0.001, "Room ambience must add more than a gain change: \(difference)")
   let returned = residual(Array(outputs[0].suffix(split)), Array(outputs[1].suffix(split)))
   precondition(returned < 0.00001, "Disabling room must restore dry output: \(returned)")
   print("PASS room \(reference ? "reference" : "scene"): live wet residual \(difference), dry restored \(returned), no clipping")
  }
  var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ListeningSettings())) as! [String: Any]
  legacy.removeValue(forKey: "roomAmbience")
  let oldSettings = try JSONDecoder().decode(ListeningSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
  precondition(oldSettings.roomAmbience != true)
  var settings = ListeningSettings()
  settings.roomAmbience = true
  let restored = try JSONDecoder().decode(ListeningSettings.self, from: JSONEncoder().encode(settings))
  precondition(restored.roomAmbience == true)
 }
 @MainActor static func checkMotion() throws {
  for direction in 2...5 {
   let model = AudioModel()
   model.settings = ListeningSettings()
   model.settings.spatialEnabled = true
   try model.startOffline(sampleRate: 48000)
   model.checkDirection(direction)
   var balances = [Double]()
   for block in 0..<340 {
    let buffer = try model.renderOffline()
    if (37...57).contains(block) || (225...245).contains(block) {
     var left = 0.0, right = 0.0
     for frame in 0..<Int(buffer.frameLength) {
      let l = Double(buffer.floatChannelData![0][frame])
      let r = Double(buffer.floatChannelData![1][frame])
      precondition(l.isFinite && r.isFinite && abs(l) < 1 && abs(r) < 1)
      left += l*l; right += r*r
     }
     balances.append((left-right)/(left+right))
    }
   }
   let first = balances.prefix(21).reduce(0,+)/21
   let second = balances.suffix(21).reduce(0,+)/21
   precondition(first * second < 0 && abs(first-second) > 0.05,
    "Direction motion must produce changing interaural cues, not just tone: \(direction), \(first), \(second)")
   model.settings.directionMotion = false
   for _ in 0..<150 { _ = try model.renderOffline() }
   let fixed = try model.renderOffline()
   // Compare against the same seeded production graph kept stationary from
   // startup. A centered HRTF need not produce identical samples in both ears.
   let stationary = AudioModel()
   stationary.settings = ListeningSettings()
   stationary.settings.spatialEnabled = true
   stationary.settings.directionMotion = false
   try stationary.startOffline(sampleRate: 48000)
   stationary.checkDirection(direction)
   for _ in 0..<490 { _ = try stationary.renderOffline() }
   let baseline = try stationary.renderOffline()
   var residual = 0.0, power = 0.0
   for channel in 0..<2 { for frame in 0..<Int(fixed.frameLength) {
    let actual = Double(fixed.floatChannelData![channel][frame])
    let expected = Double(baseline.floatChannelData![channel][frame])
    residual += (actual-expected)*(actual-expected); power += expected*expected
   } }
   precondition(residual/power < 0.001, "Motion off must return to the stationary renderer: \(residual/power)")
   stationary.finishOffline()
   model.finishOffline()
   print("PASS direction \(direction) moving ear balance \(first) -> \(second), off returns to center")
  }
  let radius = Float(tan(Double.pi / 10))
  let quarterTurns: [[AVAudio3DPoint]] = [
   [.init(x: radius,y: 0,z: -1), .init(x: 0,y: -radius,z: -1), .init(x: -radius,y: 0,z: -1), .init(x: 0,y: radius,z: -1)],
   [.init(x: -radius,y: 0,z: 1), .init(x: 0,y: -radius,z: 1), .init(x: radius,y: 0,z: 1), .init(x: 0,y: radius,z: 1)],
   [.init(x: 0,y: 1,z: radius), .init(x: radius,y: 1,z: 0), .init(x: 0,y: 1,z: -radius), .init(x: -radius,y: 1,z: 0)],
   [.init(x: 0,y: -1,z: -radius), .init(x: radius,y: -1,z: 0), .init(x: 0,y: -1,z: radius), .init(x: -radius,y: -1,z: 0)]
  ]
  for index in 0..<8 {
   let original = AudioModel.spatialPositions[index]
   for amount in [0.0, 0.5, 1.0] {
    for time in stride(from: 0.0, through: 16, by: 0.1) {
     let point = AudioModel.directionPosition(index, time: time, amount: amount)
     if (2...5).contains(index) {
      let expectedRadius = Float(amount) * radius
      precondition(abs(point.x*point.x + point.y*point.y + point.z*point.z - (1 + expectedRadius*expectedRadius)) < 0.00001)
      if index < 4 { precondition(point.z == original.z) }
      else { precondition(point.y == original.y) }
     }
     if amount == 0 || [0,1,6,7].contains(index) {
      precondition(point.x == original.x && point.y == original.y && point.z == original.z)
     }
    }
   }
   if (2...5).contains(index) {
    for quarter in 0...4 {
     let point = AudioModel.directionPosition(index, time: Double(quarter)*2, amount: 1)
     let expected = quarterTurns[index-2][quarter % 4]
     precondition(abs(point.x-expected.x) < 0.00001 && abs(point.y-expected.y) < 0.00001 && abs(point.z-expected.z) < 0.00001,
      "Incorrect circular sequence for direction \(index), quarter \(quarter)")
    }
   }
  }
  print("PASS circular paths, fixed named axes, quarter-turn order, smooth radius scaling, unchanged corners")
 }
 @MainActor static func main() throws {
  let saved = UserDefaults.standard.data(forKey: "still.settings")
  defer {
   if let saved { UserDefaults.standard.set(saved, forKey: "still.settings") }
   else { UserDefaults.standard.removeObject(forKey: "still.settings") }
  }
  try checkRoomAmbience()
  try checkMotion()
  for rate in [44100.0, 48000.0, 96000.0] {
   let samples = try (0..<SpatialSource.count).map { try render(direction: $0, rate: rate) }
   if rate == 48000 {
    let changed = try render(direction: 2, rate: rate, variedScene: true)
    precondition(zip(changed, samples[2]).allSatisfy { abs($0.0 - $0.1) < 0.000001 }, "Reference check depends on saved scene tone")
    print("PASS identical reference output despite different source textures, filters, EQ, levels and movement")
   }
   for left in [0,6] { precondition(power(samples[left], channel: 0) > power(samples[left], channel: 1)*1.1) }
   for right in [1,7] { precondition(power(samples[right], channel: 1) > power(samples[right], channel: 0)*1.1) }
   for (a,b,label) in [(2,3,"front/back"),(4,5,"up/down"),(0,6,"left front/rear"),(1,7,"right front/rear")] {
    for channel in 0..<2 {
     let earA = stride(from: channel, to: samples[a].count, by: 2).map { samples[a][$0] }
     let earB = stride(from: channel, to: samples[b].count, by: 2).map { samples[b][$0] }
     let difference = residual(earA, earB)
     precondition(difference > 0.05, "\(label) collapsed to a gain change in ear \(channel)")
     print("PASS \(Int(rate)) Hz \(label) ear \(channel): residual \(difference)")
    }
   }
  }
  let model = AudioModel()
  model.settings = ListeningSettings()
  model.settings.spatialEnabled = true
  model.settings.spatialSources = (0..<8).map { SpatialSource(texture: $0 % 6) }
  model.chooseColor(1)
  precondition(model.settings.spatialSources!.allSatisfy { $0.texture == 0 })
  model.chooseTexture(3)
  precondition(model.settings.spatialSources!.allSatisfy { $0.texture == 3 })
  print("PASS main sound/color selections propagate to every spatial source")
  model.settings.volume = 1
  model.settings.warmth = 9; model.settings.presence = 9
  model.settings.spatialSources = (0..<8).map { _ in SpatialSource(level: 1, moving: true) }
  try model.startOffline(sampleRate: 48000)
  defer { model.finishOffline() }
  var peak: Float = 0
  for texture in 0..<6 {
   model.chooseTexture(texture)
   for block in 0..<180 {
    let buffer = try model.renderOffline()
    for channel in 0..<2 { for frame in 0..<Int(buffer.frameLength) {
     let value = buffer.floatChannelData![channel][frame]
     precondition(value.isFinite && abs(value) < 1, "Final mix clips")
     peak = max(peak, abs(value))
    } }
    if block == 90 { model.settings.color = 2 }
   }
  }
  print("PASS eight full-level sources, all textures, EQ extremes and transitions: final peak \(peak)")
  model.pause(immediate: false)
  for _ in 0..<150 { _ = try model.renderOffline() }
  let silent = try model.renderOffline()
  for channel in 0..<2 { for frame in 0..<Int(silent.frameLength) {
   precondition(abs(silent.floatChannelData![channel][frame]) < 0.00001, "Pause did not fade to silence")
  } }
  print("PASS final output pause fade")
 }
}
