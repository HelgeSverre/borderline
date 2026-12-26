import AppKit
import SwiftUI

struct BorderColor: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let hex: String

    var nsColor: NSColor {
        NSColor(hex: hex) ?? .systemBlue
    }

    var swiftUIColor: Color {
        Color(nsColor: nsColor)
    }

    static let presets: [BorderColor] = [
        BorderColor(id: "red", name: "Red", hex: "#FF453A"),
        BorderColor(id: "orange", name: "Orange", hex: "#FF9F0A"),
        BorderColor(id: "yellow", name: "Yellow", hex: "#FFD60A"),
        BorderColor(id: "green", name: "Green", hex: "#30D158"),
        BorderColor(id: "teal", name: "Teal", hex: "#40C8E0"),
        BorderColor(id: "blue", name: "Blue", hex: "#0A84FF"),
        BorderColor(id: "purple", name: "Purple", hex: "#BF5AF2"),
        BorderColor(id: "pink", name: "Pink", hex: "#FF375F"),
    ]

    static func byID(_ id: String) -> BorderColor? {
        presets.first { $0.id == id }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
        let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
        let b = CGFloat(value & 0x0000FF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
