import Foundation

// The helper receives 22,050 Hz mono Float32 samples from the local decoder.
do {
  let data = FileHandle.standardInput.readDataToEndOfFile()
  let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
  guard samples.count > 4096 else { throw TranscriptionError.emptyAudioFile }
  let model = try BasicPitchTranscriber(URL(fileURLWithPath: CommandLine.arguments[1]))
  let notes = try model.transcribeSamples(samples)
  let values = notes.map { [$0.startTime, $0.endTime, Double($0.midiPitch), Double($0.amplitude)] }
  FileHandle.standardOutput.write(try JSONEncoder().encode(values))
} catch {
  FileHandle.standardError.write(Data(error.localizedDescription.utf8))
  exit(1)
}
