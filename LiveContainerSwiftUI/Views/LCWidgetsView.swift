//
//  LCWidgetsView.swift
//  LiveContainerSwiftUI
//
//  iOS 18 Home Screen Widget Engine & Gallery:
//  - Media Widget (Photo / Animated GIF / Looping Short Video)
//  - Live Weather Widget (Open-Meteo)
//  - App Status Widget (Apps, Active Pop-ups, Containers, Cert Status)
//  - Clock & Date Widget
//  - Battery & Free Storage Widget
//

import AVFoundation
import Foundation
import ImageIO
import os
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Widget Models & Store

enum LCWidgetKind: String, Codable, CaseIterable, Identifiable {
    case media
    case weather
    case appStatus
    case clock
    case battery
    case memory
    case certCountdown
    case recentApps
    case favorites
    case screenTime
    case surpriseMe

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: return lcUI("widget_media")
        case .weather: return lcUI("widget_weather")
        case .appStatus: return lcUI("widget_status")
        case .clock: return lcUI("widget_clock")
        case .battery: return lcUI("widget_battery")
        case .memory: return lcUI("widget_memory")
        case .certCountdown: return lcUI("widget_cert")
        case .recentApps: return lcUI("widget_recent")
        case .favorites: return lcUI("widget_favorites")
        case .screenTime: return lcUI("widget_screentime")
        case .surpriseMe: return lcUI("widget_surprise")
        }
    }

    var subtitle: String {
        switch self {
        case .media: return lcUI("widget_media_desc")
        case .weather: return lcUI("widget_weather_desc")
        case .appStatus: return lcUI("widget_status_desc")
        case .clock: return lcUI("widget_clock_desc")
        case .battery: return lcUI("widget_battery_desc")
        case .memory: return lcUI("widget_memory_desc")
        case .certCountdown: return lcUI("widget_cert_desc")
        case .recentApps: return lcUI("widget_recent_desc")
        case .favorites: return lcUI("widget_favorites_desc")
        case .screenTime: return lcUI("widget_screentime_desc")
        case .surpriseMe: return lcUI("widget_surprise_desc")
        }
    }

    var symbol: String {
        switch self {
        case .media: return "photo.tv"
        case .weather: return "cloud.sun.fill"
        case .appStatus: return "app.badge.checkmark.fill"
        case .clock: return "clock.fill"
        case .battery: return "battery.100.bolt"
        case .memory: return "memorychip.fill"
        case .certCountdown: return "checkmark.seal.fill"
        case .recentApps: return "clock.arrow.circlepath"
        case .favorites: return "star.fill"
        case .screenTime: return "hourglass"
        case .surpriseMe: return "dice.fill"
        }
    }
}

enum LCWidgetSize: String, Codable, CaseIterable {
    case small  // 2x2
    case medium // 4x2 (horizontal)
    case tall   // 2x4 (vertical 4x2)
    case large  // 4x4 (large square)

    var colSpan: Int {
        switch self {
        case .small, .tall: return 2
        case .medium, .large: return 4
        }
    }

    var rowSpan: Int {
        switch self {
        case .small, .medium: return 2
        case .tall, .large: return 4
        }
    }

    var nextSize: LCWidgetSize {
        switch self {
        case .small: return .medium
        case .medium: return .tall
        case .tall: return .large
        case .large: return .small
        }
    }

    var shortLabel: String {
        switch self {
        case .small: return "2×2"
        case .medium: return "4×2"
        case .tall: return "2×4"
        case .large: return "4×4"
        }
    }
}

struct LCWidgetItem: Codable, Identifiable, Equatable {
    let id: String
    var kind: LCWidgetKind
    var size: LCWidgetSize
    var mediaFile: String?
    var mediaType: String?
    var mediaVersion: Int?
    var mediaFitMode: String?   // "fill" (default) or "fit"
    var mediaZoom: Double?      // 0.5 ... 2.5 (default 1.0)
    var mediaOffsetX: Double?   // -1.0 ... 1.0 (fraction of width)
    var mediaOffsetY: Double?   // -1.0 ... 1.0 (fraction of height)
}

final class LCWidgetStore: ObservableObject {
    static let shared = LCWidgetStore()
    private let storageKey = "LCiOS18HomeWidgets_v1"

    @Published var widgets: [LCWidgetItem] = []

    private init() {
        load()
    }

    func load() {
        if let data = LCUtils.appGroupUserDefault.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([LCWidgetItem].self, from: data) {
            widgets = decoded
        } else {
            // Default starter widgets
            widgets = [
                LCWidgetItem(id: "w-default-weather", kind: .weather, size: .small),
                LCWidgetItem(id: "w-default-status", kind: .appStatus, size: .small)
            ]
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(widgets) {
            LCUtils.appGroupUserDefault.set(data, forKey: storageKey)
        }
    }

    func addWidget(kind: LCWidgetKind, size: LCWidgetSize) {
        let item = LCWidgetItem(id: "w-\(UUID().uuidString)", kind: kind, size: size)
        widgets.append(item)
        save()
    }

    func setWidgetSize(id: String, size: LCWidgetSize) {
        guard let idx = widgets.firstIndex(where: { $0.id == id }) else { return }
        guard widgets[idx].size != size else { return }
        widgets[idx].size = size
        save()
    }

    func updateMediaLayout(for widgetId: String, fitMode: String, zoom: Double, offsetX: Double, offsetY: Double) {
        guard let idx = widgets.firstIndex(where: { $0.id == widgetId }) else { return }
        widgets[idx].mediaFitMode = fitMode
        widgets[idx].mediaZoom = zoom
        widgets[idx].mediaOffsetX = offsetX
        widgets[idx].mediaOffsetY = offsetY
        save()
    }

    func removeWidget(id: String) {
        if let item = widgets.first(where: { $0.id == id }), let file = item.mediaFile {
            try? FileManager.default.removeItem(at: LCPath.docPath.appendingPathComponent(file))
        }
        widgets.removeAll { $0.id == id }
        save()
    }

    /// Reorders widgets to match `ids` (used by drag-to-move; unknown ids keep their relative order at the end).
    func reorderWidgets(ids: [String]) {
        let byId = Dictionary(uniqueKeysWithValues: widgets.map { ($0.id, $0) })
        var seen = Set<String>()
        var reordered: [LCWidgetItem] = []
        for id in ids {
            if let item = byId[id], seen.insert(id).inserted {
                reordered.append(item)
            }
        }
        for item in widgets where !seen.contains(item.id) {
            reordered.append(item)
        }
        guard reordered != widgets else { return }
        widgets = reordered
        save()
    }

    /// Moves a widget one step in the flat order (`offset` -1 = up/previous, +1 = down/next).
    /// Because Home Screen pagination follows this flat order, moving across a page
    /// boundary also moves the widget onto the previous/next page.
    func moveWidget(id: String, offset: Int) {
        guard let from = widgets.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(from + offset, 0), widgets.count - 1)
        guard to != from else { return }
        let item = widgets.remove(at: from)
        widgets.insert(item, at: to)
        save()
    }

