//
//  LCAppFeaturesStore.swift
//  LiveContainerSwiftUI
//
//  AltContainer Group A signature features:
//  - LCAppCustomizationManager: Custom Display Names & Starred Favorites
//  - LCAppUsageTracker: On-device Screen Time, Daily Streaks & Recently Played
//  - LCWallpaperLibraryStore: Saved Wallpapers Gallery (Photo / GIF / Video)
//  - LCScreenTimeView: Liquid Glass Screen Time & Streak analytics UI
//

import AVFoundation
import Foundation
import ImageIO
import SwiftUI
import UIKit

// MARK: - Custom App Name & Favorites Manager

final class LCAppCustomizationManager: ObservableObject {
    static let shared = LCAppCustomizationManager()

    private let namesKey = "LCAltCustomAppNames_v1"
    private let favoritesKey = "LCAltFavoriteAppKeys_v1"

    @Published private(set) var customNames: [String: String] = [:]
    @Published private(set) var favoriteKeys: [String] = []

    private init() {
        load()
    }

    func load() {
        let d = LCUtils.appGroupUserDefault
        customNames = (d.dictionary(forKey: namesKey) as? [String: String]) ?? [:]
        favoriteKeys = d.stringArray(forKey: favoritesKey) ?? []
    }

    private func save() {
        let d = LCUtils.appGroupUserDefault
        d.set(customNames, forKey: namesKey)
        d.set(favoriteKeys, forKey: favoritesKey)
    }

    func displayName(for model: LCAppModel) -> String {
        let key = lcHomeAppKey(model)
        if let custom = customNames[key], !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return custom
        }
        return model.appInfo.displayName() ?? model.displayName
    }

    func hasCustomName(for model: LCAppModel) -> Bool {
        let key = lcHomeAppKey(model)
        return customNames[key] != nil
    }

    func setCustomName(_ name: String?, for model: LCAppModel) {
        let key = lcHomeAppKey(model)
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            customNames.removeValue(forKey: key)
        } else {
            customNames[key] = trimmed
        }
        save()
    }

    func isFavorite(_ model: LCAppModel) -> Bool {
        favoriteKeys.contains(lcHomeAppKey(model))
    }

    func toggleFavorite(_ model: LCAppModel) {
        let key = lcHomeAppKey(model)
        if let idx = favoriteKeys.firstIndex(of: key) {
            favoriteKeys.remove(at: idx)
        } else {
            favoriteKeys.insert(key, at: 0)
        }
        save()
    }

    func favoriteApps(from apps: [LCAppModel]) -> [LCAppModel] {
        let byKey = Dictionary(apps.map { (lcHomeAppKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        return favoriteKeys.compactMap { byKey[$0] }
    }
}

// MARK: - On-Device Screen Time, Streaks & Recently Played Tracker

struct LCUsageRecord: Codable {
    /// Day string ("yyyy-MM-dd") -> [appKey: seconds]
    var dailySeconds: [String: [String: TimeInterval]] = [:]
    /// Ordered list of recently opened app keys (most recent first)
    var recentAppKeys: [String] = []
    /// Cached names so uninstalled apps still render nicely in history
    var cachedNames: [String: String] = [:]
}

enum LCUsageSpan: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return lcUI("screen_time_day")
        case .week: return lcUI("screen_time_week")
        case .month: return lcUI("screen_time_month")
        case .year: return lcUI("screen_time_year")
        }
    }

    var dayCount: Int {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        case .year: return 365
        }
    }
}

final class LCAppUsageTracker: ObservableObject {
    static let shared = LCAppUsageTracker()
    private let storageKey = "LCAltScreenTimeLog_v1"

    @Published private(set) var record = LCUsageRecord()
    private var activeAppKey: String?
    private var activeStartedAt: Date?
    private var pulseTimer: Timer?

    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private init() {
        load()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(flushActiveSession),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
    }

