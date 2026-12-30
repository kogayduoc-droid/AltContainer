//
//  LCLiquidGlassDesign.swift
//  LiveContainerSwiftUI
//
//  AltContainer's signature Liquid Glass design system:
//  - Uses native iOS 26 `.glassEffect(...)` with interactive specular refraction
//    when running on iOS 26+.
//  - Pairs native glass with a subtle AltContainer accent-tinted refractive rim
//    driven by the user's chosen `LCiOS18Accent` palette.
//  - Provides an ultra-clean translucent frosted fallback on iOS 15-18 and
//    automatically adapts when `accessibilityReduceTransparency` is enabled.
//

import CoreText
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LCLiquidGlassVariant {
    case clear          // Airy transparent glass (Dock, Search Pill, Folders, Edit Mode pills)
    case regular        // Balanced frosted glass (Pop-up Menus, "đh" Dock, Settings cards)
    case tinted         // Accent-infused glass (Active drop zones, highlights, hero cards)
}

struct LCLiquidGlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    let variant: LCLiquidGlassVariant
    let interactive: Bool
    let accentGlow: Bool
    let shadowRadius: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"
    @AppStorage("LCLiquidGlassEnabled", store: LCUtils.appGroupUserDefault) private var glassEnabled: Bool = true

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if reduceTransparency || !glassEnabled {
            content
                .background(Color(red: 18/255, green: 22/255, blue: 32/255).opacity(0.92), in: shape)
                .overlay {
                    shape.strokeBorder(
                        accentGlow ? accentColor.opacity(0.45) : Color.white.opacity(0.18),
                        lineWidth: 0.7
                    )
                }
                .shadow(color: .black.opacity(0.28), radius: shadowRadius, y: shadowRadius * 0.45)
        } else if #available(iOS 26.0, *) {
            nativeGlass(content: content, shape: shape)
        } else {
            fallbackGlass(content: content, shape: shape)
        }
    }

    @available(iOS 26.0, *)
    @ViewBuilder
    private func nativeGlass(content: Content, shape: RoundedRectangle) -> some View {
        switch variant {
        case .clear:
            content
                .glassEffect(.regular.interactive(interactive), in: shape)
        case .regular:
            content
                .glassEffect(.regular.interactive(interactive), in: shape)
        case .tinted:
            content
                .glassEffect(.regular.tint(accentColor.opacity(0.20)).interactive(interactive), in: shape)
        }
    }

    private func fallbackGlass(content: Content, shape: RoundedRectangle) -> some View {
        let tintOpacity: Double = {
            switch variant {
            case .clear: return 0.14
            case .regular: return 0.30
            case .tinted: return 0.24
            }
        }()

        return content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if variant == .tinted {
                        shape.fill(accentColor.opacity(0.20))
                    } else {
                        shape.fill(Color.black.opacity(tintOpacity))
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
            }
            .shadow(color: .black.opacity(variant == .clear ? 0.20 : 0.28), radius: shadowRadius, y: shadowRadius * 0.4)
    }
}

