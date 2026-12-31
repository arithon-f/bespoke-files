// SPDX-License-Identifier: MIT
import AppKit

// Un archivo de la lista o la cuadrícula para VoiceOver. `Panel` los crea al pedirlos y los
// reutiliza entre recargas mientras el archivo siga en la carpeta.
final class ElementoArchivo: NSAccessibilityElement {
  private weak var panel: Panel?
  let clave: String
  var indice = 0
  init(panel: Panel, clave: String) {
    self.panel = panel
    self.clave = clave
    super.init()
  }
  private var i: Int? { panel?.indiceAccesible(self) }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityParent() -> Any? { panel }
  override func accessibilityRole() -> NSAccessibility.Role? {
    panel?.n.vista.iconos == true ? .cell : .row
  }
  override func accessibilityDisclosureLevel() -> Int {
    guard let panel, let i, panel.n.permiteDesplegar else { return 0 }
    return panel.n.despliegues.nivel(i)
  }
  override func isAccessibilityDisclosed() -> Bool {
    guard let panel, let i, panel.n.permiteDesplegar else { return false }
    return panel.n.despliegues.abierta(panel.n.visibles[i].url)
  }
  override func setAccessibilityDisclosed(_ nuevo: Bool) {
    guard let panel, let i, nuevo != isAccessibilityDisclosed() else { return }
    panel.n.despliegues.alternar(panel.n.visibles[i], en: panel.n)
  }
  override func accessibilityIndex() -> Int { indice }
  override func accessibilityLabel() -> String? {
    guard let panel, let i else { return nil }
    return panel.etiquetaAccesible(i)
  }
  override func accessibilityFrame() -> NSRect {
    guard let panel, let i else { return .zero }
    return panel.marcoAccesible(i)
  }
  override func isAccessibilitySelected() -> Bool {
    guard let panel, let i else { return false }
    return panel.n.seleccion.contains(panel.n.visibles[i].url)
  }
  override func setAccessibilitySelected(_ elegido: Bool) {
    guard let panel, let i else { return }
    if elegido { panel.elegirAccesible(i, conservar: false) } else { panel.quitarAccesible(i) }
  }
  override func isAccessibilityFocused() -> Bool {
    guard let panel else { return false }
    return panel.window?.firstResponder === panel && panel.elementoEnfocado() === self
  }
  override func setAccessibilityFocused(_ enfocado: Bool) {
    guard enfocado, let panel, let i else { return }
    panel.n.enfocarPanel()
    panel.elegirAccesible(i, conservar: true)
  }
  override func accessibilityPerformPress() -> Bool {
    guard let panel, let i else { return false }
    panel.abrirAccesible(i)
    return true
  }
  override func accessibilityPerformShowMenu() -> Bool {
    guard let panel, let i else { return false }
    panel.menuAccesible(i)
    return true
  }
}
