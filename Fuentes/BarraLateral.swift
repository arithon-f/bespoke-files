// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Seccion: String, CaseIterable, Codable {
  case favoritos, nube, discos, red
  var nombre: String {
    switch self {
    case .favoritos: return tr("Favoritos")
    case .nube: return tr("Nube")
    case .discos: return tr("Dispositivos")
    case .red: return tr("Red SMB")
    }
  }
}

// La identidad de una fila incluye la sección. Una unidad también puede estar en Favoritos.
struct FilaLateral: Equatable {
  let seccion: Seccion
  let ruta: String?
  init(_ seccion: Seccion, _ ubicacion: Ubicacion? = nil) {
    self.seccion = seccion
    ruta = ubicacion?.url.clave
  }
  var clave: String { seccion.rawValue + "|" + (ruta ?? "") }
}

struct AjustesLateral: Codable {
  var secciones = Seccion.allCases
  var orden: [String: [String]] = [:]
  var alias: [String: String] = [:]
  var simbolos: [String: String] = [:]
  var colores: [String: Int] = [:]
  static let llave = "lateral.v1"

  init() {}
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    secciones = try c.decodeIfPresent([Seccion].self, forKey: .secciones) ?? Seccion.allCases
    orden = try c.decodeIfPresent([String: [String]].self, forKey: .orden) ?? [:]
    alias = try c.decodeIfPresent([String: String].self, forKey: .alias) ?? [:]
    simbolos = try c.decodeIfPresent([String: String].self, forKey: .simbolos) ?? [:]
    colores = try c.decodeIfPresent([String: Int].self, forKey: .colores) ?? [:]
  }

  static func leer(_ valores: UserDefaults) -> Self {
    guard let datos = valores.data(forKey: llave),
      let guardado = try? JSONDecoder().decode(Self.self, from: datos),
      Set(guardado.secciones) == Set(Seccion.allCases),
      guardado.secciones.count == Seccion.allCases.count
    else { return Self() }
    return guardado
  }
  func guardar(_ valores: UserDefaults) {
    if let data = try? JSONEncoder().encode(self) { valores.set(data, forKey: Self.llave) }
  }
  func nombre(_ seccion: Seccion, _ u: Ubicacion? = nil) -> String {
    alias[FilaLateral(seccion, u).clave] ?? u?.nombre ?? seccion.nombre
  }
  func simbolo(_ seccion: Seccion, _ u: Ubicacion) -> String {
    simbolos[FilaLateral(seccion, u).clave] ?? u.simbolo
  }
  func color(_ seccion: Seccion, _ u: Ubicacion) -> Int {
    colores[FilaLateral(seccion, u).clave] ?? u.color
  }
  mutating func nombrar(_ fila: FilaLateral, _ texto: String) {
    let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    alias[fila.clave] = limpio.isEmpty ? nil : limpio
  }
  mutating func definirSimbolo(_ fila: FilaLateral, _ sym: String) {
    simbolos[fila.clave] = sym
  }
  mutating func definirColor(_ fila: FilaLateral, _ rgb: Int) {
    colores[fila.clave] = rgb
  }
  mutating func restaurarEstilo(_ fila: FilaLateral) {
    simbolos[fila.clave] = nil
    colores[fila.clave] = nil
  }
}

