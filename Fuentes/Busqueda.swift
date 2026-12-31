// SPDX-License-Identifier: MIT
import CoreServices
import Foundation
import UniformTypeIdentifiers

enum AlcanceBusqueda: String, CaseIterable {
  case aqui, carpeta, mac
  var titulo: String {
    switch self {
    case .aqui: return tr("Solo aquí")
    case .carpeta: return tr("Esta carpeta")
    case .mac: return tr("Este Mac")
    }
  }
}

enum FiltroBusqueda: String, CaseIterable {
  case todos, nombre, carpetas, word, pdf, imagenes
  var titulo: String {
    switch self {
    case .todos: return tr("Todo")
    case .nombre: return tr("Nombre")
    case .carpetas: return tr("Carpetas")
    case .word: return "Word"
    case .pdf: return "PDF"
    case .imagenes: return tr("Imágenes")
    }
  }
  static let extensionesWord = ["doc", "docx", "docm", "dot", "dotx", "dotm"]
  static func esImagen(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    guard !ext.isEmpty, let tipo = UTType(filenameExtension: ext) else { return false }
    return !tipo.conforms(to: .pdf) && tipo.conforms(to: .image)
  }
}

/// Cuándo se modificó lo que se busca, contando días completos.
enum FechaBusqueda: String, CaseIterable {
  case cualquiera, hoy, semana, mes, ano
  var titulo: String {
    switch self {
    case .cualquiera: return tr("Cualquier fecha")
    case .hoy: return tr("Hoy")
    case .semana: return tr("Últimos 7 días")
    case .mes: return tr("Últimos 30 días")
    case .ano: return tr("Último año")
    }
  }
  func desde(_ ahora: Date = Date()) -> Date? {
    let c = Calendar.current, hoy = c.startOfDay(for: ahora)
    switch self {
    case .cualquiera: return nil
    case .hoy: return hoy
    case .semana: return c.date(byAdding: .day, value: -6, to: hoy)
    case .mes: return c.date(byAdding: .day, value: -29, to: hoy)
    case .ano: return c.date(byAdding: .year, value: -1, to: hoy)
    }
  }
}

/// Lo que se busca: palabras que deben estar todas, en cualquier orden, y frases exactas entre comillas.
/// Es la misma regla para Spotlight, para el recorrido por nombre y para «Solo aquí».
struct ConsultaBusqueda {
  let terminos: [String]
  let filtro: FiltroBusqueda
  /// Modificado desde este momento; nil si vale cualquier fecha.
  let desde: Date?

  init(_ texto: String, _ filtro: FiltroBusqueda, _ fecha: FechaBusqueda = .cualquiera) {
    self.filtro = filtro
    desde = fecha.desde()
    var lista = [String](), actual = "", enFrase = false
    func cerrar() {
      let t = actual.trimmingCharacters(in: .whitespacesAndNewlines)
      if !t.isEmpty { lista.append(t) }
      actual = ""
    }
    for c in texto {
      if "\"“”«»".contains(c) {
        cerrar()
        enFrase.toggle()
      } else if !enFrase && c.isWhitespace {
        cerrar()
      } else {
        actual.append(c)
      }
    }
    cerrar()
    terminos = lista.isEmpty ? [texto] : lista
  }

  func coincide(_ u: URL, nombre: String, carpeta: Bool, fecha: Date?) -> Bool {
    if let desde, fecha.map({ $0 < desde }) ?? true { return false }
    guard terminos.allSatisfy({ nombre.localizedStandardContains($0) }) else { return false }
    switch filtro {
    case .todos, .nombre: return true
    case .carpetas: return carpeta
    case .word: return !carpeta && FiltroBusqueda.extensionesWord.contains(u.pathExtension.lowercased())
    case .pdf: return !carpeta && u.pathExtension.lowercased() == "pdf"
    case .imagenes: return !carpeta && FiltroBusqueda.esImagen(u)
    }
  }

  var predicado: NSPredicate {
    let conContenido = filtro == .todos || filtro == .word || filtro == .pdf
    var partes = terminos.map { t in
      conContenido
        ? NSPredicate(
          format: "(kMDItemFSName CONTAINS[cd] %@) OR (kMDItemTextContent CONTAINS[cd] %@)", t, t)
        : NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", t)
    }
    switch filtro {
    case .todos, .nombre: break
    case .carpetas: partes.append(NSPredicate(format: "kMDItemContentTypeTree == 'public.folder'"))
    case .word:
      partes.append(
        NSCompoundPredicate(
          orPredicateWithSubpredicates: FiltroBusqueda.extensionesWord.map {
            NSPredicate(format: "kMDItemFSName LIKE[c] %@", "*." + $0)
          }))
    case .pdf: partes.append(NSPredicate(format: "kMDItemContentTypeTree == 'com.adobe.pdf'"))
    case .imagenes: partes.append(NSPredicate(format: "kMDItemContentTypeTree == 'public.image'"))
    }
    if let desde {
      partes.append(NSPredicate(format: "kMDItemFSContentChangeDate >= %@", desde as NSDate))
    }
    return partes.count == 1 ? partes[0] : NSCompoundPredicate(andPredicateWithSubpredicates: partes)
  }
}

