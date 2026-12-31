// SPDX-License-Identifier: MIT
import AppKit
import ApplicationServices
import SwiftUI

enum InicioVentana: String, CaseIterable, Codable {
  case discoInterno, casa, escritorio, descargas, documentos, ultima
  static var nombreDiscoInterno: String {
    let raiz = URL(fileURLWithPath: "/", isDirectory: true)
    if let nombre = try? raiz.resourceValues(forKeys: [.volumeNameKey]).volumeName, !nombre.isEmpty {
      return "\(nombre) (/)"
    }
    return tr("Disco interno (/)")
  }
  var titulo: String {
    switch self {
    case .discoInterno: return Self.nombreDiscoInterno
    case .casa: return tr("Carpeta personal")
    case .escritorio: return tr("Escritorio")
    case .descargas: return tr("Descargas")
    case .documentos: return tr("Documentos")
    case .ultima: return tr("Última carpeta abierta")
    }
  }
  func resolver(ultimaRuta: String?) -> URL {
    let home = FileManager.default.homeDirectoryForCurrentUser
    switch self {
    case .discoInterno: return URL(fileURLWithPath: "/", isDirectory: true)
    case .casa: return home
    case .escritorio: return home.appendingPathComponent("Desktop", isDirectory: true)
    case .descargas: return home.appendingPathComponent("Downloads", isDirectory: true)
    case .documentos: return home.appendingPathComponent("Documents", isDirectory: true)
    case .ultima:
      if let ultimaRuta, FileManager.default.fileExists(atPath: ultimaRuta) {
        return URL(fileURLWithPath: ultimaRuta, isDirectory: true)
      }
      return home
    }
  }
}

enum IconoCarpeta: String, CaseIterable, Codable {
  case pestana, canto
  var titulo: String { self == .pestana ? tr("Pestaña") : tr("Canto") }
}
enum TipografiaApp: String, CaseIterable, Codable {
  case dinish, sistema, mono, helvetica
  var titulo: String {
    switch self {
    case .dinish: return "DINish"
    case .sistema: return tr("Sistema (SF Pro)")
    case .mono: return tr("Monoespaciada")
    case .helvetica: return "Helvetica Neue"
    }
  }
  func nsFont(_ size: CGFloat) -> NSFont {
    switch self {
    case .dinish: return NSFont(name: "DINish", size: size) ?? .systemFont(ofSize: size)
    case .sistema: return .systemFont(ofSize: size)
    case .mono: return .monospacedSystemFont(ofSize: size - 0.5, weight: .regular)
    case .helvetica: return NSFont(name: "Helvetica Neue", size: size) ?? .systemFont(ofSize: size)
    }
  }
  func swiftFont(_ size: CGFloat, peso: Font.Weight = .regular) -> Font {
    switch self {
    case .dinish:
      let nombre: String
      switch peso {
      case .medium: nombre = "DINish-Medium"
      case .semibold: nombre = "DINish-SemiBold"
      case .bold, .heavy, .black: nombre = "DINish-Bold"
      default: nombre = "DINish-Regular"
      }
      if NSFont(name: nombre, size: size) != nil {
        return .custom(nombre, fixedSize: size)
      }
      if NSFont(name: "DINish", size: size) != nil {
        return .custom("DINish", fixedSize: size)
      }
      return .system(size: size, weight: peso)
    case .sistema:
      return .system(size: size, weight: peso)
    case .mono:
      return .system(size: size - 0.5, weight: peso, design: .monospaced)
    case .helvetica:
      let nombre: String
      switch peso {
      case .medium, .semibold: nombre = "HelveticaNeue-Medium"
      case .bold, .heavy, .black: nombre = "HelveticaNeue-Bold"
      default: nombre = "Helvetica Neue"
      }
      if NSFont(name: nombre, size: size) != nil {
        return .custom(nombre, fixedSize: size)
      }
      return .custom("Helvetica Neue", fixedSize: size)
    }
  }
}

