// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

enum Columna: String, CaseIterable, Codable {
  case nombre = "Nombre"
  case fecha = "Modificación"
  case creacion = "Creación"
  case adicion = "Fecha de adición"
  case tamano = "Tamaño"
  case clase = "Clase"
  /// Carpeta que contiene cada resultado: solo se muestra, y solo ordena, mientras se busca.
  case ubicacion = "Ubicación"
  var titulo: String { tr(rawValue) }
  var esFecha: Bool { self == .fecha || self == .creacion || self == .adicion }
  static let opcionales: [Columna] = [.fecha, .creacion, .adicion, .tamano, .clase]
  static let ordenables = [.nombre] + opcionales
}

enum EstadoNube: Equatable {
  case ninguno, descargado, enNube, descargando, subiendo, conflicto
}

struct Presentacion: Codable, Equatable {
  var iconos = false
  var columna = Columna.nombre
  var ascendente = true
  var carpetasArriba = true
  var fechasRelativas = true
  /// Fechas numéricas (1/12/2026) en vez de con el mes en texto.
  var fechasCortas = false
  var alturaFila: Double = 24
  var tamanoIcono: Double = 58
  var miniaturas = true
  /// Vista previa en miniatura dentro del ícono en modo lista, solo para imágenes.
  var miniaturasLista = false
  var calcularTamanos = false
  var columnasVisibles: [Columna] = [.fecha, .tamano, .clase]

  init(
    iconos: Bool = false, columna: Columna = .nombre, ascendente: Bool = true,
    carpetasArriba: Bool = true, fechasRelativas: Bool = true, alturaFila: Double = 24,
    tamanoIcono: Double = 58, miniaturas: Bool = true,
    columnasVisibles: [Columna] = [.fecha, .tamano, .clase], fechasCortas: Bool = false,
    calcularTamanos: Bool = false, miniaturasLista: Bool = false
  ) {
    self.fechasCortas = fechasCortas
    self.calcularTamanos = calcularTamanos
    self.miniaturasLista = miniaturasLista
    self.iconos = iconos
    self.columna = columna
    self.ascendente = ascendente
    self.carpetasArriba = carpetasArriba
    self.fechasRelativas = fechasRelativas
    self.alturaFila = alturaFila
    self.tamanoIcono = tamanoIcono
    self.miniaturas = miniaturas
    self.columnasVisibles = columnasVisibles
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    iconos = try c.decodeIfPresent(Bool.self, forKey: .iconos) ?? false
    columna = try c.decodeIfPresent(Columna.self, forKey: .columna) ?? .nombre
    ascendente = try c.decodeIfPresent(Bool.self, forKey: .ascendente) ?? true
    carpetasArriba = try c.decodeIfPresent(Bool.self, forKey: .carpetasArriba) ?? true
    fechasRelativas = try c.decodeIfPresent(Bool.self, forKey: .fechasRelativas) ?? true
    fechasCortas = try c.decodeIfPresent(Bool.self, forKey: .fechasCortas) ?? false
    alturaFila = try c.decodeIfPresent(Double.self, forKey: .alturaFila) ?? 24
    tamanoIcono = try c.decodeIfPresent(Double.self, forKey: .tamanoIcono) ?? 58
    miniaturas = try c.decodeIfPresent(Bool.self, forKey: .miniaturas) ?? true
    miniaturasLista = try c.decodeIfPresent(Bool.self, forKey: .miniaturasLista) ?? false
    calcularTamanos = try c.decodeIfPresent(Bool.self, forKey: .calcularTamanos) ?? false
    columnasVisibles =
      try c.decodeIfPresent([Columna].self, forKey: .columnasVisibles)
      ?? [.fecha, .tamano, .clase]
  }

  func fecha(_ d: Date, ahora: Date = Date()) -> String {
    Fechas.actual.mostrar(d, relativa: fechasRelativas, corta: fechasCortas, ahora: ahora)
  }

  mutating func mostrarColumna(_ col: Columna, visible: Bool) {
    guard Columna.opcionales.contains(col) else { return }
    columnasVisibles = Columna.opcionales.filter { $0 == col ? visible : columnasVisibles.contains($0) }
  }

  mutating func ordenar(_ campo: Columna) {
    ascendente = campo == columna ? !ascendente : !(campo.esFecha || campo == .tamano)
    columna = campo
  }

