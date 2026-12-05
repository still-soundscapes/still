import AVFoundation
import Foundation
import NoiseDSP

// Offline only. Inject samples at the existing reference emitter, not into a second graph.
@main struct SpatialPerception {
 static let rate = 48000.0
 static let directions = ["front_left", "front_right", "front", "back", "up", "down", "rear_left", "rear_right"]
 static let frequencies = [250.0, 500, 1000, 2000, 4000, 8000, 12000]

 static func require(_ condition: Bool, _ message: String) throws {
  if !condition { throw NSError(domain: "Still.Perception", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
 }
 static func energy(_ a: [Float]) -> Double { a.reduce(0) { $0 + Double($1) * Double($1) } }
 static func rms(_ a: [Float]) -> Double { sqrt(energy(a) / Double(a.count)) }
 static func noise(_ count: Int, sampleRate: Double = rate) throws -> [Float] {
  guard let dsp = noise_create(sampleRate, 2026) else { throw NSError(domain: "Still.Perception", code: 2) }
  defer { noise_destroy(dsp) }
  var p = NoiseParameters()
  // Same source parameters as AudioModel's direction check at volume 0.7.
  p.volume = 0.35; p.color = 0; p.highpass = 80; p.lowpass = 18000
  p.playing = 1; p.timerRevision = 1; p.timerStartRemaining = -1
  try require(noise_submit(dsp, p) != 0, "Noise parameters were not accepted")
  var samples = [Float](repeating: 0, count: count)
  samples.withUnsafeMutableBufferPointer { noise_render(dsp, $0.baseAddress!, nil, UInt32(count)) }
  return samples
 }
 static func speech(_ path: String) throws -> [Float] {
  let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
  try require(file.processingFormat.channelCount == 1 && file.processingFormat.sampleRate == rate,
              "Speech must be dry mono, 48000 Hz (do not supply already-binaural speech)")
  try require(file.length >= 48000 && file.length <= 384000, "Speech must be 1–8 seconds")
  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
  try file.read(into: buffer)
  guard let data = buffer.floatChannelData else { throw NSError(domain: "Still.Perception", code: 3) }
  let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
  try require(samples.allSatisfy { $0.isFinite && abs($0) < 1 }, "Speech contains invalid or clipped samples")
  try require(rms(samples) > 0.000001, "Speech is silent")
  return samples
 }
 static func stimulus(_ samples: [Float]) throws -> [Float] {
  var result = samples
  let edge = 480 // 10 ms raised-cosine fades before spatialization.
  for i in 0..<edge {
   let gain = Float(0.5 - 0.5 * cos(Double.pi * Double(i) / Double(edge)))
   result[i] *= gain; result[result.count - 1 - i] *= gain
  }
  let gain = 0.02 / rms(result)
  result = result.map { $0 * Float(gain) }
  try require(result.allSatisfy { $0.isFinite && abs($0) < 0.5 }, "Stimulus crest factor too high; use another speech clip")
  // Identical padding for all stimuli and directions; no output normalization.
  return [Float](repeating: 0, count: 24000) + result + [Float](repeating: 0, count: 24000)
 }
 @MainActor static func render(_ samples: [Float], direction: Int?, sampleRate: Double = rate) throws -> [[Float]] {
  let model = AudioModel()
  model.settings = ListeningSettings()
  model.settings.spatialEnabled = true; model.settings.directionMotion = false
  model.settings.roomAmbience = false; model.settings.volume = 0
  let mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
  var cursor = 0
  let node = AVAudioSourceNode(format: mono) { _, _, frames, buffers in
   let list = UnsafeMutableAudioBufferListPointer(buffers)
   guard list.count == 1, let data = list[0].mData else { return kAudio_ParamError }
   let out = data.assumingMemoryBound(to: Float.self)
   for i in 0..<Int(frames) {
    out[i] = cursor < samples.count ? samples[cursor] : 0
    cursor += 1
   }
   return noErr
  }
  try model.startOffline(sampleRate: sampleRate, reference: node)
  defer { model.finishOffline() }
  model.checkDirection(direction ?? 2)
  if direction == nil { node.sourceMode = .bypass }
  var output = [[Float](), [Float]()]
  while output[0].count < samples.count {
   let buffer = try model.renderOffline()
   let n = min(Int(buffer.frameLength), samples.count - output[0].count)
   for ch in 0..<2 { output[ch] += UnsafeBufferPointer(start: buffer.floatChannelData![ch], count: n) }
   let actual = model.spatialDisplay.referencePosition!
   let expected = AudioModel.spatialPositions[direction ?? 2]
   try require(actual.x == expected.x && actual.y == expected.y && actual.z == expected.z, "Reference position moved")
  }
  try require(output.flatMap { $0 }.allSatisfy { $0.isFinite && abs($0) < 0.5 }, "Output invalid or exceeds diagnostic peak limit")
  try require(energy(output[0]) + energy(output[1]) > 1e-12, "Renderer produced silence")
  if direction == nil { try require(output[0] == output[1], "Mono control is not identical at both ears") }
  return output
 }
 static func writeWAV(_ samples: [[Float]], to url: URL) throws {
  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples[0].count))!
  buffer.frameLength = buffer.frameCapacity
  for ch in 0..<2 { samples[ch].withUnsafeBufferPointer { buffer.floatChannelData![ch].update(from: $0.baseAddress!, count: $0.count) } }
  let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
   AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
  let file = try AVAudioFile(forWriting: url, settings: settings)
  try file.write(from: buffer)
 }
 static func metrics(_ output: [[Float]], sampleRate: Double) -> [String: Any] {
  let left = output[0], right = output[1]
  let maxLag = Int(sampleRate * 0.001)
  var bestLag = 0, best = -Double.infinity
  let denominator = sqrt(energy(left) * energy(right))
  for lag in -maxLag...maxLag {
   var sum = 0.0
   for i in max(0, -lag)..<min(right.count, left.count - lag) { sum += Double(left[i + lag]) * Double(right[i]) }
   let correlation = sum / max(denominator, 1e-30)
   if correlation > best { best = correlation; bestLag = lag }
  }
  let spectra = output.map { ear in frequencies.map { f in
   var real = 0.0, imaginary = 0.0
   for (i, sample) in ear.enumerated() {
    let angle = 2 * Double.pi * f * Double(i) / sampleRate
    real += Double(sample) * cos(angle); imaginary -= Double(sample) * sin(angle)
   }
   // Impulse amplitude was 0.02. Includes the production 0.5 output headroom.
   return 20 * log10(max(hypot(real, imaginary) / 0.02, 1e-15))
  } }
  return ["ild_left_minus_right_db": 10 * log10(energy(left) / energy(right)),
          "lag_left_after_right_us": Double(bestLag) / sampleRate * 1e6,
          "peak_cross_correlation": best, "response_db": spectra]
 }
 @MainActor static func verify() throws -> [String: Any] {
  // Same waveform through normal DSP reference and injected reference must agree.
  let count = 49152
  let raw = try noise(count)
  let injected = try render(raw, direction: 2)
  let production = AudioModel()
  production.settings = ListeningSettings()
  production.settings.spatialEnabled = true; production.settings.directionMotion = false
  production.settings.volume = 0.7
  try production.startOffline(sampleRate: rate)
  production.checkDirection(2)
  var normal = [[Float](), [Float]()]
  for _ in 0..<48 {
   let b = try production.renderOffline()
   for ch in 0..<2 { normal[ch] += UnsafeBufferPointer(start: b.floatChannelData![ch], count: Int(b.frameLength)) }
  }
  production.finishOffline()
  let error = zip(normal.flatMap { $0 }, injected.flatMap { $0 }).reduce(0.0) { $0 + pow(Double($1.0 - $1.1), 2) }
  let residual = sqrt(error / (energy(normal[0]) + energy(normal[1])))
  try require(residual < 0.00001, "Injected reference differs from production DSP path: \(residual)")
  var all: [String: Any] = ["production_injection_residual": residual, "frequencies_hz": frequencies]
  for sr in [44100.0, 48000, 96000] {
   var impulse = [Float](repeating: 0, count: Int(sr))
   let start = Int(sr / 2)
   impulse[start] = 0.02
   var measurements = [[String: Any]]()
   for direction in 0..<8 {
    let out = try render(impulse, direction: direction, sampleRate: sr)
    let end = start + Int(sr * 0.04)
    let window = out.map { Array($0[(start - 64)..<end]) }
    try require(out.allSatisfy { energy(Array($0[end...])) < 1e-12 }, "Impulse response exceeds measurement window")
    let m = metrics(window, sampleRate: sr)
    let ild = m["ild_left_minus_right_db"] as! Double
    let lag = m["lag_left_after_right_us"] as! Double
    if [0, 6].contains(direction) { try require(ild > 1 && lag < 0, "Left source ear level/timing reversed") }
    if [1, 7].contains(direction) { try require(ild < -1 && lag > 0, "Right source ear level/timing reversed") }
    measurements.append(m)
   }
   for (a, b) in [(2, 3), (4, 5)] {
    let aa = measurements[a]["response_db"] as! [[Double]]
    let bb = measurements[b]["response_db"] as! [[Double]]
    for ear in 0..<2 {
     let delta = zip(aa[ear], bb[ear]).map { $0 - $1 }
     let mean = delta.reduce(0, +) / Double(delta.count)
     let shape = sqrt(delta.reduce(0) { $0 + pow($1 - mean, 2) } / Double(delta.count))
     try require(shape > 0.25, "Fixed directions differ only in level, not spectral shape")
    }
   }
   _ = try render(impulse, direction: nil, sampleRate: sr)
   all[String(Int(sr))] = Dictionary(uniqueKeysWithValues: zip(directions, measurements))
  }
  return all
 }
 @MainActor static func main() { exit(run()) }
 @MainActor static func run() -> Int32 {
  let saved = UserDefaults.standard.data(forKey: "still.settings")
  defer {
   if let saved { UserDefaults.standard.set(saved, forKey: "still.settings") }
   else { UserDefaults.standard.removeObject(forKey: "still.settings") }
  }
  do {
   let args = Array(CommandLine.arguments.dropFirst())
   try require(args.count == 2, "Usage: SpatialPerception SPEECH.wav NEW_OUTPUT_DIRECTORY")
   let spoken = try speech(args[0])
   let folder = URL(fileURLWithPath: args[1], isDirectory: true)
   try require(!FileManager.default.fileExists(atPath: folder.path), "Output directory already exists; refusing to overwrite")
   let checks = try verify()
   let count = max(192000, spoken.count)
   let white = Array(try noise(count + 96000).dropFirst(96000))
   let burst = white.enumerated().map { i, sample -> Float in
    let phase = i % 28800 // 300 ms on, 300 ms off.
    guard phase < 14400 else { return 0 }
    let edge = min(phase, 14399 - phase)
    return sample * Float(edge >= 480 ? 1 : 0.5 - 0.5 * cos(Double.pi * Double(edge) / 480))
   }
   let stimuli = try ["continuous": stimulus(white), "bursts": stimulus(burst),
                      "speech": stimulus(spoken + [Float](repeating: 0, count: count - spoken.count))]
   try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
   // Export exact pre-spatializer speech for independent-renderer comparison.
   let speechInput = stimuli["speech"]!.withUnsafeBytes { Data($0) }
   try speechInput.write(to: folder.appendingPathComponent("speech-input.f32"), options: .atomic)
   var manifest: [String: Any] = ["sample_rate": rate, "input_rms_before_padding": 0.02,
    "renderer": "AVAudioEnvironmentNode Auto", "output_type": "headphones",
    "motion": false, "reverb": false, "head_tracking": false, "metrics": checks]
   var peaks = [String: Float]()
   for name in ["continuous", "bursts", "speech"] {
    for index in [0, 1, 2, 3, 4, 5, -1] {
     let out = try render(stimuli[name]!, direction: index < 0 ? nil : index)
     let filename = "\(name)_\(index < 0 ? "mono" : directions[index]).wav"
     try writeWAV(out, to: folder.appendingPathComponent(filename))
     peaks[filename] = out.flatMap { $0 }.map { abs($0) }.max()!
    }
   }
   manifest["output_peaks"] = peaks
   let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
   try data.write(to: folder.appendingPathComponent("measurements.json"), options: .atomic)
   print("PASS production/injection equivalence, fixed geometry, ear level/timing, spectral shape, mono controls and peak bounds")
   print("Rendered 21 PCM16 stereo files. This establishes signals, not perceived 3D.")
   return 0
  } catch {
   fputs("Spatial diagnostic failed: \(error.localizedDescription)\n", stderr)
   return 1
  }
 }
}