    func load() {
        if let data = LCUtils.appGroupUserDefault.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(LCUsageRecord.self, from: data) {
            record = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(record) {
            LCUtils.appGroupUserDefault.set(data, forKey: storageKey)
        }
    }

    static func dayKey(for date: Date = Date()) -> String {
        dayFormatter.string(from: date)
    }

    func recordLaunch(app: LCAppModel) {
        flushActiveSession()
        let key = lcHomeAppKey(app)
        let name = LCAppCustomizationManager.shared.displayName(for: app)
        record.cachedNames[key] = name

        record.recentAppKeys.removeAll { $0 == key }
        record.recentAppKeys.insert(key, at: 0)
        if record.recentAppKeys.count > 24 {
            record.recentAppKeys = Array(record.recentAppKeys.prefix(24))
        }

        // Guarantee at least 60s credit on launch so standalone relaunches still appear in Screen Time
        addSeconds(60, forKey: key, on: Date())
        activeAppKey = key
        activeStartedAt = Date()
        startPulseTimer()
        save()
    }

    private func startPulseTimer() {
        pulseTimer?.invalidate()
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.pulseActiveSession()
        }
    }

    private func pulseActiveSession() {
        guard let key = activeAppKey, let started = activeStartedAt else { return }
        if #available(iOS 16.0, *), !MultitaskDockManager.shared.hasAnyVisibleWindow() {
            flushActiveSession()
            return
        }
        let now = Date()
        let elapsed = now.timeIntervalSince(started)
        if elapsed >= 5 && elapsed <= 3600 {
            addSeconds(elapsed, forKey: key, on: now)
            activeStartedAt = now
            save()
        }
    }

    @objc func flushActiveSession() {
        guard let key = activeAppKey, let started = activeStartedAt else { return }
        let now = Date()
        let elapsed = now.timeIntervalSince(started)
        if elapsed >= 3 && elapsed <= 7200 {
            addSeconds(elapsed, forKey: key, on: now)
            save()
        }
        activeAppKey = nil
        activeStartedAt = nil
        pulseTimer?.invalidate()
        pulseTimer = nil
    }

    private func addSeconds(_ seconds: TimeInterval, forKey key: String, on date: Date) {
        let dk = Self.dayKey(for: date)
        var dayMap = record.dailySeconds[dk] ?? [:]
        dayMap[key, default: 0] += seconds
        record.dailySeconds[dk] = dayMap
    }

    func resetHistory() {
        flushActiveSession()
        record = LCUsageRecord()
        save()
    }

    func recentApps(from apps: [LCAppModel], limit: Int = 8) -> [LCAppModel] {
        let byKey = Dictionary(apps.map { (lcHomeAppKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        let resolved = record.recentAppKeys.compactMap { byKey[$0] }
        if !resolved.isEmpty {
            return Array(resolved.prefix(limit))
        }
        return Array(apps.prefix(limit))
    }

    /// Consecutive days with at least 1 recorded usage session ending today or yesterday.
    var currentStreakDays: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var streak = 0
        var offset = 0
        while offset < 365 {
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { break }
            let dk = Self.dayKey(for: date)
            let total = (record.dailySeconds[dk]?.values.reduce(0, +)) ?? 0
            if total > 0 {
                streak += 1
                offset += 1
            } else if offset == 0 {
                // Allow streak to continue if user hasn't opened an app yet today but did yesterday
                offset += 1
            } else {
                break
            }
        }
        return streak
    }

    func totalSeconds(in span: LCUsageSpan) -> TimeInterval {
        dailyTotals(in: span).reduce(0) { $0 + $1.seconds }
    }

    func dailyTotals(in span: LCUsageSpan) -> [(label: String, seconds: TimeInterval)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = span.dayCount
        let shortDay = DateFormatter()
        shortDay.dateFormat = days <= 7 ? "E" : "d/M"

        if days == 1 {
            let dk = Self.dayKey(for: today)
            let total = (record.dailySeconds[dk]?.values.reduce(0, +)) ?? 0
            return [(shortDay.string(from: today), total)]
        }

        let bucketCount = min(days, 7)
        let daysPerBucket = max(1, days / bucketCount)
        var result: [(String, TimeInterval)] = []

        for b in (0..<bucketCount).reversed() {
            var sum: TimeInterval = 0
            var labelDate = today
            for d in 0..<daysPerBucket {
                let offset = -(b * daysPerBucket + d)
                if let dt = cal.date(byAdding: .day, value: offset, to: today) {
                    if d == 0 { labelDate = dt }
                    let dk = Self.dayKey(for: dt)
                    sum += (record.dailySeconds[dk]?.values.reduce(0, +)) ?? 0
                }
            }
            result.append((shortDay.string(from: labelDate), sum))
        }
        return result
    }

    func perAppTotals(in span: LCUsageSpan) -> [(appKey: String, seconds: TimeInterval)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var totals: [String: TimeInterval] = [:]
        for offset in 0..<span.dayCount {
            if let dt = cal.date(byAdding: .day, value: -offset, to: today) {
                let dk = Self.dayKey(for: dt)
                if let dayMap = record.dailySeconds[dk] {
                    for (k, v) in dayMap {
                        totals[k, default: 0] += v
                    }
                }
            }
        }
        return totals
            .filter { $0.value > 0 }
            .sorted { $0.value > $1.value }
            .map { ($0.key, $0.value) }
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let totalMin = Int(round(seconds / 60))
        if totalMin < 1 { return "0m" }
        let hours = totalMin / 60
        let mins = totalMin % 60
        if hours == 0 { return "\(mins)m" }
        if mins == 0 { return "\(hours)h" }
        return "\(hours)h \(mins)m"
    }
}

// MARK: - Saved Wallpaper Library Store

struct LCSavedWallpaperItem: Codable, Identifiable, Equatable {
    let id: String
    var filename: String
    var thumbnail: String
    var mediaType: String   // "image", "gif", "video"
    var createdAt: Date
}

final class LCWallpaperLibraryStore: ObservableObject {
    static let shared = LCWallpaperLibraryStore()
    private let metaFile = "WallpapersLibrary_v1.json"

    @Published private(set) var items: [LCSavedWallpaperItem] = []

    static var libraryDir: URL {
        let dir = LCPath.docPath.appendingPathComponent("WallpaperLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private init() {
        load()
    }

    func load() {
        let metaURL = Self.libraryDir.appendingPathComponent(metaFile)
        if let data = try? Data(contentsOf: metaURL),
           let decoded = try? JSONDecoder().decode([LCSavedWallpaperItem].self, from: data) {
            items = decoded.filter {
                FileManager.default.fileExists(atPath: Self.libraryDir.appendingPathComponent($0.filename).path)
            }
        }
    }

    private func save() {
        let metaURL = Self.libraryDir.appendingPathComponent(metaFile)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }

    func thumbnailImage(for item: LCSavedWallpaperItem) -> UIImage? {
        let url = Self.libraryDir.appendingPathComponent(item.thumbnail)
        return UIImage(contentsOfFile: url.path)
    }

    func addCopy(from savedURL: URL, mediaType: String) {
        let fm = FileManager.default
        let id = UUID().uuidString
        let ext = savedURL.pathExtension.isEmpty ? (mediaType == "video" ? "mp4" : (mediaType == "gif" ? "gif" : "jpg")) : savedURL.pathExtension.lowercased()
        let fileName = "wp_\(id).\(ext)"
        let thumbName = "thumb_\(id).jpg"
        let destURL = Self.libraryDir.appendingPathComponent(fileName)
        let thumbURL = Self.libraryDir.appendingPathComponent(thumbName)

        do {
            try fm.copyItem(at: savedURL, to: destURL)
            if let thumb = generateThumbnail(url: destURL, mediaType: mediaType),
               let jpeg = thumb.jpegData(compressionQuality: 0.78) {
                try? jpeg.write(to: thumbURL, options: .atomic)
            }
            let entry = LCSavedWallpaperItem(
                id: id,
                filename: fileName,
                thumbnail: thumbName,
                mediaType: mediaType,
                createdAt: Date()
            )
            DispatchQueue.main.async {
                self.items.insert(entry, at: 0)
                if self.items.count > 16 {
                    let removed = self.items.removeLast()
                    try? fm.removeItem(at: Self.libraryDir.appendingPathComponent(removed.filename))
                    try? fm.removeItem(at: Self.libraryDir.appendingPathComponent(removed.thumbnail))
                }
                self.save()
            }
        } catch {
            // Best-effort library save
        }
    }

    func apply(_ item: LCSavedWallpaperItem) {
        let src = Self.libraryDir.appendingPathComponent(item.filename)
        guard FileManager.default.fileExists(atPath: src.path) else { return }
        _ = try? LCWallpaperManager.saveWallpaper(from: src, forcedType: item.mediaType, saveToLibrary: false)
    }

    func delete(_ item: LCSavedWallpaperItem) {
        let fm = FileManager.default
        try? fm.removeItem(at: Self.libraryDir.appendingPathComponent(item.filename))
        try? fm.removeItem(at: Self.libraryDir.appendingPathComponent(item.thumbnail))
        items.removeAll { $0.id == item.id }
        save()
    }

    private func generateThumbnail(url: URL, mediaType: String) -> UIImage? {
        if mediaType == "video" {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 240, height: 360)
            if let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.1, preferredTimescale: 600), actualTime: nil) {
                return UIImage(cgImage: cg)
            }
            return nil
        }
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 320,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }
        return UIImage(contentsOfFile: url.path)
    }
}

