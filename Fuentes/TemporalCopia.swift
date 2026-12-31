// SPDX-License-Identifier: MIT
import Darwin
import Foundation

/// Una ficha local por copia. Su bloqueo dura hasta publicar o cancelar y se libera
/// incluso si el proceso muere. Los renombrados por lotes jamás pasan por aquí.
/// Hay dos clases: la de una copia a medias, que al recuperar se borra, y la de un reemplazo, donde pueden
/// quedar apartados el elemento anterior o el original del usuario: esa solo devuelve, nunca elimina.
final class TemporalCopia {
  static var registro = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("com.arithon.archivos/Copias", isDirectory: true)

  /// Lo que hace falta para devolver a su sitio lo que un reemplazo dejó apartado.
  struct Reemplazo: Codable {
    var destino: String
    /// Inodo del elemento anterior: tras un intercambio ocupa el lugar del nuevo.
    let anterior: UInt64
    /// De dónde salió el nuevo, si es el original del usuario y no una copia.
    let origen: String?
  }

  private struct Identidad: Codable {
    let carpeta: String
    let padre: UInt64?
    let nodo: UInt64
    let segundos: Int
    let nanos: Int
    let reemplazo: Reemplazo?
    /// Para encontrar la carpeta si el disco vuelve en otra ruta. Las fichas anteriores a la 1.6 no lo tienen.
    let volumen: String?
    init(_ url: URL, _ st: stat, _ reemplazo: Reemplazo?) {
      self.reemplazo = reemplazo
      volumen = IdentidadArchivo.volumen(url)
      carpeta = url.path
      var base = stat()
      padre = lstat(url.deletingLastPathComponent().path, &base) == 0 ? base.st_ino : nil
      nodo = st.st_ino
      segundos = st.st_birthtimespec.tv_sec
      nanos = st.st_birthtimespec.tv_nsec
    }
    func coincide(_ st: stat) -> Bool {
      st.st_mode & S_IFMT == S_IFDIR && st.st_ino == nodo
        && st.st_birthtimespec.tv_sec == segundos && st.st_birthtimespec.tv_nsec == nanos
    }
    /// Dónde está ahora la carpeta si su disco se montó en otra ruta o alguien renombró la que la contiene.
    func localizar() -> URL? {
      guard let volumen else { return nil }
      var cerca = URL(fileURLWithPath: carpeta).deletingLastPathComponent()
      while cerca.path != "/", !Operaciones.existeEnDisco(cerca) { cerca.deleteLastPathComponent() }
      let montados = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
      for raiz in [cerca] + montados where IdentidadArchivo.volumen(raiz) == volumen {
        var st = stat()
        guard lstat(raiz.path, &st) == 0 else { continue }
        let fd = open("/.vol/\(st.st_dev)/\(nodo)", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { continue }
        defer { close(fd) }
        var ruta = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(fd, &st) == 0, coincide(st), fcntl(fd, F_GETPATH, &ruta) == 0 else { continue }
        return URL(fileURLWithPath: String(cString: ruta), isDirectory: true)
      }
      return nil
    }
  }

  let carpeta: URL
  let contenido: URL
  /// En un reemplazo, lo que va a ocupar el destino y lo que había en él. Con otros nombres que «copia»,
  /// ninguna versión de la app los borra al recuperar.
  var nuevo: URL { carpeta.appendingPathComponent("nuevo") }
  var anterior: URL { carpeta.appendingPathComponent("anterior") }
  private let reemplazo: Reemplazo?
  private let ficha: URL
  private let fd: Int32
  private let volumen: dev_t

