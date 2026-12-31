// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

enum ModoRenombre: String, CaseIterable {
  case reemplazar, anadir, formato, capitalizacion
  var titulo: String {
    switch self {
    case .reemplazar: return tr("Reemplazar texto")
    case .anadir: return tr("Añadir texto")
    case .formato: return tr("Formato")
    case .capitalizacion: return tr("Mayúsculas y minúsculas")
    }
  }
}

enum EstiloCapitalizacion: String, CaseIterable {
  case minusculas, mayusculas, titulo, oracion
  var titulo: String {
    switch self {
    case .minusculas: return tr("minúsculas")
    case .mayusculas: return tr("MAYÚSCULAS")
    case .titulo: return tr("Tipo Título")
    case .oracion: return tr("Tipo oración")
    }
  }
  func aplicar(_ texto: String) -> String {
    switch self {
    case .minusculas: return texto.localizedLowercase
    case .mayusculas: return texto.localizedUppercase
    case .titulo: return texto.localizedCapitalized
    case .oracion:
      let bajo = texto.localizedLowercase
      guard let primera = bajo.first else { return bajo }
      return String(primera).localizedUppercase + bajo.dropFirst()
    }
  }
}

enum EstiloFormatoRenombre: String, CaseIterable {
  case indice, contador, fecha
  var titulo: String {
    switch self {
    case .indice: return tr("Nombre e índice")
    case .contador: return tr("Nombre y contador")
    case .fecha: return tr("Nombre y fecha")
    }
  }
}

struct PlanRenombreMasivo: Equatable {
  var modo: ModoRenombre = .reemplazar
  var buscar = ""
  var reemplazo = ""
  var usarRegex = false
  var distinguirMayusculas = true
  var textoAnadir = ""
  var antesDelNombre = false
  var estiloFormato: EstiloFormatoRenombre = .indice
  var nombrePersonalizado = ""
  // Con 18 cifras caben una fecha y hora, y sumar el lote no desborda el entero.
  var numeroInicial = 1 {
    didSet { numeroInicial = min(numeroInicial, 999_999_999_999_999_999) }
  }
  var formatoAntes = false
  var estiloCapitalizacion: EstiloCapitalizacion = .minusculas

  var conRegex: Bool { modo == .reemplazar && usarRegex && !buscar.isEmpty }

  var errorRegex: String? {
    guard conRegex else { return nil }
    let opciones: NSRegularExpression.Options = distinguirMayusculas ? [] : [.caseInsensitive]
    do {
      _ = try NSRegularExpression(pattern: buscar, options: opciones)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func calcular(para urls: [URL], ahora: Date = Date()) -> [(URL, String)] {
    let items: [(url: URL, esDir: Bool)] = urls.map { u in
      let esDir =
        (try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]))
        .map { $0.isDirectory == true && $0.isPackage != true } ?? u.hasDirectoryPath
      return (u, esDir)
    }
    return calcular(para: items, ahora: ahora)
  }

