// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Color {
  init(_ rgb: Int) { self.init(nsColor: NSColor(rgb: rgb)) }
}
extension Font {
  static func archivo(
    _ tam: CGFloat, _ ajustes: AjustesApp = AjustesApp(), peso: Font.Weight = .regular
  ) -> Font {
    let ajustado = max(10, tam + CGFloat(ajustes.tamanoLetra - 14))
    return ajustes.tipografia.swiftFont(ajustado, peso: peso)
  }
  /// La tipografía elegida a tamaño fijo, para paneles de medidas fijas (Ajustes, Opciones de visualización).
  static func interfaz(
    _ tam: CGFloat, _ ajustes: AjustesApp = AjustesApp(), peso: Font.Weight = .regular
  ) -> Font {
    ajustes.tipografia.swiftFont(tam, peso: peso)
  }
}

// Los bordes y separadores de blanco muy tenue se refuerzan con «Aumentar contraste».
func opacidadBorde(
  _ base: Double, contraste: Bool = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
) -> Double {
  contraste ? max(base, 0.4) : base
}

struct SimboloVista: View {
  let simbolo: String
  var body: some View {
    Image(systemName: simbolo).resizable().scaledToFit().fontWeight(.semibold).frame(
      width: 14, height: 12)
  }
}
struct BotonLateral: View {
  @Binding var visible: Bool
  @State private var encima = false
  var body: some View {
    Button(action: { visible.toggle() }) {
      SimboloVista(simbolo: "sidebar.left").frame(width: 28, height: 25)
        .foregroundStyle(.white.opacity(0.8))
        .contentShape(Rectangle())
        .background(.white.opacity(encima ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
    }
    .onHover { encima = $0 }
    .help(visible ? tr("Ocultar barra lateral") : tr("Mostrar barra lateral"))
    .accessibilityLabel(visible ? tr("Ocultar barra lateral") : tr("Mostrar barra lateral"))
  }
}
/// Fondo translúcido nativo de macOS detrás de la ventana (blur sin atenuar texto ni íconos).
struct FondoTranslucido: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.blendingMode = .behindWindow
    v.material = .underWindowBackground
    v.state = .active
    return v
  }
  func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Fondo de la barra lateral. El gesto que reordena las filas abarca toda la barra y retiene también los
/// arrastres del espacio vacío; aquí el clic mueve la ventana. Las filas quedan encima y lo reciben antes.
struct ZonaMoverVentana: NSViewRepresentable {
  final class Vista: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
  }
  func makeNSView(context: Context) -> Vista { Vista() }
  func updateNSView(_ v: Vista, context: Context) {}
}