  func ordenar(_ entradas: [Entrada]) -> [Entrada] {
    func antes(_ a: Entrada, _ b: Entrada, _ resultado: ComparisonResult) -> Bool {
      if carpetasArriba && a.carpeta != b.carpeta { return a.carpeta }
      if resultado == .orderedSame {
        return a.nombre.localizedStandardCompare(b.nombre) == .orderedAscending
      }
      return resultado == (ascendente ? .orderedAscending : .orderedDescending)
    }
    switch columna {
    case .nombre: return entradas.sorted { antes($0, $1, $0.nombre.localizedStandardCompare($1.nombre)) }
    case .fecha: return entradas.sorted { antes($0, $1, $0.fecha.compare($1.fecha)) }
    case .creacion: return entradas.sorted { antes($0, $1, $0.creacion.compare($1.creacion)) }
    case .adicion: return entradas.sorted { antes($0, $1, $0.adicion.compare($1.adicion)) }
    case .ubicacion:
      let pares = entradas.map { ($0, $0.url.deletingLastPathComponent().path) }
      return pares.sorted { antes($0.0, $1.0, $0.1.localizedStandardCompare($1.1)) }.map(\.0)
    case .clase: return entradas.sorted { antes($0, $1, $0.clase.localizedStandardCompare($1.clase)) }
    case .tamano:
      // Los tamaños se consultan una vez por elemento y no en cada comparación.
      let pares = entradas.map { e -> (Entrada, Int64) in
        if e.esPaquete || (e.carpeta && calcularTamanos) {
          return (e, CalculadorTamanos.compartido.tamanoEnCache(e) ?? -1)
        }
        return (e, e.carpeta ? -1 : Int64(e.bytes))
      }
      return pares.sorted { a, b in
        antes(a.0, b.0, a.1 == b.1 ? .orderedSame : a.1 < b.1 ? .orderedAscending : .orderedDescending)
      }.map(\.0)
    }
  }
}

extension URL {
  var clave: String { standardizedFileURL.path.precomposedStringWithCanonicalMapping }
  var titulo: String { path == "/" ? "Mac" : lastPathComponent }
}

struct Preferencias {
  let valores: UserDefaults
  init(_ valores: UserDefaults = .standard) { self.valores = valores }
  private func llave(_ url: URL) -> String {
    "carpeta.v1." + Data(SHA256.hash(data: Data(url.clave.utf8))).base64EncodedString()
  }
  var predeterminada: Presentacion {
    get {
      guard let data = valores.data(forKey: "carpeta.default.v1"),
        var p = try? JSONDecoder().decode(Presentacion.self, from: data)
      else { return Presentacion() }
      if p.columna == .ubicacion { p.columna = .nombre; p.ascendente = true }
      return p
    }
    nonmutating set {
      if newValue == Presentacion() {
        valores.removeObject(forKey: "carpeta.default.v1")
      } else if let data = try? JSONEncoder().encode(newValue) {
        valores.set(data, forKey: "carpeta.default.v1")
      }
    }
  }
  func tienePersonalizada(_ url: URL) -> Bool {
    valores.data(forKey: llave(url)) != nil
  }
  func restablecer(_ url: URL) {
    valores.removeObject(forKey: llave(url))
  }
  var anchosColumna: [String: Double] {
    get { valores.dictionary(forKey: "columnas.anchos.v1") as? [String: Double] ?? [:] }
    nonmutating set {
      if newValue.isEmpty {
        valores.removeObject(forKey: "columnas.anchos.v1")
      } else {
        valores.set(newValue, forKey: "columnas.anchos.v1")
      }
    }
  }
  subscript(_ url: URL) -> Presentacion {
    get {
      guard let data = valores.data(forKey: llave(url)),
        let p = try? JSONDecoder().decode(Presentacion.self, from: data)
      else { return predeterminada }
      return p
    }
    nonmutating set {
      if newValue == predeterminada {
        valores.removeObject(forKey: llave(url))
      } else if let data = try? JSONEncoder().encode(newValue) {
        valores.set(data, forKey: llave(url))
      }
    }
  }
}

struct Entrada: Equatable {
  let url: URL
  /// `url.clave`, guardada al leer: calcularla en cada comparación se nota en carpetas grandes.
  let clave: String
  let nombre: String
  let carpeta: Bool
  let esAlias: Bool
  let esEnlace: Bool
  let fecha: Date
  let creacion: Date
  let adicion: Date
  let bytes: Int
  let clase: String
  let nube: EstadoNube
  let esPaquete: Bool
  let iconoPropio: Bool
  /// En un volumen de red; se lee junto con el resto para no consultarlo al dibujar.
  let remota: Bool