extension Navegador {
  func filas(_ s: Seccion) -> [Ubicacion] {
    let items: [Ubicacion]
    switch s {
    case .favoritos: return favoritos
    case .nube: items = nube
    case .discos: items = discos
    case .red: items = redCompleta()
    }
    guard let orden = lateral.orden[s.rawValue] else { return items }
    return items.sorted {
      (orden.firstIndex(of: $0.url.clave) ?? Int.max)
        < (orden.firstIndex(of: $1.url.clave) ?? Int.max)
    }
  }
  var gruposVisibles: [Seccion] {
    lateral.secciones.filter {
      !ajustes.seccionesOcultas.contains($0) && ($0 == .red || $0 == .favoritos || !filas($0).isEmpty)
    }
  }
  func vecina(_ fila: FilaLateral, _ delta: Int) -> FilaLateral? {
    let lista =
      fila.ruta == nil
      ? gruposVisibles.map { FilaLateral($0) }
      : filas(fila.seccion).map { FilaLateral(fila.seccion, $0) }
    guard let pos = lista.firstIndex(of: fila), lista.indices.contains(pos + delta) else {
      return nil
    }
    return lista[pos + delta]
  }
  @discardableResult func mover(_ origen: FilaLateral, _ destino: FilaLateral, despues: Bool)
    -> Bool
  {
    guard origen != destino else { return false }
    if origen.ruta == nil && destino.ruta == nil {
      var todas = lateral.secciones.filter { $0 != origen.seccion }
      guard let i = todas.firstIndex(of: destino.seccion) else { return false }
      todas.insert(origen.seccion, at: i + (despues ? 1 : 0))
      lateral.secciones = todas
      return true
    }
    guard origen.seccion == destino.seccion, let desde = origen.ruta, let hasta = destino.ruta
    else { return false }
    let s = origen.seccion
    var lista = filas(s)
    guard let i = lista.firstIndex(where: { $0.url.clave == desde }) else { return false }
    let item = lista.remove(at: i)
    guard let j = lista.firstIndex(where: { $0.url.clave == hasta }) else { return false }
    lista.insert(item, at: j + (despues ? 1 : 0))
    if s == .favoritos {
      favoritos = lista
      guardarFavoritos()
    } else {
      // Conserva los espacios de las unidades que están desconectadas.
      let visibles = lista.map { $0.url.clave }
      var todas = lateral.orden[s.rawValue] ?? []
      todas += visibles.filter { !todas.contains($0) }
      var iterador = visibles.makeIterator()
      lateral.orden[s.rawValue] = todas.map { visibles.contains($0) ? (iterador.next() ?? $0) : $0 }
    }
    return true
  }
  // La misma regla que la lista: mover en el mismo volumen, copiar entre volúmenes o al sacar algo
  // de iCloud Drive o de una cuenta de Google Drive (moverlo lo quitaría de la nube);
  // ⌥ obliga a copiar y ⌘ obliga a mover.
  static func copiaAlSoltar(mismoVolumen: Bool, opcion: Bool, comando: Bool) -> Bool {
    opcion || (!mismoVolumen && !comando)
  }
  func copiaAlSoltar(_ urls: [URL], en destino: URL, opcion: Bool, comando: Bool) -> Bool {
    Self.copiaAlSoltar(
      mismoVolumen: ArrastreArchivos.leer(destino, urls).mismoVolumen, opcion: opcion, comando: comando)
  }
  func soltar(_ urls: [URL], en carpeta: URL, copiar: Bool? = nil, mover: Bool? = nil) {
    let archivos = urls.filter { $0.isFileURL }
    guard !archivos.isEmpty else { return }
    // Aquí ya se soltó: se espera un poco más que mientras se arrastra.
    guard let d = ArrastreArchivos(archivos).destino(carpeta, espera: 2) else {
      avisar(tr("«%@» no responde. Vuelve a intentarlo en un momento.", nombre(carpeta)))
      return
    }
    let limpios = archivos.filter { $0.clave != d.real.clave }
    guard !limpios.isEmpty else { return }
    if Papelera.esPapelera(d.real) {
      moverAPapelera(limpios, confirmarPapelera: false)
      return
    }
    let teclas = NSEvent.modifierFlags
    let copia = Self.copiaAlSoltar(
      mismoVolumen: d.mismoVolumen, opcion: copiar ?? teclas.contains(.option),
      comando: mover ?? teclas.contains(.command))
    ejecutar(copia ? .copiar(d.real) : .mover(d.real), limpios)
  }
  // Lo que el cursor anuncia mientras se arrastra: los elementos del portapapeles de arrastre se leen
  // una vez y se recuerdan mientras dure ese arrastre.
  func propuestaSoltar(en carpeta: URL) -> DropProposal {
    let portapapeles = NSPasteboard(name: .drag)
    let arrastre: ArrastreArchivos
    if let c = arrastreActual, c.cambio == portapapeles.changeCount {
      arrastre = c.arrastre
    } else {
      arrastre = ArrastreArchivos(leerURLs(portapapeles))
      arrastreActual = (portapapeles.changeCount, arrastre)
    }
    guard let d = arrastre.destino(carpeta) else { return DropProposal(operation: .forbidden) }
    if Papelera.esPapelera(d.real) { return DropProposal(operation: .move) }
    if d.soloLectura { return DropProposal(operation: .forbidden) }
    let teclas = NSEvent.modifierFlags
    if arrastre.yaEstan(en: d.real) && !teclas.contains(.option) {
      return DropProposal(operation: .forbidden)
    }
    let copia = Self.copiaAlSoltar(
      mismoVolumen: d.mismoVolumen, opcion: teclas.contains(.option) || d.origenSoloLectura,
      comando: teclas.contains(.command) && !d.origenSoloLectura)
    return DropProposal(operation: copia ? .copy : .move)
  }
}
private var arrastreActual: (cambio: Int, arrastre: ArrastreArchivos)?

