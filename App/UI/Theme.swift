import SwiftUI
import UIKit
import HasoubCore

// The look of Hasoub 95, drawn for a phone: one flat grey, square windows with two-dot bevels, a flat blue title bar
// and pixel letters. Every control stays a real control, so VoiceOver and larger text sizes work.

/// A text in the app's language. Values go in as text, so digits stay Western.
func T(_ key: String, _ values: String...) -> String {
    let text = NSLocalizedString(key, comment: "")
    return values.isEmpty ? text : String(format: text, arguments: values.map { $0 as CVarArg })
}

/// Marks a text that is stored in English and translated where it is shown.
func K(_ key: String) -> String { key }

enum Language {
    static var isArabic: Bool { Bundle.main.preferredLocalizations.first == "ar" }

    /// Western digits in both languages.
    static var locale: Locale { Locale(identifier: isArabic ? "ar@numbers=latn" : "en_GB") }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    private static func format(_ date: Date, time: Bool) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: time ? .shortened : .omitted)
        style.locale = locale
        style.calendar = calendar
        return date.formatted(style)
    }

    static func day(_ date: Date?) -> String { date.map { format($0, time: false) } ?? "?" }
    static func moment(_ date: Date?) -> String { date.map { format($0, time: true) } ?? "?" }
}

enum Look {
    static func colour(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
              blue: Double(hex & 0xff) / 255)
    }

    static let ground = colour(0xc0c0c0), ink = colour(0x000000), ink2 = colour(0x3d4450)
    static let row = colour(0xffffff), line = colour(0xc0c0c0), title = colour(0x1450c8), onTitle = colour(0xffffff)
    static let pos = colour(0x1c6b22), neg = colour(0xb02a18), tip = colour(0xffffe1)
    static let hi = colour(0xffffff), mid = colour(0xdfdfdf), shadow = colour(0x808080), edge = colour(0x000000)
}

/// The pixel letters, Latin first and Arabic behind it, grown with the phone's text size in steps that keep every
/// dot on whole pixels of the screen (`PixelSize`).
struct PixelFont: ViewModifier {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.displayScale) private var scale
    let size: CGFloat
    let bold: Bool

    func body(content: Content) -> some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type))
        let wanted = UIFontMetrics(forTextStyle: .body).scaledValue(for: size, compatibleWith: traits)
        let sharp = PixelSize.nearest(to: wanted, scale: scale)
        let name = "\(sharp.dots)\(bold ? "b" : "")"
        let descriptor = UIFontDescriptor(name: "L\(name)", size: sharp.points)
            .addingAttributes([.cascadeList: [UIFontDescriptor(name: "R\(name)", size: sharp.points)]])
        return content.font(Font(UIFont(descriptor: descriptor, size: sharp.points)))
    }
}

extension View {
    func pixel(_ size: CGFloat = 16, bold: Bool = false) -> some View { modifier(PixelFont(size: size, bold: bold)) }

    /// Two dots of light and shade: raised for what can be pressed, sunk for fields and pressed buttons.
    func bevel(sunk: Bool = false) -> some View {
        overlay {
            Canvas { context, size in
                func ring(_ inset: CGFloat, _ lit: Color, _ dark: Color) {
                    let w = size.width - 2 * inset, h = size.height - 2 * inset
                    context.fill(Path(CGRect(x: inset, y: inset, width: w, height: 1)), with: .color(lit))
                    context.fill(Path(CGRect(x: inset, y: inset, width: 1, height: h)), with: .color(lit))
                    context.fill(Path(CGRect(x: inset, y: inset + h - 1, width: w, height: 1)), with: .color(dark))
                    context.fill(Path(CGRect(x: inset + w - 1, y: inset, width: 1, height: h)), with: .color(dark))
                }
                ring(0, sunk ? Look.shadow : Look.hi, sunk ? Look.hi : Look.edge)
                ring(1, sunk ? Look.edge : Look.mid, sunk ? Look.mid : Look.shadow)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct RetroButton: ButtonStyle {
    var primary = false
    var danger = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .pixel(16, bold: primary)
            .multilineTextAlignment(.center)
            .foregroundStyle(!enabled ? Look.shadow : danger ? Look.neg : Look.ink)
            .frame(maxWidth: .infinity, minHeight: 28)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Look.ground)
            .bevel(sunk: configuration.isPressed)
            .padding(primary ? 1 : 0)
            .background(primary ? Look.edge : .clear)
            .contentShape(Rectangle())
    }
}

/// The blue bar on top: a back arrow where there is somewhere to go back to, and the name.
struct TitleBar: View {
    let title: String
    var back: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            if let back {
                Button(action: back) {
                    PixelArrow().fill(Look.ink).frame(width: 9, height: 14)
                        .flipsForRightToLeftLayoutDirection(true)
                        .frame(width: 34, height: 30).background(Look.ground).bevel()
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(T("Back"))
            }
            Text(title).pixel(20, bold: true).foregroundStyle(Look.onTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, back == nil ? 12 : 8)
        .frame(minHeight: 48)
        .background(Look.title.ignoresSafeArea(edges: .top))
    }
}

struct PixelArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.height / 7
        for row in 0..<7 {
            let x = CGFloat(abs(3 - row)) * step
            path.addRect(CGRect(x: x, y: CGFloat(row) * step, width: step * 2, height: step))
        }
        return path
    }
}

