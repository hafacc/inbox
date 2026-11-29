import InboxCore
import SwiftUI

/// a person's contact photo, else their initials on the theme's avatar colors picked from their
/// address, as Android's.
struct Avatar: View {
  var person: Person
  var size: CGFloat = 40
  var single = false
  @Environment(\.paper) private var paper
  @Environment(\.contactPhotos) private var photos
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    let colors = paper.avatar(for: person.email)
    Text(PeopleFormat.initials(person, single: single))
      .font(.system(size: size * 0.38, weight: .semibold))
      .foregroundStyle(colors.ink)
      .frame(width: size, height: size)
      .background(colors.fill, in: Circle())
      .overlay {
        if let url = photos?.photoUrl(for: person.email),
          let sized = URL(
            string: ContactPhotos.sizedPhotoUrl(url, pixels: Int((size * displayScale).rounded())))
        {
          AsyncImage(url: sized) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            case .failure: Color.clear.onAppear { photos?.photoFailed(url) }
            default: Color.clear
            }
          }
          .frame(width: size, height: size)
          .clipShape(Circle())
        }
      }
      .accessibilityHidden(true)
  }
}

extension EnvironmentValues {
  /// the mail whose contact photos avatars draw; nil draws initials.
  @Entry var contactPhotos: MailModel?
}

/// a label's mark: its icon, or a dot, in its color on a soft circle (or bare when `plain`).
struct LabelMark: View {
  var label: MailLabel
  var size: CGFloat
  var plain = false
  @Environment(\.paper) private var paper

  var body: some View {
    let color = paper.tone(LabelDisplay.tone(label))
    ZStack {
      if !plain {
        Circle().fill(color.opacity(0.18))
      }
      if let icon = label.icon, let symbol = LabelDisplay.symbol(icon) {
        Image(systemName: symbol)
          .font(.system(size: plain ? size * 0.8 : size * 0.45, weight: .medium))
          .foregroundStyle(color)
      } else {
        Circle().fill(color).frame(width: plain ? size * 0.6 : size * 0.28)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// the amber pill on something whose snooze ended.
struct SnoozedMarker: View {
  var text: String
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "clock").font(.system(size: 12))
        .foregroundStyle(paper.snooze)
      Text(text).font(.caption).foregroundStyle(paper.onSnoozeSoft)
    }
    .padding(.horizontal, 10)
    .frame(height: 24)
    .background(paper.snoozeSoft, in: Capsule())
  }
}

/// an open thread's label chip, as Android's: its color dot and name on a 24-point pill.
struct LabelChip: View {
  /// the label.
  var label: MailLabel
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(paper.tone(LabelDisplay.tone(label))).frame(width: 8, height: 8)
      Text(label.name).font(.caption.weight(.medium)).foregroundStyle(paper.textSecondary)
        .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .frame(height: 24)
    .background(paper.muted, in: Capsule())
  }
}

/// the important marker, Android's label-important shape: filled when the thread is important,
/// outlined when not.
struct ImportantMark: View {
  /// whether it is filled.
  var filled: Bool

  var body: some View {
    if filled {
      ImportantShape().fill()
    } else {
      ImportantShape().stroke(style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        .padding(1)
    }
  }
}

/// the label-important outline on a 24-unit grid, scaled to its frame.
struct ImportantShape: Shape {
  /// the shape in `rect`.
  func path(in rect: CGRect) -> Path {
    let scale = min(rect.width, rect.height) / 24
    func point(_ gridX: CGFloat, _ gridY: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + gridX * scale, y: rect.minY + gridY * scale)
    }
    var path = Path()
    path.move(to: point(3.5, 19))
    path.addLine(to: point(14.5, 19))
    path.addQuadCurve(to: point(16.13, 18.16), control: point(15.6, 19))
    path.addLine(to: point(20.5, 12))
    path.addLine(to: point(16.13, 5.84))
    path.addQuadCurve(to: point(14.5, 5), control: point(15.6, 5))
    path.addLine(to: point(3.5, 5))
    path.addLine(to: point(8.34, 12))
    path.closeSubpath()
    return path
  }
}
