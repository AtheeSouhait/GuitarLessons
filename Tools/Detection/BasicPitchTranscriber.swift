// Portions adapted from Basic Pitch, Copyright 2022 Spotify AB (Apache-2.0).
// Modified for Swift and the Guitar Lessons Core ML audio pipeline.
// See LICENSE and NOTICE at the repository root.

import CoreML
import Foundation

/// Errors from the transcription pipeline.
enum TranscriptionError: Error, LocalizedError {
  case emptyAudioFile
  case bufferCreationFailed
  case modelLoadFailed(String)
  case inferenceFailed(String)
  case invalidModelOutput

  var errorDescription: String? {
    switch self {
    case .emptyAudioFile: return "Audio file is empty"
    case .bufferCreationFailed: return "Failed to create audio buffer"
    case .modelLoadFailed(let msg): return "Model load failed: \(msg)"
    case .inferenceFailed(let msg): return "Inference failed: \(msg)"
    case .invalidModelOutput: return "Invalid model output shape"
    }
  }
}

/// Transcription progress callback.
struct TranscriptionProgress {
  let phase: String
  let fraction: Double  // 0.0 - 1.0
}

/// Runs the Basic Pitch CoreML model to transcribe audio to notes.
final class BasicPitchTranscriber: @unchecked Sendable {
  typealias C = BasicPitchConstants

  private let model: MLModel

  init(_ location: URL) throws {
    self.model = try MLModel(contentsOf: location)
  }

  /// Transcribe from an in-memory sample buffer (already 22050 Hz mono).
  /// Used for real-time streaming transcription.
  func transcribeSamples(
    _ samples: [Float],
    onsetThreshold: Float = C.defaultOnsetThreshold,
    frameThreshold: Float = C.defaultFrameThreshold
  ) throws -> [RawNoteEvent] {
    let prepared = AudioPreprocessor.prepareFromSamples(samples)
    let outputs = try runInference(prepared: prepared, progress: nil)
    let (frames, onsets, _) = unwrapOutputs(
      outputs: outputs,
      originalLength: prepared.originalLength
    )
    return NoteCreator.createNotes(
      frames: frames,
      onsets: onsets,
      onsetThreshold: onsetThreshold,
      frameThreshold: frameThreshold
    )
  }

  // MARK: - Inference

  /// Run model on all windows and collect outputs.
  private func runInference(
    prepared: AudioPreprocessor.PreparedAudio,
    progress: ((TranscriptionProgress) -> Void)?
  ) throws -> [WindowOutput] {
    var outputs: [WindowOutput] = []
    for (i, window) in prepared.windows.enumerated() {
      let fraction = 0.1 + 0.7 * Double(i) / Double(prepared.windowCount)
      progress?(TranscriptionProgress(phase: "Running model", fraction: fraction))
      outputs.append(try runSingleWindow(window))
    }
    return outputs
  }

  /// Model output for a single window.
  private struct WindowOutput {
    let notes: [[Float]]  // (172, 88)
    let onsets: [[Float]]  // (172, 88)
    let contours: [[Float]]  // (172, 264)
  }

  /// Run inference on a single audio window.
  private func runSingleWindow(_ window: [Float]) throws -> WindowOutput {
    // Create MLMultiArray input: shape (1, audioNSamples, 1)
    let inputArray = try MLMultiArray(
      shape: [1, NSNumber(value: C.audioNSamples), 1], dataType: .float32)

    let ptr = inputArray.dataPointer.bindMemory(to: Float.self, capacity: C.audioNSamples)
    for i in 0..<min(window.count, C.audioNSamples) {
      ptr[i] = window[i]
    }

    let inputFeatures = try MLDictionaryFeatureProvider(dictionary: ["input_2": inputArray])

    let prediction: MLFeatureProvider
    do {
      prediction = try model.prediction(from: inputFeatures)
    } catch {
      throw TranscriptionError.inferenceFailed(error.localizedDescription)
    }

    // The model outputs are named "Identity" (contour), "Identity_1" (note), "Identity_2" (onset)
    guard let contourOutput = prediction.featureValue(for: "Identity")?.multiArrayValue,
      let noteOutput = prediction.featureValue(for: "Identity_1")?.multiArrayValue,
      let onsetOutput = prediction.featureValue(for: "Identity_2")?.multiArrayValue
    else {
      throw TranscriptionError.invalidModelOutput
    }

    let contours = extractMatrix(
      from: contourOutput, rows: C.annotNFrames, cols: C.nFreqBinsContours)
    let notes = extractMatrix(from: noteOutput, rows: C.annotNFrames, cols: C.nFreqBinsNotes)
    let onsets = extractMatrix(from: onsetOutput, rows: C.annotNFrames, cols: C.nFreqBinsNotes)

    return WindowOutput(notes: notes, onsets: onsets, contours: contours)
  }

  /// Extract a 2D matrix from MLMultiArray (batch dim stripped).
  /// Uses MLMultiArray subscript to handle arbitrary strides correctly.
  private func extractMatrix(from array: MLMultiArray, rows: Int, cols: Int) -> [[Float]] {
    var result = [[Float]](repeating: [Float](repeating: 0, count: cols), count: rows)
    for r in 0..<rows {
      for c in 0..<cols {
        // Shape is [1, rows, cols], so index with [0, r, c]
        result[r][c] = array[[0, r as NSNumber, c as NSNumber]].floatValue
      }
    }
    return result
  }

  // MARK: - Output Unwrapping

  /// Return the model-frame markers retained by the window stitcher.
  ///
  /// AudioPreprocessor prefixes `nOlap` frames of silence so the first model
  /// window has the same context as later windows. Those frames are not on
  /// the source clock and must be trimmed from the first window as well as
  /// from every subsequent window. Keeping this as a small deterministic
  /// helper gives the stitch policy a model-free regression seam.
  static func stitchedFrameMarkers(
    windowCount: Int,
    originalLength: Int
  ) -> [(window: Int, frame: Int)] {
    guard windowCount > 0 else { return [] }

    let nOlap = C.defaultOverlappingFrames / 2
    var markers: [(window: Int, frame: Int)] = []
    markers.reserveCapacity(windowCount * (C.annotNFrames - nOlap))

    for windowIndex in 0..<windowCount {
      let trimStart = nOlap
      let trimEnd =
        (windowIndex == windowCount - 1)
        ? C.annotNFrames
        : C.annotNFrames - nOlap

      for frame in trimStart..<trimEnd {
        markers.append((window: windowIndex, frame: frame))
      }
    }

    let expectedFrames = Int(ceil(Double(originalLength) / Double(C.fftHop)))
    if markers.count > expectedFrames {
      markers = Array(markers.prefix(expectedFrames))
    }
    return markers
  }

  /// Stitch overlapping window outputs into continuous matrices.
  private func unwrapOutputs(
    outputs: [WindowOutput],
    originalLength: Int
  ) -> (frames: [[Float]], onsets: [[Float]], contours: [[Float]]) {
    var allFrames: [[Float]] = []
    var allOnsets: [[Float]] = []
    var allContours: [[Float]] = []

    for marker in Self.stitchedFrameMarkers(
      windowCount: outputs.count,
      originalLength: originalLength
    ) {
      let output = outputs[marker.window]
      allFrames.append(output.notes[marker.frame])
      allOnsets.append(output.onsets[marker.frame])
      allContours.append(output.contours[marker.frame])
    }

    return (allFrames, allOnsets, allContours)
  }
}
