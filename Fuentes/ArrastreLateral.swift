// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Coordenadas de las filas reales, incluidas las que se desplazan con el ScrollView.
struct MarcoLateral: Equatable {
  let fila: FilaLateral
  let rect: CGRect

  static func insercion(_ filas: [MarcoLateral], origen: FilaLateral?, y: CGFloat)
    -> InsercionLateral?
  {
    let seccion = origen?.seccion ?? .favoritos
    let grupos = origen != nil && origen?.ruta == nil
    let candidatas = filas.filter {
      grupos ? $0.fila.ruta == nil : ($0.fila.seccion == seccion && $0.fila.ruta != nil)
    }
    if let siguiente = candidatas.first(where: { y < $0.rect.midY }) {
      return InsercionLateral(destino: siguiente.fila, despues: false, y: siguiente.rect.minY)
    }
    if let ultima = candidatas.last {
      return InsercionLateral(
        destino: ultima.fila, despues: true,
        y: grupos ? (filas.last?.rect.maxY ?? ultima.rect.maxY) : ultima.rect.maxY)
    }
    guard let titulo = filas.first(where: { $0.fila == FilaLateral(seccion) }) else { return nil }
    return InsercionLateral(destino: titulo.fila, despues: true, y: titulo.rect.maxY)
  }
}

struct InsercionLateral: Equatable {
  let destino: FilaLateral
  let despues: Bool
  let y: CGFloat
}

/// Lo que recibe un arrastre externo en la barra: una carpeta (copiar o mover dentro de ella)
/// o una posición en Favoritos (fijar un acceso).
enum DestinoLateral: Equatable {
  case insercion(InsercionLateral)
  case carpeta(MarcoLateral, URL)

  /// En Favoritos, el cuarto superior y el inferior de una fila son para fijar entre filas;
  /// el centro es la carpeta. En las demás secciones toda la fila es la carpeta.
  static func calcular(_ filas: [MarcoLateral], y: CGFloat, carpeta: (FilaLateral) -> URL?)
    -> DestinoLateral?
  {
    guard y >= 32 else { return nil }
    if let marco = filas.first(where: { $0.fila.ruta != nil && y >= $0.rect.minY && y < $0.rect.maxY }),
      let url = carpeta(marco.fila)
    {
      let borde = marco.rect.height * 0.25
      let centro = y >= marco.rect.minY + borde && y < marco.rect.maxY - borde
      if marco.fila.seccion != .favoritos || centro { return .carpeta(marco, url) }
    }
    return MarcoLateral.insercion(filas, origen: nil, y: y).map { .insercion($0) }
  }
}

private struct MarcosLaterales: PreferenceKey {
  static let defaultValue = [MarcoLateral]()
  static func reduce(value: inout [MarcoLateral], nextValue: () -> [MarcoLateral]) {
    value += nextValue()
  }
}

/// Nombres de las secciones: lo único de su línea que las toma para reordenarlas.
private struct NombresLaterales: PreferenceKey {
  static let defaultValue = [CGRect]()
  static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
  func nombreLateral() -> some View {
    background(
      GeometryReader { geo in
        Color.clear.preference(
          key: NombresLaterales.self, value: [geo.frame(in: .named("barraLateral"))])
      })
  }
  func marcoLateral(_ fila: FilaLateral) -> some View {
    background(
      GeometryReader { geo in
        Color.clear.preference(
          key: MarcosLaterales.self,
          value: [
            MarcoLateral(fila: fila, rect: geo.frame(in: .named("barraLateral")))
          ])
      })
  }
}

extension Navegador {
  func guardarFavoritos() {
    prefs.valores.set(favoritos.map { $0.url.path }, forKey: "favoritos")
    prefs.valores.set(
      favoritos.filter(\.esArchivo).map { $0.url.clave }, forKey: "favoritos.archivos")
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }

  func insertarFavoritos(_ elementos: [Ubicacion], en posicion: InsercionLateral) {
    guard posicion.destino.seccion == .favoritos else { return }
    var vistos = Set<String>()
    let bloque = elementos.compactMap { item -> Ubicacion? in
      guard item.url.isFileURL, vistos.insert(item.url.clave).inserted else { return nil }
      return favoritos.first { $0.url.clave == item.url.clave } ?? item
    }
    guard !bloque.isEmpty else { return }
    let limite =
      favoritos.firstIndex { $0.url.clave == posicion.destino.ruta }
      .map { $0 + (posicion.despues ? 1 : 0) } ?? favoritos.count
    let restantes = { (u: Ubicacion) in !vistos.contains(u.url.clave) }
    favoritos =
      favoritos.prefix(limite).filter(restantes) + bloque
      + favoritos.dropFirst(limite).filter(restantes)
    guardarFavoritos()
  }

