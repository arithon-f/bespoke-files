// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation
import Network
import Security

enum RutaNAS: String, Codable, CaseIterable, Equatable {
  case local
  case tailscale

  var titulo: String {
    switch self {
    case .local: return tr("Red local")
    case .tailscale: return tr("Tailscale")
    }
  }
}

enum PreferenciaRutaNAS: String, Codable, CaseIterable, Equatable {
  case automatica
  case soloLocal
  case soloTailscale

  var titulo: String {
    switch self {
    case .automatica: return tr("Automática (red local, luego Tailscale)")
    case .soloLocal: return tr("Solo red local")
    case .soloTailscale: return tr("Solo Tailscale")
    }
  }
}

/// Configuración persistible de Synology Download Station. Nunca almacena contraseñas, OTP ni SID.
struct ConfiguracionSynology: Codable, Equatable {
  var nombre: String = "Synology NAS"
  var rutaLocal: String = ""
  var rutaTailscale: String = ""
  var usuario: String = ""
  var destinoPorDefecto: String = ""
  var carpetaLocalBase: String = ""
  var preferenciaRuta: PreferenciaRutaNAS = .automatica
  var guardarEnLlavero: Bool = true

  static let llave = "synology.descargas.v1"

  init() {}

  init(
    nombre: String = "Synology NAS",
    rutaLocal: String = "",
    rutaTailscale: String = "",
    usuario: String = "",
    destinoPorDefecto: String = "",
    carpetaLocalBase: String = "",
    preferenciaRuta: PreferenciaRutaNAS = .automatica,
    guardarEnLlavero: Bool = true
  ) {
    self.nombre = nombre
    self.rutaLocal = rutaLocal
    self.rutaTailscale = rutaTailscale
    self.usuario = usuario
    self.destinoPorDefecto = destinoPorDefecto
    self.carpetaLocalBase = carpetaLocalBase
    self.preferenciaRuta = preferenciaRuta
    self.guardarEnLlavero = guardarEnLlavero
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    nombre = try c.decodeIfPresent(String.self, forKey: .nombre) ?? "Synology NAS"
    rutaLocal = try c.decodeIfPresent(String.self, forKey: .rutaLocal) ?? ""
    rutaTailscale = try c.decodeIfPresent(String.self, forKey: .rutaTailscale) ?? ""
    usuario = try c.decodeIfPresent(String.self, forKey: .usuario) ?? ""
    destinoPorDefecto = try c.decodeIfPresent(String.self, forKey: .destinoPorDefecto) ?? ""
    carpetaLocalBase = try c.decodeIfPresent(String.self, forKey: .carpetaLocalBase) ?? ""
    preferenciaRuta =
      try c.decodeIfPresent(PreferenciaRutaNAS.self, forKey: .preferenciaRuta) ?? .automatica
    guardarEnLlavero = try c.decodeIfPresent(Bool.self, forKey: .guardarEnLlavero) ?? true
  }

  static func leer(_ valores: UserDefaults = .standard) -> Self {
    guard let data = valores.data(forKey: llave),
      let guardada = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    return guardada
  }

  func guardar(_ valores: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) {
      valores.set(data, forKey: Self.llave)
    }
  }

  var nombreMostrado: String {
    let limpio = nombre.trimmingCharacters(in: .whitespacesAndNewlines)
    return limpio.isEmpty ? "Synology NAS" : limpio
  }

  var usuarioLimpio: String {
    usuario.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Valida y normaliza una URL base del NAS: solo HTTPS, con host y sin credenciales incrustadas.
  static func validarURL(_ texto: String) -> Result<URL, ErrorSynology> {
    let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !limpio.isEmpty else { return .failure(.urlInvalida(texto)) }
    guard var comp = URLComponents(string: limpio) else {
      return .failure(.urlInvalida(limpio))
    }
    if comp.user != nil || comp.password != nil {
      return .failure(.credencialesEnURL)
    }
    guard let esquema = comp.scheme?.lowercased(), esquema == "https",
      let host = comp.host, !host.isEmpty
    else {
      return .failure(.urlInvalida(limpio))
    }
    comp.scheme = esquema
    comp.query = nil
    comp.fragment = nil
    var ruta = comp.path
    while ruta.hasSuffix("/") { ruta.removeLast() }
    comp.path = ruta
    guard let url = comp.url else { return .failure(.urlInvalida(limpio)) }
    return .success(url)
  }

  /// Normaliza una carpeta destino de Download Station (relativa a carpeta compartida, sin `..`).
  static func normalizarDestino(_ texto: String?) -> Result<String?, ErrorSynology> {
    guard let texto else { return .success(nil) }
    let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !limpio.isEmpty else { return .success(nil) }
    let partes = limpio.split(separator: "/").map(String.init).filter { !$0.isEmpty }
    if partes.contains("..") || partes.contains(".") {
      return .failure(.entradaInvalida(tr("La carpeta destino no puede contener segmentos «.» ni «..».")))
    }
    guard !partes.isEmpty else { return .success(nil) }
    return .success(partes.joined(separator: "/"))
  }

  func url(para ruta: RutaNAS) -> URL? {
    let texto = ruta == .local ? rutaLocal : rutaTailscale
    guard !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return try? Self.validarURL(texto).get()
  }

  func validarConfiguracion() -> ErrorSynology? {
    let localTrim = rutaLocal.trimmingCharacters(in: .whitespacesAndNewlines)
    let tsTrim = rutaTailscale.trimmingCharacters(in: .whitespacesAndNewlines)
    if !localTrim.isEmpty, case .failure(let err) = Self.validarURL(localTrim) { return err }
    if !tsTrim.isEmpty, case .failure(let err) = Self.validarURL(tsTrim) { return err }
    if case .failure(let err) = Self.normalizarDestino(destinoPorDefecto) { return err }
    if rutasCandidatas().isEmpty { return .sinRutasConfiguradas }
    if usuarioLimpio.isEmpty {
      return .entradaInvalida(tr("Ingresa un nombre de usuario para el NAS."))
    }
    return nil
  }

  var estaConfigurada: Bool {
    validarConfiguracion() == nil
  }

  /// Rutas candidatas para el mismo NAS respetando la preferencia configurada.
  func rutasCandidatas(preferida: RutaNAS? = nil) -> [(RutaNAS, URL)] {
    let orden: [RutaNAS]
    switch preferenciaRuta {
    case .soloLocal:
      orden = [.local]
    case .soloTailscale:
      orden = [.tailscale]
    case .automatica:
      if let preferida {
        orden = [preferida] + RutaNAS.allCases.filter { $0 != preferida }
      } else {
        orden = [.local, .tailscale]
      }
    }
    return orden.compactMap { r in url(para: r).map { (r, $0) } }
  }

  /// Identificador estable para el Llavero (sin secretos).
  var claveLlavero: String {
    let hosts = [url(para: .local), url(para: .tailscale)]
      .compactMap { $0?.absoluteString }
      .sorted()
      .joined(separator: "|")
    let user = usuarioLimpio
    return "\(user)@\(hosts.isEmpty ? "nas" : hosts)"
  }
}

enum ErrorSynology: LocalizedError, Equatable {
  case urlInvalida(String)
  case credencialesEnURL
  case sinRutasConfiguradas
  case sinCredenciales
  case errorTLS(RutaNAS)
  case autenticacionFallida
  case cuentaDeshabilitada
  case permisoDenegado
  case requiereOTP
  case otpInvalido
  case sesionExpirada
  case sinConexion(String)
  case altaAmbigua
  case yaEnCurso
  case api(codigo: Int, metodo: String)
  case respuestaInvalida
  case entradaInvalida(String)
  case noSoportado(String)

  var errorDescription: String? {
    switch self {
    case .urlInvalida:
      return tr("La dirección del NAS no es válida. Usa https:// con un servidor válido.")
    case .credencialesEnURL:
      return tr("No incluyas usuario ni contraseña dentro de la dirección del NAS.")
    case .sinRutasConfiguradas:
      return tr("Configura al menos una dirección del NAS (red local o Tailscale).")
    case .sinCredenciales:
      return tr("Ingresa tu contraseña para conectarte a Download Station.")
    case .errorTLS(let ruta):
      return tr(
        "La validación TLS falló en %@. Verifica el certificado HTTPS del NAS; no se omite la verificación.",
        ruta.titulo)
    case .autenticacionFallida:
      return tr("El NAS rechazó el usuario o la contraseña.")
    case .cuentaDeshabilitada:
      return tr("La cuenta está deshabilitada en el NAS.")
    case .permisoDenegado:
      return tr("Esta cuenta no tiene permisos para realizar esa acción en Download Station.")
    case .requiereOTP:
      return tr("Tu cuenta requiere un código de verificación en dos pasos.")
    case .otpInvalido:
      return tr("El código de verificación en dos pasos no es válido.")
    case .sesionExpirada:
      return tr("La sesión en Download Station expiró. Vuelve a conectarte.")
    case .sinConexion(let detalle):
      if detalle.isEmpty {
        return tr("No se pudo conectar con el NAS por ninguna ruta configurada.")
      }
      return tr("No se pudo conectar con el NAS: %@", detalle)
    case .altaAmbigua:
      return tr(
        "La conexión se cortó mientras se enviaba la descarga. Se actualizó la lista para evitar duplicados; revisa antes de reintentar.")
    case .yaEnCurso:
      return tr("Esa descarga ya se está enviando al NAS.")
    case .api(let codigo, let metodo):
      return tr("Download Station devolvió el error %@ en %@.", String(codigo), metodo)
    case .respuestaInvalida:
      return tr("El NAS devolvió una respuesta que no corresponde a Download Station.")
    case .entradaInvalida(let mensaje):
      return mensaje
    case .noSoportado(let mensaje):
      return mensaje
    }
  }
}

