//
//  LCInterfaceSettingsView.swift
//  LiveContainerSwiftUI
//
//  Dedicated Interface & Home Screen settings page with interactive visual
//  previews for selecting between iOS 18 Home Screen and Classic Tab UI,
//  plus iOS 18 appearance, layout, and Video/GIF/Photo wallpaper controls.
//

import SwiftUI
import UIKit

struct LCInterfaceSettingsView: View {
    @AppStorage("LCSelectedUIStyle", store: LCUtils.appGroupUserDefault) private var uiStyle: String = "ios18"
    @AppStorage("LCiOS18Theme", store: LCUtils.appGroupUserDefault) private var ios18Theme: String = "system"
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var ios18Accent: String = "cobalt"
    @AppStorage("LCiOS18DimWallpaper", store: LCUtils.appGroupUserDefault) private var ios18DimWallpaper: Bool = false
    @AppStorage("LCiOS18ShowSearchBar", store: LCUtils.appGroupUserDefault) private var ios18ShowSearchBar: Bool = true
    @AppStorage("LCiOS18OpenAsPopup", store: LCUtils.appGroupUserDefault) private var ios18OpenAsPopup: Bool = false
    @AppStorage("LCiOS18AskContainerOnLaunch", store: LCUtils.appGroupUserDefault) private var ios18AskContainerOnLaunch: Bool = true
    @AppStorage("LCiOS18WidgetScale", store: LCUtils.appGroupUserDefault) private var ios18WidgetScale: Double = 1.0
    @AppStorage("LCiOS18ShowQuickBar", store: LCUtils.appGroupUserDefault) private var ios18ShowQuickBar: Bool = true
    @AppStorage("LCiOS18LargeIcons", store: LCUtils.appGroupUserDefault) private var ios18LargeIcons: Bool = false
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon: Bool = false
    @AppStorage("LCLiquidGlassEnabled", store: LCUtils.appGroupUserDefault) private var liquidGlassEnabled: Bool = true
    @AppStorage("LCiOS18FontStyle", store: LCUtils.appGroupUserDefault) private var fontStyle: String = "default"
    @AppStorage("LCiOS18FontScale", store: LCUtils.appGroupUserDefault) private var fontScale: Double = 1.0
    @AppStorage("LCClassicDockStyle", store: LCUtils.appGroupUserDefault) private var classicDockStyle: String = "new"

    @ObservedObject private var sortManager = LCAppSortManager.shared
    @ObservedObject private var dockStore = LCDockStore.shared
    @ObservedObject private var wallpaperLibrary = LCWallpaperLibraryStore.shared
    @ObservedObject private var customFontManager = LCCustomFontManager.shared

    @Environment(\.colorScheme) private var systemColorScheme

    private var previewIsDark: Bool {
        switch ios18Theme {
        case "dark": return true
        case "light": return false
        default: return systemColorScheme == .dark
        }
    }