struct Lateral: View {
  @Binding var visible: Bool
  @ObservedObject var n: Navegador
  @State private var hover: String?
  @State private var ejectHover: String?
  /// Fila cuyo ícono y color se editan desde el menú contextual.
  @State var editandoEstilo: String?
  var tinta: Bool { !n.grafito }
  var acento: Color {
    Color(nsColor: Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento).acento)
  }

  static func espacioLibre(_ bytes: Int64) -> String {
    if bytes >= 100_000_000_000 && bytes < 999_500_000_000 {
      let gb = Int((Double(bytes) / 1_000_000_000).rounded())
      return "\(gb) GB"
    }
    return legible(bytes)
  }

  var body: some View {
    let activa = n.ubicacionActiva
    return VStack(spacing: 0) {
      HStack {
        Spacer()
        BotonLateral(visible: $visible)
      }.padding(.trailing, 6).frame(height: 32).background(ZonaMoverVentana())
      GeometryReader { geo in
        ScrollViewReader { lector in
          ScrollView {
            VStack(alignment: .leading, spacing: n.ajustes.seccionesCompactas ? 6 : 15) {
              ForEach(n.gruposVisibles, id: \.self) { s in grupo(s, n.filas(s), activa: activa) }
            }.padding(.horizontal, 7).padding(.vertical, 8)
              .frame(minHeight: geo.size.height, alignment: .top)
              .background(ZonaMoverVentana())
          }.scrollIndicators(.never)  // «hidden» cede ante las barras siempre visibles y angosta las filas.
            .onChange(of: n.focoLateral) { _, clave in
              if let clave { lector.scrollTo(clave) }
            }
        }
      }
      .background(TecladoLateral(n: n))
    }
    .background(
      LinearGradient(
        colors: (tinta
          ? [Color(0x35435a), Color(0x243145), Color(0x192332)]
          : [Color(0x414247), Color(0x2b2c31), Color(0x33363d)]
        ).map { $0.opacity(max(0.38, 1 - n.ajustes.transparencia * 1.02)) },
        startPoint: .topTrailing, endPoint: .bottomLeading)
    )
    .modifier(ArrastreLateral(n: n, acento: acento))
    .clipShape(RoundedRectangle(cornerRadius: 13))
    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(opacidadBorde(0.08)), lineWidth: 1))
    .padding(.leading, 5).padding(.vertical, 5).padding(.trailing, 3)
  }
  @ViewBuilder func grupo(_ s: Seccion, _ items: [Ubicacion], activa: String?) -> some View {
    let volumen = s == .discos || s == .red
    let nombre = n.lateral.nombre(s)
    VStack(spacing: 0) {
      HStack {
        // Solo el nombre toma la sección para reordenarla: el resto de la línea mueve la ventana.
        // Es un botón sin acción porque macOS retiene el clic sobre un texto y el gesto nunca parte.
        Button(action: {}) {
          Text(nombre).font(.archivo(11, n.ajustes, peso: .semibold)).lineLimit(1)
            .frame(maxHeight: .infinity).contentShape(Rectangle())
        }.nombreLateral().accessibilityRemoveTraits(.isButton)
        Spacer()
        if volumen && !items.isEmpty { Text(tr("Libre")).font(.archivo(10, n.ajustes)) }
      }.padding(.horizontal, 8).foregroundStyle(Color(tinta ? 0xb0bdcf : 0xc0c0c6)).frame(
        height: 22
      )
        .marcoLateral(FilaLateral(s))
        .overlay { MenuContextualLateral { menuSeccion(s) } }
      ForEach(items) { u in
        fila(u, s, activa: activa)
      }
      if items.isEmpty && s == .red {
        Button(action: { n.conectar() }) {
          HStack(spacing: 8) {
            Image(systemName: "plus.circle")
              .resizable().scaledToFit().foregroundStyle(Color(0x57c8bf))
              .frame(width: 16, height: 16)
            Text(tr("Conectar…")).lineLimit(1)
            Spacer(minLength: 1)
          }
          .font(.archivo(14, n.ajustes))
          .padding(.horizontal, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(height: 28)
          .background(
            .white.opacity(hover == "__conectar__" ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7)
          )
          .contentShape(Rectangle())
        }
        .id("conectar")
        .overlay { foco("conectar") }
        .onHover { dentro in
          if dentro { hover = "__conectar__" } else if hover == "__conectar__" { hover = nil }
        }
      }
    }
  }
  @ViewBuilder private func foco(_ clave: String) -> some View {
    if n.focoLateral == clave {
      RoundedRectangle(cornerRadius: 7).strokeBorder(acento, lineWidth: 1.5)
        .allowsHitTesting(false)
    }
  }
  static func anchoMinimoNombre(_ nombre: String, _ ajustes: AjustesApp) -> CGFloat {
    min(90, ceil((nombre as NSString).size(withAttributes: [.font: din(14, ajustes: ajustes)]).width))
  }
  private func nombreFila(_ nombre: String, minimo: CGFloat) -> some View {
    Text(nombre).lineLimit(1).truncationMode(.middle)
      .frame(minWidth: minimo, idealWidth: minimo, maxWidth: .infinity, alignment: .leading)
  }
  func fila(_ u: Ubicacion, _ s: Seccion, activa: String?) -> some View {
    let nombre = n.lateral.nombre(s, u)
    let sim = n.lateral.simbolo(s, u)
    let col = n.lateral.color(s, u)
    let esActiva = activa == u.url.clave
    return HStack(spacing: 4) {
      Button(action: {
        n.enfocarPanel()
        n.activarLateral(u, otraPestana: NSEvent.modifierFlags.contains(.command))
      }) {
        HStack(spacing: 8) {
          SimboloLateral(simbolo: sim, color: col)
          // El nombre va primero: si la insignia no le deja un ancho legible, queda solo en la ayuda.
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              nombreFila(nombre, minimo: Self.anchoMinimoNombre(nombre, n.ajustes))
              if u.desconectado {
                Image(systemName: "externaldrive.badge.xmark").font(.system(size: 12))
                  .accessibilityLabel(tr("Desconectado"))
              } else if let libre = u.libre {
                Text(Self.espacioLibre(libre)).font(.archivo(11.5, n.ajustes))
                  .foregroundStyle(.white.opacity(0.82)).padding(.horizontal, 5).padding(.vertical, 2)
                  .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 5))
                  .fixedSize()
              }
            }
            nombreFila(nombre, minimo: 0)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
      }
      if u.expulsable && !u.desconectado {
        Button(action: { n.expulsar(u.url) }) {
          Image(systemName: "eject.fill")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.white.opacity(ejectHover == u.id ? 0.95 : 0.65))
            .frame(width: 18, height: 18)
            .background(
              .white.opacity(ejectHover == u.id ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 4)
            )
            .contentShape(Rectangle())
        }
        .onHover { dentro in
          if dentro { ejectHover = u.id } else if ejectHover == u.id { ejectHover = nil }
        }
        .help(tr("Expulsar"))
        .accessibilityLabel(tr("Expulsar"))
      }
    }
    .font(.archivo(14, n.ajustes)).padding(.horizontal, 8).frame(height: 28)
    .id(FilaLateral(s, u).clave)
    .opacity(u.desconectado ? 0.58 : 1)
    .overlay { foco(FilaLateral(s, u).clave) }
    .background(
      .white.opacity(esActiva && !u.desconectado ? 0.13 : hover == u.id ? 0.07 : 0),
      in: RoundedRectangle(cornerRadius: 7)
    )
    .overlay(alignment: .leading) {
      if esActiva && !u.desconectado { Capsule().fill(acento).frame(width: 3, height: 18) }
    }
    .contentShape(Rectangle())
    .marcoLateral(FilaLateral(s, u))
    .popover(
      isPresented: Binding(
        get: { editandoEstilo == FilaLateral(s, u).clave },
        set: { if !$0 { editandoEstilo = nil } }), arrowEdge: .trailing
    ) {
      EditorEstiloLateral(n: n, seccion: s, ubicacion: u).padding(14)
        .background(Color(nsColor: Colores(grafito: n.grafito).fondo))
        .environment(\.colorScheme, .dark)
    }
    .help(
      u.desconectado
        ? tr("Desconectado") + " · " + (u.recursoRemoto ?? u.nombre)
        : u.nombre
          + (u.libre.map { libre in
            " · "
              + (u.total.map { tr("%@ libres de %@", Self.espacioLibre(libre), Self.espacioLibre($0)) }
                ?? tr("%@ libres", Self.espacioLibre(libre)))
          } ?? "")
    )
    .onHover { dentro in
      if dentro { hover = u.id } else if hover == u.id { hover = nil }
    }
    .overlay { MenuContextualLateral { menuFila(s, u) } }
  }
}
// Vista aparte para que el estado de la Papelera se lea al mostrar el menú y no en cada repintado.
let drive =
  NSImage(
    contentsOf: Bundle.main.url(forResource: "Drive", withExtension: "svg")
      ?? URL(fileURLWithPath: "Recursos/Drive.svg")) ?? NSImage(named: NSImage.networkName)!
