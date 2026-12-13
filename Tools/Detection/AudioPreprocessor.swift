// Portions adapted from Basic Pitch, Copyright 2022 Spotify AB (Apache-2.0).
// Modified for Swift and the Guitar Lessons Core ML audio pipeline.
// See LICENSE and NOTICE at the repository root.

/// Preprocesses audio for Basic Pitch inference.
enum AudioPreprocessor {

  /// Result of preprocessing: audio windows ready for model input.
  struct PreparedAudio {
    /// Audio windows, each of length audioNSamples
    let windows: [[Float]]
    /// Original audio length in samples (at 22050 Hz)
    let originalLength: Int
    /// Number of windows
    var windowCount: Int { windows.count }
  }

  /// Prepare an in-memory sample array already at 22050 Hz mono.
  /// Used for streaming transcription from a live audio tap.
  static func prepareFromSamples(_ samples: [Float]) -> PreparedAudio {
    return windowize(samples: samples)
  }

  // MARK: - Windowing

  /// Split audio into overlapping windows for model inference.
  private static func windowize(samples: [Float]) -> PreparedAudio {
    let windowLen = BasicPitchConstants.audioNSamples
    let overlapLen = BasicPitchConstants.overlapSamples
    let hopSize = BasicPitchConstants.windowHopSamples
    let padSize = overlapLen / 2

    // Pad audio at the beginning
    var padded = [Float](repeating: 0, count: padSize)
    padded.append(contentsOf: samples)

    // Generate windows
    var windows: [[Float]] = []
    var offset = 0

    while offset < padded.count {
      let end = min(offset + windowLen, padded.count)
      var window = Array(padded[offset..<end])

      // Pad with zeros if last window is short
      if window.count < windowLen {
        window.append(contentsOf: [Float](repeating: 0, count: windowLen - window.count))
      }

      windows.append(window)
      offset += hopSize
    }

    return PreparedAudio(
      windows: windows,
      originalLength: samples.count
    )
  }

}