/// Lo que hay que saber del disco para soltar en una carpeta.
struct DestinoSoltar {
  let real: URL
  let soloLectura: Bool
  let origenSoloLectura: Bool
  /// Mismo volumen y sin sacar nada de su cuenta de nube: lo natural es mover.
  let mismoVolumen: Bool
}

/// Los archivos de un arrastre. El disco se lee una sola vez por carpeta y fuera del hilo principal: si
/// el volumen no responde, `destino` devuelve nil tras una espera corta y la respuesta queda para la
/// próxima pregunta.
final class ArrastreArchivos {
  let urls: [URL]
  let claves: Set<String>
  private let padres: Set<String>
  /// Un elemento por carpeta de origen: los demás comparten su volumen y su cuenta de nube.
  private let muestras: [URL]
  private var listos = [String: DestinoSoltar]()
  private var pendientes = Set<String>()
  /// Costura para las pruebas: hace de volumen que no responde.
  static var leer: (URL, [URL]) -> DestinoSoltar = { carpeta, muestras in
    let real = Operaciones.destinoReal(carpeta)
    return DestinoSoltar(
      real: real, soloLectura: Operaciones.soloLectura(real),
      origenSoloLectura: !muestras.isEmpty && muestras.allSatisfy(Operaciones.soloLectura),
      mismoVolumen: muestras.allSatisfy {
        mismoVolumen($0, real) && !Nube.saleDeLaNube($0, hacia: real)
      })
  }
  init(_ urls: [URL]) {
    self.urls = urls
    claves = Set(urls.map(\.clave))
    var vistos = Set<String>()
    muestras = urls.filter { vistos.insert($0.deletingLastPathComponent().clave).inserted }
    padres = vistos
  }
  func yaEstan(en carpeta: URL) -> Bool { padres == [carpeta.clave] }
  func destino(_ carpeta: URL, espera: TimeInterval = 0.2) -> DestinoSoltar? {
    let k = carpeta.clave
    if let listo = listos[k] { return listo }
    guard !pendientes.contains(k), pendientes.count < 4 else { return nil }
    pendientes.insert(k)
    let semaforo = DispatchSemaphore(value: 0)
    var leido: DestinoSoltar?
    DispatchQueue.global(qos: .userInteractive).async { [muestras, leer = Self.leer] in
      let d = leer(carpeta, muestras)
      leido = d
      semaforo.signal()
      DispatchQueue.main.async {
        self.listos[k] = d
        self.pendientes.remove(k)
      }
    }
    guard semaforo.wait(timeout: .now() + espera) == .success else { return nil }
    listos[k] = leido
    return leido
  }
}