  /// Vacío si «seguir» lo detuvo: una expresión con repeticiones anidadas puede no terminar nunca.
  func calcular(
    para items: [(url: URL, esDir: Bool)], ahora: Date = Date(), seguir: () -> Bool = { true }
  ) -> [(URL, String)] {
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let fechaStr = df.string(from: ahora)

    var preliminares = [(url: URL, base: String, sufijoExt: String)]()
    preliminares.reserveCapacity(items.count)

    let regex =
      conRegex
      ? try? NSRegularExpression(
        pattern: buscar, options: distinguirMayusculas ? [] : [.caseInsensitive]) : nil

    for (idx, item) in items.enumerated() {
      let u = item.url
      let ext = item.esDir ? "" : u.pathExtension
      let base = ext.isEmpty ? u.lastPathComponent : u.deletingPathExtension().lastPathComponent
      let sufijoExt = ext.isEmpty ? "" : "." + ext

      let nuevaBase: String
      switch modo {
      case .reemplazar:
        guard !buscar.isEmpty else {
          preliminares.append((u, base, sufijoExt))
          continue
        }
        if usarRegex {
          if let regex {
            guard let nueva = Self.reemplazar(regex, en: base, por: reemplazo, seguir: seguir) else {
              return []
            }
            nuevaBase = nueva
          } else {
            nuevaBase = base
          }
        } else {
          let opciones: String.CompareOptions = distinguirMayusculas ? [] : [.caseInsensitive]
          nuevaBase = base.replacingOccurrences(of: buscar, with: reemplazo, options: opciones)
        }
      case .anadir:
        nuevaBase = antesDelNombre ? (textoAnadir + base) : (base + textoAnadir)
      case .formato:
        let pref = nombrePersonalizado
        let num = numeroInicial + idx
        let marca: String
        switch estiloFormato {
        case .indice: marca = String(num)
        case .contador: marca = String(format: "%05ld", num)
        case .fecha: marca = fechaStr
        }
        nuevaBase = formatoAntes ? "\(marca)\(pref)" : "\(pref)\(marca)"
      case .capitalizacion:
        nuevaBase = estiloCapitalizacion.aplicar(base)
      }
      preliminares.append((u, nuevaBase, sufijoExt))
    }

    if modo == .formato && estiloFormato == .fecha {
      var conteo = [String: Int]()
      for p in preliminares {
        let clave =
          p.url.deletingLastPathComponent().clave + "/"
          + (p.base + p.sufijoExt).precomposedStringWithCanonicalMapping.lowercased()
        conteo[clave, default: 0] += 1
      }
      var siguiente = [String: Int]()
      return preliminares.map { p in
        let clave =
          p.url.deletingLastPathComponent().clave + "/"
          + (p.base + p.sufijoExt).precomposedStringWithCanonicalMapping.lowercased()
        if (conteo[clave] ?? 0) > 1 {
          let n = siguiente[clave] ?? numeroInicial
          siguiente[clave] = n + 1
          return (p.url, "\(p.base) \(n)\(p.sufijoExt)")
        }
        return (p.url, p.base + p.sufijoExt)
      }
    }

    return preliminares.map { ($0.url, $0.base + $0.sufijoExt) }
  }

  private static func reemplazar(
    _ regex: NSRegularExpression, en base: String, por plantilla: String, seguir: () -> Bool
  ) -> String? {
    guard seguir() else { return nil }
    let texto = NSMutableString(string: base)
    var corrido = 0
    var detenido = false
    regex.enumerateMatches(
      in: base, options: .reportProgress, range: NSRange(base.startIndex..., in: base)
    ) { hallazgo, _, parar in
      guard seguir() else {
        detenido = true
        parar.pointee = true
        return
      }
      guard let hallazgo else { return }
      let nuevo = regex.replacementString(for: hallazgo, in: base, offset: 0, template: plantilla)
      texto.replaceCharacters(
        in: NSRange(location: hallazgo.range.location + corrido, length: hallazgo.range.length),
        with: nuevo)
      corrido += (nuevo as NSString).length - hallazgo.range.length
    }
    return detenido ? nil : texto as String
  }

  /// Fuera del hilo principal y con un límite de tiempo: cerca de un segundo, y algo más si son miles.
  static func calcularConLimite(
    _ plan: PlanRenombreMasivo, para items: [(url: URL, esDir: Bool)], ahora: Date
  ) async -> [(URL, String)] {
    let limite = Date().addingTimeInterval(1 + Double(items.count) / 1000)
    return plan.calcular(para: items, ahora: ahora) { !Task.isCancelled && Date() < limite }
  }
}

final class VentanaRenombreMasivo: NSPanel {
  override func cancelOperation(_ sender: Any?) { close() }
}

final class GestorRenombreMasivo: NSObject, NSWindowDelegate {
  static let compartido = GestorRenombreMasivo()
  private var ventana: NSWindow?