struct AjustesApp: Codable, Equatable {
  var inicioVentana: InicioVentana = .casa
  var restaurarSesion = false
  var barraPestanasSiempre = false
  var seccionesCompactas = false
  var terminalPreferida = ""
  var mostrarOcultosPorDefecto = false
  var confirmarPapelera = true
  var enterRenombra = false
  var mostrarMiniaturas = true
  var tipografia: TipografiaApp = .dinish
  var tamanoLetra: Double = 14
  var filasAlternas = true
  var fundirCarpetas = true
  /// Transparencia de la ventana (0 = opaca, 0.60 = cristal translúcido).
  var transparencia: Double = 0.45
  /// Color de resaltado personalizado (RGB); nil usa el acento propio de la paleta.
  var colorAcento: Int? = nil
  var iconoCarpeta: IconoCarpeta = .pestana
  var seccionesOcultas: [Seccion] = []
  var preguntarAccesibilidad = true

  init() {}

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    inicioVentana = try c.decodeIfPresent(InicioVentana.self, forKey: .inicioVentana) ?? .casa
    seccionesCompactas = try c.decodeIfPresent(Bool.self, forKey: .seccionesCompactas) ?? false
    barraPestanasSiempre = try c.decodeIfPresent(Bool.self, forKey: .barraPestanasSiempre) ?? false
    restaurarSesion = try c.decodeIfPresent(Bool.self, forKey: .restaurarSesion) ?? false
    terminalPreferida = try c.decodeIfPresent(String.self, forKey: .terminalPreferida) ?? ""
    mostrarOcultosPorDefecto =
      try c.decodeIfPresent(Bool.self, forKey: .mostrarOcultosPorDefecto) ?? false
    confirmarPapelera = try c.decodeIfPresent(Bool.self, forKey: .confirmarPapelera) ?? true
    enterRenombra = try c.decodeIfPresent(Bool.self, forKey: .enterRenombra) ?? false
    mostrarMiniaturas = try c.decodeIfPresent(Bool.self, forKey: .mostrarMiniaturas) ?? true
    tipografia = try c.decodeIfPresent(TipografiaApp.self, forKey: .tipografia) ?? .dinish
    tamanoLetra = try c.decodeIfPresent(Double.self, forKey: .tamanoLetra) ?? 14
    fundirCarpetas = try c.decodeIfPresent(Bool.self, forKey: .fundirCarpetas) ?? true
    filasAlternas = try c.decodeIfPresent(Bool.self, forKey: .filasAlternas) ?? true
    transparencia = min(
      0.60, max(0, try c.decodeIfPresent(Double.self, forKey: .transparencia) ?? 0.45))
    colorAcento = try c.decodeIfPresent(Int.self, forKey: .colorAcento)
    iconoCarpeta = try c.decodeIfPresent(IconoCarpeta.self, forKey: .iconoCarpeta) ?? .pestana
    seccionesOcultas = try c.decodeIfPresent([Seccion].self, forKey: .seccionesOcultas) ?? []
    preguntarAccesibilidad =
      try c.decodeIfPresent(Bool.self, forKey: .preguntarAccesibilidad) ?? true
  }

  static let llave = "ajustes.app.v1"
  static func leer(_ valores: UserDefaults = .standard) -> Self {
    var a: Self
    if let data = valores.data(forKey: llave),
      let guardado = try? JSONDecoder().decode(Self.self, from: data)
    {
      a = guardado
    } else {
      a = Self()
    }
    if valores.bool(forKey: "accesibilidad.omitida") {
      a.preguntarAccesibilidad = false
    }
    return a
  }
  func guardar(_ valores: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) {
      valores.set(data, forKey: Self.llave)
    }
    valores.set(!preguntarAccesibilidad, forKey: "accesibilidad.omitida")
  }
}

enum PestanaAjustes: String, CaseIterable {
  case general, apariencia, vista, lateral, integracion
  var identificador: NSToolbarItem.Identifier { NSToolbarItem.Identifier("ajustes.\(rawValue)") }
  var titulo: String {
    switch self {
    case .general: return tr("General")
    case .apariencia: return tr("Apariencia")
    case .vista: return tr("Vista")
    case .lateral: return tr("Barra lateral")
    case .integracion: return tr("Integración")
    }
  }
  var simbolo: String {
    switch self {
    case .general: return "gearshape"
    case .apariencia: return "paintbrush"
    case .vista: return "list.bullet.rectangle"
    case .lateral: return "sidebar.left"
    case .integracion: return "gearshape.2"
    }
  }
  func alto(_ ajustes: AjustesApp) -> CGFloat {
    switch self {
    // En monoespaciada, varias frases ocupan dos líneas.
    case .general: return ajustes.tipografia == .mono ? 396 : 320
    case .apariencia: return ajustes.tipografia == .mono ? 410 : 368
    case .vista: return 560
    case .lateral: return 646
    case .integracion: return 460
    }
  }
}

