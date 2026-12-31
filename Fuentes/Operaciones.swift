// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import Combine
import Darwin

final class EstadoCorte: ObservableObject {
  static let compartido = EstadoCorte()
  /// El portapapeles cuyas ventanas comparten el corte; las pruebas ponen uno propio.
  static var portapapeles = NSPasteboard.general
  @Published var cortados = [URL]()
  var cambioCorte = -1
}

/// Costura para las pruebas: recibe el aviso en vez de mostrarlo.
var alAvisar: ((String) -> Void)?
/// Costura para las pruebas: responde el diálogo de conflicto (origen, existente, restantes).
var alPreguntarConflicto: ((URL, URL, Int) -> (PoliticaConflicto?, Bool))?
/// Costura para las pruebas: recibe la pregunta de conflicto abierta para responderla cuando quiera.
var alPresentarConflicto: ((PreguntaConflicto) -> Void)?
/// Muestra el aviso en cuanto termine lo que se está haciendo: dentro de un bloque de la cola principal,
/// un cuadro abierto la dejaría sin atender. Si ya hay otro cuadro abierto, espera a que se cierre.
/// Con `reintentar`, ofrece además repetir solo lo que falló.
func avisar(_ texto: String, reintentar: (() -> Void)? = nil) {
  if let alAvisar { return alAvisar(texto) }
  RunLoop.main.perform {
    let a = NSAlert()
    a.messageText = "Bespoke Files"
    a.informativeText = texto
    if let reintentar {
      a.addButton(withTitle: tr("Aceptar"))
      a.addButton(withTitle: tr("Reintentar lo que falló"))
      if a.runModal() == .alertSecondButtonReturn { reintentar() }
    } else {
      a.runModal()
    }
  }
}
/// Costura para las pruebas: responde la confirmación en vez de mostrarla.
var alConfirmar: ((String) -> Bool)?
func confirmar(_ pregunta: String, boton: String, destructivo: Bool = false) -> Bool {
  if let alConfirmar { return alConfirmar(pregunta) }
  let a = NSAlert()
  a.messageText = pregunta
  let b1 = a.addButton(withTitle: boton)
  if destructivo { b1.hasDestructiveAction = true }
  a.addButton(withTitle: tr("Cancelar"))
  return a.runModal() == .alertFirstButtonReturn
}
/// Costura para las pruebas: responde si se usa la extensión nueva (true), se conserva la anterior
/// (false) o se cancela (nil).
var alPreguntarExtension: ((String, String) -> Bool?)?
/// Como Finder, pregunta antes de cambiar o quitar la extensión de un archivo. Devuelve el nombre que
/// hay que usar, o nil si se cancela. Las carpetas no preguntan. Se llama en el hilo principal.
func confirmarExtension(de u: URL, a nuevo: String) -> String? {
  let antes = u.pathExtension
  let despues = (nuevo as NSString).pathExtension
  guard !antes.isEmpty, antes.caseInsensitiveCompare(despues) != .orderedSame,
    !Operaciones.quedaVacioAntesDeExtension(u, nuevo)
  else { return nuevo }
  let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
  if v?.isDirectory == true && v?.isPackage != true { return nuevo }
  let conservado = (despues.isEmpty ? nuevo : (nuevo as NSString).deletingPathExtension) + "." + antes
  let usar: Bool?
  if let alPreguntarExtension {
    usar = alPreguntarExtension(antes, despues)
  } else {
    let a = NSAlert()
    a.messageText =
      despues.isEmpty
      ? tr("¿Quieres quitar la extensión «.%@»?", antes)
      : tr("¿Quieres cambiar la extensión de «.%@» a «.%@»?", antes, despues)
    a.informativeText = tr("Si la cambias, el documento podría abrirse con otra aplicación.")
    a.addButton(withTitle: tr("Conservar «.%@»", antes))
    a.addButton(withTitle: despues.isEmpty ? tr("Quitar") : tr("Usar «.%@»", despues))
    a.addButton(withTitle: tr("Cancelar"))
    switch a.runModal() {
    case .alertFirstButtonReturn: usar = false
    case .alertSecondButtonReturn: usar = true
    default: usar = nil
    }
  }
  return usar.map { $0 ? nuevo : conservado }
}
/// Costura para las pruebas: responde el diálogo de `pedir`.
var alPedir: ((String) -> String?)?
func pedir(_ titulo: String, inicial: String) -> String? {
  if let alPedir { return alPedir(titulo) }
  let a = NSAlert()
  a.messageText = titulo
  let t = NSTextField(string: inicial)
  t.frame = NSRect(x: 0, y: 0, width: 385, height: 26)
  a.accessoryView = t
  a.addButton(withTitle: tr("Aceptar"))
  a.addButton(withTitle: tr("Cancelar"))
  a.window.initialFirstResponder = t
  return a.runModal() == .alertFirstButtonReturn ? t.stringValue : nil
}

/// Sonidos del sistema de Finder al enviar a la Papelera o vaciarla, respetando el ajuste
/// «Reproducir efectos de sonido de interfaz» de macOS.
enum SonidoSistema {
  private static var actual: NSSound?
  private static let raiz =
    "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds"
  static let rutaPapelera = raiz + "/finder/move to trash.aif"
  static let rutaPapeleraRespaldo = raiz + "/dock/drag to trash.aif"
  static let rutaVaciar = raiz + "/finder/empty trash.aif"

  static var efectosActivos: Bool {
    guard
      let v = CFPreferencesCopyAppValue(
        "com.apple.sound.uiaudio.enabled" as CFString, kCFPreferencesAnyApplication)
    else { return true }
    if let n = v as? NSNumber { return n.boolValue }
    return true
  }

  static func reproducirPapelera(vaciar: Bool) {
    guard NSApp.activationPolicy() == .regular, efectosActivos else { return }
    let rutas = vaciar ? [rutaVaciar] : [rutaPapelera, rutaPapeleraRespaldo]
    for ruta in rutas {
      if let sonido = NSSound(contentsOfFile: ruta, byReference: true) {
        actual?.stop()
        actual = sonido
        sonido.play()
        return
      }
    }
  }
}

struct Fallo: LocalizedError {
  let motivo: String
  /// Falso si volver a intentarlo daría siempre lo mismo.
  let repetible: Bool
  var errorDescription: String? { motivo }
  init(_ s: String, repetible: Bool = true) { (motivo, self.repetible) = (s, repetible) }
}

/// Un paso del historial que ya no se puede deshacer ni rehacer nunca: se informa y se quita.
struct PasoPerdido: LocalizedError {
  let motivo: String
  var errorDescription: String? { motivo }
  init(_ s: String) { motivo = s }
}

/// Identidad de un elemento que se mantiene al reiniciar el Mac y al volver a conectar su disco.
struct IdentidadArchivo: Codable {
  enum Estado {
    case igual
    /// Con el disco conectado, el elemento ya no está o es otro.
    case perdido
    /// No se puede saber ahora, pero más tarde sí.
    case pendiente(Error)
  }

  private let volumen: String
  private let nodo: UInt64
  private let segundos: Int
  private let nanos: Int
  // En exFAT un archivo vacío cambia de número al recibir contenido; este vale mientras siga montado.
  private let sesion: Data?

  init?(_ u: URL) {
    var st = stat()
    guard lstat(u.path, &st) == 0, let v = Self.volumen(u) else { return nil }
    volumen = v
    nodo = st.st_ino
    segundos = st.st_birthtimespec.tv_sec
    nanos = st.st_birthtimespec.tv_nsec
    sesion = Self.deSesion(u)
  }

  static func deSesion(_ u: URL) -> Data? {
    (try? URL(fileURLWithPath: u.path, isDirectory: u.hasDirectoryPath)
      .resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) as? Data
  }

  /// UUID del volumen; un recurso de red no tiene y se reconoce por su dirección.
  static func volumen(_ u: URL) -> String? {
    if let id = try? URL(fileURLWithPath: u.path, isDirectory: u.hasDirectoryPath)
      .resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    {
      return id
    }
    // statfs sigue los enlaces, así que de uno se mira la carpeta que lo contiene.
    var nodo = stat()
    let esEnlace = lstat(u.path, &nodo) == 0 && nodo.st_mode & S_IFMT == S_IFLNK
    var st = statfs()
    guard statfs((esEnlace ? u.deletingLastPathComponent() : u).path, &st) == 0 else { return nil }
    return withUnsafeBytes(of: &st.f_mntfromname) {
      String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
  }

  func coincide(_ otra: IdentidadArchivo) -> Bool {
    volumen == otra.volumen && segundos == otra.segundos && nanos == otra.nanos
      && (nodo == otra.nodo || (sesion != nil && sesion == otra.sesion))
  }

  func estado(en u: URL) -> Estado {
    var st = stat()
    let codigo = lstat(u.path, &st) == 0 ? 0 : errno
    if codigo == 0, let actual = IdentidadArchivo(u) {
      if coincide(actual) { return .igual }
      if actual.volumen == volumen { return .perdido }
    } else {
      guard codigo == ENOENT else {
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(codigo == 0 ? EIO : codigo))
        return .pendiente(Fallo(u.lastPathComponent + " · " + error.localizedDescription))
      }
      var padre = u.deletingLastPathComponent()
      while padre.path != "/", !Operaciones.existeEnDisco(padre) {
        padre = padre.deletingLastPathComponent()
      }
      if Self.volumen(padre) == volumen { return .perdido }
    }
    return .pendiente(
      Fallo(tr("El disco de «%@» no está conectado. Conéctalo y vuelve a intentarlo.", u.lastPathComponent)))
  }
}

enum PoliticaConflicto: Equatable {
  case conservar, reemplazar, omitir
}

/// Lo que identifica al elemento que se mostró al preguntar, para saber si sigue siendo el mismo.
struct Huella {
  struct Nodo: Equatable {
    let volumen: dev_t, nodo: ino_t, tipo: mode_t, tamano: off_t, segundos: Int, micros: Int
  }
  struct Interior: Equatable {
    let tipo: mode_t, tamano: off_t, segundos: Int, micros: Int
  }
  enum Dentro { case nada, paquetes, todo }
  private let propio: Nodo
  /// nil si no se recorrió.
  private let dentro: [String: Interior]?

  /// `limite` acota la lectura de lo que hay dentro: algo muy grande o muy lento se reconoce solo por fuera.
  init?(_ u: URL, dentro que: Dentro = .paquetes, limite: Date = Date().addingTimeInterval(1)) {
    guard let propio = Self.propio(u) else { return nil }
    self.propio = propio
    let recorrer = propio.tipo == S_IFDIR && (que == .todo || (que == .paquetes && !Operaciones.esCarpeta(u)))
    dentro = recorrer ? Self.interior(u, limite: limite) : nil
  }

  /// Lo que hay ahora en esa ruta es lo mismo que se vio.
  func vale(para u: URL) -> Bool {
    Self.propio(u) == propio && (dentro == nil || Self.interior(u) == dentro)
  }

  private static func propio(_ u: URL) -> Nodo? {
    var st = stat()
    guard lstat(u.path, &st) == 0 else { return nil }
    // Un servidor puede redondear las fechas a 100 ns al releerlas.
    return Nodo(
      volumen: st.st_dev, nodo: st.st_ino, tipo: st.st_mode & S_IFMT, tamano: st.st_size,
      segundos: st.st_mtimespec.tv_sec, micros: st.st_mtimespec.tv_nsec / 1000)
  }

  /// Lo que hay dentro de una carpeta: guardar algo más adentro no cambia la fecha de la carpeta. nil si no
  /// se alcanzó a leer todo antes del límite.
  static func interior(_ u: URL, limite: Date? = nil) -> [String: Interior]? {
    var todo = [String: Interior]()
    guard let e = FileManager.default.enumerator(atPath: u.path) else { return todo }
    for case let ruta as String in e {
      if let limite, todo.count >= 20_000 || Date() > limite { return nil }
      var st = stat()
      guard lstat(u.path + "/" + ruta, &st) == 0, !ruta.hasSuffix(".DS_Store") else { continue }
      let tipo = st.st_mode & S_IFMT
      todo[ruta] =
        tipo == S_IFDIR
        ? Interior(tipo: tipo, tamano: 0, segundos: 0, micros: 0)
        : Interior(
          tipo: tipo, tamano: st.st_size, segundos: st.st_mtimespec.tv_sec,
          micros: st.st_mtimespec.tv_nsec / 1000)
    }
    return todo
  }
}

/// Pregunta qué hacer con los nombres que ya existen en el destino: uno en un cuadro, varios en una lista.
/// Es una hoja de la ventana que pidió la operación, así que las demás se pueden seguir usando; si esa
/// ventana se cierra, queda por su cuenta.
final class PreguntaConflicto: NSObject {
  enum Clase { case archivo, paquete, carpeta }
  let conflictos: [Conflicto]

  private let respondida = DispatchSemaphore(value: 0)
  private var respuesta: [PoliticaConflicto]?
  // Lo que sigue se usa solo en el hilo principal.
  private(set) var terminada = false
  private var cuadro: NSWindow?
  private var alertaAbierta: NSAlert?
  private var esHoja = false
  private var presentada = false

  static func clase(_ u: URL) -> Clase {
    var st = stat()
    guard lstat(u.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return .archivo }
    return Operaciones.esCarpeta(u) ? .carpeta : .paquete
  }

  init(_ conflictos: [Conflicto]) { self.conflictos = conflictos }

  /// Espera la respuesta fuera del hilo principal: qué hacer con cada conflicto, en orden. nil si se elige
  /// Cancelar o la operación se cancela.
  func esperar(en n: Navegador, _ tarea: TareaOperacion) -> [PoliticaConflicto]? {
    repeat {
      DispatchQueue.main.async {
        guard !self.terminada, !tarea.estaCancelada else { return }
        tarea.esperaRespuesta = true
        self.presentar(en: n)
      }
    } while respondida.wait(timeout: .now() + 0.2) == .timedOut && !tarea.estaCancelada
    DispatchQueue.main.async {
      self.terminada = true
      self.quitar()
      tarea.esperaRespuesta = false
    }
    return tarea.estaCancelada ? nil : respuesta
  }

  func responder(_ politicas: [PoliticaConflicto]?) {
    guard !terminada else { return }
    terminada = true
    respuesta = politicas
    quitar()
    respondida.signal()
  }

  /// Se llama mientras no haya respuesta: abre el cuadro, o lo vuelve a abrir si su ventana se cerró.
  private func presentar(en n: Navegador) {
    if let alPreguntarConflicto { return responder(preguntarUnoPorUno(alPreguntarConflicto)) }
    if let alPresentarConflicto {
      if !presentada { alPresentarConflicto(self) }
      presentada = true
      return
    }
    if cuadro != nil {
      guard n.detenido, esHoja else { return }
      quitar()
    }
    let ventana = n.detenido ? nil : n.ventana.flatMap { $0.isVisible ? $0 : nil }
    // Otra hoja abierta en la misma ventana: esta espera a que se cierre.
    guard ventana?.attachedSheet == nil else { return }
    let w = construir(grafito: n.grafito, ajustes: n.ajustes)
    cuadro = w
    esHoja = ventana != nil
    w.preventsApplicationTerminationWhenModal = false
    if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    if let ventana {
      ventana.beginSheet(w) { [weak self] _ in
        // La ventana se cerró con la hoja puesta: no hay respuesta y se vuelve a abrir por su cuenta.
        if let self, self.cuadro === w { self.quitar() }
      }
    } else {
      w.level = .floating
      w.center()
      w.makeKeyAndOrderFront(nil)
    }
  }

  /// Costura de las pruebas: una respuesta por conflicto, o una para todos los de la misma clase.
  private func preguntarUnoPorUno(
    _ preguntar: (URL, URL, Int) -> (PoliticaConflicto?, Bool)
  ) -> [PoliticaConflicto]? {
    var respuestas = [PoliticaConflicto](), paraTodos = [(clases: (Clase, Clase), politica: PoliticaConflicto)]()
    for (i, c) in conflictos.enumerated() {
      if let g = paraTodos.first(where: { $0.clases == c.clases }) {
        respuestas.append(g.politica)
        continue
      }
      let (politica, todos) = preguntar(
        c.origen, c.existente, conflictos[i...].filter { $0.clases == c.clases }.count)
      guard let politica else { return nil }
      respuestas.append(politica)
      if todos { paraTodos.append((c.clases, politica)) }
    }
    return respuestas
  }

  private func quitar() {
    guard let w = cuadro else { return }
    cuadro = nil
    alertaAbierta = nil
    w.sheetParent?.endSheet(w)
    w.orderOut(nil)
  }

  func construir(grafito: Bool, ajustes: AjustesApp) -> NSWindow {
    if conflictos.count == 1 {
      let a = alerta()
      a.layout()
      alertaAbierta = a
      return a.window
    }
    let modelo = ModeloConflictos(conflictos) { [weak self] in self?.responder($0) }
    let w = NSWindow(
      contentViewController: NSHostingController(
        rootView: VistaConflictos(modelo: modelo, grafito: grafito, ajustes: ajustes)))
    w.styleMask = [.titled]
    w.title = "Bespoke Files"
    w.appearance = NSAppearance(named: .darkAqua)
    w.isReleasedWhenClosed = false
    return w
  }