/// Almacén abstracto de contraseñas para aislar el Llavero real en pruebas.
protocol AlmacenSecretos {
  func leer(cuenta: String) -> String?
  func guardar(_ secreto: String, cuenta: String) throws
  func borrar(cuenta: String) throws
}

final class LlaveroSynology: AlmacenSecretos {
  let servicio: String
  init(servicio: String = "com.arithon.archivos.synology") {
    self.servicio = servicio
  }

  func leer(cuenta: String) -> String? {
    let consulta: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: servicio,
      kSecAttrAccount as String: cuenta,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var resultado: AnyObject?
    let estado = SecItemCopyMatching(consulta as CFDictionary, &resultado)
    guard estado == errSecSuccess, let datos = resultado as? Data else { return nil }
    return String(data: datos, encoding: .utf8)
  }

  func guardar(_ secreto: String, cuenta: String) throws {
    let datos = Data(secreto.utf8)
    let consulta: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: servicio,
      kSecAttrAccount as String: cuenta,
    ]
    let atributos: [String: Any] = [
      kSecValueData as String: datos,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let actualizado = SecItemUpdate(consulta as CFDictionary, atributos as CFDictionary)
    if actualizado == errSecItemNotFound {
      var nuevo = consulta
      for (k, v) in atributos { nuevo[k] = v }
      let estado = SecItemAdd(nuevo as CFDictionary, nil)
      guard estado == errSecSuccess else {
        throw ErrorSynology.entradaInvalida(tr("No se pudo guardar la contraseña en el Llavero."))
      }
    } else if actualizado != errSecSuccess {
      throw ErrorSynology.entradaInvalida(tr("No se pudo actualizar la contraseña en el Llavero."))
    }
  }

  func borrar(cuenta: String) throws {
    let consulta: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: servicio,
      kSecAttrAccount as String: cuenta,
    ]
    let estado = SecItemDelete(consulta as CFDictionary)
    guard estado == errSecSuccess || estado == errSecItemNotFound else {
      throw ErrorSynology.entradaInvalida(tr("No se pudo quitar la contraseña del Llavero."))
    }
  }
}

/// Transporte HTTP abstracto para pruebas aisladas sin tocar la red real.
protocol TransporteHTTP: Sendable {
  func enviar(_ solicitud: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Transporte real con validación TLS estricta del sistema y sesión efímera sin caché ni cookies en disco.
private final class SinRedireccionesNAS: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

final class TransporteURLSession: TransporteHTTP, @unchecked Sendable {
  private let sesion: URLSession

  init() {
    let conf = URLSessionConfiguration.ephemeral
    conf.urlCache = nil
    conf.httpCookieStorage = nil
    conf.httpShouldSetCookies = false
    conf.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    conf.waitsForConnectivity = false
    conf.timeoutIntervalForRequest = 12
    conf.timeoutIntervalForResource = 25
    // Sin delegado que altere la evaluación de certificados: se exige validación TLS estándar.
    sesion = URLSession(configuration: conf, delegate: SinRedireccionesNAS(), delegateQueue: nil)
  }

  func enviar(_ solicitud: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await sesion.data(for: solicitud)
    guard let http = response as? HTTPURLResponse else {
      throw ErrorSynology.respuestaInvalida
    }
    return (data, http)
  }
}

/// Monitor de cambios de red (Wi-Fi / LAN / Tailscale) inyectable para pruebas.
protocol MonitorRedSynology: AnyObject {
  var alCambiarRed: (() -> Void)? { get set }
  func iniciar()
  func detener()
}

final class MonitorNWPath: MonitorRedSynology {
  var alCambiarRed: (() -> Void)?
  private let cola = DispatchQueue(label: "com.arithon.archivos.synology.red", qos: .utility)
  private var monitor: NWPathMonitor?
  private var huellaAnterior: String?
  private var trabajoPendiente: DispatchWorkItem?

  func iniciar() {
    guard monitor == nil else { return }
    let m = NWPathMonitor()
    m.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      let interfaces = path.availableInterfaces.map { "\($0.type):\($0.name)" }.sorted().joined(separator: ",")
      let huella = "\(path.status)|\(interfaces)"
      let previa = self.huellaAnterior
      self.huellaAnterior = huella
      guard previa != nil, previa != huella else { return }
      self.trabajoPendiente?.cancel()
      let item = DispatchWorkItem { [weak self] in
        DispatchQueue.main.async { self?.alCambiarRed?() }
      }
      self.trabajoPendiente = item
      self.cola.asyncAfter(deadline: .now() + 0.6, execute: item)
    }
    monitor = m
    m.start(queue: cola)
  }

  func detener() {
    trabajoPendiente?.cancel()
    trabajoPendiente = nil
    monitor?.cancel()
    monitor = nil
    huellaAnterior = nil
  }

  deinit { detener() }
}

struct CapacidadesSynology: Equatable, Sendable {
  let authPath: String
  let authVersion: Int
  let taskPath: String
  let taskVersion: Int
  let task2Path: String?
  let task2Version: Int?
  let infoPath: String?
  let infoVersion: Int?
  let btConfigPath: String?
  let btConfigVersion: Int?

  var soportaSubidaTorrentV2: Bool { task2Path != nil && (task2Version ?? 0) >= 2 }
  var soportaLimitesSeedingPorTarea: Bool { btConfigPath != nil && (btConfigVersion ?? 0) >= 1 }
  var soportaConfigServidor: Bool { infoPath != nil && (infoVersion ?? 0) >= 1 }
}

enum EstadoDescargaNAS: String, Equatable, Sendable {
  case waiting
  case downloading
  case paused
  case finishing
  case finished
  case hashChecking = "hash_checking"
  case seeding
  case filehostingWaiting = "filehosting_waiting"
  case extracting
  case error
  case desconocido

  init(crudo: String) {
    self = EstadoDescargaNAS(rawValue: crudo.lowercased()) ?? .desconocido
  }

  var titulo: String {
    switch self {
    case .waiting: return tr("En espera")
    case .downloading: return tr("Descargando")
    case .paused: return tr("Pausada")
    case .finishing: return tr("Finalizando")
    case .finished: return tr("Completada")
    case .hashChecking: return tr("Comprobando")
    case .seeding: return tr("Sembrando")
    case .filehostingWaiting: return tr("Esperando servidor")
    case .extracting: return tr("Extrayendo")
    case .error: return tr("Error")
    case .desconocido: return tr("En proceso")
    }
  }

  var activa: Bool {
    switch self {
    case .waiting, .downloading, .finishing, .hashChecking, .seeding, .filehostingWaiting, .extracting:
      return true
    case .paused, .finished, .error, .desconocido:
      return false
    }
  }
}

struct TareaDescargaNAS: Identifiable, Equatable, Sendable {
  let id: String
  let tipo: String
  let titulo: String
  let tamano: Int64
  let descargado: Int64
  let subido: Int64
  let velocidadDescarga: Int64
  let velocidadSubida: Int64
  let estado: EstadoDescargaNAS
  let detalleError: String?
  let destino: String?
  let uri: String?
  let creada: Date?
  let semillasConectadas: Int?
  let paresTotales: Int?

  var progreso: Double {
    if estado == .finished || estado == .seeding { return 1 }
    guard tamano > 0 else { return 0 }
    return min(1, max(0, Double(descargado) / Double(tamano)))
  }

  var etaSegundos: TimeInterval? {
    guard estado == .downloading, velocidadDescarga > 0, tamano > descargado else { return nil }
    return Double(tamano - descargado) / Double(velocidadDescarga)
  }

  var velocidadDescargaTexto: String? {
    velocidadDescarga > 0 ? TareaOperacion.formatoVelocidad(Double(velocidadDescarga)) : nil
  }

  var velocidadSubidaTexto: String? {
    velocidadSubida > 0 ? TareaOperacion.formatoVelocidad(Double(velocidadSubida)) : nil
  }

  var etaTexto: String? {
    guard let s = etaSegundos, s.isFinite, s >= 0 else { return nil }
    return tr("%@ restantes", TareaOperacion.formatoETA(s))
  }

  var esTorrent: Bool { tipo.lowercased() == "bt" }

  var puedePausar: Bool {
    switch estado {
    case .downloading, .waiting, .seeding, .filehostingWaiting, .hashChecking:
      return true
    default:
      return false
    }
  }

  var puedeReanudar: Bool {
    estado == .paused || estado == .error
  }
}

struct ConfigServidorDS: Equatable, Sendable {
  var maxDescargaBTKB: Int
  var maxSubidaBTKB: Int
  var destinoPorDefecto: String
}

struct LimitesSeedingTarea: Equatable, Sendable {
  /// Porcentaje de ratio objetivo (p. ej. 100 = 100 %, 0 = sin mínimo de ratio).
  var ratioPorcentaje: Int
  /// Minutos sembrando (-1 = indefinido, 0 = ignorar, >0 = minutos).
  var tiempoMinutos: Int
  /// Límite de subida de la tarea en KB/s (0 = sin límite), si el NAS lo entrega.
  var maxSubidaKB: Int?
}

enum OrigenDescarga: Equatable, Sendable {
  case enlace(String)
  case archivoTorrent(nombre: String, datos: Data)

  static let tamanoMaximoTorrent = 20 * 1024 * 1024

