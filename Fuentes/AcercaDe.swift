// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

struct VistaAcercaDe: View {
  let grafito: Bool
  var ajustes = AjustesApp()
  var colores: Colores { Colores(grafito: grafito) }
  var segundo: Color { Color(nsColor: colores.secundario) }

  static var version: String {
    let info = Bundle.main.infoDictionary
    let corta = info?["CFBundleShortVersionString"] as? String ?? "–"
    let compilacion = info?["CFBundleVersion"] as? String ?? "–"
    return tr("Versión %@ (%@)", corta, compilacion)
  }

  var body: some View {
    VStack(spacing: 0) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable().frame(width: 112, height: 112)
      Text("Bespoke Files")
        .font(.interfaz(24, ajustes, peso: .semibold))
        .padding(.top, 10)
      Text(Self.version)
        .font(.interfaz(13, ajustes))
        .foregroundStyle(segundo)
        .textSelection(.enabled)
        .padding(.top, 3)
      Text(tr("Un explorador de archivos de un solo panel para el Mac, con iCloud Drive, Google Drive y unidades de red."))
        .font(.interfaz(13, ajustes))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 16)
      Spacer(minLength: 18)
      Text("© 2026 arithon-f")
        .font(.interfaz(11, ajustes))
        .foregroundStyle(segundo)
    }
    .padding(.horizontal, 32)
    .padding(.top, 40)
    .padding(.bottom, 20)
    .frame(width: 320, height: 330)
    .background(Color(nsColor: colores.fondo))
    .foregroundStyle(.white)
  }
}

final class GestorAcercaDe {
  static let compartido = GestorAcercaDe()
  private(set) var ventana: NSWindow?

  func abrir(grafito: Bool, ajustes: AjustesApp = .leer()) {
    ventana?.close()
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 330),
      styleMask: [.titled, .closable, .fullSizeContentView],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.isMovableByWindowBackground = true
    w.standardWindowButton(.miniaturizeButton)?.isHidden = true
    w.standardWindowButton(.zoomButton)?.isHidden = true
    w.backgroundColor = Colores(grafito: grafito).fondo
    w.contentView = NSHostingView(rootView: VistaAcercaDe(grafito: grafito, ajustes: ajustes))
    w.center()
    ventana = w
    w.makeKeyAndOrderFront(nil)
  }
}