  init(para destino: URL, reemplazo: Reemplazo? = nil) throws {
    let id = UUID().uuidString
    self.reemplazo = reemplazo
    carpeta = destino.deletingLastPathComponent().appendingPathComponent(
      ".archivos-tmp-" + id, isDirectory: true)
    contenido = carpeta.appendingPathComponent("copia", isDirectory: destino.hasDirectoryPath)
    ficha = Self.registro.appendingPathComponent(id, isDirectory: false)
    try FileManager.default.createDirectory(
      at: Self.registro, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    fd = open(ficha.path, O_WRONLY | O_CREAT | O_EXCL | O_EXLOCK | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    var creada = false
    do {
      guard mkdir(carpeta.path, 0o700) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
      creada = true
      var st = stat()
      guard lstat(carpeta.path, &st) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
      volumen = st.st_dev
      let identidad = Identidad(carpeta, st, reemplazo)
      let archivo = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
      try archivo.write(contentsOf: JSONEncoder().encode(identidad))
      // Lo apartado se encuentra por su ficha: tiene que estar en el disco antes que ello.
      if reemplazo != nil { _ = fcntl(fd, F_BARRIERFSYNC) }
    } catch {
      if creada { rmdir(carpeta.path) }
      unlink(ficha.path)
      close(fd)
      throw error
    }
  }

  deinit {
    // rmdir nunca elimina lo que aún haya dentro. Si falla queda para el inicio siguiente.
    var base = stat()
    if rmdir(carpeta.path) == 0 || (errno == ENOENT
      && lstat(carpeta.deletingLastPathComponent().path, &base) == 0 && base.st_dev == volumen) {
      unlink(ficha.path)
    } else {
      // Lo que no se pudo quitar ahora (por ejemplo, un archivo que el NAS sigue reteniendo
      // tras un corte) se vuelve a intentar en un momento, sin esperar al inicio siguiente.
      Self.programarReintento()
    }
    close(fd)
  }

  private static let colaReintentos = DispatchQueue(label: "com.arithon.archivos.reintentos")
  private static var reintentos = 0
  private static var programado = false

  /// Vuelve a intentar la limpieza con esperas crecientes (1, 2, 4… hasta 60 s), mientras el
  /// servidor responda que el temporal está ocupado.
  private static func programarReintento() {
    colaReintentos.sync {
      guard !programado, reintentos < 20 else { return }
      programado = true
      let espera = min(60, 1 << reintentos)
      reintentos += 1
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(espera)) {
        colaReintentos.sync { programado = false }
        recuperar()
      }
    }
  }

  static func recuperar() {
    guard let fichas = try? FileManager.default.contentsOfDirectory(
      at: registro, includingPropertiesForKeys: nil) else { return }
    var ocupado = false
    // Primero las copias a medias: pueden estar dentro de la carpeta de un reemplazo.
    for reemplazos in [false, true] {
      for ficha in fichas where recuperar(ficha, reemplazos: reemplazos) { ocupado = true }
    }
    if ocupado {
      programarReintento()
    } else {
      colaReintentos.sync { reintentos = 0 }
    }
  }

  /// Devuelve si el servidor respondió que el temporal está ocupado.
  private static func recuperar(_ ficha: URL, reemplazos: Bool) -> Bool {
    let id = ficha.lastPathComponent
    guard UUID(uuidString: id)?.uuidString == id else { return false }
    let fd = open(ficha.path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size < 1 << 26,
      let datos = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd(),
      // Los reemplazos y los lotes, que solo devuelven, van después de las copias a medias.
      let identidad = (try? JSONDecoder().decode(Identidad.self, from: datos))
        ?? { if reemplazos { FichaLote.recuperar(datos, ficha) }; return nil }(),
      (identidad.reemplazo != nil) == reemplazos,
      identidad.carpeta.hasPrefix("/"), !identidad.carpeta.utf8.contains(0)
    else { return false }
    var carpeta = URL(fileURLWithPath: identidad.carpeta, isDirectory: true)
    guard carpeta.lastPathComponent == ".archivos-tmp-" + id else { return false }
    if lstat(carpeta.path, &st) != 0 {
      guard errno == ENOENT else { return false }
      // La raíz de otro disco montado en la misma ruta puede tener el mismo inodo.
      let padre = carpeta.deletingLastPathComponent()
      if lstat(padre.path, &st) == 0, identidad.padre == st.st_ino,
        identidad.volumen == nil || identidad.volumen == IdentidadArchivo.volumen(padre)
      {
        unlink(ficha.path)
        return false
      }
      // Un volumen ausente o sin permisos puede volver más tarde.
      guard let actual = identidad.localizar(), actual.lastPathComponent == carpeta.lastPathComponent,
        lstat(actual.path, &st) == 0
      else { return false }
      carpeta = actual
    }
    if var reemplazo = identidad.reemplazo {
      if carpeta.path != identidad.carpeta {
        reemplazo.destino = carpeta.deletingLastPathComponent()
          .appendingPathComponent((reemplazo.destino as NSString).lastPathComponent).path
      }
      // Como nada se elimina, basta con la ruta: algunos volúmenes cambian el inodo al volver a montarse.
      guard st.st_mode & S_IFMT == S_IFDIR else { return false }
      _ = restaurar(carpeta, reemplazo)
      if rmdir(carpeta.path) == 0 {
        unlink(ficha.path)
        return false
      }
      return errno == EBUSY
    }
    let directorio = open(carpeta.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
    guard directorio >= 0 else { return false }
    defer { close(directorio) }
    guard fstat(directorio, &st) == 0, identidad.coincide(st),
      let hijos = try? FileManager.default.contentsOfDirectory(atPath: carpeta.path),
      hijos.allSatisfy({ $0 == "copia" })
    else { return false }
    if !hijos.isEmpty {
      // Sin cambiar permisos, seguir enlaces ni buscar por prefijo en la carpeta de destino.
      // Resolver dentro del directorio ya validado aunque cambie la ruta durante el borrado.
      guard removefileat(directorio, "copia", nil, UInt32(REMOVEFILE_RECURSIVE)) == 0 else {
        return errno == EBUSY
      }
    }
    guard lstat(carpeta.path, &st) == 0, identidad.coincide(st) else { return false }
    if rmdir(carpeta.path) == 0 {
      unlink(ficha.path)
      return false
    }
    return errno == EBUSY
  }

  /// Devuelve lo apartado cuando un reemplazo no se pudo hacer. Da el error que hay que mostrar, que dice
  /// dónde quedó lo que no pudo volver a su nombre.
  func volverAtras(_ error: Error) -> Error {
    guard let reemplazo else { return error }
    guard let otros = Self.restaurar(carpeta, reemplazo) else {
      return Operaciones.error(
        error,
        y: tr(
          "Quedó guardado en la carpeta oculta «%@» y volverá a la vista en cuanto sea posible.",
          carpeta.lastPathComponent))
    }
    guard !otros.isEmpty else { return error }
    return Operaciones.error(
      error,
      y: tr(
        "Para no perder nada, quedó con otro nombre: %@.",
        otros.map(\.lastPathComponent).joined(separator: ", ")))
  }

  /// Da nombre visible a lo apartado: el suyo si está libre y, si no, otro. No pisa ni elimina nada.
  /// Devuelve lo que quedó con otro nombre, o nil si algo sigue apartado.
  private static func restaurar(_ carpeta: URL, _ r: Reemplazo) -> [URL]? {
    var st = stat()
    guard lstat(carpeta.path, &st) == 0 else { return nil }
    var otros = [URL]()
    var completo = true
    let destino = URL(fileURLWithPath: r.destino)
    for nombre in ["anterior", "nuevo"] {
      let u = carpeta.appendingPathComponent(nombre)
      guard lstat(u.path, &st) == 0 else { continue }
      let esAnterior = nombre == "anterior" || st.st_ino == r.anterior
      let sitio = esAnterior ? destino : URL(fileURLWithPath: r.origen ?? r.destino)
      // Si su carpeta ya no está o no acepta cambios, queda junto al destino.
      guard
        let final = darNombreVisible(u, sitio, anterior: esAnterior)
          ?? darNombreVisible(u, destino, anterior: esAnterior)
      else {
        completo = false
        continue
      }
      if final.path != sitio.path { otros.append(final) }
    }
    return completo ? otros : nil
  }

  /// Renombra sin pisar: `sitio` si está libre o, si no, «Nombre (versión anterior).ext».
  static func darNombreVisible(_ u: URL, _ sitio: URL, anterior: Bool) -> URL? {
    let marca = anterior ? tr(" (versión anterior)") : tr(" (recuperado)")
    let ext = sitio.pathExtension.isEmpty ? "" : "." + sitio.pathExtension
    var candidato = sitio
    for i in 1...1000 {
      if !Operaciones.existeEnDisco(candidato) {
        if (try? Operaciones.renombrarSinPisar(u, candidato)) != nil { return candidato }
        // Si no falló porque alguien tomó el nombre, otro nombre tampoco servirá.
        if !Operaciones.existeEnDisco(candidato) { return nil }
      }
      let final = marca + (i == 1 ? "" : " \(i)") + ext
      var base = sitio.deletingPathExtension().lastPathComponent
      while (base + final).utf8.count > 255, !base.isEmpty { base.removeLast() }
      candidato = sitio.deletingLastPathComponent().appendingPathComponent(base + final)
    }
    return nil
  }
}

/// Ficha de un renombrado que pasa por nombres ocultos (A↔B). Como la de un reemplazo, solo devuelve: si el
/// proceso muere, cada elemento recupera su nombre o, si está ocupado, el que iba a tener u otro a la vista.
final class FichaLote {
  struct Par: Codable {
    let temporal: String
    let original: String
    let final: String
  }
  private struct Lote: Codable { let lote: [Par] }
  private let pares: [Par]
  private let ficha: URL
  private let fd: Int32

  init(_ pares: [Par]) throws {
    self.pares = pares
    ficha = TemporalCopia.registro.appendingPathComponent(UUID().uuidString, isDirectory: false)
    try FileManager.default.createDirectory(
      at: TemporalCopia.registro, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    fd = open(ficha.path, O_WRONLY | O_CREAT | O_EXCL | O_EXLOCK | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    do {
      try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(
        contentsOf: JSONEncoder().encode(Lote(lote: pares)))
      _ = fcntl(fd, F_BARRIERFSYNC)
    } catch {
      unlink(ficha.path)
      close(fd)
      throw error
    }
  }

  /// Si algo quedó oculto, la ficha se conserva para el inicio siguiente.
  func cerrar() {
    if !pares.contains(where: { Self.pendiente($0) }) { unlink(ficha.path) }
    close(fd)
  }

  /// Sigue oculto, o no se puede saber porque su carpeta no está.
  private static func pendiente(_ p: Par) -> Bool {
    let temporal = URL(fileURLWithPath: p.temporal)
    return Operaciones.existeEnDisco(temporal)
      || !Operaciones.existeEnDisco(temporal.deletingLastPathComponent())
  }

  static func recuperar(_ datos: Data, _ ficha: URL) {
    guard let pares = try? JSONDecoder().decode(Lote.self, from: datos).lote else { return }
    for p in pares {
      let temporal = URL(fileURLWithPath: p.temporal)
      let original = URL(fileURLWithPath: p.original)
      guard temporal.lastPathComponent.hasPrefix(".archivos-tmp-"), Operaciones.existeEnDisco(temporal) else {
        continue
      }
      let libre = [original, URL(fileURLWithPath: p.final)].contains {
        !Operaciones.existeEnDisco($0) && (try? Operaciones.renombrarSinPisar(temporal, $0)) != nil
      }
      if !libre { _ = TemporalCopia.darNombreVisible(temporal, original, anterior: false) }
    }
    if !pares.contains(where: pendiente) { unlink(ficha.path) }
  }
}
