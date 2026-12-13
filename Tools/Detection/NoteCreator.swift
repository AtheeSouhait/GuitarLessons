// Portions adapted from Basic Pitch, Copyright 2022 Spotify AB (Apache-2.0).
// Modified for Swift and the Guitar Lessons Core ML audio pipeline.
// See LICENSE and NOTICE at the repository root.

import Accelerate
import Foundation

/// Raw note event from Basic Pitch (before quantization/fret assignment).
struct RawNoteEvent {
  let startTime: Double  // seconds
  let endTime: Double  // seconds
  let midiPitch: Int  // 0-127
  let amplitude: Float  // 0.0-1.0
}

/// Converts Basic Pitch model output to discrete note events.
/// Port of basic_pitch/note_creation.py
enum NoteCreator {
  typealias C = BasicPitchConstants

  /// Convert model output matrices to note events.
  static func createNotes(
    frames: [[Float]],  // shape: (nFrames, 88)
    onsets: [[Float]],  // shape: (nFrames, 88)
    onsetThreshold: Float = C.defaultOnsetThreshold,
    frameThreshold: Float = C.defaultFrameThreshold,
    minNoteLenFrames: Int = C.defaultMinNoteLenFrames,
    inferOnsets: Bool = true,
    melodiaTrick: Bool = true
  ) -> [RawNoteEvent] {
    let nFrames = frames.count
    guard nFrames > 0 else { return [] }

    let nFreqs = C.nFreqBinsNotes

    // Compute time array for frame-to-seconds conversion
    let times = modelFramesToTime(nFrames: nFrames)

    // Flatten to 1D for easier manipulation (row-major: [frame][freq])
    let framesFlat = frames.flatMap { $0 }
    var onsetsFlat = onsets.flatMap { $0 }

    // Optionally infer onsets from frame energy changes
    if inferOnsets {
      inferOnsetsFromFrames(
        onsets: &onsetsFlat, frames: framesFlat, nFrames: nFrames, nFreqs: nFreqs)
    }

    // Find onset peaks
    let onsetPeaks = findOnsetPeaks(
      onsets: onsetsFlat,
      nFrames: nFrames,
      nFreqs: nFreqs,
      threshold: onsetThreshold
    )

    // Track remaining energy
    var remainingEnergy = framesFlat

    // Phase 1: Process predicted onsets (reverse time order)
    var noteEvents: [RawNoteEvent] = []

    for peak in onsetPeaks {
      let onsetFrame = peak.frame
      let freqIdx = peak.freq

      guard onsetFrame < nFrames - 1 else { continue }

      // Forward scan to find note end
      let endFrame = scanForward(
        from: onsetFrame + 1,
        freqIdx: freqIdx,
        energy: remainingEnergy,
        nFrames: nFrames,
        nFreqs: nFreqs,
        threshold: frameThreshold,
        energyTolerance: C.energyTolerance
      )

      guard endFrame - onsetFrame > minNoteLenFrames else { continue }

      // Compute amplitude
      let amp = meanAmplitude(
        frames: framesFlat, startFrame: onsetFrame, endFrame: endFrame, freqIdx: freqIdx,
        nFreqs: nFreqs)

      // Record note
      let midi = freqIdx + C.midiOffset
      if onsetFrame < times.count && endFrame < times.count {
        noteEvents.append(
          RawNoteEvent(
            startTime: times[onsetFrame],
            endTime: times[endFrame],
            midiPitch: midi,
            amplitude: amp
          ))
      }

      // Zero out used energy (and neighbors)
      zeroEnergy(
        &remainingEnergy, startFrame: onsetFrame, endFrame: endFrame, freqIdx: freqIdx,
        nFreqs: nFreqs)
    }

    // Phase 2: Melodia trick — find remaining notes from polyphonic content
    if melodiaTrick {
      let melodiaNotes = melodiaTrickPass(
        frames: framesFlat,
        remainingEnergy: &remainingEnergy,
        nFrames: nFrames,
        nFreqs: nFreqs,
        frameThreshold: frameThreshold,
        minNoteLenFrames: minNoteLenFrames,
        times: times
      )
      noteEvents.append(contentsOf: melodiaNotes)
    }

    // Sort by start time
    return noteEvents.sorted { $0.startTime < $1.startTime }
  }

