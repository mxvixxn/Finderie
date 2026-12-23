import AppKit
import SwiftUI
import ZipCore

/// 화면 색. 강조는 사용자가 시스템 설정에서 고른 강조 색을 따르고, 하늘색은 지퍼 그림에만 쓴다.
enum Theme {
    /// 버튼, 진행 막대, 강조 글자
    static let accent = Color.accentColor
    /// 아이콘의 손잡이 몸통 색
    static let sky = Color(red: 0x2F / 255, green: 0xA6 / 255, blue: 0xF2 / 255)
    /// 아이콘의 손잡이 고리 색
    static let skyLight = Color(red: 0x7C / 255, green: 0xCF / 255, blue: 1)
    /// 성공 · 경고. 카드 위 작은 글자에도 쓰므로 라이트 · 다크에서 각각 읽히는 색을 쓴다 (대비 4.5:1 이상)
    static let success = adaptive(light: (0x1B, 0x7F, 0x45), dark: (0x5A, 0xD0, 0x92))
    static let warning = adaptive(light: (0xA9, 0x4F, 0x06), dark: (0xF5, 0xA3, 0x55))

    /// 카드 바탕 (라이트: 흰색, 다크: 짙은 회색)
    static let card = Color(nsColor: .controlBackgroundColor)
    /// 카드 테두리
    static let hairline = Color.primary.opacity(0.08)

    private typealias RGB = (Int, Int, Int)

    private static func adaptive(light: RGB, dark: RGB) -> Color {
        func color(_ c: RGB) -> NSColor {
            NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        }
        let (day, night) = (color(light), color(dark))
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
        })
    }
}

/// 앱 아이콘과 같은 지퍼 그림 (위가 진하고 아래로 갈수록 연한 이빨 + 하늘색 손잡이).
struct ZipperGlyph: View {
    var size: CGFloat = 64
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, area in
            let s = area.width / 100
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x * s, y: y * s, width: w * s, height: h * s), cornerRadius: r * s)
            }
            let dark = scheme == .dark
            let teethGradient = Gradient(colors: dark
                ? [Color(white: 0.96), Color(white: 0.34)]
                : [Color(white: 0.08), Color(red: 0.71, green: 0.73, blue: 0.76)])
            var teeth = Path()
            let spots: [(CGFloat, CGFloat)] = [(41, 2), (51, 6), (41, 10), (51, 14), (41, 18), (51, 22),
                                               (41, 82), (51, 86), (41, 90), (51, 94)]
            for (x, y) in spots { teeth.addPath(box(x, y, 8, 4.6, 2.3)) }
            ctx.fill(teeth, with: .linearGradient(teethGradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: area.height)))

            var tab = box(37.5, 42, 25, 44, 12.5)
            tab.addPath(box(44.5, 64, 11, 15, 5.5))
            ctx.fill(tab, with: .color(Theme.skyLight), style: FillStyle(eoFill: true))
            ctx.fill(box(29, 24, 42, 24, 12), with: .color(Theme.sky))
            ctx.fill(box(44, 31, 12, 4, 2), with: .color(.white.opacity(0.85)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 카드 모양. macOS 26부터는 Liquid Glass, 그 이전에는 바탕 + 얇은 테두리.
/// border를 주면(경고 카드 등) 유리 위에도 그 색 테두리를 그린다.
struct CardBackground: ViewModifier {
    var radius: CGFloat = 12
    var border: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            content
                .glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(border ?? .clear, lineWidth: 0.5))
        } else {
            content
                .background(Theme.card, in: shape)
                .overlay(shape.strokeBorder(border ?? Theme.hairline, lineWidth: 0.5))
        }
    }
}

extension View {
    func card(radius: CGFloat = 12, border: Color? = nil) -> some View {
        modifier(CardBackground(radius: radius, border: border))
    }
}

// MARK: - Liquid Glass

/// macOS 26부터는 Liquid Glass, 그 이전에는 비슷한 반투명 재질로 그린다.
extension View {
    /// 유리 바탕. tint를 주면 그 색이 은은하게 비치고, interactive면 누를 때 반응한다.
    @ViewBuilder
    func glassSurface(in shape: some Shape, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26, *) {
            glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .background(tint ?? .clear, in: shape)
        }
    }

    /// 내용 위에 떠 있는 유리판(아래 알약). 밑으로 글자가 지나가므로 밝은 테두리와 옅은 그림자로 구분되게 한다.
    @ViewBuilder
    func glassPane(in shape: some Shape) -> some View {
        Group {
            if #available(macOS 26, *) {
                glassEffect(.regular, in: shape)
            } else {
                background(.regularMaterial, in: shape)
            }
        }
        .overlay {
            shape.stroke(Color.white.opacity(0.55), lineWidth: 1).blendMode(.plusLighter)
            shape.stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }

    /// 유리 단추. prominent는 강조색이 채워진 주 단추. 크기와 상관없이 모두 알약 모양이다 (macOS 26).
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent {
                // 시스템 강조 단추는 모서리가 네모나고 buttonBorderShape도 듣지 않아서, 옆 단추와 같은 알약으로 잘라 낸다
                buttonStyle(.glassProminent).tint(Theme.accent).clipShape(Capsule())
            } else {
                buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

/// 글자 폭에 맞춘 강조 단추의 이름. 강조 단추는 좌우 여백이 좁아서 옆의 유리 단추와 비슷해지게 넓힌다.
struct ProminentLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View { Text(title).padding(.horizontal, 6) }
}