struct LCLiquidGlassCapsuleSurface: ViewModifier {
    let variant: LCLiquidGlassVariant
    let interactive: Bool
    let accentGlow: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"
    @AppStorage("LCLiquidGlassEnabled", store: LCUtils.appGroupUserDefault) private var glassEnabled: Bool = true

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    func body(content: Content) -> some View {
        let shape = Capsule()
        if reduceTransparency || !glassEnabled {
            content
                .background(Color(red: 18/255, green: 22/255, blue: 32/255).opacity(0.92), in: shape)
                .overlay {
                    shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                }
        } else if #available(iOS 26.0, *) {
            switch variant {
            case .clear, .regular:
                content.glassEffect(.regular.interactive(interactive), in: shape)
            case .tinted:
                content.glassEffect(.regular.tint(accentColor.opacity(0.24)).interactive(interactive), in: shape)
            }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    if variant == .tinted {
                        shape.fill(accentColor.opacity(0.18))
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

// MARK: - User-Configurable Font Style & Scale

enum LCAppFontStyle: String, CaseIterable, Identifiable {
    case `default`
    case rounded
    case serif
    case monospaced

    var id: String { rawValue }

    var design: Font.Design {
        switch self {
        case .default: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }

    var title: String {
        switch self {
        case .default: return lcUI("font_default")
        case .rounded: return lcUI("font_rounded")
        case .serif: return lcUI("font_serif")
        case .monospaced: return lcUI("font_mono")
        }
    }
}

func lcAppFont(size: CGFloat, weight: Font.Weight = .regular, styleRaw: String? = nil, scale: Double? = nil) -> Font {
    _ = LCCustomFontManager.shared
    let raw = styleRaw ?? LCUtils.appGroupUserDefault.string(forKey: "LCiOS18FontStyle") ?? "default"
    let savedScale = scale ?? {
        let v = LCUtils.appGroupUserDefault.double(forKey: "LCiOS18FontScale")
        return v > 0.5 ? v : 1.0
    }()
    let clamped = CGFloat(min(max(savedScale, 0.85), 1.20))
    if raw.hasPrefix("custom:") {
        let psName = String(raw.dropFirst(7))
        if !psName.isEmpty {
            return .custom(psName, size: size * clamped)
        }
    }
    let design = (LCAppFontStyle(rawValue: raw) ?? .default).design
    return .system(size: size * clamped, weight: weight, design: design)
}

// MARK: - Custom Font File Manager (.otf / .ttf / .ttc)

struct LCCustomFontItem: Codable, Identifiable, Equatable {
    let id: String
    let displayName: String
    let postScriptName: String
    let fileName: String

    var styleKey: String { "custom:\(postScriptName)" }
}

final class LCCustomFontManager: ObservableObject {
    static let shared = LCCustomFontManager()

    @Published private(set) var fonts: [LCCustomFontItem] = []

    private let storageKey = "LCCustomFontsList_v1"

    private var fontsDirectory: URL {
        let dir = LCPath.lcGroupDocPath.appendingPathComponent("CustomFonts", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {
        load()
        registerAllFonts()
    }

    private func load() {
        guard let data = LCUtils.appGroupUserDefault.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([LCCustomFontItem].self, from: data) else {
            fonts = []
            return
        }
        fonts = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(fonts) {
            LCUtils.appGroupUserDefault.set(data, forKey: storageKey)
        }
    }

    private func registerAllFonts() {
        for item in fonts {
            let url = fontsDirectory.appendingPathComponent(item.fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    @discardableResult
    func importFont(from sourceURL: URL) -> LCCustomFontItem? {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.lowercased()
        let allowed = ["otf", "ttf", "ttc"]
        let finalExt = allowed.contains(ext) ? ext : "ttf"
        let id = UUID().uuidString
        let fileName = "\(id).\(finalExt)"
        let destURL = fontsDirectory.appendingPathComponent(fileName)

        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
        } catch {
            return nil
        }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(destURL as CFURL) as? [CTFontDescriptor],
              let firstDesc = descriptors.first,
              let psName = CTFontDescriptorCopyAttribute(firstDesc, kCTFontNameAttribute) as? String,
              !psName.isEmpty else {
            try? FileManager.default.removeItem(at: destURL)
            return nil
        }

        CTFontManagerRegisterFontsForURL(destURL as CFURL, .process, nil)

        let rawDisplay = (CTFontDescriptorCopyAttribute(firstDesc, kCTFontDisplayNameAttribute) as? String)
            ?? sourceURL.deletingPathExtension().lastPathComponent
        let item = LCCustomFontItem(
            id: id,
            displayName: rawDisplay.isEmpty ? psName : rawDisplay,
            postScriptName: psName,
            fileName: fileName
        )

        DispatchQueue.main.async {
            self.fonts.removeAll { $0.postScriptName == psName }
            self.fonts.insert(item, at: 0)
            self.persist()
            LCUtils.appGroupUserDefault.set(item.styleKey, forKey: "LCiOS18FontStyle")
        }
        return item
    }

    func deleteFont(_ item: LCCustomFontItem) {
        let url = fontsDirectory.appendingPathComponent(item.fileName)
        CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
        try? FileManager.default.removeItem(at: url)
        fonts.removeAll { $0.id == item.id }
        persist()
        if LCUtils.appGroupUserDefault.string(forKey: "LCiOS18FontStyle") == item.styleKey {
            LCUtils.appGroupUserDefault.set("default", forKey: "LCiOS18FontStyle")
        }
    }
}

final class LCCustomFontPickerPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = LCCustomFontPickerPresenter()

    func presentPicker() {
        DispatchQueue.main.async {
            guard let presenter = lcTopViewController() else { return }
            var types: [UTType] = [.font]
            for ext in ["otf", "ttf", "ttc"] {
                if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                    types.append(ut)
                }
            }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            picker.delegate = self
            picker.allowsMultipleSelection = false
            presenter.present(picker, animated: true)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        if LCCustomFontManager.shared.importFont(from: url) != nil {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            lcShowError(lcUI("font_import_failed"))
        }
    }
}

extension View {
    func lcLiquidGlass(
        cornerRadius: CGFloat,
        variant: LCLiquidGlassVariant = .regular,
        interactive: Bool = false,
        accentGlow: Bool = false,
        shadowRadius: CGFloat = 14
    ) -> some View {
        modifier(LCLiquidGlassSurface(
            cornerRadius: cornerRadius,
            variant: variant,
            interactive: interactive,
            accentGlow: accentGlow,
            shadowRadius: shadowRadius
        ))
    }

    func lcLiquidGlassCapsule(
        variant: LCLiquidGlassVariant = .clear,
        interactive: Bool = true,
        accentGlow: Bool = false
    ) -> some View {
        modifier(LCLiquidGlassCapsuleSurface(
            variant: variant,
            interactive: interactive,
            accentGlow: accentGlow
        ))
    }
}