/// Recorrido por nombre de una carpeta que Spotlight no indexa, nivel por nivel. Es un valor sin carpetas
/// abiertas: se puede dejar a medias, guardarlo con la visita y seguir después.
struct Recorrido {
  static let limite = 250
  private var nivel: [URL], siguiente = [URL]()
  private(set) var encontrados = [URL]()
  init(_ carpeta: URL) { nivel = [carpeta] }
  var completo: Bool { nivel.isEmpty && siguiente.isEmpty }
  var lleno: Bool { encontrados.count >= Self.limite }

  /// Lee una carpeta más. No entra a cuentas de nube, a otros volúmenes ni a paquetes.
  mutating func avanzar(_ consulta: ConsultaBusqueda, ocultos: Bool, montajes: Set<String>) {
    if nivel.isEmpty {
      nivel = siguiente.reversed()
      siguiente = []
    }
    guard let carpeta = nivel.popLast() else { return }
    let claves: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
    let hijos =
      (try? FileManager.default.contentsOfDirectory(
        at: carpeta, includingPropertiesForKeys: Array(claves),
        options: ocultos ? [] : .skipsHiddenFiles)) ?? []
    for u in hijos where !lleno {
      let v = try? u.resourceValues(forKeys: claves)
      let esCarpeta = v?.isDirectory == true && v?.isPackage != true
      if esCarpeta, Nube.raiz(de: u) == nil, !montajes.contains(u.path) { siguiente.append(u) }
      if consulta.coincide(
        u, nombre: u.lastPathComponent, carpeta: esCarpeta, fecha: v?.contentModificationDate)
      {
        encontrados.append(u)
      }
    }
  }
}

/// Búsqueda de una visita, para encontrarla igual al volver con Atrás o desde otra pestaña.
struct BusquedaGuardada {
  var texto: String
  var alcance: AlcanceBusqueda
  var filtro: FiltroBusqueda
  var fecha: FechaBusqueda
  var resultados = [Entrada]()
  var recorrido: Recorrido?
  var terminada = false
}