    func moveWidgetToTop(id: String) {
        guard let from = widgets.firstIndex(where: { $0.id == id }), from != 0 else { return }
        let item = widgets.remove(at: from)
        widgets.insert(item, at: 0)
        save()
    }

    func saveMedia(for widgetId: String, from sourceURL: URL, forcedType: String? = nil) throws {
        let fm = FileManager.default
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let detectedType = forcedType ?? LCWallpaperManager.detectType(for: sourceURL)
        let ext: String = {
            let raw = sourceURL.pathExtension.lowercased()
            if !raw.isEmpty { return raw }
            switch detectedType {
            case "video": return "mp4"
            case "gif": return "gif"
            default: return "jpg"
            }
        }()

        let filename = "LCWidget_\(widgetId).\(ext)"
        let destURL = LCPath.docPath.appendingPathComponent(filename)
        if fm.fileExists(atPath: destURL.path) { try fm.removeItem(at: destURL) }
        try fm.copyItem(at: sourceURL, to: destURL)

        if let idx = widgets.firstIndex(where: { $0.id == widgetId }) {
            widgets[idx].mediaFile = filename
            widgets[idx].mediaType = detectedType
            widgets[idx].mediaVersion = (widgets[idx].mediaVersion ?? 0) + 1
            save()
        }
    }
}

// MARK: - Direct UIKit Media Picker for Media Widgets

final class LCWidgetMediaPickerPresenter: NSObject, PHPickerViewControllerDelegate {
    static let shared = LCWidgetMediaPickerPresenter()
    private var targetWidgetId: String?

    func presentPicker(for widgetId: String) {
        targetWidgetId = widgetId
        DispatchQueue.main.async {
            guard let presenter = lcTopViewController() else { return }
            var config = PHPickerConfiguration()
            config.selectionLimit = 1
            config.filter = .any(of: [.images, .videos])
            config.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            presenter.present(picker, animated: true)
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let widgetId = targetWidgetId, let provider = results.first?.itemProvider else { return }

        let typeId: String
        let forcedType: String
        if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
            typeId = UTType.movie.identifier
            forcedType = "video"
        } else if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            typeId = UTType.gif.identifier
            forcedType = "gif"
        } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            typeId = UTType.image.identifier
            forcedType = "image"
        } else {
            return
        }

        provider.loadFileRepresentation(forTypeIdentifier: typeId) { url, error in
            guard let url, error == nil else { return }
            let ext = url.pathExtension.isEmpty
                ? (forcedType == "video" ? "mp4" : (forcedType == "gif" ? "gif" : "jpg"))
                : url.pathExtension
            let tempCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent("lc_widget_\(UUID().uuidString).\(ext)")
            do {
                try FileManager.default.copyItem(at: url, to: tempCopy)
                DispatchQueue.main.async {
                    try? LCWidgetStore.shared.saveMedia(for: widgetId, from: tempCopy, forcedType: forcedType)
                    try? FileManager.default.removeItem(at: tempCopy)
                }
            } catch {}
        }
    }
}

// MARK: - Live Weather Service (Open-Meteo, no API key required)

final class LCWeatherService: ObservableObject {
    static let shared = LCWeatherService()

    @Published var city: String = "Weather"
    @Published var temperature: Int?
    @Published var highTemp: Int?
    @Published var lowTemp: Int?
    @Published var weatherCode: Int = 0
    @Published var isLoading: Bool = false

    private var lastFetch: Date?