  func abrir(_ urls: [URL], navegador: Navegador) {
    guard urls.count > 1 else { return }
    ventana?.close()
    let w = VentanaRenombreMasivo(
      contentRect: NSRect(x: 0, y: 0, width: 470, height: 280),
      styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.titlebarAppearsTransparent = true
    w.backgroundColor = Colores(grafito: navegador.grafito).fondo
    w.title = tr("Renombrar %@ elementos", Idioma.numero(urls.count))
    let hosting = NSHostingView(
      rootView: VistaRenombreMasivo(
        urls: urls, grafito: navegador.grafito, ajustes: navegador.ajustes,
        cerrar: { [weak w] in w?.close() },
        aplicar: { [weak navegador] pares in navegador?.ejecutar(.renombrarLote(pares), []) }
      ))
    hosting.sizingOptions = [.intrinsicContentSize]
    w.contentView = hosting
    let tam = hosting.fittingSize
    w.setContentSize(NSSize(width: 470, height: max(220, tam.height)))
    w.delegate = self
    let origen = navegador.ventana ?? NSApp.keyWindow
    let pantalla = origen?.screen ?? NSScreen.main ?? NSScreen.screens.first
    if let origen {
      var x = origen.frame.midX - w.frame.width / 2
      var y = origen.frame.midY - w.frame.height / 2
      if let vis = pantalla?.visibleFrame {
        let maxX = max(vis.minX + 8, vis.maxX - w.frame.width - 8)
        let maxY = max(vis.minY + 8, vis.maxY - w.frame.height - 8)
        x = min(max(x, vis.minX + 8), maxX)
        y = min(max(y, vis.minY + 8), maxY)
      }
      w.setFrameOrigin(NSPoint(x: x, y: y))
    } else {
      w.center()
    }
    ventana = w
    w.makeKeyAndOrderFront(nil)
  }

  func cerrar() {
    ventana?.close()
    ventana = nil
  }

  func windowWillClose(_ notification: Notification) { ventana = nil }
}

struct VistaRenombreMasivo: View {
  private enum CampoFoco: Hashable {
    case buscar, anadir, formato
  }

  let items: [(url: URL, esDir: Bool)]
  let grafito: Bool
  let ajustes: AjustesApp
  let cerrar: () -> Void
  let aplicar: ([(URL, String)]) -> Void
  @State private var plan: PlanRenombreMasivo
  @State private var fechaApertura = Date()
  // La vista previa con expresión regular se calcula aparte: en «body» detendría toda la app.
  @State private var conRegex: (plan: PlanRenombreMasivo, pares: [(URL, String)])?
  @FocusState private var foco: CampoFoco?