  @objc private func pulsar(_ boton: NSButton) {
    let i = boton.tag - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    let opciones = conflictos[0].opciones
    responder(opciones.indices.contains(i) ? [opciones[i]] : nil)
  }

  /// El cuadro para un solo conflicto.
  func alerta() -> NSAlert {
    let c = conflictos[0]
    let a = NSAlert()
    a.messageText = tr(
      "Ya existe «%@» en «%@»", c.origen.lastPathComponent,
      c.existente.deletingLastPathComponent().titulo)
    var texto = tr("Origen: %@", c.resumenes.origen) + "\n" + tr("Existente: %@", c.resumenes.existente) + "\n"
    if !c.permiteReemplazar {
      texto += tr("Uno es un archivo y el otro una carpeta, así que no se pueden reemplazar entre sí.")
    } else if c.combinar {
      texto += tr("Al combinar, los archivos con el mismo nombre serán reemplazados. No se puede deshacer.")
    } else {
      texto += tr("Reemplazar no se puede deshacer.")
    }
    a.informativeText = texto
    // El primer botón responde a Return: nunca el que reemplaza.
    var botones = c.opciones.map { a.addButton(withTitle: c.titulo($0)) }
    let cancelar = a.addButton(withTitle: tr("Cancelar"))
    cancelar.keyEquivalent = "\u{1b}"
    botones.append(cancelar)
    for b in botones {
      b.target = self
      b.action = #selector(pulsar)
    }
    return a
  }
}

struct Traslado {
  let origen: URL
  let destino: URL
  let soloEliminar: Bool
  var etiqueta: String
  // Distingue cada paso para encontrar su entrada en el historial aunque otra haya entrado después.
  let ficha = UUID()
  private let id: IdentidadArchivo?
  // Al deshacer una creación, dónde quedó en la Papelera.
  let respaldo: URL?
  private let esCarpetaVacia: Bool

  init(_ origen: URL, _ destino: URL, etiqueta: String = tr("Deshacer traslado")) {
    self.origen = origen
    self.destino = destino
    self.soloEliminar = false
    self.etiqueta = etiqueta
    self.id = IdentidadArchivo(destino)
    self.respaldo = nil
    self.esCarpetaVacia = false
  }

  init(creado: URL, etiqueta: String = tr("Deshacer creación")) {
    self.origen = creado
    self.destino = creado
    self.soloEliminar = true
    self.etiqueta = etiqueta
    self.id = IdentidadArchivo(creado)
    self.respaldo = nil
    self.esCarpetaVacia = false
  }

  private init(
    origen: URL, destino: URL, soloEliminar: Bool, etiqueta: String,
    id: IdentidadArchivo?, respaldo: URL?, esCarpetaVacia: Bool
  ) {
    self.origen = origen
    self.destino = destino
    self.soloEliminar = soloEliminar
    self.etiqueta = etiqueta
    self.id = id
    self.respaldo = respaldo
    self.esCarpetaVacia = esCarpetaVacia
  }

  func coincideIdentidadDestino() -> Bool { coincide(en: destino) }

  func coincideIdentidadOrigen() -> Bool { coincide(en: origen) }

  private func coincide(en u: URL) -> Bool {
    if case .igual? = id?.estado(en: u) { return true }
    return false
  }

  /// No está o es otro. Con su disco desconectado no se sabe, así que no cuenta como perdido.
  func perdido(en u: URL) -> Bool {
    if case .perdido = id?.estado(en: u) ?? .perdido { return true }
    return false
  }

  private func comprobar(_ u: URL, _ perdido: (String) -> String) throws {
    switch id?.estado(en: u) ?? .perdido {
    case .igual: return
    case .perdido: throw PasoPerdido(perdido(destino.lastPathComponent))
    case .pendiente(let error): throw error
    }
  }

  static func textoRehacer(_ nombre: String) -> String {
    tr("«%@» ya no está o cambió, así que esa operación no se puede rehacer.", nombre)
  }

  // Paso de rehacer tras devolver el elemento a su origen: guarda la identidad que tiene ahí,
  // que cambia si el traslado cruzaba volúmenes.
  func revertido() -> Traslado {
    Traslado(
      origen: origen, destino: destino, soloEliminar: false, etiqueta: etiqueta,
      id: IdentidadArchivo(origen), respaldo: nil, esCarpetaVacia: false)
  }

  func revertir() throws {
    _ = try revertirConRespaldo()
  }

  func revertirConRespaldo(cancelado: @escaping () -> Bool = { false }) throws -> Traslado? {
    try comprobar(destino) {
      tr("«%@» ya no está o cambió, así que esa operación no se puede deshacer.", $0)
    }
    let fm = FileManager.default
    if !soloEliminar {
      try Operaciones.moverHistorial(destino, origen, cancelado: cancelado)
      return revertido()
    }
    let rv = try? URL(fileURLWithPath: destino.path, isDirectory: destino.hasDirectoryPath)
      .resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
    if rv?.isDirectory == true, rv?.isSymbolicLink != true, rv?.isPackage != true,
      let hijos = try? fm.contentsOfDirectory(atPath: destino.path), hijos.isEmpty,
      rmdir(destino.path) == 0
    {
      return Traslado(
        origen: destino, destino: destino, soloEliminar: true, etiqueta: etiqueta,
        id: nil, respaldo: nil, esCarpetaVacia: true)
    }
    do {
      if Papelera.simularSinPapelera { throw CocoaError(.featureUnsupported) }
      var enPapelera: NSURL?
      try fm.trashItem(at: destino, resultingItemURL: &enPapelera)
      if let resp = enPapelera as URL? {
        return Traslado(
          origen: destino, destino: destino, soloEliminar: true, etiqueta: etiqueta,
          id: IdentidadArchivo(resp), respaldo: resp, esCarpetaVacia: false)
      }
      return nil
    } catch {
      if Papelera.esErrorSinPapelera(error) {
        throw PasoPerdido(
          tr(
            "No se puede deshacer porque este volumen no tiene Papelera y habría que eliminar «%@» de forma permanente. Si quieres eliminarlo, puedes hacerlo a mano.",
            destino.lastPathComponent))
      }
      throw error
    }
  }

  func rehacer(cancelado: @escaping () -> Bool = { false }) throws -> Traslado {
    let fm = FileManager.default
    if !soloEliminar {
      try comprobar(origen, Self.textoRehacer)
      try Operaciones.moverHistorial(origen, destino, cancelado: cancelado)
      return Traslado(origen, destino, etiqueta: etiqueta)
    }
    if esCarpetaVacia {
      try fm.createDirectory(at: destino, withIntermediateDirectories: false)
      return Traslado(creado: destino, etiqueta: etiqueta)
    }
    if let resp = respaldo {
      try comprobar(resp, Self.textoRehacer)
      try Operaciones.moverHistorial(resp, destino, cancelado: cancelado)
      return Traslado(creado: destino, etiqueta: etiqueta)
    }
    throw Fallo(tr("No se puede rehacer esta operación."))
  }
}

// Registro ligero de orígenes para «Sacar de la Papelera» (Put Back).
enum Papelera {
  static let llave = "papelera.origenes.v1"
  static let llaveV2 = "papelera.origenes.v2"
  // Solo para pruebas: hace que deshacer una creación reciba el error de un volumen sin Papelera.
  static var simularSinPapelera = false

  struct Registro: Codable {
    let rutaPapelera: String
    let rutaOriginal: String
    let idArchivo: Data?
    let fecha: Date
    // Los registros de antes de la 1.6 solo tienen idArchivo.
    var identidad: IdentidadArchivo?

    func corresponde(a item: URL) -> Bool {
      if let identidad {
        if case .igual = identidad.estado(en: item) { return true }
        return false
      }
      guard let idArchivo else { return true }
      if IdentidadArchivo.deSesion(item) == idArchivo { return true }
      // La primera mitad es el inodo; la segunda cambia cada vez que se monta el volumen.
      var st = stat()
      guard idArchivo.count == 16, lstat(item.path, &st) == 0 else { return false }
      return withUnsafeBytes(of: &st.st_ino) { idArchivo.prefix(8).elementsEqual($0) }
    }

    /// Ya no hay nada que sacar: el elemento no está y su disco sí.
    var sobra: Bool {
      let item = URL(fileURLWithPath: rutaPapelera)
      var st = stat()
      guard lstat(item.path, &st) != 0, errno == ENOENT else { return false }
      guard let identidad else { return Operaciones.existeEnDisco(item.deletingLastPathComponent()) }
      if case .perdido = identidad.estado(en: item) { return true }
      return false
    }
  }

  // Solo para pruebas: Papeleras de mentira en lugar de la del usuario y las de sus discos.
  static var raicesFijas: [URL]?
  /// Una suite nunca vacía la Papelera de verdad.
  static var vaciadoPermitido: Bool {
    raicesFijas != nil || !ProcessInfo.processInfo.processName.hasPrefix("com.arithon.prueba.")
  }

  static var url: URL {
    if let fija = raicesFijas?.first { return fija }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
  }

  static func esPapelera(_ u: URL) -> Bool { u.clave == url.clave }

  static func todasLasPapeleras() -> [URL] {
    if let raicesFijas { return raicesFijas.filter(Operaciones.existeEnDisco) }
    let fm = FileManager.default
    var resultado = [URL]()
    var vistos = Set<String>()
    let principal = url
    if Operaciones.existeEnDisco(principal) {
      resultado.append(principal)
      vistos.insert(principal.clave)
    }
    let uid = String(getuid())
    let claves: [URLResourceKey] = [.volumeIsReadOnlyKey, .volumeIsLocalKey]
    let montados =
      fm.mountedVolumeURLs(includingResourceValuesForKeys: claves, options: .skipHiddenVolumes) ?? []
    for vol in montados where vol.path.hasPrefix("/Volumes/") {
      let rv = try? vol.resourceValues(forKeys: Set(claves))
      // En un recurso de red, .Trashes es la Papelera de quien comparte ese disco y no la de este Mac.
      if rv?.volumeIsReadOnly == true || rv?.volumeIsLocal == false { continue }
      let trashVol = vol.appendingPathComponent(".Trashes", isDirectory: true)
        .appendingPathComponent(uid, isDirectory: true)
      var esDir: ObjCBool = false
      if fm.fileExists(atPath: trashVol.path, isDirectory: &esDir), esDir.boolValue,
        vistos.insert(trashVol.clave).inserted
      {
        resultado.append(trashVol)
      }
    }
    return resultado
  }

  /// Nombre del disco externo al que pertenece una de `todasLasPapeleras()`.
  static func disco(_ papelera: URL) -> String {
    papelera.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
  }

  /// Lo que muestra la Papelera: lo mismo que elimina «Vaciar», de todos los discos conectados.
  static func listar(ocultos: Bool) throws -> [URL] {
    let principal = url
    return try ([principal] + todasLasPapeleras().filter { $0.clave != principal.clave }).flatMap { dir in
      do {
        return try FileManager.default.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: Array(Entrada.clavesBase),
          options: ocultos ? [] : .skipsHiddenFiles)
      } catch where dir != principal {
        return []
      }
    }
  }

  static func esEnAlgunaPapelera(_ u: URL) -> Bool {
    let padre = u.deletingLastPathComponent().clave
    if let raicesFijas { return raicesFijas.contains { $0.clave == padre } }
    if padre == url.clave { return true }
    let sufijo = "/.Trashes/\(getuid())"
    return padre.hasPrefix("/Volumes/") && padre.hasSuffix(sufijo)
  }

  // Los menús preguntan por cada elemento seleccionado: se decodifica solo cuando cambió.
  private static let candado = NSLock()
  private static var ultimo: (datos: Data, mapa: [String: Registro])?

  private static func leerMapa(_ defaults: UserDefaults) -> [String: Registro] {
    guard let datos = defaults.data(forKey: llaveV2) else { return [:] }
    return candado.withLock {
      if let ultimo, ultimo.datos == datos { return ultimo.mapa }
      guard let mapa = try? JSONDecoder().decode([String: Registro].self, from: datos) else { return [:] }
      ultimo = (datos, mapa)
      return mapa
    }
  }

  static func registrar(origen: URL, enPapelera: URL, defaults: UserDefaults = .standard) {
    anotar(registrar: [(origen, enPapelera)], defaults: defaults)
  }

  /// Escribe de una vez lo que entró a la Papelera y lo que salió de ella: el registro se guarda entero
  /// cada vez, así que hacerlo por elemento era lento.
  static func anotar(
    registrar: [(origen: URL, enPapelera: URL)] = [], olvidar: [URL] = [],
    defaults: UserDefaults = .standard
  ) {
    var mapa = leerMapa(defaults)
    var cambio = !registrar.isEmpty
    for u in olvidar where mapa.removeValue(forKey: u.clave) != nil { cambio = true }
    for (origen, enPapelera) in registrar {
      let clave = enPapelera.clave
      mapa[clave] = Registro(
        rutaPapelera: clave, rutaOriginal: origen.path, idArchivo: IdentidadArchivo.deSesion(enPapelera),
        fecha: Date(), identidad: IdentidadArchivo(enPapelera))
    }
    if !registrar.isEmpty, mapa.count > 400 { mapa = mapa.filter { !$0.value.sobra } }
    if cambio, let data = try? JSONEncoder().encode(mapa) { defaults.set(data, forKey: llaveV2) }

    if var legado = defaults.dictionary(forKey: llave) as? [String: String] {
      let antes = legado.count
      for u in olvidar where esEnAlgunaPapelera(u) { legado.removeValue(forKey: u.lastPathComponent) }
      if legado.count != antes { defaults.set(legado, forKey: llave) }
    }
  }

  static func origen(de item: URL, defaults: UserDefaults = .standard) -> URL? {
    if let reg = leerMapa(defaults)[item.clave] {
      return reg.corresponde(a: item) ? URL(fileURLWithPath: reg.rutaOriginal) : nil
    }
    let legado = defaults.dictionary(forKey: llave) as? [String: String] ?? [:]
    guard let ruta = legado[item.lastPathComponent] else { return nil }
    return URL(fileURLWithPath: ruta)
  }

  static func soportaPapelera(_ u: URL) -> Bool {
    do {
      _ = try FileManager.default.url(
        for: .trashDirectory, in: .userDomainMask, appropriateFor: u, create: false)
      return true
    } catch {
      // En un disco local la consulta también falla mientras no exista .Trashes, aunque trashItem
      // la crea al usarla. Solo los volúmenes de red se tratan de antemano como sin Papelera.
      return (try? u.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) != false
    }
  }
  static func esErrorSinPapelera(_ error: Error) -> Bool {
    let ns = error as NSError
    if ns.domain == NSCocoaErrorDomain && ns.code == NSFeatureUnsupportedError { return true }
    if ns.domain == NSPOSIXErrorDomain && (ns.code == Int(ENOTSUP) || ns.code == Int(EOPNOTSUPP)) {
      return true
    }
    if let sub = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
      return esErrorSinPapelera(sub)
    }
    return false
  }
}

enum Operacion {
  case accion(AccionArchivo)
  case copiar(URL)
  case mover(URL)
  case papelera
  case eliminarPermanente
  case vaciarPapelera
  case sacarDePapelera
  case renombrar(String)
  case renombrarLote([(URL, String)])
  case crear(URL, String)
  case crearArchivo(URL, String)
  case carpetaConSeleccion(URL, String)
  case deshacer([Traslado])
  case rehacer([Traslado])
}

struct Resultado {
  var cambios = [Traslado]()
  var destinos = [URL]()
  var errores = [String]()
  /// Al copiar o mover: lo que no llegó y la carpeta a la que iba. No incluye lo que llegó completo pero
  /// no se pudo quitar del origen, porque repetirlo pondría una copia a medias sobre la completa.
  var fallidos = [(origen: URL, carpeta: URL)]()
  var sinPapelera = [URL]()
  var completados = [URL]()
  var bytesProcesados: Int64 = 0
  // Hubo un Reemplazar o un Combinar, que no se pueden deshacer: el historial anterior deja de ser alcanzable.
  var rompeHistorial = false
  // Al deshacer: los pasos que no se alcanzaron a revertir y siguen en el historial.
  var pendientes = [Traslado]()
}

enum Operaciones {
  /// Lo lanza quien no alcanzó a terminar. Un elemento ya puesto en su lugar termina y cuenta, aunque se
  /// haya cancelado entretanto.
  struct CancelacionOperacion: Error {}
  /// Costura para las pruebas: avisa cada paso de un reemplazo para cortarlo ahí.
  static var alPasoReemplazo: ((String) -> Void)?
  static let colaRapida = DispatchQueue(label: "com.arithon.archivos.rapida", qos: .userInitiated)

  static func validar(_ nombre: String) throws {
    guard !nombre.isEmpty, ![".", ".."].contains(nombre), !nombre.contains("/"),
      !nombre.contains("\0")
    else { throw Fallo(tr("Nombre de archivo no válido.")) }
  }

