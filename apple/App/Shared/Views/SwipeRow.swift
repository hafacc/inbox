import InboxCore
import SwiftUI

/// one button a row's swipe shows: the action, its fill, and the short caption under its icon.
struct SwipeChoice {
  /// the action; its label is what VoiceOver says.
  var action: ItemAction
  /// the button's fill.
  var tint: Color
  /// the caption under the icon, when the action's label is too long for the button.
  var caption: String? = nil

  /// the caption shown under the icon.
  var shownCaption: String { caption ?? action.label }
}

/// a row's swipe buttons on each side, from the edge in, and whether a full swipe runs the first.
struct RowSwipes {
  /// what a swipe from the leading edge (rightward in a left-to-right layout) shows.
  var leading: [SwipeChoice]
  /// whether a full swipe from the leading edge runs the first.
  var fullLeading: Bool
  /// what a swipe from the trailing edge (leftward in a left-to-right layout) shows.
  var trailing: [SwipeChoice]
  /// whether a full swipe from the trailing edge runs the first.
  var fullTrailing: Bool

  /// every action, leading side first, each once, as VoiceOver offers them.
  var all: [SwipeChoice] {
    var seen: Set<String> = []
    return (leading + trailing).filter { seen.insert($0.action.id).inserted }
  }
}

/// which row of a list has its swipe buttons showing, so only one does at a time, and a scroll or
/// a tap elsewhere closes it.
@MainActor @Observable
final class SwipeRows {
  /// the open or swiping row, by id.
  var open: String?

  /// closes whichever row is open.
  func close() { open = nil }
}

extension EnvironmentValues {
  /// the list's open swipe row; nil outside a list that coordinates its rows.
  @Entry var swipeRows: SwipeRows?
}

extension View {
  /// lets this list's swipe rows (`swipeRow`) open one at a time and close on a scroll; and while
  /// `closing`, closes any.
  func swipeRowsContainer(closing: Bool = false) -> some View {
    modifier(SwipeRowsContainer(closing: closing))
  }

  /// a list row with Mail's swipe buttons: the row slides aside, rounding its edge on that side,
  /// to show a circle per action, each a white filled icon with a short caption under it, over
  /// the page's color.
  ///
  /// The row fills the list's row edge to edge itself, in `fill`, padded as a list row is, so it
  /// can slide over its buttons; give the list row the same background. Each circle pops in as
  /// the row uncovers its place. A row too short for a caption under its circles shows the icons
  /// alone, in circles as tall as it has room for. A short swipe that goes past half the buttons
  /// settles open; tapping a button runs it and closes the row; a tap on any row or a scroll of
  /// the list (`swipeRowsContainer`) closes it. A swipe past most of the row stretches the first
  /// circle into a capsule across the space with a tap of haptic feedback, and letting go there
  /// runs it, where `swipes` allows. VoiceOver offers every action as the row's own. It doesn't
  /// swipe while `enabled` is false, nor in the list's edit mode, where it keeps the list's own
  /// row insets and taps.
  func swipeRow(
    _ swipes: RowSwipes, id: String, fill: Color, enabled: Bool = true,
    insets: EdgeInsets = SwipeRow.rowInsets
  ) -> some View {
    modifier(SwipeRow(swipes: swipes, id: id, fill: fill, enabled: enabled, insets: insets))
  }
}

private struct SwipeRowsContainer: ViewModifier {
  var closing: Bool
  @State private var rows = SwipeRows()

  func body(content: Content) -> some View {
    content
      .environment(\.swipeRows, rows)
      .onScrollPhaseChange { _, phase in
        if phase == .interacting { rows.close() }
      }
      .onChange(of: closing) { _, now in
        if now { rows.close() }
      }
  }
}