  // MARK: - Time Conversion

  /// Convert frame indices to seconds, matching Basic Pitch's time alignment.
  static func modelFramesToTime(nFrames: Int) -> [Double] {
    let fftHop = Double(C.fftHop)
    let sampleRate = C.audioSampleRate
    let annotNFrames = Double(C.annotNFrames)
    let audioNSamples = Double(C.audioNSamples)

    let windowOffset =
      (fftHop / sampleRate) * (annotNFrames - (audioNSamples / fftHop)) + C.magicAlignmentOffset

    var times = [Double](repeating: 0, count: nFrames)
    for i in 0..<nFrames {
      let originalTime = Double(i) * fftHop / sampleRate
      let windowNumber = Double(i / C.annotNFrames)
      times[i] = originalTime - (windowOffset * windowNumber)
    }
    return times
  }

  // MARK: - Inferred Onsets

  /// Detect sudden energy changes as additional onsets.
  private static func inferOnsetsFromFrames(
    onsets: inout [Float],
    frames: [Float],
    nFrames: Int,
    nFreqs: Int,
    nDiff: Int = 2
  ) {
    // Compute frame differences
    var minDiff = [Float](repeating: Float.greatestFiniteMagnitude, count: nFrames * nFreqs)

    for d in 1...nDiff {
      for f in d..<nFrames {
        for freq in 0..<nFreqs {
          let curr = frames[f * nFreqs + freq]
          let prev = frames[(f - d) * nFreqs + freq]
          let diff = curr - prev
          let idx = f * nFreqs + freq
          minDiff[idx] = min(minDiff[idx], diff)
        }
      }
    }

    // Zero out negatives and first nDiff frames
    for i in 0..<(nDiff * nFreqs) {
      minDiff[i] = 0
    }
    for i in 0..<minDiff.count {
      if minDiff[i] < 0 { minDiff[i] = 0 }
    }

    // Rescale
    var maxOnset: Float = 0
    vDSP_maxv(onsets, 1, &maxOnset, vDSP_Length(onsets.count))
    var maxDiff: Float = 0
    vDSP_maxv(minDiff, 1, &maxDiff, vDSP_Length(minDiff.count))

    if maxDiff > 0 && maxOnset > 0 {
      var scale = maxOnset / maxDiff
      vDSP_vsmul(minDiff, 1, &scale, &minDiff, 1, vDSP_Length(minDiff.count))
    }

    // Element-wise max
    for i in 0..<onsets.count {
      onsets[i] = max(onsets[i], minDiff[i])
    }
  }

  // MARK: - Peak Detection

  private struct OnsetPeak {
    let frame: Int
    let freq: Int
    let value: Float
  }

  /// Find local maxima in onset matrix above threshold, sorted by descending time.
  private static func findOnsetPeaks(
    onsets: [Float],
    nFrames: Int,
    nFreqs: Int,
    threshold: Float
  ) -> [OnsetPeak] {
    var peaks: [OnsetPeak] = []

    for freq in 0..<nFreqs {
      for frame in 1..<(nFrames - 1) {
        let idx = frame * nFreqs + freq
        let prev = onsets[(frame - 1) * nFreqs + freq]
        let curr = onsets[idx]
        let next = onsets[(frame + 1) * nFreqs + freq]

        // Local maximum (strictly greater than neighbors)
        if curr > prev && curr > next && curr >= threshold {
          peaks.append(OnsetPeak(frame: frame, freq: freq, value: curr))
        }
      }
    }

    // Sort by descending frame index (process newest first)
    return peaks.sorted { $0.frame > $1.frame }
  }

  // MARK: - Note Tracking

  /// Scan forward from a frame to find where a note ends.
  private static func scanForward(
    from startFrame: Int,
    freqIdx: Int,
    energy: [Float],
    nFrames: Int,
    nFreqs: Int,
    threshold: Float,
    energyTolerance: Int
  ) -> Int {
    var i = startFrame
    var belowCount = 0

    while i < nFrames - 1 && belowCount < energyTolerance {
      if energy[i * nFreqs + freqIdx] < threshold {
        belowCount += 1
      } else {
        belowCount = 0
      }
      i += 1
    }

    return i - belowCount - 1
  }

