//
//  LCSplitScreenGrid.swift
//  LiveContainerSwiftUI
//
//  Signature AltContainer Split-Screen Grid & Liquid Glass Card App Switcher:
//  - Drag any app icon out of the "đh" navigation dock onto the screen to reveal
//    glowing Liquid Glass grid cells (2 Vertical, 2 Horizontal, 3 Split, 4 Grid).
//  - Dropping onto a cell immediately resizes & snaps the running window (or
//    launches the app in Multitask mode and snaps it straight into that cell).
//  - Includes a Liquid Glass Card App Switcher (tap to focus, swipe up to close,
//    or one-tap Tile All into the selected grid).
//

import SwiftUI
import UIKit

@available(iOS 16.0, *)
enum LCSplitGridLayout: String, CaseIterable, Identifiable {
    case twoVertical
    case twoHorizontal
    case threeSplit
    case fourGrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .twoVertical: return lcUI("split_2v")
        case .twoHorizontal: return lcUI("split_2h")
        case .threeSplit: return lcUI("split_3")
        case .fourGrid: return lcUI("split_4")
        }
    }

    var symbol: String {
        switch self {
        case .twoVertical: return "rectangle.split.1x2"
        case .twoHorizontal: return "rectangle.split.2x1"
        case .threeSplit: return "rectangle.split.3x1"
        case .fourGrid: return "square.grid.2x2"
        }
    }

    /// Computes exact non-overlapping cell frames inside the safe area for the given screen bounds.
    func cellRects(in bounds: CGRect, safeArea: UIEdgeInsets) -> [CGRect] {
        let gap: CGFloat = 8
        let padL = max(safeArea.left, 8)
        let padR = max(safeArea.right, 8)
        let padT = max(safeArea.top + 6, 18)
        let padB = max(safeArea.bottom + 6, 18)
        let area = CGRect(
            x: padL,
            y: padT,
            width: max(120, bounds.width - padL - padR),
            height: max(160, bounds.height - padT - padB)
        )
        let isLandscape = bounds.width > bounds.height

        switch self {
        case .twoVertical:
            let h = (area.height - gap) / 2
            return [
                CGRect(x: area.minX, y: area.minY, width: area.width, height: h),
                CGRect(x: area.minX, y: area.minY + h + gap, width: area.width, height: h)
            ]
        case .twoHorizontal:
            let w = (area.width - gap) / 2
            return [
                CGRect(x: area.minX, y: area.minY, width: w, height: area.height),
                CGRect(x: area.minX + w + gap, y: area.minY, width: w, height: area.height)
            ]
        case .threeSplit:
            if isLandscape {
                let leftW = (area.width - gap) * 0.52
                let rightW = area.width - gap - leftW
                let rightH = (area.height - gap) / 2
                return [
                    CGRect(x: area.minX, y: area.minY, width: leftW, height: area.height),
                    CGRect(x: area.minX + leftW + gap, y: area.minY, width: rightW, height: rightH),
                    CGRect(x: area.minX + leftW + gap, y: area.minY + rightH + gap, width: rightW, height: rightH)
                ]
            } else {
                let topH = (area.height - gap) * 0.50
                let botH = area.height - gap - topH
                let botW = (area.width - gap) / 2
                return [
                    CGRect(x: area.minX, y: area.minY, width: area.width, height: topH),
                    CGRect(x: area.minX, y: area.minY + topH + gap, width: botW, height: botH),
                    CGRect(x: area.minX + botW + gap, y: area.minY + topH + gap, width: botW, height: botH)
                ]
            }
        case .fourGrid:
            let w = (area.width - gap) / 2
            let h = (area.height - gap) / 2
            return [
                CGRect(x: area.minX, y: area.minY, width: w, height: h),
                CGRect(x: area.minX + w + gap, y: area.minY, width: w, height: h),
                CGRect(x: area.minX, y: area.minY + h + gap, width: w, height: h),
                CGRect(x: area.minX + w + gap, y: area.minY + h + gap, width: w, height: h)
            ]
        }
    }
}

// MARK: - Split-Screen Grid Drag-and-Drop Overlay Manager

@available(iOS 16.0, *)
final class LCSplitScreenGridManager: ObservableObject {
    static let shared = LCSplitScreenGridManager()

    private let layoutKey = "LCSplitScreenGridLayout_v1"