  init(
    urls: [URL], grafito: Bool, ajustes: AjustesApp = AjustesApp(),
    plan: PlanRenombreMasivo = PlanRenombreMasivo(),
    cerrar: @escaping () -> Void,
    aplicar: @escaping ([(URL, String)]) -> Void
  ) {
    self.items = urls.map { u in
      let esDir =
        (try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]))
        .map { $0.isDirectory == true && $0.isPackage != true } ?? u.hasDirectoryPath
      return (u, esDir)
    }
    _plan = State(initialValue: plan)
    self.grafito = grafito
    self.ajustes = ajustes
    self.cerrar = cerrar
    self.aplicar = aplicar
  }

  var colores: Colores { Colores(grafito: grafito, acentoPersonalizado: ajustes.colorAcento) }
  var segundo: Color { Color(nsColor: colores.secundario) }

  private func validar(_ pares: [(URL, String)]) -> (valido: Bool, motivo: String?, esError: Bool) {
    if plan.errorRegex != nil {
      return (false, tr("La expresión regular no es válida."), true)
    }
    if plan.conRegex {
      if conRegex?.plan != plan { return (false, tr("Calculando…"), false) }
      if pares.isEmpty {
        return (
          false, tr("La expresión es demasiado costosa para estos nombres. Prueba con una más simple."),
          true
        )
      }
    }
    guard !pares.isEmpty else { return (false, nil, false) }
    for (_, nombre) in pares {
      if nombre.isEmpty || [".", ".."].contains(nombre) || nombre.contains("/")
        || nombre.contains("\0")
      {
        return (false, tr("Algún nombre resultante no es válido."), true)
      }
    }
    if pares.contains(where: { Operaciones.quedaVacioAntesDeExtension($0.0, $0.1) }) {
      return (false, tr("Algún nombre quedaría vacío antes de la extensión."), true)
    }
    let hayCambio = pares.contains { $0.0.lastPathComponent != $0.1 }
    guard hayCambio else {
      return (false, tr("Escribe un cambio para renombrar los elementos."), false)
    }
    var vistosPorCarpeta = [String: Set<String>]()
    for (u, nombre) in pares {
      let carpeta = u.deletingLastPathComponent().clave
      let claveNombre = nombre.precomposedStringWithCanonicalMapping.lowercased()
      var vistos = vistosPorCarpeta[carpeta, default: []]
      if !vistos.insert(claveNombre).inserted {
        return (
          false,
          tr("Dos o más elementos quedarían con el mismo nombre («%@»).", nombre),
          true
        )
      }
      vistosPorCarpeta[carpeta] = vistos
    }
    return (true, nil, false)
  }

  private func enfocarCampoActual() {
    switch plan.modo {
    case .reemplazar: foco = .buscar
    case .anadir: foco = .anadir
    case .formato: foco = .formato
    case .capitalizacion: foco = nil
    }
  }

  var body: some View {
    let pares =
      plan.conRegex ? conRegex?.pares ?? [] : plan.calcular(para: items, ahora: fechaApertura)
    let estado = validar(pares)
    let cambiados = pares.filter { $0.0.lastPathComponent != $0.1 }
    let visibles = cambiados.isEmpty ? pares : cambiados
    let muestra = Array(visibles.prefix(40))

    VStack(alignment: .leading, spacing: 13) {
      SelectorDIN(
        opciones: ModoRenombre.allCases.map { ($0, $0.titulo) },
        seleccion: $plan.modo,
        ajustes: ajustes)

      switch plan.modo {
      case .reemplazar:
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
              Text(tr("Buscar:")).font(.interfaz(11.5, ajustes)).foregroundStyle(segundo)
              TextField("", text: $plan.buscar)
                .textFieldStyle(.roundedBorder)
                .focused($foco, equals: .buscar)
            }
            VStack(alignment: .leading, spacing: 4) {
              Text(tr("Reemplazar por:")).font(.interfaz(11.5, ajustes)).foregroundStyle(segundo)
              TextField("", text: $plan.reemplazo).textFieldStyle(.roundedBorder)
            }
          }
          HStack(spacing: 14) {
            Toggle(tr("Usar expresión regular"), isOn: $plan.usarRegex)
              .toggleStyle(.checkbox).font(.interfaz(12, ajustes))
            Toggle(tr("Distinguir mayúsculas"), isOn: $plan.distinguirMayusculas)
              .toggleStyle(.checkbox).font(.interfaz(12, ajustes))
          }
        }
      case .anadir:
        HStack(spacing: 10) {
          TextField(tr("Texto a añadir"), text: $plan.textoAnadir)
            .textFieldStyle(.roundedBorder)
            .focused($foco, equals: .anadir)
          SelectorDIN(
            opciones: [(false, tr("Después del nombre")), (true, tr("Antes del nombre"))],
            seleccion: $plan.antesDelNombre,
            ajustes: ajustes)
        }
      case .formato:
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 10) {
            SelectorDIN(
              opciones: EstiloFormatoRenombre.allCases.map { ($0, $0.titulo) },
              seleccion: $plan.estiloFormato,
              ajustes: ajustes)
            SelectorDIN(
              opciones: [(false, tr("Después del nombre")), (true, tr("Antes del nombre"))],
              seleccion: $plan.formatoAntes,
              ajustes: ajustes)
          }
          HStack(spacing: 10) {
            TextField(tr("Formato personalizado"), text: $plan.nombrePersonalizado)
              .textFieldStyle(.roundedBorder)
              .focused($foco, equals: .formato)
            HStack(spacing: 4) {
              Text(tr("Empezar en:")).font(.interfaz(11.5, ajustes)).foregroundStyle(segundo)
              // Se aplica con cada tecla, no solo al salir del campo.
              TextField(
                "",
                text: Binding(
                  get: { String(plan.numeroInicial) },
                  set: { if let v = Int($0.filter(\.isNumber)) { plan.numeroInicial = v } }))
                .textFieldStyle(.roundedBorder).frame(width: 60)
            }
          }
        }
      case .capitalizacion:
        SelectorDIN(
          opciones: EstiloCapitalizacion.allCases.map { ($0, $0.titulo) },
          seleccion: $plan.estiloCapitalizacion,
          ajustes: ajustes)
      }

      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(muestra.enumerated()), id: \.offset) { _, par in
            let cambio = par.0.lastPathComponent != par.1
            HStack(spacing: 6) {
              Text(par.0.lastPathComponent)
                .foregroundStyle(segundo)
                .lineLimit(1).truncationMode(.middle)
              Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(segundo.opacity(0.75))
              Text(par.1)
                .foregroundStyle(cambio ? Color(0xf1f2f6) : segundo)
                .lineLimit(1).truncationMode(.middle)
            }
            .font(.interfaz(11.5, ajustes))
          }
          if visibles.count > muestra.count {
            Text(tr("y %@ más…", Idioma.numero(visibles.count - muestra.count)))
              .font(.interfaz(11, ajustes))
              .foregroundStyle(segundo.opacity(0.8))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(maxHeight: 140)
      .fixedSize(horizontal: false, vertical: visibles.count <= 6)
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))

      if let motivo = estado.motivo {
        Text(motivo)
          .font(.archivo(11.5, ajustes))
          .foregroundStyle(estado.esError ? Color(0xff7b72) : segundo)
          .fixedSize(horizontal: false, vertical: true)
      }

      Divider()
      HStack {
        Spacer()
        BotonDIN(tr("Cancelar"), ajustes, tam: 13) { cerrar() }.controlSize(.regular)
          .keyboardShortcut(.cancelAction)
        Button {
          // Lo que se ve es lo que se aplica.
          aplicar(pares)
          cerrar()
        } label: {
          Text(tr("Renombrar")).font(.interfaz(13, ajustes))
        }
        .buttonStyle(.borderedProminent).controlSize(.regular)
        .keyboardShortcut(.defaultAction)
        .disabled(!estado.valido)
      }
    }
    .padding(18)
    .frame(width: 470)
    .fixedSize(horizontal: false, vertical: true)
    .background(Color(nsColor: colores.fondo))
    .foregroundStyle(Color(0xf1f2f6))
    .font(.archivo(13, ajustes))
    .tint(Color(nsColor: colores.acento))
    .environment(\.colorScheme, .dark)
    .onAppear {
      DispatchQueue.main.async { enfocarCampoActual() }
    }
    .task(id: plan) {
      let pedido = plan
      guard pedido.conRegex else { return }
      try? await Task.sleep(for: .milliseconds(150))
      if Task.isCancelled { return }
      let pares = await PlanRenombreMasivo.calcularConLimite(pedido, para: items, ahora: fechaApertura)
      if !Task.isCancelled { conRegex = (pedido, pares) }
    }
    .onChange(of: plan.modo) { _, _ in
      DispatchQueue.main.async { enfocarCampoActual() }
    }
  }
}