    func refreshIfNeeded(force: Bool = false) {
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < 1800, temperature != nil {
            return
        }
        guard !isLoading else { return }
        isLoading = true

        Task {
            defer {
                DispatchQueue.main.async { self.isLoading = false }
            }
            var lat = 10.8231
            var lon = 106.6297
            var resolvedCity = "Ho Chi Minh"

            // Best-effort IP geolocation for local city
            if let geoURL = URL(string: "https://ipwho.is/"),
               let (geoData, _) = try? await URLSession.shared.data(from: geoURL),
               let json = try? JSONSerialization.jsonObject(with: geoData) as? [String: Any],
               let success = json["success"] as? Bool, success {
                if let c = json["city"] as? String, !c.isEmpty { resolvedCity = c }
                if let la = json["latitude"] as? Double { lat = la }
                if let lo = json["longitude"] as? Double { lon = lo }
            }

            let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=1"
            guard let weatherURL = URL(string: urlStr),
                  let (data, _) = try? await URLSession.shared.data(from: weatherURL),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }

            let current = dict["current"] as? [String: Any]
            let daily = dict["daily"] as? [String: Any]
            let temp = (current?["temperature_2m"] as? Double).map { Int(round($0)) }
            let code = current?["weather_code"] as? Int ?? 0
            let hi = ((daily?["temperature_2m_max"] as? [Double])?.first).map { Int(round($0)) }
            let lo = ((daily?["temperature_2m_min"] as? [Double])?.first).map { Int(round($0)) }

            DispatchQueue.main.async {
                self.city = resolvedCity
                self.temperature = temp
                self.highTemp = hi
                self.lowTemp = lo
                self.weatherCode = code
                self.lastFetch = Date()
            }
        }
    }

    var symbolName: String {
        switch weatherCode {
        case 0: return "sun.max.fill"
        case 1, 2, 3: return "cloud.sun.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77: return "snowflake"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.sun.fill"
        }
    }

    var conditionText: String {
        switch weatherCode {
        case 0: return lcUI("weather_clear")
        case 1, 2, 3: return lcUI("weather_cloudy")
        case 45, 48: return lcUI("weather_fog")
        case 51...67, 80...82: return lcUI("weather_rain")
        case 95...99: return lcUI("weather_storm")
        default: return lcUI("weather_cloudy")
        }
    }
}

// MARK: - Home Screen Widget Renderer

struct LCHomeWidgetView: View {
    let item: LCWidgetItem
    let isEditing: Bool
    let jiggleAngle: Double
    var maxHeightOverride: CGFloat? = nil
    var exactHeight: CGFloat? = nil
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    var onResize: (() -> Void)? = nil
    var onRemove: () -> Void

    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var weather = LCWeatherService.shared
    @ObservedObject private var usageTracker = LCAppUsageTracker.shared
    @ObservedObject private var customizer = LCAppCustomizationManager.shared
    @AppStorage("LCiOS18WidgetScale", store: LCUtils.appGroupUserDefault) private var widgetScale: Double = 1.0
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"
    @AppStorage("LCiOS18FontStyle", store: LCUtils.appGroupUserDefault) private var fontStyle: String = "default"
    @AppStorage("LCiOS18FontScale", store: LCUtils.appGroupUserDefault) private var fontScale: Double = 1.0