func extraerURLs(_ proveedores: [NSItemProvider], listo: @escaping ([URL]) -> Void) {
  let grupo = DispatchGroup()
  let candado = NSLock()
  var urls = [URL?](repeating: nil, count: proveedores.count)
  for (i, p) in proveedores.enumerated() where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
    grupo.enter()
    p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { dato, _ in
      defer { grupo.leave() }
      let u: URL?
      if let data = dato as? Data {
        u = URL(dataRepresentation: data, relativeTo: nil)
      } else if let url = dato as? URL {
        u = url
      } else if let str = dato as? String {
        u = URL(string: str)
      } else {
        u = nil
      }
      if let u, u.isFileURL {
        candado.lock()
        urls[i] = u
        candado.unlock()
      }
    }
  }
  grupo.notify(queue: .main) { listo(urls.compactMap { $0 }) }
}

final class ResorteArrastre: ObservableObject {
  private var trabajo: DispatchWorkItem?
  func programar(retraso: TimeInterval, accion: @escaping () -> Void) {
    cancelar()
    let item = DispatchWorkItem(block: accion)
    trabajo = item
    DispatchQueue.main.asyncAfter(deadline: .now() + retraso, execute: item)
  }
  func cancelar() {
    trabajo?.cancel()
    trabajo = nil
  }
  deinit { cancelar() }
}

struct SoltarRuta: DropDelegate {
  let n: Navegador
  let destinoURL: URL
  let resorte: ResorteArrastre
  @Binding var activo: Bool
  private var valido: Bool { destinoURL.clave != n.url.clave }
  func validateDrop(info: DropInfo) -> Bool {
    valido && info.hasItemsConforming(to: [.fileURL])
  }
  func dropEntered(info: DropInfo) {
    let ok = validateDrop(info: info)
    activo = ok
    if ok {
      resorte.programar(retraso: 0.7) { [n, destinoURL] in
        if n.url.clave != destinoURL.clave {
          n.ir(destinoURL)
        }
      }
    }
  }
  func dropExited(info: DropInfo) {
    activo = false
    resorte.cancelar()
  }
  func dropUpdated(info: DropInfo) -> DropProposal? {
    guard validateDrop(info: info) else {
      activo = false
      resorte.cancelar()
      return DropProposal(operation: .forbidden)
    }
    return n.propuestaSoltar(en: destinoURL)
  }
  func performDrop(info: DropInfo) -> Bool {
    activo = false
    resorte.cancelar()
    guard valido else { return false }
    let archivos = info.itemProviders(for: [.fileURL])
    guard !archivos.isEmpty else { return false }
    let teclas = NSEvent.modifierFlags
    extraerURLs(archivos) { urls in
      n.soltar(
        urls, en: destinoURL, copiar: teclas.contains(.option), mover: teclas.contains(.command))
    }
    return true
  }
}

/// Menú contextual AppKit sobre filas de SwiftUI: permite usar DINish (formatoContextual)
/// sin interceptar clics izquierdos, arrastres ni zonas de soltar.
final class VistaMenuContextual: NSView {
  var construir: (() -> NSMenu)?
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let e = NSApp.currentEvent else { return nil }
    let esDerecho =
      e.type == .rightMouseDown
      || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
    return esDerecho ? super.hitTest(point) : nil
  }
  override func menu(for event: NSEvent) -> NSMenu? { construir?() }
}

struct MenuContextualLateral: NSViewRepresentable {
  let construir: () -> NSMenu
  func makeNSView(context: Context) -> VistaMenuContextual {
    let v = VistaMenuContextual()
    v.construir = construir
    return v
  }
  func updateNSView(_ v: VistaMenuContextual, context: Context) {
    v.construir = construir
  }
}