/// One screen: title bar, windows that scroll, and the buttons of this step at the bottom.
struct Screen<Content: View, Footer: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    var back: (() -> Void)?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            TitleBar(title: title, back: back)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // With very large letters the buttons would fill the screen: they then scroll with the page.
                if type.isAccessibilitySize { buttons }
            }
            .scrollDismissesKeyboard(.interactively)
            if !type.isAccessibilitySize { buttons }
        }
        .background(Look.ground.ignoresSafeArea())
        .foregroundStyle(Look.ink)
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder private var buttons: some View {
        if Footer.self != EmptyView.self {
            VStack(spacing: 8) { footer }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(Look.ground)
                .overlay(alignment: .top) { Look.shadow.frame(height: 1) }
        }
    }
}

extension Screen where Footer == EmptyView {
    init(title: String, back: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, back: back, content: content, footer: { EmptyView() })
    }
}

/// A raised window with an optional blue head.
struct Panel<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).pixel(16, bold: true).foregroundStyle(Look.onTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Look.title)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(2)
        .background(Look.ground)
        .bevel()
    }
}

/// A name and its value, side by side, or under one another when the letters are large.
struct Fact: View {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).foregroundStyle(Look.ink2).fixedSize()
                Spacer(minLength: 8)
                Text(value).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(Look.ink2)
                Text(value)
            }
        }
        .pixel()
        .accessibilityElement(children: .combine)
    }
}

/// A sentence in a window.
struct Note: View {
    let text: String
    var colour = Look.ink

    init(_ text: String, colour: Color = Look.ink) {
        self.text = text
        self.colour = colour
    }

    var body: some View {
        Text(text).pixel().foregroundStyle(colour).fixedSize(horizontal: false, vertical: true)
    }
}

/// Something that went wrong, on a yellow note.
struct Warning: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Note(text, colour: Look.neg)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.tip)
            .overlay { Rectangle().stroke(Look.edge, lineWidth: 1) }
    }
}

/// A row to tick or to choose, with a drawn box.
struct CheckRow: View {
    let text: String
    var detail: String?
    let on: Bool
    /// One of several: a round-like mark instead of a tick.
    var radio = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Look.row
                    if on { Look.ink.padding(radio ? 6 : 4) }
                }
                .frame(width: 18, height: 18)
                .bevel(sunk: true)
                .accessibilityHidden(true)
                Text(text).pixel(16, bold: on).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let detail { Text(detail).pixel().foregroundStyle(Look.ink2) }
            }
            .foregroundStyle(Look.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A white sunk field.
struct RetroField: ViewModifier {
    func body(content: Content) -> some View {
        content.pixel().padding(10).frame(minHeight: 44).background(Look.row).bevel(sunk: true)
    }
}

/// Blocks that fill from the reading side.
struct BlockBar: View {
    let fraction: Double

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<20, id: \.self) { i in
                (Double(i) < (fraction * 20).rounded(.down) ? Look.title : Color.clear)
            }
        }
        .frame(height: 16)
        .padding(3)
        .background(Look.row)
        .bevel(sunk: true)
        .accessibilityElement()
        .accessibilityLabel(T("Progress"))
        .accessibilityValue("\(Int(fraction * 100))%")
    }
}

/// Like a video player: the screen does not sleep while `on` and Hasoub is in front.
extension View {
    func keepsScreenOn(_ on: Bool) -> some View { modifier(KeepScreenOn(on: on)) }
}

private struct KeepScreenOn: ViewModifier {
    let on: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { set(on) }
            .onChange(of: on) { _, on in set(on) }
            .onChange(of: scenePhase) { _, phase in set(on && phase == .active) }
            .onDisappear { set(false) }
    }

    private func set(_ value: Bool) { UIApplication.shared.isIdleTimerDisabled = value }
}