  static func desdeTexto(_ texto: String) -> Result<OrigenDescarga, ErrorSynology> {
    let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !limpio.isEmpty else {
      return .failure(.entradaInvalida(tr("Ingresa un enlace HTTP(S) o magnet.")))
    }
    let minus = limpio.lowercased()
    if minus.hasPrefix("magnet:?") {
      guard minus.contains("xt=") else {
        return .failure(.entradaInvalida(tr("El enlace magnet no contiene un identificador válido.")))
      }
      return .success(.enlace(limpio))
    }
    guard let comp = URLComponents(string: limpio),
      let esquema = comp.scheme?.lowercased(), esquema == "http" || esquema == "https",
      let host = comp.host, !host.isEmpty
    else {
      return .failure(.entradaInvalida(tr("Solo se admiten enlaces http://, https:// o magnet:.")))
    }
    return .success(.enlace(limpio))
  }

  static func desdeArchivo(_ url: URL) -> Result<OrigenDescarga, ErrorSynology> {
    guard url.isFileURL else {
      return .failure(.entradaInvalida(tr("El archivo seleccionado no es local.")))
    }
    guard url.pathExtension.lowercased() == "torrent" else {
      return .failure(.entradaInvalida(tr("Solo se admiten archivos .torrent.")))
    }
    guard let atributos = try? FileManager.default.attributesOfItem(atPath: url.path),
      let tipo = atributos[.type] as? FileAttributeType, tipo == .typeRegular
    else {
      return .failure(.entradaInvalida(tr("No se pudo leer el archivo .torrent.")))
    }
    let bytes = (atributos[.size] as? NSNumber)?.intValue ?? 0
    guard bytes > 0, bytes <= tamanoMaximoTorrent else {
      return .failure(.entradaInvalida(tr("El archivo .torrent está vacío o supera el tamaño permitido.")))
    }
    guard let datos = try? Data(contentsOf: url), validarBencodeTorrent(datos) else {
      return .failure(.entradaInvalida(tr("El archivo no parece ser un .torrent válido.")))
    }
    return .success(.archivoTorrent(nombre: url.lastPathComponent, datos: datos))
  }

  static func validarBencodeTorrent(_ datos: Data) -> Bool {
    guard datos.count >= 2, datos.first == UInt8(ascii: "d"), datos.last == UInt8(ascii: "e") else {
      return false
    }
    return true
  }

  /// Extrae el infohash BTIH/BTMH de un enlace magnet en minúsculas, si existe.
  static func infoHashMagnet(_ enlace: String) -> String? {
    guard enlace.lowercased().hasPrefix("magnet:?"),
      let comp = URLComponents(string: enlace),
      let items = comp.queryItems
    else { return nil }
    for item in items where item.name.lowercased() == "xt" {
      guard let valor = item.value?.lowercased() else { continue }
      if valor.hasPrefix("urn:btih:") {
        let hash = String(valor.dropFirst("urn:btih:".count))
        if !hash.isEmpty { return "btih:" + hash }
      } else if valor.hasPrefix("urn:btmh:") {
        let hash = String(valor.dropFirst("urn:btmh:".count))
        if !hash.isEmpty { return "btmh:" + hash }
      }
    }
    return nil
  }

  var claveDeduplicacion: String {
    switch self {
    case .enlace(let u):
      if let hash = Self.infoHashMagnet(u) { return "magnet:" + hash }
      return "uri:" + u.trimmingCharacters(in: .whitespacesAndNewlines)
    case .archivoTorrent(_, let datos):
      let hash = SHA256.hash(data: datos).map { String(format: "%02x", $0) }.joined()
      return "torrent:" + hash
    }
  }

  /// Comprueba si una tarea listada por el NAS corresponde a este origen (usado tras cortes ambiguos).
  func coincideCon(_ tarea: TareaDescargaNAS) -> Bool {
    switch self {
    case .enlace(let u):
      if let hash = Self.infoHashMagnet(u) {
        if let tareaURI = tarea.uri, Self.infoHashMagnet(tareaURI) == hash { return true }
      }
      if let tareaURI = tarea.uri,
        tareaURI.trimmingCharacters(in: .whitespacesAndNewlines)
          == u.trimmingCharacters(in: .whitespacesAndNewlines)
      {
        return true
      }
      return false
    case .archivoTorrent:
      return false // Un título no identifica el contenido del torrent.
    }
  }
}

enum ResultadoAltaNAS: Equatable, Sendable {
  case creada(ruta: RutaNAS)
  case confirmadaTrasReconciliacion(ruta: RutaNAS)
}

enum UtilSynology {
  /// Conjunto estricto RFC 3986 sin caracteres reservados de formularios (`&`, `=`, `+`, `%`, `#`).
  private static let permitidosFormulario = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

  static func codificarFormulario(_ pares: [(String, String)]) -> Data {
    let texto = pares.map { k, v in
      let ek = k.addingPercentEncoding(withAllowedCharacters: permitidosFormulario) ?? k
      let ev = v.addingPercentEncoding(withAllowedCharacters: permitidosFormulario) ?? v
      return "\(ek)=\(ev)"
    }.joined(separator: "&")
    return Data(texto.utf8)
  }

  static func nombreArchivoSeguro(_ nombre: String) -> String {
    let filtrado = nombre.unicodeScalars.filter { scalar in
      scalar.value >= 0x20 && scalar != "\"" && scalar != "\\" && scalar != "/" && scalar != "\r"
        && scalar != "\n"
    }
    let limpio = String(String.UnicodeScalarView(filtrado)).trimmingCharacters(in: .whitespaces)
    if limpio.isEmpty { return "archivo.torrent" }
    return limpio.lowercased().hasSuffix(".torrent") ? limpio : limpio + ".torrent"
  }

  static func citarJSON(_ texto: String) -> String {
    if let data = try? JSONEncoder().encode(texto), let str = String(data: data, encoding: .utf8) {
      return str
    }
    let escapado = texto.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escapado)\""
  }

  static func construirMultipart(
    campos: [(String, String)],
    archivoCampo: String,
    nombreArchivo: String,
    tipoMIME: String,
    datosArchivo: Data,
    limite: String = "BespokeFiles-\(UUID().uuidString)"
  ) -> (body: Data, contentType: String) {
    var body = Data()
    let crlf = "\r\n"
    for (k, v) in campos {
      body.append(Data("--\(limite)\(crlf)".utf8))
      body.append(Data("Content-Disposition: form-data; name=\"\(k)\"\(crlf)\(crlf)".utf8))
      body.append(Data("\(v)\(crlf)".utf8))
    }
    let seguro = nombreArchivoSeguro(nombreArchivo)
    body.append(Data("--\(limite)\(crlf)".utf8))
    body.append(
      Data(
        "Content-Disposition: form-data; name=\"\(archivoCampo)\"; filename=\"\(seguro)\"\(crlf)"
          .utf8))
    body.append(Data("Content-Type: \(tipoMIME)\(crlf)\(crlf)".utf8))
    body.append(datosArchivo)
    body.append(Data("\(crlf)--\(limite)--\(crlf)".utf8))
    return (body, "multipart/form-data; boundary=\(limite)")
  }

  /// Elimina cualquier rastro de secretos o parámetros sensibles en mensajes mostrados al usuario.
  static func sanitizarMensaje(_ texto: String, secretos: [String] = []) -> String {
    var limpio = texto
    for s in secretos where !s.isEmpty {
      limpio = limpio.replacingOccurrences(of: s, with: "•••")
    }
    let patrones = [
      #"(?i)(passwd|password|otp_code|_sid)=([^&\s]+)"#,
      #"(?i)(Cookie:\s*id=)([^;\s]+)"#,
    ]
    for patron in patrones {
      if let rx = try? NSRegularExpression(pattern: patron) {
        let rango = NSRange(limpio.startIndex..., in: limpio)
        limpio = rx.stringByReplacingMatches(in: limpio, range: rango, withTemplate: "$1•••")
      }
    }
    return limpio
  }

  static func esErrorTLS(_ error: Error) -> Bool {
    let ns = error as NSError
    guard ns.domain == NSURLErrorDomain else { return false }
    switch ns.code {
    case NSURLErrorSecureConnectionFailed,
      NSURLErrorServerCertificateHasBadDate,
      NSURLErrorServerCertificateUntrusted,
      NSURLErrorServerCertificateHasUnknownRoot,
      NSURLErrorServerCertificateNotYetValid,
      NSURLErrorClientCertificateRejected,
      NSURLErrorClientCertificateRequired,
      NSURLErrorAppTransportSecurityRequiresSecureConnection:
      return true
    default:
      return false
    }
  }

  /// Errores de transporte que ocurren antes de establecer TCP/enviar el cuerpo HTTP.
  static func esFalloPrevioAEnvio(_ error: Error) -> Bool {
    let ns = error as NSError
    guard ns.domain == NSURLErrorDomain else { return false }
    switch ns.code {
    case NSURLErrorCannotFindHost,
      NSURLErrorDNSLookupFailed,
      NSURLErrorCannotConnectToHost,
      NSURLErrorNotConnectedToInternet,
      NSURLErrorDataNotAllowed,
      NSURLErrorInternationalRoamingOff:
      return true
    default:
      return false
    }
  }