  /// Compute mean amplitude for a note span.
  private static func meanAmplitude(
    frames: [Float],
    startFrame: Int,
    endFrame: Int,
    freqIdx: Int,
    nFreqs: Int
  ) -> Float {
    let count = endFrame - startFrame
    guard count > 0 else { return 0 }

    var sum: Float = 0
    for f in startFrame..<endFrame {
      sum += frames[f * nFreqs + freqIdx]
    }
    return sum / Float(count)
  }

  /// Zero out energy for a note span and its frequency neighbors.
  private static func zeroEnergy(
    _ energy: inout [Float],
    startFrame: Int,
    endFrame: Int,
    freqIdx: Int,
    nFreqs: Int
  ) {
    for f in startFrame..<endFrame {
      energy[f * nFreqs + freqIdx] = 0
      if freqIdx < C.maxFreqIdx {
        energy[f * nFreqs + freqIdx + 1] = 0
      }
      if freqIdx > 0 {
        energy[f * nFreqs + freqIdx - 1] = 0
      }
    }
  }

  // MARK: - Melodia Trick

  /// Find remaining notes from polyphonic content by peak energy scanning.
  private static func melodiaTrickPass(
    frames: [Float],
    remainingEnergy: inout [Float],
    nFrames: Int,
    nFreqs: Int,
    frameThreshold: Float,
    minNoteLenFrames: Int,
    times: [Double]
  ) -> [RawNoteEvent] {
    var notes: [RawNoteEvent] = []

    while true {
      // Find peak energy
      var maxVal: Float = 0
      var maxIdx: vDSP_Length = 0
      vDSP_maxvi(remainingEnergy, 1, &maxVal, &maxIdx, vDSP_Length(remainingEnergy.count))

      guard maxVal >= frameThreshold else { break }

      let peakFrame = Int(maxIdx) / nFreqs
      let peakFreq = Int(maxIdx) % nFreqs

      remainingEnergy[Int(maxIdx)] = 0

      // Forward scan
      var i = peakFrame + 1
      var k = 0
      while i < nFrames - 1 && k < C.energyTolerance {
        if remainingEnergy[i * nFreqs + peakFreq] < frameThreshold {
          k += 1
        } else {
          k = 0
        }
        // Zero this and neighbors
        remainingEnergy[i * nFreqs + peakFreq] = 0
        if peakFreq < C.maxFreqIdx {
          remainingEnergy[i * nFreqs + peakFreq + 1] = 0
        }
        if peakFreq > 0 {
          remainingEnergy[i * nFreqs + peakFreq - 1] = 0
        }
        i += 1
      }
      let endFrame = i - 1 - k

      // Backward scan
      i = peakFrame - 1
      k = 0
      while i > 0 && k < C.energyTolerance {
        if remainingEnergy[i * nFreqs + peakFreq] < frameThreshold {
          k += 1
        } else {
          k = 0
        }
        remainingEnergy[i * nFreqs + peakFreq] = 0
        if peakFreq < C.maxFreqIdx {
          remainingEnergy[i * nFreqs + peakFreq + 1] = 0
        }
        if peakFreq > 0 {
          remainingEnergy[i * nFreqs + peakFreq - 1] = 0
        }
        i -= 1
      }
      let startFrame = i + 1 + k

      guard endFrame - startFrame > minNoteLenFrames else { continue }

      let amp = meanAmplitude(
        frames: frames, startFrame: startFrame, endFrame: endFrame, freqIdx: peakFreq,
        nFreqs: nFreqs)
      let midi = peakFreq + C.midiOffset

      if startFrame < times.count && endFrame < times.count {
        notes.append(
          RawNoteEvent(
            startTime: times[startFrame],
            endTime: times[endFrame],
            midiPitch: midi,
            amplitude: amp
          ))
      }
    }

    return notes
  }
}
