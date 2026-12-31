// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

final class VentanaOpcionesVista: NSPanel {
  override func cancelOperation(_ sender: Any?) { close() }
}

final class ModeloOpcionesVista: ObservableObject {
  @Published var navegador: Navegador
  init(_ navegador: Navegador) { self.navegador = navegador }
}

final class GestorVista: NSObject, NSWindowDelegate, ObservableObject {
  static let compartido = GestorVista()
  private var ventana: NSWindow?
  private var modelo: ModeloOpcionesVista?

  @Published private(set) var estaAbierta = false
  var tituloAccion: String {
    estaAbierta ? tr("Ocultar opciones de visualización") : tr("Mostrar opciones de visualización")
  }

  func alternar(navegador: Navegador) {
    if let w = ventana, w.isVisible {
      w.close()
      return
    }
    abrir(navegador: navegador)
  }

  static func alto(iconos: Bool) -> CGFloat { iconos ? 372 : 576 }

  func abrir(navegador: Navegador) {
    if let w = ventana, let m = modelo {
      m.navegador = navegador
      actualizarFondo(grafito: navegador.grafito)
      actualizarAltura(iconos: navegador.vista.iconos, animado: false)
      w.makeKeyAndOrderFront(nil)
      return
    }
    let m = ModeloOpcionesVista(navegador)
    let altoInicial = Self.alto(iconos: navegador.vista.iconos)
    let w = VentanaOpcionesVista(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: altoInicial),
      styleMask: [.titled, .closable, .utilityWindow],
      backing: .buffered, defer: false)
    w.isFloatingPanel = true
    // Los controles se usan sin quitarle el foco a la ventana de archivos (como el inspector de Finder).
    w.becomesKeyOnlyIfNeeded = true
    w.hidesOnDeactivate = true
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.titlebarAppearsTransparent = true
    w.backgroundColor = Colores(grafito: navegador.grafito).fondo
    w.title = tr("Opciones de visualización")
    w.contentView = NSHostingView(rootView: ContenedorOpcionesVista(modelo: m))
    w.delegate = self
    if let origen = navegador.ventana ?? NSApp.keyWindow {
      var p = NSPoint(x: origen.frame.maxX - w.frame.width - 20, y: origen.frame.maxY - w.frame.height - 54)
      if let vis = (origen.screen ?? NSScreen.main)?.visibleFrame {
        p.x = max(vis.minX + 12, min(p.x, vis.maxX - w.frame.width - 12))
        p.y = max(vis.minY + 12, min(p.y, vis.maxY - w.frame.height - 12))
      }
      w.setFrameOrigin(p)
    } else {
      w.center()
    }
    modelo = m
    ventana = w
    w.makeKeyAndOrderFront(nil)
    estaAbierta = true
    Aplicacion.actual?.actualizarMenus()
  }

  func enfocar(_ navegador: Navegador) {
    guard let m = modelo, m.navegador !== navegador else { return }
    m.navegador = navegador
    actualizarFondo(grafito: navegador.grafito)
    actualizarAltura(iconos: navegador.vista.iconos, animado: false)
  }

  func actualizarFondo(grafito: Bool) {
    ventana?.backgroundColor = Colores(grafito: grafito).fondo
  }

  func actualizarAltura(iconos: Bool, animado: Bool = true) {
    guard let w = ventana else { return }
    let altoContenido = Self.alto(iconos: iconos)
    let rect = w.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 320, height: altoContenido))
    guard abs(rect.height - w.frame.height) > 0.5 else { return }
    var nuevo = w.frame
    let deltaH = rect.height - nuevo.height
    nuevo.origin.y -= deltaH
    nuevo.size.height = rect.height
    nuevo.size.width = rect.width
    w.setFrame(nuevo, display: true, animate: animado && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }

  func cerrar() {
    ventana?.close()
    ventana = nil
    modelo = nil
  }

  func windowWillClose(_ notification: Notification) {
    estaAbierta = false
    ventana = nil
    modelo = nil
    Aplicacion.actual?.actualizarMenus()
  }
}

struct ContenedorOpcionesVista: View {
  @ObservedObject var modelo: ModeloOpcionesVista
  var body: some View { VistaOpciones(n: modelo.navegador) }
}