final class ContenedorAjustes: ObservableObject {
  @Published var navegador: Navegador
  @Published var pestana: PestanaAjustes = .general
  init(_ navegador: Navegador) { self.navegador = navegador }
}

final class VentanaAjustes: NSWindow {
  override func cancelOperation(_ sender: Any?) { close() }
}

final class GestorAjustes: NSObject, NSWindowDelegate, NSToolbarDelegate {
  static let compartido = GestorAjustes()
  private var ventana: NSWindow?
  private var contenedor: ContenedorAjustes?
  private weak var toolbar: NSToolbar?

  func abrir(navegador: Navegador) {
    if let w = ventana, let c = contenedor {
      c.navegador = navegador
      w.makeKeyAndOrderFront(nil)
      return
    }
    let c = ContenedorAjustes(navegador)
    contenedor = c
    let w = VentanaAjustes(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: c.pestana.alto(navegador.ajustes)),
      styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.toolbarStyle = .preference
    w.title = c.pestana.titulo

    let tb = NSToolbar(identifier: "com.arithon.archivos.ajustes")
    tb.delegate = self
    tb.displayMode = .iconAndLabel
    tb.allowsUserCustomization = false
    tb.selectedItemIdentifier = c.pestana.identificador
    w.toolbar = tb
    toolbar = tb

    let host = NSHostingView(rootView: RaizAjustes(contenedor: c))
    host.frame = NSRect(x: 0, y: 0, width: 560, height: c.pestana.alto(navegador.ajustes))
    w.contentView = host
    w.delegate = self
    w.center()
    ventana = w
    w.makeKeyAndOrderFront(nil)
    Aplicacion.actual?.actualizarMenus()
  }

  func enfocar(_ navegador: Navegador) {
    guard let c = contenedor, c.navegador !== navegador else { return }
    c.navegador = navegador
  }

  func seleccionar(_ tab: PestanaAjustes, animado: Bool = true) {
    contenedor?.pestana = tab
    toolbar?.selectedItemIdentifier = tab.identificador
    guard let w = ventana, let ajustes = contenedor?.navegador.ajustes else { return }
    w.title = tab.titulo
    let rect = w.frameRect(
      forContentRect: NSRect(x: 0, y: 0, width: 560, height: tab.alto(ajustes)))
    var nuevo = w.frame
    let deltaH = rect.height - nuevo.height
    nuevo.origin.y -= deltaH
    nuevo.size.height = rect.height
    nuevo.size.width = rect.width
    w.setFrame(
      nuevo, display: true,
      animate: animado && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }

  @objc private func pulsarTab(_ sender: NSToolbarItem) {
    if let tab = PestanaAjustes.allCases.first(where: { $0.identificador == sender.itemIdentifier }) {
      seleccionar(tab)
    }
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    PestanaAjustes.allCases.map { $0.identificador }
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    PestanaAjustes.allCases.map { $0.identificador }
  }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    PestanaAjustes.allCases.map { $0.identificador }
  }
  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard let tab = PestanaAjustes.allCases.first(where: { $0.identificador == itemIdentifier })
    else { return nil }
    let item = NSToolbarItem(itemIdentifier: itemIdentifier)
    item.label = tab.titulo
    item.image = NSImage(systemSymbolName: tab.simbolo, accessibilityDescription: tab.titulo)
    item.target = self
    item.action = #selector(pulsarTab(_:))
    return item
  }

  var estaAbierta: Bool { ventana?.isVisible == true }
  var ventanaActual: NSWindow? { ventana }
  var pestanaActual: PestanaAjustes { contenedor?.pestana ?? .general }

  func cerrar() {
    ventana?.close()
    ventana = nil
    contenedor = nil
  }

  func windowWillClose(_ notification: Notification) {
    ventana = nil
    contenedor = nil
    Aplicacion.actual?.actualizarMenus()
  }
}

