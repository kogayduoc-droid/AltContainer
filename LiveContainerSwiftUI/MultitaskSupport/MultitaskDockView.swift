//
//  MultitaskDockView.swift
//  LiveContainer
//
//  Created by boa-z on 2025/6/28.
//

import Foundation
import SwiftUI
import UIKit
import Combine

// MARK: - App Info Provider
class AppInfoProvider {
    
    static let shared = AppInfoProvider()
    
    private var infoCacheByUUID = [String: LCAppInfo]()
    private var infoCacheByName = [String: LCAppInfo]()
    private let cacheQueue = DispatchQueue(label: "com.livecontainer.appinfoprovider.cachequeue", attributes: .concurrent)
    
    private init() {}
    
    public func findAppInfo(appName: String, dataUUID: String) -> LCAppInfo? {
        if let appInfo = findAppInfoFromSharedModel(appName: appName, dataUUID: dataUUID) {
            return appInfo
        }
        if let appInfo = findAppInfo(byUUID: dataUUID) {
            return appInfo
        }
        return findAppInfo(byName: appName)
    }
    
    public func findAppInfo(byUUID dataUUID: String) -> LCAppInfo? {
        if let cachedInfo = cacheQueue.sync(execute: { infoCacheByUUID[dataUUID] }) {
            return cachedInfo
        }
        
        guard let appGroupPath = LCSharedUtils.appGroupPath()?.path else { return nil }
        
        let searchPaths = [
            "\(appGroupPath)/LiveContainer/Data/Application/\(dataUUID)/LCAppInfo.plist",
            "\(appGroupPath)/Containers/\(dataUUID)/LCAppInfo.plist",
            "\(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "")/Data/Application/\(dataUUID)/LCAppInfo.plist"
        ]
        
        for path in searchPaths {
            if FileManager.default.fileExists(atPath: path),
               let appInfoDict = NSDictionary(contentsOfFile: path),
               let bundlePath = appInfoDict["bundlePath"] as? String,
               let appInfo = LCAppInfo(bundlePath: bundlePath) {
                
                cacheQueue.async(flags: .barrier) { self.infoCacheByUUID[dataUUID] = appInfo }
                return appInfo
            }
        }
        return nil
    }

    public func findAppInfo(byName appName: String) -> LCAppInfo? {
        if let cachedInfo = cacheQueue.sync(execute: { infoCacheByName[appName] }) {
            return cachedInfo
        }

        var searchPaths: [String] = []
        if let appGroupPath = LCSharedUtils.appGroupPath()?.path {
            searchPaths.append("\(appGroupPath)/LiveContainer/Applications")
        }
        if let docPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path {
            searchPaths.append("\(docPath)/Applications")
        }

        for appsPath in searchPaths {
            guard let appDirs = try? FileManager.default.contentsOfDirectory(atPath: appsPath) else { continue }
            
            for appDir in appDirs where appDir.hasSuffix(".app") {
                if let appInfo = LCAppInfo(bundlePath: "\(appsPath)/\(appDir)"), appInfo.displayName() == appName {
                    cacheQueue.async(flags: .barrier) { self.infoCacheByName[appName] = appInfo }
                    return appInfo
                }
            }
        }
        return nil
    }

    private func findAppInfoFromSharedModel(appName: String, dataUUID: String) -> LCAppInfo? {
        let allApps = DataManager.shared.model.apps + DataManager.shared.model.hiddenApps
        
        for appModel in allApps {
            if appModel.appInfo.containers.contains(where: { $0.folderName == dataUUID }) {
                return appModel.appInfo
            }
        }
        
        for appModel in allApps {
            if appModel.appInfo.displayName() == appName {
                return appModel.appInfo
            }
        }
        return nil
    }
    
    public func clearCache() {
        cacheQueue.async(flags: .barrier) {
            self.infoCacheByUUID.removeAll()
            self.infoCacheByName.removeAll()
        }
    }
}

// MARK: - App Model for Dock
@objc class DockAppModel: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    @objc let appName: String
    @objc let appUUID: String
    let appInfo: LCAppInfo?
    let view: UIView?
    
    @objc init(appName: String, appUUID: String, appInfo: LCAppInfo? = nil, view: UIView?) {
        self.appName = appName
        self.appUUID = appUUID
        self.appInfo = appInfo
        self.view = view
        super.init()
    }
}

// MARK: - MultitaskDockView Manager

extension Notification.Name {
    /// Quick-action requests posted by the side dock (handled by SpringBoard).
    static let lcQuickBarAction = Notification.Name("LCQuickBarAction")
    /// Posted whenever multitask window visibility may have changed.
    static let lcMultitaskWindowsVisibilityChanged = Notification.Name("LCMultitaskWindowsVisibilityChanged")
}

/// Keeps the iPhone Home Screen upright (so individual app icons rotate with
/// the phone instead of flipping the entire page) while allowing any running
/// guest app window — and iPads — to rotate freely.
enum LCHostOrientationLock {
    static var isLocked: Bool { false }
    static var lockedOrientation: UIInterfaceOrientation? { nil }
    static var lockedDeviceOrientation: UIDeviceOrientation? { nil }
    static var orientationMask: UIInterfaceOrientationMask { .allButUpsideDown }

    @discardableResult
    static func toggle() -> Bool { false }
    static func apply() {
        guard #available(iOS 16.0, *) else { return }
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes {
                guard let ws = scene as? UIWindowScene else { continue }
                for window in ws.windows {
                    window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
        }
    }
    static func enforce() {}

    static func install() {
        LCUtils.appGroupUserDefault.set(false, forKey: "LCiOS18RotationLockEnabled")
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            forName: .lcMultitaskWindowsVisibilityChanged,
            object: nil,
            queue: .main
        ) { _ in
            Self.apply()
        }
    }
}

