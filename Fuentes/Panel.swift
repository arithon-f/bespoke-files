// SPDX-License-Identifier: MIT
import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

extension NSColor {
  convenience init(rgb: Int) {
    self.init(
      srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  /// Contraste WCAG entre dos colores opacos, de 1 a 21.
  func contraste(con otro: NSColor) -> CGFloat {
    func luminancia(_ color: NSColor) -> CGFloat {
      guard let c = color.usingColorSpace(.sRGB) else { return 0 }
      func lineal(_ v: CGFloat) -> CGFloat {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * lineal(c.redComponent) + 0.7152 * lineal(c.greenComponent)
        + 0.0722 * lineal(c.blueComponent)
    }
    let a = luminancia(self), b = luminancia(otro)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }
}
struct Colores {
  let grafito: Bool
  var acentoPersonalizado: Int? = nil
  var fondo: NSColor { NSColor(rgb: grafito ? 0x1e1e1e : 0x1b1d22) }
  var alterna: NSColor { NSColor(rgb: grafito ? 0x282829 : 0x23262d) }
  var acento: NSColor {
    if let rgb = acentoPersonalizado { return NSColor(rgb: rgb) }
    return NSColor(rgb: grafito ? 0x50a7ff : 0xffb65b)
  }
  /// El acento como color de texto: aclarado lo justo para leerse sobre la pestaña activa.
  var acentoTexto: NSColor {
    let pestana = fondo.blended(withFraction: 0.08, of: .white) ?? fondo
    return Self.hasta(4.5, contra: pestana, desde: 0) { acento.blended(withFraction: $0, of: .white) }
      ?? acento
  }
  /// Primera mezcla, de a pasos cortos, que alcanza el contraste pedido.
  private static func hasta(
    _ minimo: CGFloat, contra otro: NSColor, desde: CGFloat, _ mezcla: (CGFloat) -> NSColor?
  ) -> NSColor? {
    stride(from: desde, through: 1, by: 0.04).lazy.compactMap(mezcla)
      .first { $0.contraste(con: otro) >= minimo }
  }
  var elegido: NSColor {
    if let rgb = acentoPersonalizado {
      // Un acento claro se oscurece más, para que el nombre en blanco se lea.
      return Self.hasta(4.5, contra: .white, desde: 0.56) {
        NSColor(rgb: rgb).blended(withFraction: $0, of: fondo)
      } ?? fondo
    }
    return NSColor(rgb: grafito ? 0x075dc9 : 0x72451e)
  }
  var secundario: NSColor { NSColor(rgb: grafito ? 0xc1c1c4 : 0xb6bbc6) }
}
private var carpetasCargadas = [String: NSImage]()
// Dibujo de carpeta del estilo elegido en Ajustes, en la variante de la paleta. Solo desde el hilo principal.
func iconoCarpeta(_ estilo: IconoCarpeta, grafito: Bool) -> NSImage {
  let nombre = "Carpeta-\(estilo.rawValue)-\(grafito ? "grafito" : "tinta")"
  if let im = carpetasCargadas[nombre] { return im }
  let im =
    NSImage(
      contentsOf: Bundle.main.url(forResource: nombre, withExtension: "svg")
        ?? URL(fileURLWithPath: "Recursos/\(nombre).svg")) ?? NSWorkspace.shared.icon(for: .folder)
  carpetasCargadas[nombre] = im
  return im
}
func din(_ size: CGFloat, ajustes: AjustesApp = AjustesApp()) -> NSFont {
  let ajustado = max(10, size + CGFloat(ajustes.tamanoLetra - 14))
  return ajustes.tipografia.nsFont(ajustado)
}

struct Tabla {
  let ancho: CGFloat
  let activas: [Columna]
  private let medidas: [Columna: CGFloat]
  private let inicios: [Columna: CGFloat]

  static func anchoBase(_ c: Columna, letra: Double = 14) -> CGFloat {
    let escala = CGFloat(max(1, letra / 14))
    switch c {
    case .nombre: return 220 * escala
    case .fecha, .creacion, .adicion: return 152 * escala
    case .tamano: return 92 * escala
    case .clase: return 124 * escala
    case .ubicacion: return 210 * escala
    }
  }

  init(
    ancho: CGFloat,
    visibles: [Columna] = [.fecha, .tamano, .clase],
    anchos: [String: Double] = [:],
    letra: Double = 14
  ) {
    self.ancho = ancho
    let ordenadas = ([.ubicacion] + Columna.opcionales).filter { visibles.contains($0) }
    var elegidas = [Columna]()
    var usado: CGFloat = 0
    let minNombre: CGFloat = 170
    var dict = [Columna: CGFloat]()
    for col in ordenadas {
      let w = CGFloat(anchos[col.rawValue] ?? Double(Self.anchoBase(col, letra: letra)))
      if ancho - (usado + w) >= minNombre || elegidas.isEmpty && ancho >= 320 {
        elegidas.append(col)
        dict[col] = w
        usado += w
      }
    }
    let wNombre = max(120, ancho - usado)
    dict[.nombre] = wNombre
    let todas = [.nombre] + elegidas
    var pos = [Columna: CGFloat]()
    var x: CGFloat = 0
    for col in todas {
      pos[col] = x
      x += dict[col] ?? 0
    }
    activas = todas
    medidas = dict
    inicios = pos
  }

  func medida(_ c: Columna) -> CGFloat { medidas[c] ?? 0 }
  func inicio(_ c: Columna) -> CGFloat { inicios[c] ?? 0 }
}
extension Navegador {
  func tabla(_ ancho: CGFloat) -> Tabla {
    Tabla(
      ancho: ancho, visibles: (muestraUbicacion ? [.ubicacion] : []) + vista.columnasVisibles,
      anchos: anchosColumna,
      letra: ajustes.tamanoLetra)
  }
}
struct ArchivosView: NSViewRepresentable {
  @ObservedObject var nav: Navegador
  func makeNSView(context: Context) -> Desplazable {
    let scroll = Desplazable()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.drawsBackground = false
    scroll.contentView.drawsBackground = false
    let panel = Panel(nav)
    scroll.documentView = panel
    nav.panel = panel
    return scroll
  }
  func updateNSView(_ scroll: Desplazable, context: Context) {
    guard let p = scroll.documentView as? Panel else { return }
    p.ajustar(scroll.contentSize)
    p.needsDisplay = true
    if !nav.esperando && !(nav.permiteDesplegar && nav.despliegues.cargando) {
      if let offset = nav.desplazamiento {
        nav.desplazamiento = nil
        p.scroll(NSPoint(x: 0, y: max(0, min(offset, p.frame.height - scroll.contentSize.height))))
      }
      if let u = nav.objetivo {
        nav.objetivo = nil
        if let i = nav.visibles.firstIndex(where: { $0.url.clave == u.clave }) { p.desplazar(i) }
      }
    }
  }
}
final class Desplazable: NSScrollView {
  // AppKit repone el estilo del sistema cuando cambia la preferencia; una barra fija angostaría las
  // filas y las correría de sus encabezados.
  override var scrollerStyle: NSScroller.Style {
    get { .overlay }
    set { super.scrollerStyle = .overlay }
  }
  override var mouseDownCanMoveWindow: Bool { false }
  override func tile() {
    super.tile()
    (documentView as? Panel)?.ajustar(contentSize)
  }
}

func mismoVolumen(_ a: URL, _ b: URL) -> Bool {
  let idA = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
  let idB = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
  guard let idA, let idB else { return false }
  return idA.isEqual(idB)
}

final class EtiquetaIcono: NSObject {
  let texto: String
  let cortado: Bool
  let ancho: CGFloat
  let alto: CGFloat
  init(texto: String, cortado: Bool, ancho: CGFloat, alto: CGFloat) {
    self.texto = texto
    self.cortado = cortado
    self.ancho = ancho
    self.alto = alto
  }
}

final class Panel: NSView, NSDraggingSource, QLPreviewPanelDataSource, QLPreviewPanelDelegate,
  NSTextFieldDelegate
{
  let n: Navegador
  var ancho: CGFloat { bounds.width }
  var ladoIcono: CGFloat { CGFloat(n.vista.tamanoIcono) }
  var pasoColumnaIcono: CGFloat { max(92 * max(1, CGFloat(n.ajustes.tamanoLetra) / 14), ladoIcono + 44) }
  var cols: Int { n.vista.iconos ? max(1, Int((ancho - 12) / pasoColumnaIcono)) : 1 }
  var paso: CGFloat { n.vista.iconos ? ladoIcono + 56 : CGFloat(n.vista.alturaFila) }
  var base: CGFloat { n.vista.iconos ? 9 : 4 }
  var celda: CGFloat { max(1, (ancho - 12) / CGFloat(cols)) }
  private let cache = NSCache<NSString, NSImage>()
  private let cachePropios = NSCache<NSString, NSImage>()
  private let cacheEtiquetas = NSCache<NSString, EtiquetaIcono>()
  private let colaIconos = DispatchQueue(label: "com.arithon.archivos.iconos", qos: .userInitiated)
  // Aparte, para que un NAS que no responde no deje sin íconos a las carpetas locales.
  private let colaIconosRemotos = DispatchQueue(
    label: "com.arithon.archivos.iconos.remotos", qos: .userInitiated)
  /// Costura para las pruebas: hace de NAS que no responde.
  static var leerIcono: (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }
  private var iconosEnCurso = Set<String>()
  private var revisionPropios = 0
  private var ultimaCarpeta: String?
  private var observadoresVentana = [NSObjectProtocol]()
  private let colaPromesas: OperationQueue = {
    let q = OperationQueue()
    q.name = "com.arithon.archivos.promesas"
    q.maxConcurrentOperationCount = 1
    return q
  }()
  private var arrastre = ArrastreArchivos([])
  private var tienePromesas = false
  private var promesasRecibidas = [URL]()
  private var erroresPromesas = [String]()
  private var avisoPromesas: DispatchWorkItem?
  private var temporizadorPrimavera: Timer?
  private var carpetaPrimavera: Int?
  // El ancla de ⇧ y el cursor se guardan con la clave del elemento para sobrevivir a las recargas.
  private var anclaGuardada: (Int, String)?
  private var cursorGuardado: (Int, String)?
  private var ancla: Int? {
    get { resolver(anclaGuardada) }
    set { anclaGuardada = recordar(newValue) }
  }
  private var cursor: Int? {
    get { resolver(cursorGuardado) }
    set { cursorGuardado = recordar(newValue) }
  }
  private func recordar(_ i: Int?) -> (Int, String)? {
    guard let i, n.visibles.indices.contains(i) else { return nil }
    return (i, n.visibles[i].url.clave)
  }
  private func resolver(_ g: (Int, String)?) -> Int? {
    guard let (i, k) = g else { return nil }
    if n.visibles.indices.contains(i), n.visibles[i].url.clave == k { return i }
    return n.visibles.firstIndex { $0.url.clave == k }
  }
  private var clicActivador: TimeInterval?
  private var clicDiferido: Timer?
  private var recuadroDesdeFila = false
  private var renombrarAlSoltar: URL?
  private var accesibles = [String: ElementoArchivo]()
  private var listaAccesible = [ElementoArchivo]()
  private var revisionAccesible = -1
  private var observadorPantalla: NSObjectProtocol?
  private var ultimaRevision = -1
  private var zona: NSTrackingArea?
  private var encima: Int? { didSet { if encima != oldValue { needsDisplay = true } } }
  private var pulsado: Int?
  private var inicio = NSPoint.zero
  private var recuadro: NSRect?
  private var seleccionBase = Set<URL>()
  private var soltar: Int?
  private var termino = "", ultimo = TimeInterval.zero
  private var previews = [URL]()
  private(set) var editorRenombre: NSTextField?
  private var urlRenombre: URL?
  private var cancelandoRenombre = false
  // Solo para pruebas: fijan lo que en uso real viene del sistema y del teclado.
  var movimientoReducidoFijo: Bool?
  var contrasteFijo: Bool?
  var modificadoresFijos: NSEvent.ModifierFlags?
  private var movimientoReducido: Bool {
    movimientoReducidoFijo ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
  private var contrasteAumentado: Bool {
    contrasteFijo ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
  }
  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool {
    needsDisplay = true
    return super.becomeFirstResponder()
  }
  override func resignFirstResponder() -> Bool {
    needsDisplay = true
    return super.resignFirstResponder()
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    clicActivador = event?.timestamp
    return true
  }
  override var isFlipped: Bool { true }
  init(_ nav: Navegador) {
    n = nav
    super.init(frame: .zero)
    cache.countLimit = 512
    cachePropios.countLimit = 128
    cacheEtiquetas.countLimit = 2000
    ultimaCarpeta = nav.url.clave
    var tipos: [NSPasteboard.PasteboardType] = [.fileURL]
    tipos.append(
      contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map {
        NSPasteboard.PasteboardType($0)
      })
    registerForDraggedTypes(tipos)
    setAccessibilityLabel(tr("Archivos de la carpeta"))
    observadorPantalla = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
      queue: .main
    ) { [weak self] _ in self?.needsDisplay = true }
  }
  required init?(coder: NSCoder) { fatalError() }
  deinit {
    observadoresVentana.forEach { NotificationCenter.default.removeObserver($0) }
    if let observadorPantalla { NSWorkspace.shared.notificationCenter.removeObserver(observadorPantalla) }
    cancelarTemporizadorPrimavera()
    clicDiferido?.invalidate()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    observadoresVentana.forEach { NotificationCenter.default.removeObserver($0) }
    observadoresVentana.removeAll()
    guard let w = window else { return }
    let centro = NotificationCenter.default
    for nombre in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      observadoresVentana.append(
        centro.addObserver(forName: nombre, object: w, queue: .main) { [weak self] _ in
          self?.needsDisplay = true
        })
    }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let zona { removeTrackingArea(zona) }
    let nueva = NSTrackingArea(
      rect: .zero,
      options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
      owner: self, userInfo: nil)
    addTrackingArea(nueva)
    zona = nueva
  }
  override func mouseMoved(with event: NSEvent) {
    let idx = elemento(en: convert(event.locationInWindow, from: nil))
    encima = idx
    actualizarTooltip(para: idx)
  }
  override func mouseExited(with event: NSEvent) {
    encima = nil
    if toolTip != nil { toolTip = nil }
  }
  private func alturaEtiquetaIcono(_ fuente: NSFont) -> CGFloat {
    ceil(fuente.ascender - fuente.descender + fuente.leading) * 2 + 4
  }
  /// Nombre en dos líneas para la cuadrícula. Si no cabe se acorta por el medio, como en la lista, para
  /// que se vean el final y la extensión. Lo usan el dibujo, los clics y la ayuda.
  func etiqueta(_ i: Int) -> EtiquetaIcono {
    var nombre = n.visibles[i].nombre
    let ancho = celda
    let fuente = din(13, ajustes: n.ajustes)
    let clave = "\(fuente.fontName)|\(fuente.pointSize)|\(ancho)|\(nombre)" as NSString
    if let guardada = cacheEtiquetas.object(forKey: clave) { return guardada }
    let estilo = NSMutableParagraphStyle()
    estilo.lineBreakMode = .byWordWrapping
    estilo.alignment = .center
    func medir(_ s: String) -> NSSize {
      (s as NSString).boundingRect(
        with: NSSize(width: max(1, ancho - 13), height: 1000), options: .usesLineFragmentOrigin,
        attributes: [.font: fuente, .paragraphStyle: estilo]
      ).size
    }
    // Una palabra más ancha que la celda se parte antes de la extensión, no dentro de ella.
    if let punto = nombre.lastIndex(of: "."), punto > nombre.startIndex,
      anchoTexto(String(nombre.split(separator: " ").last ?? ""), fuente) > ancho - 13
    {
      nombre.insert("\u{200B}", at: punto)
    }
    let maximo = alturaEtiquetaIcono(fuente)
    var texto = nombre
    var medida = medir(nombre)
    let cortado = ceil(medida.height) > maximo
    if cortado {
      func corto(_ letras: Int) -> String {
        nombre.prefix(letras - letras / 2) + "…" + nombre.suffix(letras / 2)
      }
      var cabe = 1, sobra = nombre.count
      while sobra - cabe > 1 {
        let medio = (cabe + sobra) / 2
        if ceil(medir(corto(medio)).height) <= maximo { cabe = medio } else { sobra = medio }
      }
      texto = corto(cabe)
      medida = medir(texto)
    }
    let nueva = EtiquetaIcono(
      texto: texto, cortado: cortado,
      ancho: cortado ? ancho - 4 : min(ancho - 4, ceil(medida.width) + 10),
      alto: min(maximo, ceil(medida.height) + 1))
    cacheEtiquetas.setObject(nueva, forKey: clave)
    return nueva
  }
  private func descripcionNube(_ estado: EstadoNube) -> String? {
    switch estado {
    case .ninguno: return nil
    case .enNube: return tr("Solo en la nube")
    case .descargando: return tr("Descargando…")
    case .subiendo: return tr("Subiendo…")
    case .conflicto: return tr("Conflicto de sincronización")
    case .descargado: return tr("Descargado")
    }
  }
  private func actualizarTooltip(para idx: Int?) {
    guard let i = idx, n.visibles.indices.contains(i) else {
      if toolTip != nil { toolTip = nil }
      return
    }
    let e = n.visibles[i]
    let truncado: Bool
    if n.vista.iconos {
      truncado = etiqueta(i).cortado
    } else {
      let t = n.tabla(ancho)
      let disp = max(1, t.medida(.nombre) - sangria(i, t) - (e.nube != .ninguno ? 78 : 56))
      let fuente = din(14, ajustes: n.ajustes)
      truncado = (e.nombre as NSString).size(withAttributes: [.font: fuente]).width > disp
    }
    let nubeDesc = descripcionNube(e.nube)
    let tip: String?
    if truncado {
      tip = nubeDesc.map { "\(e.nombre) · \($0)" } ?? e.nombre
    } else {
      tip = nubeDesc
    }
    if toolTip != tip { toolTip = tip }
  }
  func ajustar(_ size: NSSize) {
    let claveCarpeta = n.url.clave
    if ultimaCarpeta != claveCarpeta {
      ultimaCarpeta = claveCarpeta
      Miniaturas.compartido.cancelarPendientes(de: n)
      cancelarTemporizadorPrimavera()
    }
    if ultimaRevision != n.revision {
      ultimaRevision = n.revision
      revisionPropios &+= 1
      cachePropios.removeAllObjects()
      // Ancla y cursor siguen a su elemento mientras siga seleccionado; una selección hecha fuera
      // de la lista (pegar, Mostrar original) manda sobre ellos.
      if let a = ancla, !n.seleccion.contains(n.visibles[a].url) { ancla = nil }
      if let c = cursor, !n.seleccion.contains(n.visibles[c].url) { cursor = nil }
      if !accesibles.isEmpty { NSAccessibility.post(element: self, notification: .rowCountChanged) }
      soltar = nil
      encima = nil
      if toolTip != nil { toolTip = nil }
    }
    let columnas = n.vista.iconos ? max(1, Int((size.width - 12) / pasoColumnaIcono)) : 1
    let filas = (n.visibles.count + columnas - 1) / columnas
    let h = max(size.height, CGFloat(filas) * paso + base * 2)
    if frame.size != NSSize(width: size.width, height: h) {
      setFrameSize(NSSize(width: size.width, height: h))
    }
    if let u = urlRenombre, let campo = editorRenombre {
      if let idx = n.visibles.firstIndex(where: { $0.url.clave == u.clave }) {
        campo.frame = marcoRenombre(para: idx)
      } else {
        cancelarRenombre()
      }
    }
  }
  func caja(_ i: Int) -> NSRect {
    NSRect(
      x: 6 + CGFloat(i % cols) * celda, y: base + CGFloat(i / cols) * paso, width: celda,
      height: paso)
  }
  func bajo(_ p: NSPoint) -> Int? {
    guard p.y >= base, p.x >= 6, p.x < ancho - 6 else { return nil }
    let i = Int((p.y - base) / paso) * cols + Int((p.x - 6) / celda)
    return n.visibles.indices.contains(i) ? i : nil
  }
  // En la cuadrícula el elemento es su ícono y su etiqueta, con las mismas medidas que dibuja `draw`.
  func marcoIcono(_ i: Int) -> NSRect {
    let r = caja(i)
    return NSRect(x: r.midX - ladoIcono / 2, y: r.minY, width: ladoIcono, height: ladoIcono)
      .insetBy(dx: -2, dy: -1)
  }
  func marcoEtiqueta(_ i: Int) -> NSRect {
    let r = caja(i)
    let e = etiqueta(i)
    return NSRect(
      x: r.midX - e.ancho / 2, y: r.minY + ladoIcono + 4, width: e.ancho, height: e.alto + 2)
  }
  // Elemento bajo el punto: en la lista, la fila entera; en la cuadrícula, ícono, etiqueta y el
  // pequeño espacio entre ambos para que arrastrar una carpeta no abra un recuadro por error.
  func elemento(en p: NSPoint) -> Int? {
    guard let i = bajo(p) else { return nil }
    if !n.vista.iconos { return i }
    let ico = marcoIcono(i)
    if ico.contains(p) { return i }
    let etq = marcoEtiqueta(i)
    if etq.contains(p) { return i }
    let puente = NSRect(
      x: min(ico.minX, etq.minX), y: ico.maxY,
      width: max(ico.maxX, etq.maxX) - min(ico.minX, etq.minX),
      height: max(0, etq.minY - ico.maxY))
    return puente.contains(p) ? i : nil
  }
  private func anchoTexto(_ s: String, _ fuente: NSFont) -> CGFloat {
    ceil((s as NSString).size(withAttributes: [.font: fuente]).width)
  }
  private func tamanoMostrado(_ e: Entrada, solicitar: Bool) -> String? {
    if !e.carpeta && !e.esPaquete { return legible(Int64(e.bytes)) }
    guard e.esPaquete || (e.carpeta && n.vista.calcularTamanos) else { return nil }
    let bytes: Int64?
    if solicitar {
      bytes = CalculadorTamanos.compartido.tamano(para: e, dueno: n) { [weak self] in
        self?.n.notificarTamanoCalculado()
      }
    } else {
      bytes = CalculadorTamanos.compartido.tamanoEnCache(e)
    }
    return bytes.map(legible)
  }
  private func textoColumna(_ e: Entrada, _ col: Columna, ahora: Date) -> String? {
    switch col {
    case .nombre: return e.nombre
    case .fecha: return n.vista.fecha(e.fecha, ahora: ahora)
    case .creacion:
      return n.vista.fecha(e.creacion, ahora: ahora)
    case .adicion:
      return n.vista.fecha(e.adicion, ahora: ahora)
    case .tamano: return tamanoMostrado(e, solicitar: false)
    case .clase: return e.clase
    case .ubicacion: return n.ubicacionMostrada(e.url)
    }
  }
  private func sangria(_ i: Int, _ t: Tabla) -> CGFloat {
    let nivel = n.despliegues.nivel(i)
    return min(CGFloat(nivel) * 16, max(0, t.medida(.nombre) - 130))
  }
  func marcoDespliegue(_ i: Int, _ t: Tabla) -> NSRect {
    NSRect(x: 6 + sangria(i, t), y: caja(i).minY, width: 16, height: paso)
  }
  private func dibujarDespliegue(_ i: Int, _ t: Tabla, _ color: NSColor) {
    let rect = marcoDespliegue(i, t)
    let url = n.visibles[i].url
    let trazo = NSBezierPath()
    let abierto = n.despliegues.abierta(url)
    let cargando = n.despliegues.leyendo(url)
    let angulo = cargando ? CGFloat.pi / 4 : (abierto ? CGFloat.pi / 2 : 0)
    func punto(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
      NSPoint(x: rect.midX + x * cos(angulo) - y * sin(angulo),
              y: rect.midY + x * sin(angulo) + y * cos(angulo))
    }
    trazo.move(to: punto(-1.7, -3.3))
    trazo.line(to: punto(1.7, 0))
    trazo.line(to: punto(-1.7, 3.3))
    trazo.lineWidth = 1.6
    trazo.lineJoinStyle = .round
    trazo.lineCapStyle = .round
    color.setStroke()
    trazo.stroke()
  }

  // Texto del nombre en la fila de la lista, tal como lo dibuja `draw`.
  private func marcoNombre(_ i: Int, _ t: Tabla) -> NSRect {
    let e = n.visibles[i]
    let disp = max(1, t.medida(.nombre) - sangria(i, t) - (e.nube != .ninguno ? 78 : 56))
    return NSRect(
      x: 46 + sangria(i, t), y: caja(i).minY, width: min(disp, anchoTexto(e.nombre, din(14, ajustes: n.ajustes))),
      height: paso)
  }
  // Lista: el ícono, el nombre (con un margen cómodo a su derecha) y el texto de cada columna son
  // contenido; el resto de la fila queda libre para iniciar un recuadro.
  func enContenido(_ i: Int, _ p: NSPoint) -> Bool {
    guard !n.vista.iconos else { return elemento(en: p) == i }
    let t = n.tabla(ancho)
    let nombre = marcoNombre(i, t)
    let limiteNombre = min(t.medida(.nombre) - 6, nombre.maxX + 24)
    if p.x >= nombre.minX - 28 && p.x <= limiteNombre { return true }
    let e = n.visibles[i]
    let fuente = din(13.5, ajustes: n.ajustes)
    let ahora = Date()
    for col in t.activas where col != .nombre {
      guard let s = textoColumna(e, col, ahora: ahora) else { continue }
      let x = t.inicio(col)
      let w = t.medida(col)
      if col == .tamano {
        let fin = x + w - 15
        if p.x <= fin && p.x >= fin - min(w - 17, anchoTexto(s, fuente)) { return true }
      } else {
        let desde = x + 7
        let anchoItem = anchoTexto(s, fuente) + (col == .clase ? 18 : 0)
        if p.x >= desde && p.x <= desde + min(w - (col == .clase ? 17 : 12), anchoItem) {
          return true
        }
      }
    }
    return false
  }
  private func enNombre(_ i: Int, _ p: NSPoint) -> Bool {
    if n.vista.iconos { return marcoEtiqueta(i).contains(p) }
    let t = n.tabla(ancho)
    return marcoNombre(i, t).contains(p)
  }
  private func iconoPorExtension(_ ext: String) -> NSImage {
    let key = ("ext|" + ext) as NSString
    if let im = cache.object(forKey: key) { return im }
    let im = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    cache.setObject(im, forKey: key)
    return im
  }
  func icono(_ e: Entrada, asincrono: Bool = false) -> NSImage {
    let porArchivo = e.iconoPropio || e.esAlias || e.esEnlace || e.esPaquete
    if e.carpeta && !porArchivo { return iconoCarpeta(n.ajustes.iconoCarpeta, grafito: n.grafito) }
    if !porArchivo {
      return iconoPorExtension(e.url.pathExtension.lowercased())
    }
    let destinoCache = e.iconoPropio ? cachePropios : cache
    let keyStr =
      (e.iconoPropio ? "custom|" : "file|") + e.url.clave
      + "|\(Int(e.fecha.timeIntervalSince1970))"
    let key = keyStr as NSString
    if let im = destinoCache.object(forKey: key) { return im }
    if !asincrono {
      let im = NSWorkspace.shared.icon(forFile: e.url.path)
      destinoCache.setObject(im, forKey: key)
      return im
    }
    if !iconosEnCurso.contains(keyStr) {
      iconosEnCurso.insert(keyStr)
      let ruta = e.url.path
      let esPropio = e.iconoPropio
      let rev = revisionPropios
      (e.remota ? colaIconosRemotos : colaIconos).async { [weak self] in
        let im = Self.leerIcono(ruta)
        DispatchQueue.main.async {
          guard let self else { return }
          self.iconosEnCurso.remove(keyStr)
          if !esPropio || self.revisionPropios == rev {
            (esPropio ? self.cachePropios : self.cache).setObject(im, forKey: key)
            self.needsDisplay = true
          }
        }
      }
    }
    return e.carpeta
      ? iconoCarpeta(n.ajustes.iconoCarpeta, grafito: n.grafito)
      : iconoPorExtension(e.url.pathExtension.lowercased())
  }
  private func pinta(_ color: NSColor, _ rect: NSRect, _ radio: CGFloat = 5) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radio, yRadius: radio).fill()
  }
  private func texto(
    _ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ color: NSColor, _ font: NSFont,
    _ style: NSMutableParagraphStyle, altoTexto: CGFloat, altoFila: CGFloat
  ) {
    let a: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: color, .paragraphStyle: style,
    ]
    (s as NSString).draw(
      in: NSRect(
        x: x, y: y + floor((altoFila - altoTexto) / 2), width: max(1, w), height: altoTexto + 1),
      withAttributes: a)
  }
  private func dibujar(_ im: NSImage, _ r: NSRect, atenuado: Bool) {
    im.draw(
      in: r, from: .zero, operation: .sourceOver, fraction: atenuado ? 0.36 : 1,
      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
  }
  private func dibujarMiniatura(_ im: NSImage, _ caja: NSRect, atenuado: Bool) {
    let s = im.size
    guard s.width > 0, s.height > 0 else {
      dibujar(im, caja, atenuado: atenuado)
      return
    }
    let escala = min(caja.width / s.width, caja.height / s.height)
    let w = max(12, (s.width * escala).rounded())
    let h = max(12, (s.height * escala).rounded())
    let dest = NSRect(x: caja.midX - w / 2, y: caja.midY - h / 2, width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    let trazo = NSBezierPath(roundedRect: dest, xRadius: 4, yRadius: 4)
    trazo.addClip()
    im.draw(
      in: dest, from: .zero, operation: .sourceOver, fraction: atenuado ? 0.36 : 1,
      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.withAlphaComponent(
      contrasteAumentado ? (atenuado ? 0.3 : 0.5) : (atenuado ? 0.08 : 0.16)
    ).setStroke()
    trazo.lineWidth = 1
    trazo.stroke()
  }
  private func dibujarInsignia(_ badge: NSImage, en caja: NSRect, fraccion: CGFloat) {
    let s = badge.size
    guard s.width > 0, s.height > 0 else {
      badge.draw(
        in: caja, from: .zero, operation: .sourceOver, fraction: fraccion, respectFlipped: true,
        hints: nil)
      return
    }
    let escala = min(caja.width / s.width, caja.height / s.height)
    let w = s.width * escala
    let h = s.height * escala
    let dest = NSRect(x: caja.midX - w / 2, y: caja.midY - h / 2, width: w, height: h)
    badge.draw(
      in: dest, from: .zero, operation: .sourceOver, fraction: fraccion, respectFlipped: true,
      hints: nil)
  }
  private func insigniaNube(_ estado: EstadoNube, _ colors: Colores, blanca: Bool) -> NSImage? {
    let spec: (String, NSColor)?
    switch estado {
    case .ninguno: spec = nil
    case .enNube: spec = ("icloud.and.arrow.down", NSColor(rgb: 0x7cb7ff).withAlphaComponent(0.9))
    case .descargando: spec = ("arrow.down.circle", colors.acento)
    case .subiendo: spec = ("icloud.and.arrow.up", colors.acento)
    case .conflicto: spec = ("exclamationmark.icloud", NSColor(rgb: 0xff6b6b))
    case .descargado: spec = ("checkmark.icloud", NSColor(rgb: 0x62d99b).withAlphaComponent(0.75))
    }
    guard let (sf, tint) = spec else { return nil }
    let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
      .applying(.init(paletteColors: [blanca ? NSColor.white.withAlphaComponent(0.9) : tint]))
    return NSImage(systemSymbolName: sf, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
  }
  /// Ícono estilo barra lateral (símbolo SF + color) para la columna Clase.
  static func simboloClase(_ e: Entrada) -> (sf: String, rgb: Int) {
    if e.esAlias { return ("arrowshape.turn.up.right", 0xb2bed1) }
    if e.carpeta { return ("folder", 0xffb452) }
    let ext = e.url.pathExtension.lowercased()
    switch ext {
    case "app": return ("aplicaciones", 0xbb8aff)
    case "pdf": return ("doc.richtext", 0xff7b72)
    case "doc", "docx", "pages", "odt", "rtf", "rtfd": return ("doc.text", 0x56a7ff)
    case "xls", "xlsx", "csv", "numbers", "ods": return ("tablecells", 0x43d9a5)
    case "ppt", "pptx", "key", "odp": return ("play.rectangle", 0xff9f5a)
    case "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp", "svg", "icns",
      "ico", "psd", "raw", "dng":
      return ("photo", 0x5cbaff)
    case "mp4", "mov", "m4v", "mkv", "avi", "webm": return ("film", 0xf07cc0)
    case "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "aiff": return ("music.note", 0xbb8aff)
    case "zip", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "7z", "rar":
      return ("archivebox", 0xe8d05a)
    case "dmg", "iso", "pkg": return ("opticaldiscdrive", 0x57c8bf)
    case "swift", "py", "js", "ts", "tsx", "jsx", "json", "yaml", "yml", "toml", "xml", "html",
      "css", "sh", "zsh", "fish", "c", "cpp", "h", "rs", "go", "rb", "sql", "plist":
      return ("chevron.left.forwardslash.chevron.right", 0x57c8bf)
    case "txt", "md", "markdown", "log": return ("doc.plaintext", 0xb2bed1)
    case "ics": return ("calendar", 0xff7b72)
    case "vcf": return ("person.crop.circle", 0x5cbaff)
    case "eml": return ("envelope", 0x56a7ff)
    default: return ("doc", 0x8f9bb0)
    }
  }
  private func iconoClase(_ e: Entrada, blanco: Bool) -> NSImage? {
    let spec = Self.simboloClase(e)
    let rgb = blanco ? 0xffffff : spec.rgb
    let key = ("clase|\(spec.sf)|\(rgb)") as NSString
    if let im = cache.object(forKey: key) { return im }
    let tint = NSColor(rgb: rgb)
    let img: NSImage?
    if spec.sf == "aplicaciones", let base = iconoAplicaciones {
      let lado: CGFloat = 13
      let teñida = NSImage(size: NSSize(width: lado, height: lado), flipped: false) { rect in
        base.draw(in: rect)
        tint.setFill()
        rect.fill(using: .sourceAtop)
        return true
      }
      img = teñida
    } else {
      let sf = spec.sf == "aplicaciones" ? "app" : spec.sf
      let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        .applying(.init(paletteColors: [tint]))
      img = NSImage(systemSymbolName: sf, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }
    if let img { cache.setObject(img, forKey: key) }
    return img
  }
  override var isOpaque: Bool { n.ajustes.transparencia <= 0.001 || contrasteAumentado }
  override var mouseDownCanMoveWindow: Bool { false }
  override func draw(_ dirtyRect: NSRect) {
    let colors = Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento)
    let fuerte = contrasteAumentado
    let translucido = n.ajustes.transparencia > 0.001 && !fuerte
    let opacidadFondo = translucido ? CGFloat(max(0.40, min(1, 1 - n.ajustes.transparencia))) : 1
    colors.fondo.withAlphaComponent(opacidadFondo).setFill()
    dirtyRect.fill()
    let desde = max(0, Int((dirtyRect.minY - base) / paso) * cols)
    let hasta = min(n.visibles.count, (max(0, Int((dirtyRect.maxY - base) / paso)) + 1) * cols)
    if desde >= hasta { return }
    let t = n.tabla(ancho)
    let cortados = Set(n.cortados).union(ColaOperaciones.compartida.salientes)
    let ahora = Date()
    let mostrarMini = n.vista.miniaturas && n.ajustes.mostrarMiniaturas
    let altoFila = CGFloat(n.vista.alturaFila)
    // Con el teclado en la búsqueda o en la barra lateral, la selección se ve inactiva.
    let conFoco = window?.firstResponder === self || editorRenombre != nil
    let activa = conFoco && (window?.isKeyWindow == true || window?.isVisible == false)
    let contorno = (activa && n.vista.iconos ? colors.acentoTexto : NSColor.white)
      .withAlphaComponent(fuerte ? 1 : (activa ? 0.62 : 0.28))
    let colorElegido =
      activa
      ? colors.elegido
      : (n.grafito ? NSColor.white.withAlphaComponent(fuerte ? 0.24 : 0.11) : NSColor(rgb: 0x3a3e47))
    let fuenteNombre = din(14, ajustes: n.ajustes)
    let fuenteDetalle = din(13.5, ajustes: n.ajustes)
    let fuenteIcono = din(13, ajustes: n.ajustes)
    let altoTextoNombre = ceil(("Ág" as NSString).size(withAttributes: [.font: fuenteNombre]).height)
    let altoTextoDetalle = ceil(
      ("Ág" as NSString).size(withAttributes: [.font: fuenteDetalle]).height)
    let estiloIzq = NSMutableParagraphStyle()
    estiloIzq.lineBreakMode = .byTruncatingMiddle
    estiloIzq.alignment = .left
    let estiloDer = NSMutableParagraphStyle()
    estiloDer.lineBreakMode = .byTruncatingMiddle
    estiloDer.alignment = .right
    let estiloIcono = NSMutableParagraphStyle()
    estiloIcono.lineBreakMode = .byWordWrapping
    estiloIcono.alignment = .center
    var cacheInsignias = [Bool: [EstadoNube: NSImage]]()
    func badge(_ estado: EstadoNube, blanca: Bool = false) -> NSImage? {
      guard estado != .ninguno else { return nil }
      if let guardada = cacheInsignias[blanca]?[estado] { return guardada }
      guard let im = insigniaNube(estado, colors, blanca: blanca) else { return nil }
      cacheInsignias[blanca, default: [:]][estado] = im
      return im
    }
    let permiteDesplegar = n.permiteDesplegar
    let claveRenombre = urlRenombre?.clave
    for i in desde..<hasta {
      let e = n.visibles[i]
      let r = caja(i)
      let renombrando = claveRenombre != nil && e.url.clave == claveRenombre
      let marcado = n.seleccion.contains(e.url)
      let corte = cortados.contains(e.url)
      let fg = NSColor.white.withAlphaComponent(corte ? (marcado ? 0.62 : 0.42) : 0.96)
      let detalle =
        corte
        ? (marcado
          ? NSColor.white.withAlphaComponent(0.58)
          : colors.secundario.withAlphaComponent(0.42))
        : (marcado ? fg : colors.secundario)
      if n.vista.iconos {
        if !marcado && encima == i {
          pinta(.white.withAlphaComponent(fuerte ? 0.2 : 0.07), r.insetBy(dx: 3, dy: 1), 8)
        }
        let lado = ladoIcono
        let icon = NSRect(x: r.midX - lado / 2, y: r.minY, width: lado, height: lado)
        if marcado {
          let marco = icon.insetBy(dx: -2, dy: -1)
          pinta(.white.withAlphaComponent(fuerte ? (activa ? 0.34 : 0.26) : (activa ? 0.11 : 0.07)), marco, 9)
          let borde = NSBezierPath(roundedRect: marco, xRadius: 9, yRadius: 9)
          borde.lineWidth = fuerte ? 2 : 1
          contorno.setStroke()
          borde.stroke()
        }
        if mostrarMini,
          let mini = Miniaturas.compartido.imagen(para: e, tamano: lado, dueno: n, alListo: { [weak self] in
            self?.needsDisplay = true
          })
        {
          dibujarMiniatura(mini, icon, atenuado: corte)
        } else {
          dibujar(icono(e, asincrono: true), icon, atenuado: corte)
        }
        if let insignia = badge(e.nube) {
          let br = NSRect(x: icon.maxX - 16, y: icon.maxY - 16, width: 18, height: 18)
          pinta(colors.fondo.withAlphaComponent(0.86), br, 5)
          dibujarInsignia(
            insignia, en: NSRect(x: br.minX + 2, y: br.minY + 2, width: 14, height: 14),
            fraccion: corte ? 0.42 : 1)
        }
        let a: [NSAttributedString.Key: Any] = [
          .font: fuenteIcono, .foregroundColor: fg, .paragraphStyle: estiloIcono,
        ]
        if !renombrando {
          let corta = etiqueta(i)
          if marcado { pinta(colorElegido, marcoEtiqueta(i)) }
          (corta.texto as NSString).draw(
            with: NSRect(
              x: r.minX + 6, y: r.minY + lado + 5, width: r.width - 12, height: corta.alto),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a)
        }
      } else {
        if marcado {
          pinta(colorElegido, r)
          if activa && !n.grafito {
            pinta(
              colors.acento, NSRect(x: r.minX, y: r.minY + 2, width: 3, height: altoFila - 4), 1.5)
          }
        } else if encima == i {
          let hover =
            translucido
            ? colors.acento.withAlphaComponent(0.11)
            : (colors.fondo.blended(withFraction: 0.12, of: colors.acento) ?? colors.alterna)
          pinta(hover, r)
        } else if n.ajustes.filasAlternas && i % 2 == 1 {
          let alterna =
            translucido
            ? NSColor.white.withAlphaComponent(n.grafito ? 0.045 : 0.038)
            : colors.alterna
          pinta(alterna, r)
        }
        let margen = sangria(i, t)
        if e.desplegable && permiteDesplegar { dibujarDespliegue(i, t, detalle) }
        let icSize = min(20, max(16, altoFila - 6))
        let cajaIc = NSRect(
          x: 21 + margen, y: r.minY + floor((altoFila - icSize) / 2), width: icSize, height: icSize)
        if n.vista.miniaturasLista && n.ajustes.mostrarMiniaturas,
          let mini = Miniaturas.compartido.imagen(
            para: e, tamano: max(48, icSize * 2), soloImagenes: true, dueno: n,
            alListo: { [weak self] in self?.needsDisplay = true })
        {
          dibujarMiniatura(mini, cajaIc, atenuado: corte)
        } else {
          dibujar(icono(e, asincrono: true), cajaIc, atenuado: corte)
        }
        let wNombre = t.medida(.nombre)
        let tieneNube = e.nube != .ninguno
        if !renombrando {
          texto(
            e.nombre, 46 + margen, r.minY, wNombre - margen - (tieneNube ? 78 : 56), fg,
            fuenteNombre, estiloIzq, altoTexto: altoTextoNombre, altoFila: altoFila)
        }
        // Sobre el color de selección los símbolos de color se pierden: van en blanco.
        let enBlanco = marcado && activa
        if let insignia = badge(e.nube, blanca: enBlanco) {
          let bx = wNombre - 24
          let by = r.minY + floor((altoFila - 14) / 2)
          dibujarInsignia(
            insignia, en: NSRect(x: bx, y: by, width: 14, height: 14),
            fraccion: corte ? 0.42 : 1)
        }
        for col in t.activas where col != .nombre {
          let x = t.inicio(col)
          let w = t.medida(col)
          switch col {
          case .fecha:
            texto(
              n.vista.fecha(e.fecha, ahora: ahora),
              x + 7, r.minY, w - 12, detalle, fuenteDetalle, estiloIzq,
              altoTexto: altoTextoDetalle, altoFila: altoFila)
          case .creacion:
            texto(
              n.vista.fecha(e.creacion, ahora: ahora),
              x + 7, r.minY, w - 12, detalle, fuenteDetalle, estiloIzq,
              altoTexto: altoTextoDetalle, altoFila: altoFila)
          case .adicion:
            texto(
              n.vista.fecha(e.adicion, ahora: ahora),
              x + 7, r.minY, w - 12, detalle, fuenteDetalle, estiloIzq,
              altoTexto: altoTextoDetalle, altoFila: altoFila)
          case .tamano:
            if let textoTam = tamanoMostrado(e, solicitar: true) {
              texto(
                textoTam, x + 2, r.minY, w - 17, detalle, fuenteDetalle, estiloDer,
                altoTexto: altoTextoDetalle, altoFila: altoFila)
            }
          case .clase:
            if let ic = iconoClase(e, blanco: enBlanco), w > 36 {
              let lado: CGFloat = 13
              dibujarInsignia(
                ic,
                en: NSRect(x: x + 7, y: r.minY + floor((altoFila - lado) / 2), width: lado, height: lado),
                fraccion: corte ? 0.42 : 0.92)
              texto(
                e.clase, x + 25, r.minY, w - 35, detalle, fuenteDetalle, estiloIzq,
                altoTexto: altoTextoDetalle, altoFila: altoFila)
            } else {
              texto(
                e.clase, x + 7, r.minY, w - 17, detalle, fuenteDetalle, estiloIzq,
                altoTexto: altoTextoDetalle, altoFila: altoFila)
            }
          case .ubicacion:
            texto(
              n.ubicacionMostrada(e.url),
              x + 7, r.minY, w - 12, detalle, fuenteDetalle, estiloIzq,
              altoTexto: altoTextoDetalle, altoFila: altoFila)
          case .nombre: break
          }
        }
      }
      if soltar == i {
        colors.acento.setStroke()
        NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).stroke()
      }
    }
    if let cajaSel = recuadro {
      colors.acento.withAlphaComponent(0.16).setFill()
      NSBezierPath(roundedRect: cajaSel, xRadius: 3, yRadius: 3).fill()
      colors.acento.withAlphaComponent(0.75).setStroke()
      let borde = NSBezierPath(roundedRect: cajaSel.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
      borde.lineWidth = 1
      borde.stroke()
    }
  }
  func desplazar(_ i: Int) { scrollToVisible(caja(i)) }
  private func desplazarPagina(arriba: Bool) {
    guard let scroll = enclosingScrollView else { return }
    let clip = scroll.contentView
    let visibleH = clip.bounds.height
    let delta = max(paso, visibleH - paso) * (arriba ? -1 : 1)
    desplazarVista(a: clip.bounds.origin.y + delta)
  }
  // Re Pág, Av Pág, Inicio y Fin; sin animación si el sistema pide Reducir movimiento.
  private func desplazarVista(a y: CGFloat) {
    guard let scroll = enclosingScrollView else { return }
    let clip = scroll.contentView
    let maxY = max(0, frame.height - clip.bounds.height)
    let destinoY = max(0, min(maxY, y))
    if movimientoReducido {
      clip.setBoundsOrigin(NSPoint(x: 0, y: destinoY))
      scroll.reflectScrolledClipView(clip)
      return
    }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.16
      ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
      clip.animator().setBoundsOrigin(NSPoint(x: 0, y: destinoY))
    } completionHandler: { [weak scroll] in
      scroll?.reflectScrolledClipView(clip)
    }
  }
  func seleccionar(_ i: Int, _ flags: NSEvent.ModifierFlags) {
    guard n.visibles.indices.contains(i) else { return }
    let u = n.visibles[i].url
    cursor = i
    if flags.contains(.shift),
      let a = ancla ?? n.visibles.firstIndex(where: { n.seleccion.contains($0.url) })
    {
      ancla = a
      n.seleccion = Set(n.visibles[min(a, i)...max(a, i)].map { $0.url })
    } else if flags.contains(.command) {
      if n.seleccion.contains(u) { n.seleccion.remove(u) } else { n.seleccion.insert(u) }
      ancla = i
    } else {
      n.seleccion = [u]
      ancla = i
    }
    needsDisplay = true
  }
  private func diferirClic(_ accion: @escaping () -> Void) {
    clicDiferido?.invalidate()
    let seleccion = n.seleccion
    clicDiferido = Timer.scheduledTimer(
      withTimeInterval: NSEvent.doubleClickInterval, repeats: false
    ) { [weak self] _ in
      guard let self else { return }
      self.clicDiferido = nil
      if self.n.seleccion == seleccion, self.window?.firstResponder === self { accion() }
    }
  }
  private func cancelarClicDiferido() {
    clicDiferido?.invalidate()
    clicDiferido = nil
  }
  private var pulsandoDespliegue = false
  /// ⌘clic sobre un elegido: se quita al soltar el botón, para que arrastrar lo lleve con los demás.
  private var quitarAlSoltar = false
  /// La selección múltiple que el último clic redujo a un elemento; el segundo clic la abre entera.
  private var conjuntoPrevio: Set<URL>?
  override func mouseDown(with event: NSEvent) {
    let conjunto = conjuntoPrevio
    conjuntoPrevio = nil
    quitarAlSoltar = false
    pulsandoDespliegue = false
    n.enfocarPanel()
    cancelarClicDiferido()
    let activador = clicActivador == event.timestamp
    clicActivador = nil
    inicio = convert(event.locationInWindow, from: nil)
    pulsado = elemento(en: inicio)
    recuadro = nil
    recuadroDesdeFila = false
    renombrarAlSoltar = nil
    guard let i = pulsado else {
      let conservar = !event.modifierFlags.intersection([.command, .shift]).isEmpty
      seleccionBase = conservar ? n.seleccion : []
      if !conservar { n.seleccion = [] }
      ancla = nil
      cursor = nil
      needsDisplay = true
      return
    }
    if n.permiteDesplegar && n.visibles[i].desplegable {
      let t = n.tabla(ancho)
      if marcoDespliegue(i, t).contains(inicio) {
        pulsandoDespliegue = true
        pulsado = nil
        if event.clickCount == 1 { n.despliegues.alternar(n.visibles[i], en: n) }
        return
      }
    }
    let u = n.visibles[i].url
    let previa = n.seleccion
    let mods = event.modifierFlags.intersection([.command, .shift])
    if mods == .command && previa.contains(u) && event.clickCount == 1 {
      quitarAlSoltar = true
    } else if !previa.contains(u) || !mods.isEmpty {
      seleccionar(i, event.modifierFlags)
    }
    if event.clickCount == 2 {
      pulsado = nil
      if let conjunto, conjunto.contains(u), previa == [u] { n.seleccion = conjunto }
      // Sobre una selección múltiple se abren todos los seleccionados.
      if !n.seleccion.contains(u) { seleccionar(i, []) }
      n.abrirSeleccion()
      return
    }
    // Si la fila ya estaba seleccionada, arrastrar desde cualquier parte de ella mueve el elemento.
    if !n.vista.iconos && !enContenido(i, inicio) && !(mods.isEmpty && previa.contains(u)) {
      recuadroDesdeFila = true
      seleccionBase = mods.isEmpty ? [] : previa
    }
    if mods.isEmpty && !activador && previa == [u] && enNombre(i, inicio) && !Papelera.esPapelera(n.url) {
      renombrarAlSoltar = u
    }
  }
  override func mouseUp(with event: NSEvent) {
    if recuadro != nil {
      recuadro = nil
      seleccionBase = []
      ancla = n.visibles.firstIndex { n.seleccion.contains($0.url) }
      cursor = n.visibles.lastIndex { n.seleccion.contains($0.url) }
      needsDisplay = true
      return
    }
    if let i = pulsado, elemento(en: convert(event.locationInWindow, from: nil)) == i {
      if quitarAlSoltar {
        seleccionar(i, .command)
      } else if event.modifierFlags.intersection([.command, .shift]).isEmpty {
        let u = n.visibles[i].url
        if n.seleccion.count > 1 && n.seleccion.contains(u) { conjuntoPrevio = n.seleccion }
        seleccionar(i, [])
        if renombrarAlSoltar == u { diferirClic { [weak self] in self?.iniciarRenombre(u) } }
      }
    }
    pulsado = nil
    quitarAlSoltar = false
    renombrarAlSoltar = nil
  }
  override func otherMouseDown(with event: NSEvent) {
    switch event.buttonNumber {
    case 2:
      let punto = convert(event.locationInWindow, from: nil)
      if let i = elemento(en: punto), n.visibles[i].carpeta {
        n.abrirPestana(n.visibles[i].url, reutilizar: false)
      } else {
        super.otherMouseDown(with: event)
      }
    case 3:
      n.atras()
    case 4:
      n.adelante()
    default:
      super.otherMouseDown(with: event)
    }
  }
  override func swipe(with event: NSEvent) {
    if event.deltaX > 0 {
      n.atras()
    } else if event.deltaX < 0 {
      n.adelante()
    } else {
      super.swipe(with: event)
    }
  }
  override func mouseDragged(with event: NSEvent) {
    guard !pulsandoDespliegue else { return }
    let punto = convert(event.locationInWindow, from: nil)
    let dx = punto.x - inicio.x
    let dy = punto.y - inicio.y
    let dist = hypot(dx, dy)
    if recuadroDesdeFila && recuadro == nil {
      guard dist > 10 else { return }
      // Arrastrar hacia la izquierda o diagonal hacia la barra lateral mueve la fila en vez de abrir un recuadro.
      if dx < -4 && abs(dx) >= abs(dy) * 0.65 {
        recuadroDesdeFila = false
      }
    }
    if pulsado == nil && recuadro == nil && dist <= 6 {
      return
    }
    if pulsado == nil || recuadroDesdeFila {
      pulsado = nil
      let r = NSRect(
        x: min(inicio.x, punto.x), y: min(inicio.y, punto.y),
        width: abs(dx), height: abs(dy))
      recuadro = r
      actualizarSeleccionRecuadro(r)
      autoscroll(with: event)
      needsDisplay = true
      return
    }
    guard dist > 4 else { return }
    pulsado = nil
    let arrastrables = Set(n.seleccionSinDescendientes)
    let items = n.visibles.filter { arrastrables.contains($0.url) }.map { e in
      let d = NSDraggingItem(pasteboardWriter: e.url as NSURL)
      d.setDraggingFrame(
        NSRect(x: punto.x - 12, y: punto.y - 12, width: 24, height: 24), contents: icono(e))
      return d
    }
    if !items.isEmpty { beginDraggingSession(with: items, event: event, source: self) }
  }
  func actualizarSeleccionRecuadro(_ r: NSRect) {
    var nueva = seleccionBase
    if !n.visibles.isEmpty {
      let filaInicio = max(0, Int(floor((r.minY - base) / paso)))
      let filaFin = max(filaInicio, Int(floor((r.maxY - base) / paso)))
      let desde = min(n.visibles.count, filaInicio * cols)
      let hasta = min(n.visibles.count, (filaFin + 1) * cols)
      if desde < hasta {
        for i in desde..<hasta
        where n.vista.iconos
          ? marcoIcono(i).intersects(r) || marcoEtiqueta(i).intersects(r) : caja(i).intersects(r)
        {
          let u = n.visibles[i].url
          if seleccionBase.contains(u) { nueva.remove(u) } else { nueva.insert(u) }
        }
      }
    }
    if n.seleccion != nueva {
      n.seleccion = nueva
    }
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    // Con ⌘, AppKit deja en la máscara solo .generic: sin él, el destino no podría aceptar nada.
    [.copy, .move, .generic]
  }
  private func prepararArrastre(_ sender: NSDraggingInfo) {
    arrastre = ArrastreArchivos(leerURLs(sender.draggingPasteboard))
    tienePromesas =
      arrastre.urls.isEmpty
      && sender.draggingPasteboard.canReadObject(
        forClasses: [NSFilePromiseReceiver.self], options: nil)
  }
  private func limpiarArrastre() {
    cancelarTemporizadorPrimavera()
    let habiaSoltar = soltar != nil
    soltar = nil
    arrastre = ArrastreArchivos([])
    tienePromesas = false
    if habiaSoltar { needsDisplay = true }
  }
  private func programarPrimavera(para idx: Int?) {
    cancelarTemporizadorPrimavera()
    guard let idx, n.visibles.indices.contains(idx), n.visibles[idx].carpeta else { return }
    let destino = n.visibles[idx].url
    if arrastre.claves.contains(destino.clave) { return }
    carpetaPrimavera = idx
    temporizadorPrimavera = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) {
      [weak self] _ in
      guard let self, self.soltar == idx, self.n.visibles.indices.contains(idx),
        self.n.visibles[idx].url.clave == destino.clave
      else { return }
      self.soltar = nil
      self.carpetaPrimavera = nil
      self.temporizadorPrimavera = nil
      self.needsDisplay = true
      self.n.ir(destino)
    }
  }
  private func cancelarTemporizadorPrimavera() {
    temporizadorPrimavera?.invalidate()
    temporizadorPrimavera = nil
    carpetaPrimavera = nil
  }
  private func autodesplazarArrastre(_ sender: NSDraggingInfo) {
    if sender.draggingSource != nil, let ev = NSApp.currentEvent {
      autoscroll(with: ev)
      return
    }
    guard let scrollView = enclosingScrollView else { return }
    let vis = visibleRect
    let p = convert(sender.draggingLocation, from: nil)
    let margen: CGFloat = 30
    let delta: CGFloat
    if p.y < vis.minY + margen {
      delta = -max(4, (vis.minY + margen - p.y) * 0.45)
    } else if p.y > vis.maxY - margen {
      delta = max(4, (p.y - (vis.maxY - margen)) * 0.45)
    } else {
      return
    }
    let maxY = max(0, frame.height - vis.height)
    let y = max(0, min(maxY, vis.minY + delta))
    if y != vis.minY {
      scroll(NSPoint(x: 0, y: y))
      scrollView.reflectScrolledClipView(scrollView.contentView)
    }
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    prepararArrastre(sender)
    return draggingUpdated(sender)
  }
  /// Fila cuya carpeta recibe lo que se suelta sobre `i`: ella misma o, si es un archivo desplegado, la
  /// carpeta que lo contiene. nil es la carpeta de la ventana.
  private func filaDestino(_ i: Int) -> Int? {
    if n.visibles[i].carpeta { return i }
    let nivel = n.despliegues.nivel(i)
    return nivel > 0 ? (0..<i).last { n.despliegues.nivel($0) < nivel } : nil
  }
  /// En una búsqueda los resultados vienen de varias carpetas: solo recibe la que esté bajo el puntero.
  private var destinoArrastre: DestinoSoltar? {
    let buscando = !n.consulta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return (soltar.map { n.visibles[$0].url } ?? (buscando ? nil : n.url)).flatMap {
      arrastre.destino($0)
    }
  }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    autodesplazarArrastre(sender)
    let bajo = elemento(en: convert(sender.draggingLocation, from: nil))
    let fila = bajo.flatMap(filaDestino)
    if fila != soltar {
      soltar = fila
      needsDisplay = true
    }
    let primavera = bajo.flatMap { n.visibles[$0].carpeta ? $0 : nil }
    if primavera != carpetaPrimavera { programarPrimavera(para: primavera) }
    guard let destino = destinoArrastre else { return [] }
    let modificadores = modificadoresFijos ?? NSEvent.modifierFlags
    let mascara = sender.draggingSourceOperationMask
    let copiar = mascara.intersection(.copy)
    let mover: NSDragOperation =
      mascara.contains(.move)
      ? .move : modificadores.contains(.command) ? mascara.intersection(.generic) : []
    let yaEstan = arrastre.yaEstan(en: destino.real)
    // La Papelera recibe como en la barra lateral: siempre es mover a la Papelera.
    if Papelera.esPapelera(destino.real) {
      return arrastre.urls.isEmpty || yaEstan ? [] : mover.isEmpty ? .move : mover
    }
    if tienePromesas { return copiar }
    guard !arrastre.urls.isEmpty else { return [] }
    // Con ⌥, soltar en la misma carpeta duplica.
    if yaEstan { return modificadores.contains(.option) ? copiar : [] }
    if arrastre.claves.contains(destino.real.clave) || destino.soloLectura { return [] }
    let copia = Navegador.copiaAlSoltar(
      mismoVolumen: destino.mismoVolumen,
      opcion: modificadores.contains(.option) || destino.origenSoloLectura,
      comando: modificadores.contains(.command))
    return copia || mover.isEmpty ? copiar : mover
  }
  override func draggingExited(_ sender: NSDraggingInfo?) {
    limpiarArrastre()
  }
  override func draggingEnded(_ sender: NSDraggingInfo) {
    limpiarArrastre()
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    if arrastre.urls.isEmpty && !tienePromesas {
      prepararArrastre(sender)
    }
    let op = draggingUpdated(sender)
    defer { limpiarArrastre() }
    guard !op.isEmpty, let destino = destinoArrastre?.real else { return false }
    let urls = arrastre.urls
    if !urls.isEmpty {
      if Papelera.esPapelera(destino) {
        n.moverAPapelera(urls, confirmarPapelera: false)
      } else if arrastre.yaEstan(en: destino) {
        n.ejecutar(.accion(.duplicar), urls)
      } else {
        n.ejecutar(op == .copy ? .copiar(destino) : .mover(destino), urls)
      }
      return true
    }
    guard
      let receptores = sender.draggingPasteboard.readObjects(
        forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
      !receptores.isEmpty
    else { return false }
    for receptor in receptores {
      receptor.receivePromisedFiles(
        atDestination: destino, options: [:], operationQueue: colaPromesas
      ) { [weak self] url, error in
        DispatchQueue.main.async { self?.recibirPromesa(url, error, en: destino) }
      }
    }
    return true
  }
  /// Un receptor puede entregar varios archivos (promesas antiguas) y no dice cuántos: cada uno se anota
  /// al llegar y la lista se actualiza cuando dejan de llegar.
  func recibirPromesa(_ url: URL, _ error: Error?, en destino: URL) {
    if let error {
      erroresPromesas.append(error.localizedDescription)
    } else {
      promesasRecibidas.append(url)
    }
    avisoPromesas?.cancel()
    let aviso = DispatchWorkItem { [weak self] in
      guard let self else { return }
      let recibidos = self.promesasRecibidas
      let errores = self.erroresPromesas
      self.promesasRecibidas = []
      self.erroresPromesas = []
      if !recibidos.isEmpty, destino.clave == self.n.url.clave {
        self.n.seleccion = Set(recibidos)
        self.n.objetivo = recibidos.first
      }
      self.n.cargar()
      self.n.actualizarUbicaciones()
      if !errores.isEmpty { avisar(Operaciones.textoErrores(errores)) }
    }
    avisoPromesas = aviso
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: aviso)
  }
  override func validRequestor(
    forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
  ) -> Any? {
    if let sendType, Self.tiposServicio.contains(sendType), returnType == nil, !n.seleccion.isEmpty
    {
      return self
    }
    return super.validRequestor(forSendType: sendType, returnType: returnType)
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    n.enfocarPanel()
    cancelarClicDiferido()
    if let i = elemento(en: convert(event.locationInWindow, from: nil)) {
      if !n.seleccion.contains(n.visibles[i].url) { seleccionar(i, []) }
    } else {
      n.seleccion = []
    }
    return n.contextual()
  }
  override func keyDown(with e: NSEvent) {
    cancelarClicDiferido()
    let last = n.visibles.count - 1
    // ⇧ con flechas sobre una selección hecha fuera de la lista: crece desde el extremo contrario.
    if e.modifierFlags.contains(.shift), (123...126).contains(e.keyCode), ancla == nil,
      let primero = n.visibles.firstIndex(where: { n.seleccion.contains($0.url) }),
      let ultimo = n.visibles.lastIndex(where: { n.seleccion.contains($0.url) })
    {
      let atras = [123, 126].contains(e.keyCode)
      ancla = atras ? ultimo : primero
      cursor = atras ? primero : ultimo
    }
    let i = cursor ?? n.visibles.firstIndex(where: { n.seleccion.contains($0.url) }) ?? -1
    var next: Int?
    var conservarModificadores = true
    switch e.keyCode {
    case 36, 76:
      if n.ajustes.enterRenombra { renombrar() } else { n.abrirSeleccion() }
    case 48:
      if n.mostrarLateral, let receptor = n.receptorLateral,
        e.modifierFlags.intersection([.command, .control, .option]).isEmpty,
        window?.makeFirstResponder(receptor) == true { return }
      super.keyDown(with: e)
      return
    case 49:
      guard e.modifierFlags.intersection([.command, .control]).isEmpty else {
        super.keyDown(with: e)
        return
      }
      if e.timestamp - ultimo < 0.8 && !termino.isEmpty {
        termino += " "
        ultimo = e.timestamp
        conservarModificadores = false
        next = n.visibles.firstIndex {
          $0.nombre.range(of: termino, options: [.anchored, .caseInsensitive, .diacriticInsensitive])
            != nil
        }
      } else {
        rapido()
      }
    case 51:
      break
    case 53:
      termino = ""
      if !n.consulta.isEmpty {
        n.consulta = ""
      } else {
        n.cancelarCorte()
        n.seleccion = []
      }
    case 96:
      n.cargar()
      n.actualizarUbicaciones()
    case 115: desplazarVista(a: 0)
    case 116: desplazarPagina(arriba: true)
    case 117: n.trash()
    case 119: desplazarVista(a: frame.height)
    case 120: renombrar()
    case 121: desplazarPagina(arriba: false)
    case 123, 124:
      let derecha = e.keyCode == 124
      if e.modifierFlags.contains(.option) {
        if derecha { n.adelante() } else { n.atras() }
      } else if n.vista.iconos {
        // ⌘← y ⌘→ no hacen nada en la cuadrícula (antes alternaban la selección del vecino).
        if !e.modifierFlags.contains(.command) { next = i + (derecha ? 1 : -1) }
      } else if n.permiteDesplegar, n.visibles.indices.contains(i) {
        let fila = n.visibles[i]
        let nivel = n.despliegues.nivel(i)
        if fila.desplegable && n.despliegues.abierta(fila.url) != derecha {
          n.despliegues.alternar(fila, en: n)
        } else if e.modifierFlags.contains(.command) {
          break  // ⌘ despliega o recoge, pero no cambia la selección.
        } else if derecha, i < last, n.despliegues.nivel(i + 1) > nivel {
          next = i + 1
        } else if !derecha && nivel > 0 {
          next = (0..<i).last { n.despliegues.nivel($0) < nivel }
        }
      }
    case 125:
      if e.modifierFlags.contains(.command) {
        n.abrirSeleccion()
      } else {
        // En la cuadrícula, desde la penúltima fila sin elemento debajo se va al último; en la última no se mueve.
        let ultimaFila = last / cols
        next =
          i < 0
          ? 0
          : i + cols <= last ? i + cols : (i / cols < ultimaFila ? last : (n.vista.iconos ? nil : last))
      }
    case 126:
      if e.modifierFlags.contains(.option) || e.modifierFlags.contains(.command) {
        n.subir()
      } else {
        // Sin selección, ↑ va al último elemento; en la primera fila de la cuadrícula no se mueve.
        next = i < 0 ? last : i >= cols ? i - cols : (n.vista.iconos ? nil : 0)
      }
    default:
      guard let str = e.characters, !str.isEmpty,
        e.modifierFlags.intersection([.command, .control]).isEmpty,
        str.unicodeScalars.allSatisfy({
          $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value)
        })
      else {
        super.keyDown(with: e)
        return
      }
      termino = e.timestamp - ultimo < 0.8 ? termino + str : str
      ultimo = e.timestamp
      conservarModificadores = false
      next = n.visibles.firstIndex {
        $0.nombre.range(of: termino, options: [.anchored, .caseInsensitive, .diacriticInsensitive])
          != nil
      }
    }
    if let next, last >= 0 {
      let j = max(0, min(last, next))
      seleccionar(j, conservarModificadores ? e.modifierFlags : [])
      desplazar(j)
    }
  }
  // Lo ya eliminado no se renombra: «Sacar de la Papelera» lo busca por su ruta.
  private func renombrar() {
    if !Papelera.esPapelera(n.url) { n.renombrar() }
  }
  private func marcoRenombre(para i: Int) -> NSRect {
    let r = caja(i)
    let fuente = din(n.vista.iconos ? 13 : 14, ajustes: n.ajustes)
    var alto = max(22, ceil(fuente.pointSize * 1.65))
    if n.vista.iconos {
      return NSRect(
        x: max(4, r.minX + 2), y: r.minY + ladoIcono + 4, width: max(92, r.width - 4), height: alto)
    }
    let t = n.tabla(ancho)
    alto = min(alto, r.height)
    return NSRect(
      x: 44 + sangria(i, t), y: r.minY + max(0, floor((CGFloat(n.vista.alturaFila) - alto) / 2)),
      width: max(60, t.medida(.nombre) - sangria(i, t) - 52), height: alto)
  }
  @discardableResult func iniciarRenombre(_ url: URL) -> Bool {
    guard let w = window,
      let i = n.visibles.firstIndex(where: { $0.url.clave == url.clave })
    else { return false }
    cancelarRenombre()
    desplazar(i)
    let fuente = din(n.vista.iconos ? 13 : 14, ajustes: n.ajustes)
    let campo = NSTextField(frame: marcoRenombre(para: i))
    campo.stringValue = url.lastPathComponent
    campo.font = fuente
    campo.alignment = n.vista.iconos ? .center : .left
    campo.isBordered = true
    campo.isBezeled = true
    campo.bezelStyle = .roundedBezel
    campo.drawsBackground = true
    campo.backgroundColor = Colores(grafito: n.grafito).fondo
    campo.textColor = .white
    campo.cell?.isScrollable = true
    campo.cell?.wraps = false
    campo.delegate = self
    addSubview(campo)
    editorRenombre = campo
    urlRenombre = url
    cancelandoRenombre = false
    w.makeFirstResponder(campo)
    if let editor = campo.currentEditor() as? NSTextView {
      let nombre = url.lastPathComponent as NSString
      let esCarpeta = n.visibles[i].carpeta
      let largo: Int
      if !esCarpeta, !url.pathExtension.isEmpty {
        largo = ((url.lastPathComponent as NSString).deletingPathExtension as NSString).length
      } else {
        largo = nombre.length
      }
      editor.selectedRange = NSRange(location: 0, length: largo)
    }
    return true
  }
  func confirmarRenombre() {
    guard let campo = editorRenombre, let orig = urlRenombre else { return }
    let nuevo = campo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    editorRenombre = nil
    urlRenombre = nil
    campo.removeFromSuperview()
    n.enfocarPanel()
    // Sin cambios no se toca, aunque el nombre empiece o termine con un espacio.
    guard campo.stringValue != orig.lastPathComponent, !nuevo.isEmpty,
      let nombre = confirmarExtension(de: orig, a: nuevo), nombre != orig.lastPathComponent
    else { return }
    n.ejecutar(.renombrar(nombre), [orig])
  }
  func cancelarRenombre() {
    guard let campo = editorRenombre else { return }
    cancelandoRenombre = true
    editorRenombre = nil
    urlRenombre = nil
    campo.removeFromSuperview()
    cancelandoRenombre = false
    n.enfocarPanel()
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector)
    -> Bool
  {
    if commandSelector == #selector(NSResponder.insertNewline(_:)) {
      confirmarRenombre()
      return true
    }
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
      cancelarRenombre()
      return true
    }
    return false
  }
  func controlTextDidEndEditing(_ obj: Notification) {
    guard !cancelandoRenombre, editorRenombre != nil else { return }
    confirmarRenombre()
  }

  // VoiceOver: la lista es una tabla de filas y la cuadrícula una rejilla de celdas, con un
  // elemento por archivo aunque solo se dibujen los visibles.
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { n.vista.iconos ? .grid : .table }
  override func accessibilityChildren() -> [Any]? {
    var hijos: [Any] = elementosAccesibles()
    if let editorRenombre { hijos.append(editorRenombre) }
    return hijos
  }
  override func accessibilityRows() -> [Any]? { n.vista.iconos ? nil : elementosAccesibles() }
  override func accessibilityVisibleRows() -> [Any]? { n.vista.iconos ? nil : visiblesAccesibles() }
  override func accessibilitySelectedRows() -> [Any]? {
    n.vista.iconos ? nil : seleccionadosAccesibles()
  }
  override func setAccessibilitySelectedRows(_ filas: [Any]?) { elegirDesdeAccesibilidad(filas) }
  override func accessibilityVisibleChildren() -> [Any]? { visiblesAccesibles() }
  override func accessibilitySelectedChildren() -> [Any]? { seleccionadosAccesibles() }
  override func setAccessibilitySelectedChildren(_ hijos: [Any]?) {
    elegirDesdeAccesibilidad(hijos)
  }
  override var accessibilityFocusedUIElement: Any? {
    elementoEnfocado() ?? super.accessibilityFocusedUIElement
  }
  override func accessibilityHitTest(_ point: NSPoint) -> Any? {
    guard let w = window else { return self }
    let p = convert(w.convertPoint(fromScreen: point), from: nil)
    if let editorRenombre, editorRenombre.frame.contains(p) {
      return editorRenombre.accessibilityHitTest(point)
    }
    let lista = elementosAccesibles()
    if let i = elemento(en: p), lista.indices.contains(i) { return lista[i] }
    return self
  }
  func elementosAccesibles() -> [ElementoArchivo] {
    if revisionAccesible != n.revision || listaAccesible.count != n.visibles.count {
      revisionAccesible = n.revision
      var nuevos = [String: ElementoArchivo]()
      listaAccesible = n.visibles.enumerated().map { i, e in
        let k = e.url.clave
        let el = accesibles[k] ?? ElementoArchivo(panel: self, clave: k)
        el.indice = i
        nuevos[k] = el
        return el
      }
      accesibles = nuevos
    }
    return listaAccesible
  }
  private func visiblesAccesibles() -> [ElementoArchivo] {
    let lista = elementosAccesibles()
    let vis = visibleRect
    let desde = max(0, Int((vis.minY - base) / paso) * cols)
    let hasta = min(lista.count, (max(0, Int((vis.maxY - base) / paso)) + 1) * cols)
    return desde < hasta ? Array(lista[desde..<hasta]) : []
  }
  private func seleccionadosAccesibles() -> [ElementoArchivo] {
    elementosAccesibles().filter { el in n.seleccion.contains(n.visibles[el.indice].url) }
  }
  private func elegirDesdeAccesibilidad(_ hijos: [Any]?) {
    let claves = Set((hijos ?? []).compactMap { ($0 as? ElementoArchivo)?.clave })
    let indices = n.visibles.indices.filter { claves.contains(n.visibles[$0].url.clave) }
    n.seleccion = Set(indices.map { n.visibles[$0].url })
    ancla = indices.first
    cursor = indices.last
    needsDisplay = true
  }
  func indiceAccesible(_ el: ElementoArchivo) -> Int? {
    let lista = elementosAccesibles()
    guard accesibles[el.clave] === el, lista.indices.contains(el.indice) else { return nil }
    return el.indice
  }
  func elementoEnfocado() -> ElementoArchivo? {
    guard editorRenombre == nil,
      let i = cursor.flatMap({ n.seleccion.contains(n.visibles[$0].url) ? $0 : nil })
        ?? n.visibles.firstIndex(where: { n.seleccion.contains($0.url) })
    else { return nil }
    let lista = elementosAccesibles()
    return lista.indices.contains(i) ? lista[i] : nil
  }
  func etiquetaAccesible(_ i: Int) -> String {
    let e = n.visibles[i]
    var partes = [e.nombre, e.clase]
    if let nube = descripcionNube(e.nube) { partes.append(nube) }
    if !n.vista.iconos {
      let t = n.tabla(ancho)
      let ahora = Date()
      for col in t.activas where col != .nombre && col != .clase {
        if let s = textoColumna(e, col, ahora: ahora) { partes.append("\(col.titulo): \(s)") }
      }
    }
    return partes.joined(separator: ", ")
  }
  func marcoAccesible(_ i: Int) -> NSRect {
    NSAccessibility.screenRect(
      fromView: self, rect: n.vista.iconos ? marcoIcono(i).union(marcoEtiqueta(i)) : caja(i))
  }
  // VoiceOver mueve su foco o marca un elemento: la selección lo sigue.
  func elegirAccesible(_ i: Int, conservar: Bool) {
    if !(conservar && n.seleccion.contains(n.visibles[i].url)) { seleccionar(i, []) }
    desplazar(i)
  }
  func quitarAccesible(_ i: Int) {
    n.seleccion.remove(n.visibles[i].url)
    needsDisplay = true
  }
  func abrirAccesible(_ i: Int) {
    seleccionar(i, [])
    n.abrirSeleccion()
  }
  func menuAccesible(_ i: Int) {
    elegirAccesible(i, conservar: true)
    let r = n.vista.iconos ? marcoIcono(i) : caja(i)
    n.contextual().popUp(positioning: nil, at: NSPoint(x: r.minX + 20, y: r.maxY), in: self)
  }
  private func avisarSeleccionAccesible() {
    guard !accesibles.isEmpty else { return }
    NSAccessibility.post(
      element: self, notification: n.vista.iconos ? .selectedChildrenChanged : .selectedRowsChanged)
    if window?.firstResponder === self, let el = elementoEnfocado() {
      NSAccessibility.post(element: el, notification: .focusedUIElementChanged)
    }
  }

  func rapido() {
    guard let p = QLPreviewPanel.shared() else { return }
    if p.isVisible {
      p.close()
      return
    }
    previews = n.seleccionOrdenada
    guard !previews.isEmpty else { return }
    n.enfocarPanel()
    p.makeKeyAndOrderFront(nil)
    p.reloadData()
  }
  // Navegador lo llama cada vez que cambia la selección.
  func actualizarRapido() {
    avisarSeleccionAccesible()
    guard QLPreviewPanel.sharedPreviewPanelExists(),
      let p = QLPreviewPanel.shared(), p.isVisible, p.dataSource as? Panel === self
    else { return }
    let nuevos = n.seleccionOrdenada
    guard !nuevos.isEmpty else {
      p.close()
      return
    }
    previews = nuevos
    p.reloadData()
  }
  override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
  override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = self
    panel.delegate = self
  }
  override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = nil
    panel.delegate = nil
  }
  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previews.count }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    previews[index] as NSURL
  }
  func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
    guard event.type == .keyDown else { return false }
    if previews.count > 1 && (event.keyCode == 123 || event.keyCode == 124) {
      return false
    }
    guard [115, 119, 123, 124, 125, 126].contains(event.keyCode) else {
      return false
    }
    keyDown(with: event)
    return true
  }
  func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!)
    -> NSRect
  {
    guard let url = item?.previewItemURL, let w = window,
      let i = n.visibles.firstIndex(where: { $0.url.clave == url.clave })
    else { return .zero }
    // Encoge y abre sobre el ícono cuadrado del elemento (no sobre la barra ancha de la fila).
    let local: NSRect
    if n.vista.iconos {
      local = marcoIcono(i)
    } else {
      let r = caja(i)
      let t = n.tabla(ancho)
      let altoFila = CGFloat(n.vista.alturaFila)
      let icSize = min(20, max(16, altoFila - 6))
      local = NSRect(
        x: 21 + sangria(i, t), y: r.minY + floor((altoFila - icSize) / 2),
        width: icSize, height: icSize)
    }
    guard visibleRect.intersects(local) else { return .zero }
    let enVentana = convert(local.intersection(visibleRect), to: nil)
    return w.convertToScreen(enVentana)
  }
}
