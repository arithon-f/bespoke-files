// SPDX-License-Identifier: MIT
import AppKit

let imagen = NSImage(size: NSSize(width: 1024, height: 1024))
imagen.lockFocus()
let contorno = NSBezierPath(
  roundedRect: NSRect(x: 99, y: 99, width: 826, height: 826), xRadius: 186, yRadius: 186)
let sombra = NSShadow()
sombra.shadowColor = NSColor.black.withAlphaComponent(0.35)
sombra.shadowBlurRadius = 23
sombra.shadowOffset = NSSize(width: 0, height: -15)
NSGraphicsContext.saveGraphicsState()
sombra.set()
NSColor.black.setFill()
contorno.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(
  starting: NSColor(srgbRed: 0.28, green: 0.35, blue: 0.46, alpha: 1),
  ending: NSColor(srgbRed: 0.09, green: 0.12, blue: 0.18, alpha: 1))!.draw(in: contorno, angle: -90)
NSColor.white.withAlphaComponent(0.15).setStroke()
contorno.lineWidth = 4
contorno.stroke()
NSImage(contentsOfFile: "Recursos/Carpeta-pestana-tinta.svg")!.draw(
  in: NSRect(x: 172, y: 172, width: 680, height: 680))
imagen.unlockFocus()
let png = NSBitmapImageRep(data: imagen.tiffRepresentation!)!.representation(
  using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