  static func esErrorRed(_ error: Error) -> Bool {
    let ns = error as NSError
    guard ns.domain == NSURLErrorDomain else { return false }
    if esErrorTLS(error) { return false }
    switch ns.code {
    case NSURLErrorTimedOut,
      NSURLErrorCannotFindHost,
      NSURLErrorCannotConnectToHost,
      NSURLErrorNetworkConnectionLost,
      NSURLErrorDNSLookupFailed,
      NSURLErrorNotConnectedToInternet,
      NSURLErrorDataNotAllowed,
      NSURLErrorInternationalRoamingOff,
      NSURLErrorResourceUnavailable,
      NSURLErrorCannotLoadFromNetwork:
      return true
    default:
      return false
    }
  }

  /// Resuelve una carpeta destino del NAS a su carpeta montada local cuando está disponible.
  static func resolverCarpetaLocal(
    destinoNAS: String?,
    carpetaLocalBase: String,
    volumenesRed: [Ubicacion],
    existeEnDisco: (URL) -> Bool = { u in
      var esDir: ObjCBool = false
      return FileManager.default.fileExists(atPath: u.path, isDirectory: &esDir) && esDir.boolValue
    }
  ) -> URL? {
    let destinoLimpio = (try? ConfiguracionSynology.normalizarDestino(destinoNAS).get()) ?? nil
    let partes = destinoLimpio?.split(separator: "/").map(String.init) ?? []
    let recurso = partes.first
    let subruta = partes.dropFirst().joined(separator: "/")

    let baseTrim = carpetaLocalBase.trimmingCharacters(in: .whitespacesAndNewlines)
    if !baseTrim.isEmpty {
      let baseURL = URL(fileURLWithPath: baseTrim, isDirectory: true).standardizedFileURL
      var candidatos = [URL]()
      if let recurso, baseURL.lastPathComponent.caseInsensitiveCompare(recurso) == .orderedSame {
        if !subruta.isEmpty {
          candidatos.append(baseURL.appendingPathComponent(subruta, isDirectory: true))
        }
        candidatos.append(baseURL)
      } else {
        if let destinoLimpio {
          candidatos.append(baseURL.appendingPathComponent(destinoLimpio, isDirectory: true))
        }
        if !subruta.isEmpty {
          candidatos.append(baseURL.appendingPathComponent(subruta, isDirectory: true))
        }
        candidatos.append(baseURL)
      }
      if let existente = candidatos.first(where: existeEnDisco) {
        return existente
      }
    }

    if let recurso {
      let montados = volumenesRed.filter { !$0.desconectado }
      if let vol = montados.first(where: {
        $0.url.lastPathComponent.caseInsensitiveCompare(recurso) == .orderedSame
          || $0.nombre.caseInsensitiveCompare(recurso) == .orderedSame
      }) {
        if !subruta.isEmpty {
          let sub = vol.url.appendingPathComponent(subruta, isDirectory: true)
          if existeEnDisco(sub) { return sub }
        }
        if existeEnDisco(vol.url) { return vol.url }
      }
    }
    return nil
  }
}

