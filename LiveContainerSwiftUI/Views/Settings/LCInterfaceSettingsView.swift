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
    @AppStorage("LCiOS18IconStyle", store: LCUtils.appGroupUserDefault) private var ios18IconStyle: String = "light"
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var ios18Accent: String = "cobalt"
    @AppStorage("LCiOS18LargeIcons", store: LCUtils.appGroupUserDefault) private var ios18LargeIcons: Bool = false
    @AppStorage("LCiOS18DimWallpaper", store: LCUtils.appGroupUserDefault) private var ios18DimWallpaper: Bool = false
    @AppStorage("LCiOS18ShowSearchBar", store: LCUtils.appGroupUserDefault) private var ios18ShowSearchBar: Bool = true
    @AppStorage("LCiOS18OpenAsPopup", store: LCUtils.appGroupUserDefault) private var ios18OpenAsPopup: Bool = false
    @AppStorage("LCiOS18AskContainerOnLaunch", store: LCUtils.appGroupUserDefault) private var ios18AskContainerOnLaunch: Bool = true
    @AppStorage("LCiOS18WidgetScale", store: LCUtils.appGroupUserDefault) private var ios18WidgetScale: Double = 1.0

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var currentAppIcon: String? = UIApplication.shared.alternateIconName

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
                HStack(spacing: 14) {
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
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            } header: {
                Text(lcUI("ui_style"))
            } footer: {
                Text(lcUI("ui_style_footer"))
            }

            Section(lcUI("app_icon")) {
                HStack(spacing: 14) {
                    appIconOptionCard(
                        title: lcUI("icon_default"),
                        previewAsset: "LCAppIconPreviewDefault",
                        iconName: nil
                    )
                    appIconOptionCard(
                        title: lcUI("icon_gold"),
                        previewAsset: "LCAppIconPreviewGold",
                        iconName: "AppIconGold"
                    )
                    appIconOptionCard(
                        title: lcUI("icon_glass"),
                        previewAsset: "LCAppIconPreviewGlass",
                        iconName: "AppIconGlass"
                    )
                }
                .padding(.vertical, 8)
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

                    HStack {
                        Text(lcUI("ios18_icons"))
                        Spacer()
                        Picker(lcUI("ios18_icons"), selection: $ios18IconStyle) {
                            Text(lcUI("theme_light")).tag("light")
                            Text(lcUI("theme_dark")).tag("dark")
                            Text(lcUI("icons_tinted")).tag("tinted")
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 205)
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
                }

                Section(lcUI("home_screen")) {
                    Toggle(lcUI("large_icons"), isOn: $ios18LargeIcons)
                    Toggle(lcUI("dim_wallpaper"), isOn: $ios18DimWallpaper)
                    Toggle(lcUI("show_search_pill"), isOn: $ios18ShowSearchBar)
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
                }
            }

            Section(lcUI("notifications_section")) {
                Button {
                    LCNotificationCenter.shared.triggerDemoSingle()
                } label: {
                    Label(lcUI("test_notification"), systemImage: "bell.badge.fill")
                }

                Button {
                    LCNotificationCenter.shared.triggerDemoStack()
                } label: {
                    Label(lcUI("test_stacked_notifications"), systemImage: "bell.and.waves.left.and.right.fill")
                }
            }
        }
        .navigationTitle(lcUI("interface_home_screen"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if uiStyle == "game" { uiStyle = "ios18" }
            currentAppIcon = UIApplication.shared.alternateIconName
        }
    }

    private func appIconOptionCard(title: String, previewAsset: String, iconName: String?) -> some View {
        let isSelected = currentAppIcon == iconName
        return Button {
            selectAppIcon(iconName)
        } label: {
            VStack(spacing: 8) {
                Image(previewAsset)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(
                                isSelected ? previewAccent : Color.primary.opacity(0.14),
                                lineWidth: isSelected ? 2.5 : 0.8
                            )
                    }
                    .shadow(color: Color.black.opacity(isSelected ? 0.25 : 0.1), radius: isSelected ? 8 : 3, y: 3)

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(isSelected ? previewAccent : Color.secondary.opacity(0.45))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectAppIcon(_ iconName: String?) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        guard currentAppIcon != iconName else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.setAlternateIconName(iconName) { error in
            DispatchQueue.main.async {
                if let error {
                    lcShowError(error.localizedDescription)
                } else {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        currentAppIcon = UIApplication.shared.alternateIconName
                    }
                }
            }
        }
    }

    private func selectMode(_ style: String) {
        guard uiStyle != style else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            uiStyle = style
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
        let cols = ios18LargeIcons ? 3 : 4
        let count = ios18LargeIcons ? 9 : 12
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: ios18LargeIcons ? 7 : 5), count: cols)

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
                LazyVGrid(columns: gridCols, spacing: ios18LargeIcons ? 8 : 6) {
                    ForEach(0..<count, id: \.self) { idx in
                        VStack(spacing: 2.5) {
                            miniIcon(color: iconColors[idx % iconColors.count], size: ios18LargeIcons ? 22 : 17)
                            if !ios18LargeIcons {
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

                // Mini floating glass Dock
                HStack(spacing: 5) {
                    miniIcon(color: .blue, size: 16)
                    miniIcon(color: .pink, size: 16)
                    miniIcon(color: .green, size: 16)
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
        let fill: Color = {
            switch ios18IconStyle {
            case "dark": return Color(white: 0.14)
            case "tinted": return Color(white: 0.16)
            default: return color
            }
        }()
        let glyphColor: Color = {
            switch ios18IconStyle {
            case "dark": return color
            case "tinted": return previewAccent
            default: return .white.opacity(0.85)
            }
        }()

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
