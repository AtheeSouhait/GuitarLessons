// Portions adapted from Basic Pitch, Copyright 2022 Spotify AB (Apache-2.0).
// Modified for Swift and the Guitar Lessons Core ML audio pipeline.
// See LICENSE and NOTICE at the repository root.

import Foundation

/// Constants from Basic Pitch (ICASSP 2022 model).
enum BasicPitchConstants {
  // Audio
  static let audioSampleRate: Double = 22050
  static let fftHop: Int = 256

  // Model dimensions
  static let annotNFrames: Int = 172  // frames per window
  static let audioNSamples: Int = 43844  // samples per window (22050 * 2 - 256)
  static let nFreqBinsNotes: Int = 88  // piano keys
  static let nFreqBinsContours: Int = 264  // 88 * 3

  // Overlap
  static let defaultOverlappingFrames: Int = 30
  static let overlapSamples: Int = 30 * 256  // 7680

  // Pitch
  static let annotationsBaseFrequency: Double = 27.5  // A0
  static let annotationsNSemitones: Int = 88
  static let midiOffset: Int = 21  // A0 MIDI number
  static let maxFreqIdx: Int = 87

  // Note creation
  static let energyTolerance: Int = 11
  static let defaultMinNoteLenFrames: Int = 11
  static let magicAlignmentOffset: Double = 0.0018

  // Thresholds
  static let defaultOnsetThreshold: Float = 0.5
  static let defaultFrameThreshold: Float = 0.3

  /// Frames per second from model output
  static let annotationsFPS: Double = audioSampleRate / Double(fftHop)  // ~86.13

  /// Seconds per frame
  static let annotationHop: Double = Double(fftHop) / audioSampleRate

  /// Hop size in samples between windows
  static let windowHopSamples: Int = audioNSamples - overlapSamples  // 36064
}
