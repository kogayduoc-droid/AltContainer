//
//  LCLiquidGlassPopupMenu.swift
//  LiveContainerSwiftUI
//
//  Custom iOS Liquid Glass long-press pop-up menu & precision press-timing
//  interaction overlay:
//  - Prevents accidental app launches when a long-press is released too early.
//  - Never steals horizontal page swipes or scroll gestures from TabView/ScrollView.
//  - Renders a translucent dark frosted glass pop-up menu with left SF Symbols,
//    elevated source preview, and smooth anchor-origin spring morph animation.
//

import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import QuartzCore

// MARK: - Menu Model

struct LCGlassMenuAction: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    var isDestructive: Bool = false
    var isSeparatorBefore: Bool = false
    let handler: () -> Void
}

struct LCPresentedGlassMenu: Identifiable {
    let id: String
    let sourceRect: CGRect
    let cornerRadius: CGFloat
    let isWidget: Bool
    let preview: AnyView
    let actions: [LCGlassMenuAction]
}

// MARK: - Precision Tap + Long-Press Recognizer (Fixes Early-Release Accidental Launch)

/// Transparent UIKit overlay that separates crisp taps, early-released holds,
/// full long-press pop-ups, and page/scroll swipes with zero gesture conflict:
/// - Quick tap (<= 0.22s, drift < 10pt) -> calls `onTap()`.
/// - Early-released hold (0.22s ..< 0.35s) -> bounces back silently, NEVER launches app.
/// - Full hold (>= 0.35s, drift < 10pt) -> triggers haptic + calls `onLongPress(globalRect)`.
/// - Movement >= 10pt -> immediately yields to enclosing TabView(.page) / ScrollView.
struct LCTilePressOverlay: UIViewRepresentable {
    let isEnabled: Bool
    let onPressingChanged: (Bool) -> Void
    let onTap: () -> Void
    let onLongPress: (CGRect) -> Void

    func makeUIView(context: Context) -> PressHostView {
        let view = PressHostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = isEnabled
        view.updateCallbacks(
            isEnabled: isEnabled,
            onPressingChanged: onPressingChanged,
            onTap: onTap,
            onLongPress: onLongPress
        )
        return view
    }

    func updateUIView(_ uiView: PressHostView, context: Context) {
        uiView.isUserInteractionEnabled = isEnabled
        uiView.updateCallbacks(
            isEnabled: isEnabled,
            onPressingChanged: onPressingChanged,
            onTap: onTap,
            onLongPress: onLongPress
        )
    }

    final class PressHostView: UIView {
        private let recognizer = TimingPressRecognizer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            addGestureRecognizer(recognizer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func updateCallbacks(
            isEnabled: Bool,
            onPressingChanged: @escaping (Bool) -> Void,
            onTap: @escaping () -> Void,
            onLongPress: @escaping (CGRect) -> Void
        ) {
            recognizer.isEnabled = isEnabled
            recognizer.onPressingChanged = onPressingChanged
            recognizer.onTap = onTap
            recognizer.onLongPress = onLongPress
            if !isEnabled {
                recognizer.cancelPendingWork()
            }
        }
    }

    private final class TimingPressRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        var onPressingChanged: ((Bool) -> Void)?
        var onTap: (() -> Void)?
        var onLongPress: ((CGRect) -> Void)?

        private let maxTapDuration: CFTimeInterval = 0.22
        private let longPressDuration: TimeInterval = 0.35
        private let pressFeedbackDelay: TimeInterval = 0.06
        private let maxDrift: CGFloat = 10.0