    private var previewAccent: Color {
        (LCiOS18Accent(rawValue: ios18Accent) ?? .cobalt).color
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    uiOptionCard(
                        title: lcUI("ui_ios18"),
                        subtitle: lcUI("ui_ios18_sub"),
                        selected: uiStyle != "classic"
                    ) {
                        ios18PreviewMockup
                    } onSelect: {
                        selectMode("ios18")
                    }

                    uiOptionCard(
                        title: lcUI("ui_classic"),
                        subtitle: lcUI("ui_classic_sub"),
                        selected: uiStyle == "classic"
                    ) {
                        classicPreviewMockup
                    } onSelect: {
                        selectMode("classic")
                    }
                }
                .padding(.vertical, 10)
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            } header: {
                Text(lcUI("ui_style"))
            } footer: {
                Text(lcUI("ui_style_footer"))
            }

            if uiStyle == "classic" {
                Section {
                    Picker("Thanh điều hướng", selection: $classicDockStyle) {
                        Text("Mới (Pop-up)").tag("new")
                        Text("Cũ (Bản gốc)").tag("old")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: classicDockStyle) { _ in
                        if #available(iOS 16.0, *) {
                            MultitaskDockManager.shared.updateDockFrame(animated: true)
                        }
                    }
                } header: {
                    Text("Thanh điều hướng")
                } footer: {
                    Text("Chọn giữa thanh điều hướng vuốt cạnh mới hoặc thanh điều hướng bản gốc LiveContainer khi dùng giao diện Classic.")
                }
            }

            if uiStyle != "classic" {
                Section(lcUI("appearance")) {
                    HStack {
                        Text(lcUI("theme"))
                        Spacer()
                        Picker(lcUI("theme"), selection: $ios18Theme) {
                            Text(lcUI("theme_light")).tag("light")
                            Text(lcUI("theme_dark")).tag("dark")
                            Text(lcUI("theme_auto")).tag("system")
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 205)
                    }

                    Toggle(isOn: $liquidGlassEnabled) {
                        Label(lcUI("liquid_glass_toggle"), systemImage: "sparkles")
                    }

                    Toggle(isOn: $darkModeIcon) {
                        Text("lc.settings.darkModeIcon".loc)
                    }
                    .onChange(of: darkModeIcon) { _ in
                        for app in sortManager.sortedApps {
                            app.appInfo.clearIconCache()
                        }
                    }

                    HStack {
                        Text(lcUI("accent_color"))
                        Spacer()
                        HStack(spacing: 10) {
                            ForEach(LCiOS18Accent.allCases) { item in
                                Button {
                                    ios18Accent = item.rawValue
                                } label: {
                                    Circle()
                                        .fill(item.color)
                                        .frame(width: 24, height: 24)
                                        .overlay {
                                            if ios18Accent == item.rawValue {
                                                Circle()
                                                    .strokeBorder(Color.primary, lineWidth: 2)
                                                    .padding(-3)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(lcUI("font_style"))
                        Picker(lcUI("font_style"), selection: $fontStyle) {
                            Text(lcUI("font_default")).tag("default")
                            Text(lcUI("font_rounded")).tag("rounded")
                            Text(lcUI("font_serif")).tag("serif")
                            Text(lcUI("font_mono")).tag("monospaced")
                        }
                        .pickerStyle(.segmented)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        LCCustomFontPickerPresenter.shared.presentPicker()
                    } label: {
                        Label(lcUI("font_import_btn"), systemImage: "textformat.badge.plus")
                    }

                    if !customFontManager.fonts.isEmpty {
                        ForEach(customFontManager.fonts) { item in
                            HStack(spacing: 10) {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    fontStyle = item.styleKey
                                } label: {
                                    HStack {
                                        Text(item.displayName)
                                            .font(.custom(item.postScriptName, size: 15))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        if fontStyle == item.styleKey {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(previewAccent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    customFontManager.deleteFont(item)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 13))
                                        .foregroundColor(.red.opacity(0.85))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(lcUI("font_scale"))
                            Spacer()
                            Text("\(Int(round(fontScale * 100)))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $fontScale, in: 0.85...1.20, step: 0.05)
                    }
                }

                Section(lcUI("home_screen")) {
                    HStack {
                        Text(lcUI("settings_icon_size"))
                        Spacer()
                        Picker(lcUI("settings_icon_size"), selection: $ios18LargeIcons) {
                            Text(lcUI("settings_icon_small")).tag(false)
                            Text(lcUI("settings_icon_large")).tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 165)
                    }
                    Toggle(lcUI("dim_wallpaper"), isOn: $ios18DimWallpaper)
                    Toggle(lcUI("show_search_pill"), isOn: $ios18ShowSearchBar)
                    Toggle(lcUI("show_quick_bar"), isOn: $ios18ShowQuickBar)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(lcUI("widget_scale"))
                            Spacer()
                            Text("\(Int(round(ios18WidgetScale * 100)))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $ios18WidgetScale, in: 0.75...1.35, step: 0.05)
                    }
                    if #available(iOS 16.1, *) {
                        Toggle(lcUI("open_as_popup"), isOn: $ios18OpenAsPopup)
                    }
                    Toggle(lcUI("ask_container"), isOn: $ios18AskContainerOnLaunch)
                }

                Section(lcUI("wallpaper_section")) {
                    LCWallpaperPickerRows()

                    if !wallpaperLibrary.items.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(lcUI("saved_wallpapers"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(wallpaperLibrary.items) { wp in
                                        ZStack(alignment: .topTrailing) {
                                            Button {
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                wallpaperLibrary.apply(wp)
                                            } label: {
                                                Group {
                                                    if let thumb = wallpaperLibrary.thumbnailImage(for: wp) {
                                                        Image(uiImage: thumb)
                                                            .resizable()
                                                            .scaledToFill()
                                                    } else {
                                                        Color.secondary.opacity(0.25)
                                                    }
                                                }
                                                .frame(width: 62, height: 96)
                                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.7)
                                                }
                                                .overlay(alignment: .bottomLeading) {
                                                    if wp.mediaType == "video" || wp.mediaType == "gif" {
                                                        Text(wp.mediaType.uppercased())
                                                            .font(.system(size: 8, weight: .bold))
                                                            .foregroundColor(.white)
                                                            .padding(.horizontal, 4)
                                                            .padding(.vertical, 2)
                                                            .background(Color.black.opacity(0.6), in: Capsule())
                                                            .padding(4)
                                                    }
                                                }
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                wallpaperLibrary.delete(wp)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.system(size: 16))
                                                    .foregroundStyle(.white, .black.opacity(0.65))
                                            }
                                            .buttonStyle(.plain)
                                            .offset(x: 4, y: -4)
                                        }
                                        .padding(.top, 4)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Dock (Hotbar): pick up to 4 apps shown in the iOS-style bottom Dock.
                Section(header: Text(lcUI("dock_section")), footer: Text(lcUI("dock_footer"))) {
                    if sortManager.sortedApps.isEmpty {
                        Text(lcUI("no_apps_found"))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(sortManager.sortedApps, id: \.self) { app in
                            let inDock = dockStore.contains(app, in: sortManager.sortedApps)
                            let dockCount = dockStore.dockApps(from: sortManager.sortedApps).count
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                if inDock {
                                    dockStore.remove(app, from: sortManager.sortedApps)
                                } else if dockCount < LCDockStore.maxDockApps {
                                    dockStore.add(app, from: sortManager.sortedApps)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    LCAppRowIconView(model: app)
                                    Text(app.appInfo.displayName() ?? app.displayName)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: inDock ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(inDock ? Color.accentColor : Color.secondary.opacity(0.45))
                                        .font(.system(size: 18))
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(!inDock && dockCount >= LCDockStore.maxDockApps)
                        }
                    }
                }

            }
        }
        .navigationTitle(lcUI("customize_interface"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if uiStyle == "game" || uiStyle == "oneui" { uiStyle = "ios18" }
        }
    }

    private func selectMode(_ style: String) {
        guard uiStyle != style else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeInOut(duration: 0.34)) {
            uiStyle = style
        }
        if #available(iOS 16.0, *) {
            DispatchQueue.main.async {
                MultitaskDockManager.shared.updateDockFrame(animated: true)
            }
        }
    }

    // MARK: - Selectable UI Preview Card

    private func uiOptionCard<Preview: View>(
        title: String,
        subtitle: String,
        selected: Bool,
        @ViewBuilder preview: () -> Preview,
        onSelect: @escaping () -> Void
    ) -> some View {
        Button(action: onSelect) {
            VStack(spacing: 10) {
                Color.clear
                    .aspectRatio(0.56, contentMode: .fit)
                    .overlay {
                        preview()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                selected ? previewAccent : Color.primary.opacity(0.14),
                                lineWidth: selected ? 2.5 : 1
                            )
                    }
                    .shadow(color: Color.black.opacity(selected ? 0.22 : 0.08), radius: selected ? 10 : 4, y: 4)

                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(selected ? previewAccent : Color.secondary.opacity(0.45))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Miniature iOS 18 Home Screen Mockup

    private var ios18PreviewMockup: some View {
        let iconColors: [Color] = [
            .blue, .purple, .pink, .orange,
            .green, .teal, .indigo, .red,
            .cyan, .mint, .yellow, .blue
        ]
        let cols = 4
        let count = 12
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: 5), count: cols)

        return ZStack {
            GeometryReader { geo in
                Image(previewIsDark ? "LCWallpaperDark" : "LCWallpaperLight")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }

            Color.black.opacity(ios18DimWallpaper ? 0.48 : 0.14)

            VStack(spacing: 0) {
                // Mini Dynamic Island
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: 30, height: 7)
                    .padding(.top, 7)

                // Mini icon grid
                LazyVGrid(columns: gridCols, spacing: 6) {
                    ForEach(0..<count, id: \.self) { idx in
                        VStack(spacing: 2.5) {
                            miniIcon(color: iconColors[idx % iconColors.count], size: 17)
                            if true {
                                Capsule()
                                    .fill((!previewIsDark && !ios18DimWallpaper ? Color.black : Color.white).opacity(0.65))
                                    .frame(width: 14, height: 2.2)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)

                Spacer(minLength: 4)

                // Mini Search pill
                if ios18ShowSearchBar {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .frame(width: 36, height: 10)
                        .overlay {
                            HStack(spacing: 2) {
                                Circle()
                                    .fill((!previewIsDark && !ios18DimWallpaper ? Color.black : Color.white).opacity(0.65))
                                    .frame(width: 3, height: 3)
                                Capsule()
                                    .fill((!previewIsDark && !ios18DimWallpaper ? Color.black : Color.white).opacity(0.65))
                                    .frame(width: 14, height: 2)
                            }
                        }
                        .padding(.bottom, 6)
                }

                // Mini floating glass Dock (4 apps + Settings, like the real Dock)
                HStack(spacing: 5) {
                    miniIcon(color: .blue, size: 16)
                    miniIcon(color: .pink, size: 16)
                    miniIcon(color: .green, size: 16)
                    miniIcon(color: .orange, size: 16)
                    miniIcon(color: Color(white: 0.48), size: 16)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func miniIcon(color: Color, size: CGFloat) -> some View {
        let fill: Color = color
        let glyphColor: Color = .white.opacity(0.85)

        return RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(fill)
            .frame(width: size, height: size)
            .overlay {
                Circle()
                    .fill(glyphColor)
                    .frame(width: size * 0.42, height: size * 0.42)
            }
    }

    // MARK: - Live Miniature Game Hub Mockup

    private var gamePreviewMockup: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.10)
            RadialGradient(
                colors: [previewAccent.opacity(0.45), .clear],
                center: .topLeading,
                startRadius: 2,
                endRadius: 90
            )
            RadialGradient(
                colors: [Color.purple.opacity(0.35), .clear],
                center: .bottomTrailing,
                startRadius: 2,
                endRadius: 90
            )

            VStack(spacing: 0) {
                // Mini Dynamic Island
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: 24, height: 6)
                    .padding(.top, 6)

                // Mini HUD bar
                HStack {
                    Capsule()
                        .fill(previewAccent.opacity(0.45))
                        .frame(width: 26, height: 7)
                    Spacer()
                    Circle().fill(Color.white.opacity(0.25)).frame(width: 7, height: 7)
                    Circle().fill(Color.white.opacity(0.25)).frame(width: 7, height: 7)
                }
                .padding(.horizontal, 7)
                .padding(.top, 6)

                // Mini Hero Card
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(previewAccent)
                            .frame(width: 20, height: 20)
                        VStack(alignment: .leading, spacing: 2.5) {
                            Capsule().fill(Color.white.opacity(0.85)).frame(width: 28, height: 3.5)
                            Capsule().fill(Color.white.opacity(0.45)).frame(width: 18, height: 2.5)
                        }
                        Spacer(minLength: 0)
                    }
                    Capsule()
                        .fill(previewAccent)
                        .frame(height: 11)
                        .overlay {
                            Capsule().fill(Color.white.opacity(0.9)).frame(width: 16, height: 2.5)
                        }
                }
                .padding(6)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(previewAccent.opacity(0.55), lineWidth: 0.7)
                }
                .padding(.horizontal, 7)
                .padding(.top, 7)

                Spacer(minLength: 4)

                // Mini Horizontal Game Carousel
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(idx == 0 ? previewAccent.opacity(0.35) : Color.white.opacity(0.1))
                            .frame(height: 30)
                            .overlay {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(idx == 0 ? previewAccent : (idx == 1 ? Color.purple : Color.orange))
                                    .frame(width: 14, height: 14)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(idx == 0 ? previewAccent : Color.white.opacity(0.15), lineWidth: idx == 0 ? 1 : 0.5)
                            }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: - Miniature Classic LiveContainer Mockup

    private var classicPreviewMockup: some View {
        let bg = systemColorScheme == .dark ? Color(white: 0.08) : Color(red: 242/255, green: 242/255, blue: 247/255)
        let cardBg = systemColorScheme == .dark ? Color(white: 0.16) : Color.white
        let barBg = systemColorScheme == .dark ? Color(white: 0.12) : Color.white.opacity(0.95)
        let rowColors: [Color] = [.blue, .purple, .red, .green]

        return ZStack {
            bg

            VStack(spacing: 0) {
                // Mini Dynamic Island
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: 30, height: 7)
                    .padding(.top, 7)

                // Navigation title
                HStack {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.75))
                        .frame(width: 34, height: 7)
                    Spacer()
                    Circle()
                        .fill(Color.blue.opacity(0.8))
                        .frame(width: 9, height: 9)
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

                // Stacked app banner rows
                VStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(rowColors[idx])
                                .frame(width: 18, height: 18)
                            VStack(alignment: .leading, spacing: 3) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.65))
                                    .frame(width: 34, height: 3.5)
                                Capsule()
                                    .fill(Color.secondary.opacity(0.45))
                                    .frame(width: 24, height: 2.5)
                            }
                            Spacer()
                            Capsule()
                                .fill(Color.blue.opacity(0.85))
                                .frame(width: 18, height: 9)
                        }
                        .padding(6)
                        .background(cardBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.horizontal, 9)

                Spacer(minLength: 4)

                // Classic 4-tab bottom bar
                HStack {
                    ForEach(0..<4, id: \.self) { idx in
                        Spacer()
                        VStack(spacing: 2) {
                            Circle()
                                .fill(idx == 1 ? Color.blue : Color.secondary.opacity(0.45))
                                .frame(width: 8, height: 8)
                            Capsule()
                                .fill(idx == 1 ? Color.blue : Color.secondary.opacity(0.35))
                                .frame(width: 12, height: 2)
                        }
                        Spacer()
                    }
                }
                .padding(.vertical, 7)
                .background(barBg)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                }
            }
        }
    }
}
