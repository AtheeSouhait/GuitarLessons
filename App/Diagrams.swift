import AVFoundation
import SwiftUI

extension Color {
  init(rgb: Int) {
    self.init(
      red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
  static let bg = Color(rgb: 0x111316), panel = Color(rgb: 0x1B1E22),
    border = Color.white.opacity(0.105)
  static let ink = Color(rgb: 0xF2F0E9), dim = Color(rgb: 0xA6ABB3), gold = Color(rgb: 0xFFBE63)
  static let mint = Color(rgb: 0x79D8BE)
  static let held = Color(rgb: 0x696E92), heldText = Color(rgb: 0xC8CCEE)
}
extension GraphicsContext {
  func line(_ x: Double, _ y: Double, _ u: Double, _ v: Double, _ color: Color, _ width: Double = 1)
  {
    var p = Path()
    p.move(to: CGPoint(x: x, y: y))
    p.addLine(to: CGPoint(x: u, y: v))
    stroke(p, with: .color(color), lineWidth: width)
  }
  func label(
    _ text: String, _ x: Double, _ y: Double, _ color: Color, _ size: Double = 12,
    _ weight: Font.Weight = .medium, anchor: UnitPoint = .center
  ) {
    draw(
      Text(text).font(.system(size: size, weight: weight, design: .monospaced)).foregroundColor(
        color), at: CGPoint(x: x, y: y), anchor: anchor)
  }
  func disk(_ x: Double, _ y: Double, _ radius: Double, _ color: Color) {
    fill(
      Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
      with: .color(color))
  }
}
final class MovieLayer: NSView {
  let film = AVPlayerLayer()
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    layer?.addSublayer(film)
    film.videoGravity = .resizeAspect
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    film.frame = bounds
    CATransaction.commit()
  }
}
struct Movie: NSViewRepresentable {
  var player: AVPlayer
  func makeNSView(context: Context) -> MovieLayer {
    let v = MovieLayer()
    v.film.player = player
    return v
  }
  func updateNSView(_ v: MovieLayer, context: Context) {
    if v.film.player !== player { v.film.player = player }
  }
}
struct Neck: View {
  let score: PracticeScore
  let fingerMode: Bool
  let t: Double
  var body: some View {
    Canvas { g, s in
      let d = score.lesson
      let plan = score.hand
      let index = d.index(t)
      let event = d.events[index]
      let now = t >= event.time - 0.002 && t < event.time + max(event.duration, 0.1)
      let future = d.events.indices.contains(index + 1) ? d.events[index + 1] : nil
      let grip = plan.grips[index]
      let held = plan.heldFrets(index, at: t)
      let endFret = max(
        18, grip.reach, (event.notes + (future?.notes ?? [])).map(\.fret).max() ?? 0)
      let w = s.width - 26
      let left = 64.0
      let top = 15.0
      let h = s.height - 54
      func lineY(_ string: Int) -> Double {
        top + h * Double(string - 1) / Double(d.tuning.count - 1)
      }
      func wire(_ fret: Int) -> Double {
        left + (w - left) * (1 - pow(2, -Double(fret) / 18)) / (1 - pow(2, -Double(endFret) / 18))
      }
      func pos(_ f: Int) -> Double { f == 0 ? 43 : (wire(f - 1) + wire(f)) * 0.5 }
      g.fill(
        Path(
          roundedRect: CGRect(x: left, y: top - 8, width: w - left, height: h + 16), cornerRadius: 3
        ),
        with: .linearGradient(
          Gradient(colors: [Color(rgb: 0x302D2A), Color(rgb: 0x272524), Color(rgb: 0x302C28)]),
          startPoint: .init(x: 0, y: 0), endPoint: .init(x: 0, y: h)))
      if fingerMode && grip.position > 0 {
        let start = wire(grip.position - 1)
        let end = wire(grip.reach)
        g.fill(
          Path(CGRect(x: start, y: top - 8, width: end - start, height: h + 16)),
          with: .color(.gold.opacity(0.13)))
        g.line(start, top - 7, end, top - 7, .gold, 2)
      }
      for i in 0...endFret {
        let x = wire(i)
        g.line(x, top - 8, x, top + h + 8, i == 0 ? .ink : .white.opacity(0.28), i == 0 ? 3 : 1.3)
        let dot = [3, 5, 7, 9, 12, 15, 17, 19, 21, 24].contains(i)
        if i > 0 && dot {
          for v in i % 12 == 0 ? [0.29, 0.71] : [0.5] {
            g.disk(pos(i), top + h * v, 4.3, .white.opacity(0.24))
          }
        }
        let selected = fingerMode && grip.position > 0 && (grip.position...grip.reach).contains(i)
        g.label(
          String(i), pos(i), s.height - 14, selected ? .gold : dot ? .ink : .dim.opacity(0.77), 11,
          selected ? .bold : .medium)
      }
      for i in 1...d.tuning.count {
        let y = lineY(i)
        g.label(d.tuning[i - 1], 14, y, .dim, 12)
        g.line(32, y, w, y, .white.opacity(0.50), 0.65 + Double(i) * 0.22)
      }
      let radius = min(12, h / Double(d.tuning.count - 1) * (held.isEmpty ? 0.57 : 0.435))
      // Draw the grip first. A picked string replaces its marker in gold.
      // A mint outline can coexist with the held finger on the next string.
      for fret in held {
        let x = pos(fret.fret)
        let y = lineY(fret.string)
        g.disk(x, y, radius + 1.5, .bg)
        g.disk(x, y, radius, .held)
        g.label(
          fingerMode ? fret.finger.symbol : String(fret.fret), x, y, .white,
          min(12, max(9, radius * 1.35)), .bold)
      }
      if let e = future, e.time - t < 0.95 {
        for (k, n) in e.notes.enumerated() {
          let x = pos(n.fret)
          let y = lineY(n.string)
          let inGrip = held.contains { $0.string == n.string && $0.fret == n.fret }
          if fingerMode && !inGrip {
            g.disk(x, y, radius, .panel)
            g.label(plan.grips[index + 1].fingers[k].symbol, x, y, .mint, 11, .bold)
          }
          if inGrip && now
            && event.notes.contains(where: { $0.string == n.string && $0.fret == n.fret })
          {
            continue
          }
          let ring = inGrip ? radius + 1 : radius
          g.stroke(
            Path(
              ellipseIn: CGRect(x: x - ring, y: y - ring, width: 2 * ring, height: 2 * ring)
            ), with: .color(.mint), lineWidth: 1.6)
        }
      }
      if now {
        if fingerMode, let bar = grip.barre(event) {
          let x = pos(bar.fret)
          g.line(x, lineY(bar.lower), x, lineY(bar.upper), .gold.opacity(0.48), radius * 1.25)
        }
        for (k, n) in event.notes.enumerated() {
          let x = pos(n.fret)
          let y = lineY(n.string)
          g.disk(x, y, radius + 2, .bg)
          g.disk(x, y, radius, .gold)
          let label = fingerMode ? grip.fingers[k].symbol : (n.tech == "×" ? "×" : String(n.fret))
          g.label(label, x, y, .bg, min(12, max(9, radius * 1.35)), .bold)
        }
      }
    }
  }
}

struct TabRoll: View {
  let d: Lesson
  let t: Double
  var seek: (Double) -> Void
  // Keep short note groups legible. Interpolate the cursor between events.
  func positions(_ width: Double) -> [(Int, Double)] {
    let i = d.index(t)
    let ev = d.events
    func gap(_ j: Int) -> Double {
      max(d.detailed ? 46 : 33, min(390, (ev[j].time - ev[j - 1].time) * 186))
    }
    let cx = width * 0.235
    var x = cx
    if t < ev[i].time {
      x += (ev[i].time - t) * 186
    } else if i + 1 < ev.count {
      x -= gap(i + 1) * (t - ev[i].time) / max(0.001, ev[i + 1].time - ev[i].time)
    } else {
      x -= min(390, (t - ev[i].time) * 186 / max(1, ev[i].duration))
    }
    var pts = [(i, x)]
    var prior = x
    var j = i
    while j > 0 && prior > 0 {
      prior -= gap(j)
      j -= 1
      pts.append((j, prior))
    }
    j = i
    while j + 1 < ev.count && x < width + 40 {
      j += 1
      x += gap(j)
      pts.append((j, x))
    }
    return pts
  }
  var body: some View {
    GeometryReader { box in
      let pts = positions(box.size.width)
      Canvas { g, size in
        let w = size.width
        let top = 29.0
        let bottom = size.height - 15
        let cx = w * 0.235
        func y(_ i: Int) -> Double {
          top + (bottom - top) * Double(i - 1) / Double(d.tuning.count - 1)
        }
        for i in 1...d.tuning.count {
          g.line(33, y(i), w, y(i), .white.opacity(0.16))
          g.label(d.tuning[i - 1], 13, y(i), .dim)
        }
        g.line(cx, 15, cx, bottom + 10, .gold, 1.5)
        var pointer = Path()
        pointer.move(to: CGPoint(x: cx - 5, y: 7))
        pointer.addLine(to: CGPoint(x: cx + 5, y: 7))
        pointer.addLine(to: CGPoint(x: cx, y: 14))
        g.fill(pointer, with: .color(.gold))
        g.clip(to: Path(CGRect(x: 33, y: 0, width: w - 33, height: size.height)))
        for (idx, x) in pts {
          let e = d.events[idx]
          if e.bar > 0 && (idx == 0 || d.events[idx - 1].bar != e.bar) {
            g.line(x - 15, top - 8, x - 15, bottom + 8, .white.opacity(0.28))
            g.label("\(e.bar)", x - 12, 9, .dim, 10, .medium, anchor: .leading)
          }
          let active =
            e.time <= t + 0.001 && d.index(t) == idx && t < e.time + max(0.10, e.duration)
          if e.attack != nil {
            g.label(e.strokeSymbol, x + 7, 9, active ? .gold : .mint, 12, .bold, anchor: .leading)
          } else if e.bar == 0, let name = e.chord, !name.isEmpty {
            g.label(name, x + 13, 9, active ? .gold : .mint, 12, .bold, anchor: .leading)
          }
          let old = e.time < t && !active
          for n in e.notes {
            let v = y(n.string)
            let color: Color = active ? .bg : old ? .dim.opacity(0.64) : .ink
            if e.duration > 0.24 {
              g.line(
                x + 10, v, x + min(e.bar == 0 && e.chord != nil ? 378 : 180, e.duration * 180) - 4,
                v,
                active ? .gold : .ink.opacity(0.28), 1.5)
            }
            let plate = CGRect(x: x - 10, y: v - 8.5, width: 20, height: 17)
            g.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(active ? .gold : .panel))
            g.label(n.tech == "×" ? "×" : String(n.fret), x, v, color, 14, .semibold)
            if !["×", "", "tie"].contains(n.tech) {
              g.label(n.tech == "h/p" ? "⌒" : n.tech, x + 13, v - 5, .mint, 10, .bold)
            }
          }
        }
      }.contentShape(Rectangle()).onTapGesture { point in
        if let p = pts.min(by: { abs($0.1 - point.x) < abs($1.1 - point.x) }) {
          seek(d.events[p.0].time)
        }
      }
    }
  }
}