/// Cliente oficial de Synology Download Station con conmutación segura LAN ↔ Tailscale.
actor ClienteSynology {
  private let transporte: TransporteHTTP
  private var rutaActiva: RutaNAS?
  private var urlActiva: URL?
  private var capacidades: CapacidadesSynology?
  private var generacion = 0
  private var cuentaSID: String?
  private var sid: String?
  private var rutaSucia = true
  private var altasEnCurso = Set<String>()

  init(transporte: TransporteHTTP = TransporteURLSession()) {
    self.transporte = transporte
  }

  func estadoActual() -> (ruta: RutaNAS?, capacidades: CapacidadesSynology?, tieneSesion: Bool) {
    (rutaActiva, capacidades, sid != nil)
  }

  func marcarCambioDeRed() {
    generacion += 1
    rutaSucia = true
  }

  func reiniciarEstado() {
    generacion += 1
    rutaActiva = nil
    urlActiva = nil
    capacidades = nil
    sid = nil
    rutaSucia = true
  }

  func cerrarSesion() async {
    let sidActual = sid
    let base = urlActiva
    let caps = capacidades
    reiniciarEstado()
    guard let sidActual, let base, let caps else { return }
    let endpoint = construirURL(base: base, pathRelativo: caps.authPath)
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.timeoutInterval = 5
    req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
    req.setValue("id=\(sidActual)", forHTTPHeaderField: "Cookie")
    req.httpBody = UtilSynology.codificarFormulario([
      ("api", "SYNO.API.Auth"),
      ("version", "1"),
      ("method", "logout"),
      ("session", "DownloadStation"),
      ("_sid", sidActual),
    ])
    _ = try? await transporte.enviar(req)
  }

  private func construirURL(base: URL, pathRelativo: String) -> URL {
    let limpio = pathRelativo.hasPrefix("/") ? String(pathRelativo.dropFirst()) : pathRelativo
    let webapi = base.appendingPathComponent("webapi", isDirectory: true)
    return webapi.appendingPathComponent(limpio, isDirectory: false)
  }

  /// Consulta no autenticada SYNO.API.Info para comprobar conectividad, TLS estricto y capacidades
  /// antes de enviar credenciales.
  private func sondearCapacidades(base: URL) async throws -> CapacidadesSynology {
    let endpoint = construirURL(base: base, pathRelativo: "query.cgi")
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.timeoutInterval = 5
    req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
    req.httpBody = UtilSynology.codificarFormulario([
      ("api", "SYNO.API.Info"),
      ("version", "1"),
      ("method", "query"),
      (
        "query",
        "SYNO.API.Auth,SYNO.DownloadStation.Task,SYNO.DownloadStation2.Task,SYNO.DownloadStation.Info,SYNO.DownloadStation2.Task.BT"
      ),
    ])
    let (data, http) = try await transporte.enviar(req)
    guard (200...299).contains(http.statusCode) else {
      throw ErrorSynology.respuestaInvalida
    }
    guard let raiz = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      (raiz["success"] as? Bool) == true,
      let apis = raiz["data"] as? [String: [String: Any]]
    else {
      throw ErrorSynology.respuestaInvalida
    }
    func leer(_ nombre: String) -> (String, Int)? {
      guard let info = apis[nombre],
        let path = info["path"] as? String, !path.isEmpty,
        let maxV = info["maxVersion"] as? Int, maxV >= 1
      else { return nil }
      return (path, maxV)
    }
    guard let auth = leer("SYNO.API.Auth"), let task = leer("SYNO.DownloadStation.Task") else {
      throw ErrorSynology.respuestaInvalida
    }
    let task2 = leer("SYNO.DownloadStation2.Task")
    let info = leer("SYNO.DownloadStation.Info")
    let bt = leer("SYNO.DownloadStation2.Task.BT")
    return CapacidadesSynology(
      authPath: auth.0, authVersion: min(auth.1, 6),
      taskPath: task.0, taskVersion: min(task.1, 3),
      task2Path: task2?.0, task2Version: task2.map { min($0.1, 2) },
      infoPath: info?.0, infoVersion: info.map { min($0.1, 2) },
      btConfigPath: bt?.0, btConfigVersion: bt.map { min($0.1, 2) })
  }

  /// Selecciona la ruta activa verificando TLS y SYNO.API.Info sin enviar credenciales.
  private func seleccionarRuta(
    config: ConfiguracionSynology,
    forzarReevaluacion: Bool,
    excluyendo: Set<RutaNAS> = []
  ) async throws -> (ruta: RutaNAS, url: URL, capacidades: CapacidadesSynology) {
    if !forzarReevaluacion, !rutaSucia,
      let r = rutaActiva, !excluyendo.contains(r),
      let u = urlActiva, let c = capacidades,
      config.rutasCandidatas().contains(where: { $0.0 == r && $0.1 == u })
    {
      return (r, u, c)
    }

    let preferida: RutaNAS? = forzarReevaluacion ? nil : rutaActiva
    let candidatas = config.rutasCandidatas(preferida: preferida).filter { !excluyendo.contains($0.0) }
    guard !candidatas.isEmpty else { throw ErrorSynology.sinRutasConfiguradas }

    var primerErrorTLS: RutaNAS?
    var ultimoDetalleRed = ""

    for (ruta, baseURL) in candidatas {
      do {
        let inicio = generacion
        let caps = try await sondearCapacidades(base: baseURL)
        guard inicio == generacion else { throw CancellationError() }
        if rutaActiva != ruta || urlActiva != baseURL {
          generacion += 1
          // Al cambiar de ruta (p. ej. LAN ↔ Tailscale) cambia la IP origen: renovar SID limpiamente.
          sid = nil
        }
        rutaActiva = ruta
        urlActiva = baseURL
        capacidades = caps
        rutaSucia = false
        return (ruta, baseURL, caps)
      } catch {
        if error is CancellationError { throw error }
        if UtilSynology.esErrorTLS(error) {
          // Nunca degradar a HTTP ni enviar credenciales a un extremo con TLS inválido.
          if primerErrorTLS == nil { primerErrorTLS = ruta }
          if config.preferenciaRuta != .automatica {
            throw ErrorSynology.errorTLS(ruta)
          }
          continue
        }
        ultimoDetalleRed = UtilSynology.sanitizarMensaje(error.localizedDescription)
        continue
      }
    }

    if let rutaTLS = primerErrorTLS {
      throw ErrorSynology.errorTLS(rutaTLS)
    }
    throw ErrorSynology.sinConexion(ultimoDetalleRed)
  }

  /// Autentica por POST (cuerpo form-urlencoded, jamás en URL) sobre una ruta ya verificada.
  private func iniciarSesionEnRutaActiva(
    config: ConfiguracionSynology,
    contrasena: String,
    otp: String?
  ) async throws -> String {
    guard let base = urlActiva, let caps = capacidades, let ruta = rutaActiva else {
      throw ErrorSynology.sinRutasConfiguradas
    }
    guard !contrasena.isEmpty else { throw ErrorSynology.sinCredenciales }
    let inicio = generacion
    let endpoint = construirURL(base: base, pathRelativo: caps.authPath)
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.timeoutInterval = 10
    req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
    var params: [(String, String)] = [
      ("api", "SYNO.API.Auth"),
      ("version", String(max(3, min(caps.authVersion, 6)))),
      ("method", "login"),
      ("account", config.usuarioLimpio),
      ("passwd", contrasena),
      ("session", "DownloadStation"),
      ("format", "sid"),
    ]
    if let otp, !otp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      params.append(("otp_code", otp.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    req.httpBody = UtilSynology.codificarFormulario(params)
    let (data, http): (Data, HTTPURLResponse)
    do {
      (data, http) = try await transporte.enviar(req)
    } catch {
      if UtilSynology.esErrorTLS(error) { throw ErrorSynology.errorTLS(ruta) }
      throw error
    }
    guard (200...299).contains(http.statusCode),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw ErrorSynology.respuestaInvalida
    }
    if (json["success"] as? Bool) == true,
      let d = json["data"] as? [String: Any],
      let nuevoSID = d["sid"] as? String, !nuevoSID.isEmpty
    {
      guard inicio == generacion, base == urlActiva else { throw CancellationError() }
      cuentaSID = config.claveLlavero
      sid = nuevoSID
      return nuevoSID
    }
    let codigo = (json["error"] as? [String: Any])?["code"] as? Int ?? 0
    throw mapearErrorAuth(codigo)
  }

  private func mapearErrorAuth(_ codigo: Int) -> ErrorSynology {
    switch codigo {
    case 400: return .autenticacionFallida
    case 401: return .cuentaDeshabilitada
    case 402, 105: return .permisoDenegado
    case 403: return .requiereOTP
    case 404: return .otpInvalido
    case 106, 107, 119: return .sesionExpirada
    default: return .api(codigo: codigo, metodo: "login")
    }
  }

  private func mapearErrorAPI(_ codigo: Int, metodo: String) -> ErrorSynology {
    switch codigo {
    case 105: return .permisoDenegado
    case 106, 107, 119: return .sesionExpirada
    default: return .api(codigo: codigo, metodo: metodo)
    }
  }

  private func asegurarSesion(
    base: URL,
    config: ConfiguracionSynology,
    contrasena: () -> String?,
    otp: String?, validarClave: Bool = false
  ) async throws -> String {
    guard base == urlActiva else { throw CancellationError() }
    // El sondeo suspende al actor y otra petición podría haber renovado el SID entretanto.
    if !validarClave, let actual = sid, cuentaSID == config.claveLlavero { return actual }
    guard let clave = contrasena(), !clave.isEmpty else {
      throw ErrorSynology.sinCredenciales
    }
    return try await iniciarSesionEnRutaActiva(config: config, contrasena: clave, otp: otp)
  }

  private func enviarFormularioAutenticado(
    base: URL,
    path: String,
    sid: String,
    parametros: [(String, String)],
    timeout: TimeInterval = 12,
    metodoNombre: String
  ) async throws -> [String: Any] {
    let endpoint = construirURL(base: base, pathRelativo: path)
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.timeoutInterval = timeout
    req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
    req.setValue("id=\(sid)", forHTTPHeaderField: "Cookie")
    req.httpBody = UtilSynology.codificarFormulario(parametros + [("_sid", sid)])

    let (data, http) = try await transporte.enviar(req)
    guard (200...299).contains(http.statusCode),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw ErrorSynology.respuestaInvalida
    }
    if (json["success"] as? Bool) == true {
      return json
    }
    let codigo = (json["error"] as? [String: Any])?["code"] as? Int ?? 0
    throw mapearErrorAPI(codigo, metodo: metodoNombre)
  }

  /// Ejecuta una operación idempotente (lectura o cambio de estado) con renovación de sesión
  /// y conmutación segura entre red local y Tailscale.
  private func ejecutarIdempotente<T>(
    config: ConfiguracionSynology,
    contrasena: () -> String?,
    otp: String? = nil,
    forzarRuta: Bool = false,
    validarClave: Bool = false,
    excluyendoInicial: Set<RutaNAS> = [],
    operacion: (URL, CapacidadesSynology, String) async throws -> T
  ) async throws -> T {
    if let err = config.validarConfiguracion() { throw err }
    var excluidas = excluyendoInicial
    var primerErrorTLS: RutaNAS?
    var reevaluar = forzarRuta || !excluyendoInicial.isEmpty

    while true {
      let seleccion = try await seleccionarRuta(
        config: config, forzarReevaluacion: reevaluar, excluyendo: excluidas)
      reevaluar = false

      do {
        let token = try await asegurarSesion(
          base: seleccion.url, config: config, contrasena: contrasena, otp: otp, validarClave: validarClave)
        do {
          return try await operacion(seleccion.url, seleccion.capacidades, token)
        } catch ErrorSynology.sesionExpirada {
          sid = nil
          let renovado = try await asegurarSesion(base: seleccion.url, config: config, contrasena: contrasena, otp: otp)
          return try await operacion(seleccion.url, seleccion.capacidades, renovado)
        }
      } catch let error as ErrorSynology {
        if case .errorTLS(let r) = error {
          if primerErrorTLS == nil { primerErrorTLS = r }
          excluidas.insert(r)
          sid = nil
          let restantes = config.rutasCandidatas().filter { !excluidas.contains($0.0) }
          if restantes.isEmpty || config.preferenciaRuta != .automatica {
            throw error
          }
          reevaluar = true
          continue
        }
        throw error
      } catch {
        if UtilSynology.esErrorTLS(error) {
          let r = seleccion.ruta
          if primerErrorTLS == nil { primerErrorTLS = r }
          excluidas.insert(r)
          sid = nil
          let restantes = config.rutasCandidatas().filter { !excluidas.contains($0.0) }
          if restantes.isEmpty || config.preferenciaRuta != .automatica {
            throw ErrorSynology.errorTLS(r)
          }
          reevaluar = true
          continue
        }
        if UtilSynology.esErrorRed(error) {
          excluidas.insert(seleccion.ruta)
          sid = nil
          let restantes = config.rutasCandidatas().filter { !excluidas.contains($0.0) }
          if restantes.isEmpty {
            if let rTLS = primerErrorTLS { throw ErrorSynology.errorTLS(rTLS) }
            throw ErrorSynology.sinConexion(UtilSynology.sanitizarMensaje(error.localizedDescription))
          }
          reevaluar = true
          continue
        }
        throw error
      }
    }
  }

  func conectar(
    config: ConfiguracionSynology,
    contrasena: () -> String?,
    otp: String? = nil,
    forzarRuta: Bool = true, validarClave: Bool = false
  ) async throws -> (ruta: RutaNAS, capacidades: CapacidadesSynology) {
    if let err = config.validarConfiguracion() { throw err }
    return try await ejecutarIdempotente(
      config: config, contrasena: contrasena, otp: otp, forzarRuta: forzarRuta, validarClave: validarClave
    ) { _, caps, _ in
      guard let ruta = self.rutaActiva else { throw ErrorSynology.sinRutasConfiguradas }
      return (ruta, caps)
    }
  }

  func listarTareas(
    config: ConfiguracionSynology,
    contrasena: () -> String?,
    forzarRuta: Bool = false,
    excluyendo: Set<RutaNAS> = []
  ) async throws -> [TareaDescargaNAS] {
    try await ejecutarIdempotente(
      config: config, contrasena: contrasena, forzarRuta: forzarRuta,
      excluyendoInicial: excluyendo
    ) { base, caps, token in
      let json = try await self.enviarFormularioAutenticado(
        base: base, path: caps.taskPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation.Task"),
          ("version", "1"),
          ("method", "list"),
          ("additional", "detail,transfer"),
        ],
        metodoNombre: "list")
      return Self.parsearTareas(json)
    }
  }

  static func parsearTareas(_ json: [String: Any]) -> [TareaDescargaNAS] {
    guard let data = json["data"] as? [String: Any],
      let lista = data["tasks"] as? [[String: Any]]
    else { return [] }
    func entero64(_ valor: Any?) -> Int64 {
      if let n = valor as? NSNumber { return n.int64Value }
      if let s = valor as? String, let v = Int64(s) { return v }
      return 0
    }
    func entero(_ valor: Any?) -> Int? {
      if let n = valor as? NSNumber { return n.intValue }
      if let s = valor as? String { return Int(s) }
      return nil
    }
    return lista.compactMap { t in
      guard let id = t["id"] as? String else { return nil }
      let tipo = (t["type"] as? String) ?? ""
      let titulo = (t["title"] as? String) ?? id
      let tamano = entero64(t["size"])
      let estado = EstadoDescargaNAS(crudo: (t["status"] as? String) ?? "")
      let extra = t["status_extra"] as? [String: Any]
      let detalleError = (extra?["error_detail"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let adicional = t["additional"] as? [String: Any]
      let detalle = adicional?["detail"] as? [String: Any]
      let transfer = adicional?["transfer"] as? [String: Any]
      let descargado = entero64(transfer?["size_downloaded"])
      let subido = entero64(transfer?["size_uploaded"])
      let velDown = entero64(transfer?["speed_download"])
      let velUp = entero64(transfer?["speed_upload"])
      let destino = (detalle?["destination"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let uri = (detalle?["uri"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let createTs = entero64(detalle?["create_time"])
      let creada = createTs > 0 ? Date(timeIntervalSince1970: TimeInterval(createTs)) : nil
      let semillas = entero(detalle?["connected_seeders"])
      let pares = entero(detalle?["total_peers"])
      return TareaDescargaNAS(
        id: id, tipo: tipo, titulo: titulo, tamano: tamano, descargado: descargado,
        subido: subido, velocidadDescarga: velDown, velocidadSubida: velUp,
        estado: estado, detalleError: detalleError, destino: destino, uri: uri,
        creada: creada, semillasConectadas: semillas, paresTotales: pares)
    }
  }

  /// Crea una descarga evitando duplicados al cambiar de red:
  /// - Deduplica altas simultáneas del mismo enlace o archivo `.torrent`.
  /// - Si falla antes de transmitir (DNS/conexión rechazada), conmuta de ruta y envía una sola vez.
  /// - Si la conexión se corta de forma ambigua durante el envío, reconcilia con `list` en la ruta
  ///   alterna y jamás reenvía a ciegas un segundo `create`.
  func crearTarea(
    origen: OrigenDescarga,
    destino: String?,
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws -> ResultadoAltaNAS {
    if let err = config.validarConfiguracion() { throw err }
    let destinoLimpio = try ConfiguracionSynology.normalizarDestino(destino).get()
    let clave = origen.claveDeduplicacion
    guard altasEnCurso.insert(clave).inserted else {
      throw ErrorSynology.yaEnCurso
    }
    defer { altasEnCurso.remove(clave) }

    var excluidas = Set<RutaNAS>()
    var reevaluar = rutaSucia

    while true {
      let seleccion = try await seleccionarRuta(
        config: config, forzarReevaluacion: reevaluar, excluyendo: excluidas)
      reevaluar = false
      let token: String
      do {
        token = try await asegurarSesion(base: seleccion.url, config: config, contrasena: contrasena, otp: nil)
      } catch let error as ErrorSynology {
        throw error
      } catch {
        if UtilSynology.esErrorTLS(error) { throw ErrorSynology.errorTLS(seleccion.ruta) }
        if UtilSynology.esErrorRed(error) {
          excluidas.insert(seleccion.ruta)
          sid = nil
          let restantes = config.rutasCandidatas().filter { !excluidas.contains($0.0) }
          if restantes.isEmpty {
            throw ErrorSynology.sinConexion(UtilSynology.sanitizarMensaje(error.localizedDescription))
          }
          reevaluar = true
          continue
        }
        throw error
      }

      do {
        var sesion = token
        do {
          try await enviarCreate(origen: origen, destino: destinoLimpio,
            base: seleccion.url, caps: seleccion.capacidades, sid: sesion)
        } catch ErrorSynology.sesionExpirada {
          sid = nil
          sesion = try await asegurarSesion(base: seleccion.url, config: config, contrasena: contrasena, otp: nil)
          try await enviarCreate(origen: origen, destino: destinoLimpio,
            base: seleccion.url, caps: seleccion.capacidades, sid: sesion)
        }
        return .creada(ruta: seleccion.ruta)
      } catch let error as ErrorSynology {
        throw error
      } catch {
        if UtilSynology.esErrorTLS(error) {
          throw ErrorSynology.errorTLS(seleccion.ruta)
        }
        if UtilSynology.esFalloPrevioAEnvio(error) {
          // Nunca se abrió TCP con el NAS en esta ruta: es seguro conmutar y enviar una sola vez.
          excluidas.insert(seleccion.ruta)
          sid = nil
          let restantes = config.rutasCandidatas().filter { !excluidas.contains($0.0) }
          if restantes.isEmpty {
            throw ErrorSynology.sinConexion(UtilSynology.sanitizarMensaje(error.localizedDescription))
          }
          reevaluar = true
          continue
        }
        if UtilSynology.esErrorRed(error) {
          // Corte ambiguo tras iniciar envío: NO reenviar create a ciegas; reconciliar vía `list`.
          rutaSucia = true
          sid = nil
          let hayAlterna = config.rutasCandidatas().contains { $0.0 != seleccion.ruta }
          let excluirReconciliacion: Set<RutaNAS> = hayAlterna ? [seleccion.ruta] : []
          var tareasLista = try? await listarTareas(
            config: config, contrasena: contrasena, forzarRuta: true,
            excluyendo: excluirReconciliacion)
          if tareasLista == nil && !excluirReconciliacion.isEmpty {
            tareasLista = try? await listarTareas(
              config: config, contrasena: contrasena, forzarRuta: true)
          }
          if let tareas = tareasLista,
            tareas.contains(where: { origen.coincideCon($0) }),
            let rutaActual = rutaActiva
          {
            return .confirmadaTrasReconciliacion(ruta: rutaActual)
          }
          throw ErrorSynology.altaAmbigua
        }
        throw error
      }
    }
  }

  private func enviarCreate(
    origen: OrigenDescarga,
    destino: String?,
    base: URL,
    caps: CapacidadesSynology,
    sid: String
  ) async throws {
    switch origen {
    case .enlace(let uri):
      var params: [(String, String)] = [
        ("api", "SYNO.DownloadStation.Task"),
        ("version", "1"),
        ("method", "create"),
        ("uri", uri),
      ]
      if let destino { params.append(("destination", destino)) }
      _ = try await enviarFormularioAutenticado(
        base: base, path: caps.taskPath, sid: sid,
        parametros: params, timeout: 15, metodoNombre: "create")

    case .archivoTorrent(let nombre, let datos):
      if caps.soportaSubidaTorrentV2, let path2 = caps.task2Path {
        var campos: [(String, String)] = [
          ("api", "SYNO.DownloadStation2.Task"),
          ("version", "2"),
          ("method", "create"),
          ("type", UtilSynology.citarJSON("file")),
          ("create_list", "false"),
          ("file", "[\"torrent\"]"),
          ("_sid", sid),
        ]
        if let destino {
          campos.append(("destination", UtilSynology.citarJSON(destino)))
        }
        let multipart = UtilSynology.construirMultipart(
          campos: campos,
          archivoCampo: "torrent",
          nombreArchivo: nombre,
          tipoMIME: "application/x-bittorrent",
          datosArchivo: datos)
        try await enviarMultipart(
          base: base, path: path2, sid: sid,
          body: multipart.body, contentType: multipart.contentType, metodoNombre: "create")
      } else {
        var campos: [(String, String)] = [
          ("api", "SYNO.DownloadStation.Task"),
          ("version", "1"),
          ("method", "create"),
          ("_sid", sid),
        ]
        if let destino { campos.append(("destination", destino)) }
        let multipart = UtilSynology.construirMultipart(
          campos: campos,
          archivoCampo: "file",
          nombreArchivo: nombre,
          tipoMIME: "application/x-bittorrent",
          datosArchivo: datos)
        try await enviarMultipart(
          base: base, path: caps.taskPath, sid: sid,
          body: multipart.body, contentType: multipart.contentType, metodoNombre: "create")
      }
    }
  }

  private func enviarMultipart(
    base: URL,
    path: String,
    sid: String,
    body: Data,
    contentType: String,
    metodoNombre: String
  ) async throws {
    let endpoint = construirURL(base: base, pathRelativo: path)
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.timeoutInterval = 20
    req.setValue(contentType, forHTTPHeaderField: "Content-Type")
    req.setValue("id=\(sid)", forHTTPHeaderField: "Cookie")
    req.httpBody = body
    let (data, http) = try await transporte.enviar(req)
    guard (200...299).contains(http.statusCode),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw ErrorSynology.respuestaInvalida
    }
    if (json["success"] as? Bool) == true { return }
    let codigo = (json["error"] as? [String: Any])?["code"] as? Int ?? 0
    throw mapearErrorAPI(codigo, metodo: metodoNombre)
  }

  func pausar(
    ids: [String],
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws {
    guard !ids.isEmpty else { return }
    _ = try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      try await self.enviarFormularioAutenticado(
        base: base, path: caps.taskPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation.Task"),
          ("version", "1"),
          ("method", "pause"),
          ("id", ids.joined(separator: ",")),
        ],
        metodoNombre: "pause")
    }
  }

  func reanudar(
    ids: [String],
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws {
    guard !ids.isEmpty else { return }
    _ = try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      try await self.enviarFormularioAutenticado(
        base: base, path: caps.taskPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation.Task"),
          ("version", "1"),
          ("method", "resume"),
          ("id", ids.joined(separator: ",")),
        ],
        metodoNombre: "resume")
    }
  }

  /// Quita la tarea de la cola de Download Station con `force_complete=false`, sin borrar archivos en disco.
  func cancelarSinBorrarArchivos(
    ids: [String],
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws {
    guard !ids.isEmpty else { return }
    _ = try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      try await self.enviarFormularioAutenticado(
        base: base, path: caps.taskPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation.Task"),
          ("version", "1"),
          ("method", "delete"),
          ("id", ids.joined(separator: ",")),
          ("force_complete", "false"),
        ],
        metodoNombre: "delete")
    }
  }

  func obtenerConfigServidor(
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws -> ConfigServidorDS {
    try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      guard let infoPath = caps.infoPath, caps.soportaConfigServidor else {
        throw ErrorSynology.noSoportado(
          tr("Este NAS no expone la configuración global de Download Station."))
      }
      let json = try await self.enviarFormularioAutenticado(
        base: base, path: infoPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation.Info"),
          ("version", String(caps.infoVersion ?? 1)),
          ("method", "getconfig"),
        ],
        metodoNombre: "getconfig")
      let d = json["data"] as? [String: Any] ?? [:]
      return ConfigServidorDS(
        maxDescargaBTKB: (d["bt_max_download"] as? NSNumber)?.intValue ?? 0,
        maxSubidaBTKB: (d["bt_max_upload"] as? NSNumber)?.intValue ?? 0,
        destinoPorDefecto: (d["default_destination"] as? String) ?? "")
    }
  }

  func guardarConfigServidor(
    maxDescargaBTKB: Int,
    maxSubidaBTKB: Int,
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws {
    let down = max(0, maxDescargaBTKB)
    let up = max(0, maxSubidaBTKB)
    _ = try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      guard let infoPath = caps.infoPath, caps.soportaConfigServidor else {
        throw ErrorSynology.noSoportado(
          tr("Este NAS no admite cambiar límites globales desde la API."))
      }
      _ = try await self.enviarFormularioAutenticado(
        base: base, path: infoPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation.Info"),
          ("version", String(caps.infoVersion ?? 1)),
          ("method", "setserverconfig"),
          ("bt_max_download", String(down)),
          ("bt_max_upload", String(up)),
        ],
        metodoNombre: "setserverconfig")
    }
  }

  func obtenerLimitesSeeding(
    taskID: String,
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws -> LimitesSeedingTarea {
    try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      guard let btPath = caps.btConfigPath, caps.soportaLimitesSeedingPorTarea else {
        throw ErrorSynology.noSoportado(
          tr("Este NAS no expone límites de seeding por tarea en la API."))
      }
      let json = try await self.enviarFormularioAutenticado(
        base: base, path: btPath, sid: token,
        parametros: [
          ("api", "SYNO.DownloadStation2.Task.BT"),
          ("version", String(caps.btConfigVersion ?? 1)),
          ("method", "get"),
          ("task_id", taskID),
        ],
        metodoNombre: "bt.get")
      let d = json["data"] as? [String: Any] ?? [:]
      let ratio = (d["seeding_ratio"] as? NSNumber)?.intValue ?? 100
      let tiempo = (d["seeding_interval"] as? NSNumber)?.intValue ?? -1
      let subida = (d["max_upload_rate"] as? NSNumber)?.intValue
      return LimitesSeedingTarea(
        ratioPorcentaje: max(0, ratio),
        tiempoMinutos: max(-1, tiempo),
        maxSubidaKB: subida.map { max(0, $0) })
    }
  }

  func guardarLimitesSeeding(
    taskID: String,
    limites: LimitesSeedingTarea,
    config: ConfiguracionSynology,
    contrasena: () -> String?
  ) async throws {
    _ = try await ejecutarIdempotente(config: config, contrasena: contrasena) { base, caps, token in
      guard let btPath = caps.btConfigPath, caps.soportaLimitesSeedingPorTarea else {
        throw ErrorSynology.noSoportado(
          tr("Este NAS no admite límites de seeding por tarea en la API."))
      }
      var params: [(String, String)] = [
        ("api", "SYNO.DownloadStation2.Task.BT"),
        ("version", String(caps.btConfigVersion ?? 1)),
        ("method", "set"),
        ("task_id", taskID),
        ("seeding_ratio", String(max(0, limites.ratioPorcentaje))),
        ("seeding_interval", String(max(-1, limites.tiempoMinutos))),
      ]
      if let subida = limites.maxSubidaKB {
        params.append(("max_upload_rate", String(max(0, subida))))
      }
      _ = try await self.enviarFormularioAutenticado(
        base: base, path: btPath, sid: token,
        parametros: params, metodoNombre: "bt.set")
    }
  }
}

