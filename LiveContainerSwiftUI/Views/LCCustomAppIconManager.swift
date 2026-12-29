//
//  LCCustomAppIconManager.swift
//  LiveContainerSwiftUI
//
//  Allows replacing any app's Home Screen icon with a custom Photo, animated GIF,
//  or looping short Video, persisted in the App Group container.
//

import Foundation
import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

struct LCCustomAppIconEntry: Codable, Equatable {
    var fileName: String
    var mediaType: String   // "image", "gif", "video"
    var version: Int
}

final class LCCustomAppIconManager: ObservableObject {
    static let shared = LCCustomAppIconManager()

    private let storageKey = "LCiOS18CustomAppIcons_v1"
    @Published private(set) var entries: [String: LCCustomAppIconEntry] = [:]

    private init() {
        load()
    }

    private func load() {
        if let data = LCUtils.appGroupUserDefault.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: LCCustomAppIconEntry].self, from: data) {
            entries = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            LCUtils.appGroupUserDefault.set(data, forKey: storageKey)
        }
    }

    static var iconsDirectory: URL? {
        guard let base = LCSharedUtils.appGroupPath() else { return nil }
        let dir = base.appendingPathComponent("LiveContainer/CustomAppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func entry(for appKey: String) -> LCCustomAppIconEntry? {
        entries[appKey]
    }

    func fileURL(for appKey: String) -> URL? {
        guard let entry = entries[appKey],
              let dir = Self.iconsDirectory else { return nil }
        let url = dir.appendingPathComponent(entry.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func setCustomIcon(for appKey: String, sourceURL: URL, mediaType: String) {
        guard let dir = Self.iconsDirectory else { return }
        let safeKey = appKey
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let ext: String
        switch mediaType {
        case "gif": ext = "gif"
        case "video": ext = sourceURL.pathExtension.isEmpty ? "mp4" : sourceURL.pathExtension.lowercased()
        default: ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        }
        let nextVer = (entries[appKey]?.version ?? 0) + 1
        let fileName = "\(safeKey)_\(nextVer).\(ext)"
        let destURL = dir.appendingPathComponent(fileName)

        // Clean up previous file if any
        if let old = entries[appKey] {
            let oldURL = dir.appendingPathComponent(old.fileName)
            try? FileManager.default.removeItem(at: oldURL)
        }

        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            DispatchQueue.main.async {
                self.entries[appKey] = LCCustomAppIconEntry(fileName: fileName, mediaType: mediaType, version: nextVer)
                self.save()
            }
        } catch {
            // Ignore copy errors cleanly
        }
    }

    func removeCustomIcon(for appKey: String) {
        if let old = entries[appKey], let dir = Self.iconsDirectory {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(old.fileName))
        }
        entries.removeValue(forKey: appKey)
        save()
    }
}

final class LCCustomAppIconPickerPresenter: NSObject, PHPickerViewControllerDelegate {
    static let shared = LCCustomAppIconPickerPresenter()
    private var targetAppKey: String?

    func presentPicker(for appKey: String) {
        targetAppKey = appKey
        DispatchQueue.main.async {
            guard let rootVC = Self.topViewController() else { return }
            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.selectionLimit = 1
            config.filter = .any(of: [.images, .videos])
            config.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            rootVC.present(picker, animated: true)
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let appKey = targetAppKey, let provider = results.first?.itemProvider else { return }
        targetAppKey = nil

        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.gif.identifier) { url, _ in
                guard let url else { return }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
                try? FileManager.default.copyItem(at: url, to: tmp)
                LCCustomAppIconManager.shared.setCustomIcon(for: appKey, sourceURL: tmp, mediaType: "gif")
                try? FileManager.default.removeItem(at: tmp)
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                guard let url else { return }
                let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".\(ext)")
                try? FileManager.default.copyItem(at: url, to: tmp)
                LCCustomAppIconManager.shared.setCustomIcon(for: appKey, sourceURL: tmp, mediaType: "video")
                try? FileManager.default.removeItem(at: tmp)
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                guard let url else { return }
                let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".\(ext)")
                try? FileManager.default.copyItem(at: url, to: tmp)
                LCCustomAppIconManager.shared.setCustomIcon(for: appKey, sourceURL: tmp, mediaType: "image")
                try? FileManager.default.removeItem(at: tmp)
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
        var vc = keyWindow?.rootViewController
        while let presented = vc?.presentedViewController {
            vc = presented
        }
        return vc
    }
}