    @Published var isShowingGrid = false
    @Published var layout: LCSplitGridLayout = .twoVertical {
        didSet {
            LCUtils.appGroupUserDefault.set(layout.rawValue, forKey: layoutKey)
        }
    }
    @Published var dragPoint: CGPoint = .zero
    @Published var hoveredCellIndex: Int? = nil
    @Published var draggedAppName: String = ""
    @Published var draggedAppIcon: UIImage? = nil

    private var overlayHosting: UIHostingController<AnyView>?
    private var pendingSnapRect: CGRect? = nil
    private var pendingSnapAt: Date = .distantPast

    private init() {
        if let raw = LCUtils.appGroupUserDefault.string(forKey: layoutKey),
           let saved = LCSplitGridLayout(rawValue: raw) {
            layout = saved
        }
    }

    func cycleLayout() {
        let all = LCSplitGridLayout.allCases
        if let idx = all.firstIndex(of: layout) {
            layout = all[(idx + 1) % all.count]
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func beginDrag(appName: String, icon: UIImage?, at globalPoint: CGPoint) {
        guard let window = MultitaskDockManager.shared.keyWindow else { return }
        draggedAppName = appName
        draggedAppIcon = icon
        dragPoint = globalPoint
        hoveredCellIndex = cellIndex(at: globalPoint, in: window)

        if overlayHosting == nil {
            let view = AnyView(LCSplitScreenGridOverlayView().environmentObject(self))
            let hc = UIHostingController(rootView: view)
            hc.view.backgroundColor = .clear
            hc.view.isUserInteractionEnabled = false
            hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlayHosting = hc
        }

        if let overlayView = overlayHosting?.view {
            overlayView.frame = window.bounds
            if overlayView.superview !== window {
                window.addSubview(overlayView)
            }
            if let dockView = MultitaskDockManager.shared.hostingController?.view, dockView.superview === window {
                window.insertSubview(overlayView, belowSubview: dockView)
            } else {
                window.bringSubviewToFront(overlayView)
            }
        }

        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            isShowingGrid = true
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func updateDrag(to globalPoint: CGPoint) {
        guard isShowingGrid, let window = MultitaskDockManager.shared.keyWindow else { return }
        dragPoint = globalPoint
        let nextIndex = cellIndex(at: globalPoint, in: window)
        if nextIndex != hoveredCellIndex {
            hoveredCellIndex = nextIndex
            if nextIndex != nil {
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }

    /// Completes the drag and returns the target cell frame (if dropped over a valid cell).
    @discardableResult
    func endDrag(at globalPoint: CGPoint) -> CGRect? {
        guard isShowingGrid, let window = MultitaskDockManager.shared.keyWindow else {
            dismissOverlay()
            return nil
        }
        let rects = layout.cellRects(in: window.bounds, safeArea: window.safeAreaInsets)
        let idx = cellIndex(at: globalPoint, in: window)
        let chosenRect = idx.flatMap { $0 < rects.count ? rects[$0] : nil }
        dismissOverlay()
        return chosenRect
    }

    func cancelDrag() {
        dismissOverlay()
    }

    private func dismissOverlay() {
        withAnimation(.easeOut(duration: 0.2)) {
            isShowingGrid = false
            hoveredCellIndex = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self, !self.isShowingGrid else { return }
            self.overlayHosting?.view.removeFromSuperview()
        }
    }

    func registerPendingSnap(rect: CGRect) {
        pendingSnapRect = rect
        pendingSnapAt = Date()
    }

    func consumePendingSnapRectIfFresh() -> CGRect? {
        guard let rect = pendingSnapRect, Date().timeIntervalSince(pendingSnapAt) < 12.0 else {
            pendingSnapRect = nil
            return nil
        }
        pendingSnapRect = nil
        return rect
    }

    func snapWindow(_ view: UIView, to rect: CGRect) {
        if let vc = view._viewDelegate() as? DecoratedAppSceneViewController {
            vc.snap(toFrame: rect)
            MultitaskDockManager.shared.refreshActiveStates()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    /// Neatly tiles all currently running multitask windows into the active grid layout.
    func tileAllRunningWindows() {
        guard let window = MultitaskDockManager.shared.keyWindow else { return }
        let dock = MultitaskDockManager.shared
        let runningViews = dock.apps.compactMap(\.view)
        guard !runningViews.isEmpty else { return }
        let rects = layout.cellRects(in: window.bounds, safeArea: window.safeAreaInsets)
        for (idx, view) in runningViews.prefix(rects.count).enumerated() {
            if let vc = view._viewDelegate() as? DecoratedAppSceneViewController {
                vc.snap(toFrame: rects[idx])
            }
        }
        dock.refreshActiveStates()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func cellIndex(at point: CGPoint, in window: UIWindow) -> Int? {
        let rects = layout.cellRects(in: window.bounds, safeArea: window.safeAreaInsets)
        for (idx, r) in rects.enumerated() {
            if r.contains(point) {
                return idx
            }
        }
        return nil
    }
}

@available(iOS 16.0, *)
private struct LCSplitScreenGridOverlayView: View {
    @EnvironmentObject var gridManager: LCSplitScreenGridManager
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    var body: some View {
        GeometryReader { geo in
            let safe = MultitaskDockManager.shared.safeAreaInsets
            let rects = gridManager.layout.cellRects(in: CGRect(origin: .zero, size: geo.size), safeArea: safe)

            ZStack(alignment: .topLeading) {
                // Soft backdrop
                Color.black.opacity(gridManager.isShowingGrid ? 0.34 : 0)
                    .ignoresSafeArea()

                // Grid Drop Zones
                ForEach(Array(rects.enumerated()), id: \.offset) { idx, rect in
                    let isHovered = (gridManager.hoveredCellIndex == idx)
                    ZStack {
                        VStack(spacing: 8) {
                            Image(systemName: isHovered ? "arrow.down.app.fill" : "plus.rectangle.on.rectangle")
                                .font(.system(size: isHovered ? 30 : 22, weight: .semibold))
                                .foregroundColor(isHovered ? .white : .white.opacity(0.68))

                            Text(isHovered ? lcUI("split_drop_here") : "\(idx + 1)")
                                .font(.system(size: isHovered ? 14 : 15, weight: .bold, design: .rounded))
                                .foregroundColor(isHovered ? .white : .white.opacity(0.70))
                        }
                    }
                    .frame(width: rect.width, height: rect.height)
                    .lcLiquidGlass(
                        cornerRadius: 24,
                        variant: isHovered ? .tinted : .clear,
                        interactive: false,
                        accentGlow: isHovered,
                        shadowRadius: isHovered ? 20 : 8
                    )
                    .scaleEffect(isHovered ? 0.985 : 0.96)
                    .position(x: rect.midX, y: rect.midY)
                    .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
                }

                // Floating ghost icon tracking the finger
                if gridManager.isShowingGrid {
                    VStack(spacing: 4) {
                        if let uiImg = gridManager.draggedAppIcon {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(accentColor.opacity(0.85), lineWidth: 1.5)
                                }
                                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                        }
                        if !gridManager.draggedAppName.isEmpty {
                            Text(gridManager.draggedAppName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .lcLiquidGlassCapsule(variant: .regular, interactive: false)
                        }
                    }
                    .position(x: gridManager.dragPoint.x, y: gridManager.dragPoint.y - 26)
                }
            }
            .opacity(gridManager.isShowingGrid ? 1 : 0)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Liquid Glass Card App Switcher (Swipe-Up to Close + Tile All)

@available(iOS 16.0, *)
final class LCCardAppSwitcherManager: ObservableObject {
    static let shared = LCCardAppSwitcherManager()

    @Published var isPresented = false
    private var hostingController: UIHostingController<AnyView>?

    private init() {}

    func toggle() {
        if isPresented {
            dismiss()
        } else {
            present()
        }
    }

    func present() {
        guard let window = MultitaskDockManager.shared.keyWindow else { return }
        MultitaskDockManager.shared.setDockCollapsed(true)

        if hostingController == nil {
            let root = AnyView(
                LCCardAppSwitcherOverlay()
                    .environmentObject(self)
                    .environmentObject(MultitaskDockManager.shared)
                    .environmentObject(LCSplitScreenGridManager.shared)
            )
            let hc = UIHostingController(rootView: root)
            hc.view.backgroundColor = .clear
            hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            hostingController = hc
        }

        if let view = hostingController?.view {
            view.frame = window.bounds
            if view.superview !== window {
                window.addSubview(view)
            }
            window.bringSubviewToFront(view)
        }

        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            isPresented = true
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func dismiss() {
        withAnimation(.easeOut(duration: 0.22)) {
            isPresented = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            guard let self, !self.isPresented else { return }
            self.hostingController?.view.removeFromSuperview()
        }
    }
}

@available(iOS 16.0, *)
private struct LCCardAppSwitcherOverlay: View {
    @EnvironmentObject var switcher: LCCardAppSwitcherManager
    @EnvironmentObject var dockManager: MultitaskDockManager
    @EnvironmentObject var gridManager: LCSplitScreenGridManager
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(switcher.isPresented ? 0.72 : 0)
                .overlay(Color.black.opacity(switcher.isPresented ? 0.38 : 0))
                .ignoresSafeArea()
                .onTapGesture {
                    switcher.dismiss()
                }

            VStack(spacing: 18) {
                // Header + Grid Preset Picker
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lcUI("switcher_title"))
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        Text(lcUI("switcher_swipe_close"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    Spacer()
                    Button {
                        switcher.dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .lcLiquidGlassCapsule(variant: .regular, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22)
                .padding(.top, 56)

                // Grid layout chips + Tile All action
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LCSplitGridLayout.allCases) { preset in
                            let selected = gridManager.layout == preset
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                gridManager.layout = preset
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: preset.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(preset.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .lcLiquidGlassCapsule(
                                    variant: selected ? .tinted : .clear,
                                    interactive: true,
                                    accentGlow: selected
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if !dockManager.apps.isEmpty {
                            Button {
                                switcher.dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                                    gridManager.tileAllRunningWindows()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "rectangle.grid.2x2.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(lcUI("split_tile_all"))
                                        .font(.system(size: 12.5, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 13)
                                .frame(height: 32)
                                .lcLiquidGlassCapsule(variant: .tinted, interactive: true, accentGlow: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 22)
                }

                Spacer(minLength: 10)

                if dockManager.apps.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 40, weight: .light))
                            .foregroundColor(.white.opacity(0.6))
                        Text(lcUI("switcher_empty"))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                        Text(lcUI("split_grid_hint"))
                            .font(.system(size: 12.5))
                            .foregroundColor(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .padding(28)
                    .lcLiquidGlass(cornerRadius: 26, variant: .regular, interactive: false)
                    .padding(.horizontal, 28)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(dockManager.apps) { app in
                                SwitcherAppCard(
                                    app: app,
                                    isActive: dockManager.isAppActive(app),
                                    accentColor: accentColor,
                                    onFocus: {
                                        switcher.dismiss()
                                        let _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: nil)
                                        dockManager.refreshActiveStates()
                                    },
                                    onClose: {
                                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                        dockManager.closeMultitaskWindow(uuid: app.appUUID)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 16)
                    }
                }

                Spacer(minLength: 24)
            }
            .scaleEffect(switcher.isPresented ? 1.0 : 0.94)
            .opacity(switcher.isPresented ? 1.0 : 0.0)
        }
    }
}

@available(iOS 16.0, *)
private struct SwitcherAppCard: View {
    let app: DockAppModel
    let isActive: Bool
    let accentColor: Color
    let onFocus: () -> Void
    let onClose: () -> Void

    @State private var dragY: CGFloat = 0

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                if let uiImg = app.appInfo?.iconIsDarkIcon(false) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accentColor.opacity(0.4))
                        .frame(width: 34, height: 34)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(app.appName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isActive ? Color(red: 48/255, green: 209/255, blue: 88/255) : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(isActive ? "Active" : "Minimized")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                Spacer(minLength: 0)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.24), Color.black.opacity(0.32)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                if let uiImg = app.appInfo?.iconIsDarkIcon(false) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 82, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                }
            }
            .frame(width: 196, height: 264)
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
            }

            Button(role: .destructive, action: onClose) {
                HStack(spacing: 5) {
                    Image(systemName: "xmark.circle.fill")
                    Text(lcUI("close_popup"))
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Color(red: 1.0, green: 85/255, blue: 75/255))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 224)
        .lcLiquidGlass(cornerRadius: 28, variant: .regular, interactive: true, accentGlow: isActive)
        .offset(y: dragY)
        .opacity(max(0.2, 1.0 - Double(max(0, -dragY)) / 240.0))
        .onTapGesture {
            onFocus()
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    if value.translation.height < 0 {
                        dragY = value.translation.height
                    }
                }
                .onEnded { value in
                    if value.translation.height < -95 {
                        withAnimation(.easeOut(duration: 0.18)) {
                            dragY = -320
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                            onClose()
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            dragY = 0
                        }
                    }
                }
        )
    }
}