/// Controlador principal de estado para la UI de Download Station.
final class GestorSynology: ObservableObject {
  static let compartido = GestorSynology()

  let defaults: UserDefaults
  private let almacen: AlmacenSecretos
  let cliente: ClienteSynology
  private let monitorRed: MonitorRedSynology
  private var contrasenaEnMemoria: String?
  private var relojSondeo: Timer?
  private var sondeoActivo = false

  @Published var config: ConfiguracionSynology
  @Published var rutaActiva: RutaNAS?
  @Published var capacidades: CapacidadesSynology?
  @Published var tareas = [TareaDescargaNAS]()
  @Published var configServidor: ConfigServidorDS?
  @Published var conectado = false
  @Published var cargando = false
  @Published var necesitaOTP = false
  @Published var ultimoError: String?
  @Published var aviso: String?
  @Published var tieneContrasenaDisponible = false

  init(
    defaults: UserDefaults = .standard,
    almacen: AlmacenSecretos = LlaveroSynology(),
    transporte: TransporteHTTP = TransporteURLSession(),
    monitorRed: MonitorRedSynology = MonitorNWPath()
  ) {
    self.defaults = defaults
    self.almacen = almacen
    self.cliente = ClienteSynology(transporte: transporte)
    self.monitorRed = monitorRed
    let leida = ConfiguracionSynology.leer(defaults)
    self.config = leida
    self.tieneContrasenaDisponible = Self.hayContrasena(config: leida, enMemoria: nil, almacen: almacen)
    self.monitorRed.alCambiarRed = { [weak self] in
      guard let self else { return }
      Task { @MainActor in
        await self.manejarCambioDeRed()
      }
    }
  }