struct VistaOpciones: View {
  @ObservedObject var n: Navegador
  var colores: Colores { Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento) }
  var acento: Color { Color(nsColor: colores.acento) }
  var segundo: Color { Color(nsColor: colores.secundario) }

  var body: some View {
    let propia = n.prefs.tienePersonalizada(n.url)
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          Text(n.nombre(n.url)).font(.interfaz(13.5, n.ajustes, peso: .semibold)).lineLimit(1)
            .truncationMode(.middle)
          Text(propia ? tr("Vista propia de esta carpeta") : tr("Esta carpeta usa la vista predeterminada"))
            .font(.interfaz(11.5, n.ajustes)).foregroundStyle(segundo)
          SegmentosDIN(
            opciones: [(false, tr("Lista")), (true, tr("Íconos"))],
            seleccion: Binding(get: { n.vista.iconos }, set: { n.modo($0) }), ajustes: n.ajustes)

          Divider()
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Text(tr("Ordenar por")).foregroundStyle(segundo).frame(width: 90, alignment: .trailing)
              SelectorDIN(
                opciones: n.columnasOrdenables.map { ($0, $0.titulo) },
                seleccion: Binding(
                  get: { n.vista.columna },
                  set: { n.elegirOrden($0) }
                ), ajustes: n.ajustes)
            }
            HStack {
              Text(tr("Orden")).foregroundStyle(segundo).frame(width: 90, alignment: .trailing)
              SelectorDIN(
                opciones: [
                  (true, n.vista.columna.esFecha ? tr("Más antiguos primero") : tr("Ascendente")),
                  (false, n.vista.columna.esFecha ? tr("Más recientes primero") : tr("Descendente")),
                ],
                seleccion: Binding(
                  get: { n.vista.ascendente },
                  set: { n.ordenar(n.vista.columna, ascendente: $0) }
                ), ajustes: n.ajustes)
            }
            Toggle(
              tr("Mantener las carpetas arriba"),
              isOn: Binding(
                get: { n.vista.carpetasArriba },
                set: { v in n.actualizarVista { $0.carpetasArriba = v }; n.reordenarActual() }
              )
            ).toggleStyle(.checkbox)
            Toggle(
              tr("Usar fechas relativas"),
              isOn: Binding(
                get: { n.vista.fechasRelativas },
                set: { v in n.actualizarVista { $0.fechasRelativas = v } }
              )
            ).toggleStyle(.checkbox)
            Toggle(
              tr("Mostrar fechas con números (1/12/2026)"),
              isOn: Binding(
                get: { n.vista.fechasCortas },
                set: { v in n.actualizarVista { $0.fechasCortas = v } }
              )
            ).toggleStyle(.checkbox)
          }

          Divider()
          if n.vista.iconos {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(tr("Tamaño de íconos")).foregroundStyle(segundo)
                Spacer()
                Text("\(Int(n.vista.tamanoIcono)) pt").foregroundStyle(segundo).monospacedDigit()
              }
              Slider(
                value: Binding(
                  get: { n.vista.tamanoIcono },
                  set: { v in
                    let limpio = (v / 2).rounded() * 2
                    if limpio != n.vista.tamanoIcono {
                      n.actualizarVista { $0.tamanoIcono = limpio }
                    }
                  }
                ), in: 44...96)
              if n.ajustes.mostrarMiniaturas {
                Toggle(tr("Miniaturas de fotos y videos"), isOn: Binding(
                  get: { n.vista.miniaturas },
                  set: { v in n.actualizarVista { $0.miniaturas = v } }
                )).toggleStyle(.checkbox)
              } else {
                Text(tr("Las miniaturas están desactivadas en Ajustes → General.")).foregroundStyle(segundo)
              }
            }
          } else {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(tr("Altura de fila")).foregroundStyle(segundo)
                Spacer()
                Text("\(Int(n.vista.alturaFila)) pt").foregroundStyle(segundo).monospacedDigit()
              }
              Slider(
                value: Binding(
                  get: { n.vista.alturaFila },
                  set: { v in
                    let limpio = v.rounded()
                    if limpio != n.vista.alturaFila {
                      n.actualizarVista { $0.alturaFila = limpio }
                    }
                  }
                ), in: 22...36)
              Toggle(
                tr("Calcular todos los tamaños"),
                isOn: Binding(
                  get: { n.vista.calcularTamanos },
                  set: { v in n.actualizarVista { $0.calcularTamanos = v } }
                )
              ).toggleStyle(.checkbox)
              if n.ajustes.mostrarMiniaturas {
                Toggle(tr("Miniaturas de imágenes"), isOn: Binding(
                  get: { n.vista.miniaturasLista },
                  set: { v in n.actualizarVista { $0.miniaturasLista = v } }
                )).toggleStyle(.checkbox)
              } else {
                Text(tr("Las miniaturas están desactivadas en Ajustes → General.")).foregroundStyle(segundo)
              }
              Text(tr("Columnas visibles")).font(.interfaz(11.5, n.ajustes, peso: .semibold))
                .foregroundStyle(segundo).padding(.top, 2)
              ForEach(Columna.opcionales, id: \.self) { col in
                Toggle(
                  col.titulo,
                  isOn: Binding(
                    get: { n.vista.columnasVisibles.contains(col) },
                    set: { n.alternarColumna(col, visible: $0) }
                  )
                ).toggleStyle(.checkbox)
              }
            }
          }
        }.padding(15).font(.interfaz(12.5, n.ajustes))
      }
      Divider()
      HStack {
        BotonDIN(tr("Restablecer vista"), n.ajustes) { n.restablecerVistaCarpeta() }
          .help(tr("Volver a usar la vista predeterminada en esta carpeta"))
        Spacer()
        Button(action: { n.guardarPredeterminada(n.vista) }) {
          Text(tr("Usar como predeterminada")).font(.interfaz(12, n.ajustes)).lineLimit(1)
            .minimumScaleFactor(0.75)
        }.buttonStyle(.borderedProminent).controlSize(.small)
          .help(tr("Aplicar esta vista a las carpetas sin vista propia"))
      }.disabled(!propia).padding(.horizontal, 14).padding(.vertical, 10)
    }
    .frame(width: 320, height: GestorVista.alto(iconos: n.vista.iconos))
    .background(Color(nsColor: colores.fondo))
    .foregroundStyle(Color(0xf1f2f6))
    .tint(acento)
    .environment(\.colorScheme, .dark)
    .onChange(of: n.vista.iconos) { _, iconos in
      GestorVista.compartido.actualizarAltura(iconos: iconos, animado: true)
    }
    .onChange(of: n.grafito) { _, g in
      GestorVista.compartido.actualizarFondo(grafito: g)
    }
  }
}