extension Lateral {
  func agregarEdicion(a m: NSMenu, _ s: Seccion, _ item: Ubicacion? = nil) {
    let fila = FilaLateral(s, item)
    m.opcion(
      item == nil
        ? tr("Cambiar nombre de la sección…") : tr("Cambiar nombre en la barra lateral…")
    ) {
      if let nuevo = pedir(tr("Nombre en la barra lateral"), inicial: n.lateral.nombre(s, item)) {
        n.lateral.nombrar(fila, nuevo)
      }
    }
    if n.lateral.alias[fila.clave] != nil {
      m.opcion(tr("Restaurar nombre original")) { n.lateral.nombrar(fila, "") }
    }
    if item != nil {
      m.opcion(tr("Cambiar ícono y color…")) {
        DispatchQueue.main.async { editandoEstilo = fila.clave }
      }
      if n.lateral.simbolos[fila.clave] != nil || n.lateral.colores[fila.clave] != nil {
        m.opcion(tr("Restaurar ícono y color")) { n.lateral.restaurarEstilo(fila) }
      }
    }
    if let otra = n.vecina(fila, -1) {
      m.opcion(item == nil ? tr("Subir sección") : tr("Subir")) {
        n.mover(fila, otra, despues: false)
      }
    }
    if let otra = n.vecina(fila, 1) {
      m.opcion(item == nil ? tr("Bajar sección") : tr("Bajar")) {
        n.mover(fila, otra, despues: true)
      }
    }
  }

  func menuSeccion(_ s: Seccion) -> NSMenu {
    let m = NSMenu()
    m.formatoContextual()
    agregarEdicion(a: m, s)
    return m
  }

  func menuFila(_ s: Seccion, _ u: Ubicacion) -> NSMenu {
    let m = NSMenu()
    m.formatoContextual()
    if u.desconectado, let rec = u.recursoRemoto {
      m.opcion(tr("Conectar")) { n.montar(rec) }
      m.separar()
      m.opcion(tr("Quitar servidor fijado")) { n.quitarServidorFijado(rec) }
      return m
    }
    if u.esArchivo {
      m.opcion(tr("Abrir")) { n.activarLateral(u, otraPestana: false) }
      m.opcion(tr("Mostrar en carpeta contenedora")) {
        n.ir(u.url.deletingLastPathComponent(), enfocar: u.url)
      }
      n.opcionesDaisyDisk(m, u.url, carpeta: false)
    } else {
      m.opcion(tr("Abrir en otra pestaña")) { n.abrirPestana(u.url, reutilizar: false) }
      m.opcion(tr("Abrir en ventana nueva")) { n.abrirEnNuevaVentana(u.url) }
      if !Papelera.esPapelera(u.url) {
        m.opcion(tr("Abrir carpeta en Terminal")) { n.abrirEnTerminal(u.url) }
        n.opcionesDaisyDisk(m, u.url)
      }
    }
    m.separar()
    m.opcion(tr("Obtener información")) { n.informacion([u.url]) }
    m.separar()
    agregarEdicion(a: m, s, u)
    if Papelera.esPapelera(u.url) {
      m.separar()
      let vaciar = m.opcion(
        tr("Vaciar Papelera…"), validar: { Papelera.tieneContenido() }
      ) { n.vaciarPapelera() }
      vaciar.isEnabled = Papelera.tieneContenido()
    }
    if s == .favoritos {
      m.separar()
      m.opcion(tr("Quitar de favoritos")) { n.favorito(u.url) }
    }
    if s == .red, u.recursoRemoto != nil {
      m.separar()
      m.opcion(
        n.estaFijado(u)
          ? tr("Quitar servidor fijado") : tr("Fijar servidor en la barra lateral")
      ) { n.fijarServidor(u) }
    }
    if u.expulsable {
      m.separar()
      m.opcion(tr("Expulsar")) { n.expulsar(u.url) }
    }
    return m
  }
}