  init(
    url: URL, carpeta: Bool, esAlias: Bool, esEnlace: Bool, fecha: Date, creacion: Date,
    adicion: Date, bytes: Int, clase: String, nube: EstadoNube, esPaquete: Bool = false,
    iconoPropio: Bool = false, remota: Bool = false, clave: String? = nil
  ) {
    self.url = url
    self.clave = clave ?? url.clave
    self.nombre = url.lastPathComponent
    self.carpeta = carpeta
    self.esAlias = esAlias
    self.esEnlace = esEnlace
    self.fecha = fecha
    self.creacion = creacion
    self.adicion = adicion
    self.bytes = bytes
    self.clase = clase
    self.nube = nube
    self.esPaquete = esPaquete
    self.iconoPropio = iconoPropio
    self.remota = remota
  }

  static let clavesBase: Set<URLResourceKey> = [
    .isDirectoryKey, .isPackageKey, .contentModificationDateKey, .creationDateKey,
    .addedToDirectoryDateKey, .fileSizeKey, .isSymbolicLinkKey, .isAliasFileKey,
  ]
  static let clavesNube: Set<URLResourceKey> = [
    .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    .ubiquitousItemIsDownloadingKey, .ubiquitousItemIsUploadingKey,
    .ubiquitousItemHasUnresolvedConflictsKey,
  ]
  static let claves: Set<URLResourceKey> = clavesBase.union(clavesNube)

