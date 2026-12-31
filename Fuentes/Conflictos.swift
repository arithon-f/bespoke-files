// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// Un nombre que ya existe en el destino, con lo que hace falta para decidir qué hacer.
struct Conflicto {
  let origen: URL
  let existente: URL
  let clases: (origen: PreguntaConflicto.Clase, existente: PreguntaConflicto.Clase)
  /// Tamaño y fecha de cada uno, con «(más reciente)» en el que corresponda.
  let resumenes: (origen: String, existente: String)
  /// 0 si el origen es más reciente, 1 si lo es el existente, nil si no se sabe o da lo mismo.
  let masReciente: Int?

  /// Un archivo y una carpeta con el mismo nombre nunca se reemplazan entre sí.
  var permiteReemplazar: Bool { clases.origen == clases.existente }
  var combinar: Bool { clases.origen == .carpeta && clases.existente == .carpeta }
  var opciones: [PoliticaConflicto] {
    permiteReemplazar ? [.conservar, .reemplazar, .omitir] : [.conservar, .omitir]
  }
  func titulo(_ p: PoliticaConflicto) -> String {
    switch p {
    case .conservar: return tr("Conservar ambos")
    case .reemplazar: return combinar ? tr("Combinar") : tr("Reemplazar")
    case .omitir: return tr("Omitir")
    }
  }

  /// Lee el disco (un paquete se recorre entero): se crea fuera del hilo principal.
  init(
    origen: URL, existente: URL,
    clases: (origen: PreguntaConflicto.Clase, existente: PreguntaConflicto.Clase),
    cancelado: () -> Bool = { false }
  ) {
    self.origen = origen
    self.existente = existente
    self.clases = clases
    var textos = [origen, existente].map { Navegador.resumenArchivo($0, cancelado: cancelado) }
    // La fecha de una carpeta no dice cuál tiene lo más nuevo adentro. FAT redondea a 2 segundos.
    let fechas = [origen, existente].map { u -> Date? in
      var limpia = u
      limpia.removeAllCachedResourceValues()
      return (try? limpia.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
    if clases.origen == .archivo, clases.existente == .archivo, let a = fechas[0], let b = fechas[1],
      abs(a.timeIntervalSince(b)) > 2
    {
      let nuevo = a > b ? 0 : 1
      textos[nuevo] = tr("%@ (más reciente)", textos[nuevo])
      masReciente = nuevo
    } else {
      masReciente = nil
    }
    resumenes = (textos[0], textos[1])
  }
}

final class ModeloConflictos: ObservableObject {
  let conflictos: [Conflicto]
  /// Parte por lo que nunca pierde nada.
  @Published var politicas: [PoliticaConflicto]
  let responder: ([PoliticaConflicto]?) -> Void

  init(_ conflictos: [Conflicto], responder: @escaping ([PoliticaConflicto]?) -> Void) {
    self.conflictos = conflictos
    self.responder = responder
    politicas = conflictos.map { _ in .conservar }
  }

  var hayArchivos: Bool { conflictos.contains { $0.permiteReemplazar && !$0.combinar } }
  var hayCarpetas: Bool { conflictos.contains(where: \.combinar) }
  var reemplaza: Bool { politicas.contains(.reemplazar) }
  /// Reemplazar cambia solo los archivos y Combinar solo las carpetas: ninguna decide por la otra.
  func aplicar(_ p: PoliticaConflicto, carpetas: Bool = false) {
    for (i, c) in conflictos.enumerated() {
      if p != .reemplazar || (c.permiteReemplazar && c.combinar == carpetas) { politicas[i] = p }
    }
  }
}

/// Todos los conflictos de una operación en una hoja, antes de empezarla.
struct VistaConflictos: View {
  @ObservedObject var modelo: ModeloConflictos
  let grafito: Bool
  let ajustes: AjustesApp

  private var colores: Colores { Colores(grafito: grafito, acentoPersonalizado: ajustes.colorAcento) }
  private var segundo: Color { Color(nsColor: colores.secundario) }

  var body: some View {
    let casos = modelo.conflictos
    VStack(alignment: .leading, spacing: 12) {
      Text(
        tr(
          "%@ elementos ya existen en «%@»", Idioma.numero(casos.count),
          casos[0].existente.deletingLastPathComponent().titulo)
      ).font(.interfaz(15, ajustes, peso: .semibold)).lineLimit(2)
      HStack(spacing: 6) {
        Text(tr("Para todos:")).foregroundStyle(segundo)
        BotonDIN(tr("Conservar ambos"), ajustes) { modelo.aplicar(.conservar) }
        if modelo.hayArchivos {
          BotonDIN(tr("Reemplazar archivos"), ajustes) { modelo.aplicar(.reemplazar) }
        }
        if modelo.hayCarpetas {
          BotonDIN(tr("Combinar carpetas"), ajustes) { modelo.aplicar(.reemplazar, carpetas: true) }
        }
        BotonDIN(tr("Omitir"), ajustes) { modelo.aplicar(.omitir) }
      }
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(casos.indices, id: \.self) { i in
            fila(i).padding(.horizontal, 12).padding(.vertical, 8)
              .background(.white.opacity(i % 2 == 1 ? 0.035 : 0))
          }
        }
      }
      .frame(height: min(364, CGFloat(casos.count) * 66))
      .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
      .clipShape(RoundedRectangle(cornerRadius: 7))
      Text(aviso).foregroundStyle(segundo).fixedSize(horizontal: false, vertical: true)
        .opacity(modelo.reemplaza ? 1 : 0)
      Divider()
      HStack {
        Spacer()
        BotonDIN(tr("Cancelar"), ajustes, tam: 13) { modelo.responder(nil) }.controlSize(.regular)
          .keyboardShortcut(.cancelAction)
        Button {
          modelo.responder(modelo.politicas)
        } label: {
          Text(tr("Continuar")).font(.interfaz(13, ajustes))
        }
        .buttonStyle(.borderedProminent).controlSize(.regular)
        // Return nunca reemplaza.
        .keyboardShortcut(modelo.reemplaza ? nil : .defaultAction)
      }
    }
    .font(.interfaz(12, ajustes))
    .padding(18)
    .frame(width: 620)
    .fixedSize(horizontal: false, vertical: true)
    .background(Color(nsColor: colores.fondo))
    .foregroundStyle(Color(0xf1f2f6))
    .tint(Color(nsColor: colores.acento))
    .environment(\.colorScheme, .dark)
  }

  private var aviso: String {
    modelo.conflictos.indices.contains { modelo.politicas[$0] == .reemplazar && modelo.conflictos[$0].combinar }
      ? tr("Al combinar, los archivos con el mismo nombre serán reemplazados. No se puede deshacer.")
      : tr("Reemplazar no se puede deshacer.")
  }

  private func fila(_ i: Int) -> some View {
    let c = modelo.conflictos[i]
    return HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(c.origen.lastPathComponent).font(.interfaz(13, ajustes, peso: .medium))
          .truncationMode(.middle)
        Text(tr("Origen: %@", c.resumenes.origen))
          .foregroundStyle(c.masReciente == 0 ? Color(0xf1f2f6) : segundo).help(c.origen.path)
        Text(tr("Existente: %@", c.resumenes.existente))
          .foregroundStyle(c.masReciente == 1 ? Color(0xf1f2f6) : segundo).help(c.existente.path)
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      SelectorDIN(
        opciones: c.opciones.map { ($0, c.titulo($0)) }, seleccion: $modelo.politicas[i], ajustes: ajustes
      )
      .accessibilityLabel(c.origen.lastPathComponent)
    }
    .frame(height: 50)
  }
}
