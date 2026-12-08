import AppKit

let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(red: 0.98, green: 0.55, blue: 0.24, alpha: 1),
               ending: NSColor(red: 0.86, green: 0.22, blue: 0.20, alpha: 1))!.draw(in: shape, angle: -90)
    let config = NSImage.SymbolConfiguration(pointSize: 440, weight: .medium)
        .applying(.init(paletteColors: [.white]))
    let book = NSImage(systemSymbolName: "book.pages.fill", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    book.draw(in: NSRect(x: (size - book.size.width) / 2, y: (size - book.size.height) / 2,
                         width: book.size.width, height: book.size.height))
    return true
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