        private var beganTime: CFTimeInterval = 0
        private var beganWindowPoint: CGPoint = .zero
        private var didMove = false
        private var didTriggerLongPress = false
        private var isShowingPressFeedback = false
        private var feedbackWork: DispatchWorkItem?
        private var longPressWork: DispatchWorkItem?

        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        func cancelPendingWork() {
            feedbackWork?.cancel()
            feedbackWork = nil
            longPressWork?.cancel()
            longPressWork = nil
            if isShowingPressFeedback {
                isShowingPressFeedback = false
                DispatchQueue.main.async { [weak self] in
                    self?.onPressingChanged?(false)
                }
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            guard touches.count == 1, let touch = touches.first, let view = self.view else {
                state = .failed
                return
            }

            cancelPendingWork()
            beganTime = CACurrentMediaTime()
            beganWindowPoint = touch.location(in: view.window)
            didMove = false
            didTriggerLongPress = false

            let fb = DispatchWorkItem { [weak self] in
                guard let self, !self.didMove, !self.didTriggerLongPress else { return }
                self.isShowingPressFeedback = true
                self.onPressingChanged?(true)
            }
            feedbackWork = fb
            DispatchQueue.main.asyncAfter(deadline: .now() + pressFeedbackDelay, execute: fb)

            let lp = DispatchWorkItem { [weak self] in
                guard let self, !self.didMove, let hostView = self.view else { return }
                self.didTriggerLongPress = true
                self.feedbackWork?.cancel()
                self.feedbackWork = nil
                if self.isShowingPressFeedback {
                    self.isShowingPressFeedback = false
                    self.onPressingChanged?(false)
                }
                let globalRect = hostView.convert(hostView.bounds, to: nil)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.state = .ended
                self.onLongPress?(globalRect)
            }
            longPressWork = lp
            DispatchQueue.main.asyncAfter(deadline: .now() + longPressDuration, execute: lp)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesMoved(touches, with: event)
            guard !didTriggerLongPress, let touch = touches.first, let view = self.view else { return }
            let pt = touch.location(in: view.window)
            let dist = hypot(pt.x - beganWindowPoint.x, pt.y - beganWindowPoint.y)
            if dist > maxDrift {
                didMove = true
                cancelPendingWork()
                state = .failed
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesEnded(touches, with: event)
            let elapsed = CACurrentMediaTime() - beganTime
            let triggered = didTriggerLongPress
            let moved = didMove
            cancelPendingWork()
            state = .failed

            // Only launch/open on a genuine crisp tap (<= 0.22s with minimal drift).
            // Releasing a long-press early (0.22s ..< 0.35s) intentionally does nothing!
            if !triggered && !moved && elapsed <= maxTapDuration {
                DispatchQueue.main.async { [weak self] in
                    self?.onTap?()
                }
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesCancelled(touches, with: event)
            didMove = true
            cancelPendingWork()
            state = .failed
        }

        override func reset() {
            super.reset()
            cancelPendingWork()
            didMove = false
            didTriggerLongPress = false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Always allow TabView(.page) / ScrollView pan gestures to run freely.
            return !didTriggerLongPress
        }
    }
}

// MARK: - Interactive Tile Wrapper (Subtle Press-Down Scale + Early-Release Guard)

struct LCTileInteractiveWrapper<Content: View>: View {
    let isEditing: Bool
    let onTap: () -> Void
    let onLongPress: (CGRect) -> Void
    @ViewBuilder let content: () -> Content

    @State private var isPressing = false

    var body: some View {
        content()
            .scaleEffect(isPressing && !isEditing ? 0.91 : 1.0)
            .brightness(isPressing && !isEditing ? -0.04 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isPressing)
            .overlay {
                LCTilePressOverlay(
                    isEnabled: !isEditing,
                    onPressingChanged: { pressing in
                        isPressing = pressing
                    },
                    onTap: onTap,
                    onLongPress: onLongPress
                )
            }
    }
}

// MARK: - iOS Liquid Glass Pop-up Menu Overlay

struct LCLiquidGlassMenuOverlay: View {
    let menu: LCPresentedGlassMenu
    let onDismiss: () -> Void

    @State private var appeared = false

    private func dismissAnimated(then completion: (() -> Void)? = nil) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            appeared = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            onDismiss()
            completion?()
        }
    }

