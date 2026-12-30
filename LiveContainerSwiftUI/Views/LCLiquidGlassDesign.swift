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

import SwiftUI
import UIKit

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
                .glassEffect(.clear.interactive(interactive), in: shape)
                .overlay {
                    if accentGlow {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [accentColor.opacity(0.55), Color.white.opacity(0.28), accentColor.opacity(0.20)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                    }
                }
        case .regular:
            content
                .glassEffect(.regular.interactive(interactive), in: shape)
                .overlay {
                    if accentGlow {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.32), accentColor.opacity(0.34), Color.white.opacity(0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                    }
                }
        case .tinted:
            content
                .glassEffect(.regular.tint(accentColor.opacity(0.24)).interactive(interactive), in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [accentColor.opacity(0.75), Color.white.opacity(0.42), accentColor.opacity(0.35)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
                }
        }
    }

    private func fallbackGlass(content: Content, shape: RoundedRectangle) -> some View {
        let tintOpacity: Double = {
            switch variant {
            case .clear: return 0.10
            case .regular: return 0.28
            case .tinted: return 0.24
            }
        }()

        return content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if variant == .tinted {
                        shape.fill(
                            LinearGradient(
                                colors: [accentColor.opacity(0.28), Color(red: 12/255, green: 16/255, blue: 28/255).opacity(tintOpacity)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    } else {
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 14/255, green: 20/255, blue: 34/255).opacity(tintOpacity),
                                    Color(red: 8/255, green: 12/255, blue: 22/255).opacity(tintOpacity + 0.10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    shape.fill(
                        RadialGradient(
                            colors: [
                                (accentGlow ? accentColor.opacity(0.14) : Color.white.opacity(0.12)),
                                Color.clear
                            ],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 180
                        )
                    )
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            accentGlow ? accentColor.opacity(0.55) : Color.white.opacity(0.38),
                            Color.white.opacity(0.08),
                            accentGlow ? accentColor.opacity(0.28) : Color.white.opacity(0.20)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: variant == .tinted ? 1.0 : 0.75
                )
            }
            .shadow(color: .black.opacity(variant == .clear ? 0.24 : 0.34), radius: shadowRadius, y: shadowRadius * 0.45)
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
                    shape.strokeBorder(accentGlow ? accentColor.opacity(0.5) : Color.white.opacity(0.22), lineWidth: 0.7)
                }
        } else if #available(iOS 26.0, *) {
            switch variant {
            case .clear:
                content.glassEffect(.clear.interactive(interactive), in: shape)
            case .regular:
                content.glassEffect(.regular.interactive(interactive), in: shape)
            case .tinted:
                content.glassEffect(.regular.tint(accentColor.opacity(0.28)).interactive(interactive), in: shape)
            }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    if variant == .tinted {
                        shape.fill(accentColor.opacity(0.22))
                    }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                accentGlow ? accentColor.opacity(0.55) : Color.white.opacity(0.38),
                                Color.white.opacity(0.10),
                                Color.white.opacity(0.22)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
                }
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