let iconoAplicaciones: NSImage? = {
  guard let img = NSImage(
    contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/SidebarApplicationsFolder.icns")
  else { return nil }
  img.isTemplate = true
  return img
}()

struct Boton: View {
  let icono: String, titulo: String
  let deshabilitado: Bool
  let accion: () -> Void
  @State private var encima = false
  init(_ icono: String, _ titulo: String, deshabilitado: Bool = false, _ accion: @escaping () -> Void) {
    self.icono = icono
    self.titulo = titulo
    self.deshabilitado = deshabilitado
    self.accion = accion
  }
  var body: some View {
    Button(action: accion) {
      Image(systemName: icono).font(.system(size: 13, weight: .medium)).frame(width: 26, height: 25)
        .contentShape(Rectangle()).background(
          .white.opacity(encima && !deshabilitado ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
    }.disabled(deshabilitado).onHover { encima = $0 }.help(titulo).accessibilityLabel(titulo)
  }
}

// Sólo cambia al terminar una lectura. Un refresco o un cambio de pestaña no es un paso del historial.
struct EntradaCarpeta: Equatable {
  let pestana: UUID
  let ruta: String

  func animar(desde anterior: Self?, intervalo: TimeInterval, omitir: Bool) -> Bool {
    guard let anterior, !omitir, intervalo >= 0.16 else { return false }
    return pestana == anterior.pestana && ruta != anterior.ruta
  }
}

private struct ProgresoLectura: View {
  @State private var visible = false
  var body: some View {
    Color.clear.frame(width: 16, height: 16)
      .overlay { if visible { ProgressView().controlSize(.small) } }
      .task {
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        visible = true
      }
      .allowsHitTesting(false)
  }
}

struct Marco: View {
  @ObservedObject private var opcionesVista = GestorVista.compartido
  private var entrada: EntradaCarpeta? {
    guard !n.esperando else { return nil }
    return EntradaCarpeta(pestana: n.pestanas[n.indice].id, ruta: n.url.clave)
  }
  private var sinFundido: Bool {
    !n.ajustes.fundirCarpetas || contraste == .increased || n.desconectada || n.error != nil
      || !n.consulta.isEmpty || n.esperando
  }
  @ObservedObject var n: Navegador
  @FocusState private var buscando: Bool
  @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
  @Environment(\.colorSchemeContrast) private var contraste
  @State private var ultimaEntrada: EntradaCarpeta?
  @State private var ultimoCambio = -TimeInterval.infinity
  @State private var fundido: EntradaCarpeta?
  @State private var numeroFundido = 0
  @State private var tabHover: UUID?
  @State private var tabArrastrada: UUID?
  @State private var menuHover = false
  @State private var modoHover: Bool?
  var colores: Colores { Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento) }
  var acento: Color { Color(nsColor: colores.acento) }
  var acentoTexto: Color { Color(nsColor: colores.acentoTexto) }
  var fondo: Color { Color(nsColor: colores.fondo) }
  var segundo: Color { Color(nsColor: colores.secundario) }
  var opacidadFondo: Double { max(0.40, min(1, 1 - n.ajustes.transparencia)) }
  var banda: Color { Color(n.grafito ? 0x2b2b2c : 0x262930).opacity(opacidadFondo) }
  var body: some View {
    GeometryReader { geo in
      HStack(spacing: 0) {
        if n.mostrarLateral {
          Lateral(visible: $n.mostrarLateral, n: n).frame(
            width: max(195, min(230, geo.size.width * 0.24)))
        }
        VStack(spacing: 0) {
          barra.zIndex(10).background(fondo.opacity(opacidadFondo))
          if !n.consulta.isEmpty { barraBusqueda }
          if n.muestraPestanas { pestanas.background(fondo.opacity(opacidadFondo)) }
          datos
          if !n.vista.iconos { columnas }
          ArchivosView(nav: n).frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { estado }
            .onChange(of: entrada, initial: true) { _, actual in
              guard let actual, actual != ultimaEntrada else { return }
              let ahora = ProcessInfo.processInfo.systemUptime
              if actual.animar(desde: ultimaEntrada, intervalo: ahora - ultimoCambio, omitir: sinFundido) {
                fundido = actual
                numeroFundido &+= 1
              }
              if ultimaEntrada != nil { ultimoCambio = ahora }
              ultimaEntrada = actual
            }
            .keyframeAnimator(initialValue: 1.0, trigger: numeroFundido) {
              [omitir = sinFundido || fundido != entrada] vista, opacidad in
              vista.opacity(omitir ? 1 : opacidad)
            } keyframes: { [reducirMovimiento] _ in
              MoveKeyframe(reducirMovimiento ? 0.74 : 0.68)
              CubicKeyframe(1.0, duration: reducirMovimiento ? 0.09 : 0.11, endVelocity: 0)
            }
          ruta.background(fondo.opacity(opacidadFondo))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }.background {
        if n.ajustes.transparencia > 0.001 {
          FondoTranslucido()
        } else {
          fondo
        }
      }
    }
    .font(.archivo(14, n.ajustes)).foregroundStyle(Color(0xf1f2f6)).buttonStyle(.plain)
    .environment(\.colorScheme, .dark).ignoresSafeArea()
    .onChange(of: n.focoBusqueda) { _, v in buscando = v }
    .onChange(of: buscando) { _, v in n.focoBusqueda = v }
  }
  /// Clic secundario en Atrás o Adelante: las carpetas del historial, la más cercana primero.
  @ViewBuilder func menuHistorial(atras: Bool) -> some View {
    let pestana = n.pestanas[n.indice]
    let lista = Array((atras ? pestana.antes : pestana.despues).reversed().prefix(20))
    ForEach(Array(lista.enumerated()), id: \.offset) { i, visita in
      Button(n.nombre(visita.url)) { n.saltarHistorial(atras: atras, pasos: i + 1) }
    }
  }
  /// Nombre del volumen en que está la carpeta, aunque ya no esté montado.
  static func nombreVolumen(_ u: URL) -> String {
    let partes = u.pathComponents
    return partes.count > 2 && partes[1] == "Volumes" ? partes[2] : u.titulo
  }
  static var explicacionIncompleta: String {
    tr("La búsqueda se detuvo antes de revisar toda la carpeta, así que puede haber más archivos.")
  }
  @ViewBuilder var estado: some View {
    if n.desconectada {
      VStack(spacing: 10) {
        Image(systemName: "externaldrive.badge.xmark").font(.system(size: 26)).foregroundStyle(segundo)
        Text(tr("El volumen «%@» se desconectó.", Self.nombreVolumen(n.url)))
          .multilineTextAlignment(.center)
        Button(tr("Volver a conectar")) { n.reconectar() }.foregroundStyle(acentoTexto)
      }.padding().frame(maxWidth: 410)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(n.visibles.isEmpty ? .clear : fondo)
    } else if n.visibles.isEmpty {
      if n.error != nil, n.protegida {
        VStack(spacing: 10) {
          Image(systemName: "lock.shield").font(.system(size: 26)).foregroundStyle(segundo)
          Text(
            tr("macOS protege esta carpeta. Para verla, activa Bespoke Files en Ajustes del Sistema → Privacidad y seguridad → Acceso total al disco y vuelve a abrir la app.")
          ).multilineTextAlignment(.center)
          HStack(spacing: 14) {
            Button(tr("Abrir Acceso total al disco…")) {
              NSWorkspace.shared.open(Navegador.ajustesAccesoTotal)
            }.foregroundStyle(acentoTexto)
            Button(tr("Volver a intentar")) { n.cargar() }.foregroundStyle(acentoTexto)
          }
        }.padding().frame(maxWidth: 430)
      } else if let err = n.error {
        VStack(spacing: 10) {
          Text(err).multilineTextAlignment(.center)
          Button(tr("Volver a intentar")) { n.cargar() }.foregroundStyle(acentoTexto)
        }.padding().frame(maxWidth: 410)
      } else if n.esperando || n.buscandoSpotlight {
        ProgresoLectura()
      } else if n.busquedaIncompleta {
        VStack(spacing: 10) {
          Text(tr("Todavía no hay resultados"))
          Text(Self.explicacionIncompleta).font(.archivo(13, n.ajustes)).foregroundStyle(segundo)
            .multilineTextAlignment(.center)
          Button(tr("Continuar")) { n.continuarBusqueda() }.foregroundStyle(acentoTexto)
        }.padding().frame(maxWidth: 410)
      } else {
        Text(n.consulta.isEmpty ? tr("Carpeta vacía") : tr("Sin resultados")).foregroundStyle(segundo)
      }
    }
  }
  private func enfocarPrimerResultado() {
    if let primero = n.visibles.first {
      n.seleccion = [primero.url]
      n.objetivo = primero.url
    }
    n.enfocarPanel()
  }
  var barra: some View {
    HStack(spacing: 5) {
      if !n.mostrarLateral {
        BotonLateral(visible: $n.mostrarLateral).padding(.leading, 72)
      }
      Boton("chevron.left", tr("Atrás"), deshabilitado: n.pestanas[n.indice].antes.isEmpty) {
        n.atras()
      }.contextMenu { menuHistorial(atras: true) }
      Boton("chevron.right", tr("Adelante"), deshabilitado: n.pestanas[n.indice].despues.isEmpty) {
        n.adelante()
      }.contextMenu { menuHistorial(atras: false) }
      Boton("arrow.up", tr("Subir un nivel"), deshabilitado: n.url.path == "/") { n.subir() }
      Text(n.nombre(n.url)).font(.archivo(14, n.ajustes, peso: .semibold)).lineLimit(1)
        .truncationMode(.middle).padding(.leading, 4)
      Spacer(minLength: 3)
      HStack(spacing: 1) {
        modo("square.grid.2x2", tr("Íconos"), true)
        modo("list.bullet", tr("Lista"), false)
      }.padding(2).background(.white.opacity(0.08), in: Capsule())
      BotonCola(acento: acento, segundo: segundo, grafito: n.grafito, ajustes: n.ajustes)
      BotonSynology(navegador: n, acento: acento, segundo: segundo)
      Menu {
        Button(tr("Nueva ventana")) { n.abrirEnNuevaVentana(n.inicioNuevaVentana) }
        if !n.muestraPestanas {
          Button(tr("Nueva pestaña")) { n.abrirPestana(n.url, reutilizar: false) }
        }
        Divider()
        Button(tr("Nueva carpeta")) { n.nuevaCarpetaInmediata() }
          .disabled(Papelera.esPapelera(n.url) || n.desconectada)
        Button(tr("Nuevo archivo")) { n.nuevoArchivo() }
          .disabled(Papelera.esPapelera(n.url) || n.desconectada)
        Divider()
        Menu(tr("Ordenar por")) { orden }
        Button(n.ocultos ? tr("Ocultar archivos ocultos") : tr("Mostrar archivos ocultos")) {
          n.ocultos.toggle()
          n.cargar()
        }
        Button(opcionesVista.tituloAccion) { opcionesVista.alternar(navegador: n) }
        Button(tr("Actualizar")) { n.actualizar(); n.actualizarUbicaciones() }
        Divider()
        Button(n.esFavorita(n.url) ? tr("Quitar de favoritos") : tr("Añadir a favoritos")) {
          n.favorito(n.url)
        }
        .disabled(Papelera.esPapelera(n.url))
        Button(tr("Abrir carpeta en Terminal")) { n.abrirEnTerminal(n.url) }
          .disabled(Papelera.esPapelera(n.url) || n.desconectada)
      } label: {
        Image(systemName: "ellipsis").frame(width: 25, height: 24).contentShape(Rectangle())
          .background(.white.opacity(menuHover ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
      }
      .onHover { menuHover = $0 }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(tr("Acciones"))
      HStack(spacing: 5) {
        Image(systemName: "magnifyingglass").foregroundStyle(segundo)
        TextField(tr("Buscar"), text: $n.consulta).textFieldStyle(.plain).focused($buscando)
          .onSubmit { enfocarPrimerResultado() }
          .onKeyPress(.downArrow) {
            enfocarPrimerResultado()
            return .handled
          }
          .onExitCommand {
            n.consulta = ""
            n.enfocarPanel()
          }
        if !n.consulta.isEmpty {
          Button(action: {
            n.consulta = ""
            n.enfocarPanel()
          }) { Image(systemName: "xmark.circle.fill") }
            .help(tr("Limpiar búsqueda"))
            .accessibilityLabel(tr("Limpiar búsqueda"))
        }
      }.font(.archivo(12, n.ajustes)).padding(.horizontal, 9).frame(
        minWidth: 95, idealWidth: 132, maxWidth: 157
      ).frame(height: 26)
        .background(.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().stroke(buscando ? acento : .white.opacity(opacidadBorde(0.09))))
    }.padding(.horizontal, 10).frame(height: 41)
  }
  func modo(_ symbol: String, _ title: String, _ icons: Bool) -> some View {
    let activo = n.vista.iconos == icons
    return Button(action: { n.modo(icons) }) {
      SimboloVista(simbolo: symbol).frame(
        width: 28, height: 21
      )
      .background(.white.opacity(activo ? 0.27 : modoHover == icons ? 0.08 : 0), in: Capsule())
      .contentShape(Capsule())
    }
    .onHover { dentro in
      if dentro { modoHover = icons } else if modoHover == icons { modoHover = nil }
    }
    .help(title).accessibilityLabel(title)
    .accessibilityAddTraits(activo ? .isSelected : [])
  }
  @ViewBuilder var orden: some View {
    MarcasMenu(opciones: n.opcionesOrden.columnas)
    Divider()
    MarcasMenu(opciones: n.opcionesOrden.sentido)
  }
  var pestanas: some View {
    GeometryReader { geo in
      let anchoTab = max(119, (geo.size.width - 30) / CGFloat(max(1, n.pestanas.count)) - 3)
      HStack(spacing: 3) {
        ScrollViewReader { reader in
          ScrollView(.horizontal) {
            HStack(spacing: 3) {
              ForEach(Array(n.pestanas.enumerated()), id: \.element.id) { i, t in
                VistaPestana(
                  n: n, indice: i, pestana: t, ancho: anchoTab, acento: acento, segundo: segundo,
                  tabHover: $tabHover, tabArrastrada: $tabArrastrada
                )
                .frame(width: anchoTab)
                .id(t.id)
              }
            }
          }.scrollIndicators(.hidden).onChange(
            of: n.pestanas.indices.contains(n.indice) ? n.pestanas[n.indice].id : nil
          ) { _, id in
            if let id { reader.scrollTo(id) }
          }
        }
        Boton("plus", tr("Nueva pestaña")) { n.abrirPestana(n.url, reutilizar: false) }
      }
    }.padding(.horizontal, 7).frame(height: 28).overlay(alignment: .bottom) { Divider() }
  }
  var avisosBusqueda: String {
    [
      n.busquedaIncompleta ? Self.explicacionIncompleta : nil,
      n.busquedaTruncada
        ? tr("Hay más resultados de los que se muestran. Agrega otra palabra para acotar la búsqueda.")
        : nil,
      n.busquedaPorNombre
        ? tr("En esta ubicación se busca solo por nombre, no dentro de los documentos.") : nil,
    ].compactMap { $0 }.joined(separator: "\n")
  }
  // Se desplaza si no cabe: a letra 16 o en una ventana angosta las opciones quedaban ilegibles.
  private var alcancesBusqueda: some View {
    HStack(spacing: 6) {
      Text(tr("Buscar:")).foregroundStyle(segundo)
      HStack(spacing: 2) {
        ForEach(AlcanceBusqueda.allCases, id: \.self) { alc in
          let activo = n.alcanceBusqueda == alc
          Button(action: { n.alcanceBusqueda = alc }) {
            Text(alc == .carpeta ? n.nombre(n.url) : alc.titulo).lineLimit(1)
              .truncationMode(.middle).frame(maxWidth: 80)
          }
            .help(alc == .carpeta ? n.url.path : alc.titulo)
            .font(.archivo(11.5, n.ajustes, peso: activo ? .semibold : .regular))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(activo ? acento.opacity(0.24) : .clear, in: Capsule())
            .foregroundStyle(activo ? .white : segundo)
        }
      }.padding(2).background(.white.opacity(0.06), in: Capsule())
      Divider().frame(height: 14)
      ForEach(FiltroBusqueda.allCases, id: \.self) { f in
        let activo = n.filtroBusqueda == f
        Button(f.titulo) { n.filtroBusqueda = f }
          .font(.archivo(11.5, n.ajustes, peso: activo ? .semibold : .regular))
          .padding(.horizontal, 7).padding(.vertical, 2.5)
          .background(activo ? .white.opacity(0.14) : .clear, in: Capsule())
          .foregroundStyle(activo ? .white : segundo)
      }
      Divider().frame(height: 14)
      SelectorDIN(
        opciones: FechaBusqueda.allCases.map { ($0, $0.titulo) }, seleccion: $n.fechaBusqueda,
        ajustes: n.ajustes
      )
      .help(tr("Fecha de modificación")).accessibilityLabel(tr("Fecha de modificación"))
    }
  }
  var barraBusqueda: some View {
    HStack(spacing: 6) {
      ScrollView(.horizontal) { alcancesBusqueda }.scrollIndicators(.never)
      if n.buscandoSpotlight { ProgressView().controlSize(.mini) }
      if !avisosBusqueda.isEmpty {
        Image(systemName: "exclamationmark.circle").foregroundStyle(segundo)
          .help(avisosBusqueda).accessibilityLabel(avisosBusqueda)
      }
      if n.busquedaIncompleta && !n.buscandoSpotlight {
        Text(tr("Búsqueda incompleta")).fixedSize().help(avisosBusqueda)
        Button(tr("Continuar")) { n.continuarBusqueda() }.fixedSize()
          .padding(.horizontal, 8).padding(.vertical, 2.5)
          .background(.white.opacity(0.14), in: Capsule())
          .help(tr("Seguir buscando desde donde se detuvo"))
      }
    }
    .font(.archivo(11.5, n.ajustes)).padding(.horizontal, 12).frame(height: 29)
    .background(banda.opacity(0.8))
    .overlay(alignment: .bottom) { Divider() }
  }
  var bytesSeleccion: Int64 {
    guard !n.seleccion.isEmpty else { return 0 }
    var total: Int64 = 0
    for e in n.visibles where n.seleccion.contains(e.url) {
      if !e.carpeta && !e.esPaquete {
        total += Int64(e.bytes)
      } else if let calculado = CalculadorTamanos.compartido.tamanoEnCache(e) {
        total += calculado
      }
    }
    return total
  }
  var ordenCuadricula: some View {
    Menu { orden } label: {
      HStack(spacing: 4) {
        Text(n.vista.columna.titulo)
        Image(systemName: n.vista.ascendente ? "chevron.up" : "chevron.down")
          .font(.system(size: 9, weight: .semibold))
      }
      .padding(.horizontal, 8).padding(.vertical, 3)
      .background(.white.opacity(0.08), in: Capsule())
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .help(tr("Ordenar por")).accessibilityLabel(tr("Ordenar por"))
    .accessibilityValue(n.vista.columna.titulo + ", " + (n.vista.ascendente ? tr("Ascendente") : tr("Descendente")))
  }
  var datos: some View {
    HStack(spacing: 7) {
      if n.transferencia || (n.esperando && (!n.visibles.isEmpty || n.desconectada)) {
        ProgressView().controlSize(.mini)
      }
      if !n.visibles.isEmpty || !(n.esperando || n.buscandoSpotlight || n.desconectada || n.error != nil) {
        Text(
          Idioma.recuento(
            n.visibles.count, seleccion: n.seleccion.count, bytesSeleccion: bytesSeleccion)
        ).lineLimit(1).layoutPriority(1)
      }
      if n.vista.iconos {
        ViewThatFits(in: .horizontal) {
          ordenCuadricula
          Color.clear.frame(width: 0, height: 0)
        }
      }
      Spacer(minLength: 0)
      if Papelera.esPapelera(n.url), !n.visibles.isEmpty {
        Button(tr("Vaciar Papelera…")) { n.vaciarPapelera() }
          .font(.archivo(11.5, n.ajustes, peso: .medium))
          .padding(.horizontal, 9).padding(.vertical, 2.5)
          .background(.white.opacity(0.11), in: Capsule())
          .foregroundStyle(.white)
      }
      if let v = n.volumen, let libre = v.libre, let total = v.total, total > 0 {
        ViewThatFits(in: .horizontal) {
          Text(tr("%@ libres de %@", Lateral.espacioLibre(libre), Lateral.espacioLibre(total)))
          Text(tr("%@ libres", Lateral.espacioLibre(libre)))
          Color.clear.frame(width: 0, height: 0)
        }
        Capsule().fill(.white.opacity(0.12)).frame(width: 48, height: 5)
          .overlay(alignment: .leading) {
            Capsule().fill(acento.opacity(0.9)).frame(
              width: 48 * min(1, max(0, 1 - CGFloat(libre) / CGFloat(total))))
          }.help(tr("%@ usados de %@", legible(total - libre), legible(total)))
      }
    }.font(.archivo(12.5, n.ajustes)).foregroundStyle(segundo).padding(.horizontal, 14).frame(
      height: 27
    ).background(banda)
  }
  var columnas: some View {
    GeometryReader { geo in
      let t = n.tabla(geo.size.width)
      HStack(spacing: 0) {
        ForEach(Array(t.activas.enumerated()), id: \.element) { idx, c in
          let w = t.medida(c)
          Button(action: { n.ordenar(c) }) {
            HStack(spacing: 5) {
              if c == .tamano { Spacer(minLength: 0) }
              Text(c.titulo).lineLimit(1)
              if c == n.vista.columna {
                Image(systemName: n.vista.ascendente ? "chevron.up" : "chevron.down").font(
                  .system(size: 9, weight: .semibold))
              }
              if c != .tamano { Spacer(minLength: 0) }
            }.padding(.leading, c == .nombre ? 17 : 7).padding(.trailing, c == .tamano ? 13 : 2)
              .frame(width: w, height: 24).contentShape(Rectangle())
          }.foregroundStyle(c == n.vista.columna ? .white : segundo)
            .overlay(alignment: .trailing) {
              if idx + 1 < t.activas.count {
                let siguiente = t.activas[idx + 1]
                DivisorColumna(
                  columnaIzq: c, anchoIzq: Double(w),
                  columnaDer: siguiente, anchoDer: Double(t.medida(siguiente)),
                  anchoNombre: Double(t.medida(.nombre)), n: n)
              }
            }
            .zIndex(Double(t.activas.count - idx))
        }
      }
      .contextMenu {
        MarcasMenu(opciones: n.opcionesColumnas)
        Divider()
        Button(tr("Restablecer anchos de columna")) { n.restablecerAnchosColumna() }
      }
    }.frame(height: 24).font(.archivo(13, n.ajustes)).overlay(alignment: .bottom) { Divider() }
  }
  var destinoRuta: URL {
    if !n.consulta.isEmpty, n.seleccion.count == 1, let sel = n.seleccion.first {
      return sel.deletingLastPathComponent()
    }
    return n.url
  }
  var jerarquia: [URL] {
    var result = [destinoRuta]
    while let u = result.first, u.path != "/",
      !n.nube.contains(where: { $0.url.path == u.path }),
      !n.red.contains(where: { $0.url.path == u.path }),
      !n.discos.contains(where: { $0.url.path == u.path })
    {
      let p = u.deletingLastPathComponent()
      if p.path == u.path { break }
      result.insert(p, at: 0)
    }
    return result
  }
  // Segmentos de la ruta que se agrupan en «…» para que quepa: siempre se ven el primero y el
  // último, y de los del medio, los más cercanos al final que alcancen. Si ni así cabe, se agrupa
  // también el primero.
  static func colapsarRuta(
    anchos: [CGFloat], disponible: CGFloat, separador: CGFloat, elipsis: CGFloat
  ) -> Range<Int> {
    let total = anchos.reduce(0, +) + separador * CGFloat(max(0, anchos.count - 1))
    guard anchos.count > 1, total > disponible else { return 0..<0 }
    let ultimo = anchos.count - 1
    var usado = anchos[0] + separador + elipsis + separador + anchos[ultimo]
    if usado > disponible { return 0..<ultimo }
    var desde = ultimo
    while desde > 1, usado + anchos[desde - 1] + separador <= disponible {
      desde -= 1
      usado += anchos[desde] + separador
    }
    return 1..<desde
  }
  static let separadorRuta: CGFloat = 18
  static let elipsisRuta: CGFloat = 26
  static func anchoSegmentoRuta(_ nombre: String, _ ajustes: AjustesApp) -> CGFloat {
    ceil((nombre as NSString).size(withAttributes: [.font: din(13, ajustes: ajustes)]).width) + 31
  }
  var ruta: some View {
    let fin = destinoRuta
    let segmentos = jerarquia
    return GeometryReader { geo in
      let ocultos = Self.colapsarRuta(
        anchos: segmentos.map { Self.anchoSegmentoRuta(n.nombre($0), n.ajustes) },
        disponible: geo.size.width - 24, separador: Self.separadorRuta, elipsis: Self.elipsisRuta)
      HStack(spacing: 5) {
        ForEach(Array(segmentos.enumerated()), id: \.element.path) { i, u in
          if !ocultos.contains(i) || i == ocultos.lowerBound {
            if ocultos.contains(i) {
              elipsisRuta(Array(segmentos[ocultos]))
            } else {
              SegmentoRuta(
                n: n, url: u, actual: u.path == fin.path, acento: acento, segundo: segundo
              )
              .fixedSize(horizontal: u.path != fin.path, vertical: false)
            }
            if u.path != fin.path {
              Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(segundo)
            }
          }
        }
      }
      .padding(.horizontal, 12)
      .frame(width: geo.size.width, height: 31, alignment: .leading)
    }.frame(height: 31).overlay(alignment: .top) { Divider() }
  }
  func elipsisRuta(_ ocultos: [URL]) -> some View {
    Menu {
      ForEach(ocultos, id: \.path) { u in
        Button(n.nombre(u)) { n.ir(u) }
      }
    } label: {
      Text("…").font(.archivo(13, n.ajustes)).foregroundStyle(segundo)
        .padding(.horizontal, 6).padding(.vertical, 2).contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
  }
}

// Ítems de menú con la marca nativa del sistema en vez de un «✓» escrito en el título.
struct OpcionMarcada {
  let titulo: String
  let marcada: Bool
  let accion: () -> Void
}
struct MarcasMenu: View {
  let opciones: [OpcionMarcada]
  var body: some View {
    ForEach(Array(opciones.enumerated()), id: \.offset) { _, o in
      Toggle(o.titulo, isOn: Binding(get: { o.marcada }, set: { _ in o.accion() }))
    }
  }
}
extension Navegador {
  var opcionesOrden: (columnas: [OpcionMarcada], sentido: [OpcionMarcada]) {
    let fecha = vista.columna.esFecha
    return (
      columnasOrdenables.map { c in
        OpcionMarcada(titulo: c.titulo, marcada: vista.columna == c) { self.elegirOrden(c) }
      },
      [
        OpcionMarcada(
          titulo: fecha ? tr("Más antiguos primero") : tr("Ascendente"), marcada: vista.ascendente
        ) { self.ordenar(self.vista.columna, ascendente: true) },
        OpcionMarcada(
          titulo: fecha ? tr("Más recientes primero") : tr("Descendente"), marcada: !vista.ascendente
        ) { self.ordenar(self.vista.columna, ascendente: false) },
      ]
    )
  }
  var opcionesColumnas: [OpcionMarcada] {
    Columna.opcionales.map { col in
      let activa = vista.columnasVisibles.contains(col)
      return OpcionMarcada(titulo: col.titulo, marcada: activa) {
        self.alternarColumna(col, visible: !activa)
      }
    }
  }
}

private enum EstadoSoltarPestana: Equatable {
  case ninguno
  case archivos
  case reordenar(despues: Bool)
}

private struct SoltarPestana: DropDelegate {
  let n: Navegador
  let pestana: Pestana
  let ancho: CGFloat
  let resorte: ResorteArrastre
  @Binding var estado: EstadoSoltarPestana
  @Binding var tabArrastrada: UUID?

  private func esArchivo(_ info: DropInfo) -> Bool {
    info.hasItemsConforming(to: [.fileURL])
  }
  private func esReorden(_ info: DropInfo) -> Bool {
    tabArrastrada != nil && !esArchivo(info) && info.hasItemsConforming(to: [.utf8PlainText])
  }
  func validateDrop(info: DropInfo) -> Bool {
    esArchivo(info) || esReorden(info)
  }
  func dropEntered(info: DropInfo) {
    if esArchivo(info) {
      estado = .archivos
      let objetivoID = pestana.id
      if let idx = n.pestanas.firstIndex(where: { $0.id == objetivoID }), idx != n.indice {
        resorte.programar(retraso: 0.6) { [n] in
          if let actualIdx = n.pestanas.firstIndex(where: { $0.id == objetivoID }),
            actualIdx != n.indice
          {
            n.elegir(actualIdx)
          }
        }
      }
    } else if esReorden(info) {
      if tabArrastrada != pestana.id {
        estado = .reordenar(despues: info.location.x >= ancho / 2)
      } else {
        estado = .ninguno
      }
    }
  }
  func dropExited(info: DropInfo) {
    estado = .ninguno
    resorte.cancelar()
  }
  func dropUpdated(info: DropInfo) -> DropProposal? {
    if esArchivo(info) {
      estado = .archivos
      return n.propuestaSoltar(en: pestana.actual.url)
    }
    if esReorden(info) {
      estado = tabArrastrada == pestana.id ? .ninguno : .reordenar(despues: info.location.x >= ancho / 2)
      return DropProposal(operation: .move)
    }
    estado = .ninguno
    return DropProposal(operation: .forbidden)
  }
  func performDrop(info: DropInfo) -> Bool {
    estado = .ninguno
    resorte.cancelar()
    if esArchivo(info) {
      let archivos = info.itemProviders(for: [.fileURL])
      guard !archivos.isEmpty else { return false }
      let teclas = NSEvent.modifierFlags
      let destino = pestana.actual.url
      extraerURLs(archivos) { urls in
        n.soltar(urls, en: destino, copiar: teclas.contains(.option), mover: teclas.contains(.command))
      }
      return true
    }
    if esReorden(info), let prov = info.itemProviders(for: [.utf8PlainText]).first {
      let despues = info.location.x >= ancho / 2
      let destinoID = pestana.id
      tabArrastrada = nil
      prov.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { dato, _ in
        let texto: String?
        if let data = dato as? Data {
          texto = String(data: data, encoding: .utf8)
        } else if let str = dato as? String {
          texto = str
        } else {
          texto = nil
        }
        guard let texto, texto.hasPrefix("archivos-tab:"),
          let origenID = UUID(uuidString: String(texto.dropFirst("archivos-tab:".count))),
          origenID != destinoID
        else { return }
        DispatchQueue.main.async {
          guard let from = n.pestanas.firstIndex(where: { $0.id == origenID }),
            let to = n.pestanas.firstIndex(where: { $0.id == destinoID })
          else { return }
          let destino = from < to ? (despues ? to : to - 1) : (despues ? to + 1 : to)
          if destino != from { n.moverPestana(de: from, a: destino) }
        }
      }
      return true
    }
    return false
  }
}

private struct VistaPestana: View {
  @ObservedObject var n: Navegador
  let indice: Int
  let pestana: Pestana
  let ancho: CGFloat
  let acento: Color
  let segundo: Color
  @Binding var tabHover: UUID?
  @Binding var tabArrastrada: UUID?
  @StateObject private var resorte = ResorteArrastre()
  @State private var estadoDrop: EstadoSoltarPestana = .ninguno

  var activa: Bool { indice == n.indice }

  var body: some View {
    ZStack {
      Button(action: { n.elegir(indice) }) {
        Text(n.nombre(pestana.actual.url)).font(.archivo(13.5, n.ajustes)).lineLimit(1)
          .truncationMode(.middle)
          .padding(.horizontal, 26).frame(maxWidth: .infinity, maxHeight: .infinity)
          .contentShape(Rectangle())
      }.foregroundStyle(
        activa
          ? Color(nsColor: Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento).acentoTexto)
          : segundo)
      if tabHover == pestana.id {
        HStack {
          Boton("xmark", n.tituloCerrar) { n.cerrar(indice) }
          Spacer()
        }
      }
    }
    .background(
      estadoDrop == .archivos
        ? acento.opacity(0.16)
        : .white.opacity(activa ? 0.08 : tabHover == pestana.id ? 0.04 : 0),
      in: RoundedRectangle(cornerRadius: 6)
    )
    .overlay(alignment: .bottom) {
      if activa { Capsule().fill(acento).frame(height: 2).padding(.horizontal, 6) }
    }
    .overlay {
      if estadoDrop == .archivos {
        RoundedRectangle(cornerRadius: 6).strokeBorder(acento, lineWidth: 1).allowsHitTesting(false)
      }
    }
    .overlay(alignment: .leading) {
      if estadoDrop == .reordenar(despues: false) {
        Capsule().fill(acento).frame(width: 2, height: 18).allowsHitTesting(false)
      }
    }
    .overlay(alignment: .trailing) {
      if estadoDrop == .reordenar(despues: true) {
        Capsule().fill(acento).frame(width: 2, height: 18).allowsHitTesting(false)
      }
    }
    .onHover { dentro in
      if dentro { tabHover = pestana.id } else if tabHover == pestana.id { tabHover = nil }
    }
    .onDrag {
      tabArrastrada = pestana.id
      return NSItemProvider(object: ("archivos-tab:" + pestana.id.uuidString) as NSString)
    }
    .onDrop(
      of: [.fileURL, .utf8PlainText],
      delegate: SoltarPestana(
        n: n, pestana: pestana, ancho: ancho, resorte: resorte,
        estado: $estadoDrop, tabArrastrada: $tabArrastrada))
    .contextMenu {
      Button(n.tituloCerrar) { n.cerrar(indice) }
      Button(tr("Duplicar pestaña")) { n.abrirPestana(pestana.actual.url, reutilizar: false) }
      if n.pestanas.count > 1 {
        Divider()
        Button(tr("Mover pestaña a ventana nueva")) { n.separarPestana(indice) }
      }
    }
  }
}

struct SegmentoRuta: View {
  @ObservedObject var n: Navegador
  let url: URL
  let actual: Bool
  let acento: Color
  let segundo: Color
  @State private var encima = false
  @State private var hover = false
  @StateObject private var resorte = ResorteArrastre()

  private var iconoInfo: (simbolo: String, color: Int)? {
    let clave = url.clave
    if url.path == "/" { return ("internaldrive", 0xb2bed1) }
    if Papelera.esPapelera(url) { return ("trash", 0xb2bed1) }
    let grupos: [(Seccion, [Ubicacion])] = [
      (.nube, n.nube), (.red, n.red), (.discos, n.discos), (.favoritos, n.favoritos),
    ]
    for (s, lista) in grupos {
      if let u = lista.first(where: { $0.url.clave == clave }) {
        let sim = n.lateral.simbolo(s, u)
        let col = n.lateral.color(s, u)
        if sim == "folder" { return nil }
        if s == .discos && sim == "internaldrive" && u.expulsable {
          return ("externaldrive", col)
        }
        return (sim, col)
      }
    }
    if url.path == FileManager.default.homeDirectoryForCurrentUser.path {
      return ("house", 0xffb55e)
    }
    return nil
  }

  var body: some View {
    Button(action: {
      if NSEvent.modifierFlags.contains(.command) {
        n.abrirPestana(url, reutilizar: false)
      } else {
        n.ir(url)
      }
    }) {
      HStack(spacing: 5) {
        Group {
          if let info = iconoInfo {
            if info.simbolo == "drive" {
              Image(nsImage: drive).resizable().scaledToFit()
                .overlay(alignment: .bottomTrailing) {
                  Circle().fill(Color(info.color)).frame(width: 7, height: 7).overlay(
                    Circle().stroke(.white, lineWidth: 0.7)
                  ).offset(x: 2, y: 1)
                }
            } else if info.simbolo == "aplicaciones", let img = iconoAplicaciones {
              Image(nsImage: img).resizable().renderingMode(.template).scaledToFit()
                .foregroundStyle(Color(info.color))
            } else {
              Image(systemName: info.simbolo == "aplicaciones" ? "a.square" : info.simbolo)
                .resizable().scaledToFit().foregroundStyle(Color(info.color))
            }
          } else {
            Image(nsImage: iconoCarpeta(n.ajustes.iconoCarpeta, grafito: n.grafito))
              .resizable().scaledToFit()
          }
        }.frame(width: 14, height: 14)
        Text(n.nombre(url)).lineLimit(1)
      }.font(.archivo(13, n.ajustes)).foregroundStyle(actual ? .white : segundo)
        .padding(.horizontal, 5).padding(.vertical, 2)
        .background(
          encima ? acento.opacity(0.18) : hover ? .white.opacity(0.08) : .clear,
          in: RoundedRectangle(cornerRadius: 5)
        )
        .overlay {
          if encima {
            RoundedRectangle(cornerRadius: 5).strokeBorder(acento, lineWidth: 1)
          }
        }
    }
    .onHover { hover = $0 }
    .onDrop(
      of: [.fileURL],
      delegate: SoltarRuta(n: n, destinoURL: url, resorte: resorte, activo: $encima))
    .contextMenu {
      Button(tr("Abrir en otra pestaña")) { n.abrirPestana(url, reutilizar: false) }
      Button(tr("Abrir en ventana nueva")) { n.abrirEnNuevaVentana(url) }
      if !Papelera.esPapelera(url) {
        Button(tr("Abrir carpeta en Terminal")) { n.abrirEnTerminal(url) }
        if let app = DaisyDisk.aplicacion() {
          Button(tr("Abrir en DaisyDisk")) { DaisyDisk.abrir(url, app) }
          if !n.esDisco(url) {
            Button(tr("Abrir el disco completo en DaisyDisk")) { DaisyDisk.abrirDisco(de: url, con: app) }
          }
        }
      }
      Divider()
      Button(tr("Copiar ruta")) { copiarRuta([url]) }
    }
  }
}

struct DivisorColumna: View {
  let columnaIzq: Columna
  let anchoIzq: Double
  let columnaDer: Columna
  let anchoDer: Double
  let anchoNombre: Double
  @ObservedObject var n: Navegador
  @State private var base: (izq: Double, der: Double, nombre: Double)?
  @State private var encima = false
  @State private var arrastrando = false
  @State private var cursorEmpujado = false

  private func actualizarCursor() {
    let activo = encima || arrastrando
    if activo && !cursorEmpujado {
      NSCursor.resizeLeftRight.push()
      cursorEmpujado = true
    } else if !activo && cursorEmpujado {
      NSCursor.pop()
      cursorEmpujado = false
    }
  }

  private func anchoOptimo(para col: Columna) -> Double {
    let fuenteHeader = din(13, ajustes: n.ajustes)
    var maxW = Double(
      (col.titulo as NSString).size(withAttributes: [.font: fuenteHeader]).width + 32)
    let fuenteCelda = din(col == .nombre ? 14 : 13.5, ajustes: n.ajustes)
    let attrs: [NSAttributedString.Key: Any] = [.font: fuenteCelda]
    let vista = n.vista
    for e in n.visibles.prefix(400) {
      let texto: String
      let extra: Double
      switch col {
      case .nombre:
        texto = e.nombre
        extra = e.nube == .ninguno ? 58 : 78
      case .fecha:
        texto = vista.fecha(e.fecha)
        extra = 20
      case .creacion:
        texto = vista.fecha(e.creacion)
        extra = 20
      case .adicion:
        texto = vista.fecha(e.adicion)
        extra = 20
      case .tamano:
        if !e.carpeta && !e.esPaquete {
          texto = legible(Int64(e.bytes))
        } else if let calculado = CalculadorTamanos.compartido.tamanoEnCache(e) {
          texto = legible(calculado)
        } else {
          continue
        }
        extra = 24
      case .clase:
        texto = e.clase
        extra = 38
      case .ubicacion:
        texto = n.ubicacionMostrada(e.url)
        extra = 20
      }
      let w = Double((texto as NSString).size(withAttributes: attrs).width) + extra
      if w > maxW { maxW = w }
    }
    if col == .nombre { return max(170, ceil(maxW)) }
    return max(72, min(340, ceil(maxW)))
  }

  private func autoajustar() {
    let objetivo = columnaIzq == .nombre ? columnaDer : columnaIzq
    n.definirAnchoColumna(objetivo, ancho: anchoOptimo(para: objetivo))
  }

  var body: some View {
    ZStack {
      Rectangle().fill(.white.opacity((encima || arrastrando) ? 0.42 : opacidadBorde(0.12))).frame(
        width: 1, height: 13)
    }
    .frame(width: 9, height: 24)
    .offset(x: 4)
    .contentShape(Rectangle())
    .onHover { dentro in
      encima = dentro
      actualizarCursor()
    }
    .onDisappear {
      encima = false
      arrastrando = false
      actualizarCursor()
    }
    .onTapGesture(count: 2) { autoajustar() }
    .gesture(
      DragGesture(minimumDistance: 2, coordinateSpace: .global)
        .onChanged { v in
          if base == nil {
            base = (anchoIzq, anchoDer, anchoNombre)
            arrastrando = true
            actualizarCursor()
          }
          guard let inicio = base else { return }
          let dx = Double(v.translation.width)
          if columnaIzq == .nombre {
            let maxDer = min(340, inicio.der + max(0, inicio.nombre - 175))
            let nuevoDer = max(72, min(maxDer, (inicio.der - dx).rounded()))
            n.definirAnchoColumna(columnaDer, ancho: nuevoDer)
          } else {
            var nuevoIzq = max(72, min(340, (inicio.izq + dx).rounded()))
            let realDx = nuevoIzq - inicio.izq
            let nuevoDer = max(72, min(340, (inicio.der - realDx).rounded()))
            let exceso = (nuevoIzq + nuevoDer) - (inicio.izq + inicio.der)
            if exceso > 0 {
              let margenNombre = max(0, inicio.nombre - 175)
              if exceso > margenNombre {
                nuevoIzq = max(72, nuevoIzq - (exceso - margenNombre))
              }
            }
            n.definirAnchoColumna(columnaIzq, ancho: nuevoIzq)
            n.definirAnchoColumna(columnaDer, ancho: nuevoDer)
          }
        }
        .onEnded { _ in
          base = nil
          arrastrando = false
          actualizarCursor()
        }
    )
  }
}