  static func tieneIconoPropio(_ u: URL, esCarpeta: Bool) -> Bool {
    if esCarpeta {
      var st = stat()
      return lstat(u.appendingPathComponent("Icon\r").path, &st) == 0
    }
    var buf = [UInt8](repeating: 0, count: 32)
    let sz = getxattr(u.path, "com.apple.FinderInfo", &buf, buf.count, 0, XATTR_NOFOLLOW)
    return sz >= 10 && (buf[8] & 0x04) != 0
  }
  /// Costura para las pruebas: se llama con cada ruta que se consulta en disco al navegar.
  static var consultaDeRuta: ((URL) -> Void)?
  static func resolverCarpeta(_ url: URL) -> URL {
    consultaDeRuta?(url)
    let std = url.standardizedFileURL
    if (try? std.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
      let real = std.resolvingSymlinksInPath().standardizedFileURL
      if (try? real.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
        return real
      }
    }
    return std
  }
  /// Carpeta que se abre y elemento que se enfoca para una ruta recibida: un archivo o paquete se muestra en su carpeta.
  static func carpetaYFoco(_ u: URL) -> (URL, URL?) {
    consultaDeRuta?(u)
    let valores = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
    let esDir: Bool
    if valores?.isSymbolicLink == true {
      let dest = try? u.resolvingSymlinksInPath().resourceValues(forKeys: [
        .isDirectoryKey, .isPackageKey,
      ])
      esDir = dest?.isDirectory == true && dest?.isPackage != true
    } else {
      esDir = (valores?.isDirectory ?? u.hasDirectoryPath) && valores?.isPackage != true
    }
    return esDir ? (u, nil) : (u.deletingLastPathComponent(), u)
  }
  static func estadoNube(_ r: URLResourceValues?, esCarpeta: Bool = false) -> EstadoNube {
    guard let r, r.isUbiquitousItem == true else { return .ninguno }
    if r.ubiquitousItemHasUnresolvedConflicts == true { return .conflicto }
    if r.ubiquitousItemIsUploading == true { return .subiendo }
    if r.ubiquitousItemIsDownloading == true { return .descargando }
    if esCarpeta { return .ninguno }
    if r.ubiquitousItemDownloadingStatus == .notDownloaded { return .enNube }
    return .descargado
  }
  static func leer(_ url: URL, ocultos: Bool) throws -> [Entrada] {
    try leer(resuelta: resolverCarpeta(url), ocultos: ocultos)
  }
  static func leer(resuelta raiz: URL, ocultos: Bool) throws -> [Entrada] {
    let enNube = Nube.esEnNube(raiz)
    let esLocal = (try? raiz.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) != false
    let clavesLectura = enNube ? claves : clavesBase
    let urls = try FileManager.default.contentsOfDirectory(
      at: raiz, includingPropertiesForKeys: Array(clavesLectura),
      options: ocultos ? [] : .skipsHiddenFiles)
    var tipos = [String: String]()
    // La clave de cada elemento es la de la carpeta más su nombre, salvo en /private, que se abrevia.
    let base = raiz.path.hasPrefix("/private") ? nil : raiz.clave == "/" ? "/" : raiz.clave + "/"
    return urls.map { u in
      let r = try? u.resourceValues(forKeys: clavesLectura)
      let enlace = r?.isSymbolicLink == true
      var paquete = r?.isPackage == true
      var esCarpeta = (r?.isDirectory ?? u.hasDirectoryPath) && !paquete
      var remota = !esLocal
      if enlace {
        let target = try? u.resolvingSymlinksInPath().resourceValues(forKeys: [
          .isDirectoryKey, .isPackageKey, .volumeIsLocalKey,
        ])
        paquete = target?.isPackage == true
        esCarpeta = target?.isDirectory == true && !paquete
        remota = target?.volumeIsLocal == false
      }
      let ext = u.pathExtension.lowercased()
      if !esCarpeta, tipos[ext] == nil {
        tipos[ext] =
          [
            "docx": "Word", "xlsx": "Excel", "pptx": "PowerPoint", "app": tr("Aplicación"),
            "": tr("Archivo"),
          ][ext] ?? String(ext.prefix(12)).uppercased()
      }
      let alias = r?.isAliasFile == true && !enlace
      let mod = r?.contentModificationDate ?? .distantPast
      let iconoPropio = esLocal && !enlace && tieneIconoPropio(u, esCarpeta: esCarpeta)
      return Entrada(
        url: u, carpeta: esCarpeta, esAlias: alias, esEnlace: enlace,
        fecha: mod,
        creacion: r?.creationDate ?? mod,
        adicion: r?.addedToDirectoryDate ?? mod,
        bytes: r?.fileSize ?? 0,
        clase: alias ? "Alias" : esCarpeta ? tr("Carpeta") : tipos[ext] ?? tr("Archivo"),
        nube: enNube ? estadoNube(r, esCarpeta: esCarpeta) : .ninguno,
        esPaquete: paquete, iconoPropio: iconoPropio, remota: remota,
        clave: base.map { $0 + u.lastPathComponent.precomposedStringWithCanonicalMapping })
    }
  }
  static func desdeURL(_ u: URL) -> Entrada? {
    consultaDeRuta?(u)
    let enNube = Nube.esEnNube(u)
    var clavesLectura = enNube ? claves : clavesBase
    clavesLectura.insert(.volumeIsLocalKey)
    guard let r = try? u.resourceValues(forKeys: clavesLectura) else { return nil }
    let esLocal = r.volumeIsLocal != false
    let enlace = r.isSymbolicLink == true
    var paquete = r.isPackage == true
    var esCarpeta = (r.isDirectory ?? u.hasDirectoryPath) && !paquete
    var remota = !esLocal
    if enlace {
      let target = try? u.resolvingSymlinksInPath().resourceValues(forKeys: [
        .isDirectoryKey, .isPackageKey, .volumeIsLocalKey,
      ])
      paquete = target?.isPackage == true
      esCarpeta = target?.isDirectory == true && !paquete
      remota = target?.volumeIsLocal == false
    }
    let ext = u.pathExtension.lowercased()
    let tipo =
      [
        "docx": "Word", "xlsx": "Excel", "pptx": "PowerPoint", "app": tr("Aplicación"),
        "": tr("Archivo"),
      ][ext] ?? String(ext.prefix(12)).uppercased()
    let alias = r.isAliasFile == true && !enlace
    let mod = r.contentModificationDate ?? .distantPast
    let iconoPropio = esLocal && !enlace && tieneIconoPropio(u, esCarpeta: esCarpeta)
    return Entrada(
      url: u, carpeta: esCarpeta, esAlias: alias, esEnlace: enlace,
      fecha: mod, creacion: r.creationDate ?? mod, adicion: r.addedToDirectoryDate ?? mod,
      bytes: r.fileSize ?? 0,
      clase: alias ? "Alias" : esCarpeta ? tr("Carpeta") : tipo,
      nube: enNube ? estadoNube(r, esCarpeta: esCarpeta) : .ninguno,
      esPaquete: paquete, iconoPropio: iconoPropio, remota: remota)
  }
}

