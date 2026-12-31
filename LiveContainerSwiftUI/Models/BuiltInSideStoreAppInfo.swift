//
//  BuiltInSideStoreAppInfo.swift
//  LiveContainer
//
//  Created by s s on 2026/4/12.
//

final class BuiltInSideStoreAppInfo : LCAppInfo {
    static let shared = BuiltInSideStoreAppInfo()

    static var isAvailable: Bool {
        if UserDefaults.sideStoreExist() {
            return true
        }
        let fm = FileManager.default
        let directPath = Bundle.main.bundleURL
            .appendingPathComponent("Frameworks/SideStoreApp.framework").path
        if fm.fileExists(atPath: directPath) {
            return true
        }
        let parentPath = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Frameworks/SideStoreApp.framework").path
        return fm.fileExists(atPath: parentPath)
    }

    private override init() {
        let directURL = Bundle.main.bundleURL.appendingPathComponent("Frameworks/SideStoreApp.framework")
        if FileManager.default.fileExists(atPath: directURL.path) {
            super.init(bundlePath: directURL.path)
        } else {
            let parentURL = Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Frameworks/SideStoreApp.framework")
            super.init(bundlePath: parentURL.path)
        }
    }
    
    override func iconIsDarkIcon(_ isDarkIcon: Bool) -> UIImage! {
        if isDarkIcon {
            if let cachedIconDark {
                return cachedIconDark
            }
            
        } else {
            if let cachedIcon {
                return cachedIcon
            }
        }

        let iconCacheUrl = ensureAndGetIconCacheFolder()
        let cachedIconURL = iconCacheUrl?.appendingPathComponent(
            isDarkIcon ? "LCAppIconDark.png" : "LCAppIconLight.png"
        )
        
        var ans: UIImage? = nil
        if let cachedIconURL, FileManager.default.fileExists(atPath: cachedIconURL.path) {
            ans = UIImage(contentsOfFile: cachedIconURL.path)
        }
        
        if let ans {
            if isDarkIcon {
                cachedIconDark = ans
            } else {
                cachedIcon = ans
            }
            return ans
        }
        
        ans = UIImage.generateIcon(forBundleURL: URL(fileURLWithPath: bundlePath()), style: isDarkIcon ? .Dark : .Light, hasBorder: true)
        if ans == nil {
            let base = URL(fileURLWithPath: bundlePath())
            for name in ["AppIcon60x60@3x.png", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"] {
                let candidate = base.appendingPathComponent(name)
                if let img = UIImage(contentsOfFile: candidate.path) {
                    ans = img
                    break
                }
            }
        }
        if let ans, let cachedIconURL {
            saveCGImage(ans.cgImage, cachedIconURL)
        }
        
        if isDarkIcon {
            cachedIconDark = ans
        } else {
            cachedIcon = ans
        }

        return ans;
    }
    
    override var lastLaunched: Date!{
        get {
            return nil
        }
        
        set {
            
        }
    }
    
    private func ensureAndGetIconCacheFolder() -> URL? {
        let directory = LCPath.docPath
            .appendingPathComponent("SideStore/Library/Caches", isDirectory: true)
            .appendingPathComponent("BuiltInSideStoreIconCache", isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return nil
            }
        }
        return directory
    }
}