@available(iOS 16.0, *)
@objc public class MultitaskDockManager: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    @objc public static let shared = MultitaskDockManager()
    
    @Published var apps: [DockAppModel] = []
    @Published var isVisible: Bool = false
    @Published @objc var isCollapsed: Bool = true
    @Published var isDockHidden: Bool = false
    @Published var settingsChanged: Bool = false
    @Published var activeStateVersion: Int = 0
    /// Expanded-drawer content: app slider, or the merged quick-actions panel
    /// (Install IPA / Bookmarks / Sources / Tweaks).
    @Published var dockPanelMode: DockPanelMode = .apps {
        didSet {
            guard oldValue != dockPanelMode else { return }
            DispatchQueue.main.async { [weak self] in
                self?.updateDockFrame(animated: true)
            }
        }
    }
    @Published var isActionsBookmarksExpanded: Bool = false {
        didSet {
            guard oldValue != isActionsBookmarksExpanded else { return }
            DispatchQueue.main.async { [weak self] in
                self?.updateDockFrame(animated: true)
            }
        }
    }
    @Published var isHorizontalExpanded: Bool = false

    enum DockPanelMode: Equatable {
        case apps
        case actions
    }
    @objc public var windowHostingView = VirtualWindowsHostView()
    internal var hostingController: UIHostingController<AnyView>?
    private var appSwitcherHostingController: UIHostingController<AnyView>?

    public struct Constants {
        // MARK: - Layout & Sizing
        static let defaultDockWidth: CGFloat = 90.0
        static let minAdaptiveDockWidth: CGFloat = 50.0
        static let minAdaptiveIconSize: CGFloat = 10.0
        static let maxIconSize: CGFloat = 100.0
        static let minCollapsedHeight: CGFloat = 136.0
        static let collapsedBarWidth: CGFloat = 54.0
        static let expandedBarHeight: CGFloat = 66.0
        static let expandedBarWidth: CGFloat = 60.0
        static let expandedHorizontalMargin: CGFloat = 10.0
        static let minCollapsedButtonSize: CGFloat = 44.0
        static let maxCollapsedButtonSize: CGFloat = 80.0
        static let initialDockShowHeight: CGFloat = 118.0

        // MARK: - Margins & Padding
        static let adaptiveWidthVerticalMargin: CGFloat = 20.0
        static let dockVerticalMargin: CGFloat = 10.0
        static let dockContentSpacing: CGFloat = 8.0
        static let dockVerticalPadding: CGFloat = 12.0
        
        // MARK: - Ratios & Factors
        static let iconToWidthRatio: CGFloat = 0.75
        static let collapsedButtonToWidthRatio: CGFloat = 0.7
        static let maxHeightRatioOfAvailableArea: CGFloat = 0.85
        
        // MARK: - Animation & Interaction
        static var dockHiddenOffset: CGFloat { 0 }
        static var hideGestureThreshold: CGFloat { 16 }
        static let edgeSwipeThreshold: CGFloat = 30.0
        
        static let standardAnimationDuration: TimeInterval = 0.26
        static let longAnimationDuration: TimeInterval = 0.32
        static let shortAnimationDuration1: TimeInterval = 0.15
        static let shortAnimationDuration2: TimeInterval = 0.1
        
        static let standardSpringDamping: CGFloat = 0.88
        static let showHideSpringDamping: CGFloat = 0.82
        static let standardSpringVelocity: CGFloat = 0.2
        static let showHideSpringVelocity: CGFloat = 0.4
        
        static let initialScale: CGFloat = 0.85
        static let bringToFrontScale: CGFloat = 1.02
    }

    public var dockWidth: CGFloat {
        if isCollapsed {
            return Constants.collapsedBarWidth
        } else {
            // Expanded drawer is vertical (along the right edge) now.
            return Constants.expandedBarWidth
        }
    }

    public var adaptiveIconSize: CGFloat {
        return 44.0
    }

    public var keyWindow: UIWindow? {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first
    }

    public var safeAreaInsets: UIEdgeInsets {
        if #available(iOS 11.0, *) {
            return keyWindow?.safeAreaInsets ?? .zero
        }
        return .zero
    }
    
    override init() {
        super.init()
        if let rootView = keyWindow?.rootViewController?.view {
            self.windowHostingView.frame = rootView.bounds
            rootView.addSubview(self.windowHostingView)
            rootView.bringSubviewToFront(self.windowHostingView)
        }
        setupDockView()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: LCUtils.appGroupUserDefault
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceOrientationDidChange),
            name: UIDevice.orientationDidChangeNotification,
            object: nil
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    @objc private func deviceOrientationDidChange() {
        DispatchQueue.main.async {
            if self.isVisible {
                self.updateDockFrame()
            }
        }
    }
    
    @objc private func userDefaultsDidChange() {
        DispatchQueue.main.async {
            self.settingsChanged.toggle()
            if self.isVisible && self.liveDragStartFrame == nil && self.popupPanStartCenter == nil {
                let target = self.calculateSideBarFrame()
                if let current = self.hostingController?.view.frame,
                   abs(current.width - target.width) > 1 || abs(current.height - target.height) > 1 {
                    self.updateDockFrame(animated: false)
                }
            }
        }
    }
    
    private func setupDockView() {
        DispatchQueue.main.async {
            let dockView = AnyView(MultitaskDockSwiftView()
                .environmentObject(self))
            
            self.hostingController = UIHostingController(rootView: dockView)
            self.hostingController?.view.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin]
            self.hostingController?.view.backgroundColor = .clear
        }
    }

    func isAppActive(_ app: DockAppModel) -> Bool {
        guard let view = app.view else { return false }
        return !view.isHidden && view.alpha > 0.1
    }

    public func refreshActiveStates() {
        DispatchQueue.main.async {
            self.activeStateVersion &+= 1
            NotificationCenter.default.post(name: .lcMultitaskWindowsVisibilityChanged, object: nil)
        }
    }

    enum PopupEdge: String {
        case left
        case right
        case top
        case bottom
    }

    private func calculateSideBarFrame() -> CGRect {
        let bounds = keyWindow?.bounds ?? UIScreen.main.bounds
        let centerY = storedDockCenterY(in: bounds) ?? defaultDockCenter(in: bounds).y
        return frameForCenterY(centerY, in: bounds)
    }

    // MARK: - Movable dock position (free 2D drag, snaps to any of the 4 edges like iOS AssistiveTouch)

    private func storedDockCenterY(in bounds: CGRect) -> CGFloat? {
        let defaults = LCUtils.appGroupUserDefault
        guard defaults.bool(forKey: "LCMultitaskDockCustomCenter") else { return nil }
        return CGFloat(defaults.double(forKey: "LCMultitaskDockCenterY")) * bounds.height
    }

    private func storedDockCenterX(in bounds: CGRect) -> CGFloat? {
        let defaults = LCUtils.appGroupUserDefault
        guard defaults.bool(forKey: "LCMultitaskDockCustomCenter"),
              defaults.object(forKey: "LCMultitaskDockCenterX") != nil else { return nil }
        return CGFloat(defaults.double(forKey: "LCMultitaskDockCenterX")) * bounds.width
    }

    var popupEdge: PopupEdge {
        let defaults = LCUtils.appGroupUserDefault
        if let raw = defaults.string(forKey: "LCMultitaskDockEdge"),
           let edge = PopupEdge(rawValue: raw) {
            return edge
        }
        if defaults.object(forKey: "LCMultitaskDockOnRight") != nil {
            return defaults.bool(forKey: "LCMultitaskDockOnRight") ? .right : .left
        }
        return .right
    }

    private func popupSafeBounds(in bounds: CGRect) -> CGRect {
        let left = max(safeAreaInsets.left, 6)
        let right = max(safeAreaInsets.right, 6)
        let top = max(safeAreaInsets.top + 6, 18)
        let bottom = max(safeAreaInsets.bottom + 6, 18)
        return CGRect(
            x: left,
            y: top,
            width: max(44, bounds.width - left - right),
            height: max(44, bounds.height - top - bottom)
        )
    }

    private func defaultDockCenter(in bounds: CGRect) -> CGPoint {
        let safeRight = safeAreaInsets.right
        if isCollapsed {
            let w = Constants.collapsedBarWidth
            return CGPoint(x: bounds.width - max(safeRight, 2) - w / 2, y: bounds.height / 2)
        } else {
            let margin = max(Constants.expandedHorizontalMargin, safeRight + 6)
            let w = Constants.expandedBarWidth
            return CGPoint(x: bounds.width - margin - w / 2, y: bounds.height / 2)
        }
    }

    private var isClassicOriginalDock: Bool {
        LCUtils.appGroupUserDefault.string(forKey: "LCSelectedUIStyle") == "classic"
    }

    var isClassicOnRightSide: Bool {
        (LCUtils.appGroupUserDefault.string(forKey: "LCMultitaskDockPosition") ?? "right") != "left"
    }

    var isPopupOnRightEdge: Bool {
        popupEdge == .right
    }

    func setClassicDockSide(onRight: Bool) {
        LCUtils.appGroupUserDefault.set(onRight ? "right" : "left", forKey: "LCMultitaskDockPosition")
        updateDockFrame(animated: true)
    }

    /// Frame snapped to whichever edge the dock rests on (Left, Right, Top, or Bottom for
    /// floating pop-up; Left/Right for Classic original dock), clamped inside safe area.
    private func frameForCenterY(_ centerY: CGFloat, in bounds: CGRect) -> CGRect {
        let safeRight = safeAreaInsets.right
        let safeLeft = safeAreaInsets.left
        if isClassicOriginalDock {
            let w: CGFloat = 58
            let h: CGFloat = isCollapsed
                ? 58
                : min(CGFloat(2 + apps.count) * 52 + 16, bounds.height * 0.85)
            let onRight = isClassicOnRightSide
            let hideOffset: CGFloat = isDockHidden ? (w * 0.65) : 0
            let x: CGFloat
            if onRight {
                x = bounds.width - max(safeRight, 8) - w + hideOffset
            } else {
                x = max(safeLeft, 8) - hideOffset
            }
            let y = min(max(centerY - h / 2, 20), max(20, bounds.height - h - 20))
            return CGRect(x: x, y: y, width: w, height: h)
        }

        let safe = popupSafeBounds(in: bounds)
        let edge = popupEdge
        let centerX = storedDockCenterX(in: bounds) ?? bounds.midX

        if isCollapsed {
            // Sleek always-visible 44x44 floating pop-up button snapped flush to any of the 4 screen edges (iOS AssistiveTouch style).
            let w: CGFloat = 44
            let h: CGFloat = 44
            let clampedX = min(max(centerX - w / 2, safe.minX), max(safe.minX, safe.maxX - w))
            let clampedY = min(max(centerY - h / 2, safe.minY), max(safe.minY, safe.maxY - h))
            switch edge {
            case .left:
                return CGRect(x: safe.minX, y: clampedY, width: w, height: h)
            case .right:
                return CGRect(x: safe.maxX - w, y: clampedY, width: w, height: h)
            case .top:
                return CGRect(x: clampedX, y: safe.minY, width: w, height: h)
            case .bottom:
                return CGRect(x: clampedX, y: safe.maxY - h, width: w, height: h)
            }
        }

        if isHorizontalExpanded {
            let h: CGFloat = 62
            let w: CGFloat = min(safe.width, 344)
            let clampedY = min(max(centerY - h / 2, safe.minY), max(safe.minY, safe.maxY - h))
            let x: CGFloat
            switch edge {
            case .left:
                x = safe.minX
            case .right:
                x = max(safe.minX, safe.maxX - w)
            case .top, .bottom:
                x = min(max(centerX - w / 2, safe.minX), max(safe.minX, safe.maxX - w))
            }
            let y: CGFloat
            switch edge {
            case .top:
                y = safe.minY
            case .bottom:
                y = max(safe.minY, safe.maxY - h)
            case .left, .right:
                y = clampedY
            }
            return CGRect(x: x, y: y, width: w, height: h)
        }

        let drawerHeight: CGFloat
        if dockPanelMode == .actions && !isActionsBookmarksExpanded {
            drawerHeight = min(318, bounds.height * 0.85)
        } else {
            drawerHeight = bounds.height < bounds.width
                ? min(bounds.height * 0.86, 440)
                : min(bounds.height * 0.54, 440)
        }
        let w = Constants.expandedBarWidth
        let h = min(drawerHeight, safe.height)
        let edgeMargin: CGFloat = 8
        let clampedX = min(max(centerX - w / 2, safe.minX), max(safe.minX, safe.maxX - w))
        let clampedY = min(max(centerY - h / 2, safe.minY), max(safe.minY, safe.maxY - h))
        switch edge {
        case .left:
            return CGRect(x: max(safeLeft, edgeMargin), y: clampedY, width: w, height: h)
        case .right:
            return CGRect(x: bounds.width - max(safeRight, edgeMargin) - w, y: clampedY, width: w, height: h)
        case .top:
            return CGRect(x: clampedX, y: safe.minY, width: w, height: h)
        case .bottom:
            return CGRect(x: clampedX, y: max(safe.minY, safe.maxY - h), width: w, height: h)
        }
    }

    /// Current on-screen center of the dock (live value while dragging).
    func currentDockCenter() -> CGPoint {
        if let hostingController = hostingController {
            return hostingController.view.center
        }
        let frame = calculateSideBarFrame()
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    // MARK: - Live drag (Classic vertical drag + native UIPanGestureRecognizer free 2D AssistiveTouch drag)

    private var liveDragStartFrame: CGRect?
    var liveDragStartCenter: CGPoint?
    private var popupPanStartCenter: CGPoint?
    private var popupPanGesture: UIPanGestureRecognizer?
    private var popupLongPressGesture: UILongPressGestureRecognizer?
    private var longPressStartPoint: CGPoint?
    private var longPressDidTriggerHorizontal = false
    private var longPressDidTriggerSwitcher = false
    private var longPressSwitcherWork: DispatchWorkItem?

    func beginLiveDockDrag() {
        guard let hostingController = hostingController, let keyWindow = keyWindow, liveDragStartFrame == nil else { return }
        liveDragStartFrame = hostingController.view.frame
        keyWindow.bringSubviewToFront(hostingController.view)
    }

    func updateLiveDockDrag(toCenterY centerY: CGFloat) {
        guard let hostingController = hostingController, let keyWindow = keyWindow, let start = liveDragStartFrame else { return }
        let target = frameForCenterY(centerY, in: keyWindow.bounds)
        hostingController.view.transform = CGAffineTransform(translationX: 0, y: target.origin.y - start.origin.y)
    }

    func endLiveDockDrag(toCenterY centerY: CGFloat) {
        guard let hostingController = hostingController, let keyWindow = keyWindow, liveDragStartFrame != nil else { return }
        let target = frameForCenterY(centerY, in: keyWindow.bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hostingController.view.transform = .identity
        hostingController.view.frame = target
        CATransaction.commit()
        liveDragStartFrame = nil
    }

    private func installPopupPanGestureIfNeeded() {
        guard let hostView = hostingController?.view else { return }
        if popupPanGesture == nil {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePopupPan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = true
            hostView.addGestureRecognizer(pan)
            popupPanGesture = pan
        }
        if popupLongPressGesture == nil {
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handlePopupLongPress(_:)))
            longPress.minimumPressDuration = 0.22
            longPress.allowableMovement = 14
            longPress.delegate = self
            longPress.cancelsTouchesInView = true
            hostView.addGestureRecognizer(longPress)
            popupLongPressGesture = longPress
        }
    }

    @objc private func handlePopupLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard isVisible, isCollapsed, !isClassicOriginalDock,
              let window = keyWindow else { return }

        let loc = gesture.location(in: window)
        switch gesture.state {
        case .began:
            // Only activates when resting at the edge and held still (zero conflict with immediate drag)
            cancelLiveDockDrag()
            longPressStartPoint = loc
            longPressDidTriggerHorizontal = false
            longPressDidTriggerSwitcher = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred()

            longPressSwitcherWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.longPressDidTriggerHorizontal, !self.longPressDidTriggerSwitcher else { return }
                self.longPressDidTriggerSwitcher = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.showAppSwitcher()
            }
            longPressSwitcherWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)

        case .changed:
            guard let start = longPressStartPoint, !longPressDidTriggerHorizontal, !longPressDidTriggerSwitcher else { return }
            let dx = loc.x - start.x
            let dy = loc.y - start.y
            // Hold at edge + swipe LEFT -> expand horizontal dock (đh ngang)
            if dx < -32 && abs(dx) > abs(dy) * 1.25 {
                longPressSwitcherWork?.cancel()
                longPressSwitcherWork = nil
                longPressDidTriggerHorizontal = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                expandDock(horizontal: true)
            } else if dy < -32 && abs(dy) > abs(dx) * 1.25 {
                // Hold + swipe UP -> switch to previous running app
                longPressSwitcherWork?.cancel()
                longPressSwitcherWork = nil
                longPressDidTriggerHorizontal = true
                quickSwitchRunningApp(direction: -1)
            } else if dy > 32 && abs(dy) > abs(dx) * 1.25 {
                // Hold + swipe DOWN -> switch to next running app
                longPressSwitcherWork?.cancel()
                longPressSwitcherWork = nil
                longPressDidTriggerHorizontal = true
                quickSwitchRunningApp(direction: 1)
            }

        case .ended:
            longPressSwitcherWork?.cancel()
            longPressSwitcherWork = nil
            if !longPressDidTriggerHorizontal && !longPressDidTriggerSwitcher {
                longPressDidTriggerSwitcher = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                showAppSwitcher()
            }
            longPressStartPoint = nil

        case .cancelled, .failed:
            longPressSwitcherWork?.cancel()
            longPressSwitcherWork = nil
            longPressStartPoint = nil
        default:
            break
        }
    }

    @objc private func handlePopupPan(_ gesture: UIPanGestureRecognizer) {
        guard isVisible, isCollapsed, !isClassicOriginalDock,
              let hostView = hostingController?.view,
              let window = keyWindow else { return }

        let bounds = window.bounds
        let safe = popupSafeBounds(in: bounds)
        let halfW: CGFloat = 22
        let halfH: CGFloat = 22

        switch gesture.state {
        case .began:
            hostView.layer.removeAllAnimations()
            hostView.transform = .identity
            hostView.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
            popupPanStartCenter = hostView.center
            liveDragStartFrame = hostView.frame
            window.bringSubviewToFront(hostView)
        case .changed:
            guard let startCenter = popupPanStartCenter else { return }
            let t = gesture.translation(in: window)
            let cx = min(max(startCenter.x + t.x, safe.minX + halfW), safe.maxX - halfW)
            let cy = min(max(startCenter.y + t.y, safe.minY + halfH), safe.maxY - halfH)
            hostView.center = CGPoint(x: cx, y: cy)
        case .ended, .cancelled, .failed:
            let velocity = gesture.velocity(in: window)
            let current = hostView.center
            let projX = min(max(current.x + velocity.x * 0.11, safe.minX + halfW), safe.maxX - halfW)
            let projY = min(max(current.y + velocity.y * 0.11, safe.minY + halfH), safe.maxY - halfH)

            let dLeft = abs(projX - (safe.minX + halfW))
            let dRight = abs((safe.maxX - halfW) - projX)
            let dTop = abs(projY - (safe.minY + halfH))
            let dBottom = abs((safe.maxY - halfH) - projY)

            let minDist = min(min(dLeft, dRight), min(dTop, dBottom))
            let targetEdge: PopupEdge
            if minDist == dLeft {
                targetEdge = .left
            } else if minDist == dRight {
                targetEdge = .right
            } else if minDist == dTop {
                targetEdge = .top
            } else {
                targetEdge = .bottom
            }

            let defaults = LCUtils.appGroupUserDefault
            defaults.set(targetEdge.rawValue, forKey: "LCMultitaskDockEdge")
            defaults.set(targetEdge == .right, forKey: "LCMultitaskDockOnRight")
            persistDockCenter(x: projX, y: projY)

            popupPanStartCenter = nil
            liveDragStartFrame = nil

            let snappedFrame = frameForCenterY(projY, in: bounds)
            let targetCenter = CGPoint(x: snappedFrame.midX, y: snappedFrame.midY)

            UIView.animate(
                withDuration: 0.36,
                delay: 0,
                usingSpringWithDamping: 0.80,
                initialSpringVelocity: 0.4,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                hostView.transform = .identity
                hostView.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
                hostView.center = targetCenter
            } completion: { _ in
                if self.isCollapsed && self.liveDragStartFrame == nil {
                    hostView.frame = snappedFrame
                }
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        default:
            break
        }
    }

    /// Drop any in-flight live drag (expand/collapse or rotation mid-drag).
    private func cancelLiveDockDrag() {
        guard liveDragStartFrame != nil || popupPanStartCenter != nil else { return }
        hostingController?.view.transform = .identity
        liveDragStartFrame = nil
        liveDragStartCenter = nil
        popupPanStartCenter = nil
    }

    /// Persist a dragged vertical position (as a fraction of screen height, rotation-safe).
    func persistDockCenterY(_ centerY: CGFloat) {
        guard let keyWindow = keyWindow, keyWindow.bounds.height > 0 else { return }
        let defaults = LCUtils.appGroupUserDefault
        defaults.set(true, forKey: "LCMultitaskDockCustomCenter")
        defaults.set(Double(centerY / keyWindow.bounds.height), forKey: "LCMultitaskDockCenterY")
    }

    /// Persist both axes of a dragged position (as fractions of screen size, rotation-safe).
    func persistDockCenter(x centerX: CGFloat, y centerY: CGFloat) {
        guard let keyWindow = keyWindow, keyWindow.bounds.width > 0, keyWindow.bounds.height > 0 else { return }
        let defaults = LCUtils.appGroupUserDefault
        defaults.set(true, forKey: "LCMultitaskDockCustomCenter")
        defaults.set(Double(centerX / keyWindow.bounds.width), forKey: "LCMultitaskDockCenterX")
        defaults.set(Double(centerY / keyWindow.bounds.height), forKey: "LCMultitaskDockCenterY")
    }

    /// Forget the custom position and return to the default right-edge anchor.
    func resetDockPosition() {
        let defaults = LCUtils.appGroupUserDefault
        defaults.set(false, forKey: "LCMultitaskDockCustomCenter")
        defaults.set(PopupEdge.right.rawValue, forKey: "LCMultitaskDockEdge")
        defaults.set(true, forKey: "LCMultitaskDockOnRight")
        updateDockFrame()
    }

    // MARK: - Tap outside to collapse + Right-edge screen pan to open (zero touch blocking)

    private var outsideTapGesture: UITapGestureRecognizer?
    private var rightEdgePanGesture: UIScreenEdgePanGestureRecognizer?
    private var leftEdgePanGesture: UIScreenEdgePanGestureRecognizer?

    private func installOutsideTapGestureIfNeeded() {
        guard let window = keyWindow else { return }
        if outsideTapGesture == nil {
            let gesture = UITapGestureRecognizer(target: self, action: #selector(handleOutsideTap))
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            window.addGestureRecognizer(gesture)
            outsideTapGesture = gesture
        }
        if rightEdgePanGesture == nil {
            let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleRightEdgePan(_:)))
            edgePan.edges = .right
            edgePan.delegate = self
            edgePan.cancelsTouchesInView = true
            window.addGestureRecognizer(edgePan)
            rightEdgePanGesture = edgePan
        }
        if leftEdgePanGesture == nil {
            let leftPan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleLeftEdgePan(_:)))
            leftPan.edges = .left
            leftPan.delegate = self
            leftPan.cancelsTouchesInView = true
            window.addGestureRecognizer(leftPan)
            leftEdgePanGesture = leftPan
        }
        installPopupPanGestureIfNeeded()
    }

    @objc private func handleOutsideTap() {
        if isVisible && !isCollapsed && !isClassicOriginalDock {
            setDockCollapsed(true)
        }
    }

    @objc private func handleRightEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard isVisible, isClassicOriginalDock, isDockHidden, isClassicOnRightSide else { return }
        guard gesture.state == .changed || gesture.state == .ended else { return }
        let tx = gesture.translation(in: gesture.view).x
        if tx < -18 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showDockFromHidden()
        }
    }

    @objc private func handleLeftEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard isVisible, isClassicOriginalDock, isDockHidden, !isClassicOnRightSide else { return }
        guard gesture.state == .changed || gesture.state == .ended else { return }
        let tx = gesture.translation(in: gesture.view).x
        if tx > 18 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showDockFromHidden()
        }
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === popupPanGesture || gestureRecognizer === popupLongPressGesture {
            return isVisible && isCollapsed && !isClassicOriginalDock
        }
        return true
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === popupPanGesture || gestureRecognizer === popupLongPressGesture {
            return isVisible && isCollapsed && !isClassicOriginalDock
        }
        if gestureRecognizer === rightEdgePanGesture {
            return isVisible && isClassicOriginalDock && isDockHidden && isClassicOnRightSide
        }
        if gestureRecognizer === leftEdgePanGesture {
            return isVisible && isClassicOriginalDock && isDockHidden && !isClassicOnRightSide
        }
        guard isVisible, !isCollapsed, !isClassicOriginalDock, let hostView = hostingController?.view, let window = keyWindow else { return false }
        let isOutside = !hostView.frame.contains(touch.location(in: window))
        if isOutside {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible, !self.isCollapsed else { return }
                self.setDockCollapsed(true)
            }
        }
        return isOutside
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === popupPanGesture || gestureRecognizer === popupLongPressGesture {
            return false
        }
        // Edge-pan gestures must NEVER scroll/swipe the Home Screen or background apps underneath!
        if gestureRecognizer === rightEdgePanGesture || gestureRecognizer === leftEdgePanGesture {
            return false
        }
        return true
    }

    private var outsideDismissView: UIView?

    private func syncOutsideDismissBackdrop() {
        guard let window = keyWindow, let hostView = hostingController?.view else { return }
        let shouldShow = isVisible && !isCollapsed && !isClassicOriginalDock
        if shouldShow {
            let backdrop: UIView
            if let existing = outsideDismissView {
                backdrop = existing
            } else {
                let v = UIView(frame: window.bounds)
                v.backgroundColor = .clear
                v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleOutsideTap))
                v.addGestureRecognizer(tap)
                outsideDismissView = v
                backdrop = v
            }
            backdrop.frame = window.bounds
            backdrop.isHidden = false
            if backdrop.superview !== window {
                window.insertSubview(backdrop, belowSubview: hostView)
            } else {
                window.insertSubview(backdrop, belowSubview: hostView)
            }
            window.bringSubviewToFront(hostView)
        } else {
            outsideDismissView?.isHidden = true
        }
    }

    func updateDockFrame(animated: Bool = true) {
        guard let hostingController = hostingController else { return }
        guard liveDragStartFrame == nil else { return }
        hostingController.view.isUserInteractionEnabled = true
        let newFrame = calculateSideBarFrame()
        applyNewFrame(newFrame, for: hostingController, animated: animated)
        if let keyWindow = self.keyWindow {
            keyWindow.bringSubviewToFront(hostingController.view)
        }
        syncOutsideDismissBackdrop()
    }

    func calculateTargetX(isDockHidden: Bool, isOnRightSide: Bool, dockWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
        return (screenWidth - dockWidth) / 2
    }

    private func applyNewFrame(_ newFrame: CGRect, for hostingController: UIHostingController<AnyView>, animated: Bool) {
        hostingController.view.backgroundColor = .clear
        hostingController.view.clipsToBounds = false
        if animated {
            UIView.animate(
                withDuration: 0.25,
                delay: 0,
                usingSpringWithDamping: 0.86,
                initialSpringVelocity: 0.45,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                hostingController.view.frame = newFrame
                hostingController.view.layoutIfNeeded()
            }
        } else {
            hostingController.view.frame = newFrame
            hostingController.view.layoutIfNeeded()
        }
    }
    
    @objc public func addRunningApp(_ appName: String, appUUID: String, view: UIView?) {
        let appInfo = AppInfoProvider.shared.findAppInfo(appName: appName, dataUUID: appUUID)
        addRunningAppWithInfo(appInfo, appUUID: appUUID, view: view)
    }
    
    @objc public func removeRunningApp(_ appUUID: String) {
        guard isDockEnabled() else { return }
        
        DispatchQueue.main.async {
            self.apps.removeAll { $0.appUUID == appUUID }
            self.refreshActiveStates()
            
            if self.apps.isEmpty {
                self.isCollapsed = true
                if self.isVisible {
                    self.updateDockFrame()
                }
            } else if self.isVisible {
                self.updateDockFrame()
            }
        }
    }
    
    @objc public func showDock() {
        guard isDockEnabled() else { return }
        guard !isVisible, let hostingController = hostingController else { return }
        
        guard let keyWindow = self.keyWindow else { return }
        
        DispatchQueue.main.async {
            self.isVisible = true
            self.isCollapsed = true
            self.isDockHidden = false
            
            if let rootView = keyWindow.rootViewController?.view {
                if self.windowHostingView.superview !== rootView {
                    self.windowHostingView.frame = rootView.bounds
                    rootView.addSubview(self.windowHostingView)
                }
                rootView.bringSubviewToFront(self.windowHostingView)
            }

            if hostingController.view.superview == nil {
                keyWindow.addSubview(hostingController.view)
            }
            
            hostingController.view.frame = self.calculateSideBarFrame()
            hostingController.view.isUserInteractionEnabled = true
            self.installOutsideTapGestureIfNeeded()
            keyWindow.bringSubviewToFront(hostingController.view)
            self.refreshActiveStates()
            
            hostingController.view.alpha = 0
            hostingController.view.transform = CGAffineTransform(translationX: 16, y: 0)
            
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: Constants.showHideSpringDamping,
                initialSpringVelocity: Constants.showHideSpringVelocity,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                hostingController.view.alpha = 1
                hostingController.view.transform = .identity
            }
        }
    }
    
    @objc public func hideDock() {
        guard isVisible, let hostingController = hostingController else { return }
        
        DispatchQueue.main.async {
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: Constants.showHideSpringDamping,
                initialSpringVelocity: Constants.showHideSpringVelocity,
                options: .curveEaseOut
            ) {
                hostingController.view.alpha = 0
                let finalScale = Constants.initialScale
                hostingController.view.transform = CGAffineTransform(scaleX: finalScale, y: finalScale)
                // Move off-screen to hide, but keep in view hierarchy
                let screenBounds = self.keyWindow!.bounds
                let currentDockWidth = self.dockWidth
                let targetX = self.calculateTargetX(isDockHidden: true, isOnRightSide: hostingController.view.frame.midX > screenBounds.width / 2, dockWidth: currentDockWidth, screenWidth: screenBounds.width)
                let targetY = hostingController.view.frame.origin.y // Keep current Y
                hostingController.view.frame.origin = CGPoint(x: targetX, y: targetY)
            } completion: { _ in
                self.isVisible = false
                hostingController.view.transform = .identity
            }
        }
    }

    @objc public func animateFrame(to finalFrame: CGRect) {
        guard let hostingController = self.hostingController else { return }
        
        UIView.animate(
            withDuration: Constants.standardAnimationDuration,
            delay: 0,
            usingSpringWithDamping: Constants.standardSpringDamping,
            initialSpringVelocity: Constants.standardSpringVelocity,
            options: .curveEaseOut
        ) {
            hostingController.view.frame = finalFrame
        }
    }

    @objc public func updateFrameAfterAnimation(finalOffset: CGSize) {
        guard let hostingController = self.hostingController else { return }
        
        let newFrame = hostingController.view.frame.offsetBy(dx: finalOffset.width, dy: finalOffset.height)
        
        hostingController.view.frame = newFrame
    }

    func handleSwipeToHideOrShowGesture(for originalFrame: CGRect, translation: CGSize) -> Bool {
        let screenWidth = keyWindow!.bounds.width
        let isOnRightSide = originalFrame.origin.x > screenWidth / 2
        let isSwipingAway = (isOnRightSide && translation.width > 0) || (!isOnRightSide && translation.width < 0)
        
        if isSwipingAway {
            guard !self.isDockHidden else { return false }
            self.hideDockToSide()
            let impactFeedback = UIImpactFeedbackGenerator(style: .medium)
            impactFeedback.impactOccurred()
            return true
        } else {
            guard self.isDockHidden else { return false }
            self.showDockFromHidden()
            let impactFeedback = UIImpactFeedbackGenerator(style: .light)
            impactFeedback.impactOccurred()
            return true
        }
    }
    
    // Check if gesture is for cross-screen movement (left to right or vice versa)
    func isPositionChangeGesture(for originalFrame: CGRect, translation: CGSize) -> Bool {
        let horizontalDistance = abs(translation.width)
        let verticalDistance = abs(translation.height)
        
        guard !self.isDockHidden, horizontalDistance > verticalDistance else {
            return false
        }
        
        let screenWidth = keyWindow!.bounds.width
        let isOnRightSide = originalFrame.origin.x > screenWidth / 2
        
        guard !self.isDockHidden else { return false }
        
        let isMovingToOtherSide = (isOnRightSide && translation.width < 0) || (!isOnRightSide && translation.width > 0)
        guard isMovingToOtherSide else { return false }
        
        let draggedX = originalFrame.origin.x + translation.width
        let screenCenter = screenWidth / 2
        
        if isOnRightSide {
            return draggedX < screenCenter
        } else {
            return (draggedX + originalFrame.width) > screenCenter
        }
    }
    
    // Find and bring corresponding multitask view to front
    func bringMultitaskViewToFront(uuid: String, from center: CGPoint? = nil) -> Bool {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene else {
            return false
        }

        for window in windowScene.windows {
            if let targetView = findMultitaskView(in: window, withUUID: uuid) {
                passURLSchemeToView(targetView)
                animateViewAppearance(targetView, from: center, in: window)
                return true
            }
        }
        
        return false
    }

    private func passURLSchemeToView(_ view: UIView) {
        if let launchUrl = UserDefaults.standard.string(forKey: "launchAppUrlScheme") {
            UserDefaults.standard.removeObject(forKey: "launchAppUrlScheme")
            if let decoratedVC = view._viewDelegate() as? DecoratedAppSceneViewController {
                decoratedVC.appSceneVC.openURLScheme(launchUrl)
            }
        }
    }

    private func animateViewAppearance(_ view: UIView, from center: CGPoint?, in window: UIWindow) {
        let isHidden = view.isHidden || view.alpha < 0.1
        let decoratedVC = view._viewDelegate() as? DecoratedAppSceneViewController
        let isMaximized = decoratedVC?.isMaximized ?? false

        // Always hide other maximized/fullscreen windows when switching to a maximized app
        // so the previous fullscreen app never peeks out around the edges.
        if isMaximized {
            MultitaskDockManager.shared.minimizeAllWindows(except: decoratedVC)
            view.layer.borderWidth = 0
        } else if UserDefaults.lcShared().bool(forKey: "LCMaxOneAppOnStage") {
            MultitaskDockManager.shared.minimizeAllWindows(except: decoratedVC)
        }

        if isHidden {
            view.layer.removeAllAnimations()
            view.isHidden = true
            view.transform = .identity
            let targetFrame = isMaximized ? window.bounds : view.frame
            let pipManager = PiPManager.shared!
            if let decoratedVC = view._viewDelegate(), pipManager.isPiP(withDecoratedVC: decoratedVC) {
                pipManager.stopPiP()
            } else if isMaximized {
                view.frame = targetFrame
                view.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                view.alpha = 0
                view.isHidden = false
                view.isUserInteractionEnabled = true
            } else {
                view.frame = targetFrame
                view.transform = CGAffineTransform(scaleX: 0.76, y: 0.76)
                view.alpha = 0
                view.isHidden = false
                view.isUserInteractionEnabled = true
                if let center { view.center = center }
            }

            self.bringViewToFront(view, in: window)
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.3,
                options: [.beginFromCurrentState, .curveEaseOut],
                animations: {
                    view.alpha = 1.0
                    view.transform = .identity
                    view.frame = targetFrame
                }
            )
            if isMaximized {
                decoratedVC?.updateVerticalConstraints()
            }
        } else {
            bringViewToFront(view, in: window)
            if isMaximized {
                view.transform = .identity
                view.frame = window.bounds
                view.layer.borderWidth = 0
                decoratedVC?.updateVerticalConstraints()
            } else {
                UIView.animate(withDuration: Constants.shortAnimationDuration1, animations: {
                    let scale = Constants.bringToFrontScale
                    view.transform = CGAffineTransform(scaleX: scale, y: scale)
                }) { _ in
                    UIView.animate(withDuration: Constants.shortAnimationDuration2) {
                        view.transform = .identity
                    }
                }
            }
        }
    }

    private func bringViewToFront(_ view: UIView, in window: UIWindow) {
        if let superview = view.superview {
            superview.bringSubviewToFront(view)
        }
        if let windowSuperview = window.superview {
            windowSuperview.bringSubviewToFront(window)
        }
    }
    
    // Recursively find multitask view
    private func findMultitaskView(in view: UIView, withUUID uuid: String) -> UIView? {
        apps.first { $0.appUUID == uuid }?.view
    }
    
    // Get view's dataUUID property through reflection
    private func getDataUUID(from view: UIView) -> String? {
        let mirror = Mirror(reflecting: view)
        
        if let child = (mirror.children.first { $0.label == "dataUUID" })?.value as? String {
            return child
        }
        
        if view.responds(to: NSSelectorFromString("dataUUID")) {
            return view.value(forKey: "dataUUID") as? String
        }
        
        return nil
    }
    
    @objc public func addRunningAppWithInfo(_ appInfo: LCAppInfo?, appUUID: String, view: UIView?) {
        guard isDockEnabled() else { return }
        
        if apps.contains(where: { $0.appUUID == appUUID }) {
            refreshActiveStates()
            return
        }
        
        let appName = appInfo?.displayName() ?? "Unknown App"
        let appModel = DockAppModel(appName: appName, appUUID: appUUID, appInfo: appInfo, view: view)
        
        DispatchQueue.main.async {
            self.apps.append(appModel)
            self.refreshActiveStates()
            
            if self.apps.count == 1 {
                self.showDock()
            } else if self.isVisible {
                self.updateDockFrame()
            }
        }
    }
    
    @objc public func minimizeAllWindows(except: DecoratedAppSceneViewController? = nil) {
        DispatchQueue.main.async {
            self.apps.forEach { app in
                if let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController,
                   vc != except {
                    app.view?.layer.removeAllAnimations()
                    vc.minimizeWindow()
                }
            }
            self.refreshActiveStates()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.refreshActiveStates()
            }
        }
    }

    func closeMultitaskWindow(uuid: String) {
        DispatchQueue.main.async {
            if let app = self.apps.first(where: { $0.appUUID == uuid }),
               let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController {
                vc.closeWindow()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if vc.view.superview != nil {
                        vc.view.removeFromSuperview()
                    }
                    self.refreshActiveStates()
                }
            }
            self.removeRunningApp(uuid)
            self.refreshActiveStates()
        }
    }

    func closeAllWindows() {
        DispatchQueue.main.async {
            let currentApps = self.apps
            for app in currentApps {
                if let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController {
                    vc.closeWindow()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        if vc.view.superview != nil {
                            vc.view.removeFromSuperview()
                        }
                    }
                }
                self.removeRunningApp(app.appUUID)
            }
            self.refreshActiveStates()
        }
    }

    func hasMaximizedVisibleWindow() -> Bool {
        for app in self.apps {
            if let view = app.view, !view.isHidden, view.alpha > 0.1,
               let vc = view._viewDelegate() as? DecoratedAppSceneViewController,
               vc.isMaximized {
                return true
            }
        }
        return false
    }

    /// Whether any multitask popup window is currently visible on screen.
    func hasAnyVisibleWindow() -> Bool {
        for app in self.apps {
            if let view = app.view, !view.isHidden, view.alpha > 0.1 {
                return true
            }
        }
        return false
    }

    /// Post a quick action for SpringBoard to handle (drawer actions panel).
    /// Collapses the side drawer immediately and minimizes active pop-ups when switching to a tool.
    func postQuickAction(_ action: String, appKey: String? = nil) {
        if action != "launchApp" {
            minimizeAllWindows()
        }
        setDockCollapsed(true)
        dockPanelMode = .apps
        var info: [AnyHashable: Any] = ["action": action]
        if let appKey = appKey {
            info["appKey"] = appKey
        }
        NotificationCenter.default.post(name: .lcQuickBarAction, object: nil, userInfo: info)
    }

    /// Restores a maximized pop-up back to floating window (bringing back its headbar),
    /// or minimizes the frontmost active pop-up if none is maximized.
    func restoreOrMinimizeFrontWindow() {
        DispatchQueue.main.async {
            for app in self.apps.reversed() {
                if let view = app.view, !view.isHidden, view.alpha > 0.1,
                   let vc = view._viewDelegate() as? DecoratedAppSceneViewController,
                   vc.isMaximized {
                    vc.maximizeWindow()
                    self.refreshActiveStates()
                    return
                }
            }
            for app in self.apps.reversed() {
                if let view = app.view, !view.isHidden, view.alpha > 0.1,
                   let vc = view._viewDelegate() as? DecoratedAppSceneViewController {
                    view.layer.removeAllAnimations()
                    vc.minimizeWindow()
                    break
                }
            }
            self.refreshActiveStates()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.refreshActiveStates()
            }
        }
    }

    func minimizeMultitaskWindow(uuid: String) {
        DispatchQueue.main.async {
            if let app = self.apps.first(where: { $0.appUUID == uuid }),
               let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController {
                app.view?.layer.removeAllAnimations()
                vc.minimizeWindow()
            }
            self.refreshActiveStates()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.refreshActiveStates()
            }
        }
    }
    
    @objc public func toggleDockCollapse() {
        setDockCollapsed(!isCollapsed)
    }

    func expandDock(horizontal: Bool) {
        let work = {
            self.isHorizontalExpanded = horizontal
            self.isCollapsed = false
            self.activeStateVersion &+= 1
            self.updateDockFrame(animated: true)
            self.notifyDockCollapseChanged()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    @objc public func setDockCollapsed(_ collapsed: Bool) {
        let work = {
            guard self.isCollapsed != collapsed else { return }
            self.isCollapsed = collapsed
            if collapsed {
                self.isHorizontalExpanded = false
                self.isActionsBookmarksExpanded = false
            }
            self.activeStateVersion &+= 1
            self.updateDockFrame(animated: true)
            self.notifyDockCollapseChanged()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// Switch to previous (-1) or next (+1) running app (used by double-tap and hold+swipe up/down).
    func quickSwitchRunningApp(direction: Int = 1) {
        guard !apps.isEmpty else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if apps.count == 1, let only = apps.first {
            if isAppActive(only) {
                minimizeMultitaskWindow(uuid: only.appUUID)
            } else {
                _ = bringMultitaskViewToFront(uuid: only.appUUID, from: nil)
                refreshActiveStates()
            }
            return
        }
        if let activeIdx = apps.firstIndex(where: { isAppActive($0) }) {
            let count = apps.count
            let nextIdx = ((activeIdx + direction) % count + count) % count
            let nextApp = apps[nextIdx]
            _ = bringMultitaskViewToFront(uuid: nextApp.appUUID, from: nil)
            refreshActiveStates()
        } else {
            let target = direction < 0 ? apps.last : apps.first
            if let target {
                _ = bringMultitaskViewToFront(uuid: target.appUUID, from: nil)
                refreshActiveStates()
            }
        }
    }

    /// Long-press on the floating dock button: present the redesigned Liquid Glass Multitask App Switcher overlay.
    func showAppSwitcher() {
        guard let window = keyWindow else { return }
        if appSwitcherHostingController != nil {
            hideAppSwitcher()
            return
        }
        if !isCollapsed {
            setDockCollapsed(true)
        }
        let overlay = AnyView(
            LCFloatingAppSwitcherOverlay(onDismiss: { [weak self] in
                self?.hideAppSwitcher()
            })
            .environmentObject(self)
        )
        let hc = UIHostingController(rootView: overlay)
        hc.view.backgroundColor = .clear
        hc.view.frame = window.bounds
        hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hc.view.alpha = 0
        window.addSubview(hc.view)
        if let dockView = hostingController?.view {
            window.bringSubviewToFront(dockView)
        }
        appSwitcherHostingController = hc
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            hc.view.alpha = 1
        }
    }

    func hideAppSwitcher() {
        guard let hc = appSwitcherHostingController else { return }
        appSwitcherHostingController = nil
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            hc.view.alpha = 0
        } completion: { _ in
            hc.view.removeFromSuperview()
        }
    }

    @objc public func notifyDockCollapseChanged() {
        // find fullscreen apps and hide its UINavigationBar
        self.apps.forEach { app in
            if let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController, vc.isMaximized {
                vc.updateVerticalConstraints()
            }
        }
    }
    
    // Toggle dock hide/show state
    @objc public func toggleDockVisibility() {
        DispatchQueue.main.async {
            self.isDockHidden.toggle()
            self.updateDockFrame()
        }
    }
    
    @objc public func showDockFromHidden() {
        DispatchQueue.main.async {
            self.isDockHidden = false
            self.updateDockFrame()
        }
    }
    
    @objc public func hideDockToSide() {
        DispatchQueue.main.async {
            self.isCollapsed = true
            self.updateDockFrame()
        }
    }
    
    private func setupEdgeGestureRecognizers() {}
    
    @objc private func handleEdgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {}
    
    // MARK: - Multitask Mode Check
    private func isDockEnabled() -> Bool {
        let multitaskMode = MultitaskMode(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCMultitaskMode")) ?? .virtualWindow
        return multitaskMode == .virtualWindow
    }
}

// MARK: - SwiftUI Side-Edge Elongating Drawer View
@available(iOS 16.0, *)
public struct MultitaskDockSwiftView: View {
    @EnvironmentObject var dockManager: MultitaskDockManager
    @ObservedObject private var sharedModel = DataManager.shared.model
    @ObservedObject private var sortManager = LCAppSortManager.shared
    @ObservedObject private var bookmarkStore = LCBookmarkStore.shared
    @AppStorage("LCiOS18ShowQuickBar", store: LCUtils.appGroupUserDefault) private var showQuickActions: Bool = true
    @AppStorage("LCSelectedUIStyle", store: LCUtils.appGroupUserDefault) private var uiStyle: String = "ios18"
    @AppStorage("LCClassicDockStyle", store: LCUtils.appGroupUserDefault) private var classicDockStyle: String = "new"
    @State private var rotationLocked: Bool = LCHostOrientationLock.isLocked
    /// Collapsed corner handle: bright while recently touched, dimmed
    /// (but still visible) when idle.
    @State private var handleLit = true
    @State private var handleDimWork: DispatchWorkItem?
    @State private var pendingSingleTapWork: DispatchWorkItem?

    private var useClassicOldDock: Bool {
        uiStyle == "classic"
    }

    enum AppRunState {
        case active      // Open & visible on screen -> green dot
        case minimized   // Running in background/minimized -> amber dot
        case stopped     // Installed, not running yet -> no dot (tap to launch in multitask)
    }

    struct DrawerEntry: Identifiable {
        let id: String
        let displayName: String
        let appInfo: LCAppInfo?
        let runningDockApp: DockAppModel?
        let appModel: LCAppModel?
        let state: AppRunState
    }

    private var drawerEntries: [DrawerEntry] {
        var result: [DrawerEntry] = []
        var matchedDockUUIDs = Set<String>()

        let installedApps = sortManager.sortedApps.isEmpty ? sharedModel.apps : sortManager.sortedApps

        for model in installedApps {
            let modelName = model.appInfo.displayName() ?? model.displayName
            let running = dockManager.apps.first { dockApp in
                if let dockPath = dockApp.appInfo?.relativeBundlePath,
                   let modelPath = model.appInfo.relativeBundlePath,
                   dockPath == modelPath {
                    return true
                }
                if model.uiContainers.contains(where: { $0.folderName == dockApp.appUUID }) {
                    return true
                }
                return dockApp.appName == modelName
            }

            let state: AppRunState
            if let running {
                matchedDockUUIDs.insert(running.appUUID)
                state = dockManager.isAppActive(running) ? .active : .minimized
            } else {
                state = .stopped
            }

            let entryId = model.appInfo.relativeBundlePath ?? model.bundleIdentifier
            result.append(DrawerEntry(
                id: "app-\(entryId)",
                displayName: modelName,
                appInfo: model.appInfo,
                runningDockApp: running,
                appModel: model,
                state: state
            ))
        }

        // Include any running Multitask app not present in installedApps (e.g. hidden app)
        for dockApp in dockManager.apps where !matchedDockUUIDs.contains(dockApp.appUUID) {
            let state: AppRunState = dockManager.isAppActive(dockApp) ? .active : .minimized
            result.append(DrawerEntry(
                id: "dock-\(dockApp.appUUID)",
                displayName: dockApp.appName,
                appInfo: dockApp.appInfo,
                runningDockApp: dockApp,
                appModel: nil,
                state: state
            ))
        }

        // Sort: active first, then minimized/running, then stopped
        return result.sorted { a, b in
            let rank: (AppRunState) -> Int = {
                switch $0 {
                case .active: return 0
                case .minimized: return 1
                case .stopped: return 2
                }
            }
            return rank(a.state) < rank(b.state)
        }
    }

    public var body: some View {
        ZStack {
            if useClassicOldDock {
                classicOriginalDockView
            } else {
                unifiedElongatingDockView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onAppear { rotationLocked = LCHostOrientationLock.isLocked }
    }

    /// Single continuous dark frosted pill driven by UIKit frame spring (zero double-animation delay).
    private var unifiedElongatingDockView: some View {
        let corner: CGFloat = 22
        return ZStack {
            if dockManager.isCollapsed {
                collapsedSideHandleBar
                    .transition(.opacity)
            } else if dockManager.isHorizontalExpanded {
                expandedHorizontalDrawerBar
                    .transition(.opacity)
            } else {
                expandedVerticalDrawerBar
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(dockManager.isCollapsed ? 0.68 : 0.60))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(dockManager.isCollapsed ? 0.32 : 0.26), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.36), radius: 10, y: 4)
        .animation(.easeOut(duration: 0.14), value: dockManager.isCollapsed)
        .animation(.easeOut(duration: 0.14), value: dockManager.isHorizontalExpanded)
    }

    /// Original upstream LiveContainer Multitask Dock (verbatim):
    /// Blue rounded-square chevron button when collapsed; gray Collapse +
    /// Minimize All + running AppIconView stack inside a dark rounded card when expanded.
    private var classicOriginalDockView: some View {
        let isHidden = dockManager.isDockHidden
        return VStack(spacing: 8) {
            if dockManager.isCollapsed {
                classicOriginalCollapsedButton
            } else {
                classicOriginalExpandedList
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 15)
                .fill(Color.black.opacity(isHidden ? 0.3 : 0.7))
                .overlay(
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(Color.white.opacity(isHidden ? 0.1 : 0.3), lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    let t = value.translation
                    if dockManager.liveDragStartCenter == nil && abs(t.height) > 6 && abs(t.height) >= abs(t.width) {
                        dockManager.beginLiveDockDrag()
                        dockManager.liveDragStartCenter = dockManager.currentDockCenter()
                    }
                    if let start = dockManager.liveDragStartCenter {
                        dockManager.updateLiveDockDrag(toCenterY: start.y + t.height)
                    }
                }
                .onEnded { value in
                    let t = value.translation
                    let start = dockManager.liveDragStartCenter
                    dockManager.liveDragStartCenter = nil
                    if let start {
                        dockManager.endLiveDockDrag(toCenterY: start.y + t.height)
                        dockManager.persistDockCenterY(start.y + t.height)
                    } else {
                        // Original LiveContainer horizontal gestures:
                        // - Swipe toward nearest edge: hide dock to side
                        // - Swipe inward when hidden: show dock from hidden
                        // - Long swipe across screen: snap dock to opposite side (left <-> right)
                        let onRight = dockManager.isClassicOnRightSide
                        let screenW = dockManager.keyWindow?.bounds.width ?? UIScreen.main.bounds.width
                        if dockManager.isDockHidden {
                            if (onRight && t.width < -16) || (!onRight && t.width > 16) {
                                dockManager.showDockFromHidden()
                            }
                        } else if abs(t.width) > screenW * 0.35 {
                            dockManager.setClassicDockSide(onRight: t.width > 0)
                        } else if (onRight && t.width > 24) || (!onRight && t.width < -24) {
                            dockManager.hideDockToSide()
                        }
                    }
                }
        )
    }

    private var classicOriginalCollapsedButton: some View {
        let iconSize = dockManager.adaptiveIconSize
        let isHidden = dockManager.isDockHidden
        let topColor = Color.blue.opacity(isHidden ? 0.4 : 0.8)
        let bottomColor = Color.blue.opacity(isHidden ? 0.3 : 0.6)
        return ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [topColor, bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: iconSize, height: iconSize)

            Image(systemName: isHidden ? "eye.slash" : "chevron.up")
                .foregroundColor(.white)
                .font(.system(size: iconSize * 0.4, weight: .bold))
                .shadow(color: .black.opacity(0.3), radius: 1, x: 0, y: 1)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(isHidden ? 0.2 : 0.3), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 3, x: 0, y: 2)
        .onTapGesture {
            if dockManager.isDockHidden {
                dockManager.showDockFromHidden()
            } else {
                dockManager.toggleDockCollapse()
            }
        }
    }

    private var classicOriginalExpandedList: some View {
        let iconSize = dockManager.adaptiveIconSize
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.8))
                        .frame(width: iconSize, height: iconSize)
                    Image(systemName: "chevron.down")
                        .foregroundColor(.white)
                        .font(.system(size: iconSize * 0.4, weight: .semibold))
                }
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.2), lineWidth: 1))
                .onTapGesture {
                    dockManager.toggleDockCollapse()
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.8))
                        .frame(width: iconSize, height: iconSize)
                    Image(systemName: "rectangle.stack.badge.minus")
                        .foregroundColor(.white)
                        .font(.system(size: iconSize * 0.4, weight: .semibold))
                }
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.2), lineWidth: 1))
                .onTapGesture {
                    dockManager.minimizeAllWindows()
                }

                ForEach(dockManager.apps) { app in
                    AppIconView(
                        app: app,
                        isActive: dockManager.isAppActive(app),
                        activeDotColor: Color(red: 48/255, green: 209/255, blue: 88/255)
                    )
                }
            }
        }
        .clipped()
    }

    /// Dim the collapsed handle after a short idle period (it stays
    /// faintly visible so its position is still discoverable).
    private func scheduleHandleDim() {
        handleDimWork?.cancel()
        let work = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.6)) {
                handleLit = false
            }
        }
        handleDimWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func lightHandle() {
        handleDimWork?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            handleLit = true
        }
        scheduleHandleDim()
    }

    /// Always-visible floating pop-up icon inside the continuous 44x44 circle.
    /// - 1 tap: expand Vertical Dock (đh dọc)
    /// - 2 taps: quick-switch between running apps
    /// - Immediate drag: move freely & snap to any of the 4 edges
    /// - Hold at edge: open Multitask App Switcher (đa nhiệm)
    /// - Hold at edge + swipe left: expand Horizontal Dock (đh ngang)
    /// - Hold at edge + swipe up / down: switch to previous / next app
    private var collapsedSideHandleBar: some View {
        let hasActiveApp = dockManager.apps.contains { dockManager.isAppActive($0) }
        return ZStack(alignment: .topTrailing) {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white.opacity(0.95))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if hasActiveApp {
                Circle()
                    .fill(Color(red: 48/255, green: 209/255, blue: 88/255))
                    .frame(width: 8, height: 8)
                    .overlay {
                        Circle().stroke(Color.black.opacity(0.6), lineWidth: 1)
                    }
                    .padding(6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            if let pending = pendingSingleTapWork {
                pending.cancel()
                pendingSingleTapWork = nil
                dockManager.quickSwitchRunningApp(direction: 1)
            } else {
                let work = DispatchWorkItem {
                    pendingSingleTapWork = nil
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dockManager.expandDock(horizontal: false)
                }
                pendingSingleTapWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.17, execute: work)
            }
        }
    }

    /// Expanded horizontal floating dock (đh ngang) triggered by Hold + Swipe Left from the edge.
    private var expandedHorizontalDrawerBar: some View {
        let entries = drawerEntries
        return HStack(spacing: 8) {
            // Quick Multitask Switcher button
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dockManager.showAppSwitcher()
            } label: {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white.opacity(0.90))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(entries) { entry in
                        drawerAppRow(entry)
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dockManager.setDockCollapsed(true)
            } label: {
                Image(systemName: "chevron.compact.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 24, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Expanded vertical drawer content inside the continuous elongating capsule.
    private var expandedVerticalDrawerBar: some View {
        let isMaxVisible = dockManager.hasMaximizedVisibleWindow()
        return VStack(spacing: 6) {
            panelSegmentToggle

            Group {
                if dockManager.dockPanelMode == .actions {
                    actionsPanel
                        .transition(.opacity)
                } else {
                    appsStrip(isMaxVisible: isMaxVisible)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // Generous bottom close button (always tappable even inside fullscreen guest apps)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dockManager.setDockCollapsed(true)
            } label: {
                Image(systemName: "chevron.compact.up")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.22), value: dockManager.dockPanelMode)
    }

    /// Two-segment switch between the app slider and the quick-actions panel.
    private var panelSegmentToggle: some View {
        VStack(spacing: 3) {
            segmentButton(icon: "square.grid.2x2.fill", selected: dockManager.dockPanelMode == .apps) {
                dockManager.dockPanelMode = .apps
            }
            segmentButton(icon: "slider.horizontal.3", selected: dockManager.dockPanelMode == .actions) {
                dockManager.dockPanelMode = .actions
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func segmentButton(icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.22)) {
                action()
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(selected ? .black : .white)
                .frame(width: 40, height: 28)
                .background(selected ? Color.white : Color.white.opacity(0.001), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Compact scrollable list of ALL apps (active/minimized/stopped) with the
    /// fixed Minimize/Restore and Close All controls.
    private func appsStrip(isMaxVisible: Bool) -> some View {
        VStack(spacing: 6) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(drawerEntries) { entry in
                        DrawerAppItemView(entry: entry)
                    }
                }
                .padding(.vertical, 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .id(dockManager.activeStateVersion)
            .onTapGesture {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.22)) {
                    dockManager.dockPanelMode = .actions
                }
            }

            // Fixed divider separating scrollable apps from pinned trailing controls
            Rectangle()
                .fill(Color.white.opacity(0.22))
                .frame(width: 28, height: 1)

            // Minimize / Restore from Fullscreen button
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                dockManager.restoreOrMinimizeFrontWindow()
                dockManager.setDockCollapsed(true)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color(red: 10/255, green: 132/255, blue: 1.0).opacity(0.88))
                        .frame(width: 38, height: 38)
                    Image(systemName: isMaxVisible ? "arrow.down.right.and.arrow.up.left" : "minus.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                }
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            }
            .buttonStyle(.plain)

            // Fixed "Close / Minimize All Pop-ups" button (1 tap = minimize all, 2 taps = close/delete all)
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(red: 1.0, green: 59/255, blue: 48/255).opacity(0.88))
                    .frame(width: 38, height: 38)
                Image(systemName: "xmark.rectangle.portrait")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                dockManager.closeAllWindows()
                dockManager.setDockCollapsed(true)
            }
            .onTapGesture(count: 1) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                dockManager.minimizeAllWindows()
                dockManager.setDockCollapsed(true)
            }
        }
    }

    /// Quick-actions panel (formerly the left quick bar): Install IPA,
    /// Bookmarks tray, Sources, Tweaks.
    private var actionsPanel: some View {
        Group {
            if dockManager.isActionsBookmarksExpanded {
                bookmarksTray
            } else {
                VStack(spacing: 8) {
                    actionButton(symbol: "doc.badge.plus", colors: [Color(red: 56/255, green: 189/255, blue: 248/255), Color(red: 0/255, green: 122/255, blue: 255/255)]) {
                        dockManager.postQuickAction("installIPA")
                    }
                    actionButton(symbol: "bookmark", colors: [Color(red: 255/255, green: 204/255, blue: 0/255), Color(red: 255/255, green: 149/255, blue: 0/255)]) {
                        withAnimation(.easeOut(duration: 0.22)) {
                            dockManager.isActionsBookmarksExpanded = true
                        }
                    }
                    actionButton(symbol: "books.vertical.fill", colors: [Color(red: 99/255, green: 102/255, blue: 241/255), Color(red: 79/255, green: 70/255, blue: 229/255)]) {
                        dockManager.postQuickAction("sources")
                    }
                    actionButton(symbol: "wrench.and.screwdriver.fill", colors: [Color(red: 48/255, green: 209/255, blue: 88/255), Color(red: 28/255, green: 170/255, blue: 90/255)]) {
                        dockManager.postQuickAction("tweaks")
                    }
                }
            }
        }
        .onTapGesture {
            if dockManager.isActionsBookmarksExpanded {
                withAnimation(.easeOut(duration: 0.22)) {
                    dockManager.isActionsBookmarksExpanded = false
                }
            }
        }
    }

    private var bookmarksTray: some View {
        let bookmarkedApps = bookmarkStore.resolvedApps(from: LCAppSortManager.shared.sortedApps)
        return VStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    dockManager.isActionsBookmarksExpanded = false
                }
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 9) {
                    if bookmarkedApps.isEmpty {
                        Text(lcUI("bookmark_empty_hint"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                    } else {
                        ForEach(bookmarkedApps, id: \.self) { app in
                            Button {
                                dockManager.postQuickAction("launchApp", appKey: lcHomeAppKey(app))
                                dockManager.setDockCollapsed(true)
                            } label: {
                                bookmarkIcon(app)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    bookmarkStore.remove(app)
                                } label: {
                                    Label(lcUI("remove_bookmark"), systemImage: "bookmark.slash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    @ViewBuilder
    private func bookmarkIcon(_ app: LCAppModel) -> some View {
        if let uiImg = app.appInfo.iconIsDarkIcon(false) {
            Image(uiImage: uiImg)
                .resizable()
                .scaledToFill()
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 30/255, green: 41/255, blue: 59/255), Color(red: 15/255, green: 23/255, blue: 42/255)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(String((app.appInfo.displayName() ?? app.displayName).prefix(2)).uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
            }
            .frame(width: 38, height: 38)
        }
    }

    private func actionButton(symbol: String, colors: [Color], action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            .frame(width: 40, height: 40)
            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
    }

    public init() {}
}

@available(iOS 16.0, *)
struct DrawerAppItemView: View {
    let entry: MultitaskDockSwiftView.DrawerEntry
    @EnvironmentObject var dockManager: MultitaskDockManager
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false

    private let iconSize: CGFloat = 36

    private var dotColor: Color? {
        switch entry.state {
        case .active: return Color(red: 48/255, green: 209/255, blue: 88/255)   // Vibrant green
        case .minimized: return Color(red: 255/255, green: 159/255, blue: 10/255) // Amber
        case .stopped: return nil
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            iconImage
                .frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.23, style: .continuous))
                .opacity(entry.state == .stopped ? 0.85 : 1.0)
                .shadow(color: .black.opacity(0.32), radius: 5, y: 2)

            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 9, height: 9)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.black.opacity(0.65), lineWidth: 1.5)
                    }
                    .shadow(color: dotColor.opacity(0.75), radius: 3)
                    .offset(x: 2, y: -2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // Single-tap fires immediately (no double-tap delay): bring running pop-up to front, or launch in Multitask mode
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if let running = entry.runningDockApp {
                let _ = dockManager.bringMultitaskViewToFront(uuid: running.appUUID, from: nil)
                dockManager.refreshActiveStates()
                dockManager.setDockCollapsed(true)
            } else if let model = entry.appModel {
                launchApp(model, multitask: true)
            }
        }
        .contextMenu {
            if let running = entry.runningDockApp {
                Button {
                    let _ = dockManager.bringMultitaskViewToFront(uuid: running.appUUID, from: nil)
                    dockManager.refreshActiveStates()
                    dockManager.setDockCollapsed(true)
                } label: {
                    Label(lcUI("show_popup"), systemImage: "macwindow")
                }

                if entry.state == .active {
                    Button {
                        dockManager.minimizeMultitaskWindow(uuid: running.appUUID)
                    } label: {
                        Label(lcUI("minimize_popup"), systemImage: "minus.rectangle")
                    }
                }

                if let model = entry.appModel {
                    Button {
                        launchApp(model, multitask: false)
                    } label: {
                        Label(lcUI("open_fullscreen"), systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }

                Divider()

                Button(role: .destructive) {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    dockManager.closeMultitaskWindow(uuid: running.appUUID)
                } label: {
                    Label(lcUI("close_popup"), systemImage: "xmark.circle")
                }
            } else if let model = entry.appModel {
                Button {
                    launchApp(model, multitask: true)
                } label: {
                    Label(lcUI("open_as_popup_action"), systemImage: "rectangle.on.rectangle")
                }

                Button {
                    launchApp(model, multitask: false)
                } label: {
                    Label("lc.appBanner.run".loc, systemImage: "play.fill")
                }

                Button {
                    openDataFolder(model)
                } label: {
                    Label("lc.appBanner.openDataFolder".loc, systemImage: "folder")
                }
            }
        }
    }

    private func launchApp(_ model: LCAppModel, multitask: Bool) {
        dockManager.setDockCollapsed(true)
        LCAppUsageTracker.shared.recordLaunch(app: model)
        Task {
            do {
                try await model.runApp(multitask: multitask)
            } catch {
                lcShowError(error.localizedDescription)
            }
        }
    }

    private func openDataFolder(_ model: LCAppModel) {
        guard let folderName = model.uiSelectedContainer?.folderName,
              let url = URL(string: "shareddocuments://\(LCPath.dataPath.path)/\(folderName)") else {
            return
        }
        UIApplication.shared.open(url)
    }

    @ViewBuilder
    private var iconImage: some View {
        let useDark = darkModeIcon
        if let uiImg = entry.appInfo?.iconIsDarkIcon(useDark) {
            Image(uiImage: uiImg)
                .resizable()
                .scaledToFill()
                .scaleEffect(1.08)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: iconSize * 0.23, style: .continuous)
                    .fill(Color.gray.opacity(0.35))
                Text(String(entry.displayName.prefix(2)).uppercased())
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }
        }
    }
}

// MARK: - Icon Cache Manager
class IconCacheManager {
    static let shared = IconCacheManager()
    private var cache: [String: UIImage] = [:]
    private let cacheQueue = DispatchQueue(label: "icon.cache.queue", attributes: .concurrent)
    
    private init() {}
    
    func getIcon(for key: String) -> UIImage? {
        return cacheQueue.sync {
            return cache[key]
        }
    }
    
    func setIcon(_ icon: UIImage, for key: String) {
        cacheQueue.async(flags: .barrier) {
            self.cache[key] = icon
        }
    }
    
    func clearCache() {
        cacheQueue.async(flags: .barrier) {
            self.cache.removeAll()
        }
    }
}

// MARK: - App Icon View (with colored active status dot)
@available(iOS 16.0, *)
struct AppIconView: View {
    let app: DockAppModel
    let isActive: Bool
    let activeDotColor: Color
    @State private var appIcon: UIImage?
    @State private var isLoading = true
    @EnvironmentObject var dockManager: MultitaskDockManager
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    
    private let iconSize: CGFloat = 46
    
    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: nil)
            dockManager.refreshActiveStates()
            dockManager.setDockCollapsed(true)
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if isLoading && appIcon == nil {
                        LoadingIconView()
                    } else if let icon = appIcon {
                        Image(uiImage: icon)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(1.08)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.gray.opacity(0.35))
                            Text(String(app.appName.prefix(2)).uppercased())
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.23, style: .continuous))
                .shadow(color: .black.opacity(0.32), radius: 5, y: 2)

                if isActive {
                    Circle()
                        .fill(activeDotColor)
                        .frame(width: 11, height: 11)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.black.opacity(0.65), lineWidth: 1.5)
                        }
                        .shadow(color: activeDotColor.opacity(0.7), radius: 3)
                        .offset(x: 2, y: -2)
                }
            }
        }
        .buttonStyle(.plain)
        .onAppear {
            loadAppIcon()
        }
    }
    
    private func loadAppIcon() {
        let cacheKey = "\(app.appName)_\(app.appUUID)"
        
        if let cachedIcon = IconCacheManager.shared.getIcon(for: cacheKey) {
            self.appIcon = cachedIcon
            self.isLoading = false
            return
        }
        
        DispatchQueue.global(qos: .userInitiated).async {
            var finalIcon: UIImage?
            
            if let appInfo = self.app.appInfo {
                finalIcon = appInfo.iconIsDarkIcon(darkModeIcon)
            } else if let foundAppInfo = AppInfoProvider.shared.findAppInfo(appName: self.app.appName, dataUUID: self.app.appUUID) {
                finalIcon = foundAppInfo.iconIsDarkIcon(darkModeIcon)
            }
            
            DispatchQueue.main.async {
                self.isLoading = false
                if let icon = finalIcon {
                    self.appIcon = icon
                    IconCacheManager.shared.setIcon(icon, for: cacheKey)
                }
            }
        }
    }
}