struct Wave: View {
  let values: [Double]
  var fraction: Double
  var range: ClosedRange<Double>?
  var scrub: (Double) -> Void
  var body: some View {
    GeometryReader { box in
      Canvas { g, s in
        let peak = max(0.001, values.max() ?? 0)
        let count = max(Int(s.width / 3.4), 1)
        if let region = range {
          let start = region.lowerBound * s.width
          let end = region.upperBound * s.width
          g.fill(
            Path(CGRect(x: start, y: 0, width: end - start, height: s.height)),
            with: .color(.mint.opacity(0.12)))
          for edge in [start, end] { g.line(edge, 0, edge, s.height, .mint, 1.5) }
        }
        for i in 0..<count {
          let pos = Double(i) / Double(count)
          let x = pos * s.width
          let dy = max(1.5, pow(values[i * values.count / count] / peak, 0.65) * s.height * 0.48)
          g.line(
            x, s.height / 2 - dy, x, s.height / 2 + dy,
            pos <= fraction ? .gold : .dim.opacity(0.52), 2)
        }
        let x = s.width * fraction
        g.line(x, 0, x, s.height, .ink, 2)
      }.contentShape(Rectangle()).gesture(
        DragGesture(minimumDistance: 0).onChanged { v in
          scrub(max(0, min(1, v.location.x / max(1, box.size.width))))
        })
    }
  }
}