func legible(_ bytes: Int64) -> String {
  ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

final class Fechas {
  static let actual = Fechas()
  private let hora = DateFormatter(), dia = DateFormatter(), largo = DateFormatter()
  private let absoluta = DateFormatter()
  private let corta = DateFormatter()
  init() {
    for f in [hora, dia, largo, absoluta, corta] { f.locale = Idioma.locale }
    corta.dateFormat = "d/M/yyyy"
    hora.timeStyle = .short
    dia.setLocalizedDateFormatFromTemplate("dMMM")
    largo.setLocalizedDateFormatFromTemplate("dMMMyyyy")
    absoluta.dateStyle = .medium
    absoluta.timeStyle = .short
  }
  func mostrar(_ fecha: Date, relativa: Bool = true, corta: Bool = false, ahora: Date = Date())
    -> String
  {
    if fecha == .distantPast { return "—" }
    if !relativa {
      return corta
        ? self.corta.string(from: fecha) + " " + hora.string(from: fecha)
        : absoluta.string(from: fecha)
    }
    let cal = Calendar.current
    let segundos = Int(ahora.timeIntervalSince(fecha))
    if (0..<60).contains(segundos) { return tr("Ahora") }
    if (60..<3600).contains(segundos) { return tr("Hace %@ min",String(segundos / 60)) }
    if cal.isDate(fecha, inSameDayAs: ahora) { return tr("Hoy, %@",hora.string(from:fecha)) }
    if let ayer = cal.date(byAdding: .day, value: -1, to: ahora),
      cal.isDate(fecha, inSameDayAs: ayer)
    {
      return tr("Ayer, %@",hora.string(from:fecha))
    }
    if corta { return self.corta.string(from: fecha) }
    return (cal.isDate(fecha, equalTo: ahora, toGranularity: .year) ? dia : largo).string(
      from: fecha)
  }
}

struct ServidorFijado: Codable, Equatable, Identifiable {
  var id: String { recurso }
  var nombre: String
  var recurso: String

  static let llave = "smb.fijados.v1"
  static func leer(_ valores: UserDefaults) -> [Self] {
    guard let data = valores.data(forKey: llave),
      let lista = try? JSONDecoder().decode([Self].self, from: data)
    else { return [] }
    return lista
  }
  static func guardar(_ lista: [Self], en valores: UserDefaults) {
    if let data = try? JSONEncoder().encode(lista) {
      valores.set(data, forKey: llave)
    }
  }
}

struct Ubicacion: Identifiable, Equatable {
  var url: URL
  var nombre: String
  var simbolo: String
  var color: Int
  var libre: Int64? = nil
  var total: Int64? = nil
  var recursoRemoto: String? = nil
  var desconectado: Bool = false
  var expulsable: Bool = false
  var esArchivo = false
  var id: String { desconectado ? "smb-off|" + (recursoRemoto ?? nombre) : url.path }

  static func recursoSMB(para mountURL: URL) -> String? {
    var st = statfs()
    guard statfs(mountURL.path, &st) == 0 else { return nil }
    let crudo = withUnsafePointer(to: &st.f_mntfromname) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
    }
    guard crudo.hasPrefix("//") else { return nil }
    // Quitar credenciales si aparecen como //user@host/share -> smb://host/share
    let sinBarras = String(crudo.dropFirst(2))
    let limpio: String
    if let arroba = sinBarras.firstIndex(of: "@"),
      let barra = sinBarras.firstIndex(of: "/"), arroba < barra
    {
      limpio = String(sinBarras[sinBarras.index(after: arroba)...])
    } else {
      limpio = sinBarras
    }
    return "smb://" + limpio
  }

  static func nube() -> [Ubicacion] {
    let fm = FileManager.default
    let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
    let icloud = lib.appendingPathComponent(
      "Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    var result = [Ubicacion]()
    if fm.fileExists(atPath: icloud.path) {
      result.append(
        Ubicacion(url: icloud, nombre: "iCloud Drive", simbolo: "icloud", color: 0x5cbaff))
    }
    let roots =
      (try? fm.contentsOfDirectory(
        at: lib.appendingPathComponent("CloudStorage", isDirectory: true),
        includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    let drives = roots.filter { $0.lastPathComponent.hasPrefix("GoogleDrive-") }.sorted {
      $0.path < $1.path
    }
    for (i, d) in drives.enumerated() {
      let name = String(d.lastPathComponent.dropFirst("GoogleDrive-".count))
      let dominio = name.split(separator: "@").last?.lowercased()
      let base: String
      if dominio == "gmail.com" {
        base = tr("Drive personal")
      } else if name.contains("@"), let organizacion = dominio?.split(separator: ".").first {
        base = "Drive " + organizacion.capitalized
      } else {
        base = "Google Drive"
      }
      let label = result.contains(where: { $0.nombre == base }) ? base + " \(i+1)" : base
      result.append(
        Ubicacion(
          url: d, nombre: label, simbolo: "drive", color: [0x4ab5ff, 0x58c999, 0xffbf60][i % 3]))
    }
    return result
  }
  static func volumenes() -> ([Ubicacion], [Ubicacion]) {
    let keys: Set<URLResourceKey> = [
      .volumeNameKey, .volumeIsLocalKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
      .volumeLocalizedFormatDescriptionKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
      .volumeIsInternalKey,
    ]
    let mounted =
      FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
    var discos = [Ubicacion]()
    var red = [Ubicacion]()
    for u in mounted where u.path == "/" || u.path.hasPrefix("/Volumes/") {
      guard let v = try? u.resourceValues(forKeys: keys) else { continue }
      let remoto =
        v.volumeIsLocal == false
        || (v.volumeLocalizedFormatDescription ?? "").localizedCaseInsensitiveContains("SMB")
      let externo =
        !remoto && u.path != "/"
        && (v.volumeIsEjectable == true || v.volumeIsRemovable == true
          || v.volumeIsInternal == false)
      let expulsable =
        remoto || externo || v.volumeIsEjectable == true || v.volumeIsRemovable == true
      let simbolo = remoto ? "server.rack" : (externo ? "externaldrive" : "internaldrive")
      var item = Ubicacion(
        url: u, nombre: v.volumeName ?? u.titulo, simbolo: simbolo,
        color: remoto ? 0x57c8bf : 0xb2bed1)
      item.libre = v.volumeAvailableCapacity.map { Int64($0) }
      item.total = v.volumeTotalCapacity.map { Int64($0) }
      item.expulsable = expulsable
      if remoto {
        item.recursoRemoto = recursoSMB(para: u)
        red.append(item)
      } else {
        discos.append(item)
      }
    }
    discos.sort { $0.url.path < $1.url.path }
    let trash = Papelera.url
    if FileManager.default.fileExists(atPath: trash.path) {
      discos.append(
        Ubicacion(url: trash, nombre: tr("Papelera"), simbolo: "trash", color: 0xb2bed1))
    }
    return (discos, red.sorted { $0.url.path < $1.url.path })
  }
}

struct Visita {
  var url: URL
  /// Enlace simbólico por el que se llegó a esta carpeta, si lo hubo.
  var enlace: URL?
  /// Volumen en el que se leyó por última vez, si no es el disco de inicio.
  var volumen: Montaje?
  var busqueda: BusquedaGuardada?
  init(url: URL, volumen: Montaje? = nil) {
    self.url = url
    self.volumen = volumen
  }
  func muestra(_ u: URL) -> Bool { url.clave == u.clave || enlace?.clave == u.clave }
  /// El volumen de la carpeta no está montado, o en su ruta hay otro. Fuera del hilo principal.
  var ausente: Bool {
    guard let volumen else { return Montaje.ausente(url) }
    return Montaje.leer(en: url).map(volumen.mismo) != true
  }
  /// El volumen volvió a montarse en otra ruta.
  mutating func mudar(de vieja: String, a nueva: String) {
    let mover = { (u: URL) -> URL in
      guard u.path == vieja || u.path.hasPrefix(vieja + "/") else { return u }
      return URL(
        fileURLWithPath: nueva + u.path.dropFirst(vieja.count), isDirectory: u.hasDirectoryPath)
    }
    url = mover(url)
    seleccion = Set(seleccion.map(mover))
    desplegadas = Set(desplegadas.map(mover))
    volumen?.ruta = nueva
    busqueda?.resultados = []
    busqueda?.recorrido = nil
  }
  var seleccion = Set<URL>()
  var desplegadas = Set<URL>()
  var offset: CGFloat = 0
}
struct Pestana: Identifiable {
  let id = UUID()
  /// Se leyó al menos una vez; hasta entonces, si su carpeta no existe, abre la carpeta personal.
  var cargada = false
  var actual: Visita
  var antes = [Visita](), despues = [Visita]()
  init(_ url: URL, volumen: Montaje? = nil) { actual = Visita(url: url, volumen: volumen) }
  mutating func ir(_ destino: URL) {
    guard destino.clave != actual.url.clave else { return }
    antes.append(actual)
    if antes.count > 100 { antes.removeFirst() }
    despues = []
    actual = Visita(url: destino)
  }
  mutating func volver() {
    guard let v = antes.popLast() else { return }
    despues.append(actual)
    actual = v
  }
  mutating func avanzar() {
    guard let v = despues.popLast() else { return }
    antes.append(actual)
    actual = v
  }
}
