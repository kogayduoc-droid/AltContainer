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
@available(iOS 16.0, *)
@objc public class MultitaskDockManager: NSObject, ObservableObject {
    @objc public static let shared = MultitaskDockManager()
    
    @Published var apps: [DockAppModel] = []
    @Published var isVisible: Bool = false
    @Published @objc var isCollapsed: Bool = true
    @Published var isDockHidden: Bool = false
    @Published var settingsChanged: Bool = false
    @Published var activeStateVersion: Int = 0

    @objc public var windowHostingView = VirtualWindowsHostView()
    internal var hostingController: UIHostingController<AnyView>?

    public struct Constants {
        // MARK: - Layout & Sizing
        static let defaultDockWidth: CGFloat = 90.0
        static let minAdaptiveDockWidth: CGFloat = 50.0
        static let minAdaptiveIconSize: CGFloat = 10.0
        static let maxIconSize: CGFloat = 100.0
        static let minCollapsedHeight: CGFloat = 180.0
        static let collapsedBarWidth: CGFloat = 48.0
        static let expandedBarHeight: CGFloat = 78.0
        static let expandedHorizontalMargin: CGFloat = 14.0
        static let minCollapsedButtonSize: CGFloat = 44.0
        static let maxCollapsedButtonSize: CGFloat = 80.0
        static let initialDockShowHeight: CGFloat = 180.0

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
        
        static let standardAnimationDuration: TimeInterval = 0.3
        static let longAnimationDuration: TimeInterval = 0.36
        static let shortAnimationDuration1: TimeInterval = 0.15
        static let shortAnimationDuration2: TimeInterval = 0.1
        
        static let standardSpringDamping: CGFloat = 0.82
        static let showHideSpringDamping: CGFloat = 0.78
        static let standardSpringVelocity: CGFloat = 0.35
        static let showHideSpringVelocity: CGFloat = 0.5
        
        static let initialScale: CGFloat = 0.85
        static let bringToFrontScale: CGFloat = 1.02
    }

    public var dockWidth: CGFloat {
        let screenWidth = keyWindow?.bounds.width ?? 390
        if isCollapsed {
            return Constants.collapsedBarWidth
        } else {
            return min(screenWidth - Constants.expandedHorizontalMargin * 2, 540)
        }
    }

    public var adaptiveIconSize: CGFloat {
        return 46.0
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
            if self.isVisible {
                self.updateDockFrame()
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
        }
    }

    private func calculateSideBarFrame() -> CGRect {
        let screenBounds = keyWindow?.bounds ?? UIScreen.main.bounds
        let safeRight = self.safeAreaInsets.right
        if isCollapsed {
            let w = Constants.collapsedBarWidth
            let h = Constants.minCollapsedHeight
            let x = screenBounds.width - max(safeRight, 2) - w
            let y = (screenBounds.height - h) / 2
            return CGRect(x: x, y: y, width: w, height: h)
        } else {
            let margin = max(Constants.expandedHorizontalMargin, safeRight + 6)
            let w = min(screenBounds.width - margin * 2, 540)
            let h = Constants.expandedBarHeight
            let x = screenBounds.width - margin - w
            let y = (screenBounds.height - h) / 2
            return CGRect(x: x, y: y, width: w, height: h)
        }
    }

    private func updateDockFrame(animated: Bool = true) {
        guard let hostingController = hostingController else { return }
        let newFrame = calculateSideBarFrame()
        applyNewFrame(newFrame, for: hostingController, animated: animated)
        if let keyWindow = self.keyWindow {
            keyWindow.bringSubviewToFront(hostingController.view)
        }
    }

    func calculateTargetX(isDockHidden: Bool, isOnRightSide: Bool, dockWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
        return (screenWidth - dockWidth) / 2
    }

    private func applyNewFrame(_ newFrame: CGRect, for hostingController: UIHostingController<AnyView>, animated: Bool) {
        if animated {
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: Constants.standardSpringDamping,
                initialSpringVelocity: Constants.standardSpringVelocity,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                hostingController.view.frame = newFrame
            }
        } else {
            hostingController.view.frame = newFrame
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
        
        // when a fullscreen multitask app is brought to front, optionally hide other windows
        if UserDefaults.lcShared().bool(forKey: "LCMaxOneAppOnStage") && isMaximized {
            MultitaskDockManager.shared.minimizeAllWindows(except: decoratedVC)
        }
        
        if isHidden {
            view.layer.removeAllAnimations()
            view.isHidden = true
            view.transform = .identity
            let origFrame = view.frame
            let pipManager = PiPManager.shared!
            if let decoratedVC = view._viewDelegate(), pipManager.isPiP(withDecoratedVC: decoratedVC) {
                pipManager.stopPiP()
            } else {
                view.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                view.isHidden = false
                let smaller = min(view.frame.size.width, view.frame.size.height)
                view.frame.size = CGSize(width: smaller, height: smaller)
                if let center { view.center = center }
            }
            
            self.bringViewToFront(view, in: window)
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: 1.0,
                initialSpringVelocity: 0,
                options: .curveEaseInOut,
                animations: {
                    view.alpha = 1.0
                    view.transform = .identity
                    view.frame = origFrame
                }
            )
        } else {
            bringViewToFront(view, in: window)
            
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
        DispatchQueue.main.async {
            self.isCollapsed.toggle()
            self.refreshActiveStates()
            self.updateDockFrame()
            self.notifyDockCollapseChanged()
        }
    }

