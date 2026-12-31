// SPDX-License-Identifier: MIT
import Foundation

enum Idioma {
  static let codigo = Bundle.main.preferredLocalizations.first ?? "en"
  static let locale: Locale = {
    if Locale.current.language.languageCode?.identifier == codigo { return .current }
    let region = Locale.current.region?.identifier ?? (codigo == "es" ? "CL" : "GB")
    return Locale(identifier: "\(codigo)_\(region)")
  }()
  private static let formateadorNumero: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.usesGroupingSeparator = true
    f.locale = locale
    return f
  }()
  static func numero(_ n: Int) -> String {
    formateadorNumero.string(from: NSNumber(value: n)) ?? String(n)
  }
  static func recuento(_ total: Int, seleccion: Int, bytesSeleccion: Int64 = 0) -> String {
    let cantidad = tr(total == 1 ? "%@ elemento" : "%@ elementos", numero(total))
    guard seleccion > 0 else { return cantidad }
    var sel = tr(seleccion == 1 ? "%@ seleccionado" : "%@ seleccionados", numero(seleccion))
    if bytesSeleccion > 0 {
      sel += " (\(legible(bytesSeleccion)))"
    }
    return cantidad + " · " + sel
  }
}

// Las claves están en español. Nunca se traducen los nombres del usuario ni las claves de preferencias.
func tr(_ clave: String, _ argumentos: String...) -> String {
  let texto = Bundle.main.localizedString(forKey: clave, value: clave, table: nil)
  return argumentos.isEmpty ? texto : String(format: texto, locale: Idioma.locale, arguments: argumentos)
}