    private func wFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        lcAppFont(size: size, weight: weight, styleRaw: fontStyle, scale: fontScale)
    }

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    private var clampedScale: CGFloat {
        CGFloat(min(max(widgetScale, 0.75), 1.35))
    }

    private var resolvedHeight: CGFloat {
        if let exactHeight {
            return exactHeight
        }
        let base = 146 * clampedScale
        if let maxH = maxHeightOverride {
            return min(base, maxH)
        }
        return base
    }

    private var isTransparentMedia: Bool {
        guard item.kind == .media,
              item.mediaType != "video",
              let file = item.mediaFile, !file.isEmpty,
              let url = LCWallpaperManager.currentWallpaperURL(filename: file) else {
            return false
        }
        return LCWidgetMediaCache.shared.hasTransparentBackground(url: url, version: item.mediaVersion ?? 0)
    }

    var body: some View {
        let transparentSticker = isTransparentMedia
        ZStack(alignment: .topLeading) {
            widgetBody
                .frame(maxWidth: .infinity)
                .frame(height: resolvedHeight)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    if !transparentSticker {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                    }
                }
                .shadow(color: transparentSticker ? .clear : .black.opacity(0.28), radius: transparentSticker ? 0 : 12, y: transparentSticker ? 0 : 5)

            if isEditing {
                Button(action: onRemove) {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.92), in: Circle())
                        .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: -6)
            }

            if isEditing, let onResize {
                Button(action: onResize) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(item.size.shortLabel)
                            .font(wFont(10, weight: .bold))
                    }
                    .foregroundColor(.black.opacity(0.86))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.92), in: Capsule())
                    .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(6)
            }

            // Move up/down controls (edit mode) — drag-to-move is also supported on the Home Screen.
            if isEditing, onMoveUp != nil || onMoveDown != nil {
                VStack(alignment: .trailing, spacing: 6) {
                    if let onMoveUp {
                        Button(action: onMoveUp) {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.black.opacity(0.85))
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.92), in: Circle())
                                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(lcUI("move_up")))
                    }
                    if let onMoveDown {
                        Button(action: onMoveDown) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.black.opacity(0.85))
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.92), in: Circle())
                                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(lcUI("move_down")))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: 6, y: -6)
            }
        }
        .rotationEffect(.degrees(jiggleAngle))
    }

    @ViewBuilder
    private var widgetBody: some View {
        switch item.kind {
        case .media:
            mediaWidget
        case .weather:
            weatherWidget
        case .appStatus:
            appStatusWidget
        case .clock:
            clockWidget
        case .battery:
            batteryWidget
        case .memory:
            memoryWidget
        case .certCountdown:
            certCountdownWidget
        case .recentApps:
            appQuickGridWidget(
                title: lcUI("widget_recent"),
                symbol: "clock.arrow.circlepath",
                tint: .cyan,
                apps: usageTracker.recentApps(from: sharedModel.apps, limit: (item.size == .medium || item.size == .large) ? 4 : 4)
            )
        case .favorites:
            appQuickGridWidget(
                title: lcUI("widget_favorites"),
                symbol: "star.fill",
                tint: .yellow,
                apps: Array(customizer.favoriteApps(from: sharedModel.apps).prefix(4))
            )
        case .screenTime:
            screenTimeWidget
        case .surpriseMe:
            surpriseMeWidget
        }
    }

    // 6. Memory (RAM) Widget
    private var memoryWidget: some View {
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let avail = Double(os_proc_available_memory())
        let ratio = total > 0 ? min(1.0, max(0.05, avail / total)) : 0.5
        let availGB = String(format: "%.1f GB", avail / 1_073_741_824)
        let totalGB = String(format: "%.0f GB", total / 1_073_741_824)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "memorychip.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.purple)
                Text(lcUI("widget_memory"))
                    .font(wFont(12, weight: .bold))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer()
            }

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.14), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: CGFloat(ratio))
                        .stroke(
                            LinearGradient(colors: [.purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(round(ratio * 100)))%")
                        .font(wFont(11, weight: .bold))
                        .foregroundColor(.white)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    Text(availGB)
                        .font(wFont(18, weight: .bold))
                        .foregroundColor(.white)
                        .monospacedDigit()
                    Text("\(lcUI("ram_available")) / \(totalGB)")
                        .font(wFont(11, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lcLiquidGlass(cornerRadius: 22, variant: .regular, interactive: false, accentGlow: false, shadowRadius: 0)
    }

    // 7. Certificate Countdown Widget
    private var certCountdownWidget: some View {
        let hasCert = LCSharedUtils.certificatePassword() != nil
        let updateDate = LCUtils.appGroupUserDefault.object(forKey: "LCCertificateUpdateDate") as? Date
        let daysTotal = 7.0
        let elapsedDays = updateDate.map { Date().timeIntervalSince($0) / 86_400.0 } ?? 0
        let remaining = max(0, daysTotal - elapsedDays)
        let frac = hasCert ? min(1.0, max(0.0, remaining / daysTotal)) : 0
        let ringColor: Color = !hasCert ? .gray : (remaining < 1.5 ? .red : (remaining < 3 ? .orange : .green))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: hasCert ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(ringColor)
                Text(lcUI("widget_cert"))
                    .font(wFont(12, weight: .bold))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer()
            }

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.14), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: CGFloat(frac))
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(hasCert ? "\(Int(ceil(remaining)))d" : "—")
                        .font(wFont(12, weight: .bold))
                        .foregroundColor(.white)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    Text(hasCert ? (remaining > 0 ? "\(Int(ceil(remaining))) \(lcUI("cert_days_left"))" : lcUI("cert_expired")) : lcUI("status_cert_missing"))
                        .font(wFont(14, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    Text("JIT-less")
                        .font(wFont(11, weight: .medium))
                        .foregroundColor(.white.opacity(0.65))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lcLiquidGlass(cornerRadius: 22, variant: .regular, interactive: false, accentGlow: false, shadowRadius: 0)
    }

    // 8 & 9. Recently Played / Favorites App Quick-Launch Grid Widget
    private func appQuickGridWidget(title: String, symbol: String, tint: Color, apps list: [LCAppModel]) -> some View {
        let iconSize: CGFloat = (item.size == .medium || item.size == .large) ? 54 : 42
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(tint)
                Text(title)
                    .font(wFont(12, weight: .bold))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer()
            }

            Spacer(minLength: 0)

            if list.isEmpty {
                Text(lcUI("no_apps_found"))
                    .font(wFont(11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if (item.size == .medium || item.size == .large) {
                HStack(spacing: 12) {
                    ForEach(list.prefix(4), id: \.self) { app in
                        quickLaunchIcon(app, size: iconSize)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(list.prefix(4), id: \.self) { app in
                        quickLaunchIcon(app, size: iconSize)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lcLiquidGlass(cornerRadius: 22, variant: .regular, interactive: false, accentGlow: false, shadowRadius: 0)
    }

    private func quickLaunchIcon(_ app: LCAppModel, size: CGFloat) -> some View {
        Button {
            guard !isEditing else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            NotificationCenter.default.post(
                name: .lcQuickBarAction,
                object: nil,
                userInfo: ["action": "launchApp", "appKey": lcHomeAppKey(app)]
            )
        } label: {
            if let img = app.appInfo.iconIsDarkIcon(false) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            } else {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(accentColor.opacity(0.35))
                    .frame(width: size, height: size)
            }
        }
        .buttonStyle(.plain)
    }

    // 10. Screen Time & Streak Widget
    private var screenTimeWidget: some View {
        let weekTotal = usageTracker.totalSeconds(in: .week)
        let streak = usageTracker.currentStreakDays
        let buckets = usageTracker.dailyTotals(in: .week)
        let maxSec = max(60, buckets.map(\.seconds).max() ?? 60)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "hourglass")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.indigo)
                Text(lcUI("screen_time"))
                    .font(wFont(12, weight: .bold))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                    Text("\(streak)")
                        .font(wFont(12, weight: .bold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.22), in: Capsule())
            }

            Text(LCAppUsageTracker.formatDuration(weekTotal))
                .font(wFont(22, weight: .bold))
                .foregroundColor(.white)
                .monospacedDigit()

            Spacer(minLength: 2)

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(buckets.enumerated()), id: \.offset) { _, b in
                    let ratio = CGFloat(min(1.0, b.seconds / maxSec))
                    Capsule()
                        .fill(LinearGradient(colors: [accentColor, accentColor.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(5, 36 * ratio))
                }
            }
            .frame(height: 36, alignment: .bottom)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lcLiquidGlass(cornerRadius: 22, variant: .regular, interactive: false, accentGlow: false, shadowRadius: 0)
    }

    // 11. Surprise Me Random App Launcher Widget
    private var surpriseMeWidget: some View {
        Button {
            guard !isEditing, let randomApp = sharedModel.apps.randomElement() else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            NotificationCenter.default.post(
                name: .lcQuickBarAction,
                object: nil,
                userInfo: ["action": "launchApp", "appKey": lcHomeAppKey(randomApp)]
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "dice.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                        .padding(8)
                        .background(LinearGradient(colors: [accentColor, .purple], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Spacer()
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.yellow.opacity(0.9))
                }
                Spacer(minLength: 0)
                Text(lcUI("widget_surprise"))
                    .font(wFont(15, weight: .bold))
                    .foregroundColor(.white)
                Text(lcUI("tap_random"))
                    .font(wFont(11, weight: .medium))
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .lcLiquidGlass(cornerRadius: 22, variant: .tinted, interactive: true, accentGlow: true, shadowRadius: 0)
        }
        .buttonStyle(.plain)
    }

    // 1. Media Widget (Photo / GIF / Short Video) with custom Fit/Fill, Zoom & Position
    private var mediaWidget: some View {
        let url = item.mediaFile.flatMap { LCWallpaperManager.currentWallpaperURL(filename: $0) }
        let isFit = (item.mediaFitMode == "fit")
        let zoom = CGFloat(min(max(item.mediaZoom ?? 1.0, 0.5), 2.5))
        let offX = CGFloat(min(max(item.mediaOffsetX ?? 0.0, -1.0), 1.0))
        let offY = CGFloat(min(max(item.mediaOffsetY ?? 0.0, -1.0), 1.0))
        let transparentSticker = isTransparentMedia

        return ZStack {
            if !transparentSticker {
                Color.black.opacity(0.85)
            }
            if let url {
                GeometryReader { geo in
                    Group {
                        if item.mediaType == "video" {
                            LCVideoWallpaperView(url: url, pauseWhenGuestVisible: false)
                                .id("wvid-\(item.id)-\(item.mediaVersion ?? 0)")
                        } else if item.mediaType == "gif" {
                            LCAnimatedGIFWallpaperView(url: url, fitMode: item.mediaFitMode ?? "fill")
                                .id("wgif-\(item.id)-\(item.mediaVersion ?? 0)-\(item.mediaFitMode ?? "fill")")
                        } else if let img = LCWidgetMediaCache.shared.image(for: url, version: item.mediaVersion ?? 0) {
                            if isFit {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFit()
                            } else {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(zoom)
                    .offset(x: offX * geo.size.width * 0.5, y: offY * geo.size.height * 0.5)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
            } else {
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.18, blue: 0.28), Color(red: 0.08, green: 0.09, blue: 0.15)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                    Text(lcUI("widget_no_media"))
                        .font(wFont(11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                }
            }
        }
        .contentShape(Rectangle())
        // Tap only picks media for an EMPTY widget outside edit mode.
        // The inner context menu was removed on purpose: it shadowed the
        // Home Screen widget menu (move up/down/to-top), so long-pressing
        // a photo/GIF widget only ever showed "pick media" and widget
        // rearrangement appeared broken. The outer menu already offers
        // Pick Media for media widgets, and in edit mode taps belong to
        // drag / chevron / minus rearrangement instead of the picker.
        .onTapGesture {
            if !isEditing && url == nil {
                LCWidgetMediaPickerPresenter.shared.presentPicker(for: item.id)
            }
        }
    }

    // 2. Weather Widget
    private var weatherWidget: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.45, blue: 0.85), Color(red: 0.08, green: 0.24, blue: 0.54)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(weather.city)
                        .font(wFont(13, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: weather.symbolName)
                        .symbolRenderingMode(.multicolor)
                        .font(wFont(18))
                }
                if let temp = weather.temperature {
                    Text("\(temp)°")
                        .font(wFont(38, weight: .light))
                        .foregroundColor(.white)
                } else {
                    Text("--°")
                        .font(wFont(36, weight: .light))
                        .foregroundColor(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                Text(weather.temperature == nil ? lcUI("weather_loading") : weather.conditionText)
                    .font(wFont(12, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                if let hi = weather.highTemp, let lo = weather.lowTemp {
                    Text("H:\(hi)°  L:\(lo)°")
                        .font(wFont(11, weight: .medium))
                        .foregroundColor(.white.opacity(0.78))
                }
            }
            .padding(14)
        }
        .onAppear {
            weather.refreshIfNeeded()
        }
        .onTapGesture {
            if !isEditing {
                weather.refreshIfNeeded(force: true)
            }
        }
    }

    // 3. App Status Widget
    private var appStatusWidget: some View {
        let appsCount = sharedModel.apps.count + sharedModel.hiddenApps.count
        let containersCount = sharedModel.appDataFolderNames.count
        let popupsCount: Int = {
            if #available(iOS 16.0, *) {
                return MultitaskDockManager.shared.apps.count
            }
            return 0
        }()
        let hasCert = LCSharedUtils.certificatePassword() != nil

        return ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(0.28)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(hasCert ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(hasCert ? lcUI("status_cert_ok") : lcUI("status_cert_missing"))
                        .font(wFont(11, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.7))
                }

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    statPill(value: "\(appsCount)", label: lcUI("status_apps"), color: .blue)
                    statPill(value: "\(popupsCount)", label: lcUI("status_popups"), color: .green)
                    if (item.size == .medium || item.size == .large) {
                        statPill(value: "\(containersCount)", label: lcUI("status_containers"), color: .purple)
                    }
                }
            }
            .padding(13)
        }
    }

    private func statPill(value: String, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(wFont(20, weight: .bold))
                .foregroundColor(.white)
            Text(label)
                .font(wFont(10, weight: .semibold))
                .foregroundColor(.white.opacity(0.75))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(color.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // 4. Live Clock & Date Widget (Digital + Analog face in Medium)
    private var clockWidget: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let comps = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
            let hour = Double((comps.hour ?? 0) % 12) + Double(comps.minute ?? 0) / 60.0
            let minute = Double(comps.minute ?? 0) + Double(comps.second ?? 0) / 60.0
            let second = Double(comps.second ?? 0)
            let timeStr = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
            let secStr = String(format: ":%02d", comps.second ?? 0)

            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.10, green: 0.11, blue: 0.16), Color(red: 0.04, green: 0.05, blue: 0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(now.formatted(.dateTime.weekday(.wide)).uppercased())
                            .font(wFont(11, weight: .bold))
                            .foregroundColor(Color(red: 1, green: 59/255, blue: 48/255))
                            .lineLimit(1)

                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(timeStr)
                                .font(wFont(32 * clampedScale, weight: .bold))
                                .foregroundColor(.white)
                                .minimumScaleFactor(0.65)
                                .lineLimit(1)
                            Text(secStr)
                                .font(wFont(15 * clampedScale, weight: .semibold))
                                .foregroundColor(.white.opacity(0.65))
                                .monospacedDigit()
                        }

                        Spacer(minLength: 0)

                        Text(now.formatted(.dateTime.day().month(.abbreviated).year()))
                            .font(wFont(12, weight: .medium))
                            .foregroundColor(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if (item.size == .medium || item.size == .large) {
                        analogClockFace(hour: hour, minute: minute, second: second)
                            .frame(width: 92 * clampedScale, height: 92 * clampedScale)
                    }
                }
                .padding(14)
            }
        }
    }

    private func analogClockFace(hour: Double, minute: Double, second: Double) -> some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.08))
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                }

            ForEach(0..<12, id: \.self) { tick in
                Capsule()
                    .fill(Color.white.opacity(tick % 3 == 0 ? 0.85 : 0.35))
                    .frame(width: tick % 3 == 0 ? 2 : 1, height: tick % 3 == 0 ? 7 : 4)
                    .offset(y: -36 * clampedScale)
                    .rotationEffect(.degrees(Double(tick) * 30))
            }

            // Hour hand
            Capsule()
                .fill(Color.white)
                .frame(width: 3, height: 22 * clampedScale)
                .offset(y: -11 * clampedScale)
                .rotationEffect(.degrees(hour * 30))

            // Minute hand
            Capsule()
                .fill(Color.white.opacity(0.92))
                .frame(width: 2.2, height: 30 * clampedScale)
                .offset(y: -15 * clampedScale)
                .rotationEffect(.degrees(minute * 6))

            // Second hand
            Capsule()
                .fill(Color(red: 1, green: 149/255, blue: 0))
                .frame(width: 1.2, height: 34 * clampedScale)
                .offset(y: -14 * clampedScale)
                .rotationEffect(.degrees(second * 6))

            Circle()
                .fill(Color(red: 1, green: 149/255, blue: 0))
                .frame(width: 5, height: 5)
        }
    }

    // 5. Battery & Storage Widget
    private var batteryWidget: some View {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let rawLevel = UIDevice.current.batteryLevel
        let level: Double = rawLevel >= 0 ? Double(rawLevel) : 0.82
        let pct = Int(round(level * 100))
        let isCharging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        let freeGB = Self.freeDiskSpaceGB()

        return ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(0.28)
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.16), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: level)
                        .stroke(level < 0.2 ? Color.red : Color.green, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 1) {
                        if isCharging {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.green)
                        }
                        Text("\(pct)%")
                            .font(wFont(16, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 70, height: 70)

                if (item.size == .medium || item.size == .large) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(lcUI("battery_title"))
                            .font(wFont(15, weight: .bold))
                            .foregroundColor(.white)
                        Text("\(lcUI("storage_free")): \(freeGB) GB")
                            .font(wFont(12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.78))
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(14)
        }
    }

    private static func freeDiskSpaceGB() -> String {
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let free = attrs[.systemFreeSize] as? NSNumber {
            let gb = free.doubleValue / 1_073_741_824.0
            return String(format: "%.1f", gb)
        }
        return "--"
    }
}

