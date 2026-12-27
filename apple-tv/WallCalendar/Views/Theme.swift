import SwiftUI

extension Color {
    init(hex: String) {
        let n = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0x9AA3AF
        self.init(red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }

    /// An event's fill: its calendar's color, dark enough for white text.
    var deep: Color { mix(with: .black, by: 0.52) }
    /// The same color for text and small marks on black.
    var bright: Color { mix(with: .white, by: 0.28) }
}

enum Theme {
    static let sun = Color(hex: "#ffc53d")
    static let sky = Color(hex: "#5cb8ff")
    static let leaf = Color(hex: "#6fdc8c")
    static let coral = Color(hex: "#ff8a73")
    static let grape = Color(hex: "#c79bff")
    static let rose = Color(hex: "#ff8fbf")
    static let quiet = Color(white: 0.66)
    static let line = Color(white: 0.2)
    static let raised = Color(white: 0.11)
}

extension Font {
    /// Rounded, like the iPad page. Nothing smaller than 22: it's read from a couch.
    static func round(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Focused means white with black text, everywhere. Nothing grows when it's
/// focused, because the bars across a week are laid over the days.
struct TVButton: ButtonStyle {
    var isOn = false
    var pad: CGFloat = 22

    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, isOn: isOn, pad: pad) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        var configuration: Configuration
        var isOn: Bool
        var pad: CGFloat

        var body: some View {
            configuration.label
                .padding(.horizontal, pad)
                .padding(.vertical, 11)
                .foregroundStyle(isFocused ? .black : isOn ? .white : Theme.quiet)
                .background(isFocused ? .white : isOn ? Color(white: 0.22) : .clear, in: .capsule)
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// For rows and cells, which draw themselves differently when focused.
struct PlainFocus<Shape: InsettableShape>: ButtonStyle {
    var shape: Shape
    var rest: Color = .clear

    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, shape: shape, rest: rest) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        var configuration: Configuration
        var shape: Shape
        var rest: Color

        var body: some View {
            configuration.label
                .background(isFocused ? Color(white: 0.24) : rest, in: shape)
                .overlay { if isFocused { shape.strokeBorder(.white, lineWidth: 4) } }
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

extension ButtonStyle where Self == PlainFocus<RoundedRectangle> {
    static func row(_ radius: CGFloat = 14, rest: Color = .clear) -> PlainFocus<RoundedRectangle> {
        PlainFocus(shape: RoundedRectangle(cornerRadius: radius), rest: rest)
    }
}

struct WeatherIcon: View {
    var name: String?

    static let symbols = [
        "sun": "sun.max.fill", "partly": "cloud.sun.fill", "cloudy": "cloud.fill", "rain": "cloud.rain.fill",
        "thunder": "cloud.bolt.rain.fill", "snow": "cloud.snow.fill", "fog": "cloud.fog.fill", "wind": "wind",
        "moon": "moon.stars.fill", "mooncloud": "cloud.moon.fill"]

    var body: some View {
        if let name {
            Image(systemName: Self.symbols[name] ?? "cloud.fill").symbolRenderingMode(.multicolor)
                .foregroundStyle(.white)
        }
    }
}

struct BinIcon: View {
    var kind: String

    var body: some View {
        switch kind {
        case "recycle": Image(systemName: "arrow.3.trianglepath").foregroundStyle(Theme.sky).accessibilityLabel("Recycling")
        case "green": Image(systemName: "leaf.fill").foregroundStyle(Theme.leaf).accessibilityLabel("Yard waste")
        case "sweep": Text("🧹").accessibilityLabel("Street sweeping")
        default: Image(systemName: "trash.fill").foregroundStyle(Color(white: 0.78)).accessibilityLabel("Trash")
        }
    }
}

/// One dot per calendar, so an event two people share shows both.
struct Dots: View {
    var colors: [Color]
    var size: CGFloat = 14

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(colors.prefix(3).indices, id: \.self) { i in
                Circle().fill(colors[i].bright).frame(width: size, height: size)
                    .overlay(Circle().strokeBorder(.black, lineWidth: i == 0 ? 0 : 2))
            }
        }
    }
}

/// Shows as many as there's room for, and says how many are missing.
struct Fitting<Item, Row: View>: View {
    var items: [Item]
    var spacing: CGFloat = 8
    var most = 20
    @ViewBuilder var row: (Item) -> Row

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Array((0...min(most, items.count)).reversed()), id: \.self) { count in
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(0..<count, id: \.self) { row(items[$0]) }
                    if count < items.count, count > 0 {
                        Text("and \(items.count - count) more").font(.round(24)).foregroundStyle(Theme.quiet)
                    }
                }
            }
        }
    }
}