// MARK: - Liquid Glass Screen Time Analytics View

struct LCScreenTimeView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var tracker = LCAppUsageTracker.shared
    @ObservedObject private var customizer = LCAppCustomizationManager.shared
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"
    @State private var selectedSpan: LCUsageSpan = .week
    @State private var confirmReset = false

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    var body: some View {
        let total = tracker.totalSeconds(in: selectedSpan)
        let buckets = tracker.dailyTotals(in: selectedSpan)
        let maxBucket = max(60, buckets.map(\.seconds).max() ?? 60)
        let appRows = tracker.perAppTotals(in: selectedSpan)
        let appByKey = Dictionary(sharedModel.apps.map { (lcHomeAppKey($0), $0) }, uniquingKeysWith: { first, _ in first })

        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("", selection: $selectedSpan) {
                        ForEach(LCUsageSpan.allCases) { span in
                            Text(span.title).tag(span)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lcUI("screen_time_total"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(LCAppUsageTracker.formatDuration(total))
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "flame.fill")
                                .foregroundColor(.orange)
                            Text("\(tracker.currentStreakDays) \(lcUI("screen_time_days"))")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                    }

                    // Bar chart
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(Array(buckets.enumerated()), id: \.offset) { _, b in
                            let ratio = CGFloat(min(1.0, b.seconds / maxBucket))
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [accentColor, accentColor.opacity(0.55)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(height: max(6, 92 * ratio))
                                Text(b.label)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 116, alignment: .bottom)
                    .padding(.top, 4)
                }
                .padding(.vertical, 6)
            }

            Section(lcUI("status_apps")) {
                if appRows.isEmpty {
                    Text(lcUI("screen_time_empty"))
                        .foregroundColor(.secondary)
                } else {
                    let topSec = max(1, appRows.first?.seconds ?? 1)
                    ForEach(appRows, id: \.appKey) { item in
                        let app = appByKey[item.appKey]
                        let title = app.map { customizer.displayName(for: $0) }
                            ?? tracker.record.cachedNames[item.appKey]
                            ?? item.appKey
                        HStack(spacing: 12) {
                            if let app {
                                LCAppRowIconView(model: app)
                            } else {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.secondary.opacity(0.2))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        Image(systemName: "app.dashed")
                                            .foregroundColor(.secondary)
                                    }
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(title)
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(LCAppUsageTracker.formatDuration(item.seconds))
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundColor(.secondary)
                                        .monospacedDigit()
                                }
                                GeometryReader { barGeo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.secondary.opacity(0.16))
                                        Capsule()
                                            .fill(accentColor)
                                            .frame(width: max(6, barGeo.size.width * CGFloat(item.seconds / topSec)))
                                    }
                                }
                                .frame(height: 5)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label(lcUI("screen_time_reset"), systemImage: "trash")
                }
            }
        }
        .navigationTitle(lcUI("screen_time"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(lcUI("screen_time_reset"), isPresented: $confirmReset) {
            Button(lcUI("screen_time_reset"), role: .destructive) {
                tracker.resetHistory()
            }
            Button("lc.common.cancel".loc, role: .cancel) {}
        }
    }
}