// MARK: - iOS 18 Widget Gallery Sheet

struct LCWidgetGallerySheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LCWidgetStore.shared

    @State private var searchText: String = ""
    @State private var selectedKind: LCWidgetKind? = nil
    @State private var selectedSizeIndex: Int = 0

    private var filteredKinds: [LCWidgetKind] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return LCWidgetKind.allCases }
        return LCWidgetKind.allCases.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.subtitle.localizedCaseInsensitiveContains(q)
        }
    }

    private var featuredKind: LCWidgetKind? {
        guard searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .appStatus
    }

    private var gridKinds: [LCWidgetKind] {
        if let featured = featuredKind {
            return filteredKinds.filter { $0 != featured }
        }
        return filteredKinds
    }

    var body: some View {
        ZStack {
            // Dark frosted iOS Widget Gallery sheet backdrop
            Color(red: 20/255, green: 20/255, blue: 22/255)
                .opacity(0.95)
                .ignoresSafeArea()

            if let kind = selectedKind {
                widgetSizeDetailView(for: kind)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
            } else {
                galleryGridView
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: selectedKind)
    }

    private var galleryGridView: some View {
        GeometryReader { geo in
            let cardSide = max(120, (geo.size.width - 40 - 18) / 2)
            let featuredH = max(142, min(172, (geo.size.width - 40) * 0.46))

            ZStack(alignment: .top) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 22) {
                        // Spacer for floating grabber + glass search pill
                        Color.clear.frame(height: 76)

                        // Featured 4x2 widget preview at top (like iOS Widget Gallery)
                        if let featured = featuredKind {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                selectedSizeIndex = 1
                                selectedKind = featured
                            } label: {
                                VStack(spacing: 10) {
                                    LCHomeWidgetView(
                                        item: LCWidgetItem(id: "preview-featured-\(featured.rawValue)", kind: featured, size: .medium),
                                        isEditing: false,
                                        jiggleAngle: 0,
                                        exactHeight: featuredH,
                                        onRemove: {}
                                    )
                                    .frame(width: geo.size.width - 40, height: featuredH)
                                    .allowsHitTesting(false)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                                    }
                                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)

                                    VStack(spacing: 2) {
                                        Text(featured.title)
                                            .font(lcAppFont(size: 13.5, weight: .semibold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text(featured.subtitle)
                                            .font(lcAppFont(size: 11.5))
                                            .foregroundColor(.white.opacity(0.55))
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        // 2-column live 1:1 square widget preview grid
                        let columns = [
                            GridItem(.fixed(cardSide), spacing: 18, alignment: .top),
                            GridItem(.fixed(cardSide), spacing: 18, alignment: .top)
                        ]

                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(gridKinds) { kind in
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    selectedSizeIndex = 0
                                    selectedKind = kind
                                } label: {
                                    VStack(spacing: 9) {
                                        LCHomeWidgetView(
                                            item: LCWidgetItem(id: "preview-grid-\(kind.rawValue)", kind: kind, size: .small),
                                            isEditing: false,
                                            jiggleAngle: 0,
                                            exactHeight: cardSide,
                                            onRemove: {}
                                        )
                                        .frame(width: cardSide, height: cardSide)
                                        .allowsHitTesting(false)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                                        }
                                        .shadow(color: .black.opacity(0.32), radius: 12, y: 5)

                                        VStack(spacing: 2) {
                                            Text(kind.title)
                                                .font(lcAppFont(size: 13.5, weight: .semibold))
                                                .foregroundColor(.white)
                                                .lineLimit(1)
                                            Text(kind.subtitle)
                                                .font(lcAppFont(size: 11.5))
                                                .foregroundColor(.white.opacity(0.55))
                                                .lineLimit(1)
                                        }
                                        .frame(width: cardSide)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Color.clear.frame(height: 28)
                    }
                    .padding(.horizontal, 20)
                }

                // Top floating grabber + frosted glass search pill (exact iOS style)
                VStack(spacing: 12) {
                    Capsule()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: 38, height: 5)
                        .padding(.top, 10)

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white.opacity(0.68))

                        TextField(lcUI("search_widgets"), text: $searchText)
                            .font(lcAppFont(size: 16, weight: .regular))
                            .foregroundColor(.white)
                            .tint(.white)
                            .autocorrectionDisabled(true)

                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(.white.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                    .padding(.horizontal, 18)
                }
                .padding(.bottom, 10)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 20/255, green: 20/255, blue: 22/255).opacity(0.92),
                            Color(red: 20/255, green: 20/255, blue: 22/255).opacity(0.55),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .top)
                )
            }
        }
    }

    private func widgetSizeDetailView(for kind: LCWidgetKind) -> some View {
        let allSizes: [LCWidgetSize] = [.small, .medium, .tall, .large]
        let safeIdx = min(max(selectedSizeIndex, 0), allSizes.count - 1)
        let chosenSize = allSizes[safeIdx]

        return VStack(spacing: 0) {
            // Grabber + Back / Close bar
            Capsule()
                .fill(Color.white.opacity(0.32))
                .frame(width: 38, height: 5)
                .padding(.top, 10)

            HStack {
                Button {
                    selectedKind = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                        Text(lcUI("widgets_gallery"))
                            .font(lcAppFont(size: 15, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.88))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(width: 30, height: 30)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)

            Spacer(minLength: 10)

            // Title & subtitle
            VStack(spacing: 6) {
                Text(kind.title)
                    .font(lcAppFont(size: 24, weight: .bold))
                    .foregroundColor(.white)
                Text(kind.subtitle)
                    .font(lcAppFont(size: 14))
                    .foregroundColor(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            // Swipeable 2x2 / 4x2 / 2x4 / 4x4 live preview pager
            TabView(selection: $selectedSizeIndex) {
                // 2x2 Square
                VStack(spacing: 12) {
                    LCHomeWidgetView(
                        item: LCWidgetItem(id: "detail-small-\(kind.rawValue)", kind: kind, size: .small),
                        isEditing: false,
                        jiggleAngle: 0,
                        exactHeight: 164,
                        onRemove: {}
                    )
                    .frame(width: 164, height: 164)
                    .allowsHitTesting(false)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 8)

                    Text("\(lcUI("widget_size_small")) (2×2)")
                        .font(lcAppFont(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                }
                .tag(0)

                // 4x2 Horizontal
                VStack(spacing: 12) {
                    LCHomeWidgetView(
                        item: LCWidgetItem(id: "detail-medium-\(kind.rawValue)", kind: kind, size: .medium),
                        isEditing: false,
                        jiggleAngle: 0,
                        exactHeight: 160,
                        onRemove: {}
                    )
                    .frame(width: 320, height: 160)
                    .allowsHitTesting(false)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 8)

                    Text("\(lcUI("widget_size_medium")) (4×2)")
                        .font(lcAppFont(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                }
                .tag(1)

                // 2x4 Vertical (dọc 4x2)
                VStack(spacing: 12) {
                    LCHomeWidgetView(
                        item: LCWidgetItem(id: "detail-tall-\(kind.rawValue)", kind: kind, size: .tall),
                        isEditing: false,
                        jiggleAngle: 0,
                        exactHeight: 290,
                        onRemove: {}
                    )
                    .frame(width: 148, height: 290)
                    .allowsHitTesting(false)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 8)

                    Text("2×4 (Dọc)")
                        .font(lcAppFont(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                }
                .tag(2)

                // 4x4 Large Square
                VStack(spacing: 12) {
                    LCHomeWidgetView(
                        item: LCWidgetItem(id: "detail-large-\(kind.rawValue)", kind: kind, size: .large),
                        isEditing: false,
                        jiggleAngle: 0,
                        exactHeight: 290,
                        onRemove: {}
                    )
                    .frame(width: 290, height: 290)
                    .allowsHitTesting(false)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 8)

                    Text("4×4")
                        .font(lcAppFont(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                }
                .tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 340)

            // Custom page dots
            HStack(spacing: 8) {
                ForEach(0..<allSizes.count, id: \.self) { idx in
                    Circle()
                        .fill(safeIdx == idx ? Color.white : Color.white.opacity(0.30))
                        .frame(width: 7, height: 7)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                selectedSizeIndex = idx
                            }
                        }
                }
            }
            .padding(.top, 4)

            Spacer(minLength: 14)

            // Primary "+ Add Widget" pill button (iOS style)
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                store.addWidget(kind: kind, size: chosenSize)
                dismiss()
            } label: {
                Text("+ \(lcUI("add_widget")) (\(chosenSize.shortLabel))")
                    .font(lcAppFont(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 12, y: 5)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }
}

// MARK: - Media Widget Image Ratio / Zoom / Position Editor

struct LCMediaWidgetAdjustView: View {
    let widgetId: String
    @ObservedObject private var store = LCWidgetStore.shared

    @State private var fitMode: String = "fill"
    @State private var zoom: Double = 1.0
    @State private var offsetX: Double = 0.0
    @State private var offsetY: Double = 0.0
    @State private var dragStartOffset: CGSize = .zero

    private var item: LCWidgetItem? {
        store.widgets.first(where: { $0.id == widgetId })
    }

    private func previewItem(from base: LCWidgetItem) -> LCWidgetItem {
        var copy = base
        copy.mediaFitMode = fitMode
        copy.mediaZoom = zoom
        copy.mediaOffsetX = offsetX
        copy.mediaOffsetY = offsetY
        return copy
    }

    var body: some View {
        Form {
            if let item {
                Section {
                    HStack {
                        Spacer()
                        let previewW: CGFloat = item.size == .medium ? 328 : 164
                        let previewH: CGFloat = 164
                        LCHomeWidgetView(item: previewItem(from: item), isEditing: false, jiggleAngle: 0, exactHeight: previewH, onRemove: {})
                            .frame(width: previewW, height: previewH)
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { value in
                                        let nx = Double(dragStartOffset.width) + Double(value.translation.width / (previewW * 0.5))
                                        let ny = Double(dragStartOffset.height) + Double(value.translation.height / (previewH * 0.5))
                                        offsetX = min(max(nx, -1.0), 1.0)
                                        offsetY = min(max(ny, -1.0), 1.0)
                                    }
                                    .onEnded { _ in
                                        dragStartOffset = CGSize(width: offsetX, height: offsetY)
                                        persist()
                                    }
                            )
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Picker(lcUI("widget_adjust_media"), selection: $fitMode) {
                        Text(lcUI("widget_media_fill")).tag("fill")
                        Text(lcUI("widget_media_fit")).tag("fit")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: fitMode) { _ in persist() }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(lcUI("widget_media_zoom"))
                            Spacer()
                            Text("\(Int(round(zoom * 100)))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $zoom, in: 0.5...2.5, step: 0.05) { editing in
                            if !editing { persist() }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(lcUI("widget_media_pos_x"))
                            Spacer()
                            Text("\(Int(round(offsetX * 100)))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $offsetX, in: -1.0...1.0, step: 0.02) { editing in
                            dragStartOffset.width = offsetX
                            if !editing { persist() }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(lcUI("widget_media_pos_y"))
                            Spacer()
                            Text("\(Int(round(offsetY * 100)))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $offsetY, in: -1.0...1.0, step: 0.02) { editing in
                            dragStartOffset.height = offsetY
                            if !editing { persist() }
                        }
                    }
                }

                Section {
                    Button {
                        LCWidgetMediaPickerPresenter.shared.presentPicker(for: widgetId)
                    } label: {
                        Label(lcUI("widget_pick_media"), systemImage: "photo.on.rectangle.angled")
                    }

                    Button(role: .destructive) {
                        fitMode = "fill"
                        zoom = 1.0
                        offsetX = 0.0
                        offsetY = 0.0
                        dragStartOffset = .zero
                        persist()
                    } label: {
                        Label(lcUI("widget_media_reset"), systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
        .navigationTitle(lcUI("widget_adjust_media"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let item {
                fitMode = item.mediaFitMode ?? "fill"
                zoom = item.mediaZoom ?? 1.0
                offsetX = item.mediaOffsetX ?? 0.0
                offsetY = item.mediaOffsetY ?? 0.0
                dragStartOffset = CGSize(width: offsetX, height: offsetY)
            }
        }
        .onDisappear {
            persist()
        }
    }

    private func persist() {
        store.updateMediaLayout(for: widgetId, fitMode: fitMode, zoom: zoom, offsetX: offsetX, offsetY: offsetY)
    }
}

struct LCMediaWidgetAdjustSheet: View {
    let widgetId: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            LCMediaWidgetAdjustView(widgetId: widgetId)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(lcUI("done")) { dismiss() }
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - In-Memory Widget Media Cache & Transparency Detector

final class LCWidgetMediaCache {
    static let shared = LCWidgetMediaCache()

    private let imageCache = NSCache<NSString, UIImage>()
    private var transparencyCache: [String: Bool] = [:]
    private let lock = NSLock()

    private init() {
        imageCache.countLimit = 24
    }

    func image(for url: URL, version: Int) -> UIImage? {
        let key = "\(url.path)-\(version)" as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        imageCache.setObject(img, forKey: key)
        return img
    }

    func hasTransparentBackground(url: URL, version: Int) -> Bool {
        let key = "\(url.path)-\(version)"
        lock.lock()
        if let cached = transparencyCache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let result = detectTransparency(url: url)
        lock.lock()
        transparencyCache[key] = result
        lock.unlock()
        return result
    }

    private func detectTransparency(url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return false
        }
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            break
        }

        // Sample into a tiny 16x16 RGBA buffer and check if any corner pixel is transparent
        let side = 16
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        let corners = [
            0,
            side - 1,
            (side - 1) * side,
            side * side - 1
        ]
        for idx in corners {
            let alpha = pixels[idx * 4 + 3]
            if alpha < 245 {
                return true
            }
        }
        return false
    }
}