/// 아이콘만 있는 둥근 버튼 (취소 ✕, Finder에서 보기 등)
struct IconButton: View {
    let systemName: String
    let label: String
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: filled ? 10 : 13, weight: filled ? .bold : .medium))
                .foregroundStyle(.secondary)
                .frame(width: filled ? 26 : 30, height: filled ? 26 : 30)
                .contentShape(Circle())
                .modifier(GlassCircle(enabled: filled))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: - 표시 형식

enum Fmt {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    static func seconds(_ t: TimeInterval) -> String {
        if t < 0.1 { return "0.1초 미만" }
        if t < 10 { return String(format: "%.1f초", t) }
        if t < 60 { return "\(Int(t.rounded()))초" }
        return "\(Int(t) / 60)분 \(Int(t) % 60)초"
    }

    /// 소리 구간 길이 (0.1초 단위): "45.3초", "1분 32.7초", "1시간 2분 5.0초"
    static func clipLength(_ t: TimeInterval) -> String {
        let tenths = Int((max(t, 0) * 10).rounded()) // 먼저 반올림해야 59.96초가 "60.0초"가 되지 않는다
        let h = tenths / 36000, m = (tenths / 600) % 60, s = tenths % 600
        let sec = "\(s / 10).\(s % 10)초"
        if h > 0 { return "\(h)시간 \(m)분 \(sec)" }
        return tenths >= 600 ? "\(m)분 \(sec)" : sec
    }

    /// 손잡이 시각 (0.1초 단위): "0:12.3", "1:45.0", "1:02:03.4"
    static func timestamp(_ t: TimeInterval) -> String {
        let tenths = Int((max(t, 0) * 10).rounded())
        let h = tenths / 36000, m = (tenths / 600) % 60, s = tenths % 600
        let sec = String(format: "%02d.%d", s / 10, s % 10)
        return h > 0 ? "\(h):" + String(format: "%02d", m) + ":\(sec)" : "\(m):\(sec)"
    }

    static func timeLeft(_ t: TimeInterval) -> String {
        if t < 1 { return "곧 끝나요" }
        if t < 60 { return "약 \(Int(t.rounded(.up)))초 남음" }
        return "약 \(Int((t / 60).rounded(.up)))분 남음"
    }

    static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.unitsStyle = .full
        if Date().timeIntervalSince(date) < 60 { return "방금" }
        return f.localizedString(for: date, relativeTo: Date())
    }

    /// 이름 뒤에 붙일 목적격 조사 (을/를). 한글은 받침으로, 영문·숫자는 읽는 소리로 대강 판단한다.
    static func objectParticle(for word: String) -> String {
        guard let last = word.trimmingCharacters(in: .whitespaces).unicodeScalars.last else { return "을(를)" }
        let v = last.value
        if (0xAC00...0xD7A3).contains(v) { return (v - 0xAC00) % 28 == 0 ? "를" : "을" }
        let c = Character(last).lowercased()
        if "013678".contains(c) { return "을" }
        if "2459".contains(c) { return "를" }
        if "bklmnpt".contains(c) { return "을" }
        return "를"
    }

    static func quoted(_ name: String) -> String { "‘\(name)’\(objectParticle(for: name))" }
    /// 따옴표만 (조사 없이)
    static func quoted(_ name: String, particle: Bool) -> String { particle ? quoted(name) : "‘\(name)’" }
    /// ‘이름’이 / ‘이름’가
    static func subject(_ name: String) -> String {
        "‘\(name)’" + (objectParticle(for: name) == "를" ? "가" : "이")
    }
}

extension NameEncoding {
    /// 칩에 쓰는 짧은 이름
    var shortTitle: String {
        switch self {
        case .windowsUTF8: return "Windows 호환"
        case .windowsCP949: return "구형 Windows"
        case .macDefault: return "Mac 기본"
        }
    }

    /// 완료 카드에 쓰는 설명
    var resultTitle: String {
        switch self {
        case .windowsUTF8: return "Windows 호환(UTF-8)"
        case .windowsCP949: return "구형 Windows 호환(CP949)"
        case .macDefault: return "Mac 기본 방식"
        }
    }
}

/// 채운 IconButton의 둥근 유리 바탕
private struct GlassCircle: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.glassSurface(in: Circle(), interactive: true)
        } else {
            content
        }
    }
}
