import SwiftUI
import UIKit

enum SwissPalette {
    static let paper = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.114, green: 0.114, blue: 0.102, alpha: 1.0) // #1d1d1a
            : UIColor(red: 0.949, green: 0.937, blue: 0.910, alpha: 1.0) // #f2efe8
    })

    static let paperRaised = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.145, green: 0.145, blue: 0.129, alpha: 1.0) // #252521
            : UIColor(red: 0.973, green: 0.961, blue: 0.933, alpha: 1.0) // #f8f5ee
    })

    static let paperInput = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.094, green: 0.094, blue: 0.086, alpha: 1.0) // #181816
            : UIColor(red: 0.992, green: 0.988, blue: 0.976, alpha: 1.0) // #fdfcf9
    })

    static let ink = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.922, green: 0.906, blue: 0.871, alpha: 1.0) // #ebe7de
            : UIColor(red: 0.141, green: 0.141, blue: 0.129, alpha: 1.0) // #242421
    })

    static let inkSoft = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.667, green: 0.651, blue: 0.616, alpha: 1.0) // #aaa69d
            : UIColor(red: 0.384, green: 0.380, blue: 0.357, alpha: 1.0) // #62615b
    })

    static let line = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.922, green: 0.906, blue: 0.871, alpha: 0.18)
            : UIColor(red: 0.176, green: 0.173, blue: 0.157, alpha: 0.18)
    })

    static let lineStrong = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.922, green: 0.906, blue: 0.871, alpha: 0.38)
            : UIColor(red: 0.176, green: 0.173, blue: 0.157, alpha: 0.38)
    })

    static let accent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.847, green: 0.714, blue: 0.549, alpha: 1.0) // #d8b68c
            : UIColor(red: 0.420, green: 0.306, blue: 0.176, alpha: 1.0) // #6b4e2d
    })

    static let signal = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.878, green: 0.353, blue: 0.278, alpha: 1.0) // #e05a47
            : UIColor(red: 0.784, green: 0.243, blue: 0.169, alpha: 1.0) // #c83e2b
    })

    static let ok = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.400, green: 0.702, blue: 0.545, alpha: 1.0) // #66b38b
            : UIColor(red: 0.176, green: 0.416, blue: 0.310, alpha: 1.0) // #2d6a4f
    })
}

struct SwissRule: View {
    var strong: Bool = false
    var body: some View {
        Rectangle()
            .fill(strong ? SwissPalette.lineStrong : SwissPalette.line)
            .frame(height: 1)
    }
}

struct SwissVerticalRule: View {
    var strong: Bool = false
    var body: some View {
        Rectangle()
            .fill(strong ? SwissPalette.lineStrong : SwissPalette.line)
            .frame(width: 1)
    }
}

struct SwissLabel: View {
    let text: String
    var color: Color = SwissPalette.inkSoft

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .tracking(1.2)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }
}

struct SwissPrimaryButtonStyle: ButtonStyle {
    var isDestructive: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .default))
            .tracking(0.6)
            .foregroundStyle(SwissPalette.paper)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(
                (isDestructive ? SwissPalette.signal : SwissPalette.ink)
                    .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1.0) : 0.35)
            )
            .overlay(
                Rectangle()
                    .strokeBorder(isDestructive ? SwissPalette.signal : SwissPalette.ink, lineWidth: 1)
                    .opacity(isEnabled ? 1.0 : 0.25)
            )
    }
}

struct SwissOutlineButtonStyle: ButtonStyle {
    var accentBorder: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium, design: .default))
            .tracking(0.4)
            .foregroundStyle(isEnabled ? SwissPalette.ink : SwissPalette.inkSoft)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                configuration.isPressed
                    ? SwissPalette.ink.opacity(0.08)
                    : Color.clear
            )
            .overlay(
                Rectangle()
                    .strokeBorder(accentBorder ? SwissPalette.lineStrong : SwissPalette.line, lineWidth: 1)
            )
    }
}
