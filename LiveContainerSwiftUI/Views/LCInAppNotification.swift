//
//  LCInAppNotification.swift
//  LiveContainerSwiftUI
//
//  iOS 18-style In-App Notification Banner System:
//  - Slides down from top with frosted glass styling (no OS push entitlements required)
//  - Shows app icon or SF Symbol, title, short body, and timestamp
//  - Stacks multiple simultaneous notifications cleanly without overlapping
//  - Auto-dismisses after ~4.5s, supports manual X button & swipe-up dismiss
//  - Triggers light haptic feedback on arrival and runs optional onClick callback
//

import SwiftUI
import UIKit

struct LCInAppNotificationItem: Identifiable {
    let id: UUID = UUID()
    let title: String
    let body: String
    let icon: UIImage?
    let systemIcon: String
    let accentColor: Color
    let createdAt: Date = Date()
    let duration: TimeInterval
    let onClick: (() -> Void)?
}

final class LCNotificationCenter: ObservableObject {
    static let shared = LCNotificationCenter()

    @Published var items: [LCInAppNotificationItem] = []

    private var dismissTasks: [UUID: DispatchWorkItem] = [:]

    private init() {}

    func notify(
        title: String,
        body: String,
        icon: UIImage? = nil,
        systemIcon: String = "bell.badge.fill",
        accent: Color = .blue,
        duration: TimeInterval = 4.5,
        onClick: (() -> Void)? = nil
    ) {
        DispatchQueue.main.async {
            let item = LCInAppNotificationItem(
                title: title,
                body: body,
                icon: icon,
                systemIcon: systemIcon,
                accentColor: accent,
                duration: duration,
                onClick: onClick
            )

            // Haptic feedback when notification arrives
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            generator.notificationOccurred(.success)

            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                self.items.insert(item, at: 0)
                if self.items.count > 4 {
                    let removed = self.items.removeLast()
                    self.dismissTasks[removed.id]?.cancel()
                    self.dismissTasks.removeValue(forKey: removed.id)
                }
            }

            let work = DispatchWorkItem { [weak self] in
                self?.dismiss(id: item.id)
            }
            self.dismissTasks[item.id] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    func dismiss(id: UUID) {
        DispatchQueue.main.async {
            self.dismissTasks[id]?.cancel()
            self.dismissTasks.removeValue(forKey: id)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) {
                self.items.removeAll { $0.id == id }
            }
        }
    }

    func dismissAll() {
        DispatchQueue.main.async {
            self.dismissTasks.values.forEach { $0.cancel() }
            self.dismissTasks.removeAll()
            withAnimation(.easeOut(duration: 0.2)) {
                self.items.removeAll()
            }
        }
    }

    func triggerDemoSingle() {
        notify(
            title: "LiveContainer",
            body: lcUI("notif_demo_single_body"),
            systemIcon: "sparkles",
            accent: .blue
        )
    }

    func triggerDemoStack() {
        let samples: [(String, String, String, Color)] = [
            ("LiveContainer", lcUI("notif_demo_1"), "arrow.down.circle.fill", .green),
            (lcUI("app_library"), lcUI("notif_demo_2"), "square.grid.2x2.fill", .indigo),
            ("Multitask Pop-up", lcUI("notif_demo_3"), "macwindow.on.rectangle", .orange)
        ]
        for (idx, sample) in samples.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.45) {
                self.notify(
                    title: sample.0,
                    body: sample.1,
                    systemIcon: sample.2,
                    accent: sample.3
                )
            }
        }
    }
}

/// Global one-line helper to trigger an iOS-style in-app notification banner from anywhere.
func lcNotify(
    title: String,
    body: String,
    icon: UIImage? = nil,
    systemIcon: String = "bell.badge.fill",
    accent: Color = .blue,
    duration: TimeInterval = 4.5,
    onClick: (() -> Void)? = nil
) {
    LCNotificationCenter.shared.notify(
        title: title,
        body: body,
        icon: icon,
        systemIcon: systemIcon,
        accent: accent,
        duration: duration,
        onClick: onClick
    )
}

// MARK: - Top Notification Stack Overlay

struct LCInAppNotificationOverlay: View {
    @ObservedObject private var center = LCNotificationCenter.shared

    var body: some View {
        VStack(spacing: 8) {
            ForEach(center.items) { item in
                LCNotificationBannerCard(item: item) {
                    center.dismiss(id: item.id)
                }
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.94)),
                        removal: .move(edge: .top).combined(with: .opacity)
                    )
                )
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .zIndex(999)
    }
}

private struct LCNotificationBannerCard: View {
    let item: LCInAppNotificationItem
    var onDismiss: () -> Void

    @State private var dragOffsetY: CGFloat = 0

    private var timeLabel: String {
        let elapsed = Date().timeIntervalSince(item.createdAt)
        if elapsed < 45 {
            return lcUI("now_label")
        }
        return item.createdAt.formatted(.dateTime.hour().minute())
    }

    var body: some View {
        HStack(spacing: 12) {
            // App Icon or SF Symbol badge
            if let img = item.icon {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [item.accentColor, item.accentColor.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: item.systemIcon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                }
                .frame(width: 40, height: 40)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(timeLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Text(item.body)
                    .font(.system(size: 13))
                    .foregroundColor(.primary.opacity(0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.26), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.24), radius: 16, y: 6)
        .offset(y: min(0, dragOffsetY))
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            item.onClick?()
            onDismiss()
        }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    if value.translation.height < 0 {
                        dragOffsetY = value.translation.height
                    }
                }
                .onEnded { value in
                    if value.translation.height < -24 {
                        onDismiss()
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            dragOffsetY = 0
                        }
                    }
                }
        )
    }
}
