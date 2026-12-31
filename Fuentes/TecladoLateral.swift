// SPDX-License-Identifier: MIT
import SwiftUI

extension Navegador {
  var destinosLaterales: [(clave: String, destino: Ubicacion?)] {
    gruposVisibles.flatMap { seccion -> [(String, Ubicacion?)] in
      let ubicaciones = filas(seccion)
      if seccion == .red && ubicaciones.isEmpty { return [("conectar", nil)] }
      return ubicaciones.map { (FilaLateral(seccion, $0).clave, $0) }
    }
  }

  var ubicacionEnFocoLateral: Ubicacion? {
    guard let clave = focoLateral else { return nil }
    return destinosLaterales.first { $0.clave == clave }?.destino
  }

  func activarLateral(_ u: Ubicacion, otraPestana: Bool) {
    if u.esArchivo {
      if otraPestana {
        abrirPestana(u.url.deletingLastPathComponent(), enfocar: u.url)
      } else {
        NSWorkspace.shared.open(u.url)
      }
    } else if u.desconectado, let recurso = u.recursoRemoto {
      montar(recurso)
    } else if otraPestana {
      abrirPestana(u.url, reutilizar: false)
    } else {
      ir(u.url)
    }
  }
}

/// Recibe el foco únicamente al pulsar Tab desde los archivos. No participa en los clics,
/// el reordenamiento ni los destinos de arrastre de SwiftUI.
struct TecladoLateral: NSViewRepresentable {
  let n: Navegador
  func makeNSView(context: Context) -> ReceptorLateral {
    let receptor = ReceptorLateral()
    receptor.n = n
    n.receptorLateral = receptor
    return receptor
  }
  func updateNSView(_ nsView: ReceptorLateral, context: Context) {}
}

final class ReceptorLateral: NSView {
  weak var n: Navegador?
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool {
    guard let n, n.mostrarLateral else { return false }
    let destinos = n.destinosLaterales
    guard let primero = destinos.first else { return false }
    let activa = n.ubicacionActiva
    n.focoLateral = destinos.first { activa != nil && $0.destino?.url.clave == activa }?.clave ?? primero.clave
    return true
  }
  override func resignFirstResponder() -> Bool {
    n?.focoLateral = nil
    return true
  }
  override func keyDown(with event: NSEvent) {
    guard let n else { return }
    let lista = n.destinosLaterales
    guard let i = lista.firstIndex(where: { $0.clave == n.focoLateral }) else {
      n.enfocarPanel()
      return
    }
    switch event.keyCode {
    case 125, 126:
      let nuevo = i + (event.keyCode == 125 ? 1 : -1)
      if lista.indices.contains(nuevo) { n.focoLateral = lista[nuevo].clave }
    case 36, 76, 49:
      n.enfocarPanel()
      if let destino = lista[i].destino {
        n.activarLateral(destino, otraPestana: event.modifierFlags.contains(.command))
      } else {
        n.conectar()
      }
    case 48, 53, 124: n.enfocarPanel()
    default: super.keyDown(with: event)
    }
  }
}
