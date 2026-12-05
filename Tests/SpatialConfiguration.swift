import AVFoundation

@main struct SpatialConfiguration {
 static func require(_ condition: Bool, _ message: String) throws {
  if !condition { throw NSError(domain: "Still.Configuration", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
 }
 @MainActor static func impulse(distance: Float) throws -> [[Float]] {
  let engine = AVAudioEngine()
  let stereo = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
  let mono = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
  try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 1024)
  let environment = AVAudioEnvironmentNode()
  AudioModel.configureSpatialEnvironment(environment, offline: true)
  var cursor = 0
  let emitter = AVAudioSourceNode(format: mono) { _, _, frames, buffers in
   let output = UnsafeMutableAudioBufferListPointer(buffers)[0].mData!.assumingMemoryBound(to: Float.self)
   for i in 0..<Int(frames) { output[i] = cursor == 24000 ? 0.02 : 0; cursor += 1 }
   return noErr
  }
  engine.attach(environment); engine.attach(emitter)
  engine.connect(environment, to: engine.mainMixerNode, format: stereo)
  engine.connect(emitter, to: environment, format: mono)
  AudioModel.configureSpatialEmitter(emitter)
  emitter.position = .init(x: -0.5 * distance, y: 0, z: -0.8660254 * distance)
  try require(emitter.pointSourceInHeadMode == .mono, "Preserve Apple's default in-head behavior")
  try engine.start()
  defer { engine.stop() }
  var output = [[Float](), [Float]()]
  for _ in 0..<48 {
   let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 1024)!
   try require(try engine.renderOffline(1024, to: buffer) == .success, "Offline impulse failed")
   for channel in 0..<2 { output[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: 1024) }
  }
  try require(output.flatMap { $0 }.allSatisfy { $0.isFinite && abs($0) < 0.5 }, "Invalid near-field signal")
  return output
 }
 static func power(_ samples: [[Float]]) -> Double { samples.flatMap { $0 }.reduce(0) { $0 + Double($1) * Double($1) } }
 @MainActor static func checkDistance() throws {
  let far = try impulse(distance: 1), farther = try impulse(distance: 2)
  let near = try impulse(distance: 0.25), center = try impulse(distance: 0)
  let drop = 10 * log10(power(far) / power(farther))
  try require(abs(drop - 6.02) < 0.5, "Distance doubling must attenuate approximately 6 dB: \(drop)")
  let dot = zip(far.flatMap { $0 }, near.flatMap { $0 }).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
  let correlation = dot / sqrt(power(far) * power(near))
  try require(abs(correlation) < 0.999, "Near-field response must not be just a scalar gain")
  try require(power(center) > 0, "In-head source is silent")
  try require(zip(center[0], center[1]).allSatisfy { abs($0 - $1) < 0.000001 }, "Default in-head source must become mono")
  print("PASS shared Auto configuration: 1→2 m drop \(drop) dB; 0.25/1 m correlation \(correlation); in-head mono")
 }
 @MainActor static func checkRoutePause() throws {
  let model = AudioModel()
  model.settings = ListeningSettings()
  model.settings.timer = 1
  try model.startOffline(sampleRate: 48000)
  for _ in 0..<2672 { _ = try model.renderOffline() } // About 57 seconds of a 60-second timer.
  let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(model.settings)) as! NSDictionary
  model.outputRouteChanged()
  try require(!model.playing && !model.spatialRenderingActive, "Route change must not resume on another output")
  try require(saved == JSONSerialization.jsonObject(with: JSONEncoder().encode(model.settings)) as! NSDictionary,
              "Route change must preserve saved settings")
  // Explicit restart, still offline: the remaining timer must not restart at 60 seconds.
  try model.startOffline(sampleRate: 44100)
  defer { model.finishOffline() }
  for _ in 0..<216 { _ = try model.renderOffline() }
  let end = try model.renderOffline()
  for channel in 0..<2 { for frame in 0..<Int(end.frameLength) {
   try require(end.floatChannelData![channel][frame] == 0, "Route rebuild restarted the sleep timer")
  } }
  model.outputRouteChanged()
  try require(!model.playing, "Repeated route notifications must stay paused")
  print("PASS route pause, settings preservation, 48→44.1 kHz rebuild and remaining timer")
 }
 @MainActor static func main() throws {
  let saved = UserDefaults.standard.data(forKey: "still.settings")
  defer {
   if let saved { UserDefaults.standard.set(saved, forKey: "still.settings") }
   else { UserDefaults.standard.removeObject(forKey: "still.settings") }
  }
  let liveEnvironment = AVAudioEnvironmentNode()
  AudioModel.configureSpatialEnvironment(liveEnvironment)
  try require(liveEnvironment.outputType == .auto, "Live output must follow the route")
  let model = AudioModel()
  model.settings = ListeningSettings()
  model.settings.spatialEnabled = true
  model.settings.directionMotion = false
  let mono = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
  let emitter = AVAudioSourceNode(format: mono) { _, _, frames, buffers in
   for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
    buffer.mData?.assumingMemoryBound(to: Float.self).initialize(repeating: 0, count: Int(frames))
   }
   return noErr
  }
  try model.startOffline(sampleRate: 48000, reference: emitter)
  defer { model.finishOffline() }
  try require(emitter.sourceMode == .pointSource, "Mono objects must remain point sources")
  try require(emitter.renderingAlgorithm == .auto, "Production emitter must use Auto, not forced HRTFHQ")
  try require(model.headphoneRenderingConfigured, "Offline playback must explicitly identify intended headphones")
  try require(model.spatialOutputGain == 0.5 && model.productBoostDB == nil, "Diagnostic output must retain its existing attenuation without the product boost")
  try require(model.automaticRenderingConfigured && model.spatialSuccessReported, "Entire graph must use Auto")
  try require(!model.spatialPlaybackLabel.contains("headphone"), "Live status must not assert an inferred headphone route")
  let offlineEnvironment = AVAudioEnvironmentNode()
  AudioModel.configureSpatialEnvironment(offlineEnvironment, offline: true)
  if #available(macOS 15.0, *) {
   try require(!offlineEnvironment.isListenerHeadTrackingEnabled, "Offline tests must never request tracking")
   try require(liveEnvironment.isListenerHeadTrackingEnabled == AudioModel.headTrackingRequested, "Live tracking request must follow build authorization")
  }
  try checkDistance()
  try checkRoutePause()
  print("PASS live Auto output, production Auto point source, explicit offline headphones")
 }
}
