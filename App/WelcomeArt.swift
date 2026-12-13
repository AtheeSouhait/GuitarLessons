import SwiftUI

/// A print drawn at the window's resolution. The strings and sound hole share
/// the same coordinate space as the live notes in the welcome exercise.
struct WelcomeArt: View {
  let string: Int?
  let beat: Int
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    GeometryReader { box in
      let w = box.size.width
      let h = box.size.height
      let scale = max(w / 680, h / 850)
      let x = w * 0.52
      let y = h * 0.72
      ZStack {
        Canvas { c, size in
          c.scaleBy(x: size.width / 680, y: size.height / 850)
          sky(&c)
        }
        Canvas { c, _ in
          c.translateBy(x: x, y: y)
          c.rotate(by: .degrees(24))
          c.scaleBy(x: scale, y: scale)
          guitar(&c)
        }
        Canvas { c, _ in
          guard let string else { return }
          c.translateBy(x: x, y: y)
          c.rotate(by: .degrees(24))
          c.scaleBy(x: scale, y: scale)
          let offset = (3.5 - Double(string)) * 9.5
          c.line(offset, -109, offset, 157, Color(rgb: 0xffedb2), 2.3)
          c.disk(offset, 0, 5, .gold)
          c.disk(offset, 0, 2.5, .white)
        }
        if string != nil && !reduced {
          Circle().stroke(Color.gold.opacity(0.60), lineWidth: 1.5)
            .frame(width: 164 * scale, height: 164 * scale)
            .id(beat)
            .transition(
              .asymmetric(
                insertion: .identity, removal: .scale(scale: 1.4).combined(with: .opacity))
            )
            .animation(.easeOut(duration: 0.42), value: beat)
            .position(x: x, y: y)
        }
      }.clipped()
        .mask(
          LinearGradient(
            stops: [
              .init(color: .clear, location: 0), .init(color: .black.opacity(0.65), location: 0.23),
              .init(color: .black, location: 0.44),
            ], startPoint: .leading, endPoint: .trailing))
    }.allowsHitTesting(false).accessibilityHidden(true)
  }

  private func sky(_ c: inout GraphicsContext) {
    var seed: UInt64 = 7821
    func random() -> Double {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1
      return Double(seed >> 32) / 4_294_967_296
    }
    c.fill(
      Path(CGRect(x: 0, y: 0, width: 680, height: 850)),
      with: .linearGradient(
        Gradient(
          colors: [0x0c191e, 0x174045, 0x477068, 0xe69757, 0x482722].map { Color(rgb: $0) }),
        startPoint: .zero, endPoint: CGPoint(x: 0, y: 530)))
    for _ in 0..<135 {
      let x = random() * 680
      let y = random() * 300
      c.disk(x, y, random() * 1.2 + 0.25, Color.ink.opacity(random() * 0.68))
    }
    let sun = CGPoint(x: 302, y: 302)
    c.fill(
      Path(CGRect(x: 0, y: 0, width: 680, height: 850)),
      with: .radialGradient(
        Gradient(colors: [.gold.opacity(0.65), .clear]), center: sun, startRadius: 85,
        endRadius: 315))
    for radius in [150.0, 157, 205, 269] {
      c.stroke(
        ring(sun.x, sun.y, radius), with: .color(Color.gold.opacity(radius > 160 ? 0.18 : 0.45)),
        lineWidth: 0.8)
    }
    c.fill(
      ring(sun.x, sun.y, 123),
      with: .linearGradient(
        Gradient(colors: [0xffe5a7, 0xffb252, 0xf47535].map { Color(rgb: $0) }),
        startPoint: CGPoint(x: 302, y: 179), endPoint: CGPoint(x: 302, y: 417)))
    for i in 0..<14 {
      let y = 310 + Double(i) * 7.0
      let r = sqrt(123 * 123 - (y - 302) * (y - 302))
      c.line(302 - r, y, 302 + r, y, Color(rgb: 0xe28247).opacity(0.6), Double(i + 1) * 0.28)
    }
    for (x, y, r) in [
      (223.0, 149.0, 4.0), (438, 88, 6), (110, 214, 3), (329, 68, 3), (561, 279, 4),
    ] {
      c.line(x - r, y, x + r, y, .ink, 0.8)
      c.line(x, y - r * 1.7, x, y + r * 1.7, .ink, 0.9)
      c.disk(x, y, 1.6, .ink)
    }
    for (x, y, w) in [(266.0, 265.0, 11.0), (232, 245, 8), (299, 232, 6)] {
      var bird = Path()
      bird.move(to: CGPoint(x: x - w, y: y - 3))
      bird.addQuadCurve(to: CGPoint(x: x, y: y + 1), control: CGPoint(x: x - 3, y: y - 3))
      bird.addQuadCurve(to: CGPoint(x: x + w, y: y - 5), control: CGPoint(x: x + 4, y: y - 5))
      c.stroke(bird, with: .color(Color(rgb: 0x553829)), lineWidth: 1.6)
    }
    let layers: [([Double], Int)] = [
      ([395, 368, 338, 374, 347, 376, 335, 299, 349, 307, 350], 0x9c6948),
      ([347, 381, 365, 407, 381, 359, 378, 345, 384, 369, 340], 0x694b3a),
      ([424, 389, 414, 430, 410, 424, 392, 404, 373, 397, 376], 0x3d4340),
      ([432, 435, 450, 461, 474, 434, 439, 448, 418, 435, 393], 0x253537),
      ([447, 488, 481, 507, 508, 497, 474, 448, 465, 426, 419], 0x12262b),
    ]
    for (index, layer) in layers.enumerated() {
      var ridge = Path()
      ridge.move(to: CGPoint(x: 0, y: 850))
      for x in 0...680 {
        let i = min(9, x / 68)
        let f = Double(x - i * 68) / 68
        let y =
          layer.0[i] * (1 - f) + layer.0[i + 1] * f + sin(Double(x) * 0.13) * 2.2 + random() * 4
        ridge.addLine(to: CGPoint(x: Double(x), y: y))
        if index >= 3 && random() < 0.32 {
          let height = (random() * random() * 72 + 12) * Double(index - 2) * 0.68
          var fir = Path()
          for j in 1...7 {
            let w = height * Double(j) / 44
            let base = y - height + height * Double(j) / 7
            fir.move(to: CGPoint(x: Double(x) - w, y: base))
            fir.addLine(to: CGPoint(x: Double(x), y: base - height * 0.36))
            fir.addLine(to: CGPoint(x: Double(x) + w, y: base))
            fir.closeSubpath()
          }
          c.fill(fir, with: .color(Color(rgb: layer.1)))
        }
      }
      ridge.addLine(to: CGPoint(x: 680, y: 850))
      ridge.closeSubpath()
      c.fill(ridge, with: .color(Color(rgb: layer.1)))
    }
  }

  private func ring(_ x: Double, _ y: Double, _ radius: Double) -> Path {
    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
  }

  private func guitar(_ c: inout GraphicsContext) {
    let ebony = Color(rgb: 0x201919)
    let maple = Color(rgb: 0xffd491)
    var body = Path()
    body.move(to: CGPoint(x: 0, y: -176))
    body.addCurve(
      to: CGPoint(x: 134, y: 36), control1: CGPoint(x: 186, y: -176),
      control2: CGPoint(x: 192, y: -60))
    body.addCurve(
      to: CGPoint(x: 208, y: 226), control1: CGPoint(x: 100, y: 102),
      control2: CGPoint(x: 208, y: 126))
    body.addCurve(
      to: CGPoint(x: 0, y: 407), control1: CGPoint(x: 208, y: 362),
      control2: CGPoint(x: 110, y: 407))
    body.addCurve(
      to: CGPoint(x: -208, y: 226), control1: CGPoint(x: -110, y: 407),
      control2: CGPoint(x: -208, y: 362))
    body.addCurve(
      to: CGPoint(x: -134, y: 36), control1: CGPoint(x: -208, y: 126),
      control2: CGPoint(x: -100, y: 102))
    body.addCurve(
      to: CGPoint(x: 0, y: -176), control1: CGPoint(x: -192, y: -60),
      control2: CGPoint(x: -186, y: -176))
    body.closeSubpath()
    for k in stride(from: 32, through: 1, by: -1) {
      c.fill(
        body.offsetBy(dx: -Double(k) * 0.62, dy: Double(k) * 0.73),
        with: .color(Color(rgb: k == 32 ? 0xc87739 : 0x4a2119)))
    }
    c.fill(
      body,
      with: .radialGradient(
        Gradient(colors: [0xffd27b, 0xe99740, 0xa54821, 0x582315].map { Color(rgb: $0) }),
        center: CGPoint(x: -50, y: -2), startRadius: 0, endRadius: 353))
    var wood = c
    wood.clip(to: body)
    for i in -210...210 {
      let x = Double(i)
      let dark = i % 2 == 0
      let wave = sin(x * 1.97)
      var grain = Path()
      grain.move(to: CGPoint(x: x, y: -180))
      grain.addCurve(
        to: CGPoint(x: x + wave, y: 410), control1: CGPoint(x: x - wave * 1.5, y: -30),
        control2: CGPoint(x: x + wave * 2, y: 175))
      wood.stroke(
        grain, with: .color((dark ? ebony : maple).opacity(0.08 + 0.05 * wave)), lineWidth: 0.85)
    }
    wood.line(0, -170, 0, 405, ebony.opacity(0.22))
    for (w, color) in [(14.0, ebony), (11, maple), (8, ebony), (5, maple), (2, ebony)] {
      c.stroke(body, with: .color(color), lineWidth: w)
    }
    for (r, color) in [
      (87.0, ebony), (85, maple), (83, ebony), (80, maple), (78, ebony), (67, maple), (65, ebony),
      (63, maple), (60, Color(rgb: 0x100f10)),
    ] {
      c.disk(0, 0, r, color)
    }
    for i in 0..<64 {
      var tile = c
      tile.rotate(by: .degrees(Double(i) * 360 / 64))
      tile.translateBy(x: 0, y: 72.5)
      tile.rotate(by: .degrees(45))
      tile.fill(
        Path(CGRect(x: -2.5, y: -2.5, width: 5, height: 5)),
        with: .color(i % 2 == 0 ? maple : .mint))
    }
    var guardPlate = Path()
    guardPlate.move(to: CGPoint(x: 84, y: -35))
    guardPlate.addCurve(
      to: CGPoint(x: 45, y: 81), control1: CGPoint(x: 104, y: 6), control2: CGPoint(x: 81, y: 59))
    guardPlate.addCurve(
      to: CGPoint(x: 100, y: 102), control1: CGPoint(x: 14, y: 102),
      control2: CGPoint(x: 66, y: 133))
    guardPlate.addCurve(
      to: CGPoint(x: 84, y: -35), control1: CGPoint(x: 133, y: 71),
      control2: CGPoint(x: 122, y: -29))
    c.fill(guardPlate, with: .color(Color(rgb: 0x45201c)))
    let board = CGRect(x: -35, y: -1000, width: 70, height: 902)
    for w in [8.0, 5, 2] {
      c.fill(
        Path(roundedRect: board.insetBy(dx: -w, dy: -w), cornerRadius: 3),
        with: .color(w == 5 ? maple : ebony))
    }
    c.fill(
      Path(board),
      with: .linearGradient(
        Gradient(colors: [0x291d1b, 0x593325, 0x301d1b].map { Color(rgb: $0) }),
        startPoint: CGPoint(x: -35, y: 0), endPoint: CGPoint(x: 35, y: 0)))
    var y = -109.0
    for i in 0...21 {
      let gap = 18 * pow(1.05946, Double(i))
      c.line(-36, y + 2, 36, y + 2, .black.opacity(0.55), 3)
      c.line(-36, y, 36, y, Color(rgb: 0xd4ac7d), 2.4)
      if [2, 4, 9, 11, 13, 15].contains(i) { c.disk(0, y - gap / 2, 4.7, maple) }
      if i == 7 {
        for x in [-15.0, 15] { c.disk(x, y - gap / 2, 4.2, maple) }
      }
      y -= gap
    }
    c.fill(
      Path(roundedRect: CGRect(x: -84, y: 139, width: 168, height: 38), cornerRadius: 6),
      with: .color(ebony))
    c.fill(
      Path(roundedRect: CGRect(x: -36, y: 144, width: 72, height: 5), cornerRadius: 2),
      with: .color(maple))
    for i in 1...6 {
      let x = (3.5 - Double(i)) * 9.5
      c.disk(x, 162, 3.6, maple)
      c.line(x + 1.4, -950, x + 1.4, 162, .black.opacity(0.38), 1 + Double(i) * 0.22)
      c.line(x, -950, x, 162, i > 3 ? .gold : .ink.opacity(0.92), 0.54 + Double(i) * 0.20)
    }
  }
}