/// a row that slides aside to show its swipe buttons, as Mail's (see `View.swipeRow`).
struct SwipeRow: ViewModifier {
  /// what each side shows.
  var swipes: RowSwipes
  /// the row's id among its list's.
  var id: String
  /// the row's background, which slides with it.
  var fill: Color
  /// whether it swipes.
  var enabled: Bool
  /// the padding around the row's content, the list row insets it replaces.
  var insets: EdgeInsets

  /// a plain list's row insets on iPhone.
  nonisolated static let rowInsets = EdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 16)
  /// an inset grouped list's row insets on iPhone.
  nonisolated static let formRowInsets = EdgeInsets(top: 15, leading: 20, bottom: 15, trailing: 20)
  /// a circle's width and height where the row has room.
  nonisolated static let circleSize: CGFloat = 50
  /// the least room above and below the circles, with their captions.
  nonisolated static let circleMargin: CGFloat = 4
  /// the height a caption under its circle takes, with the space between them, at the default
  /// text size.
  nonisolated static let captionHeight: CGFloat = 20
  /// the most height a caption takes, at the largest text size it grows to.
  nonisolated static let maxCaptionHeight: CGFloat = 30
  /// the largest text size a caption grows to; past it, it would no longer fit under its circle.
  nonisolated static let maxCaptionSize = DynamicTypeSize.xxxLarge
  /// the space between circles, and between them and the row's and the list's edges.
  nonisolated static let gap: CGFloat = 10
  /// the radius of the row's corners on the side its buttons show.
  nonisolated static let rowRadius: CGFloat = 25
  /// the shortest row that captions its circles under them; a shorter one shows icons alone.
  nonisolated static let stackedHeight: CGFloat = 60
  /// how far short of uncovering a button's whole place the row is when its circle pops in.
  nonisolated static let popSlack: CGFloat = 20
  /// a circle's icon.
  nonisolated static let iconFont = Font.system(size: 18)

  // how far the row has slid, toward its trailing edge positive.
  @State private var offset: CGFloat = 0
  // where a drag started from: the offset the row had.
  @State private var dragStart: CGFloat?
  @State private var size: CGSize = .zero
  @State private var armed = false
  // set from a full swipe's start until the row has settled back, so it can't run twice.
  @State private var running = false
  @ScaledMetric(relativeTo: .footnote) private var scaledCaptionHeight = Self.captionHeight
  @Environment(\.swipeRows) private var rows
  @Environment(\.editMode) private var editMode
  @Environment(\.paper) private var paper

  // in edit mode the list's own insets stay, so its selection circles show and push the row in.
  private var editing: Bool { editMode?.wrappedValue.isEditing == true }

  // another row of the list is open, so a tap here closes it instead.
  private var otherOpen: Bool { rows?.open != nil && rows?.open != id }

  private var stacked: Bool { size.height >= Self.stackedHeight }

  private var captionHeight: CGFloat { min(scaledCaptionHeight, Self.maxCaptionHeight) }

  // as tall as the row has room for, with its caption under it on a tall row.
  private var shownCircleSize: CGFloat {
    let room = size.height - 2 * Self.circleMargin - (stacked ? captionHeight : 0)
    return max(0, min(Self.circleSize, room))
  }

  func body(content: Content) -> some View {
    content
      .accessibilityActions {
        ForEach(enabled ? swipes.all : [], id: \.action.id) { choice in
          Button(choice.action.label, action: choice.action.run)
        }
      }
      .padding(editing ? EdgeInsets() : insets)
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .background(fill)
      .overlay {
        if offset != 0 || otherOpen {
          Color.clear.contentShape(Rectangle()).onTapGesture { closeAll() }
        }
      }
      .clipShape(rowShape)
      // lifted off the page while it slides.
      .shadow(color: .black.opacity(offset == 0 ? 0 : 0.12), radius: 4)
      // mirrored in right-to-left layouts, as the buttons are.
      .offset(x: offset)
      .background { buttons }
      .clipped()
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: {
        size = $0
      }
      // even a disabled recognizer keeps the list's edit mode from selecting the row on a tap.
      .rowSwipeGesture(
        attached: !editing, enabled: enabled && !running && !swipes.all.isEmpty,
        leading: !swipes.leading.isEmpty || offset < 0,
        trailing: !swipes.trailing.isEmpty || offset > 0,
        onChange: drag, onEnd: release
      )
      .sensoryFeedback(trigger: armed) { _, now in now ? .impact(weight: .medium) : nil }
      .onChange(of: rows?.open) { _, open in
        if open != id && dragStart == nil && offset != 0 { settle(0) }
      }
      .onChange(of: enabled) { _, now in
        if !now { settle(0) }
      }
      .listRowInsets(editing ? nil : EdgeInsets())
  }

  // the row's outline: rounded on the side it has slid from, the more so the further, up to
  // `rowRadius`, so it squares off again as it comes home.
  private var rowShape: UnevenRoundedRectangle {
    let radius = min(Self.rowRadius, abs(offset))
    let leading = offset > 0 ? radius : 0
    let trailing = offset < 0 ? radius : 0
    return UnevenRoundedRectangle(
      topLeadingRadius: leading, bottomLeadingRadius: leading, bottomTrailingRadius: trailing,
      topTrailingRadius: trailing, style: .continuous)
  }

  // the buttons of the side the row has slid from, each in its place from that edge in, over
  // the page.
  @ViewBuilder
  private var buttons: some View {
    let leading = offset > 0
    let choices = leading ? swipes.leading : swipes.trailing
    if offset != 0 && !choices.isEmpty {
      let width = shownCircleSize
      ZStack {
        paper.page
        ForEach(Array(choices.enumerated()), id: \.element.action.id) { index, choice in
          let first = index == 0
          let stretched = armed && first
          let shown = armed ? first : popped(index, width: width)
          button(choice, stretched: stretched)
            .frame(width: stretched ? max(width, abs(offset) - 2 * Self.gap) : width)
            .scaleEffect(shown ? 1 : 0.3)
            .opacity(shown ? 1 : 0)
            .animation(.spring(duration: 0.3, bounce: 0.3), value: shown)
            .padding(
              leading ? .leading : .trailing, Self.gap + CGFloat(index) * (width + Self.gap)
            )
            .frame(
              maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .leading : .trailing
            )
            // the first stretches over the others' places as they go.
            .zIndex(first ? 1 : 0)
        }
      }
      .accessibilityElement(children: .contain)
    }
  }

  // whether the row has uncovered enough of the place of the button `index` places from the
  // edge for it to show.
  private func popped(_ index: Int, width: CGFloat) -> Bool {
    abs(offset) >= Self.gap + CGFloat(index + 1) * (width + Self.gap) - Self.popSlack
  }

  // the circle with its caption under it, or the circle alone on a short row; `stretched`, a
  // capsule across the button's place.
  private func button(_ choice: SwipeChoice, stretched: Bool) -> some View {
    Button {
      settle(0)
      closeAll()
      choice.action.run()
    } label: {
      VStack(spacing: 0) {
        icon(choice)
          .frame(width: stretched ? nil : shownCircleSize, height: shownCircleSize)
          .frame(maxWidth: stretched ? .infinity : nil)
          .background(choice.tint, in: Capsule(style: .continuous))
        if stacked {
          caption(choice)
            .foregroundStyle(paper.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: captionHeight, alignment: .bottom)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(choice.action.label)
  }

  private func icon(_ choice: SwipeChoice) -> some View {
    Image(systemName: choice.action.symbol)
      .symbolVariant(.fill)
      .font(Self.iconFont)
      .foregroundStyle(.white)
  }

  private func caption(_ choice: SwipeChoice) -> some View {
    Text(choice.shownCaption).font(.footnote).lineLimit(1)
      .dynamicTypeSize(...Self.maxCaptionSize)
  }

  private func revealWidth(_ choices: [SwipeChoice]) -> CGFloat {
    Self.gap + CGFloat(choices.count) * (shownCircleSize + Self.gap)
  }

  // how far past which a swipe runs the side's first action.
  private func fullDistance(_ choices: [SwipeChoice]) -> CGFloat {
    max(revealWidth(choices) + 48, size.width * 0.6)
  }

  private func drag(_ dx: CGFloat) {
    if dragStart == nil {
      dragStart = offset
      rows?.open = id
    }
    let raw = (dragStart ?? 0) + dx
    let leading = raw > 0
    let choices = leading ? swipes.leading : swipes.trailing
    let full = leading ? swipes.fullLeading : swipes.fullTrailing
    guard !choices.isEmpty else {
      offset = 0
      return
    }
    let reveal = revealWidth(choices)
    var distance = abs(raw)
    if !full && distance > reveal {
      // past its buttons a row with no full swipe drags against a spring.
      distance = reveal + (distance - reveal) * 0.25
    }
    distance = min(distance, size.width)
    offset = leading ? distance : -distance
    let nowArmed = full && distance > fullDistance(choices)
    if nowArmed != armed {
      withAnimation(.snappy(duration: 0.2)) { armed = nowArmed }
    }
  }

  private func release(_ end: (dx: CGFloat, velocity: CGFloat)?) {
    dragStart = nil
    guard let end else {
      settle(0)
      return
    }
    let leading = offset > 0
    let choices = leading ? swipes.leading : swipes.trailing
    guard offset != 0, let first = choices.first else {
      settle(0)
      return
    }
    if armed {
      runFull(first, leading: leading)
      return
    }
    // the fling's speed outward from the row's middle, points per second.
    let outward = leading ? end.velocity : -end.velocity
    let reveal = revealWidth(choices)
    if outward > 500 || (abs(offset) > reveal / 2 && outward > -300) {
      settle(leading ? reveal : -reveal)
    } else {
      settle(0)
    }
  }

  // slides the row off with its first button across it, then runs that button.
  private func runFull(_ choice: SwipeChoice, leading: Bool) {
    running = true
    withAnimation(.snappy(duration: 0.2)) { offset = leading ? size.width : -size.width }
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(180))
      choice.action.run()
      try? await Task.sleep(for: .milliseconds(250))
      settle(0)
      running = false
    }
  }

  private func settle(_ to: CGFloat) {
    withAnimation(.snappy(duration: 0.25)) {
      offset = to
      armed = false
    }
    if to != 0 {
      rows?.open = id
    } else if rows?.open == id {
      rows?.open = nil
    }
  }

  private func closeAll() {
    settle(0)
    rows?.close()
  }
}

extension Paper {
  /// the colors swipe buttons fill with: light mode's in either mode, deep enough under white
  /// icons, as Mail's swipe colors stay the same in dark mode.
  var swipeFills: Paper { mode == .light ? self : Paper(themeId: themeId.rawValue, mode: .light) }
}

extension View {
  /// a sideways drag on a swipe row (`RowSwipeRecognizer`) on iOS.
  ///
  /// does nothing elsewhere, or while not `attached`. `leading` and `trailing` say which way it may
  /// start, as the row's own edges name them; `onChange` follows how far it has come toward the
  /// row's trailing edge, and `onEnd` how far it came and how fast, nil when it was canceled.
  @ViewBuilder
  func rowSwipeGesture(
    attached: Bool, enabled: Bool, leading: Bool, trailing: Bool,
    onChange: @escaping (CGFloat) -> Void,
    onEnd: @escaping ((dx: CGFloat, velocity: CGFloat)?) -> Void
  ) -> some View {
    #if os(iOS)
      if attached {
        gesture(
          RowSwipeRecognizer(
            enabled: enabled, leading: leading, trailing: trailing, onChange: onChange,
            onEnd: onEnd))
      } else {
        self
      }
    #else
      self
    #endif
  }
}
