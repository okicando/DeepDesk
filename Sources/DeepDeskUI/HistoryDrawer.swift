#if os(iOS)
import SwiftUI
import UIKit

/// Keep the conversation mounted at its current scroll position while browsing history.
struct HistoryDrawer<Desk: View, Panel: View>: View {
    @Binding var isPresented: Bool
    @ViewBuilder let desk: Desk
    @ViewBuilder let panel: Panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var mounted = false

    var body: some View {
        GeometryReader { viewport in
            let width = min(400, max(1, viewport.size.width * 0.86))
            ZStack(alignment: .leading) {
                desk
                    .disabled(isPresented)
                    .accessibilityHidden(isPresented)
                    .allowsHitTesting(!isPresented)
                if mounted {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(.black.opacity(0.2))
                        .opacity(progress)
                        .ignoresSafeArea()
                        .onTapGesture { isPresented = false }
                        .accessibilityHidden(true)

                    panel
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                        .background {
                            UnevenRoundedRectangle(bottomTrailingRadius: 24, topTrailingRadius: 24)
                                .fill(Color.sheetSurface)
                                .shadow(color: .black.opacity(0.14), radius: 18, x: 4)
                                .ignoresSafeArea()
                        }
                        .offset(x: reduceMotion ? 0 : width * (progress - 1))
                        .opacity(reduceMotion ? progress : 1)
                        .allowsHitTesting(isPresented)
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityIdentifier("historyDrawer")
                        .accessibilityHidden(!isPresented)
                        .accessibilityAction(.escape) { isPresented = false }
                }
            }
            .contentShape(Rectangle())
            .modifier(DrawerSwipe(isPresented: isPresented) { delta in
                mounted = true
                progress = min(1, max(0, (isPresented ? 1 : 0) + delta / width))
            } finished: { distance, velocity in
                let direction: CGFloat = isPresented ? -1 : 1
                let speed = direction * velocity
                if speed > 650 || (direction * distance > width * 0.32 && speed > -450) {
                    isPresented.toggle()
                } else {
                    settle()
                }
            })
            .onChange(of: isPresented) { settle() }
        }
    }

    private func settle() {
        if isPresented { mounted = true }
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .snappy(duration: 0.28)) {
            progress = isPresented ? 1 : 0
        } completion: {
            if !isPresented && progress == 0 { mounted = false }
        }
    }
}

private struct DrawerSwipe: ViewModifier {
    let isPresented: Bool
    let changed: (CGFloat) -> Void
    let finished: (CGFloat, CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.gesture(HorizontalPan(swipe: self))
        } else {
            let drag = DragGesture(minimumDistance: 20, coordinateSpace: .global)
                .onChanged { value in
                    if Self.accepts(value.translation, isPresented: isPresented) {
                        changed(value.translation.width)
                    }
                }
                .onEnded { value in
                    if Self.accepts(value.translation, isPresented: isPresented) {
                        finished(value.translation.width, value.velocity.width)
                    } else {
                        finished(0, 0)
                    }
                }
            // Both the transcript and the history list need to keep vertical scrolling.
            content.simultaneousGesture(drag)
        }
    }

    static func accepts(_ movement: CGSize, isPresented: Bool) -> Bool {
        let horizontal = isPresented ? -movement.width : movement.width
        return horizontal > abs(movement.height) * 1.4
    }
}

@available(iOS 18, *)
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    let swipe: DrawerSwipe

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        context.coordinator.isPresented = swipe.isPresented
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isPresented = swipe.isPresented
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: nil).x
        switch pan.state {
        case .began, .changed: swipe.changed(x)
        case .ended: swipe.finished(x, pan.velocity(in: nil).x)
        default: swipe.finished(0, 0)
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isPresented = false

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: nil)
            return DrawerSwipe.accepts(CGSize(width: v.x, height: v.y), isPresented: isPresented)
        }

        // Leave editing, horizontally scrollable code, tables and attachments alone.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField, !isPresented || current.isFirstResponder { return false }
                if (current as? UITextView)?.isEditable == true { return false }
                if !isPresented, let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 {
                    return false
                }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}
#endif