  // «Informe.pdf» → «.pdf»: el nombre se queda sin base y el archivo pasaría a estar oculto.
  static func quedaVacioAntesDeExtension(_ u: URL, _ nuevo: String) -> Bool {
    let ext = u.pathExtension
    return !ext.isEmpty && nuevo.caseInsensitiveCompare("." + ext) == .orderedSame
  }

  /// Una carpeta de verdad: ni un paquete (.app, .rtfd) ni un enlace.
  static func esCarpeta(_ u: URL) -> Bool {
    // Una URL recuerda lo que leyó: una que esperó su turno en la cola puede decir lo que ya no es.
    guard tipoNodo(u) == S_IFDIR else { return false }
    return (try? URL(fileURLWithPath: u.path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]))?
      .isPackage != true
  }

  /// El mismo error (dominio y código) con una frase más.
  static func error(_ error: Error, y frase: String) -> NSError {
    let ns = error as NSError
    let texto = error.localizedDescription
    let punto = texto.last.map { ".!?…".contains($0) } == true ? " " : ". "
    return NSError(
      domain: ns.domain, code: ns.code,
      userInfo: ns.userInfo.merging([NSLocalizedDescriptionKey: texto + punto + frase]) { $1 })
  }

  /// Código POSIX de un error, aunque venga envuelto en uno de Cocoa.
  private static func codigoPosix(_ error: Error) -> Int32? {
    let ns = error as NSError
    if ns.domain == NSPOSIXErrorDomain { return Int32(ns.code) }
    if let sub = ns.userInfo[NSUnderlyingErrorKey] as? NSError { return codigoPosix(sub) }
    return ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError ? ENOSPC : nil
  }

  static func existeEnDisco(_ u: URL) -> Bool {
    var st = stat()
    return lstat(u.path, &st) == 0
  }

  static func mismoNodo(_ a: URL, _ b: URL) -> Bool {
    let ua = URL(fileURLWithPath: a.path, isDirectory: a.hasDirectoryPath)
    let ub = URL(fileURLWithPath: b.path, isDirectory: b.hasDirectoryPath)
    let ia =
      try? ua.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
      as? NSObject
    let ib =
      try? ub.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
      as? NSObject
    if let ia, let ib { return ia.isEqual(ib) }
    var sa = stat()
    var sb = stat()
    let ha = lstat(a.path, &sa) == 0
    let hb = lstat(b.path, &sb) == 0
    if ha && hb { return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino }
    if ha != hb { return false }
    return a.resolvingSymlinksInPath().clave == b.resolvingSymlinksInPath().clave
  }

  static func mismaCarpeta(_ a: URL, _ b: URL) -> Bool {
    mismoNodo(a.resolvingSymlinksInPath(), b.resolvingSymlinksInPath())
  }

  static func etiquetaDeshacer(para op: Operacion) -> String {
    switch op {
    case .mover, .sacarDePapelera:
      return tr("Deshacer traslado")
    case .copiar:
      return tr("Deshacer copia")
    case .papelera:
      return tr("Deshacer envío a la Papelera")
    case .renombrar, .renombrarLote:
      return tr("Deshacer renombrado")
    case .crear, .carpetaConSeleccion:
      return tr("Deshacer nueva carpeta")
    case .crearArchivo:
      return tr("Deshacer nuevo archivo")
    case .accion(let a):
      switch a {
      case .duplicar: return tr("Deshacer duplicado")
      case .alias: return tr("Deshacer alias")
      case .comprimir, .comprimirFormato: return tr("Deshacer compresión")
      case .descomprimir: return tr("Deshacer extracción")
      case .pdf: return tr("Deshacer creación de PDF")
      case .girar, .png, .jpeg: return tr("Deshacer acción")
      }
    case .deshacer(let pasos), .rehacer(let pasos):
      return pasos.first?.etiqueta ?? tr("Deshacer traslado")
    case .eliminarPermanente, .vaciarPapelera:
      return tr("Deshacer traslado")
    }
  }

  static func tamanoElemento(_ u: URL) -> Int64 {
    let rv = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
    if rv?.isDirectory == true && rv?.isPackage != true { return 0 }
    return Int64(rv?.fileSize ?? 0)
  }

  static func calcularTamanoTotal(_ urls: [URL], cancelado: () -> Bool = { false }) -> Int64 {
    let fm = FileManager.default
    let claves: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
    var total: Int64 = 0
    for raiz in urls {
      if cancelado() { break }
      let rv = try? raiz.resourceValues(forKeys: Set(claves))
      if rv?.isSymbolicLink == true { continue }
      if rv?.isDirectory == true {
        guard
          let en = fm.enumerator(
            at: raiz, includingPropertiesForKeys: claves, options: [], errorHandler: nil)
        else { continue }
        var pasos = 0
        for case let u as URL in en {
          pasos += 1
          if pasos % 128 == 0 && cancelado() { break }
          let iv = try? u.resourceValues(forKeys: Set(claves))
          if iv?.isDirectory != true && iv?.isSymbolicLink != true {
            total += Int64(iv?.fileSize ?? 0)
          }
        }
      } else {
        total += Int64(rv?.fileSize ?? 0)
      }
    }
    return total
  }

  /// Carpeta de destino real: un enlace simbólico a una carpeta (como el acceso a Aplicaciones
  /// de una imagen de disco) se sigue, para no decidir el volumen por el lugar del enlace.
  static func destinoReal(_ u: URL) -> URL {
    var st = stat()
    guard lstat(u.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK else { return u }
    let real = u.resolvingSymlinksInPath()
    return (try? real.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? real : u
  }

  static func destinoReal(_ op: Operacion) -> Operacion {
    switch op {
    case .mover(let d): return .mover(destinoReal(d))
    case .copiar(let d): return .copiar(destinoReal(d))
    default: return op
    }
  }

  static func soloLectura(_ u: URL) -> Bool {
    (try? u.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
  }

  static func mismoVolumen(_ a: URL, _ b: URL) -> Bool {
    guard
      let va = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject,
      let vb = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
    else { return false }
    return va.isEqual(vb)
  }

  private final class ContextoCopia {
    let cancelado: () -> Bool
    let alDelta: (Int64) -> Void
    var ultimoCopiado: Int64 = 0
    var ultimoAviso: CFAbsoluteTime = 0
    var seCancelo = false
    var errorCopia: Int32?
    init(cancelado: @escaping () -> Bool, alDelta: @escaping (Int64) -> Void) {
      self.cancelado = cancelado
      self.alDelta = alDelta
    }
  }

  private static let callbackCopia: copyfile_callback_t = { what, stage, st, _, _, raw in
    guard let raw else { return COPYFILE_CONTINUE }
    let ctx = Unmanaged<ContextoCopia>.fromOpaque(raw).takeUnretainedValue()
    // CONTINUE ante un error de escritura vuelve a intentar indefinidamente en un disco expulsado.
    if stage == COPYFILE_ERR {
      ctx.errorCopia = errno == 0 ? EIO : errno
      return COPYFILE_QUIT
    }
    if ctx.cancelado() {
      ctx.seCancelo = true
      return COPYFILE_QUIT
    }
    if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS {
      var copiado: off_t = 0
      if copyfile_state_get(st, UInt32(COPYFILE_STATE_COPIED), &copiado) == 0 {
        let actual = Int64(copiado)
        let ahora = CFAbsoluteTimeGetCurrent()
        if actual > ctx.ultimoCopiado && (ahora - ctx.ultimoAviso >= 0.06) {
          let delta = actual - ctx.ultimoCopiado
          ctx.ultimoCopiado = actual
          ctx.ultimoAviso = ahora
          ctx.alDelta(delta)
        }
      }
    }
    return COPYFILE_CONTINUE
  }

  /// Con `proteger: false`, la copia queda sin el bloqueo ni la ACL del origen y devuelve si los tenía: un
  /// reemplazo todavía tiene que renombrarla. `alOmitir` recibe los canales y sockets que hay dentro de una
  /// carpeta, que no se pueden copiar; sin él, encontrar uno es un error.
  @discardableResult
  static func copiarConProgreso(
    origen: URL,
    destino: URL,
    permitirClon: Bool = true,
    control: ControlTraslado? = nil,
    proteger: Bool = true,
    alOmitir: ((URL) -> Void)? = nil,
    cancelado: @escaping () -> Bool,
    alAvance: @escaping (Int64, String) -> Void
  ) throws -> Bool {
    // Se copia con un nombre oculto en la misma carpeta y solo al terminar recibe el nombre real, sin pisar
    // lo que haya aparecido con ese nombre: una copia cortada nunca deja un parcial con el nombre real.
    if existeEnDisco(destino) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST)) }
    let espacio = try TemporalCopia(para: destino)
    defer { withExtendedLifetime(espacio) {} }
    let temp = espacio.contenido
    do {
      try copiarConProgresoInterno(
        origen: origen, destino: temp, permitirClon: permitirClon, control: control,
        alOmitir: alOmitir, cancelado: cancelado, alAvance: alAvance)
      if cancelado() { throw CancelacionOperacion() }
      // Un elemento bloqueado o con una ACL que prohíbe borrarlo no se puede renombrar: el temporal
      // pierde esa protección y la recibe otra vez, copiada del origen, cuando ya tiene su nombre.
      let protegido = quitarBloqueos(temp)
      // Si el usuario copia una aplicación (.app) a otra carpeta (por ejemplo desde un DMG a
      // Aplicaciones), marca el bit 0x0100 en com.apple.quarantine igual que Finder antes de
      // publicarla: conserva Gatekeeper y evita App Translocation (error -47 al abrir).
      if !mismaCarpeta(origen.deletingLastPathComponent(), destino.deletingLastPathComponent()),
        destino.pathExtension.lowercased() == "app"
      {
        marcarTrasladoCuarentena(en: temp, forzarPaquete: true)
      }
      try renombrarSinPisar(temp, destino)
      if protegido && proteger { copiarProteccion(de: origen, a: destino) }
      return protegido
    } catch {
      let resto =
        borrarTemporal(temp) && (rmdir(espacio.carpeta.path) == 0 || errno == ENOENT)
        ? nil
        : tr(
          "En la carpeta de destino quedó un elemento oculto que no se pudo quitar: %@.",
          espacio.carpeta.lastPathComponent)
      if error is CancelacionOperacion {
        throw resto.map { Fallo($0) } ?? error
      }
      if let resto { throw Operaciones.error(error, y: resto) }
      throw error
    }
  }

  /// Devuelve a la copia lo que le quitó `quitarBloqueos`. No sirve copyfile: aunque se le pidan solo los
  /// permisos, vuelve a poner la cuarentena del origen, sin la marca de `marcarTrasladoCuarentena`.
  private static func copiarProteccion(de origen: URL, a destino: URL) {
    if let acl = acl_get_link_np(origen.path, ACL_TYPE_EXTENDED) {
      acl_set_link_np(destino.path, ACL_TYPE_EXTENDED, acl)
      acl_free(UnsafeMutableRawPointer(acl))
    }
    var o = stat()
    var d = stat()
    guard lstat(origen.path, &o) == 0, lstat(destino.path, &d) == 0 else { return }
    lchflags(destino.path, d.st_flags | o.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND))
  }

  /// Marca el bit 0x0100 (QTN_FLAG_DO_NOT_TRANSLOCATE) en `com.apple.quarantine` al copiar o mover
  /// explícitamente una aplicación `.app` a otra carpeta, igual que Finder. Conserva el atributo de
  /// cuarentena y la verificación de Gatekeeper intactos, pero evita App Translocation.
  static func marcarTrasladoCuarentena(en app: URL, forzarPaquete: Bool = false) {
    guard forzarPaquete || app.pathExtension.lowercased() == "app" else { return }
    guard tipoNodo(app) == S_IFDIR else { return }
    guard marcarBitNoTranslocar(app) else { return }
    let fm = FileManager.default
    guard
      let en = fm.enumerator(
        at: app, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [], errorHandler: nil)
    else { return }
    for case let hijo as URL in en {
      if (try? hijo.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
        continue
      }
      _ = marcarBitNoTranslocar(hijo)
    }
  }

  private static let xattrCuarentena = "com.apple.quarantine"

  @discardableResult
  private static func marcarBitNoTranslocar(_ u: URL) -> Bool {
    let sz = getxattr(u.path, xattrCuarentena, nil, 0, 0, XATTR_NOFOLLOW)
    guard sz > 0, sz < 4096 else { return false }
    var buf = [UInt8](repeating: 0, count: sz)
    guard getxattr(u.path, xattrCuarentena, &buf, sz, 0, XATTR_NOFOLLOW) == sz else { return false }
    guard let texto = String(bytes: buf, encoding: .utf8) else { return false }
    var partes = texto.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
    guard !partes.isEmpty, let banderas = UInt32(partes[0], radix: 16) else { return false }
    if (banderas & 0x0100) != 0 { return true }
    partes[0] = String(format: "%04x", banderas | 0x0100)
    let nuevo = partes.joined(separator: ";")
    _ = nuevo.withCString { ptr in
      setxattr(u.path, xattrCuarentena, ptr, strlen(ptr), 0, XATTR_NOFOLLOW)
    }
    return true
  }

  /// Quita el bloqueo («Bloqueado» de Finder) y la ACL de un elemento. Devuelve si quitó algo.
  private static func quitarBloqueos(_ u: URL) -> Bool {
    var quito = false
    var st = stat()
    let trabas = UInt32(UF_IMMUTABLE | UF_APPEND)
    if lstat(u.path, &st) == 0, st.st_flags & trabas != 0,
      lchflags(u.path, st.st_flags & ~trabas) == 0
    {
      quito = true
    }
    if let acl = acl_get_link_np(u.path, ACL_TYPE_EXTENDED) {
      acl_free(UnsafeMutableRawPointer(acl))
      if let vacia = acl_init(0) {
        if acl_set_link_np(u.path, ACL_TYPE_EXTENDED, vacia) == 0 { quito = true }
        acl_free(UnsafeMutableRawPointer(vacia))
      }
    }
    return quito
  }

  /// Borra el temporal de una copia que no terminó. Lo copiado puede traer bloqueos, ACL o permisos
  /// que impiden borrarlo: se le quitan y se reintenta. Devuelve si ya no está.
  /// Eliminación ya confirmada (Vaciar Papelera, Eliminar inmediatamente): un elemento bloqueado
  /// o con ACL de no borrar se desbloquea y se vuelve a intentar.
  static func borrarDefinitivo(_ u: URL) throws {
    do {
      try FileManager.default.removeItem(at: u)
    } catch {
      // Si se perdió el volumen, tampoco está; pero nadie lo eliminó.
      if existeEnDisco(u.deletingLastPathComponent()), borrarTemporal(u) { return }
      throw error
    }
  }

  private static func borrarTemporal(_ temp: URL) -> Bool {
    let fm = FileManager.default
    guard existeEnDisco(temp) else { return true }
    if (try? fm.removeItem(at: temp)) != nil { return true }
    var todos = [temp]
    if tipoNodo(temp) == S_IFDIR, let e = fm.enumerator(at: temp, includingPropertiesForKeys: nil) {
      todos += e.compactMap { $0 as? URL }
    }
    for x in todos {
      _ = quitarBloqueos(x)
      if tipoNodo(x) == S_IFDIR { chmod(x.path, 0o700) }
    }
    try? fm.removeItem(at: temp)
    return !existeEnDisco(temp)
  }

  /// Error POSIX que nombra el archivo que falló: dentro de una carpeta, el mensaje general solo
  /// diría el nombre de la carpeta.
  static func errorDeCopia(_ codigo: Int32, _ u: URL) -> NSError {
    let base = NSError(domain: NSPOSIXErrorDomain, code: Int(codigo)).localizedDescription
    return NSError(
      domain: NSPOSIXErrorDomain, code: Int(codigo),
      userInfo: [
        NSFilePathErrorKey: u.path,
        NSLocalizedDescriptionKey: tr("«%@»: %@", u.lastPathComponent, base),
      ])
  }

  static func renombrarSinPisar(_ desde: URL, _ hacia: URL) throws {
    // Un volumen que no admite el renombrado exclusivo (SMB, FAT) lo dice de antemano.
    let exclusivo =
      (try? hacia.deletingLastPathComponent().resourceValues(forKeys: [
        .volumeSupportsExclusiveRenamingKey
      ]))?.volumeSupportsExclusiveRenaming != false
    if exclusivo {
      if renamex_np(desde.path, hacia.path, UInt32(RENAME_EXCL)) == 0 { return }
      let err = errno
      if err == EEXIST { throw Fallo(tr("Ya existe «%@».", hacia.lastPathComponent)) }
      guard err == ENOTSUP || err == EINVAL else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
      }
    }
    // Sin RENAME_EXCL en el sistema de archivos: moveItem tampoco reemplaza lo que ya exista.
    try FileManager.default.moveItem(at: desde, to: hacia)
  }

  /// Intercambia dos elementos en un solo paso. Devuelve false si el volumen no sabe hacerlo.
  private static func intercambiar(_ a: URL, _ b: URL) throws -> Bool {
    let admite = (try? b.deletingLastPathComponent().resourceValues(forKeys: [.volumeSupportsSwapRenamingKey]))?
      .volumeSupportsSwapRenaming
    guard admite == true else { return false }
    if renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 { return true }
    let err = errno
    if err == ENOTSUP || err == EINVAL { return false }
    throw errorDeCopia(err, b)
  }

  private static func copiarConProgresoInterno(
    origen: URL,
    destino: URL,
    permitirClon: Bool,
    control: ControlTraslado?,
    alOmitir: ((URL) -> Void)?,
    cancelado: @escaping () -> Bool,
    alAvance: @escaping (Int64, String) -> Void
  ) throws {
    if cancelado() { throw CancelacionOperacion() }
    let antes = try control.map { _ in try ControlTraslado.Nodo(origen) }
    try copiarNodo(origen: origen, destino: destino, permitirClon: permitirClon,
      control: control, alOmitir: alOmitir, cancelado: cancelado, alAvance: alAvance)
    ControlTraslado.conservarCreacion(origen, en: destino)
    if let antes { try control?.registrar(origen, antes: antes, copia: destino) }
  }

  private static func copiarNodo(
    origen: URL, destino: URL, permitirClon: Bool, control: ControlTraslado?,
    alOmitir: ((URL) -> Void)?, cancelado: @escaping () -> Bool,
    alAvance: @escaping (Int64, String) -> Void
  ) throws {
    if cancelado() { throw CancelacionOperacion() }
    if noSePuedeCopiar(origen) { throw Fallo(tr("«%@»: %@", origen.lastPathComponent, textoOmitido), repetible: false) }
    let fm = FileManager.default
    var st = stat()
    let tipo = lstat(origen.path, &st) == 0 ? st.st_mode & S_IFMT : 0
    if tipo == S_IFLNK {
      if existeEnDisco(destino) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST)) }
      try fm.copyItem(at: origen, to: destino)
      return
    }
    if tipo == S_IFDIR {
      try fm.createDirectory(at: destino, withIntermediateDirectories: false)
      do {
        // Por nombre y no por URL: así las rutas son las mismas que arma borrarLoCopiado, también si la del
        // origen pasa por un enlace.
        for n in try fm.contentsOfDirectory(atPath: origen.path) {
          if cancelado() { throw CancelacionOperacion() }
          let hijo = origen.appendingPathComponent(n)
          let subDest = destino.appendingPathComponent(n)
          if let alOmitir, noSePuedeCopiar(hijo) {
            alOmitir(hijo)
            continue
          }
          try copiarConProgresoInterno(
            origen: hijo, destino: subDest, permitirClon: permitirClon, control: control,
            alOmitir: alOmitir, cancelado: cancelado, alAvance: alAvance)
        }
        if cancelado() { throw CancelacionOperacion() }
        _ = copyfile(
          origen.path, destino.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW))
      } catch {
        try? fm.removeItem(at: destino)
        throw error
      }
      return
    }
    let tam = Int64(st.st_size)
    let nombre = origen.lastPathComponent
    let ctx = ContextoCopia(cancelado: cancelado) { delta in
      alAvance(delta, nombre)
    }
    guard let estado = copyfile_state_alloc() else {
      if existeEnDisco(destino) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST)) }
      try fm.copyItem(at: origen, to: destino)
      if cancelado() {
        try? fm.removeItem(at: destino)
        throw CancelacionOperacion()
      }
      if tam > 0 { alAvance(tam, nombre) }
      return
    }
    defer { copyfile_state_free(estado) }
    copyfile_state_set(
      estado, UInt32(COPYFILE_STATE_STATUS_CB),
      unsafeBitCast(callbackCopia, to: UnsafeRawPointer.self))
    copyfile_state_set(
      estado, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(ctx).toOpaque())

    let clon = permitirClon && mismoVolumen(origen, destino.deletingLastPathComponent())
    let banderas = copyfile_flags_t(
      COPYFILE_ALL | COPYFILE_NOFOLLOW | COPYFILE_EXCL | (clon ? COPYFILE_CLONE : 0))
    let rc = copyfile(origen.path, destino.path, estado, banderas)
    if rc != 0 {
      let err = errno
      if err != EEXIST && err != EISDIR {
        try? fm.removeItem(at: destino)
      }
      if let fallo = ctx.errorCopia { throw errorDeCopia(fallo, origen) }
      if ctx.seCancelo || cancelado() { throw CancelacionOperacion() }
      throw errorDeCopia(err, origen)
    }
    if cancelado() {
      try? fm.removeItem(at: destino)
      throw CancelacionOperacion()
    }
    if tam > ctx.ultimoCopiado {
      alAvance(tam - ctx.ultimoCopiado, nombre)
    }
  }

  private static func comprobarQueNoEntraEnSi(_ origen: URL, _ carpeta: URL) throws {
    // Un enlace se copia como enlace: no importa a qué apunte.
    guard tipoNodo(origen) != S_IFLNK else { return }
    let real = carpeta.resolvingSymlinksInPath().clave
    let raiz = origen.resolvingSymlinksInPath().clave
    guard raiz != "/", real != raiz, !real.hasPrefix(raiz + "/") else {
      throw Fallo(tr("No puedes colocar una carpeta dentro de sí misma."), repetible: false)
    }
  }

  static func destino(
    _ origen: URL, en carpeta: URL, conservar: Bool, nombre: String? = nil
  ) throws -> URL {
    try comprobarQueNoEntraEnSi(origen, carpeta)
    let nombreInicial = nombre ?? origen.lastPathComponent
    var dest = carpeta.appendingPathComponent(
      nombreInicial, isDirectory: origen.hasDirectoryPath)
    if existeEnDisco(dest) {
      guard conservar else { throw Fallo(tr("El destino ya existe. Se conservó el original.")) }
      // Un paquete (.app, .rtfd) conserva su extensión: «Safari copia.app» y no «Safari.app copia».
      let rv = try? origen.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
      let carpetaReal = (rv?.isDirectory ?? origen.hasDirectoryPath) && rv?.isPackage != true
      let ext = carpetaReal ? "" : (nombreInicial as NSString).pathExtension
      let base =
        ext.isEmpty ? nombreInicial : (nombreInicial as NSString).deletingPathExtension
      var i = 1
      repeat {
        let nuevo = base + (tr(" copia") + (i == 1 ? "" : " \(i)")) + (ext.isEmpty ? "" : "." + ext)
        dest = carpeta.appendingPathComponent(nuevo, isDirectory: origen.hasDirectoryPath)
        i += 1
      } while existeEnDisco(dest)
    }
    return dest
  }

  private static func coordinar(
    origen: URL, destino: URL, mover: Bool, bloque: (URL, URL) throws -> Void
  ) throws {
    guard Nube.esEnNube(origen) || Nube.esEnNube(destino) else {
      try bloque(origen, destino)
      return
    }
    var errCoord: NSError?
    var errBloque: Error?
    let coord = NSFileCoordinator()
    if mover {
      coord.coordinate(
        writingItemAt: origen, options: .forMoving,
        writingItemAt: destino, options: .forReplacing,
        error: &errCoord
      ) { origCoord, destCoord in
        coord.item(at: origCoord, willMoveTo: destCoord)
        do {
          try bloque(origCoord, destCoord)
          coord.item(at: origCoord, didMoveTo: destCoord)
        } catch {
          errBloque = error
        }
      }
    } else {
      coord.coordinate(
        readingItemAt: origen, options: [],
        writingItemAt: destino, options: .forReplacing,
        error: &errCoord
      ) { origCoord, destCoord in
        do {
          try bloque(origCoord, destCoord)
        } catch {
          errBloque = error
        }
      }
    }
    if let errCoord { throw errCoord }
    if let errBloque { throw errBloque }
  }

  /// Lo que una operación ya colocó en una carpeta: algo posterior con el mismo nombre no lo reemplaza ni se
  /// mezcla con ello. El nombre no basta (cada volumen decide cuáles son iguales) y el inodo tampoco (algunos
  /// servidores lo inventan).
  private struct Colocados {
    private let sensible: Bool
    private var nombres = Set<String>()
    private var nodos = Set<ino_t>()
    init(en carpeta: URL) {
      sensible =
        (try? carpeta.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
          .volumeSupportsCaseSensitiveNames) == true
    }
    private func clave(_ u: URL) -> String {
      let nombre = u.lastPathComponent.precomposedStringWithCanonicalMapping
      return sensible ? nombre : nombre.lowercased()
    }
    mutating func anotar(_ u: URL) {
      nombres.insert(clave(u))
      if let nodo = inodo(u) { nodos.insert(nodo) }
    }
    func incluye(_ u: URL) -> Bool {
      nombres.contains(clave(u)) || inodo(u).map(nodos.contains) == true
    }
  }

  /// Fallos que afectan a todo el volumen: seguir con los demás elementos no sirve.
  private static let erroresDeVolumen: Set<Int32> = [ENOSPC, EIO, ETIMEDOUT, ENOTCONN, ENXIO, ESTALE]

  /// `ruta` es la del destino desde la carpeta elegida («Causa/Anexos»), para los errores. `alFallar` recibe
  /// lo que no llegó y la carpeta a la que iba.
  static func reemplazarOMezclar(
    origen: URL, destino: URL, mover: Bool, ruta: String? = nil,
    cancelado: @escaping () -> Bool = { false },
    alAvance: @escaping (Int64, String) -> Void = { _, _ in },
    alError: @escaping (String) -> Void = { _ in },
    alFallar: @escaping (URL, URL) -> Void = { _, _ in }
  ) throws -> URL {
    guard !mismoNodo(origen, destino) else {
      throw Fallo(tr("Ya está en la carpeta de destino."), repetible: false)
    }
    let ruta = ruta ?? destino.lastPathComponent
    let combinar = esCarpeta(origen)
    // Un archivo y una carpeta homónimos no se reemplazan entre sí: ambos quedan como estaban.
    guard combinar == esCarpeta(destino) else {
      throw Fallo(
        tr("Hay un archivo y una carpeta con este nombre, así que no se combinaron y los dos quedaron como estaban."))
    }
    guard combinar else {
      return try reemplazar(
        origen, en: destino, mover: mover, ruta: ruta, cancelado: cancelado, alAvance: alAvance,
        alError: alError)
    }
    // Combinar carpetas recursivamente. Un elemento que falla se informa y no detiene a los demás.
    let fm = FileManager.default
    var colocados = Colocados(en: destino)
    for hijo in try fm.contentsOfDirectory(at: origen, includingPropertiesForKeys: nil) {
      if cancelado() { throw CancelacionOperacion() }
      let directo = destino.appendingPathComponent(hijo.lastPathComponent)
      let subRuta = ruta + "/" + hijo.lastPathComponent
      do {
        if existeEnDisco(directo) && !colocados.incluye(directo) {
          _ = try reemplazarOMezclar(
            origen: hijo, destino: directo, mover: mover, ruta: subRuta, cancelado: cancelado,
            alAvance: alAvance, alError: alError, alFallar: alFallar)
          colocados.anotar(directo)
          continue
        }
        // Si el nombre lo tomó esta misma mezcla (Informe.txt e informe.txt), se conservan los dos.
        let subDest = try Self.destino(hijo, en: destino, conservar: true)
        if mover && mismoVolumen(hijo, destino) {
          try fm.moveItem(at: hijo, to: subDest)
        } else {
          let control = ControlTraslado()
          try copiarConProgreso(
            origen: hijo, destino: subDest, control: mover ? control : nil,
            alOmitir: { alError(subRuta + rutaDentro($0, de: hijo) + " · " + textoOmitido) },
            cancelado: cancelado, alAvance: alAvance)
          if mover {
            do {
              try borrarLoCopiado(hijo, copia: subDest, control: control)
            } catch {
              alError(subRuta + " · " + error.localizedDescription)
            }
          }
        }
        colocados.anotar(subDest)
      } catch let error as CancelacionOperacion {
        throw error
      } catch {
        if codigoPosix(error).map(erroresDeVolumen.contains) == true || !existeEnDisco(origen)
          || !existeEnDisco(destino)
        {
          throw error
        }
        alError(subRuta + " · " + error.localizedDescription)
        if (error as? Fallo)?.repetible != false { alFallar(hijo, destino) }
      }
    }
    // rmdir solo quita la carpeta si quedó vacía: lo que no se movió se queda en el origen.
    if mover { _ = rmdir(origen.path) }
    return destino
  }

  private static var textoCambioAlReemplazar: String {
    tr("El elemento que ibas a reemplazar cambió durante la copia, así que no se reemplazó.")
  }
  private static var textoOmitido: String { tr("No se copió porque no es un archivo, sino un canal o un dispositivo del sistema.") }
  /// «/Sub/tubo» para algo que está dentro de `raiz`.
  private static func rutaDentro(_ u: URL, de raiz: URL) -> String {
    u.path.hasPrefix(raiz.path + "/") ? String(u.path.dropFirst(raiz.path.count)) : "/" + u.lastPathComponent
  }
  private static func noSePuedeCopiar(_ u: URL) -> Bool {
    guard let tipo = tipoNodo(u) else { return false }
    return ![S_IFREG, S_IFDIR, S_IFLNK].contains(tipo)
  }

  /// Pone `origen` en el lugar de `existente` (archivos, paquetes o enlaces, nunca carpetas).
  ///
  /// Todo ocurre en una carpeta oculta junto al destino cuya ficha, si el proceso muere, solo devuelve:
  /// 1. El nuevo entra ahí: el original si está en el mismo volumen; si no, una copia, y el original no se
  ///    toca hasta el final.
  /// 2. Se intercambia con el existente en un solo paso. Donde el volumen no sabe hacerlo, el existente se
  ///    aparta y el nuevo toma su nombre.
  /// 3. Con el nuevo en su sitio se elimina el anterior. Lo que no se pueda eliminar queda a la vista con
  ///    otro nombre: nunca vuelve sobre el nuevo.
  /// Un fallo antes de completar el paso 2 devuelve cada cosa a su lugar.
  private static func reemplazar(
    _ origen: URL, en existente: URL, mover: Bool, ruta: String,
    cancelado: @escaping () -> Bool, alAvance: @escaping (Int64, String) -> Void,
    alError: @escaping (String) -> Void
  ) throws -> URL {
    let padre = existente.deletingLastPathComponent()
    // El nombre que ya tiene en el disco: reemplazar «A.TXT» con «a.txt» no lo cambia.
    let nombre = (try? URL(fileURLWithPath: existente.path).resourceValues(forKeys: [.nameKey]))?.name
    let destino = padre.appendingPathComponent(nombre ?? existente.lastPathComponent)
    let visto = try ControlTraslado.Nodo(destino)
    let vistoDentro =
      visto.tipo == S_IFDIR ? Huella.interior(destino, limite: Date().addingTimeInterval(1)) : nil
    let comprobarDestino = {
      guard try ControlTraslado.Nodo(destino) == visto,
        vistoDentro == nil || Huella.interior(destino) == vistoDentro
      else {
        throw Fallo(textoCambioAlReemplazar)
      }
    }
    let control = ControlTraslado()
    let copiar = { (copia: URL) in
      try copiarConProgreso(
        origen: origen, destino: copia, control: mover ? control : nil, proteger: false,
        alOmitir: { alError(ruta + rutaDentro($0, de: origen) + " · " + textoOmitido) },
        cancelado: cancelado, alAvance: alAvance)
    }
    // Una vez puesto el nuevo, lo anterior se elimina o, si no se deja, queda a la vista. También queda si
    // alguien lo guardó en el instante del cambio (sin mirar el inodo, que un servidor puede cambiar al mover).
    let descartar = { (anterior: URL) in
      do {
        let ahora = try ControlTraslado.Nodo(anterior)
        guard
          (ahora.tipo, ahora.bytes, ahora.segundos, ahora.nanos)
            == (visto.tipo, visto.bytes, visto.segundos, visto.nanos),
          // El sistema pudo haber eliminado una parte: lo que importa es que no haya nada nuevo.
          vistoDentro.map({ antes in
            (Huella.interior(anterior) ?? [:]).allSatisfy { antes[$0] == $1 }
          }) != false
        else { throw CocoaError(.fileWriteUnknown) }
        try borrarDefinitivo(anterior)
      } catch {
        let resto = TemporalCopia.darNombreVisible(anterior, destino, anterior: true)
        alError(
          ruta + " · "
            + tr(
              "Se reemplazó, pero la versión anterior no se pudo eliminar por completo; lo que queda de ella está en «%@».",
              (resto ?? anterior.deletingLastPathComponent()).lastPathComponent))
      }
    }
    var protegido = false
    var directo = false
    if Nube.esEnNube(destino), visto.tipo != S_IFLNK, tipoNodo(origen) != S_IFLNK {
      // En la nube el reemplazo lo hace el sistema, para que el proveedor lo vea como una versión nueva del
      // mismo documento. Recibe siempre una copia: el original solo se quita al final.
      let temporal = try FileManager.default.url(
        for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destino, create: true)
      defer { rmdir(temporal.path) }
      let copia = temporal.appendingPathComponent(destino.lastPathComponent)
      protegido = try copiar(copia)
      alPasoReemplazo?("nuevo")
      if cancelado() {
        _ = borrarTemporal(copia)
        throw CancelacionOperacion()
      }
      let nodo = try ControlTraslado.Nodo(copia).numero
      do {
        try comprobarDestino()
        _ = try FileManager.default.replaceItemAt(
          destino, withItemAt: copia, options: .usingNewMetadataOnly)
      } catch {
        // También falla cuando ya cambió uno por otro y solo no pudo eliminar el anterior.
        guard inodo(destino) == nodo else {
          if inodo(copia) == nodo { _ = borrarTemporal(copia) }
          throw error
        }
        if existeEnDisco(copia) { descartar(copia) }
      }
      alPasoReemplazo?("colocado")
    } else {
      directo = mover && mismoVolumen(origen, padre)
      let espacio = try TemporalCopia(
        para: destino,
        reemplazo: .init(
          destino: destino.path, anterior: visto.numero, origen: directo ? origen.path : nil))
      defer { withExtendedLifetime(espacio) {} }
      let nuevo = espacio.nuevo
      var anterior = nuevo
      do {
        alPasoReemplazo?("apartado")
        if cancelado() { throw CancelacionOperacion() }
        if directo {
          try renombrarSinPisar(origen, nuevo)
        } else {
          protegido = try copiar(nuevo)
        }
        alPasoReemplazo?("nuevo")
        if cancelado() { throw CancelacionOperacion() }
        _ = try ControlTraslado.Nodo(nuevo)
        try comprobarDestino()
        if !(try intercambiar(nuevo, destino)) {
          anterior = espacio.anterior
          try renombrarSinPisar(destino, anterior)
          alPasoReemplazo?("fuera")
          try renombrarSinPisar(nuevo, destino)
        }
      } catch {
        // Solo se borra lo que es una copia propia; el original y el anterior vuelven a su sitio.
        if !directo, inodo(nuevo) != visto.numero { _ = borrarTemporal(nuevo) }
        throw espacio.volverAtras(error)
      }
      alPasoReemplazo?("colocado")
      descartar(anterior)
    }
    alPasoReemplazo?("borrado")
    if !mismaCarpeta(origen.deletingLastPathComponent(), padre) { marcarTrasladoCuarentena(en: destino) }
    if protegido { copiarProteccion(de: origen, a: destino) }
    if mover && !directo {
      // Como en la mezcla: si el original no se puede borrar se informa y se sigue con lo demás.
      do {
        try borrarLoCopiado(origen, copia: destino, control: control)
      } catch {
        alError(ruta + " · " + error.localizedDescription)
      }
    }
    return destino
  }

  /// La copia quedó completa en el destino, pero en el original quedó algo que no se pudo quitar.
  private struct TrasladoAMedias: LocalizedError {
    let errorDescription: String?
    init(_ motivo: String) { errorDescription = motivo }
  }

  private static func moverEntreVolumenes(
    _ origen: URL, _ destino: URL, alOmitir: ((URL) -> Void)? = nil, cancelado: @escaping () -> Bool,
    alAvance: @escaping (Int64, String) -> Void
  ) throws {
    let control = ControlTraslado()
    var omitidos = false
    try copiarConProgreso(
      origen: origen, destino: destino, control: control,
      alOmitir: alOmitir.map { avisar in { omitidos = true; avisar($0) } },
      cancelado: cancelado, alAvance: alAvance)
    do {
      try borrarLoCopiado(origen, copia: destino, control: control)
    } catch {
      throw TrasladoAMedias(error.localizedDescription)
    }
    if existeEnDisco(origen) {
      if omitidos {
        throw TrasladoAMedias(tr("Se copió «%@», pero en el original quedó lo que no se puede copiar.", origen.lastPathComponent))
      }
      throw TrasladoAMedias(tr("Se copió «%@», pero en el original quedaron elementos que llegaron durante la copia.",
        origen.lastPathComponent))
    }
  }

  static func moverHistorial(_ origen: URL, _ destino: URL, cancelado: @escaping () -> Bool) throws {
    if mismoVolumen(origen, destino.deletingLastPathComponent()) {
      try FileManager.default.moveItem(at: origen, to: destino)
    } else {
      try coordinar(origen: origen, destino: destino, mover: true) { desde, hasta in
        try moverEntreVolumenes(desde, hasta, cancelado: cancelado, alAvance: { _, _ in })
      }
    }
  }

  // Tras copiar entre volúmenes, borra del origen solo lo que tiene su copia: lo que llegó al origen
  // durante la copia se queda donde estaba. Si algo copiado no se puede borrar, la copia queda y se informa.
  private static func borrarLoCopiado(_ origen: URL, copia: URL, control: ControlTraslado) throws {
    func borrar(_ o: URL, _ c: URL) throws {
      guard try control.verificar(o, copia: c) == S_IFDIR else {
        guard unlink(o.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return
      }
      for n in try FileManager.default.contentsOfDirectory(atPath: o.path) {
        let hijaCopia = c.appendingPathComponent(n)
        if existeEnDisco(hijaCopia) { try borrar(o.appendingPathComponent(n), hijaCopia) }
      }
      // rmdir solo quita la carpeta si quedó vacía; lo que llegó durante la copia la mantiene.
      if rmdir(o.path) != 0 && errno != ENOTEMPTY && errno != EEXIST {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
    }
    do {
      try borrar(origen, copia)
    } catch {
      throw Fallo(
        tr("Se copió «%@», pero el original no se pudo borrar por completo; lo que no se borró sigue en su lugar.", origen.lastPathComponent)
          + " " + error.localizedDescription)
    }
  }

  private static func tipoNodo(_ u: URL) -> mode_t? {
    var st = stat()
    return lstat(u.path, &st) == 0 ? st.st_mode & S_IFMT : nil
  }
  private static func inodo(_ u: URL) -> ino_t? {
    var st = stat()
    return lstat(u.path, &st) == 0 ? st.st_ino : nil
  }

  private static func tieneSolapamientoSimultaneo(_ pares: [(desde: URL, hacia: URL)]) -> Bool {
    struct Nodo: Hashable {
      let volumen: dev_t
      let numero: ino_t
      init?(_ u: URL) {
        var st = stat()
        guard lstat(u.path, &st) == 0 else { return nil }
        volumen = st.st_dev
        numero = st.st_ino
      }
    }
    var nodos = [Nodo: Int]()
    var claves = [String: Int]()
    for (i, par) in pares.enumerated() {
      // Todos los orígenes deben ser nodos distintos actualmente presentes en disco.
      if let n = Nodo(par.desde), nodos.updateValue(i, forKey: n) != nil { return false }
      claves[par.desde.clave] = i
    }
    return pares.enumerated().contains { i, par in
      if let j = claves[par.hacia.clave], j != i { return true }
      if let n = Nodo(par.hacia), let j = nodos[n], j != i { return true }
      return false
    }
  }

  /// Traslada pares cuyos nombres se pisan entre sí (A↔B) pasando por nombres temporales: todos o
  /// ninguno. Si algo falla los devuelve, y el error nombra lo que haya quedado oculto.
  static func intercambiar(
    _ pares: [(desde: URL, hacia: URL)],
    mover: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
  ) throws {
    let marca = UUID().uuidString.prefix(8)
    let temporales = pares.enumerated().map { i, par in
      par.desde.deletingLastPathComponent().appendingPathComponent(
        ".archivos-tmp-\(marca)-\(i)", isDirectory: par.desde.hasDirectoryPath)
    }
    let ficha = try FichaLote(
      zip(pares, temporales).map { .init(temporal: $1.path, original: $0.desde.path, final: $0.hacia.path) })
    defer { ficha.cerrar() }
    var apartados = 0
    var colocados = 0
    do {
      for (par, temp) in zip(pares, temporales) {
        try mover(par.desde, temp)
        apartados += 1
        alPasoReemplazo?("renombrado")
      }
      for (par, temp) in zip(pares, temporales) {
        try mover(temp, par.hacia)
        colocados += 1
        alPasoReemplazo?("renombrado")
      }
    } catch {
      for i in (0..<colocados).reversed() { try? mover(pares[i].hacia, temporales[i]) }
      for i in (0..<apartados).reversed() { try? mover(temporales[i], pares[i].desde) }
      let ocultos = pares.indices.filter { existeEnDisco(temporales[$0]) }.map {
        temporales[$0].lastPathComponent + " («" + pares[$0].desde.lastPathComponent + "»)"
      }
      guard !ocultos.isEmpty else { throw error }
      throw Fallo(
        error.localizedDescription + " "
          + tr(
            "Al deshacer el cambio quedaron elementos ocultos en la carpeta: %@.",
            ocultos.joined(separator: ", ")))
    }
  }

  static func ejecutar(
    _ op: Operacion, sobre urls: [URL], conservar: Bool = false
  ) -> Resultado {
    ejecutar(
      op, sobre: urls, politica: conservar ? .conservar : .omitir,
      defaults: .standard, cancelado: { false }, alAvanzar: { _, _, _ in })
  }

  static func ejecutar(
    _ op: Operacion,
    sobre urls: [URL],
    politica: PoliticaConflicto,
    politicasPorURL: [String: PoliticaConflicto] = [:],
    huellas: [String: Huella]? = nil,
    defaults: UserDefaults = .standard,
    cancelado: @escaping () -> Bool = { false },
    alAvanzar: @escaping (Int, Int64, String) -> Void = { _, _, _ in }
  ) -> Resultado {
    let fm = FileManager.default
    if case .accion(let a) = op {
      return a.ejecutar(urls, cancelado: cancelado, alAvanzar: alAvanzar)
    }
    var r = Resultado()
    let etiqueta = etiquetaDeshacer(para: op)

    switch op {
    case .crear(let carpeta, let nombre):
      do {
        try validar(nombre)
        var u = carpeta.appendingPathComponent(nombre, isDirectory: true)
        var i = 2
        while existeEnDisco(u) {
          u = carpeta.appendingPathComponent("\(nombre) \(i)", isDirectory: true)
          i += 1
        }
        try fm.createDirectory(at: u, withIntermediateDirectories: false)
        r.destinos = [u]
        r.completados = [u]
        r.cambios = [Traslado(creado: u, etiqueta: etiqueta)]
      } catch { r.errores.append(error.localizedDescription) }
      return r

    case .crearArchivo(let carpeta, let nombre):
      do {
        try validar(nombre)
        let base = (nombre as NSString).deletingPathExtension
        let ext = (nombre as NSString).pathExtension
        var u = carpeta.appendingPathComponent(nombre, isDirectory: false)
        var i = 2
        while existeEnDisco(u) {
          let candidato = base + " \(i)" + (ext.isEmpty ? "" : "." + ext)
          u = carpeta.appendingPathComponent(candidato, isDirectory: false)
          i += 1
        }
        let fd = open(u.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        close(fd)
        r.destinos = [u]
        r.completados = [u]
        r.cambios = [Traslado(creado: u, etiqueta: etiqueta)]
      } catch { r.errores.append(error.localizedDescription) }
      return r

    case .carpetaConSeleccion(let carpeta, let nombre):
      do {
        try validar(nombre)
        var u = carpeta.appendingPathComponent(nombre, isDirectory: true)
        var i = 2
        while existeEnDisco(u) {
          u = carpeta.appendingPathComponent("\(nombre) \(i)", isDirectory: true)
          i += 1
        }
        try fm.createDirectory(at: u, withIntermediateDirectories: false)
        r.destinos.append(u)
        r.cambios.append(Traslado(creado: u, etiqueta: etiqueta))
        for (idx, item) in urls.enumerated() {
          if cancelado() { break }
          let dest = try destino(item, en: u, conservar: true)
          try moverHistorial(item, dest, cancelado: cancelado)
          r.cambios.append(Traslado(item, dest, etiqueta: etiqueta))
          r.completados.append(item)
          alAvanzar(idx + 1, 0, item.lastPathComponent)
        }
      } catch is CancelacionOperacion {
      } catch {
        if error is TrasladoAMedias {
          // Deshacer la creación se llevaría la única copia completa.
          r.rompeHistorial = true
          r.cambios.removeFirst()
        }
        r.errores.append(error.localizedDescription)
      }
      return r

    case .renombrarLote(let pares):
      // Fase 0: validar nombres y colisiones internas en el plan antes de tocar el disco.
      var destinosPrevios = Set<String>()
      var plan = [(URL, URL)]()
      for (u, nuevo) in pares {
        do {
          try validar(nuevo)
          if quedaVacioAntesDeExtension(u, nuevo) {
            throw Fallo(tr("El nombre quedaría vacío antes de la extensión."))
          }
          let padre = u.deletingLastPathComponent()
          let d = padre.appendingPathComponent(nuevo, isDirectory: u.hasDirectoryPath)
          if d.clave == u.clave { continue }
          let sensible =
            (try? padre.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
              .volumeSupportsCaseSensitiveNames) == true
          let claveColision =
            sensible
            ? d.clave
            : padre.clave + "/" + nuevo.precomposedStringWithCanonicalMapping.lowercased()
          if !destinosPrevios.insert(claveColision).inserted {
            throw Fallo(tr("Nombre duplicado en el lote: «%@».", nuevo))
          }
          plan.append((u, d))
        } catch {
          r.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
          return r
        }
      }
      // Comprobar colisiones externas: solo los orígenes realmente en plan quedan libres;
      // también se permite renombrado solo de mayúsculas sobre el mismo inodo.
      for (u, d) in plan {
        if existeEnDisco(d) && !mismoNodo(u, d) && !plan.contains(where: { mismoNodo($0.0, d) }) {
          r.errores.append(
            u.lastPathComponent + " · " + tr("Ya existe «%@».", d.lastPathComponent))
          return r
        }
      }
      let soloMayusculas = { (u: URL, d: URL) in
        mismoNodo(u, d) && u.clave.lowercased() == d.clave.lowercased()
      }
      var hechos = [(URL, URL)]()
      if plan.contains(where: { existeEnDisco($1) && !soloMayusculas($0, $1) }) {
        // Hay nombres que se pisan entre sí (A -> B, B -> A).
        do { try intercambiar(plan.map { (desde: $0.0, hacia: $0.1) }) } catch {
          r.errores.append(error.localizedDescription)
          return r
        }
        hechos = plan
      } else {
        for (u, d) in plan {
          do {
            if existeEnDisco(d) { try fm.moveItem(at: u, to: d) } else { try renombrarSinPisar(u, d) }
            hechos.append((u, d))
            alPasoReemplazo?("renombrado")
            alAvanzar(hechos.count, 0, d.lastPathComponent)
          } catch {
            // Todos o ninguno: lo que no pueda recuperar su nombre sigue contando como renombrado.
            r.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
            hechos = hechos.reversed().filter { (try? renombrarSinPisar($1, $0)) == nil }.reversed()
            break
          }
        }
      }
      for (u, d) in hechos {
        r.cambios.append(Traslado(u, d, etiqueta: etiqueta))
        r.destinos.append(d)
        r.completados.append(u)
      }
      return r

    case .deshacer(let pasos):
      if cancelado() { r.pendientes = pasos; return r }
      let pares = pasos.map { (desde: $0.destino, hacia: $0.origen) }
      if pasos.count > 1, pasos.allSatisfy({ !$0.soloEliminar && $0.coincideIdentidadDestino() }),
        tieneSolapamientoSimultaneo(pares)
      {
        do { try intercambiar(pares) } catch {
          r.errores.append(error.localizedDescription)
          r.pendientes = pasos
          return r
        }
        anotarEnPapelera(pares, defaults: defaults)
        r.destinos = pasos.map(\.origen)
        r.completados = pasos.map(\.destino)
        r.cambios = pasos.map { $0.revertido() }
        return r
      }
      var devueltos = [(desde: URL, hacia: URL)]()
      var aPapelera = [(origen: URL, enPapelera: URL)]()
      var perdidos = [URL]()
      for (k, paso) in pasos.enumerated().reversed() {
        do {
          if cancelado() { throw CancelacionOperacion() }
          // Lo que no pudo volver sigue dentro de la carpeta creada: no se va a la Papelera con ella.
          if paso.soloEliminar,
            perdidos.contains(where: {
              $0.clave.hasPrefix(paso.destino.clave + "/") && existeEnDisco($0)
            })
          {
            throw PasoPerdido(
              tr(
                "«%@» se conservó porque contiene elementos que no se pudieron devolver.",
                paso.destino.lastPathComponent))
          }
          let paraRehacer = try paso.revertirConRespaldo(cancelado: cancelado)
          if !paso.soloEliminar {
            devueltos.append((paso.destino, paso.origen))
            r.destinos.append(paso.origen)
          } else if let respaldo = paraRehacer?.respaldo {
            aPapelera.append((paso.destino, respaldo))
          }
          r.completados.append(paso.destino)
          if let paraRehacer { r.cambios.insert(paraRehacer, at: 0) }
        } catch let error as PasoPerdido {
          // Nunca se va a poder: se informa, sale del historial y se sigue con los demás.
          r.errores.append(error.motivo)
          perdidos.append(paso.destino)
        } catch let error as TrasladoAMedias {
          // Ya volvió a su lugar; repetirlo solo encontraría el nombre ocupado.
          r.errores.append(error.localizedDescription)
          r.destinos.append(paso.origen)
          perdidos.append(paso.destino)
        } catch
          where existeEnDisco(paso.origen) && !(error is CancelacionOperacion)
          && pasos.contains(where: {
            $0.destino.clave == paso.origen.clave && $0.ficha != paso.ficha && $0.perdido(en: $0.destino)
          })
        {
          // Su lugar lo ocupa otro paso de esta misma operación que ya no se puede deshacer.
          r.errores.append(error.localizedDescription)
          perdidos.append(paso.destino)
        } catch {
          // Se detiene en el primer paso que falla: los anteriores (en orden de creación) dependen de él.
          if !(error is CancelacionOperacion) { r.errores.append(error.localizedDescription) }
          r.pendientes = Array(pasos[...k])
          break
        }
      }
      anotarEnPapelera(devueltos, registrar: aPapelera, defaults: defaults)
      return r

    case .rehacer(let pasos):
      if cancelado() { r.pendientes = pasos; return r }
      let pares = pasos.map { (desde: $0.origen, hacia: $0.destino) }
      if pasos.count > 1, pasos.allSatisfy({ !$0.soloEliminar && $0.coincideIdentidadOrigen() }),
        tieneSolapamientoSimultaneo(pares)
      {
        do { try intercambiar(pares) } catch {
          r.errores.append(error.localizedDescription)
          r.pendientes = pasos
          return r
        }
        anotarEnPapelera(pares, defaults: defaults)
        r.destinos = pasos.map(\.destino)
        r.completados = pasos.map(\.origen)
        r.cambios = pasos.map { Traslado($0.origen, $0.destino, etiqueta: $0.etiqueta) }
        return r
      }
      var rehechos = [(desde: URL, hacia: URL)]()
      var fueraDePapelera = [URL]()
      var carpetasPerdidas = [URL]()
      for (k, paso) in pasos.enumerated() {
        do {
          if cancelado() { throw CancelacionOperacion() }
          if carpetasPerdidas.contains(where: { paso.destino.clave.hasPrefix($0.clave + "/") }) {
            throw PasoPerdido(Traslado.textoRehacer(paso.destino.lastPathComponent))
          }
          let nuevo = try paso.rehacer(cancelado: cancelado)
          if !nuevo.soloEliminar {
            rehechos.append((paso.origen, nuevo.destino))
          } else if let respaldo = paso.respaldo {
            fueraDePapelera.append(respaldo)
          }
          r.destinos.append(nuevo.destino)
          r.completados.append(paso.origen)
          r.cambios.append(nuevo)
        } catch let error as PasoPerdido {
          r.errores.append(error.motivo)
          if paso.soloEliminar { carpetasPerdidas.append(paso.destino) }
        } catch let error as TrasladoAMedias {
          r.errores.append(error.localizedDescription)
          r.destinos.append(paso.destino)
        } catch
          where existeEnDisco(paso.destino) && !(error is CancelacionOperacion)
          && pasos.contains(where: {
            $0.origen.clave == paso.destino.clave && $0.ficha != paso.ficha && $0.perdido(en: $0.origen)
          })
        {
          r.errores.append(error.localizedDescription)
        } catch {
          if !(error is CancelacionOperacion) { r.errores.append(error.localizedDescription) }
          r.pendientes = Array(pasos[k...])
          break
        }
      }
      anotarEnPapelera(rehechos, olvidar: fueraDePapelera, defaults: defaults)
      return r

    case .vaciarPapelera:
      precondition(Papelera.vaciadoPermitido, "Las pruebas no vacían la Papelera real")
      // Solo las Papeleras que nombró la pregunta, y de ellas solo lo que había en ese momento.
      let nombradas = Set(urls.map(\.clave))
      var items = [URL]()
      for dir in Papelera.todasLasPapeleras() where nombradas.contains(dir.clave) {
        do {
          items.append(contentsOf: try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))
        } catch where dir.clave == Papelera.url.clave && Navegador.protegidaPorMacOS(error) {
          r.errores.append(
            tr("No se pudo leer la Papelera porque falta el permiso de Acceso total al disco. Actívalo en Ajustes → Integración."))
        } catch where dir.clave == Papelera.url.clave {
          r.errores.append(error.localizedDescription)
        } catch {
          r.errores.append(tr("No se pudo leer la Papelera de «%@».", Papelera.disco(dir)))
        }
      }
      if let huellas {
        items.removeAll { huellas[$0.clave]?.vale(para: $0) != true }
      }
      for (idx, u) in items.enumerated() {
        if cancelado() { break }
        do {
          try borrarDefinitivo(u)
          r.completados.append(u)
          alAvanzar(idx + 1, 0, u.lastPathComponent)
        } catch {
          r.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
        }
      }
      Papelera.anotar(olvidar: r.completados, defaults: defaults)
      return r

    case .sacarDePapelera:
      for (idx, u) in urls.enumerated() {
        if cancelado() { break }
        do {
          guard let orig = Papelera.origen(de: u, defaults: defaults) else {
            throw Fallo(tr("No se conoce la ubicación original de «%@».", u.lastPathComponent))
          }
          let carpetaOrig = orig.deletingLastPathComponent()
          var esDir: ObjCBool = false
          guard fm.fileExists(atPath: carpetaOrig.path, isDirectory: &esDir), esDir.boolValue else {
            throw Fallo(tr("La carpeta original ya no existe."))
          }
          let nombreOrig = orig.lastPathComponent
          try validar(nombreOrig)
          let dest = try destino(u, en: carpetaOrig, conservar: true, nombre: nombreOrig)
          try fm.moveItem(at: u, to: dest)
          r.cambios.append(Traslado(u, dest, etiqueta: etiqueta))
          r.destinos.append(dest)
          r.completados.append(u)
          alAvanzar(idx + 1, 0, nombreOrig)
        } catch {
          r.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
        }
      }
      Papelera.anotar(olvidar: r.completados, defaults: defaults)
      return r

    default:
      break
    }

    // Se guardan cada pocos segundos, para que un cierre forzado no olvide todo un envío largo.
    var enviados = [(origen: URL, enPapelera: URL)]()
    var ultimoRegistro = Date()
    defer { if !enviados.isEmpty { Papelera.anotar(registrar: enviados, defaults: defaults) } }
    var bytesHechos: Int64 = 0
    var colocados: Colocados?
    for (idx, u) in urls.enumerated() {
      if cancelado() { break }
      let tam = tamanoElemento(u)
      var reportoBytes = false
      var esMoverRapido = false
      var origenAMedias = false
      let fallidosAntes = r.fallidos.count
      alAvanzar(idx, bytesHechos, u.lastPathComponent)
      do {
        guard u.path != "/" else { throw Fallo(tr("No se puede modificar el volumen raíz.")) }
        switch op {
        case .mover, .papelera, .eliminarPermanente:
          if esRaizDeVolumen(u) { throw Fallo(mensajeRaizDeVolumen(u)) }
        default: break
        }
        switch op {
        case .mover(let carpeta), .copiar(let carpeta):
          let esMover: Bool
          if case .mover = op { esMover = true } else { esMover = false }
          let directo = carpeta.appendingPathComponent(
            u.lastPathComponent, isDirectory: u.hasDirectoryPath)
          let misma = mismoNodo(u, directo) || mismaCarpeta(u.deletingLastPathComponent(), carpeta)
          if esMover && misma {
            throw Fallo(tr("Ya está en la carpeta de destino."), repetible: false)
          }
          let pol = (!esMover && misma) ? .conservar : (politicasPorURL[u.clave] ?? politica)
          let existe = existeEnDisco(directo)
          let reportarDelta: (Int64, String) -> Void = { delta, nombre in
            reportoBytes = true
            bytesHechos += delta
            r.bytesProcesados = bytesHechos
            alAvanzar(idx, bytesHechos, nombre)
          }
          if colocados == nil { colocados = Colocados(en: carpeta) }
          let yaColocado = colocados?.incluye(directo) == true
          let alOmitir: (URL) -> Void = {
            r.errores.append(u.lastPathComponent + rutaDentro($0, de: u) + " · " + textoOmitido)
          }
          if existe && pol == .reemplazar && !yaColocado {
            guard !mismoNodo(u, directo) else {
              throw Fallo(tr("Ya está en la carpeta de destino."), repetible: false)
            }
            // Lo respondido vale para la versión que se mostró, aunque el trabajo lleve horas.
            if let vista = huellas?[u.clave], !esCarpeta(directo), !vista.vale(para: directo) {
              throw Fallo(textoCambioAlReemplazar)
            }
            try comprobarQueNoEntraEnSi(u, carpeta)
            var ancestro = u.deletingLastPathComponent().resolvingSymlinksInPath()
            while ancestro.path != "/" {
              if mismoNodo(ancestro, directo) {
                throw Fallo(
                  tr("No se puede combinar ni reemplazar una carpeta con algo que está dentro de ella."),
                  repetible: false)
              }
              ancestro = ancestro.deletingLastPathComponent()
            }
            if esMover && mismoVolumen(u, carpeta) { esMoverRapido = true }
            defer { colocados?.anotar(directo) }
            // El historial anterior se corta si el destino cambió: una carpeta (mezcla) pudo cambiar a
            // medias; un archivo reemplazado es otro archivo. Un reemplazo que falla no corta nada.
            let nodoAntes = inodo(directo)
            let mezcla = esCarpeta(u) && esCarpeta(directo)
            defer {
              if mezcla || inodo(directo) != nodoAntes { r.rompeHistorial = true }
            }
            var finalURL = directo
            try coordinar(origen: u, destino: directo, mover: esMover) { origC, destC in
              finalURL = try reemplazarOMezclar(
                origen: origC, destino: destC, mover: esMover,
                cancelado: cancelado, alAvance: reportarDelta, alError: { r.errores.append($0) },
                alFallar: { r.fallidos.append(($0, $1)) })
            }
            r.destinos.append(finalURL)
            // Una mezcla deja en el origen lo que no pudo combinar: ese origen no cuenta como completado.
            if esMover && existeEnDisco(u) { origenAMedias = true }
          } else {
            let d = try destino(u, en: carpeta, conservar: pol == .conservar || yaColocado)
            defer { colocados?.anotar(d) }
            var finalDest = d
            try coordinar(origen: u, destino: d, mover: esMover) { origC, destC in
              if esMover {
                if mismoVolumen(origC, destC.deletingLastPathComponent()) {
                  esMoverRapido = true
                  try fm.moveItem(at: origC, to: destC)
                  if !misma { marcarTrasladoCuarentena(en: destC) }
                } else {
                  do {
                    try moverEntreVolumenes(
                      origC, destC, alOmitir: alOmitir, cancelado: cancelado, alAvance: reportarDelta)
                  } catch let error as TrasladoAMedias {
                    // No es un paso que se pueda deshacer, y ⌘Z no debe deshacer otro anterior sin decirlo.
                    r.rompeHistorial = true
                    r.destinos.append(destC)
                    throw error
                  }
                }
                r.cambios.append(Traslado(origC, destC, etiqueta: etiqueta))
                finalDest = destC
              } else {
                try copiarConProgreso(
                  origen: origC, destino: destC, alOmitir: alOmitir, cancelado: cancelado,
                  alAvance: reportarDelta)
                r.cambios.append(Traslado(creado: destC, etiqueta: etiqueta))
                finalDest = destC
              }
            }
            r.destinos.append(finalDest)
          }
        case .renombrar(let nombre):
          try validar(nombre)
          if quedaVacioAntesDeExtension(u, nombre) {
            throw Fallo(tr("El nombre quedaría vacío antes de la extensión."))
          }
          let d = u.deletingLastPathComponent().appendingPathComponent(
            nombre, isDirectory: u.hasDirectoryPath)
          if d.clave == u.clave {
            r.destinos.append(u)
          } else {
            if existeEnDisco(d) && !mismoNodo(u, d) {
              throw Fallo(tr("Ya existe «%@».", nombre))
            }
            try fm.moveItem(at: u, to: d)
            r.cambios.append(Traslado(u, d, etiqueta: etiqueta))
            r.destinos.append(d)
          }
        case .papelera:
          var d: NSURL?
          try fm.trashItem(at: u, resultingItemURL: &d)
          if let d {
            let dest = d as URL
            enviados.append((u, dest))
            if Date().timeIntervalSince(ultimoRegistro) > 5 {
              Papelera.anotar(registrar: enviados, defaults: defaults)
              enviados = []
              ultimoRegistro = Date()
            }
            r.cambios.append(Traslado(u, dest, etiqueta: etiqueta))
          }
        case .eliminarPermanente:
          if let vista = huellas?[u.clave], existeEnDisco(u), !vista.vale(para: u) {
            throw Fallo(tr("El elemento cambió después de que confirmaste, así que no se eliminó."))
          }
          try borrarDefinitivo(u)
        default: break
        }
        if !origenAMedias { r.completados.append(u) }
        if !reportoBytes && !esMoverRapido {
          bytesHechos += tam
          r.bytesProcesados = bytesHechos
        }
        alAvanzar(idx + 1, bytesHechos, u.lastPathComponent)
      } catch is CancelacionOperacion {
        break
      } catch {
        if case .papelera = op, Papelera.esErrorSinPapelera(error) {
          r.sinPapelera.append(u)
        } else {
          r.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
          switch op {
          case .copiar(let carpeta), .mover(let carpeta):
            if error is TrasladoAMedias { break }
            // Se repite entero, no además lo que ya había fallado adentro.
            r.fallidos.removeSubrange(fallidosAntes...)
            if (error as? Fallo)?.repetible != false { r.fallidos.append((u, carpeta)) }
          default: break
          }
        }
      }
    }
    return r
  }

  /// Tras deshacer o rehacer: lo que entró en una Papelera se puede sacar de ella y lo que salió se olvida.
  private static func anotarEnPapelera(
    _ trasladados: [(desde: URL, hacia: URL)], registrar: [(origen: URL, enPapelera: URL)] = [],
    olvidar: [URL] = [], defaults: UserDefaults
  ) {
    Papelera.anotar(
      registrar: registrar
        + trasladados.filter { Papelera.esEnAlgunaPapelera($0.hacia) }
        .map { (origen: $0.desde, enPapelera: $0.hacia) },
      olvidar: olvidar + trasladados.map(\.desde).filter(Papelera.esEnAlgunaPapelera),
      defaults: defaults)
  }

  // Pilas de deshacer y rehacer tras una operación; aparte de Navegador.ejecutar para probarlas sin interfaz.
  static func anotarHistorial(
    _ op: Operacion, _ r: Resultado, historial: inout [[Traslado]], rehacer: inout [[Traslado]]
  ) {
    let misma = { (entrada: [Traslado], pasos: [Traslado]) in
      entrada.map { $0.ficha } == pasos.map { $0.ficha }
    }
    switch op {
    case .deshacer(let pasos):
      // Lo revertido pasa a Rehacer y en el historial queda solo lo que falta, para un segundo ⌘Z.
      if let i = historial.lastIndex(where: { misma($0, pasos) }) {
        if r.pendientes.isEmpty { historial.remove(at: i) } else { historial[i] = r.pendientes }
      }
      if !r.cambios.isEmpty { rehacer.append(r.cambios) }
    case .rehacer(let pasos):
      if let i = rehacer.lastIndex(where: { misma($0, pasos) }) {
        if r.pendientes.isEmpty { rehacer.remove(at: i) } else { rehacer[i] = r.pendientes }
      }
      if !r.cambios.isEmpty { historial.append(r.cambios) }
    default:
      if r.rompeHistorial {
        historial.removeAll()
        rehacer.removeAll()
      }
      if !r.cambios.isEmpty {
        historial.append(r.cambios)
        rehacer.removeAll()
        if historial.count > 50 { historial.removeFirst() }
      }
    }
  }

  static func esRaizDeVolumen(_ u: URL) -> Bool {
    (try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.isVolumeKey]).isVolume) == true
  }

  static func mensajeRaizDeVolumen(_ u: URL) -> String {
    tr(
      "«%@» es un volumen, así que no se puede mover, enviar a la Papelera ni eliminar. Si quieres quitarlo, expúlsalo.",
      u.lastPathComponent)
  }

  static func textoErrores(_ errores: [String]) -> String {
    let mostrados = errores.prefix(5).joined(separator: "\n")
    guard errores.count > 5 else { return mostrados }
    return mostrados + "\n\n"
      + tr("Hubo %@ errores en total; aquí se muestran los primeros %@.", Idioma.numero(errores.count), "5")
  }
}