  /// Carpeta real de una fila de la barra que puede recibir archivos; nil para archivos fijados,
  /// servidores desconectados y títulos de sección.
  func carpetaLateral(_ fila: FilaLateral) -> URL? {
    guard let ruta = fila.ruta,
      let u = filas(fila.seccion).first(where: { $0.url.clave == ruta }),
      !u.esArchivo, !u.desconectado
    else { return nil }
    return u.url
  }

  static func acceso(_ url: URL) -> Ubicacion {
    let archivo = Entrada.carpetaYFoco(url).1 != nil
    return Ubicacion(
      url: URL(fileURLWithPath: url.path, isDirectory: !archivo),
      nombre: url.titulo, simbolo: archivo ? "doc" : "folder", color: 0xffb452, esArchivo: archivo)
  }

  func soltarFila(_ fila: FilaLateral, fuera: Bool, en posicion: InsercionLateral?) {
    if fuera {
      guard fila.seccion == .favoritos, let ruta = fila.ruta,
        let item = favoritos.first(where: { $0.url.clave == ruta })
      else { return }
      favorito(item.url)
    } else if let posicion {
      mover(fila, posicion.destino, despues: posicion.despues)
    }
  }
}

/// Ficha flotante que acompaña al cursor al arrastrar una fila o sección de la barra lateral,
/// y muestra el cursor de eliminación de macOS al sacar un favorito fuera de la barra.
private final class FantasmaLateral {
  private var panel: NSPanel?
  private var cursorActivo = false
  private var ultimoFuera: Bool?
  private var ultimaClave: String?

  func actualizar(fila: FilaLateral, fuera: Bool, en n: Navegador) {
    guard NSApp.activationPolicy() == .regular else { return }
    let quitar = fuera && fila.seccion == .favoritos && fila.ruta != nil
    if ultimaClave != fila.clave || ultimoFuera != quitar || panel == nil {
      ultimaClave = fila.clave
      ultimoFuera = quitar
      let vista = VistaFantasmaLateral(fila: fila, quitar: quitar, n: n)
      let host = NSHostingView(rootView: vista)
      let tam = host.fittingSize
      let p: NSPanel
      if let existente = panel {
        p = existente
      } else {
        p = NSPanel(
          contentRect: NSRect(origin: .zero, size: tam),
          styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .floating
        p.collectionBehavior = [.transient, .ignoresCycle]
        panel = p
      }
      p.contentView = host
      p.setContentSize(tam)
      p.orderFront(nil)
    }
    if let p = panel {
      let raton = NSEvent.mouseLocation
      p.setFrameOrigin(
        NSPoint(x: raton.x - p.frame.width * 0.35, y: raton.y - p.frame.height / 2))
    }
    if quitar {
      if !cursorActivo {
        NSCursor.disappearingItem.push()
        cursorActivo = true
      } else {
        NSCursor.disappearingItem.set()
      }
    } else if cursorActivo {
      NSCursor.pop()
      cursorActivo = false
    }
  }

  func desvanecer() {
    if cursorActivo {
      NSCursor.pop()
      cursorActivo = false
    }
    guard let p = panel else {
      ultimaClave = nil
      ultimoFuera = nil
      return
    }
    panel = nil
    ultimaClave = nil
    ultimoFuera = nil
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      p.orderOut(nil)
      return
    }
    let destino = p.frame.insetBy(dx: p.frame.width * 0.18, dy: p.frame.height * 0.18)
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = 0.16
      ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
      p.animator().alphaValue = 0
      p.animator().setFrame(destino, display: true)
    }, completionHandler: {
      p.orderOut(nil)
    })
  }

  func ocultar() {
    if cursorActivo {
      NSCursor.pop()
      cursorActivo = false
    }
    panel?.orderOut(nil)
    panel = nil
    ultimaClave = nil
    ultimoFuera = nil
  }

  deinit { ocultar() }
}

private struct VistaFantasmaLateral: View {
  let fila: FilaLateral
  let quitar: Bool
  let n: Navegador

