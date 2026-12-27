import AppKit
import SwiftUI

enum Theme {
    // 中性灰阶调色板：主背景、请求行与选中行。
    static let sidebarBackground = dynamic(light: 0xF2F2F4, dark: 0x1D2021)
    static let panelBackground = dynamic(light: 0xFFFFFF, dark: 0x1D2021)
    static let elevatedBackground = dynamic(light: 0xF7F7F8, dark: 0x242629)
    static let toolbarBackground = dynamic(light: 0xEDEDEF, dark: 0x242629)
    static let listBackground = dynamic(light: 0xFFFFFF, dark: 0x1E1E1E)
    static let rowBackground = dynamic(light: 0xFBFBFC, dark: 0x26282A)
    static let rowSelected = dynamic(light: 0xE1E2E5, dark: 0x464745)
    static let detailHeaderBackground = dynamic(light: 0xF4F4F6, dark: 0x171819)
    static let panelHeaderBackground = dynamic(light: 0xEFEFF1, dark: 0x242629)
    static let codeBackground = dynamic(light: 0xF7F7F8, dark: 0x191B1C)
    static let codeIndentGuide = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.045)
    static let fieldBackground = dynamic(light: 0xF3F3F5, dark: 0x242629)
    static let tabSelectedFill = dynamic(light: 0xE3E4E7, dark: 0x343638)
    static let badgeBackground = dynamic(light: 0xE8E9EB, dark: 0x3B3D3F)
    static let badgeText = dynamic(light: 0x333436, dark: 0xE5E5E5)
    static let pillSelectedFill = dynamic(light: 0x4C4D50, dark: 0x4C4D50)
    static let pillSelectedText = Color.white

    static let hairline = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.11, darkAlpha: 0.09)
    static let strongHairline = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.20, darkAlpha: 0.17)
    static let subtleFill = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.045)
    static let selection = rowSelected

    static let textPrimary = dynamic(light: 0x1E1F21, dark: 0xE6E6E6)
    static let textSecondary = dynamic(light: 0x66676B, dark: 0xA0A0A1)
    static let textTertiary = dynamic(light: 0x8B8C90, dark: 0x737577)
    static let keyText = dynamic(light: 0x303134, dark: 0xD0D1D2)
    static let valueText = dynamic(light: 0x55565A, dark: 0xB8B9BA)
    static let urlText = dynamic(light: 0x44454A, dark: 0xC9CACB)
    static let icon = dynamic(light: 0x6F7074, dark: 0x9A9B9D)
    static let iconSelected = dynamic(light: 0x1E1F21, dark: 0xE6E6E6)

    // 语义色只在状态码、错误、警告和少量关键标记上使用。
    static let accent = dynamic(light: 0x2F73BD, dark: 0x3B82C4)
    static let green = dynamic(light: 0x1F9E38, dark: 0x28CA42)
    static let orange = dynamic(light: 0xC97A12, dark: 0xE59023)
    static let red = dynamic(light: 0xD43A32, dark: 0xFF453A)
    static let purple = dynamic(light: 0x7557B8, dark: 0x8E73C9)
    static let teal = dynamic(light: 0x3B858C, dark: 0x5D9EA6)
    static let warning = dynamic(light: 0xA66F1D, dark: 0xD49B4A)
    static let statusRedirect = dynamic(light: 0x356F9F, dark: 0x5D9EC7)
    static let numberValue = dynamic(light: 0x8C5E25, dark: 0xC9A46C)
    static let booleanValue = dynamic(light: 0x3F6394, dark: 0x7D9CC5)

    private static func dynamic(
        light: UInt32,
        dark: UInt32,
        lightAlpha: CGFloat = 1,
        darkAlpha: CGFloat = 1
    ) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let hex = isDark ? dark : light
                let alpha = isDark ? darkAlpha : lightAlpha
                return NSColor(
                    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                    green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255,
                    alpha: alpha
                )
            }
        )
    }
}

enum DisplayFormatter {
    static func bytes(_ count: Int) -> String {
        if count < 1_024 {
            return "\(max(0, count)) B"
        }
        if count < 1_024 * 1_024 {
            return String(format: "%.1f KB", Double(count) / 1_024)
        }
        return String(format: "%.2f MB", Double(count) / (1_024 * 1_024))
    }

    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: date)
    }
}
