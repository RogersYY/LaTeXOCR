//
//  MenuBarIcon.swift
//  LaTeXOCR
//
//  菜单栏图标：3×3 的迷你热力图，与图标旁的今日贡献数对应。
//

import AppKit

enum MenuBarIcon {
    /// 每格的不透明度，从左上到右下逐渐变深。
    private static let opacities: [[CGFloat]] = [
        [0.35, 0.35, 0.7],
        [0.35, 0.7, 1],
        [0.7, 1, 1],
    ]

    /// 模板图片：系统按菜单栏的深浅自动着色。
    static func make() -> NSImage {
        let cell: CGFloat = 4
        let step: CGFloat = 5
        let inset: CGFloat = 2
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            for (row, values) in opacities.enumerated() {
                for (column, opacity) in values.enumerated() {
                    let square = NSRect(
                        x: inset + CGFloat(column) * step, y: inset + CGFloat(row) * step, width: cell, height: cell
                    )
                    NSColor.black.withAlphaComponent(opacity).setFill()
                    NSBezierPath(roundedRect: square, xRadius: 1, yRadius: 1).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "LaTeXOCR"
        return image
    }
}