  var body: some View {
    let u = fila.ruta.flatMap { ruta in n.filas(fila.seccion).first { $0.url.clave == ruta } }
    let nombreLargo = n.lateral.nombre(fila.seccion, u)
    let nombre =
      nombreLargo.count > 26 ? String(nombreLargo.prefix(24)) + "…" : nombreLargo
    let fondo = Color(nsColor: Colores(grafito: n.grafito).fondo).opacity(0.92)
    return HStack(spacing: 7) {
      if let u {
        SimboloLateral(
          simbolo: n.lateral.simbolo(fila.seccion, u),
          color: n.lateral.color(fila.seccion, u), lado: 15)
      }
      Text(nombre)
        .font(.archivo(13, n.ajustes, peso: u == nil ? .semibold : .medium))
        .foregroundStyle(.white)
        .fixedSize()
      if quitar {
        Image(systemName: "xmark.circle.fill")
          .font(.system(size: 13))
          .foregroundStyle(Color(0xff6b63))
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(fondo, in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(quitar ? Color(0xff6b63).opacity(0.85) : .white.opacity(0.18), lineWidth: 1.2)
    )
    .opacity(quitar ? 0.85 : 0.96)
    .environment(\.colorScheme, .dark)
  }
}

private struct RecibirFavoritos: DropDelegate {
  let n: Navegador
  let marcos: [MarcoLateral]
  let resorte: ResorteArrastre
  @Binding var posicion: DestinoLateral?

  func validateDrop(info: DropInfo) -> Bool {
    info.hasItemsConforming(to: [.fileURL]) && !marcos.isEmpty
  }
  func dropEntered(info: DropInfo) { actualizar(info) }
  func dropUpdated(info: DropInfo) -> DropProposal? {
    switch actualizar(info) {
    case .carpeta(_, let url)?: return n.propuestaSoltar(en: url)
    case .insercion?: return DropProposal(operation: .copy)
    case nil: return DropProposal(operation: .forbidden)
    }
  }
  func dropExited(info: DropInfo) {
    posicion = nil
    resorte.cancelar()
  }
  @discardableResult private func actualizar(_ info: DropInfo) -> DestinoLateral? {
    let nuevo = destino(info)
    if nuevo != posicion {
      resorte.cancelar()
      if case .carpeta(_, let url)? = nuevo {
        // Carpeta con resorte: al mantener el arrastre encima, se abre en el panel.
        resorte.programar(retraso: 0.9) { [n] in
          if n.url.clave != url.clave { n.ir(url) }
        }
      }
      posicion = nuevo
    }
    return nuevo
  }
  private func destino(_ info: DropInfo) -> DestinoLateral? {
    DestinoLateral.calcular(marcos, y: info.location.y, carpeta: n.carpetaLateral)
  }
  func performDrop(info: DropInfo) -> Bool {
    posicion = nil
    resorte.cancelar()
    guard let lugar = destino(info) else { return false }
    let items = info.itemProviders(for: [.fileURL])
    guard !items.isEmpty else { return false }
    let teclas = NSEvent.modifierFlags
    extraerURLs(items) { urls in
      switch lugar {
      case .carpeta(_, let url):
        n.soltar(
          urls, en: url, copiar: teclas.contains(.option), mover: teclas.contains(.command))
      case .insercion(let posicion):
        DispatchQueue.global(qos: .userInitiated).async {
          let accesos = urls.map(Navegador.acceso)
          DispatchQueue.main.async { n.insertarFavoritos(accesos, en: posicion) }
        }
      }
    }
    return true
  }
}

struct ArrastreLateral: ViewModifier {
  let n: Navegador
  let acento: Color
  @State private var marcos = [MarcoLateral]()
  @State private var nombres = [CGRect]()
  @State private var externa: DestinoLateral?
  @StateObject private var resorte = ResorteArrastre()
  @GestureState private var gesto: DragGesture.Value?
  @State private var cancelado = false
  @State private var monitor: Any?
  @State private var fantasma = FantasmaLateral()

  private func origen(_ valor: DragGesture.Value) -> MarcoLateral? {
    guard valor.startLocation.y >= 32 else { return nil }
    return marcos.first {
      $0.rect.contains(valor.startLocation)
        && ($0.fila.ruta != nil || nombres.contains { $0.contains(valor.startLocation) })
    }
  }

  /// Margen de 14 pt alrededor de la barra para que un pequeño desvío al reordenar no quite el favorito.
  private func estaFuera(_ punto: CGPoint, en limites: CGRect) -> Bool {
    !limites.insetBy(dx: -14, dy: -14).contains(punto)
  }

  func body(content: Content) -> some View {
    content
      .coordinateSpace(name: "barraLateral")
      .onPreferenceChange(MarcosLaterales.self) {
        marcos = $0.sorted { $0.rect.minY < $1.rect.minY }
      }
      .onPreferenceChange(NombresLaterales.self) { nombres = $0 }
      .contentShape(Rectangle())
      .overlay(
        GeometryReader { geo in
          let limites = CGRect(origin: .zero, size: geo.size)
          let origen = gesto.flatMap(self.origen)
          let fuera = gesto.map { estaFuera($0.location, en: limites) } ?? false
          let interna = gesto.flatMap { valor in
            origen.flatMap {
              MarcoLateral.insercion(marcos, origen: $0.fila, y: valor.location.y)
            }
          }
          let destino: InsercionLateral? = {
            if let interna { return interna }
            if case .insercion(let i)? = externa { return i }
            return nil
          }()
          if gesto == nil, case .carpeta(let marco, _)? = externa {
            RoundedRectangle(cornerRadius: 7).fill(acento.opacity(0.16))
              .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(acento, lineWidth: 1.5))
              .frame(width: marco.rect.width, height: marco.rect.height)
              .position(x: marco.rect.midX, y: marco.rect.midY)
          }
          if !cancelado, let origen {
            RoundedRectangle(cornerRadius: 7)
              .fill(Color.black.opacity(0.28))
              .overlay(
                RoundedRectangle(cornerRadius: 7).strokeBorder(
                  fuera && origen.fila.seccion == .favoritos && origen.fila.ruta != nil
                    ? Color(0xff6b63).opacity(0.85) : .white.opacity(0.14),
                  style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
              )
              .frame(width: origen.rect.width, height: origen.rect.height)
              .position(x: origen.rect.midX, y: origen.rect.midY)
          }
          if !cancelado, !fuera, let destino {
            Capsule().fill(acento)
              .frame(width: max(1, geo.size.width - 16), height: 2)
              .position(x: geo.size.width / 2, y: min(geo.size.height - 2, max(34, destino.y)))
          }
        }.allowsHitTesting(false)
      )
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: {
        tamano = $0
      }
      .highPriorityGesture(
        DragGesture(minimumDistance: 5, coordinateSpace: .named("barraLateral"))
          .updating($gesto) { valor, estado, _ in estado = valor }
          .onChanged { valor in
            guard !cancelado, tamano != .zero, let fila = origen(valor)?.fila else {
              fantasma.ocultar()
              return
            }
            let fuera = estaFuera(valor.location, en: CGRect(origin: .zero, size: tamano))
            fantasma.actualizar(fila: fila, fuera: fuera, en: n)
          }
          .onEnded { valor in
            guard !cancelado, tamano != .zero, let fila = origen(valor)?.fila else {
              fantasma.ocultar()
              return
            }
            let fuera = estaFuera(valor.location, en: CGRect(origin: .zero, size: tamano))
            let destino = MarcoLateral.insercion(marcos, origen: fila, y: valor.location.y)
            if fuera && fila.seccion == .favoritos && fila.ruta != nil {
              fantasma.desvanecer()
              if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                n.soltarFila(fila, fuera: true, en: nil)
              } else {
                withAnimation(.easeOut(duration: 0.18)) {
                  n.soltarFila(fila, fuera: true, en: nil)
                }
              }
            } else {
              fantasma.ocultar()
              n.soltarFila(fila, fuera: fuera, en: destino)
            }
          }
      )
      .onChange(of: gesto != nil) { _, activo in
        if activo {
          monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { evento in
            if evento.keyCode == 53 {
              cancelado = true
              fantasma.ocultar()
              return nil
            }
            return evento
          }
        } else {
          terminar()
        }
      }
      .onDisappear { terminar() }
      .onDrop(of: [.fileURL], delegate: RecibirFavoritos(n: n, marcos: marcos, resorte: resorte, posicion: $externa))
  }

  @State private var tamano = CGSize.zero
  private func terminar() {
    fantasma.ocultar()
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    cancelado = false
  }
}