    @objc public func setDockCollapsed(_ collapsed: Bool) {
        DispatchQueue.main.async {
            guard self.isCollapsed != collapsed else { return }
            self.isCollapsed = collapsed
            self.refreshActiveStates()
            self.updateDockFrame()
            self.notifyDockCollapseChanged()
        }
    }
    
    @objc public func notifyDockCollapseChanged() {
        self.updateDockFrame()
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
            if dockManager.isCollapsed {
                collapsedSideHandleBar
            } else {
                expandedHorizontalDrawerBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: dockManager.isCollapsed)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: dockManager.apps.count)
    }

    /// Fixed vertical pill bar on the right edge (compact 4.5x54 visual pill with large 48x180 invisible touch hitbox).
    /// Swipe left or tap to elongate into the full all-apps drawer.
    private var collapsedSideHandleBar: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Capsule()
                .fill(Color.white.opacity(0.88))
                .frame(width: 4.5, height: 54)
                .shadow(color: .black.opacity(0.45), radius: 3, x: -1, y: 0)
                .padding(.trailing, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.001))
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dockManager.setDockCollapsed(false)
        }
        .gesture(
            DragGesture(minimumDistance: 4)
                .onEnded { value in
                    if value.translation.width < -6 {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dockManager.setDockCollapsed(false)
                    }
                }
        )
    }

    /// Elongated horizontal frosted-glass drawer: scrollable list of ALL apps (active/minimized/stopped)
    /// + Minimize/Restore button + Close All button + side collapse handle pinned at the right end.
    private var expandedHorizontalDrawerBar: some View {
        let isMaxVisible = dockManager.hasMaximizedVisibleWindow()
        return HStack(spacing: 8) {
            // Scrollable list of ALL apps (both running and not running)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(drawerEntries) { entry in
                        DrawerAppItemView(entry: entry)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
            .id(dockManager.activeStateVersion)

            // Fixed divider separating scrollable apps from pinned trailing controls
            Rectangle()
                .fill(Color.white.opacity(0.22))
                .frame(width: 1, height: 36)

            // Minimize / Restore from Fullscreen button
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                dockManager.restoreOrMinimizeFrontWindow()
                dockManager.setDockCollapsed(true)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 10/255, green: 132/255, blue: 1.0).opacity(0.88))
                        .frame(width: 44, height: 44)
                    Image(systemName: isMaxVisible ? "arrow.down.right.and.arrow.up.left" : "minus.rectangle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                }
                .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
            }
            .buttonStyle(.plain)

            // Fixed "Close / Minimize All Pop-ups" button (1 tap = minimize all, 2 taps = close/delete all)
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(red: 1.0, green: 59/255, blue: 48/255).opacity(0.88))
                    .frame(width: 44, height: 44)
                Image(systemName: "xmark.rectangle.portrait")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
            }
            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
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

            // Vertical collapse handle at the right edge (tap or swipe right to collapse)
            Capsule()
                .fill(Color.white.opacity(0.45))
                .frame(width: 4.5, height: 34)
                .padding(.horizontal, 3)
                .contentShape(Rectangle())
                .onTapGesture {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dockManager.setDockCollapsed(true)
                }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier { content in
            if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
                content.glassEffect(.regular, in: .rect(cornerRadius: 24))
            } else {
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.26), lineWidth: 0.6)
                    }
            }
        }
        .shadow(color: .black.opacity(0.38), radius: 18, y: 8)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if value.translation.width > 18 {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dockManager.setDockCollapsed(true)
                    }
                }
        )
    }
    
    public init() {}
}

@available(iOS 16.0, *)
struct DrawerAppItemView: View {
    let entry: MultitaskDockSwiftView.DrawerEntry
    @EnvironmentObject var dockManager: MultitaskDockManager
    @AppStorage("LCiOS18IconStyle", store: LCUtils.appGroupUserDefault) private var iconStyle: String = "light"
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false

    private let iconSize: CGFloat = 46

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
                    .frame(width: 11, height: 11)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.black.opacity(0.65), lineWidth: 1.5)
                    }
                    .shadow(color: dotColor.opacity(0.75), radius: 3)
                    .offset(x: 3, y: -3)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            // Double-tap: close/terminate this app's running pop-up
            if let running = entry.runningDockApp {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                dockManager.closeMultitaskWindow(uuid: running.appUUID)
            }
        }
        .onTapGesture(count: 1) {
            // Single-tap: bring running pop-up to front, or launch in Multitask pop-up mode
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
        let useDark = (iconStyle == "dark") || darkModeIcon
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
                        .offset(x: 3, y: -3)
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
