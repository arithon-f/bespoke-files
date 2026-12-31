// SPDX-License-Identifier: MIT
import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum FormatoArchivo: String, CaseIterable, Equatable {
  case zip, tarGz, tarBz2, tarXz, tar
  var extensionArchivo: String {
    switch self {
    case .zip: return ".zip"
    case .tarGz: return ".tar.gz"
    case .tarBz2: return ".tar.bz2"
    case .tarXz: return ".tar.xz"
    case .tar: return ".tar"
    }
  }
  var titulo: String {
    switch self {
    case .zip: return "ZIP (.zip)"
    case .tarGz: return "TAR.GZ (.tar.gz)"
    case .tarBz2: return "TAR.BZ2 (.tar.bz2)"
    case .tarXz: return "TAR.XZ (.tar.xz)"
    case .tar: return "TAR (.tar)"
    }
  }
  var banderaTar: String? {
    switch self {
    case .zip: return nil
    case .tarGz: return "-czf"
    case .tarBz2: return "-cjf"
    case .tarXz: return "-cJf"
    case .tar: return "-cf"
    }
  }
}

enum AccionArchivo: Equatable {
  // «en» es la carpeta de la ventana: ahí va el archivo si los elementos son de carpetas distintas.
  case comprimir, comprimirFormato(FormatoArchivo, en: URL? = nil), descomprimir, alias, duplicar,
    pdf, girar, png, jpeg
  private struct CancelacionAccion: Error {}
  static func tipo(_ url: URL) -> UTType? { UTType(filenameExtension: url.pathExtension) }
  static func imagen(_ url: URL) -> Bool { tipo(url)?.conforms(to: .image) == true }
  static func esPDF(_ url: URL) -> Bool { tipo(url)?.conforms(to: .pdf) == true }
  static func esZIP(_ url: URL) -> Bool {
    url.pathExtension.lowercased() == "zip" || tipo(url)?.conforms(to: .zip) == true
  }
  static func esTar(_ url: URL) -> Bool {
    let nombre = url.lastPathComponent.lowercased()
    return [".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz2", ".tar.xz", ".txz"].contains {
      nombre.hasSuffix($0)
    }
  }
  static func esArchivoComprimido(_ url: URL) -> Bool { esZIP(url) || esTar(url) }
  private static func nombreBaseArchivo(_ url: URL) -> String {
    let nombre = url.lastPathComponent
    let lower = nombre.lowercased()
    for doble in [".tar.gz", ".tar.bz2", ".tar.xz"] where lower.hasSuffix(doble) {
      return String(nombre.dropLast(doble.count))
    }
    return url.deletingPathExtension().lastPathComponent
  }

  private static func separarExtension(_ nombre: String) -> (base: String, ext: String) {
    let lower = nombre.lowercased()
    for doble in [".tar.gz", ".tar.bz2", ".tar.xz"] where lower.hasSuffix(doble) {
      return (String(nombre.dropLast(doble.count)), String(nombre.suffix(doble.count - 1)))
    }
    return ((nombre as NSString).deletingPathExtension, (nombre as NSString).pathExtension)
  }

  private static func destinoUnico(en carpeta: URL, nombre: String, esDirectorio: Bool) -> URL {
    let partes = esDirectorio ? (nombre, "") : separarExtension(nombre)
    let base = partes.0
    let ext = partes.1
    var salida = carpeta.appendingPathComponent(nombre, isDirectory: esDirectorio)
    var sufijo = 2
    while Operaciones.existeEnDisco(salida) {
      salida = carpeta.appendingPathComponent(
        base + " \(sufijo)" + (ext.isEmpty ? "" : "." + ext), isDirectory: esDirectorio)
      sufijo += 1
    }
    return salida
  }

  /// Corre una herramienta del sistema sin entrada ni salida. «registro» recibe lo que escribe en
  /// la salida de errores.
  private static func ejecutarProceso(
    _ programa: String, _ argumentos: [String], en carpeta: URL? = nil, registro: URL? = nil,
    cancelado: () -> Bool, errorFallo: String
  ) throws {
    let tarea = Process()
    tarea.executableURL = URL(fileURLWithPath: programa)
    tarea.arguments = argumentos
    tarea.currentDirectoryURL = carpeta
    // Una app abierta desde el Finder no trae idioma en el entorno, y sin UTF-8 tar pierde las tildes.
    tarea.environment = [
      "LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(),
    ]
    tarea.standardInput = FileHandle.nullDevice
    tarea.standardOutput = FileHandle.nullDevice
    if let registro {
      try Data().write(to: registro)
      tarea.standardError = try FileHandle(forWritingTo: registro)
    } else {
      tarea.standardError = FileHandle.nullDevice
    }
    let sem = DispatchSemaphore(value: 0)
    tarea.terminationHandler = { _ in sem.signal() }
    try tarea.run()
    while sem.wait(timeout: .now() + .milliseconds(80)) == .timedOut {
      if cancelado() {
        if tarea.isRunning { tarea.terminate() }
        _ = sem.wait(timeout: .now() + .seconds(2))
        throw CancelacionAccion()
      }
    }
    if cancelado() { throw CancelacionAccion() }
    guard tarea.terminationStatus == 0 else {
      throw Fallo(errorFallo)
    }
  }