/// Botón con borde y la tipografía de la app: el estilo con borde ignora la que se pone en el Button, y con
/// el color de resaltado de la ventana pintaría el texto.
struct BotonDIN: View {
  let titulo: String
  let ajustes: AjustesApp
  let tam: CGFloat
  let color: Color
  let accion: () -> Void
  @Environment(\.isEnabled) private var habilitado

  init(
    _ titulo: String, _ ajustes: AjustesApp, tam: CGFloat = 12, color: Color = Color(0xf1f2f6),
    accion: @escaping () -> Void
  ) {
    self.titulo = titulo
    self.ajustes = ajustes
    self.tam = tam
    self.color = color
    self.accion = accion
  }

  var body: some View {
    Button(action: accion) {
      // La monoespaciada es más ancha: se encoge un poco antes que cortarse.
      Text(titulo).font(.interfaz(tam, ajustes)).lineLimit(1).minimumScaleFactor(0.75)
        .foregroundStyle(color.opacity(habilitado ? 1 : 0.4))
    }.buttonStyle(.bordered).controlSize(.small).tint(nil)
  }
}

/// Menú desplegable con la tipografía de la app: los Picker de SwiftUI en macOS usan la del sistema.
struct SelectorDIN<Valor: Hashable>: View {
  let opciones: [(Valor, String)]
  @Binding var seleccion: Valor
  var ajustes = AjustesApp()

  var body: some View {
    Button(action: abrir) {
      HStack(spacing: 6) {
        Text(opciones.first { $0.0 == seleccion }?.1 ?? "").lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
          .opacity(0.75)
      }
      .font(.interfaz(12.5, ajustes))
      .padding(.leading, 9).padding(.trailing, 7).frame(height: 22)
      .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.08)))
      .contentShape(Rectangle())
      .fixedSize()
    }.buttonStyle(.plain)
  }

  private func abrir() {
    let menu = NSMenu()
    menu.font = ajustes.tipografia.nsFont(13)
    var marcado: NSMenuItem?
    for (valor, texto) in opciones {
      let item = Accion(texto) { seleccion = valor }
      if valor == seleccion {
        item.state = .on
        marcado = item
      }
      menu.addItem(item)
    }
    menu.popUp(positioning: marcado, at: NSEvent.mouseLocation, in: nil)
  }
}

/// Control segmentado con la tipografía de la app.
struct SegmentosDIN<Valor: Hashable>: View {
  let opciones: [(Valor, String)]
  @Binding var seleccion: Valor
  var ajustes = AjustesApp()
  var acento: Color = .accentColor

  var body: some View {
    HStack(spacing: 2) {
      ForEach(opciones.indices, id: \.self) { i in
        let (valor, texto) = opciones[i]
        let activo = valor == seleccion
        Button(action: { seleccion = valor }) {
          Text(texto).font(.interfaz(12, ajustes, peso: activo ? .medium : .regular))
            .lineLimit(1)
            .frame(maxWidth: .infinity).frame(height: 20)
            .background(activo ? .white.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }
    .padding(2)
    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
  }
}