    var body: some View {
        GeometryReader { geo in
            let rootGlobal = geo.frame(in: .global)
            let screenW = geo.size.width
            let screenH = geo.size.height
            let safeTop = geo.safeAreaInsets.top
            let safeBottom = geo.safeAreaInsets.bottom

            let localRect = CGRect(
                x: menu.sourceRect.minX - rootGlobal.minX,
                y: menu.sourceRect.minY - rootGlobal.minY,
                width: max(44, menu.sourceRect.width),
                height: max(44, menu.sourceRect.height)
            )

            let menuWidth: CGFloat = min(254, max(210, screenW - 32))
            let rowEstimatedH: CGFloat = 45
            let maxCardH: CGFloat = min(screenH - safeTop - safeBottom - 36, 420)
            let estimatedCardH: CGFloat = min(maxCardH, CGFloat(menu.actions.count) * rowEstimatedH + 20)

            let gap: CGFloat = 12
            let availBelow = max(0, (screenH - safeBottom - 10) - (localRect.maxY + gap))
            let availAbove = max(0, (localRect.minY - gap) - (safeTop + 10))
            let placeBelow = (availBelow >= estimatedCardH) || (availBelow >= availAbove)

            let rawMenuX: CGFloat = localRect.midX < screenW * 0.5
                ? localRect.minX
                : (localRect.maxX - menuWidth)
            let menuX = min(max(14, rawMenuX), max(14, screenW - menuWidth - 14))

            let isLeadingAligned = (menuX + menuWidth * 0.5) >= localRect.midX
            let morphAnchor: UnitPoint = {
                switch (placeBelow, isLeadingAligned) {
                case (true, true): return .topLeading
                case (true, false): return .topTrailing
                case (false, true): return .bottomLeading
                case (false, false): return .bottomTrailing
                }
            }()

            let cardSlotHeight = max(160, min(maxCardH, placeBelow ? availBelow : availAbove))
            let slotTopY: CGFloat = placeBelow
                ? min(localRect.maxY + gap, max(safeTop + 10, screenH - safeBottom - 10 - cardSlotHeight))
                : max(safeTop + 10, (localRect.minY - gap) - cardSlotHeight)

            ZStack(alignment: .topLeading) {
                // Soft Liquid Glass dimmed backdrop
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(appeared ? 0.58 : 0)
                    .overlay(Color.black.opacity(appeared ? 0.30 : 0))
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissAnimated()
                    }

                // Elevated source icon / folder / widget floating sharply above blur
                menu.preview
                    .frame(width: localRect.width, height: localRect.height)
                    .allowsHitTesting(false)
                    .scaleEffect(appeared ? (menu.isWidget ? 1.03 : 1.09) : 0.94)
                    .shadow(color: .black.opacity(appeared ? 0.45 : 0), radius: 22, y: 10)
                    .position(x: localRect.midX, y: localRect.midY)
                    .opacity(appeared ? 1 : 0.65)

                // Dark Liquid Glass Pop-up Menu Card (exact top/bottom hugging to icon)
                VStack(spacing: 0) {
                    if !placeBelow {
                        Spacer(minLength: 0)
                    }
                    glassMenuCard(maxHeight: cardSlotHeight)
                        .frame(width: menuWidth)
                        .scaleEffect(appeared ? 1.0 : 0.54, anchor: morphAnchor)
                        .opacity(appeared ? 1.0 : 0.0)
                        .blur(radius: appeared ? 0 : 5)
                    if placeBelow {
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: menuWidth, height: cardSlotHeight)
                .offset(x: menuX, y: slotTopY)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.spring(response: 0.33, dampingFraction: 0.78)) {
                appeared = true
            }
        }
    }

    private func glassMenuCard(maxHeight: CGFloat) -> some View {
        let corner: CGFloat = 28
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                ForEach(menu.actions) { action in
                    if action.isSeparatorBefore {
                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 0.6)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 4)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dismissAnimated {
                            action.handler()
                        }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: action.systemImage)
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 24, alignment: .center)
                                .foregroundColor(action.isDestructive
                                    ? Color(red: 1.0, green: 69/255, blue: 58/255)
                                    : Color.white.opacity(0.96))

                            Text(action.title)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(action.isDestructive
                                    ? Color(red: 1.0, green: 69/255, blue: 58/255)
                                    : Color.white.opacity(0.96))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(LCGlassMenuRowButtonStyle())
                }
            }
            .padding(.vertical, 9)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: maxHeight)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 14/255, green: 20/255, blue: 34/255).opacity(0.70),
                                Color(red: 9/255, green: 13/255, blue: 24/255).opacity(0.80)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.11), Color.clear],
                            center: .topLeading,
                            startRadius: 4,
                            endRadius: 190
                        )
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.36),
                            Color.white.opacity(0.12),
                            Color.white.opacity(0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        }
        .shadow(color: .black.opacity(0.46), radius: 30, y: 14)
    }
}

private struct LCGlassMenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.14 : 0))
                    .padding(.horizontal, 6)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