  // Nunca se publica el nombre final antes de terminar. moveItem rechaza las colisiones.
  static func producir(en carpeta: URL, nombre: String, escribir: (URL) throws -> Void) throws
    -> URL
  {
    let fm = FileManager.default
    let temp = try fm.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: carpeta, create: true)
    defer { try? fm.removeItem(at: temp) }
    let archivo = temp.appendingPathComponent(nombre, isDirectory: false)
    try escribir(archivo)
    let salida = destinoUnico(en: carpeta, nombre: nombre, esDirectorio: false)
    try fm.moveItem(at: archivo, to: salida)
    return salida
  }

  private static func modo(_ u: URL) -> mode_t? {
    var st = stat()
    return lstat(u.path, &st) == 0 ? st.st_mode : nil
  }
  private static func esCarpeta(_ u: URL) -> Bool { modo(u).map { $0 & S_IFMT == S_IFDIR } == true }

  /// Ruta de un elemento dentro de una carpeta, o nil si no está en ella.
  private static func ruta(_ u: URL, dentroDe carpeta: URL) -> String? {
    let base = carpeta.path.hasSuffix("/") ? carpeta.path : carpeta.path + "/"
    if u.path.hasPrefix(base) { return String(u.path.dropFirst(base.count)) }
    // La misma carpeta puede venir con otra ruta, a través de un enlace.
    return Operaciones.mismaCarpeta(u.deletingLastPathComponent(), carpeta) ? u.lastPathComponent : nil
  }

  private static func mismoPadre(_ urls: [URL]) -> Bool {
    guard let padre = urls.first?.deletingLastPathComponent() else { return false }
    return urls.allSatisfy {
      $0.deletingLastPathComponent().clave == padre.clave
        || Operaciones.mismaCarpeta($0.deletingLastPathComponent(), padre)
    }
  }

  /// Los elementos de carpetas distintas se comprimen juntos solo si están dentro de la ventana.
  static func puedeComprimir(_ urls: [URL], en carpeta: URL) -> Bool {
    mismoPadre(urls) || urls.allSatisfy { ruta($0, dentroDe: carpeta) != nil }
  }

  static func comprimir(
    _ urls: [URL], en carpeta: URL, formato: FormatoArchivo = .zip,
    cancelado: () -> Bool = { false }
  ) throws -> URL {
    let rutas = urls.compactMap { ruta($0, dentroDe: carpeta) }
    guard !urls.isEmpty, rutas.count == urls.count
    else { throw Fallo(tr("Selecciona elementos de la misma carpeta.")) }
    // Con «./» un nombre que empieza con guion o arroba no se toma por una opción.
    let nombres = rutas.map { "./" + $0 }
    let error = tr(
      "No se pudo completar el archivo comprimido. Comprueba el espacio libre y los permisos de lectura.")
    if cancelado() { throw CancelacionAccion() }
    let base = urls.count == 1 ? urls[0].lastPathComponent : tr("Archivo")
    let nombre = base + formato.extensionArchivo
    return try producir(en: carpeta, nombre: nombre) { salida in
      if let bandera = formato.banderaTar {
        try ejecutarProceso(
          "/usr/bin/tar", [bandera, salida.path, "-C", carpeta.path] + nombres,
          cancelado: cancelado, errorFallo: error)
        return
      }
      // ditto seguiría un enlace y archivaría su destino.
      if urls.count == 1, modo(urls[0]).map({ $0 & S_IFMT != S_IFLNK }) == true {
        try ejecutarProceso(
          "/usr/bin/ditto",
          ["-c", "-k", "--sequesterRsrc"] + (esCarpeta(urls[0]) ? ["--keepParent"] : [])
            + [urls[0].path, salida.path],
          cancelado: cancelado, errorFallo: error)
      } else {
        let temp = salida.deletingLastPathComponent()
        let extra = temp.appendingPathComponent("__MACOSX", isDirectory: true)
        for (u, nombre) in zip(urls, rutas) {
          // Con las tildes en la forma en que Process le pasa el nombre a zip.
          let escrito = String(cString: (nombre as NSString).fileSystemRepresentation)
          try guardarAtributos(u, escrito, en: extra, cancelado: cancelado)
        }
        try ejecutarProceso(
          "/usr/bin/zip", ["-q", "-r", "-y", "-MM", salida.path] + nombres, en: carpeta,
          cancelado: cancelado, errorFallo: error)
        if Operaciones.existeEnDisco(extra) {
          try ejecutarProceso(
            "/usr/bin/zip", ["-q", "-r", salida.path, "./__MACOSX"], en: temp,
            cancelado: cancelado, errorFallo: error)
        }
      }
      try marcarUTF8(salida)
    }
  }

  /// zip omite en silencio las carpetas que no puede leer y todos los atributos extendidos: aquí se
  /// recorre lo que va a guardar, se falla si algo no se puede leer y los atributos quedan aparte,
  /// en «__MACOSX», igual que los guarda ditto.
  private static func guardarAtributos(
    _ u: URL, _ nombre: String, en extra: URL, cancelado: () -> Bool
  ) throws {
    if cancelado() { throw CancelacionAccion() }
    let fm = FileManager.default
    guard let modo = modo(u) else { throw Operaciones.errorDeCopia(errno, u) }
    let largo = listxattr(u.path, nil, 0, XATTR_NOFOLLOW)
    if largo > 0 {
      var lista = [UInt8](repeating: 0, count: largo)
      _ = lista.withUnsafeMutableBytes {
        listxattr(u.path, $0.baseAddress!.assumingMemoryBound(to: CChar.self), largo, XATTR_NOFOLLOW)
      }
      // «provenance» lo pone macOS en todo lo que se crea: no dice nada del archivo.
      let atributos = String(decoding: lista, as: UTF8.self).split(separator: "\0")
      if atributos.contains(where: { $0 != "com.apple.provenance" }) {
        // Rutas literales: FileManager cambiaría la forma de las tildes, y el par no calzaría al extraer.
        let partes = nombre.split(separator: "/")
        var ruta = extra.path
        mkdir(ruta, 0o700)
        for parte in partes.dropLast() {
          ruta += "/" + parte
          mkdir(ruta, 0o700)
        }
        ruta += "/._" + partes[partes.count - 1]
        let flags = COPYFILE_PACK | COPYFILE_XATTR | COPYFILE_ACL | COPYFILE_NOFOLLOW_SRC
        guard copyfile(u.path, ruta, nil, copyfile_flags_t(flags)) == 0 else {
          throw Operaciones.errorDeCopia(errno, u)
        }
      }
    }
    if modo & S_IFMT == S_IFDIR {
      for hijo in try fm.contentsOfDirectory(atPath: u.path) {
        try guardarAtributos(
          u.appendingPathComponent(hijo), nombre + "/" + hijo, en: extra, cancelado: cancelado)
      }
    }
  }

  private struct EntradaZIP {
    let nombre: Data
    let banderas: Int
    // Dónde está cada encabezado dentro del archivo.
    let central: UInt64
    let local: UInt64
    var utf8: Bool { banderas & 0x800 != 0 || String(data: nombre, encoding: .utf8) != nil }
  }

  private static func numero(_ d: Data, _ en: Int, _ bytes: Int) -> UInt64 {
    (0..<bytes).reduce(0) { $0 | UInt64(d[d.startIndex + en + $1]) << (8 * UInt64($1)) }
  }

  /// El índice que todo ZIP lleva al final, o nil si falta o está cortado.
  private static func indiceZIP(_ url: URL) throws -> [EntradaZIP]? {
    let f = try FileHandle(forReadingFrom: url)
    defer { try? f.close() }
    func leer(_ desde: UInt64, _ n: Int) throws -> Data {
      try f.seek(toOffset: desde)
      return try f.read(upToCount: n) ?? Data()
    }
    let total = try f.seekToEnd()
    let inicioCola = total - min(total, 65_557)
    let cola = try leer(inicioCola, 65_557)
    guard let fin = cola.range(of: Data([0x50, 0x4b, 5, 6]), options: .backwards)?.lowerBound,
      cola.count - fin >= 22
    else { return nil }
    var tope = inicioCola + UInt64(fin)
    var largo = numero(cola, fin + 12, 4)
    // ZIP64: los tamaños reales están en otro registro, justo antes.
    if fin >= 20, numero(cola, fin - 20, 4) == 0x0706_4b50 {
      let lugar = numero(cola, fin - 12, 8)
      guard lugar < total else { return nil }
      let r = try leer(lugar, 56)
      guard r.count == 56, numero(r, 0, 4) == 0x0606_4b50 else { return nil }
      tope = lugar
      largo = numero(r, 40, 8)
    }
    guard largo <= tope, largo < 1 << 31 else { return nil }
    let d = try leer(tope - largo, Int(largo))
    guard d.count == Int(largo) else { return nil }
    var entradas = [EntradaZIP]()
    var i = 0
    while i < d.count {
      guard i + 46 <= d.count, numero(d, i, 4) == 0x0201_4b50 else { return nil }
      let n = Int(numero(d, i + 28, 2))
      let siguiente = i + 46 + n + Int(numero(d, i + 30, 2) + numero(d, i + 32, 2))
      guard siguiente <= d.count else { return nil }
      entradas.append(
        EntradaZIP(
          nombre: d.subdata(in: i + 46..<i + 46 + n), banderas: Int(numero(d, i + 8, 2)),
          central: tope - largo + UInt64(i), local: numero(d, i + 42, 4)))
      i = siguiente
    }
    return entradas
  }

  /// ditto y zip escriben los nombres en UTF-8 sin decirlo, y Windows los muestra mal: se agrega la
  /// marca en los dos encabezados de cada nombre con tildes.
  private static func marcarUTF8(_ zip: URL) throws {
    let entradas = (try indiceZIP(zip) ?? []).filter {
      $0.banderas & 0x800 == 0 && $0.utf8 && $0.nombre.contains { $0 > 127 }
    }
    guard !entradas.isEmpty else { return }
    let f = try FileHandle(forUpdating: zip)
    defer { try? f.close() }
    for e in entradas {
      try f.seek(toOffset: e.local)
      guard let l = try f.read(upToCount: 30 + e.nombre.count), l.count == 30 + e.nombre.count,
        numero(l, 0, 4) == 0x0403_4b50, l.suffix(e.nombre.count) == e.nombre
      else { continue }
      for (lugar, banderas) in [(e.local + 6, Int(numero(l, 6, 2))), (e.central + 8, e.banderas)] {
        try f.seek(toOffset: lugar)
        try f.write(contentsOf: Data([UInt8(banderas & 255), UInt8(banderas >> 8 | 8)]))
      }
    }
  }

  static func descomprimir(
    _ url: URL, en carpeta: URL, cancelado: () -> Bool = { false }
  ) throws -> URL {
    if cancelado() { throw CancelacionAccion() }
    let fm = FileManager.default
    let temp = try fm.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: carpeta, create: true)
    // Lo extraído puede traer carpetas de solo lectura, que removeItem no logra vaciar.
    defer { try? Operaciones.borrarDefinitivo(temp) }
    let extraido = temp.appendingPathComponent("extraido", isDirectory: true)
    try fm.createDirectory(at: extraido, withIntermediateDirectories: false)
    let error = tr(
      "No se pudo extraer «%@». Comprueba el espacio libre y que el archivo no esté dañado.",
      url.lastPathComponent)
    // tar comprueba las sumas y no escribe fuera de la carpeta ni a través de un enlace.
    var opciones = ["--no-same-owner"]
    if esTar(url) {
      // Comprimido, se lee hasta el final aunque sobre relleno: la última suma está ahí.
      if !url.lastPathComponent.lowercased().hasSuffix(".tar") { opciones.append("--ignore-zeros") }
      let f = try FileHandle(forReadingFrom: url)
      defer { try? f.close() }
      if try f.read(upToCount: 2) == Data([0x1f, 0x8b]) {
        // tar no comprueba la suma de gzip; gzip, sí.
        opciones += ["--use-compress-program", "/usr/bin/gzip -d"]
      }
    } else {
      guard let entradas = try indiceZIP(url) else { throw Fallo(error) }
      if entradas.contains(where: { $0.banderas & 1 != 0 }) {
        throw Fallo(
          tr("«%@» está protegido con contraseña y no se puede extraer aquí.", url.lastPathComponent))
      }
      // Sin la marca de UTF-8, los nombres que no lo son vienen de Windows en español.
      if !entradas.allSatisfy(\.utf8) { opciones += ["--options", "zip:hdrcharset=CP850"] }
    }
    let registro = temp.appendingPathComponent("lista")
    try ejecutarProceso(
      "/usr/bin/tar", ["-xv"] + opciones + ["-f", url.path, "-C", extraido.path],
      registro: registro, cancelado: cancelado, errorFallo: error)
    try separarIguales(
      de: url, opciones: opciones, registro: registro, en: extraido, temp: temp,
      cancelado: cancelado, errorFallo: error)
    let macosx = extraido.appendingPathComponent("__MACOSX", isDirectory: true)
    if Operaciones.existeEnDisco(macosx) { try? Operaciones.borrarDefinitivo(macosx) }
    try heredarCuarentena(de: url, en: extraido, cancelado: cancelado)
    let contenidos =
      (try? fm.contentsOfDirectory(at: extraido, includingPropertiesForKeys: nil, options: []))
      ?? []
    if contenidos.count == 1, let unico = contenidos.first {
      let rv = try? unico.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
      let esDir = rv?.isDirectory == true && rv?.isPackage != true
      return try publicar(unico, en: carpeta, nombre: unico.lastPathComponent, esDirectorio: esDir)
    }
    let baseRaw = nombreBaseArchivo(url)
    let nombreCarpeta = baseRaw.isEmpty ? tr("Extraído") : baseRaw
    return try publicar(extraido, en: carpeta, nombre: nombreCarpeta, esDirectorio: true)
  }

  private static func publicar(
    _ u: URL, en carpeta: URL, nombre: String, esDirectorio: Bool
  ) throws -> URL {
    let salida = destinoUnico(en: carpeta, nombre: nombre, esDirectorio: esDirectorio)
    // macOS no mueve a otra carpeta una carpeta sin permiso de escritura: se le da un momento.
    let permisos = modo(u).flatMap { $0 & S_IFMT == S_IFDIR && $0 & S_IWUSR == 0 ? $0 & 0o7777 : nil }
    if let permisos { chmod(u.path, permisos | S_IWUSR) }
    try FileManager.default.moveItem(at: u, to: salida)
    if let permisos { chmod(salida.path, permisos) }
    return salida
  }

  /// En un disco que no distingue mayúsculas, dos nombres del archivo que solo difieren en eso caen
  /// en el mismo sitio y queda el último: los anteriores se extraen aparte y se guardan con otro nombre.
  private static func separarIguales(
    de url: URL, opciones: [String], registro: URL, en extraido: URL, temp: URL,
    cancelado: () -> Bool, errorFallo: String
  ) throws {
    let sensible =
      (try? extraido.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        .volumeSupportsCaseSensitiveNames) == true
    if sensible { return }
    // tar escribe «x ruta» por cada elemento; las carpetas, con una barra final.
    let nombres = String(decoding: try Data(contentsOf: registro), as: UTF8.self)
      .split(separator: "\n").filter { $0.hasPrefix("x ") }.map { String($0.dropFirst(2)) }
    var ultimo = [String: String]()
    var pisados = [String]()
    for nombre in nombres where !nombre.hasSuffix("/") {
      let clave = nombre.precomposedStringWithCanonicalMapping.lowercased()
      if let previo = ultimo[clave], Array(previo.utf8) != Array(nombre.utf8), !pisados.contains(previo) {
        pisados.append(previo)
      }
      ultimo[clave] = nombre
    }
    for (i, nombre) in pisados.enumerated() {
      let aparte = temp.appendingPathComponent("aparte\(i)", isDirectory: true)
      try FileManager.default.createDirectory(at: aparte, withIntermediateDirectories: false)
      // En un archivo y no como argumento: Process cambia la forma de las tildes y tar no lo hallaría.
      let patron = temp.appendingPathComponent("patron\(i)")
      try Data(nombre.map { "*?[]\\^$".contains($0) ? "\\\($0)" : String($0) }.joined().utf8)
        .write(to: patron)
      try ejecutarProceso(
        "/usr/bin/tar",
        ["-x"] + opciones + ["--null", "-T", patron.path, "-f", url.path, "-C", aparte.path],
        cancelado: cancelado, errorFallo: errorFallo)
      let ruta = extraido.appendingPathComponent(nombre)
      _ = try publicar(
        aparte.appendingPathComponent(nombre), en: ruta.deletingLastPathComponent(),
        nombre: ruta.lastPathComponent, esDirectorio: false)
    }
  }

  /// Lo que sale de un archivo descargado queda en cuarentena, como el archivo, para que Gatekeeper
  /// lo revise al abrirlo.
  private static func heredarCuarentena(
    de archivo: URL, en raiz: URL, cancelado: () -> Bool
  ) throws {
    let atributo = "com.apple.quarantine"
    var valor = [UInt8](repeating: 0, count: 4096)
    let n = getxattr(archivo.path, atributo, &valor, valor.count, 0, 0)
    guard n > 0 else { return }
    func marcar(_ u: URL) throws {
      if cancelado() { throw CancelacionAccion() }
      guard let modo = modo(u), modo & S_IFMT == S_IFREG || modo & S_IFMT == S_IFDIR else { return }
      let permisos = modo & 0o7777
      if modo & S_IFMT == S_IFDIR {
        chmod(u.path, permisos | S_IRWXU)
        for hijo in try FileManager.default.contentsOfDirectory(atPath: u.path) {
          try marcar(u.appendingPathComponent(hijo))
        }
      } else {
        chmod(u.path, permisos | S_IWUSR)
      }
      guard setxattr(u.path, atributo, valor, n, 0, XATTR_NOFOLLOW) == 0 else {
        throw Operaciones.errorDeCopia(errno, u)
      }
      chmod(u.path, permisos)
    }
    try marcar(raiz)
  }

  static func hacerPDF(
    _ urls: [URL], en carpeta: URL, girar: Bool,
    cancelado: () -> Bool = { false },
    alAvanzar: (Int, Int64, String) -> Void = { _, _, _ in }
  ) throws -> URL {
    var pdf = PDFDocument()
    let marcadores = PDFOutline()
    for (idx, url) in urls.enumerated() {
      if cancelado() { throw CancelacionAccion() }
      alAvanzar(idx, 0, url.lastPathComponent)
      if esPDF(url) {
        guard let entrada = PDFDocument(url: url), !entrada.isLocked, entrada.allowsCopying,
          entrada.pageCount > 0
        else { throw Fallo(tr("No se puede leer o copiar «%@».", String(url.lastPathComponent))) }
        if girar {
          // El mismo documento, con sus marcadores, enlaces y propiedades: solo cambian sus páginas.
          for i in 0..<entrada.pageCount {
            guard let pagina = entrada.page(at: i) else {
              throw Fallo(tr("No se pudo leer la página %@.", String(i + 1)))
            }
            pagina.rotation = (pagina.rotation + 270) % 360
          }
          pdf = entrada
          continue
        }
        var nuevas = [PDFPage]()
        for i in 0..<entrada.pageCount {
          if cancelado() { throw CancelacionAccion() }
          guard let original = entrada.page(at: i), let pagina = original.copy() as? PDFPage else {
            throw Fallo(tr("No se pudo leer la página %@.", String(i + 1)))
          }
          pdf.insert(pagina, at: pdf.pageCount)
          nuevas.append(pagina)
        }
        reapuntar(de: entrada, a: nuevas, marcadores: marcadores)
      } else {
        guard let imagen = NSImage(contentsOf: url) else {
          throw Fallo(tr("No se pudo convertir «%@».", String(url.lastPathComponent)))
        }
        // Un TIFF de escáner o fax trae una representación por página.
        let paginas =
          paginasTIFF(url) > 1
          ? imagen.representations.map { r in
            let hoja = NSImage(size: r.size)
            hoja.addRepresentation(r)
            return hoja
          } : [imagen]
        for hoja in paginas {
          if cancelado() { throw CancelacionAccion() }
          guard let pagina = PDFPage(image: hoja) else {
            throw Fallo(tr("No se pudo convertir «%@».", String(url.lastPathComponent)))
          }
          pdf.insert(pagina, at: pdf.pageCount)
        }
      }
    }
    if marcadores.numberOfChildren > 0 { pdf.outlineRoot = marcadores }
    if cancelado() { throw CancelacionAccion() }
    let nombre =
      (urls.count > 1 ? tr("Combinado") : urls[0].deletingPathExtension().lastPathComponent)
      + (girar ? tr(" girado") : "") + ".pdf"
    return try producir(en: carpeta, nombre: nombre) { salida in
      guard pdf.write(to: salida) else { throw Fallo(tr("No se pudo escribir el PDF.")) }
    }
  }
  /// Los enlaces internos y los marcadores de un PDF combinado apuntan a sus páginas nuevas.
  private static func reapuntar(
    de entrada: PDFDocument, a nuevas: [PDFPage], marcadores: PDFOutline
  ) {
    func destino(_ d: PDFDestination?) -> PDFDestination? {
      guard let d, let pagina = d.page else { return nil }
      let i = entrada.index(for: pagina)
      guard nuevas.indices.contains(i) else { return nil }
      let nuevo = PDFDestination(page: nuevas[i], at: d.point)
      nuevo.zoom = d.zoom
      return nuevo
    }
    for (i, pagina) in nuevas.enumerated() {
      for (vieja, nueva) in zip(entrada.page(at: i)?.annotations ?? [], pagina.annotations) {
        if let d = destino(vieja.destination) { nueva.destination = d }
      }
    }
    func copiar(_ origen: PDFOutline, a padre: PDFOutline) {
      for i in 0..<origen.numberOfChildren {
        guard let marca = origen.child(at: i) else { continue }
        let nueva = PDFOutline()
        nueva.label = marca.label
        if let d = destino(marca.destination) {
          nueva.destination = d
        } else if !(marca.action is PDFActionGoTo) {
          nueva.action = marca.action
        }
        padre.insertChild(nueva, at: padre.numberOfChildren)
        copiar(marca, a: nueva)
        nueva.isOpen = marca.isOpen
      }
    }
    if let raiz = entrada.outlineRoot { copiar(raiz, a: marcadores) }
  }
  private static func paginasTIFF(_ u: URL) -> Int {
    guard tipo(u)?.conforms(to: .tiff) == true, let f = CGImageSourceCreateWithURL(u as CFURL, nil)
    else { return 1 }
    return CGImageSourceGetCount(f)
  }
  func convertir(_ u: URL, en carpeta: URL) throws -> URL {
    let tipo: UTType = self == .jpeg ? .jpeg : .png
    let paginas = Self.paginasTIFF(u)
    guard paginas <= 1 else {
      throw Fallo(
        tr("La imagen tiene %@ páginas. Usa «Crear PDF» para conservarlas todas.", Idioma.numero(paginas)))
    }
    guard let origen = CGImageSourceCreateWithURL(u as CFURL, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(origen, 0, nil) as? [CFString: Any],
      let ancho = props[kCGImagePropertyPixelWidth] as? Int,
      let alto = props[kCGImagePropertyPixelHeight] as? Int,
      let imagen = CGImageSourceCreateThumbnailAtIndex(
        origen, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: max(ancho, alto),
        ] as CFDictionary)
    else { throw Fallo(tr("No se pudo leer la imagen.")) }
    let final: CGImage
    if self == .girar {
      guard
        let ctx = CGContext(
          data: nil, width: imagen.height, height: imagen.width, bitsPerComponent: 8,
          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw Fallo(tr("No se pudo girar la imagen.")) }
      ctx.translateBy(x: CGFloat(imagen.height), y: 0)
      ctx.rotate(by: .pi / 2)
      ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height))
      guard let rotada = ctx.makeImage() else { throw Fallo(tr("No se pudo girar la imagen.")) }
      final = rotada
    } else {
      final = imagen
    }
    let nombre =
      u.deletingPathExtension().lastPathComponent + (self == .girar ? tr(" girada") : "")
      + (tipo == .jpeg ? ".jpg" : ".png")
    return try Self.producir(en: carpeta, nombre: nombre) { salida in
      guard
        let dest = CGImageDestinationCreateWithURL(
          salida as CFURL, tipo.identifier as CFString, 1, nil)
      else { throw Fallo(tr("No se pudo crear la imagen.")) }
      // Fecha, ubicación y resolución siguen; la orientación ya está aplicada en los píxeles.
      var datos = [CFString: Any]()
      for clave in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
        datos[clave] = props[clave]
      }
      var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
      exif?[kCGImagePropertyExifPixelXDimension] = final.width
      exif?[kCGImagePropertyExifPixelYDimension] = final.height
      datos[kCGImagePropertyExifDictionary] = exif
      var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
      tiff?[kCGImagePropertyTIFFOrientation] = 1
      let x = props[kCGImagePropertyDPIWidth]
      let y = props[kCGImagePropertyDPIHeight]
      // Las orientaciones 5 a 8 y el giro intercambian ancho y alto.
      let acostada = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
      let cambiadas = acostada != (self == .girar)
      datos[kCGImagePropertyDPIWidth] = cambiadas ? y : x
      datos[kCGImagePropertyDPIHeight] = cambiadas ? x : y
      tiff?[kCGImagePropertyTIFFXResolution] = datos[kCGImagePropertyDPIWidth]
      tiff?[kCGImagePropertyTIFFYResolution] = datos[kCGImagePropertyDPIHeight]
      datos[kCGImagePropertyTIFFDictionary] = tiff
      CGImageDestinationAddImage(dest, final, datos as CFDictionary)
      guard CGImageDestinationFinalize(dest) else { throw Fallo(tr("No se pudo guardar la imagen.")) }
    }
  }
  func ejecutar(
    _ urls: [URL],
    cancelado: @escaping () -> Bool = { false },
    alAvanzar: @escaping (Int, Int64, String) -> Void = { _, _, _ in }
  ) -> Resultado {
    var res = Resultado()
    guard var carpeta = urls.first?.deletingLastPathComponent() else { return res }
    if self == .duplicar {
      var bytesHechos: Int64 = 0
      let etiqueta = tr("Deshacer duplicado")
      for (idx, u) in urls.enumerated() {
        if cancelado() { break }
        alAvanzar(idx, bytesHechos, u.lastPathComponent)
        do {
          let carpetaItem = u.deletingLastPathComponent()
          let dest = try Operaciones.destino(u, en: carpetaItem, conservar: true)
          try Operaciones.copiarConProgreso(
            origen: u, destino: dest, cancelado: cancelado,
            alAvance: { delta, nombre in
              bytesHechos += delta
              res.bytesProcesados = bytesHechos
              alAvanzar(idx, bytesHechos, nombre)
            })
          res.destinos.append(dest)
          res.cambios.append(Traslado(creado: dest, etiqueta: etiqueta))
          res.completados.append(u)
          alAvanzar(idx + 1, bytesHechos, u.lastPathComponent)
        } catch is Operaciones.CancelacionOperacion {
          break
        } catch {
          res.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
        }
      }
      return res
    }
    let formatoCompresion: FormatoArchivo?
    switch self {
    case .comprimir: formatoCompresion = .zip
    case .comprimirFormato(let fmt, let ventana):
      formatoCompresion = fmt
      if let ventana, !Self.mismoPadre(urls) { carpeta = ventana }
    default: formatoCompresion = nil
    }
    if formatoCompresion != nil || self == .pdf {
      if cancelado() { return res }
      alAvanzar(0, 0, urls.first?.lastPathComponent ?? "")
      do {
        let salida =
          if let fmt = formatoCompresion {
            try Self.comprimir(urls, en: carpeta, formato: fmt, cancelado: cancelado)
          } else {
            try Self.hacerPDF(urls, en: carpeta, girar: false, cancelado: cancelado, alAvanzar: alAvanzar)
          }
        res.cambios = [
          Traslado(
            creado: salida,
            etiqueta: formatoCompresion != nil
              ? tr("Deshacer compresión") : tr("Deshacer creación de PDF"))
        ]
        res.destinos = [salida]
        res.completados = urls
        alAvanzar(urls.count, 0, salida.lastPathComponent)
      } catch is CancelacionAccion {
        return res
      } catch {
        res.errores = [error.localizedDescription]
      }
      return res
    }
    for (idx, u) in urls.enumerated() {
      if cancelado() { break }
      alAvanzar(idx, 0, u.lastPathComponent)
      let carpetaItem = u.deletingLastPathComponent()
      do {
        let destino: URL
        if self == .descomprimir {
          destino = try Self.descomprimir(u, en: carpetaItem, cancelado: cancelado)
          res.cambios.append(Traslado(creado: destino, etiqueta: tr("Deshacer extracción")))
        } else if self == .alias {
          let datos = try u.bookmarkData(
            options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
          destino = try Self.producir(en: carpetaItem, nombre: u.lastPathComponent + " alias") {
            try URL.writeBookmarkData(datos, to: $0)
          }
          res.cambios.append(Traslado(creado: destino, etiqueta: tr("Deshacer alias")))
        } else if self == .girar && Self.esPDF(u) {
          destino = try Self.hacerPDF([u], en: carpetaItem, girar: true, cancelado: cancelado)
          res.cambios.append(Traslado(creado: destino, etiqueta: tr("Deshacer acción")))
        } else {
          destino = try convertir(u, en: carpetaItem)
          res.cambios.append(Traslado(creado: destino, etiqueta: tr("Deshacer acción")))
        }
        res.destinos.append(destino)
        res.completados.append(u)
        alAvanzar(idx + 1, 0, destino.lastPathComponent)
      } catch is CancelacionAccion {
        break
      } catch {
        res.errores.append(u.lastPathComponent + " · " + error.localizedDescription)
      }
    }
    return res
  }
}