extension Navegador {
  /// Deja la barra lateral como al principio: favoritos, nombres, íconos, orden y secciones visibles.
  func restablecerLateral() {
    lateral = AjustesLateral()
    prefs.valores.removeObject(forKey: "favoritos")
    prefs.valores.removeObject(forKey: "favoritos.archivos")
    cargarFavoritos()
    actualizarAjustes {
      $0.seccionesOcultas = []
      $0.seccionesCompactas = false
    }
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
}

private struct RaizAjustes: View {
  @ObservedObject var contenedor: ContenedorAjustes
  var body: some View {
    VistaAjustes(n: contenedor.navegador, contenedor: contenedor)
  }
}

private struct ElementoLateral: Identifiable {
  let seccion: Seccion
  let ubicacion: Ubicacion
  var fila: FilaLateral { FilaLateral(seccion, ubicacion) }
  var id: String { fila.clave }
}

struct VistaAjustes: View {
  @ObservedObject var n: Navegador
  @ObservedObject var contenedor: ContenedorAjustes
  @ObservedObject var integracion = Integracion.compartida
  @State private var axAutorizado = AXIsProcessTrusted()
  @State private var accesoTotal = Navegador.tieneAccesoTotal
  @State private var visorActual = ""
  @State private var abrirAlInicio = Integracion.abrirAlIniciarSesion
  @State private var itemElegido: String = ""

