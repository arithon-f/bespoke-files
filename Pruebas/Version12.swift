// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion12() throws {
    // Ícono de carpeta: «Pestaña» por defecto, «Canto» como opción, un dibujo por paleta.
    let suiteV12 = UserDefaults(suiteName: suite + ".v12")!
    defer { suiteV12.removePersistentDomain(forName: suite + ".v12") }
    let antiguos = try JSONDecoder().decode(AjustesApp.self, from: Data("{}".utf8))
    verificar(
      AjustesApp().iconoCarpeta == .pestana && antiguos.iconoCarpeta == .pestana,
      "V12: el ícono de carpeta por defecto es Pestaña, también con ajustes guardados antes")
    var conCanto = AjustesApp()
    conCanto.iconoCarpeta = .canto
    conCanto.guardar(suiteV12)
    verificar(
      AjustesApp.leer(suiteV12).iconoCarpeta == .canto, "V12: el ícono de carpeta elegido se conserva")
    let generico = NSWorkspace.shared.icon(for: .folder)
    var dibujos = [NSImage]()
    for estilo in IconoCarpeta.allCases {
      for grafito in [false, true] { dibujos.append(iconoCarpeta(estilo, grafito: grafito)) }
    }
    verificar(
      dibujos.count == 4 && dibujos.allSatisfy { $0 !== generico && $0.size.width > 0 }
        && Set(dibujos.map { ObjectIdentifier($0) }).count == 4
        && iconoCarpeta(.canto, grafito: true) === dibujos[3],
      "V12: cada estilo de carpeta tiene su dibujo por paleta y se carga una sola vez")
  }
}
