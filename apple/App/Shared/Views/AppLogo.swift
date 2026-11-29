import SwiftUI

/// the app's mark, scaled to its frame.
///
/// Drawn as the web's `logo.svelte` draws it on a 32-point grid: an open ring (most of a circle
/// around 16,16 of radius 10, round caps) and a dot at its opening, in the mark's own fixed colors
/// for light and dark.
struct AppLogo: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Canvas { context, size in
      let scale = min(size.width, size.height) / 32
      let origin = CGPoint(
        x: (size.width - 32 * scale) / 2, y: (size.height - 32 * scale) / 2)
      func point(_ gridX: Double, _ gridY: Double) -> CGPoint {
        CGPoint(x: origin.x + gridX * scale, y: origin.y + gridY * scale)
      }
      let dark = colorScheme == .dark
      let ring = Color(hex: dark ? "#7cc29e" : "#2e6b4f")
      let dot = Color(hex: dark ? "#e0b264" : "#b07a20")
      // the web's arc runs from (17.13, 6.06) the long way round, clockwise on screen, to
      // (6.28, 13.67).
      let start = atan2(6.06 - 16, 17.13 - 16)
      var end = atan2(13.67 - 16, 6.28 - 16)
      while end <= start { end += 2 * Double.pi }
      var arc = Path()
      let steps = 96
      for step in 0...steps {
        let angle = start + (end - start) * Double(step) / Double(steps)
        let here = point(16 + 10 * cos(angle), 16 + 10 * sin(angle))
        if step == 0 { arc.move(to: here) } else { arc.addLine(to: here) }
      }
      context.stroke(
        arc, with: .color(ring),
        style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round, lineJoin: .round))
      let radius = 3.75 * scale
      let center = point(10.26, 7.81)
      context.fill(
        Path(
          ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
        with: .color(dot))
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityHidden(true)
  }
}