final class BuscadorSpotlight {
  /// Cuánto dura cada tramo del recorrido por nombre antes de preguntar si se sigue.
  static var plazo: TimeInterval = 10
  /// Costura para las pruebas. Una carpeta está en el índice si Spotlight conoce algo dentro de ella.
  static var indexada: (URL) -> Bool = { carpeta in
    guard let q = MDQueryCreate(nil, "kMDItemFSName != \"\"" as CFString, nil, nil) else { return false }
    MDQuerySetSearchScope(q, [carpeta as CFURL] as CFArray, 0)
    MDQuerySetMaxCount(q, 1)
    return MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) && MDQueryGetResultCount(q) > 0
  }
  /// Un solo recorrido a la vez por volumen: el que quedó esperando a un servidor que no responde no
  /// detiene las búsquedas en otros discos ni suma hilos colgados en el suyo.
  private static var colas = [String: DispatchQueue]()
  private static func cola(para carpeta: URL) -> DispatchQueue {
    let punto = Montaje.punto(de: carpeta)
    if let c = colas[punto] { return c }
    let c = DispatchQueue(label: "com.arithon.archivos.busqueda", qos: .userInitiated)
    colas[punto] = c
    return c
  }

  /// Hay más resultados que el límite.
  private(set) var truncado = false
  /// Último estado del recorrido por nombre, si la carpeta no está en el índice.
  private(set) var recorrido: Recorrido?
  private var query: NSMetadataQuery?
  private var observadores = [NSObjectProtocol]()
  private var retraso: DispatchWorkItem?
  private let candadoGen = NSLock()
  private var generacion = 0
  /// Sin su ventana activa, la consulta abierta deja de actualizarse hasta que vuelva.
  var pausada = false {
    didSet {
      guard pausada != oldValue, let q = query else { return }
      if pausada { q.disableUpdates() } else { q.enableUpdates() }
    }
  }

  private func nuevaGeneracion() -> Int {
    candadoGen.withLock {
      generacion &+= 1
      return generacion
    }
  }
  private func esVigente(_ gen: Int) -> Bool { candadoGen.withLock { generacion == gen } }

  static func predicado(
    texto: String, filtro: FiltroBusqueda, fecha: FechaBusqueda = .cualquiera
  ) -> NSPredicate {
    ConsultaBusqueda(texto, filtro, fecha).predicado
  }

  /// Entrega los resultados hasta el momento y si la búsqueda terminó. `desde` sigue un recorrido por
  /// nombre que quedó a medias.
  func buscar(
    _ consulta: ConsultaBusqueda, carpeta: URL, alcance: AlcanceBusqueda, ocultos: Bool,
    desde: Recorrido? = nil, plazo: TimeInterval = BuscadorSpotlight.plazo,
    alResultados: @escaping ([URL], Bool) -> Void
  ) {
    detener()
    let gen = nuevaGeneracion()
    if let desde {
      recorrido = desde
      recorrer(consulta, carpeta, ocultos, desde, plazo, gen, alResultados)
      return
    }

    let tarea = DispatchWorkItem { [weak self] in
      guard let self, self.esVigente(gen) else { return }
      let q = NSMetadataQuery()
      q.predicate = consulta.predicado
      // «IndexedLocalComputer» no entrega nada en macOS 27.
      q.searchScopes = alcance == .carpeta ? [carpeta] : [NSMetadataQueryLocalComputerScope]
      q.sortDescriptors = [
        NSSortDescriptor(key: kMDItemFSContentChangeDate as String, ascending: false)
      ]
      q.notificationBatchingInterval = 0.25

      let entregar: (NSMetadataQuery) -> Void = { [weak self] query in
        query.disableUpdates()
        defer { if self?.pausada != true { query.enableUpdates() } }
        let total = query.resultCount
        var urls = [URL]()
        for i in 0..<min(total, Recorrido.limite) {
          guard let item = query.result(at: i) as? NSMetadataItem,
            let ruta = item.value(forAttribute: kMDItemPath as String) as? String
          else { continue }
          let u = URL(fileURLWithPath: ruta)
          if !ocultos && u.lastPathComponent.hasPrefix(".") { continue }
          urls.append(u)
        }
        self?.truncado = total > Recorrido.limite
        alResultados(urls, true)
      }

      let centro = NotificationCenter.default
      self.observadores.append(
        centro.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) {
          [weak self, weak q] _ in
          guard let self, let q, self.esVigente(gen) else { return }
          // Las cuentas de nube no se recorren: listar sus carpetas las traería de la red.
          guard q.resultCount == 0, alcance == .carpeta, Nube.raiz(de: carpeta) == nil else {
            return entregar(q)
          }
          Self.cola(para: carpeta).async { [weak self] in
            guard let self, self.esVigente(gen) else { return }
            let enIndice = Self.indexada(carpeta)
            DispatchQueue.main.async {
              guard self.esVigente(gen) else { return }
              // En el índice y sin coincidencias: no hay más que buscar, y la consulta sigue abierta.
              if enIndice { return entregar(q) }
              self.detenerQuery()
              self.recorrer(consulta, carpeta, ocultos, Recorrido(carpeta), plazo, gen, alResultados)
            }
          }
        })
      self.observadores.append(
        centro.addObserver(forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) {
          [weak self, weak q] _ in
          guard let self, let q, self.esVigente(gen), !self.pausada else { return }
          entregar(q)
        })
      self.query = q
      q.start()
      if self.pausada { q.disableUpdates() }
    }
    retraso = tarea
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: tarea)
  }

  private func recorrer(
    _ consulta: ConsultaBusqueda, _ carpeta: URL, _ ocultos: Bool, _ inicial: Recorrido,
    _ plazo: TimeInterval, _ gen: Int, _ alResultados: @escaping ([URL], Bool) -> Void
  ) {
    recorrido = inicial
    Self.cola(para: carpeta).async { [weak self] in
      guard self?.esVigente(gen) == true else { return }
      let previa = Nube.impedirDescargas()
      defer { Nube.restaurarDescargas(previa) }
      let publicar: (Recorrido, Bool) -> Void = { r, terminada in
        DispatchQueue.main.async {
          guard let self, self.esVigente(gen) else { return }
          self.recorrido = r
          self.truncado = r.lleno
          alResultados(r.encontrados, terminada)
        }
      }
      let montajes = Set(Montaje.tabla().map(\.ruta))
      let limite = Date().addingTimeInterval(plazo)
      var r = inicial
      var aviso = Date().addingTimeInterval(0.5)
      repeat {
        autoreleasepool { r.avanzar(consulta, ocultos: ocultos, montajes: montajes) }
        guard self?.esVigente(gen) == true else { return }
        if Date() > aviso {
          publicar(r, false)
          aviso = Date().addingTimeInterval(0.5)
        }
      } while !r.completo && !r.lleno && Date() < limite
      publicar(r, true)
    }
  }

  private func detenerQuery() {
    observadores.forEach { NotificationCenter.default.removeObserver($0) }
    observadores.removeAll()
    query?.stop()
    query = nil
  }

  func detener() {
    _ = nuevaGeneracion()
    retraso?.cancel()
    retraso = nil
    detenerQuery()
    truncado = false
    recorrido = nil
  }
  /// Repone un recorrido ya terminado, para poder seguirlo después.
  func reponer(_ r: Recorrido) {
    detener()
    recorrido = r
    truncado = r.lleno
  }

  deinit { detener() }
}