// MARK: - Loading Icon View
struct LoadingIconView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.gray.opacity(0.3))
            
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                .scaleEffect(0.9)
        }
    }
}

// MARK: - Redesigned Liquid Glass Multitask App Switcher (Long-press on Floating Dock)

@available(iOS 16.0, *)
private struct LCFloatingAppSwitcherOverlay: View {
    @EnvironmentObject var dockManager: MultitaskDockManager
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon: Bool = false
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.46))
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 18) {
                // Header bar
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lcUI("multitask"))
                            .font(lcAppFont(size: 22, weight: .bold))
                            .foregroundColor(.white)
                        Text("\(dockManager.apps.count) \(lcUI("status_popups"))")
                            .font(lcAppFont(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.62))
                    }

                    Spacer()

                    if !dockManager.apps.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            dockManager.minimizeAllWindows()
                            onDismiss()
                        } label: {
                            Image(systemName: "rectangle.stack.badge.minus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            UINotificationFeedbackGenerator().notificationOccurred(.warning)
                            dockManager.closeAllWindows()
                            onDismiss()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Color(red: 1.0, green: 69/255, blue: 58/255))
                                .frame(width: 34, height: 34)
                                .background(Color.red.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.16), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22)
                .padding(.top, 56)

                Spacer(minLength: 10)

                if dockManager.apps.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 38, weight: .light))
                            .foregroundColor(.white.opacity(0.45))
                        Text(lcUI("no_apps_found"))
                            .font(lcAppFont(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .padding(32)
                    .lcLiquidGlass(cornerRadius: 24, variant: .regular, interactive: false, accentGlow: false, shadowRadius: 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(dockManager.apps) { app in
                                switcherCard(for: app)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                    }
                }

                Spacer(minLength: 24)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func switcherCard(for app: DockAppModel) -> some View {
        let isActive = dockManager.isAppActive(app)
        let uiImg = app.appInfo?.iconIsDarkIcon(darkModeIcon)

        return VStack(spacing: 0) {
            // Card top bar
            HStack(spacing: 6) {
                Circle()
                    .fill(isActive ? Color(red: 48/255, green: 209/255, blue: 88/255) : Color(red: 255/255, green: 159/255, blue: 10/255))
                    .frame(width: 8, height: 8)
                Text(isActive ? lcUI("show_popup") : lcUI("minimize_popup"))
                    .font(lcAppFont(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Button {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    dockManager.closeMultitaskWindow(uuid: app.appUUID)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(Color(red: 1.0, green: 69/255, blue: 58/255))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Spacer(minLength: 14)

            // App icon + name
            Group {
                if let uiImg {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.14)
                        Image(systemName: "app.fill")
                            .font(.system(size: 32))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
            }
            .frame(width: 74, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.40), radius: 12, y: 5)

            Text(app.appName)
                .font(lcAppFont(size: 15.5, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .padding(.top, 12)
                .padding(.horizontal, 12)

            Spacer(minLength: 16)

            // Bottom quick action bar
            HStack(spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: nil)
                    dockManager.refreshActiveStates()
                    onDismiss()
                } label: {
                    Text("lc.appBanner.run".loc)
                        .font(lcAppFont(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Color.accentColor.opacity(0.85), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                if isActive {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dockManager.minimizeMultitaskWindow(uuid: app.appUUID)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .frame(width: 196, height: 256)
        .lcLiquidGlass(cornerRadius: 24, variant: .regular, interactive: true, accentGlow: isActive, shadowRadius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: nil)
            dockManager.refreshActiveStates()
            onDismiss()
        }
    }
}