extension Navegador {
  static func resumenArchivo(_ u: URL, cancelado: () -> Bool = { false }) -> String {
    var u = u
    u.removeAllCachedResourceValues()
    let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey])
    let esDir = v?.isDirectory == true && v?.isPackage != true
    // Un paquete (.app, .bundle) es una carpeta: su tamaño es la suma de lo que contiene.
    let bytes =
      v?.isPackage == true
      ? Operaciones.calcularTamanoTotal([u], cancelado: cancelado) : Int64(v?.fileSize ?? 0)
    let tam = esDir ? tr("Carpeta") : legible(bytes)
    let fecha = v?.contentModificationDate.map { Fechas.actual.mostrar($0) } ?? "—"
    return "\(tam) · \(fecha)"
  }

  private func tituloOperacion(_ op: Operacion, cantidad: Int) -> String {
    switch op {
    case .copiar(let d):
      return cantidad == 1
        ? tr("Copiando a «%@»", d.titulo)
        : tr("Copiando %@ elementos a «%@»", Idioma.numero(cantidad), d.titulo)
    case .mover(let d):
      return cantidad == 1
        ? tr("Moviendo a «%@»", d.titulo)
        : tr("Moviendo %@ elementos a «%@»", Idioma.numero(cantidad), d.titulo)
    case .papelera: return tr("Moviendo a la Papelera")
    case .eliminarPermanente: return tr("Eliminando permanentemente")
    case .vaciarPapelera: return tr("Vaciando Papelera")
    case .sacarDePapelera: return tr("Sacando de la Papelera")
    case .renombrar, .renombrarLote: return tr("Renombrando")
    case .crear, .carpetaConSeleccion: return tr("Creando carpeta")
    case .crearArchivo: return tr("Creando archivo")
    case .deshacer: return tr("Deshaciendo")
    case .rehacer: return tr("Rehaciendo")
    case .accion(let a):
      switch a {
      case .comprimir, .comprimirFormato: return tr("Comprimiendo")
      case .descomprimir: return tr("Extrayendo")
      case .duplicar: return tr("Duplicando")
      case .alias: return tr("Creando alias")
      case .pdf: return tr("Creando PDF")
      case .girar, .png, .jpeg: return tr("Procesando imágenes")
      }
    }
  }

  private func tituloOperacionCompletada(_ op: Operacion, cantidad: Int) -> String {
    switch op {
    case .copiar(let d):
      return cantidad == 1
        ? tr("Copiado a «%@»", d.titulo)
        : tr("Copiados %@ elementos a «%@»", Idioma.numero(cantidad), d.titulo)
    case .mover(let d):
      return cantidad == 1
        ? tr("Movido a «%@»", d.titulo)
        : tr("Movidos %@ elementos a «%@»", Idioma.numero(cantidad), d.titulo)
    case .papelera: return tr("Movido a la Papelera")
    case .eliminarPermanente: return tr("Eliminado permanentemente")
    case .vaciarPapelera: return tr("Papelera vaciada")
    case .sacarDePapelera: return tr("Sacado de la Papelera")
    case .renombrar, .renombrarLote: return tr("Renombrado")
    case .crear, .carpetaConSeleccion: return tr("Carpeta creada")
    case .crearArchivo: return tr("Archivo creado")
    case .deshacer: return tr("Deshecho")
    case .rehacer: return tr("Rehecho")
    case .accion(let a):
      switch a {
      case .comprimir, .comprimirFormato: return tr("Comprimido")
      case .descomprimir: return tr("Extraído")
      case .duplicar: return tr("Duplicado")
      case .alias: return tr("Alias creado")
      case .pdf: return tr("PDF creado")
      case .girar, .png, .jpeg: return tr("Imágenes procesadas")
      }
    }
  }

  /// Abre el editor del nombre cuando la carpeta termine de leerse, tarde lo que tarde, salvo que
  /// entretanto se elija otra cosa o se cambie de carpeta.
  func iniciarRenombreCuandoCargue(_ u: URL) {
    let carpeta = u.deletingLastPathComponent().clave
    // Lo publicado llega antes de guardarse; en la vuelta siguiente la lista ya está al día.
    esperaRenombre = $visibles.receive(on: DispatchQueue.main).sink { [weak self] _ in
      guard let self else { return }
      guard !self.detenido, self.url.clave == carpeta,
        self.seleccion.allSatisfy({ $0.clave == u.clave })
      else {
        self.esperaRenombre = nil
        return
      }
      guard !self.esperando, let fila = self.visibles.first(where: { $0.url.clave == u.clave }) else { return }
      self.esperaRenombre = nil
      self.seleccion = [fila.url]
      _ = self.panel?.iniciarRenombre(fila.url)
    }
  }

  private struct RespuestaConflicto {
    let politica: PoliticaConflicto
    let huella: Huella
    let clase: PreguntaConflicto.Clase
  }

  /// Lo que una operación necesita saber del disco antes de empezar. Se averigua fuera del hilo principal
  /// y al pedirla, sin esperar su turno en la cola.
  private final class Preparacion {
    var op: Operacion
    var fuentes: [URL]
    var respuestas = [String: RespuestaConflicto]()
    var sigue = false
    let lista = DispatchGroup()
    init(_ op: Operacion, _ fuentes: [URL]) {
      self.op = op
      self.fuentes = fuentes
    }
  }

  /// Devuelve por qué la operación no puede empezar, para decirlo en el hilo principal; nil si puede.
  private func preparar(_ p: Preparacion, corte: Int?, alPegar: Bool) -> (() -> Void)? {
    if alPegar, case .mover(let d) = p.op {
      p.fuentes.removeAll { Operaciones.mismaCarpeta($0.deletingLastPathComponent(), d) }
      guard !p.fuentes.isEmpty else {
        return {
          if let corte { if corte == self.cambioCorte { self.cancelarCorte() } } else { NSSound.beep() }
        }
      }
    }
    p.op = Operaciones.destinoReal(p.op)
    // Un volumen de solo lectura (una imagen de disco montada) se avisa una vez, antes de empezar.
    let escrito: URL? = {
      switch p.op {
      case .mover(let u), .copiar(let u), .crear(let u, _), .crearArchivo(let u, _),
        .carpetaConSeleccion(let u, _):
        return u
      case .papelera, .eliminarPermanente, .renombrar, .renombrarLote, .accion:
        return p.fuentes.first
      default: return nil
      }
    }()
    if let escrito, Operaciones.soloLectura(escrito) {
      return {
        avisar(tr("«%@» está en un volumen de solo lectura, así que no se puede modificar.", self.nombre(escrito)))
      }
    }
    // Como en Finder: trasladar desde un volumen de solo lectura es copiar.
    if case .mover(let d) = p.op, !p.fuentes.isEmpty, p.fuentes.allSatisfy(Operaciones.soloLectura) {
      p.op = .copiar(d)
    }
    return nil
  }

  /// Busca los nombres que ya existen en el destino y pregunta por los que no tienen una respuesta
  /// vigente: reemplazar vale solo para la versión que se mostró. Devuelve qué hacer con cada origen (los que
  /// no aparecen no tienen conflicto), o nil si se cancela. Solo lee; se llama fuera del hilo principal.
  private func resolverConflictos(
    _ p: Preparacion, _ tarea: TareaOperacion
  ) -> [String: PoliticaConflicto]? {
    let carpeta: URL
    let esMover: Bool
    switch p.op {
    case .mover(let d): (carpeta, esMover) = (d, true)
    case .copiar(let d): (carpeta, esMover) = (d, false)
    default: return [:]
    }
    typealias Clases = (origen: PreguntaConflicto.Clase, existente: PreguntaConflicto.Clase)
    var politicas = [String: PoliticaConflicto]()
    var pendientes = [(origen: URL, existente: URL, clases: Clases)]()
    var padres = [URL: Bool]()
    for u in p.fuentes {
      if tarea.estaCancelada { return nil }
      let directo = carpeta.appendingPathComponent(u.lastPathComponent, isDirectory: u.hasDirectoryPath)
      let padre = u.deletingLastPathComponent()
      let enCasa = padres[padre] ?? Operaciones.mismaCarpeta(padre, carpeta)
      padres[padre] = enCasa
      if enCasa || Operaciones.mismoNodo(u, directo) {
        if !esMover { politicas[u.clave] = .conservar }
        continue
      }
      let previa = p.respuestas[u.clave]
      guard Operaciones.existeEnDisco(directo) else {
        // Lo que se pidió omitir se omite aunque el existente ya no esté.
        if previa?.politica == .omitir { politicas[u.clave] = .omitir }
        continue
      }
      let clases = (PreguntaConflicto.clase(u), PreguntaConflicto.clase(directo))
      if let previa, previa.clase == clases.0,
        // Omitir y Conservar ambos no tocan al existente, así que valen aunque cambie.
        previa.politica != .reemplazar || previa.huella.vale(para: directo)
      {
        politicas[u.clave] = previa.politica
      } else {
        pendientes.append((u, directo, clases))
      }
    }
    // La huella se toma antes de leer lo que muestra la pregunta: si cambia entre medio, se vuelve a preguntar.
    var porPreguntar = [(huella: Huella, conflicto: Conflicto)]()
    for c in pendientes {
      if tarea.estaCancelada { return nil }
      guard let huella = Huella(c.existente) else { continue }
      porPreguntar.append(
        (
          huella,
          Conflicto(
            origen: c.origen, existente: c.existente, clases: c.clases,
            cancelado: { tarea.estaCancelada })
        ))
    }
    if !porPreguntar.isEmpty {
      guard let r = PreguntaConflicto(porPreguntar.map(\.conflicto)).esperar(en: self, tarea) else {
        return nil
      }
      for (politica, c) in zip(r, porPreguntar) {
        p.respuestas[c.conflicto.origen.clave] = RespuestaConflicto(
          politica: politica, huella: c.huella, clase: c.conflicto.clases.origen)
      }
    }
    // Con la pregunta abierta el existente pudo cambiar: no se reemplaza una versión que no se mostró.
    return pendientes.isEmpty ? politicas : resolverConflictos(p, tarea)
  }

  /// La entrada de una pila que toca con este ⌘Z: la última que otro ⌘Z no haya pedido ya.
  private func reservarHistorial(_ pasos: [Traslado], _ pila: [[Traslado]]) -> [Traslado]? {
    let libre = { (e: [Traslado]) in !e.contains { self.historialPedido.contains($0.ficha) } }
    guard let entrada = libre(pasos) ? pasos : pila.last(where: libre) else { return nil }
    historialPedido.formUnion(entrada.map(\.ficha))
    return entrada
  }

  func ejecutar(
    _ pedida: Operacion, _ urls: [URL], corte: Int? = nil, renombrarAlCrear: Bool = false,
    alPegar: Bool = false, vistos: [String: Huella] = [:], alCerrar: ((_ empezo: Bool) -> Void)? = nil
  ) {
    if volumenAusente(pedida) { alCerrar?(false); return }
    var pedida = pedida
    let yaPedidos = historialPedido
    var reservados = [UUID]()
    let totalItems: Int
    switch pedida {
    case .renombrarLote(let pares): totalItems = max(1, pares.count)
    case .deshacer(let pasos):
      guard let entrada = reservarHistorial(pasos, historial) else { return NSSound.beep() }
      pedida = .deshacer(entrada)
      reservados = entrada.map(\.ficha)
      totalItems = max(1, entrada.count)
    case .rehacer(let pasos):
      guard let entrada = reservarHistorial(pasos, pilaRehacer) else { return NSSound.beep() }
      pedida = .rehacer(entrada)
      reservados = entrada.map(\.ficha)
      totalItems = max(1, entrada.count)
    default: totalItems = max(1, urls.count)
    }

    let seleccionInicial = seleccion
    let consultaInicial = consulta
    let urlInicial = url
    // Lo que llega de fuera cierra la búsqueda para mostrarse; lo que parte de sus resultados, no.
    let muestraFueraDeBusqueda: Bool
    switch pedida {
    case .crear, .crearArchivo, .copiar, .mover:
      muestraFueraDeBusqueda = !urls.contains(where: seleccion.contains)
    default: muestraFueraDeBusqueda = false
    }

    let p = Preparacion(pedida, urls)
    let cola = ColaOperaciones.compartida
    var abierta = true
    var empezo = false
    iniciarOperacion()
    // En el hilo principal, y una sola vez aunque la operación se cierre por dos caminos.
    let liberar = {
      guard abierta else { return }
      abierta = false
      self.historialPedido.subtract(reservados)
      self.finalizarOperacion()
      alCerrar?(empezo)
    }

    let realizar: (TareaOperacion?) -> Void = { tarea in
      var op = p.op
      switch op {
      case .deshacer(let pasos), .rehacer(let pasos):
        // Los pasos se eligieron al pulsar ⌘Z; si otra operación terminó antes en la cola,
        // se busca esa misma entrada y no la última del historial.
        let fichas = pasos.map(\.ficha)
        let entrada: [Traslado]? = DispatchQueue.main.sync {
          var pila = self.historial
          if case .rehacer = op { pila = self.pilaRehacer }
          // Un ⌘Z anterior que falló dejó su entrada: seguir desharía lo de antes sin lo de después.
          guard !self.detenido, !pila.contains(where: { $0.contains { yaPedidos.contains($0.ficha) } })
          else { return nil }
          return pila.last { $0.map(\.ficha) == fichas }
        }
        guard let entrada, !entrada.isEmpty else {
          DispatchQueue.main.async {
            if let tarea { cola.descartar(tarea) }
            liberar()
          }
          return
        }
        if case .deshacer = op { op = .deshacer(entrada) } else { op = .rehacer(entrada) }
      default: break
      }

      var fuentes = p.fuentes
      var politicas = [String: PoliticaConflicto]()
      if let tarea {
        // Llegó el turno: lo que cambió desde que se respondió se vuelve a preguntar.
        guard let resueltas = self.resolverConflictos(p, tarea) else {
          tarea.cancelar()
          DispatchQueue.main.async(execute: liberar)
          return
        }
        politicas = resueltas
        DispatchQueue.main.async {
          empezo = true
          // Lo que se tardó en responder no es duración de la operación.
          tarea.inicio = Date()
        }
        fuentes.removeAll { politicas[$0.clave] == .omitir }
        let paraMedir: [URL]?
        switch op {
        case .copiar, .accion(.duplicar):
          paraMedir = fuentes
        case .mover(let carpeta):
          let remotos = fuentes.filter { !Operaciones.mismoVolumen($0, carpeta) }
          paraMedir = remotos.isEmpty ? nil : remotos
        default:
          paraMedir = nil
        }
        // El total en bytes se mide al empezar la tarea, fuera del hilo principal.
        if let paraMedir {
          let totalReal = Operaciones.calcularTamanoTotal(
            paraMedir, cancelado: { tarea.estaCancelada })
          tarea.iniciarMedicion(bytesTotales: totalReal)
        }
      }
      let omitidos = p.fuentes.count - fuentes.count

      let huellas = p.respuestas.filter { $1.politica == .reemplazar }.mapValues(\.huella)
      let r = Operaciones.ejecutar(
        op, sobre: fuentes, politica: .omitir, politicasPorURL: politicas,
        huellas: vistos.merging(huellas) { $1 },
        defaults: self.prefs.valores,
        cancelado: { tarea?.estaCancelada == true },
        alAvanzar: { hechos, bytes, nombre in
          tarea?.registrarProgreso(completados: hechos, bytesHechos: bytes, elemento: nombre)
        })

      let esHistorial: Bool
      switch op {
      case .deshacer, .rehacer: esHistorial = true
      default: esHistorial = false
      }
      if esHistorial {
        // Actualizar las pilas de historial antes de liberar la cola serial para evitar carreras en ⌘Z doble.
        DispatchQueue.main.sync {
          Operaciones.anotarHistorial(op, r, historial: &self.historial, rehacer: &self.pilaRehacer)
        }
      }

      DispatchQueue.main.async {
        if let tarea {
          self.resumir(tarea, op, r, omitidos: omitidos)
        }
        if !esHistorial {
          Operaciones.anotarHistorial(op, r, historial: &self.historial, rehacer: &self.pilaRehacer)
        }
        if let corte, corte == self.cambioCorte, self.portapapeles.changeCount == corte,
          !r.completados.isEmpty
        {
          let movidos = Set(r.completados)
          let quedan = self.cortados.filter { !movidos.contains($0) }
          self.cortados = quedan
          self.portapapeles.clearContents()
          if quedan.isEmpty {
            self.cambioCorte = -1
          } else {
            self.portapapeles.writeObjects(quedan as [NSURL])
            self.cambioCorte = self.portapapeles.changeCount
          }
        }
        let reintentar = tarea.flatMap { self.ofrecerReintento($0, op, r, corte: corte) }
        liberar()
        guard !self.detenido else {
          // La ventana se cerró con la operación en curso: el error se avisa igual.
          if !r.errores.isEmpty { avisar(Operaciones.textoErrores(r.errores), reintentar: reintentar) }
          return
        }
        let mostrar = r.destinos.filter {
          let padre = $0.deletingLastPathComponent()
          return padre.clave == self.url.clave
            || (self.permiteDesplegar && self.despliegues.abierta(padre))
        }
        // Lo que ya no se ve se quitó solo (se movió o cambió de nombre); lo demás lo cambió el usuario.
        let sinTocar =
          self.url == urlInicial && self.consulta == consultaInicial
          && self.seleccion.isSubset(of: seleccionInicial)
          && seleccionInicial.subtracting(self.seleccion).isDisjoint(with: self.visibles.map(\.url))
        if !mostrar.isEmpty, sinTocar {
          if muestraFueraDeBusqueda, !self.consulta.isEmpty { self.consulta = "" }
          self.seleccion = Set(mostrar)
          self.objetivo = mostrar.first
        }
        self.cargar()
        self.actualizarUbicaciones()
        Papelera.tieneContenido()
        if !r.completados.isEmpty {
          switch op {
          case .papelera: SonidoSistema.reproducirPapelera(vaciar: false)
          case .vaciarPapelera: SonidoSistema.reproducirPapelera(vaciar: true)
          default: break
          }
        }
        if renombrarAlCrear, sinTocar, r.errores.isEmpty, let creado = mostrar.first {
          self.iniciarRenombreCuandoCargue(creado)
        }
        if !r.sinPapelera.isEmpty {
          // Fuera de este bloque, como en avisar: la pregunta no deja sin atender la cola principal.
          RunLoop.main.perform { self.eliminarInmediatamente(r.sinPapelera, sinPapelera: true) }
        }
        if !r.errores.isEmpty { avisar(Operaciones.textoErrores(r.errores), reintentar: reintentar) }
      }
    }

    switch pedida {
    case .crear, .crearArchivo, .renombrar:
      Operaciones.colaRapida.async {
        if let impedimento = self.preparar(p, corte: corte, alPegar: alPegar) {
          DispatchQueue.main.async {
            impedimento()
            liberar()
          }
        } else {
          realizar(nil)
        }
      }
      return
    default: break
    }

    p.lista.enter()
    let tarea = cola.encolar(
      titulo: tituloOperacion(pedida, cantidad: totalItems), total: totalItems,
      tituloCompletado: tituloOperacionCompletada(pedida, cantidad: totalItems)
    ) { tarea in
      // El turno se conserva mientras se responde; cancelar lo cede aunque el disco no conteste.
      while p.lista.wait(timeout: .now() + 0.1) == .timedOut && !tarea.estaCancelada {}
      guard !tarea.estaCancelada, p.sigue else { return DispatchQueue.main.async(execute: liberar) }
      realizar(tarea)
    }
    switch pedida {
    case .mover, .papelera, .eliminarPermanente:
      tarea.salientes = Set(urls)
      tarea.redibujarSalientes()
    default: break
    }
    DispatchQueue.global(qos: .userInitiated).async {
      defer { p.lista.leave() }
      if let impedimento = self.preparar(p, corte: corte, alPegar: alPegar) {
        DispatchQueue.main.async {
          cola.descartar(tarea)
          impedimento()
          liberar()
        }
        return
      }
      let op = p.op
      let cantidad = p.fuentes.isEmpty ? totalItems : p.fuentes.count
      DispatchQueue.main.async {
        // El destino real de un enlace, o un traslado que en realidad es copia, cambian el título.
        tarea.titulo = self.tituloOperacion(op, cantidad: cantidad)
        tarea.total = cantidad
        if case .copiar(let d) = op { tarea.destino = d }
        if case .mover(let d) = op { tarea.destino = d }
      }
      if self.resolverConflictos(p, tarea) == nil {
        tarea.cancelar()
        DispatchQueue.main.async(execute: liberar)
        return
      }
      p.sigue = true
    }
  }

  /// Repetir solo lo que no llegó, cada cosa a la carpeta a la que iba. Es una operación nueva: un nombre
  /// que ya exista se vuelve a preguntar.
  private func ofrecerReintento(
    _ tarea: TareaOperacion, _ op: Operacion, _ r: Resultado, corte: Int?
  ) -> (() -> Void)? {
    guard !tarea.estaCancelada, !r.fallidos.isEmpty else { return nil }
    switch op {
    // Lo cortado que no se movió sigue en el portapapeles y sale de ahí si ahora se mueve.
    case .mover: return ofrecer(tarea, r.fallidos, mover: true, corte: corte == nil ? nil : cambioCorte)
    case .copiar: return ofrecer(tarea, r.fallidos, mover: false, corte: nil)
    default: return nil
    }
  }

  /// La fila anterior se quita cuando la repetición ya se hizo. Lo que no llegó a empezar (sin el disco, o
  /// si se cancela la pregunta) se vuelve a ofrecer.
  @discardableResult private func ofrecer(
    _ tarea: TareaOperacion, _ fallidos: [(origen: URL, carpeta: URL)], mover: Bool, corte: Int?
  ) -> () -> Void {
    let reintentar = { [weak self, weak tarea] in
      guard let tarea, tarea.reintentar != nil else { return }
      guard let n = self.flatMap({ $0.detenido ? nil : $0 }) ?? Aplicacion.actual?.activo else { return NSSound.beep() }
      tarea.reintentar = nil
      var carpetas = [URL]()
      for f in fallidos where !carpetas.contains(f.carpeta) { carpetas.append(f.carpeta) }
      var faltan = carpetas.count
      var quedan = [(origen: URL, carpeta: URL)]()
      for c in carpetas {
        let suyos = fallidos.filter { $0.carpeta == c }
        n.ejecutar(mover ? .mover(c) : .copiar(c), suyos.map(\.origen), corte: corte) { empezo in
          if !empezo { quedan += suyos }
          faltan -= 1
          guard faltan == 0 else { return }
          if quedan.isEmpty {
            ColaOperaciones.compartida.quitar(tarea)
          } else {
            n.ofrecer(tarea, quedan, mover: mover, corte: corte)
          }
        }
      }
    }
    tarea.reintentar = reintentar
    return reintentar
  }

  /// Deja en la fila de la cola lo que de verdad se hizo.
  private func resumir(_ tarea: TareaOperacion, _ op: Operacion, _ r: Resultado, omitidos: Int) {
    let hechos = r.completados.count
    tarea.terminar(completados: hechos, bytes: r.bytesProcesados, errores: r.errores)
    if tarea.estaCancelada {
      let total = Idioma.numero(tarea.total)
      let n = Idioma.numero(hechos)
      switch op {
      case .copiar:
        tarea.detalle = tr(hechos == 1 ? "Se copió %@ de %@." : "Se copiaron %@ de %@.", n, total)
      case .mover:
        tarea.detalle = tr(hechos == 1 ? "Se movió %@ de %@." : "Se movieron %@ de %@.", n, total)
      case .vaciarPapelera:
        // No se sabe de antemano cuántos son.
        tarea.detalle = tr(hechos == 1 ? "Se eliminó %@ elemento." : "Se eliminaron %@ elementos.", n)
      default:
        tarea.detalle = tr(hechos == 1 ? "Se completó %@ de %@." : "Se completaron %@ de %@.", n, total)
      }
      return
    }
    tarea.tituloCompletado = tituloOperacionCompletada(op, cantidad: max(1, hechos))
    guard omitidos > 0 else { return }
    tarea.detalle = tr(
      omitidos == 1 ? "%@ elemento omitido" : "%@ elementos omitidos", Idioma.numero(omitidos))
    if hechos == 0, r.errores.isEmpty {
      tarea.sinCambios = true
      switch op {
      case .mover(let d): tarea.tituloCompletado = tr("No se movió nada a «%@»", d.titulo)
      case .copiar(let d): tarea.tituloCompletado = tr("No se copió nada a «%@»", d.titulo)
      default: break
      }
    }
  }

  func copiar(_ cortar: Bool) {
    let urls = seleccionSinDescendientes
    guard !urls.isEmpty else { return }
    let p = portapapeles
    p.clearContents()
    p.writeObjects(urls as [NSURL])
    cortados = cortar ? urls : []
    cambioCorte = cortar ? p.changeCount : -1
  }
  func cancelarCorte() {
    if cambioCorte == portapapeles.changeCount { portapapeles.clearContents() }
    cortados = []
    cambioCorte = -1
  }
  func pegar(en carpeta: URL? = nil) {
    let p = portapapeles
    let d = carpeta ?? url
    if cambioCorte == p.changeCount && !cortados.isEmpty {
      ejecutar(.mover(d), cortados, corte: cambioCorte, alPegar: true)
    } else {
      cortados = []
      cambioCorte = -1
      let fuentes = leerURLs(p)
      guard !fuentes.isEmpty else {
        NSSound.beep()
        return
      }
      ejecutar(.copiar(d), fuentes)
    }
  }
  func moverAlPegar(en carpeta: URL? = nil) {
    let p = portapapeles
    let d = carpeta ?? url
    let esCortePropio = cambioCorte == p.changeCount && !cortados.isEmpty
    let fuentes = esCortePropio ? cortados : leerURLs(p)
    guard !fuentes.isEmpty else {
      NSSound.beep()
      return
    }
    ejecutar(.mover(d), fuentes, corte: esCortePropio ? cambioCorte : nil, alPegar: true)
  }
  func nuevaCarpeta() {
    if let nombre = pedir(tr("Nueva carpeta"), inicial: tr("Carpeta sin título")) {
      ejecutar(.crear(url, nombre), [])
    }
  }
  func nuevaCarpetaInmediata() {
    guard panel != nil else {
      nuevaCarpeta()
      return
    }
    ejecutar(.crear(url, tr("Carpeta sin título")), [], renombrarAlCrear: true)
  }
  func nuevoArchivo() {
    ejecutar(.crearArchivo(url, tr("Sin título.txt")), [], renombrarAlCrear: true)
  }
  func nuevaCarpetaConSeleccion() {
    let items = seleccionSinDescendientes
    guard !items.isEmpty else {
      nuevaCarpeta()
      return
    }
    if let nombre = pedir(tr("Nueva carpeta con la selección"), inicial: tr("Nueva carpeta con ítems")) {
      ejecutar(.carpetaConSeleccion(url, nombre), items)
    }
  }
  func renombrar() {
    let items = seleccionSinDescendientes
    if items.count > 1 {
      GestorRenombreMasivo.compartido.abrir(items, navegador: self)
      return
    }
    guard items.count == 1, let u = items.first else { return }
    if panel?.iniciarRenombre(u) == true { return }
    guard let escrito = pedir(tr("Renombrar"), inicial: u.lastPathComponent),
      let nombre = confirmarExtension(de: u, a: escrito), nombre != u.lastPathComponent
    else { return }
    ejecutar(.renombrar(nombre), [u])
  }
  /// ⌘⌫: a la Papelera; dentro de ella, como en Finder, devuelve cada elemento a su lugar.
  func trash() {
    let items = seleccionSinDescendientes
    let tirados = items.filter(Papelera.esEnAlgunaPapelera)
    if !tirados.isEmpty { ejecutar(.sacarDePapelera, tirados) }
    moverAPapelera(items)
  }

  private static var enRevision = Set<Set<String>>()
  /// Lee el disco fuera del hilo principal (un NAS puede tardar o no responder) y después sigue en él.
  /// Pedir lo mismo otra vez mientras tanto no repite la pregunta.
  private func revisar<T>(
    _ clave: Set<String>, _ leer: @escaping () -> T, _ seguir: @escaping (T) -> Void
  ) {
    guard Self.enRevision.insert(clave).inserted else { return }
    iniciarOperacion()
    DispatchQueue.global(qos: .userInitiated).async {
      let leido = leer()
      DispatchQueue.main.async {
        // Fuera de este bloque, como en avisar: la pregunta no deja sin atender la cola principal.
        RunLoop.main.perform {
          self.finalizarOperacion()
          if !self.detenido { seguir(leido) }
          Self.enRevision.remove(clave)
        }
      }
    }
  }
  private struct RevisionEliminar {
    var volumen: URL?
    var soloLectura: URL?
    var sinPapelera = Set<URL>()
    // Lo que se va a eliminar es esto: si cambia mientras espera en la cola, se conserva.
    var huellas = [String: Huella]()

    init(_ fuentes: [URL], eliminar: Bool = false) {
      var admite = [AnyHashable: Bool]()
      // Un solo límite para todo: la pregunta no puede tardar.
      let limite = Date().addingTimeInterval(1.5)
      for u in fuentes {
        let v = try? URL(fileURLWithPath: u.path, isDirectory: u.hasDirectoryPath)
          .resourceValues(forKeys: [.isVolumeKey, .volumeIsReadOnlyKey, .volumeIdentifierKey])
        if v?.isVolume == true { volumen = volumen ?? u }
        if v?.volumeIsReadOnly == true { soloLectura = soloLectura ?? u }
        let id = v?.volumeIdentifier as? AnyHashable
        let soporta = id.flatMap { admite[$0] } ?? Papelera.soportaPapelera(u)
        if let id { admite[id] = soporta }
        if !soporta { sinPapelera.insert(u) }
        if eliminar || !soporta { huellas[u.clave] = Huella(u, dentro: .todo, limite: limite) }
      }
    }
  }
  /// Avisa si algo de lo pedido no se puede eliminar.
  private func impide(_ r: RevisionEliminar) -> Bool {
    if let v = r.volumen {
      avisar(Operaciones.mensajeRaizDeVolumen(v))
      return true
    }
    if let ro = r.soloLectura {
      avisar(tr("«%@» está en un volumen de solo lectura, así que no se puede modificar.", nombre(ro)))
      return true
    }
    return false
  }
  /// Lo que ya está en una Papelera se queda donde está: eliminarlo de forma permanente se pide aparte.
  func moverAPapelera(_ pedidas: [URL], confirmarPapelera: Bool? = nil) {
    let fuentes = pedidas.filter { !Papelera.esEnAlgunaPapelera($0) }
    guard !fuentes.isEmpty else { return }
    revisar(Set(fuentes.map(\.clave)), { RevisionEliminar(fuentes) }) { r in
      guard !self.impide(r) else { return }
      let conPapelera = fuentes.filter { !r.sinPapelera.contains($0) }
      let sinPapelera = fuentes.filter { r.sinPapelera.contains($0) }
      if !conPapelera.isEmpty {
        let pedirConfirmacion = confirmarPapelera ?? self.ajustes.confirmarPapelera
        if !pedirConfirmacion
          || confirmar(
            conPapelera.count == 1
              ? tr("¿Mover «%@» a la Papelera?", String(conPapelera[0].titulo))
              : tr("¿Mover %@ elementos a la Papelera?", Idioma.numero(conPapelera.count)),
            boton: tr("Mover a la Papelera"))
        {
          self.ejecutar(.papelera, conPapelera)
        }
      }
      if !sinPapelera.isEmpty { self.preguntarEliminar(sinPapelera, r.huellas, sinPapelera: true) }
    }
  }
  func eliminarInmediatamente(_ especificos: [URL]? = nil, sinPapelera: Bool = false) {
    let fuentes = especificos ?? seleccionSinDescendientes
    guard !fuentes.isEmpty else { return }
    revisar(Set(fuentes.map(\.clave)), { RevisionEliminar(fuentes, eliminar: true) }) { r in
      if !self.impide(r) { self.preguntarEliminar(fuentes, r.huellas, sinPapelera: sinPapelera) }
    }
  }
  private func preguntarEliminar(_ fuentes: [URL], _ vistos: [String: Huella], sinPapelera: Bool) {
    let pregunta: String
    if sinPapelera {
      pregunta =
        fuentes.count == 1
        ? tr(
          "¿Eliminar «%@» permanentemente? Este volumen no tiene Papelera y la acción no se puede deshacer.",
          fuentes[0].titulo)
        : tr(
          "¿Eliminar %@ elementos permanentemente? Este volumen no tiene Papelera y la acción no se puede deshacer.",
          Idioma.numero(fuentes.count))
    } else {
      pregunta =
        fuentes.count == 1
        ? tr("¿Eliminar «%@» permanentemente? Esta acción no se puede deshacer.", fuentes[0].titulo)
        : tr("¿Eliminar %@ elementos permanentemente? Esta acción no se puede deshacer.", Idioma.numero(fuentes.count))
    }
    if confirmar(pregunta, boton: tr("Eliminar"), destructivo: true) {
      ejecutar(.eliminarPermanente, fuentes, vistos: vistos)
    }
  }
  func vaciarPapelera() {
    let principal = Papelera.url
    revisar(
      [principal.clave],
      {
        let externas = Papelera.todasLasPapeleras().filter {
          $0.clave != principal.clave && Papelera.hayContenido(en: [$0])
        }
        var vistos = [String: Huella]()
        for dir in [principal] + externas {
          let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
          for u in items ?? [] { vistos[u.clave] = Huella(u, dentro: .nada) }
        }
        return (externas, vistos)
      }
    ) { (externas: [URL], vistos: [String: Huella]) in
      let discos = externas.map { "«" + Papelera.disco($0) + "»" }.joined(separator: ", ")
      if confirmar(
        externas.isEmpty
          ? tr("¿Vaciar la Papelera permanentemente? Esta acción no se puede deshacer.")
          : tr(
            "¿Vaciar la Papelera permanentemente? También se vaciará la Papelera de %@. Esta acción no se puede deshacer.",
            discos),
        boton: tr("Vaciar Papelera"), destructivo: true)
      {
        self.ejecutar(.vaciarPapelera, [principal] + externas, vistos: vistos)
      }
    }
  }
  func sacarDePapelera() {
    let fuentes = seleccionOrdenada
    guard !fuentes.isEmpty else { return }
    ejecutar(.sacarDePapelera, fuentes)
  }
  func deshacer() {
    guard !historial.isEmpty else {
      NSSound.beep()
      return
    }
    ejecutar(.deshacer(historial[historial.count - 1]), [])
  }
  func rehacer() {
    guard !pilaRehacer.isEmpty else {
      NSSound.beep()
      return
    }
    ejecutar(.rehacer(pilaRehacer[pilaRehacer.count - 1]), [])
  }
}

func leerURLs(_ p: NSPasteboard) -> [URL] {
  (p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])
    ?? []
}