  var colores: Colores { Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento) }
  var segundo: Color { Color(nsColor: colores.secundario) }
  var acento: Color { Color(nsColor: colores.acento) }


  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch contenedor.pestana {
      case .general: tabGeneral
      case .apariencia: tabApariencia
      case .vista: tabVista
      case .lateral: tabLateral
      case .integracion: tabIntegracion
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 26)
    .padding(.vertical, 20)
    .frame(width: 560, height: contenedor.pestana.alto(n.ajustes), alignment: .topLeading)
    .font(.interfaz(13, n.ajustes))
    .tint(acento)
    .environment(\.colorScheme, .dark)
    .onAppear { refrescarPermisos() }
    .onChange(of: contenedor.pestana) { _, tab in
      if tab == .integracion { refrescarPermisos() }
    }
  }

  func filaForm<C: View>(
    _ etiqueta: String, alinearArriba: Bool = false, @ViewBuilder contenido: () -> C
  ) -> some View {
    HStack(alignment: alinearArriba ? .top : .center, spacing: 12) {
      Text(etiqueta.isEmpty ? "" : etiqueta + ":")
        .foregroundStyle(.primary.opacity(0.88))
        .multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 215, alignment: .trailing)
      contenido().fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
  }

  var divisorForm: some View {
    HStack(spacing: 12) {
      Spacer().frame(width: 215)
      Rectangle().fill(.white.opacity(opacidadBorde(0.12))).frame(height: 1)
    }.padding(.vertical, 5)
  }

  var tabGeneral: some View {
    VStack(alignment: .leading, spacing: 11) {
      filaForm(tr("Las ventanas nuevas se abren en")) {
        SelectorDIN(
          opciones: InicioVentana.allCases.map { ($0, $0.titulo) },
          seleccion: Binding(
            get: { n.ajustes.inicioVentana },
            set: { v in n.actualizarAjustes { $0.inicioVentana = v } }
          ), ajustes: n.ajustes)
      }
      filaForm(tr("Tecla Retorno")) {
        SelectorDIN(
          opciones: [
            (false, tr("Abre el elemento (Windows)")), (true, tr("Renombra el elemento (Finder)")),
          ],
          seleccion: Binding(
            get: { n.ajustes.enterRenombra },
            set: { v in n.actualizarAjustes { $0.enterRenombra = v } }
          ), ajustes: n.ajustes)
      }
      filaForm(tr("Terminal")) {
        SelectorDIN(
          opciones: [
            ("", tr("Automática")), ("net.kovidgoyal.kitty", "kitty"),
            ("com.mitchellh.ghostty", "Ghostty"), ("com.apple.Terminal", "Terminal"),
          ],
          seleccion: Binding(
            get: { n.ajustes.terminalPreferida },
            set: { v in n.actualizarAjustes { $0.terminalPreferida = v } }
          ), ajustes: n.ajustes)
      }
      divisorForm
      filaForm("") {
        Toggle(
          tr("Restaurar ventanas y pestañas al abrir"),
          isOn: Binding(
            get: { n.ajustes.restaurarSesion },
            set: { v in n.actualizarAjustes { $0.restaurarSesion = v } }
          )
        ).toggleStyle(.checkbox)
      }
      filaForm("") {
        Toggle(tr("Mostrar siempre la barra de pestañas"), isOn: Binding(
          get: { n.ajustes.barraPestanasSiempre },
          set: { v in n.actualizarAjustes { $0.barraPestanasSiempre = v } }
        )).toggleStyle(.checkbox)
      }
      filaForm("") {
        Toggle(
          tr("Mostrar archivos ocultos por defecto"),
          isOn: Binding(
            get: { n.ajustes.mostrarOcultosPorDefecto },
            set: { v in
              n.actualizarAjustes { $0.mostrarOcultosPorDefecto = v }
              if let app = Aplicacion.actual {
                for (nav, _) in app.ventanas where nav.ocultos != v {
                  nav.ocultos = v
                  nav.cargar()
                }
              } else if n.ocultos != v {
                n.ocultos = v
                n.cargar()
              }
            }
          )
        ).toggleStyle(.checkbox)
      }
      filaForm("") {
        Toggle(
          tr("Confirmar antes de mover a la Papelera"),
          isOn: Binding(
            get: { n.ajustes.confirmarPapelera },
            set: { v in n.actualizarAjustes { $0.confirmarPapelera = v } }
          )
        ).toggleStyle(.checkbox)
      }
      filaForm("") {
        Toggle(
          tr("Permitir miniaturas en todas las vistas"),
          isOn: Binding(
            get: { n.ajustes.mostrarMiniaturas },
            set: { v in n.actualizarAjustes { $0.mostrarMiniaturas = v } }
          )
        ).toggleStyle(.checkbox)
      }
    }
  }

  var tabApariencia: some View {
    VStack(alignment: .leading, spacing: 11) {
      filaForm(tr("Paleta")) {
        SegmentosDIN(
          opciones: [(false, tr("Tinta")), (true, tr("Grafito"))], seleccion: $n.grafito,
          ajustes: n.ajustes
        ).frame(width: 170, alignment: .leading)
      }
      filaForm(tr("Ícono de carpeta")) {
        SegmentosDIN(
          opciones: IconoCarpeta.allCases.map { ($0, $0.titulo) },
          seleccion: Binding(
            get: { n.ajustes.iconoCarpeta },
            set: { v in n.actualizarAjustes { $0.iconoCarpeta = v } }
          ), ajustes: n.ajustes
        ).frame(width: 170, alignment: .leading)
      }
      filaForm(tr("Tipografía")) {
        SelectorDIN(
          opciones: TipografiaApp.allCases.map { ($0, $0.titulo) },
          seleccion: Binding(
            get: { n.ajustes.tipografia },
            set: { v in n.actualizarAjustes { $0.tipografia = v } }
          ), ajustes: n.ajustes)
      }
      filaForm(tr("Tamaño de letra")) {
        HStack(spacing: 8) {
          HStack(spacing: 6) {
            Text("A").font(.system(size: 10)).foregroundStyle(.secondary)
            Slider(
              value: Binding(
                get: { n.ajustes.tamanoLetra },
                set: { v in n.actualizarAjustes { $0.tamanoLetra = v.rounded() } }
              ), in: 12...16, step: 1
            )
            Text("A").font(.system(size: 15)).foregroundStyle(.secondary)
          }.frame(width: 180)
          Text("\(Int(n.ajustes.tamanoLetra)) pt").font(.interfaz(11.5, n.ajustes).monospacedDigit())
            .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
      }
      filaForm(tr("Color de resaltado"), alinearArriba: true) {
        let opcionesAcento: [Int] = [
          0xffb65b, 0x50a7ff, 0x5cbaff, 0x43d9a5, 0x57c8bf, 0x769fff, 0xbb8aff, 0xf07cc0, 0xff7b72,
          0xe8d05a,
        ]
        let propio = n.grafito ? 0x50a7ff : 0xffb65b
        let actual = n.ajustes.colorAcento ?? propio
        VStack(alignment: .leading, spacing: 7) {
          HStack(spacing: 6.5) {
            ForEach(opcionesAcento, id: \.self) { rgb in
              MuestraColor(rgb: rgb, elegida: actual == rgb) {
                // El color propio sigue a la paleta cuando esta cambia.
                n.actualizarAjustes { $0.colorAcento = rgb == propio ? nil : rgb }
              }
            }
          }
          HStack(spacing: 10) {
            ColorPicker(
              selection: Binding(
                get: { Color(actual) },
                set: { nuevo in
                  if let rgb = EstiloLateral.rgb(nuevo), rgb != actual {
                    n.actualizarAjustes { $0.colorAcento = rgb }
                  }
                }), supportsOpacity: false
            ) {
              HStack(spacing: 4) {
                Text(tr("Personalizado")).font(.interfaz(11.5, n.ajustes))
                if !opcionesAcento.contains(actual) {
                  Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                }
              }
            }.fixedSize()
            if n.ajustes.colorAcento != nil {
              BotonDIN(tr("Predeterminado"), n.ajustes, tam: 11) {
                n.actualizarAjustes { $0.colorAcento = nil }
              }.controlSize(.mini)
            }
          }
        }
      }
      filaForm(tr("Transparencia")) {
        HStack(spacing: 8) {
          Slider(
            value: Binding(
              get: { n.ajustes.transparencia },
              set: { v in
                let limpio = (v * 100).rounded() / 100
                guard abs(limpio - n.ajustes.transparencia) >= 0.005 else { return }
                n.actualizarAjustes { $0.transparencia = limpio }
              }
            ), in: 0...0.60
          ).frame(width: 180)
          Text("\(Int((n.ajustes.transparencia * 100).rounded())) %")
            .font(.interfaz(11.5, n.ajustes).monospacedDigit())
            .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
      }
      divisorForm
      filaForm("") {
        Toggle(tr("Fundido al cambiar de carpeta"), isOn: Binding(
          get: { n.ajustes.fundirCarpetas },
          set: { v in n.actualizarAjustes { $0.fundirCarpetas = v } }
        )).toggleStyle(.checkbox)
      }
      filaForm("") {
        Toggle(
          tr("Filas alternas"),
          isOn: Binding(
            get: { n.ajustes.filasAlternas },
            set: { v in n.actualizarAjustes { $0.filasAlternas = v } }
          )
        ).toggleStyle(.checkbox)
      }
    }
  }

  private func defecto<T>(_ campo: WritableKeyPath<Presentacion, T>) -> Binding<T> {
    Binding(get: { n.prefs.predeterminada[keyPath: campo] }, set: { valor in
      var nueva = n.prefs.predeterminada
      nueva[keyPath: campo] = valor
      n.guardarPredeterminadaSinLimpiar(nueva)
    })
  }

  private func medida(_ campo: WritableKeyPath<Presentacion, Double>, _ rango: ClosedRange<Double>,
                      paso: Double) -> some View {
    HStack(spacing: 8) {
      Slider(value: Binding(
        get: { n.prefs.predeterminada[keyPath: campo] },
        set: { defecto(campo).wrappedValue = ($0 / paso).rounded() * paso }
      ), in: rango).frame(width: 180)
      Text("\(Int(n.prefs.predeterminada[keyPath: campo])) pt")
        .font(.interfaz(11.5, n.ajustes).monospacedDigit())
        .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
    }
  }

  var tabVista: some View {
    let vista = n.prefs.predeterminada
    return ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        Text(tr("Estos ajustes se aplican a las carpetas sin vista propia. Para cambiar solo la carpeta actual, usa ⌘J."))
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        divisorForm
        filaForm(tr("Vista predeterminada")) {
          SegmentosDIN(opciones: [(false, tr("Lista")), (true, tr("Íconos"))],
            seleccion: defecto(\.iconos), ajustes: n.ajustes, acento: acento).frame(width: 170)
        }
        filaForm(tr("Ordenar por")) {
          SelectorDIN(opciones: Columna.ordenables.map { ($0, $0.titulo) },
            seleccion: Binding(get: { vista.columna }, set: { columna in
              var nueva = n.prefs.predeterminada
              guard columna != nueva.columna else { return }
              nueva.ordenar(columna)
              n.guardarPredeterminadaSinLimpiar(nueva)
            }), ajustes: n.ajustes)
        }
        filaForm(tr("Orden")) {
          SelectorDIN(opciones: [
            (true, vista.columna.esFecha ? tr("Más antiguos primero") : tr("Ascendente")),
            (false, vista.columna.esFecha ? tr("Más recientes primero") : tr("Descendente"))],
            seleccion: defecto(\.ascendente), ajustes: n.ajustes)
        }
        filaForm("") { Toggle(tr("Mantener las carpetas arriba"), isOn: defecto(\.carpetasArriba)) }
        divisorForm
        filaForm(tr("Altura de fila")) { medida(\.alturaFila, 22...36, paso: 1) }
        filaForm(tr("Tamaño de íconos")) { medida(\.tamanoIcono, 44...96, paso: 2) }
        filaForm("") { Toggle(tr("Calcular todos los tamaños"), isOn: defecto(\.calcularTamanos)) }
        filaForm(tr("Miniaturas"), alinearArriba: true) {
          if n.ajustes.mostrarMiniaturas {
            VStack(alignment: .leading, spacing: 8) {
              Toggle(tr("Imágenes en la lista"), isOn: defecto(\.miniaturasLista))
              Toggle(tr("Fotos y videos en la cuadrícula"), isOn: defecto(\.miniaturas))
            }
          } else {
            Text(tr("Las miniaturas están desactivadas en Ajustes → General.")).foregroundStyle(.secondary)
          }
        }
        divisorForm
        filaForm(tr("Fechas"), alinearArriba: true) {
          VStack(alignment: .leading, spacing: 8) {
            Toggle(tr("Usar fechas relativas"), isOn: defecto(\.fechasRelativas))
            Toggle(tr("Mostrar fechas con números (1/12/2026)"), isOn: defecto(\.fechasCortas))
          }
        }
        filaForm(tr("Columnas visibles"), alinearArriba: true) {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Columna.opcionales, id: \.self) { col in
              Toggle(col.titulo, isOn: Binding(
                get: { vista.columnasVisibles.contains(col) },
                set: { visible in
                  var nueva = n.prefs.predeterminada
                  nueva.mostrarColumna(col, visible: visible)
                  n.guardarPredeterminadaSinLimpiar(nueva)
                }))
            }
          }
        }
      }.toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  var tabLateral: some View {
    VStack(alignment: .leading, spacing: 11) {
      filaForm(tr("Espacio entre secciones")) {
        SegmentosDIN(
          opciones: [(false, tr("Normal")), (true, tr("Reducido"))],
          seleccion: Binding(
            get: { n.ajustes.seccionesCompactas },
            set: { v in n.actualizarAjustes { $0.seccionesCompactas = v } }
          ), ajustes: n.ajustes
        ).frame(width: 180, alignment: .leading)
      }
      divisorForm
      filaForm(tr("Secciones visibles"), alinearArriba: true) {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Seccion.allCases, id: \.self) { s in
            Toggle(
              n.lateral.nombre(s),
              isOn: Binding(
                get: { !n.ajustes.seccionesOcultas.contains(s) },
                set: { visible in
                  n.actualizarAjustes { a in
                    if visible {
                      a.seccionesOcultas.removeAll { $0 == s }
                    } else if !a.seccionesOcultas.contains(s) {
                      a.seccionesOcultas.append(s)
                    }
                  }
                }
              )
            ).toggleStyle(.checkbox)
          }
        }
      }
      divisorForm
      let items: [ElementoLateral] =
        n.favoritos.map { ElementoLateral(seccion: .favoritos, ubicacion: $0) }
        + n.nube.map { ElementoLateral(seccion: .nube, ubicacion: $0) }
        + n.discos.map { ElementoLateral(seccion: .discos, ubicacion: $0) }
        + n.redCompleta().map { ElementoLateral(seccion: .red, ubicacion: $0) }
      if !items.isEmpty {
        let seleccion = items.first { $0.id == itemElegido } ?? items[0]
        let fila = seleccion.fila
        filaForm(tr("Ícono y color en la barra lateral")) {
          SelectorDIN(
            opciones: items.map {
              ($0.id, "\(n.lateral.nombre($0.seccion)) · \(n.lateral.nombre($0.seccion, $0.ubicacion))")
            },
            seleccion: Binding(get: { fila.clave }, set: { itemElegido = $0 }), ajustes: n.ajustes)
        }
        filaForm("", alinearArriba: true) {
          EditorEstiloLateral(
            n: n, seccion: seleccion.seccion, ubicacion: seleccion.ubicacion, ancho: 280)
        }
      }
      divisorForm
      filaForm("") {
        BotonDIN(tr("Restablecer barra lateral"), n.ajustes) {
          guard confirmar(
            tr("¿Restablecer la barra lateral a sus valores originales? Se perderán los favoritos, nombres e íconos personalizados."),
            boton: tr("Restablecer"), destructivo: true)
          else { return }
          n.restablecerLateral()
        }
      }
    }
  }

  var tabIntegracion: some View {
    VStack(alignment: .leading, spacing: 11) {
      filaForm(tr("Permiso de Accesibilidad"), alinearArriba: true) {
        VStack(alignment: .leading, spacing: 6) {
          Text(axAutorizado ? tr("Autorizado") : tr("Sin autorizar"))
            .foregroundStyle(axAutorizado ? Color(0x43d9a5) : Color(0xffb65b))
            .fontWeight(.medium)
          HStack(spacing: 8) {
            BotonDIN(tr("Abrir Accesibilidad…"), n.ajustes) {
              if let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
              {
                NSWorkspace.shared.open(url)
              }
            }
            BotonDIN(tr("Comprobar de nuevo"), n.ajustes) { refrescarPermisos() }
          }
        }
      }
      filaForm("") {
        Toggle(
          tr("Avisar al iniciar si falta el permiso de Accesibilidad"),
          isOn: Binding(
            get: { n.ajustes.preguntarAccesibilidad },
            set: { v in n.actualizarAjustes { $0.preguntarAccesibilidad = v } }
          )
        ).toggleStyle(.checkbox)
      }
      divisorForm
      filaForm(tr("Acceso total al disco"), alinearArriba: true) {
        VStack(alignment: .leading, spacing: 6) {
          Text(accesoTotal ? tr("Autorizado") : tr("Sin autorizar"))
            .foregroundStyle(accesoTotal ? Color(0x43d9a5) : Color(0xffb65b))
            .fontWeight(.medium)
          if !accesoTotal {
            Text(tr("Sin este permiso no se puede abrir la Papelera."))
              .font(.interfaz(11, n.ajustes)).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          BotonDIN(tr("Abrir Acceso total al disco…"), n.ajustes) {
            NSWorkspace.shared.open(Navegador.ajustesAccesoTotal)
          }
        }
      }
      divisorForm
      filaForm(tr("Visor predeterminado del sistema"), alinearArriba: true) {
        VStack(alignment: .leading, spacing: 7) {
          Text(visorActual.isEmpty ? integracion.nombreVisorActual : visorActual)
            .foregroundStyle(.secondary)
          if integracion.ofreceIntegracion {
            BotonDIN(
              integracion.modoPermanente
                ? tr("Restaurar visor anterior")
                : tr("Usar Bespoke Files como visor permanente…"),
              n.ajustes
            ) {
              integracion.alternarModoPermanente()
              refrescarPermisos()
            }.disabled(integracion.activa && !integracion.modoPermanente)
            BotonDIN(
              integracion.activa && !integracion.modoPermanente
                ? tr("Volver a ForkLift") : tr("Probar integración con Finder…"),
              n.ajustes
            ) {
              integracion.alternar()
              refrescarPermisos()
            }.disabled(integracion.modoPermanente)
          }
        }
      }
      filaForm("") {
        Toggle(
          tr("Abrir al iniciar sesión"),
          isOn: Binding(
            get: { abrirAlInicio },
            set: { v in
              Integracion.abrirAlIniciarSesion = v
              abrirAlInicio = Integracion.abrirAlIniciarSesion
            }
          )
        ).toggleStyle(.checkbox)
      }
      divisorForm
      filaForm(tr("Idioma activo"), alinearArriba: true) {
        VStack(alignment: .leading, spacing: 4) {
          Text(Idioma.codigo == "es" ? "Español" : "English (UK)")
          Text(
            tr("Puedes cambiar el idioma de Bespoke Files en Ajustes del Sistema → General → Idioma y región.")
          )
          .font(.interfaz(11, n.ajustes)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }.frame(width: 280, alignment: .leading)
      }
    }
  }

  private func refrescarPermisos() {
    axAutorizado = AXIsProcessTrusted()
    accesoTotal = Navegador.tieneAccesoTotal
    visorActual = integracion.nombreVisorActual
    abrirAlInicio = Integracion.abrirAlIniciarSesion
  }
}
