import AppKit
import SwiftUI

enum Palette {
    static let green = Color(red: 0x2E / 255, green: 0xE3 / 255, blue: 0x7F / 255)
    static let yellow = Color(red: 0xF4 / 255, green: 0xF0 / 255, blue: 0x1C / 255)
    static let red = Color(red: 0xFF / 255, green: 0x3D / 255, blue: 0x17 / 255)
    static let pillTrack = Color(white: 0.2)
    static let panelTrack = Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
    static let panelHover = Color(red: 0x3F / 255, green: 0x3F / 255, blue: 0x42 / 255)
    static let muted = Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255)
}

private func hex(_ value: UInt32) -> Color {
    Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
}

private let brandColors: [String: Color] = [
    "claudeAgent": hex(0xD97757),
    "codex": hex(0xF4F4F5),
    "grok": hex(0xB0B0B0),
    "antigravity": hex(0x8C7BD1),
    "cursor": hex(0x8B8B8B),
    "opencode": hex(0x5B9BBD),
    "pi": hex(0x4D9F8A),
    "muse": hex(0x0866FF),
]

func brandColor(_ id: String) -> Color {
    brandColors[id] ?? hex(0x8B8B8B)
}

@MainActor private var iconCache: [String: NSImage] = [:]

@MainActor func providerIcon(_ name: String?) -> NSImage? {
    guard let name else { return nil }
    if let cached = iconCache[name] { return cached }
    let image = Bundle.main.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:))
    iconCache[name] = image
    return image
}

@MainActor enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var data: Animation? { reduced ? nil : .timingCurve(0.645, 0.045, 0.355, 1, duration: 0.3) }
    static var move: Animation? { reduced ? nil : .timingCurve(0.645, 0.045, 0.355, 1, duration: 0.22) }
    static let hover = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.15)
    static let press = Animation.timingCurve(0.25, 0.46, 0.45, 0.94, duration: 0.15)
}

struct Ring: View {
    let provider: ProviderUsage
    let size: CGFloat
    let line: CGFloat
    let iconSize: CGFloat
    let track: Color

    var body: some View {
        ZStack {
            Circle().inset(by: line / 2).stroke(track, lineWidth: line)
            Circle().inset(by: line / 2)
                .trim(from: 0, to: CGFloat(provider.left) / 100)
                .stroke(provider.resetPassed() ? Palette.muted : brandColor(provider.id), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let icon = providerIcon(provider.icon) {
                Image(nsImage: icon).resizable().scaledToFit().frame(width: iconSize, height: iconSize)
            } else {
                Text(provider.name.prefix(1)).font(.system(size: iconSize, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

struct Pill: View {
    let provider: ProviderUsage

    var body: some View {
        HStack(spacing: 6) {
            Ring(provider: provider, size: 20, line: 2.5, iconSize: 10, track: Palette.pillTrack)
            Text("\(provider.left)%")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(provider.resetPassed() ? Palette.muted : .white)
        }
        .padding(.leading, 2)
        .padding(.trailing, 10)
        .frame(height: 24)
        .background(Capsule().fill(.black))
    }
}

struct Tail: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 22, sy = rect.height / 10
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 10 * sy))
        path.addCurve(to: CGPoint(x: 11 * sx, y: 0), control1: CGPoint(x: 6 * sx, y: 10 * sy), control2: CGPoint(x: 8 * sx, y: 0))
        path.addCurve(to: CGPoint(x: 22 * sx, y: 10 * sy), control1: CGPoint(x: 14 * sx, y: 0), control2: CGPoint(x: 16 * sx, y: 10 * sy))
        path.closeSubpath()
        return path
    }
}

struct ProviderRow: View {
    let provider: ProviderUsage

    var body: some View {
        HStack(spacing: 12) {
            Ring(provider: provider, size: 34, line: 3, iconSize: 15, track: Palette.panelTrack)
                .animation(Motion.data, value: provider.left)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name).font(.system(size: 14, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                Text(subtitle(for: provider)).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                if let others = othersLine(for: provider) {
                    Text(others).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                if let credits = resetCreditsLine(for: provider) {
                    Text(credits).font(.system(size: 12)).foregroundStyle(Palette.green).lineLimit(1)
                }
                if let stale = refreshLine(for: provider) {
                    Text(stale).font(.system(size: 12)).foregroundStyle(Palette.yellow.opacity(0.8)).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(provider.left)%")
                    .font(.system(size: 20, weight: .medium).monospacedDigit())
                    .foregroundStyle(provider.resetPassed() ? Palette.muted : .white)
                    .contentTransition(.numericText(value: Double(provider.left)))
                    .animation(Motion.data, value: provider.left)
                Text("left").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.97 : 1)
            .opacity(configuration.isPressed && Motion.reduced ? 0.7 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct CloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(hovering ? .white : Palette.muted)
                .frame(width: 22, height: 22)
                .background(Circle().fill(hovering ? Palette.panelHover : Palette.panelTrack))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityLabel("Close")
    }
}

struct UsagePanel: View {
    static let width: CGFloat = 360

    let providers: [ProviderUsage]
    let tailX: CGFloat
    let showsTail: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Tail().fill(.black).frame(width: 22, height: 10).padding(.leading, tailX - 11).offset(y: 1)
                .opacity(showsTail ? 1 : 0)
                .animation(Motion.move, value: tailX)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 10) {
                    Text("Weekly Limits").font(.system(size: 17)).foregroundStyle(.white)
                    Spacer()
                    CloseButton(action: onClose)
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
                if providers.isEmpty {
                    Text("No usage yet. Open T3 Code to refresh limits.")
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 6).padding(.bottom, 8)
                }
                ForEach(providers) { ProviderRow(provider: $0) }
            }
            .padding(.top, 16)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.black))
        }
        .frame(width: Self.width)
        .environment(\.colorScheme, .dark)
    }
}