  private static func hayContrasena(
    config: ConfiguracionSynology, enMemoria: String?, almacen: AlmacenSecretos
  ) -> Bool {
    if let m = enMemoria, !m.isEmpty { return true }
    if config.guardarEnLlavero, let s = almacen.leer(cuenta: config.claveLlavero), !s.isEmpty {
      return true
    }
    return false
  }

  private func obtenerContrasena() -> String? {
    if let m = contrasenaEnMemoria, !m.isEmpty { return m }
    if config.guardarEnLlavero {
      return almacen.leer(cuenta: config.claveLlavero)
    }
    return nil
  }

  var descargasActivas: Int {
    tareas.filter { $0.estado.activa }.count
  }

  var progresoGlobal: Double {
    let enCurso = tareas.filter { $0.estado == .downloading || $0.estado == .hashChecking }
    guard !enCurso.isEmpty else { return 0 }
    return enCurso.reduce(0.0) { $0 + $1.progreso } / Double(enCurso.count)
  }

  func iniciarObservacion() {
    monitorRed.iniciar()
    sondeoActivo = true
    programarSondeo()
  }

  func detenerObservacion() {
    sondeoActivo = false
    relojSondeo?.invalidate()
    relojSondeo = nil
    monitorRed.detener()
  }

  private func programarSondeo() {
    relojSondeo?.invalidate()
    guard sondeoActivo, conectado else { return }
    let intervalo: TimeInterval = descargasActivas > 0 ? 3.5 : 10
    relojSondeo = Timer.scheduledTimer(withTimeInterval: intervalo, repeats: false) { [weak self] _ in
      guard let self else { return }
      Task { @MainActor in
        await self.refrescar(silencioso: true)
        self.programarSondeo()
      }
    }
  }

  func cerrarSesionEfimera() {
    detenerObservacion()
    contrasenaEnMemoria = nil
    tieneContrasenaDisponible = Self.hayContrasena(config: config, enMemoria: nil, almacen: almacen)
    Task { await cliente.cerrarSesion() }
  }

  func guardarConfiguracion(
    _ nueva: ConfiguracionSynology,
    contrasenaNueva: String? = nil
  ) throws {
    if let err = nueva.validarConfiguracion() {
      ultimoError = err.localizedDescription
      throw err
    }
    let claveAnterior = config.claveLlavero
    let claveNueva = nueva.claveLlavero
    if claveAnterior != claveNueva {
      guard contrasenaNueva?.isEmpty == false
        || Self.hayContrasena(config: nueva, enMemoria: nil, almacen: almacen)
      else {
        ultimoError = ErrorSynology.sinCredenciales.localizedDescription
        throw ErrorSynology.sinCredenciales
      }
    }
    var temporal = claveAnterior == claveNueva ? contrasenaEnMemoria : nil
    if !nueva.guardarEnLlavero {
      if claveAnterior == claveNueva && contrasenaNueva?.isEmpty != false {
        temporal = obtenerContrasena()
      }
      do { try almacen.borrar(cuenta: claveNueva) } catch {
        ultimoError = tr("No se pudo quitar la contraseña del Llavero.")
        aviso = nil
        throw error
      }
    }
    if claveAnterior != claveNueva {
      conectado = false
      tareas = []
      configServidor = nil
    }
    contrasenaEnMemoria = temporal
    if let clave = contrasenaNueva, !clave.isEmpty { contrasenaEnMemoria = clave }
    config = nueva
    config.guardar(defaults)
    ultimoError = nil
    necesitaOTP = false
    tieneContrasenaDisponible = Self.hayContrasena(
      config: config, enMemoria: contrasenaEnMemoria, almacen: almacen)
    Task { await cliente.reiniciarEstado() }
  }

  func borrarContrasenaLlavero() {
    do { try almacen.borrar(cuenta: config.claveLlavero) } catch {
      aviso = nil
      ultimoError = tr("No se pudo quitar la contraseña del Llavero.")
      return
    }
    ultimoError = nil
    contrasenaEnMemoria = nil
    tieneContrasenaDisponible = false
    aviso = tr("Se quitó la contraseña guardada del Llavero.")
  }

