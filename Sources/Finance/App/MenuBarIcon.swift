import AppKit

/// Finance's menu bar icon: an SF Symbol drawn as a template, so macOS tints it for a light or dark menu bar.
enum MenuBarIcon {
    private static let symbolName = "creditcard"

    static func image() -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Finance")?
            .withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        return image
    }
}