  @MainActor
  @discardableResult
  func conectar(contrasenaTemporal: String? = nil, otp: String? = nil) async -> Bool {
    if let contrasenaTemporal, !contrasenaTemporal.isEmpty {
      contrasenaEnMemoria = contrasenaTemporal
      tieneContrasenaDisponible = true
    }
    cargando = true
    ultimoError = nil
    aviso = nil
    defer { cargando = false }

    let clave = obtenerContrasena()
    do {
      let solicitada = config
      let temporal = contrasenaEnMemoria
      let res = try await cliente.conectar(
        config: config, contrasena: { clave }, otp: otp, forzarRuta: true,
        validarClave: temporal != nil)
      guard solicitada == config, temporal == contrasenaEnMemoria else { return false }
      var falloGuardado = false
      if config.guardarEnLlavero, let temporal, !temporal.isEmpty {
        do {
          try almacen.guardar(temporal, cuenta: config.claveLlavero)
          contrasenaEnMemoria = nil
        } catch {
          falloGuardado = true
        }
      }
      rutaActiva = res.ruta
      capacidades = res.capacidades
      conectado = true
      necesitaOTP = false
      tieneContrasenaDisponible = Self.hayContrasena(
        config: config, enMemoria: contrasenaEnMemoria, almacen: almacen)
      await cargarDatosConectado(forzarRuta: false)
      if falloGuardado, solicitada == config {
        ultimoError = tr("No se pudo guardar la contraseña en el Llavero.")
      }
      programarSondeo()
      return true
    } catch let err as ErrorSynology {
      conectado = false
      if err == .requiereOTP || err == .otpInvalido { necesitaOTP = true }
      ultimoError = UtilSynology.sanitizarMensaje(
        err.localizedDescription, secretos: [clave, otp].compactMap { $0 })
      return false
    } catch {
      conectado = false
      ultimoError = UtilSynology.sanitizarMensaje(
        error.localizedDescription, secretos: [clave, otp].compactMap { $0 })
      return false
    }
  }

  @MainActor
  func desconectar() async {
    relojSondeo?.invalidate()
    relojSondeo = nil
    await cliente.cerrarSesion()
    contrasenaEnMemoria = nil
    conectado = false
    rutaActiva = nil
    capacidades = nil
    tareas = []
    configServidor = nil
    necesitaOTP = false
    ultimoError = nil
    aviso = nil
    tieneContrasenaDisponible = Self.hayContrasena(config: config, enMemoria: nil, almacen: almacen)
  }

  @MainActor
  func manejarCambioDeRed() async {
    await cliente.marcarCambioDeRed()
    guard conectado else { return }
    let previa = rutaActiva
    await refrescar(forzarRuta: true, silencioso: true)
    if let actual = rutaActiva, let previa, actual != previa {
      aviso = tr("Se cambió automáticamente a %@.", actual.titulo)
    }
  }

  @MainActor
  func refrescar(forzarRuta: Bool = false, silencioso: Bool = false) async {
    guard config.estaConfigurada else { return }
    if !silencioso { cargando = true }
    defer { if !silencioso { cargando = false } }
    await cargarDatosConectado(forzarRuta: forzarRuta)
  }

  @MainActor
  private func cargarDatosConectado(forzarRuta: Bool) async {
    let clave = obtenerContrasena()
    let rutaPrevia = rutaActiva
    do {
      let lista = try await cliente.listarTareas(
        config: config, contrasena: { clave }, forzarRuta: forzarRuta)
      let estado = await cliente.estadoActual()
      tareas = lista
      rutaActiva = estado.ruta
      capacidades = estado.capacidades
      conectado = true
      necesitaOTP = false
      ultimoError = nil
      if let actual = estado.ruta, let rutaPrevia, actual != rutaPrevia {
        aviso = tr("Se cambió automáticamente a %@.", actual.titulo)
      }
      if estado.capacidades?.soportaConfigServidor == true {
        if let srv = try? await cliente.obtenerConfigServidor(config: config, contrasena: { clave }) {
          configServidor = srv
        }
      } else {
        configServidor = nil
      }
    } catch let err as ErrorSynology {
      if err == .requiereOTP { necesitaOTP = true }
      ultimoError = UtilSynology.sanitizarMensaje(err.localizedDescription, secretos: [clave].compactMap { $0 })
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
    }
  }

  @MainActor
  @discardableResult
  func agregarEnlace(_ texto: String, destino: String? = nil) async -> Bool {
    switch OrigenDescarga.desdeTexto(texto) {
    case .failure(let err):
      ultimoError = err.localizedDescription
      return false
    case .success(let origen):
      return await enviarAlta(origen: origen, destino: destino)
    }
  }

  @MainActor
  @discardableResult
  func agregarArchivoTorrent(_ url: URL, destino: String? = nil) async -> Bool {
    switch OrigenDescarga.desdeArchivo(url) {
    case .failure(let err):
      ultimoError = err.localizedDescription
      return false
    case .success(let origen):
      return await enviarAlta(origen: origen, destino: destino)
    }
  }

  @MainActor
  private func enviarAlta(origen: OrigenDescarga, destino: String?) async -> Bool {
    cargando = true
    ultimoError = nil
    aviso = nil
    defer { cargando = false }

    let destinoEfectivo = (destino?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
      ? destino : (config.destinoPorDefecto.isEmpty ? nil : config.destinoPorDefecto)
    let clave = obtenerContrasena()
    do {
      let resultado = try await cliente.crearTarea(
        origen: origen, destino: destinoEfectivo, config: config, contrasena: { clave })
      switch resultado {
      case .creada(let ruta):
        rutaActiva = ruta
        aviso = tr("Descarga añadida a Download Station.")
      case .confirmadaTrasReconciliacion(let ruta):
        rutaActiva = ruta
        aviso = tr("La descarga ya figuraba en el NAS tras cambiar de red y no se duplicó.")
      }
      await cargarDatosConectado(forzarRuta: false)
      programarSondeo()
      return true
    } catch let err as ErrorSynology {
      if err == .altaAmbigua {
        await cargarDatosConectado(forzarRuta: true)
      }
      ultimoError = UtilSynology.sanitizarMensaje(err.localizedDescription, secretos: [clave].compactMap { $0 })
      return false
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
      return false
    }
  }

  @MainActor
  func pausar(_ tarea: TareaDescargaNAS) async {
    let clave = obtenerContrasena()
    ultimoError = nil
    do {
      try await cliente.pausar(ids: [tarea.id], config: config, contrasena: { clave })
      await cargarDatosConectado(forzarRuta: false)
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
    }
  }

  @MainActor
  func reanudar(_ tarea: TareaDescargaNAS) async {
    let clave = obtenerContrasena()
    ultimoError = nil
    do {
      try await cliente.reanudar(ids: [tarea.id], config: config, contrasena: { clave })
      await cargarDatosConectado(forzarRuta: false)
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
    }
  }

  @MainActor
  func cancelarSinBorrarArchivos(_ tarea: TareaDescargaNAS) async {
    let clave = obtenerContrasena()
    ultimoError = nil
    do {
      try await cliente.cancelarSinBorrarArchivos(
        ids: [tarea.id], config: config, contrasena: { clave })
      aviso = tr("Se quitó la tarea de la cola sin borrar los archivos.")
      await cargarDatosConectado(forzarRuta: false)
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
    }
  }

  @MainActor
  func obtenerLimitesSeeding(para tarea: TareaDescargaNAS) async -> LimitesSeedingTarea? {
    let clave = obtenerContrasena()
    do {
      return try await cliente.obtenerLimitesSeeding(
        taskID: tarea.id, config: config, contrasena: { clave })
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
      return nil
    }
  }

  @MainActor
  @discardableResult
  func guardarLimitesSeeding(para tarea: TareaDescargaNAS, limites: LimitesSeedingTarea) async -> Bool {
    let clave = obtenerContrasena()
    ultimoError = nil
    do {
      try await cliente.guardarLimitesSeeding(
        taskID: tarea.id, limites: limites, config: config, contrasena: { clave })
      aviso = tr("Límites de seeding actualizados.")
      return true
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
      return false
    }
  }

  @MainActor
  @discardableResult
  func guardarLimitesGlobales(maxDescargaBTKB: Int, maxSubidaBTKB: Int) async -> Bool {
    let clave = obtenerContrasena()
    ultimoError = nil
    do {
      try await cliente.guardarConfigServidor(
        maxDescargaBTKB: maxDescargaBTKB, maxSubidaBTKB: maxSubidaBTKB,
        config: config, contrasena: { clave })
      configServidor = ConfigServidorDS(
        maxDescargaBTKB: max(0, maxDescargaBTKB),
        maxSubidaBTKB: max(0, maxSubidaBTKB),
        destinoPorDefecto: configServidor?.destinoPorDefecto ?? config.destinoPorDefecto)
      aviso = tr("Límites globales de BitTorrent actualizados.")
      return true
    } catch {
      ultimoError = UtilSynology.sanitizarMensaje(error.localizedDescription, secretos: [clave].compactMap { $0 })
      return false
    }
  }

  func carpetaDisponible(
    para tarea: TareaDescargaNAS,
    volumenesRed: [Ubicacion],
    existeEnDisco: (URL) -> Bool = { u in
      var esDir: ObjCBool = false
      return FileManager.default.fileExists(atPath: u.path, isDirectory: &esDir) && esDir.boolValue
    }
  ) -> URL? {
    UtilSynology.resolverCarpetaLocal(
      destinoNAS: tarea.destino ?? (config.destinoPorDefecto.isEmpty ? nil : config.destinoPorDefecto),
      carpetaLocalBase: config.carpetaLocalBase,
      volumenesRed: volumenesRed,
      existeEnDisco: existeEnDisco)
  }
}
