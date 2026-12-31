// SPDX-License-Identifier: MIT
import AppKit
import Foundation

private final class AlmacenSecretosMemoria: AlmacenSecretos {
  var datos = [String: String]()
  func leer(cuenta: String) -> String? { datos[cuenta] }
  var falla = false
  func guardar(_ secreto: String, cuenta: String) throws {
    if falla { throw CocoaError(.fileWriteNoPermission) }
    datos[cuenta] = secreto
  }
  func borrar(cuenta: String) throws {
    if falla { throw CocoaError(.fileWriteNoPermission) }
    datos.removeValue(forKey: cuenta)
  }
}

private final class MonitorRedDoble: MonitorRedSynology {
  var alCambiarRed: (() -> Void)?
  var iniciado = false
  func iniciar() { iniciado = true }
  func detener() { iniciado = false }
  func simularCambio() { alCambiarRed?() }
}

private struct RegistroSolicitud: Sendable {
  let url: URL
  let metodo: String
  let headers: [String: String]
  let cuerpoTexto: String
  let parametros: [String: String]
}

private final class TransporteDobleSynology: TransporteHTTP, @unchecked Sendable {
  private let candado = NSLock()
  var manejador: (RegistroSolicitud) throws -> (Data, Int)
  var retrasoNanosegundos: UInt64 = 0
  private(set) var solicitudes = [RegistroSolicitud]()

  init(manejador: @escaping (RegistroSolicitud) throws -> (Data, Int)) {
    self.manejador = manejador
  }

  func enviar(_ solicitud: URLRequest) async throws -> (Data, HTTPURLResponse) {
    if retrasoNanosegundos > 0 {
      try await Task.sleep(nanoseconds: retrasoNanosegundos)
    }
    let url = solicitud.url!
    let cuerpo = solicitud.httpBody ?? Data()
    let texto = String(data: cuerpo, encoding: .utf8) ?? ""
    var params = [String: String]()
    let ct = solicitud.value(forHTTPHeaderField: "Content-Type") ?? ""
    if ct.contains("application/x-www-form-urlencoded") {
      for par in texto.split(separator: "&") {
        let partes = par.split(separator: "=", maxSplits: 1)
        if partes.count == 2 {
          let k = String(partes[0]).removingPercentEncoding ?? String(partes[0])
          let v = String(partes[1]).removingPercentEncoding ?? String(partes[1])
          params[k] = v
        }
      }
    }
    let registro = RegistroSolicitud(
      url: url,
      metodo: solicitud.httpMethod ?? "GET",
      headers: solicitud.allHTTPHeaderFields ?? [:],
      cuerpoTexto: texto,
      parametros: params)

    let respuesta: (Data, Int) = try {
      candado.lock()
      solicitudes.append(registro)
      let fn = manejador
      candado.unlock()
      return try fn(registro)
    }()

    let http = HTTPURLResponse(
      url: url, statusCode: respuesta.1, httpVersion: "HTTP/1.1", headerFields: nil)!
    return (respuesta.0, http)
  }

  func historial() -> [RegistroSolicitud] {
    candado.lock()
    defer { candado.unlock() }
    return solicitudes
  }

  func limpiarHistorial() {
    candado.lock()
    solicitudes.removeAll()
    candado.unlock()
  }
}

private func jsonDatos(_ obj: Any) -> Data {
  (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
}

private func esperarAsync<T>(_ operacion: @escaping () async throws -> T) throws -> T {
  var resultado: Result<T, Error>?
  let sem = DispatchSemaphore(value: 0)
  Task {
    do {
      resultado = .success(try await operacion())
    } catch {
      resultado = .failure(error)
    }
    sem.signal()
  }
  let limite = Date().addingTimeInterval(10)
  while sem.wait(timeout: .now() + 0.01) != .success {
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    if Date() >= limite {
      Pruebas.verificar(false, "Tiempo agotado esperando operación asíncrona de Synology")
    }
  }
  return try resultado!.get()
}

private func esperarMainAsync(_ operacion: @escaping @MainActor () async -> Void) {
  let sem = DispatchSemaphore(value: 0)
  Task { @MainActor in
    await operacion()
    sem.signal()
  }
  let limite = Date().addingTimeInterval(10)
  while sem.wait(timeout: .now() + 0.01) != .success {
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    if Date() >= limite {
      Pruebas.verificar(false, "Tiempo agotado esperando tarea MainActor de Synology")
    }
  }
}

extension Pruebas {
  static func probarSynology() throws {
    let nombreSuite = suite + ".synology"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }

    let hostLocal = "nas-ficticio.local"
    let hostTailscale = "nas-ficticio.tailnet.ts.net"
    let urlLocal = "https://\(hostLocal):5001"
    let urlTailscale = "https://\(hostTailscale):5001"
    let claveFicticia = "Clav3_Ficticia&=%+2026"
    let otpFicticio = "654321"

    // 1. Validación de URLs, destinos y cero secretos en preferencias.
    verificar(
      (try? ConfiguracionSynology.validarURL("http://nas.local:5000").get()) == nil,
      "Impide enviar credenciales del NAS por HTTP")
    verificar(
      (try? ConfiguracionSynology.validarURL("https://\(hostLocal):5001/").get().absoluteString)
        == urlLocal,
      "Valida y normaliza URL HTTPS del NAS")
    verificar(
      ConfiguracionSynology.validarURL("https://usuario:secreto@\(hostLocal):5001")
        == .failure(.credencialesEnURL),
      "Rechaza URLs con credenciales incrustadas")
    verificar(
      ConfiguracionSynology.validarURL("ftp://\(hostLocal)")
        == .failure(.urlInvalida("ftp://\(hostLocal)")),
      "Rechaza FTP como dirección del NAS")
    verificar(
      (try? ConfiguracionSynology.normalizarDestino("/descargas//peliculas/").get())
        == "descargas/peliculas",
      "Normaliza carpeta destino del NAS")
    if case .failure = ConfiguracionSynology.normalizarDestino("descargas/../secreto") {
      verificar(true, "Rechaza recorrido de carpetas con «..» en destino")
    } else {
      verificar(false, "Debió rechazar «..» en destino")
    }

    let cfgBase = ConfiguracionSynology(
      nombre: "NAS Prueba",
      rutaLocal: urlLocal,
      rutaTailscale: urlTailscale,
      usuario: "usuario_demo",
      destinoPorDefecto: "descargas/isos",
      carpetaLocalBase: "",
      preferenciaRuta: .automatica,
      guardarEnLlavero: true)

    // 2. Estado simulado de un único NAS accesible por dos rutas (LAN y Tailscale).
    final class EstadoNASDoble: @unchecked Sendable {
      let candado = NSLock()
      var localActiva = true
      var tailscaleActiva = true
      var localErrorTLS = false
      var tailscaleErrorTLS = false
      var exigirOTP = false
      var soportarDS2 = true
      var soportarBTConfig = true
      var expirarProximoSID = false
      var falloCreateLocal: Int? = nil
      var createLocalAplicaAntesDeCortar = false
      var sidActual = "sid_demo_001"
      var contadorSID = 1
      var createsRecibidos = 0
      var ultimaPausa: String?
      var ultimaReanudacion: String?
      var ultimoDelete: (id: String, forceComplete: String?)?
      var configServidor = ConfigServidorDS(
        maxDescargaBTKB: 5000, maxSubidaBTKB: 250, destinoPorDefecto: "descargas")
      var limitesBT = [
        "dbid_1": LimitesSeedingTarea(ratioPorcentaje: 150, tiempoMinutos: 120, maxSubidaKB: 100)
      ]
      var tareas: [[String: Any]] = [
        [
          "id": "dbid_1",
          "type": "bt",
          "title": "linux-demo-24.04.iso",
          "size": 1_000_000_000,
          "status": "downloading",
          "additional": [
            "detail": [
              "destination": "descargas/isos",
              "uri": "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=linux-demo",
              "create_time": 1_700_000_000,
              "connected_seeders": 5,
              "total_peers": 12,
            ],
            "transfer": [
              "size_downloaded": 400_000_000,
              "size_uploaded": 50_000_000,
              "speed_download": 10_000_000,
              "speed_upload": 500_000,
            ],
          ],
        ],
        [
          "id": "dbid_2",
          "type": "http",
          "title": "archivo-completo.zip",
          "size": 200_000_000,
          "status": "finished",
          "additional": [
            "detail": [
              "destination": "descargas/archivos",
              "uri": "https://ejemplo.invalid/archivo-completo.zip",
            ],
            "transfer": [
              "size_downloaded": 200_000_000,
              "size_uploaded": 0,
              "speed_download": 0,
              "speed_upload": 0,
            ],
          ],
        ],
      ]
    }

    let estado = EstadoNASDoble()
    let transporte = TransporteDobleSynology { req in
      estado.candado.lock()
      defer { estado.candado.unlock() }

      let host = req.url.host ?? ""
      let esLocal = host == hostLocal
      let esTS = host == hostTailscale

      if esLocal && estado.localErrorTLS {
        throw NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted)
      }
      if esTS && estado.tailscaleErrorTLS {
        throw NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted)
      }
      if esLocal && !estado.localActiva {
        throw NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)
      }
      if esTS && !estado.tailscaleActiva {
        throw NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)
      }

      // Multipart (subida de .torrent)
      if (req.headers["Content-Type"] ?? "").hasPrefix("multipart/form-data") {
        let cookieOK = req.headers["Cookie"] == "id=\(estado.sidActual)"
        guard cookieOK else {
          return (jsonDatos(["success": false, "error": ["code": 119]]), 200)
        }
        estado.createsRecibidos += 1
        let nombre =
          req.cuerpoTexto.contains("demo-v2.torrent") ? "demo-v2" : "demo-v1"
        estado.tareas.append([
          "id": "dbid_tor_\(estado.createsRecibidos)",
          "type": "bt",
          "title": nombre,
          "size": 50_000_000,
          "status": "waiting",
          "additional": [
            "detail": ["destination": "descargas/isos"],
            "transfer": [
              "size_downloaded": 0, "size_uploaded": 0, "speed_download": 0, "speed_upload": 0,
            ],
          ],
        ])
        return (jsonDatos(["success": true, "data": [:]]), 200)
      }

      let api = req.parametros["api"] ?? ""
      let metodo = req.parametros["method"] ?? ""

      if api == "SYNO.API.Info" {
        var apis: [String: Any] = [
          "SYNO.API.Auth": ["path": "auth.cgi", "minVersion": 1, "maxVersion": 6],
          "SYNO.DownloadStation.Task": [
            "path": "DownloadStation/task.cgi", "minVersion": 1, "maxVersion": 3,
          ],
          "SYNO.DownloadStation.Info": [
            "path": "DownloadStation/info.cgi", "minVersion": 1, "maxVersion": 2,
          ],
        ]
        if estado.soportarDS2 {
          apis["SYNO.DownloadStation2.Task"] = [
            "path": "entry.cgi", "minVersion": 1, "maxVersion": 2,
          ]
        }
        if estado.soportarBTConfig {
          apis["SYNO.DownloadStation2.Task.BT"] = [
            "path": "entry.cgi", "minVersion": 1, "maxVersion": 2,
          ]
        }
        return (jsonDatos(["success": true, "data": apis]), 200)
      }

      if api == "SYNO.API.Auth" && metodo == "login" {
        guard req.parametros["account"] == "usuario_demo",
          req.parametros["passwd"] == claveFicticia
        else {
          return (jsonDatos(["success": false, "error": ["code": 400]]), 200)
        }
        if estado.exigirOTP {
          let otp = req.parametros["otp_code"] ?? ""
          if otp.isEmpty {
            return (jsonDatos(["success": false, "error": ["code": 403]]), 200)
          }
          if otp != otpFicticio {
            return (jsonDatos(["success": false, "error": ["code": 404]]), 200)
          }
        }
        estado.contadorSID += 1
        estado.sidActual = "sid_demo_\(estado.contadorSID)"
        return (jsonDatos(["success": true, "data": ["sid": estado.sidActual]]), 200)
      }

      if api == "SYNO.API.Auth" && metodo == "logout" {
        return (jsonDatos(["success": true]), 200)
      }

      // A partir de aquí se requiere sesión válida.
      if estado.expirarProximoSID {
        estado.expirarProximoSID = false
        return (jsonDatos(["success": false, "error": ["code": 119]]), 200)
      }
      guard req.parametros["_sid"] == estado.sidActual,
        req.headers["Cookie"] == "id=\(estado.sidActual)"
      else {
        return (jsonDatos(["success": false, "error": ["code": 119]]), 200)
      }

      if api == "SYNO.DownloadStation.Task" {
        switch metodo {
        case "list":
          return (
            jsonDatos([
              "success": true,
              "data": ["total": estado.tareas.count, "offset": 0, "tasks": estado.tareas],
            ]), 200)
        case "create":
          if esLocal, let codigo = estado.falloCreateLocal {
            estado.falloCreateLocal = nil
            if estado.createLocalAplicaAntesDeCortar {
              estado.createLocalAplicaAntesDeCortar = false
              estado.createsRecibidos += 1
              let uri = req.parametros["uri"] ?? ""
              estado.tareas.append([
                "id": "dbid_amb_\(estado.createsRecibidos)",
                "type": uri.hasPrefix("magnet:") ? "bt" : "https",
                "title": "tarea-ambigua",
                "size": 100_000,
                "status": "waiting",
                "additional": [
                  "detail": [
                    "destination": req.parametros["destination"] ?? "descargas",
                    "uri": uri,
                  ],
                  "transfer": [
                    "size_downloaded": 0, "size_uploaded": 0, "speed_download": 0, "speed_upload": 0,
                  ],
                ],
              ])
            }
            throw NSError(domain: NSURLErrorDomain, code: codigo)
          }
          estado.createsRecibidos += 1
          let uri = req.parametros["uri"] ?? ""
          estado.tareas.append([
            "id": "dbid_new_\(estado.createsRecibidos)",
            "type": uri.hasPrefix("magnet:") ? "bt" : "https",
            "title": "nueva-\(estado.createsRecibidos)",
            "size": 100_000,
            "status": "waiting",
            "additional": [
              "detail": [
                "destination": req.parametros["destination"] ?? "descargas",
                "uri": uri,
              ],
              "transfer": [
                "size_downloaded": 0, "size_uploaded": 0, "speed_download": 0, "speed_upload": 0,
              ],
            ],
          ])
          return (jsonDatos(["success": true]), 200)
        case "pause":
          estado.ultimaPausa = req.parametros["id"]
          if let idx = estado.tareas.firstIndex(where: { ($0["id"] as? String) == estado.ultimaPausa }) {
            estado.tareas[idx]["status"] = "paused"
          }
          return (jsonDatos(["success": true]), 200)
        case "resume":
          estado.ultimaReanudacion = req.parametros["id"]
          if let idx = estado.tareas.firstIndex(where: {
            ($0["id"] as? String) == estado.ultimaReanudacion
          }) {
            estado.tareas[idx]["status"] = "downloading"
          }
          return (jsonDatos(["success": true]), 200)
        case "delete":
          let id = req.parametros["id"] ?? ""
          estado.ultimoDelete = (id, req.parametros["force_complete"])
          estado.tareas.removeAll { ($0["id"] as? String) == id }
          return (jsonDatos(["success": true]), 200)
        default:
          break
        }
      }

      if api == "SYNO.DownloadStation.Info" {
        if metodo == "getconfig" {
          return (
            jsonDatos([
              "success": true,
              "data": [
                "bt_max_download": estado.configServidor.maxDescargaBTKB,
                "bt_max_upload": estado.configServidor.maxSubidaBTKB,
                "default_destination": estado.configServidor.destinoPorDefecto,
              ],
            ]), 200)
        }
        if metodo == "setserverconfig" {
          estado.configServidor.maxDescargaBTKB = Int(req.parametros["bt_max_download"] ?? "0") ?? 0
          estado.configServidor.maxSubidaBTKB = Int(req.parametros["bt_max_upload"] ?? "0") ?? 0
          return (jsonDatos(["success": true]), 200)
        }
      }

      if api == "SYNO.DownloadStation2.Task.BT" {
        let tid = req.parametros["task_id"] ?? ""
        if metodo == "get" {
          let l = estado.limitesBT[tid] ?? LimitesSeedingTarea(
            ratioPorcentaje: 100, tiempoMinutos: -1, maxSubidaKB: 0)
          return (
            jsonDatos([
              "success": true,
              "data": [
                "seeding_ratio": l.ratioPorcentaje,
                "seeding_interval": l.tiempoMinutos,
                "max_upload_rate": l.maxSubidaKB ?? 0,
              ],
            ]), 200)
        }
        if metodo == "set" {
          let r = Int(req.parametros["seeding_ratio"] ?? "100") ?? 100
          let m = Int(req.parametros["seeding_interval"] ?? "-1") ?? -1
          let u = req.parametros["max_upload_rate"].flatMap(Int.init)
          estado.limitesBT[tid] = LimitesSeedingTarea(
            ratioPorcentaje: r, tiempoMinutos: m, maxSubidaKB: u)
          return (jsonDatos(["success": true]), 200)
        }
      }

      return (jsonDatos(["success": false, "error": ["code": 101]]), 200)
    }

    let almacen = AlmacenSecretosMemoria()
    let monitor = MonitorRedDoble()
    let gestor = GestorSynology(
      defaults: valores, almacen: almacen, transporte: transporte, monitorRed: monitor)
    let cliente = gestor.cliente

    // 3. Guardar configuración con Llavero (en memoria doble) y comprobar ausencia de secretos en UserDefaults.
    esperarMainAsync {
      try? gestor.guardarConfiguracion(cfgBase, contrasenaNueva: claveFicticia)
    }
    let crudoPrefs = valores.data(forKey: ConfiguracionSynology.llave)
      .flatMap { String(data: $0, encoding: .utf8) } ?? ""
    verificar(
      !crudoPrefs.isEmpty && !crudoPrefs.contains(claveFicticia) && !crudoPrefs.contains("sid_demo"),
      "Las preferencias guardan solo rutas y usuario, jamás contraseñas ni SID")
    verificar(almacen.datos.isEmpty, "No guarda la contraseña antes de autenticar")
    var otro = cfgBase
    otro.rutaLocal = "https://otro.local:5001"
    esperarMainAsync { try? gestor.guardarConfiguracion(otro) }
    verificar(gestor.config == cfgBase, "Cambiar de servidor requiere una contraseña nueva")

    try almacen.guardar("ficticia-del-otro", cuenta: otro.claveLlavero)
    esperarMainAsync { try? gestor.guardarConfiguracion(otro) }
    verificar(gestor.config == otro && gestor.tieneContrasenaDisponible,
      "Recupera la contraseña propia del destino ya guardado sin volver a pedirla")
    try almacen.borrar(cuenta: otro.claveLlavero)
    esperarMainAsync { try? gestor.guardarConfiguracion(cfgBase, contrasenaNueva: claveFicticia) }

    // 4. Conexión inicial en red local + autenticación por POST sin credenciales en URL + OTP 2FA.
    estado.exigirOTP = true
    var conectadoSinOTP = true
    var pideOTP = false
    esperarMainAsync {
      conectadoSinOTP = await gestor.conectar()
      pideOTP = gestor.necesitaOTP
    }
    verificar(!conectadoSinOTP && pideOTP, "Detecta requerimiento de verificación en dos pasos (403)")

    var conectadoConOTP = false
    esperarMainAsync {
      conectadoConOTP = await gestor.conectar(otp: otpFicticio)
    }
    estado.exigirOTP = false
    verificar(
      conectadoConOTP && gestor.rutaActiva == .local && gestor.tareas.count == 2,
      "Conecta por red local con 2FA y lista las tareas")

    verificar(
      almacen.leer(cuenta: cfgBase.claveLlavero) == claveFicticia,
      "La contraseña se guarda en el almacén seguro inyectado")

    let llamadasAuth = transporte.historial().filter { $0.parametros["api"] == "SYNO.API.Auth" }
    verificar(
      !llamadasAuth.isEmpty
        && llamadasAuth.allSatisfy {
          $0.metodo == "POST"
            && ($0.url.query ?? "").isEmpty
            && !$0.url.absoluteString.contains(claveFicticia)
        },
      "Las credenciales viajan solo en cuerpo POST y nunca en la URL")

    // 5. Métricas: progreso, velocidad, ETA y estado.
    let tarea1 = gestor.tareas.first { $0.id == "dbid_1" }!
    verificar(
      abs(tarea1.progreso - 0.4) < 0.001
        && tarea1.etaSegundos == 60
        && tarea1.velocidadDescargaTexto != nil
        && tarea1.velocidadSubidaTexto != nil
        && tarea1.estado == .downloading,
      "Calcula progreso (40 %), velocidades y ETA (60 s) correctamente")

    // 6. Renovación transparente de SID expirado (código 119).
    estado.expirarProximoSID = true
    esperarMainAsync { await gestor.refrescar() }
    verificar(
      gestor.conectado && gestor.ultimoError == nil && gestor.tareas.count == 2,
      "Renueva sesión expirada (119) y continúa sin error")

    // 7. Conmutación segura: cae red local -> cambia a Tailscale automáticamente.
    estado.localActiva = false
    esperarMainAsync { await gestor.refrescar() }
    verificar(
      gestor.conectado && gestor.rutaActiva == .tailscale && gestor.ultimoError == nil,
      "Conmuta automáticamente de red local a Tailscale cuando LAN no responde")

    // 8. Vuelve a casa: cambio de red (NWPathMonitor doble) -> regresa a red local.
    estado.localActiva = true
    esperarMainAsync {
      monitor.simularCambio()
      try? await Task.sleep(nanoseconds: 120_000_000)
    }
    verificar(
      gestor.rutaActiva == .local,
      "Al detectar cambio de red vuelve automáticamente a red local")

    // 9. Validación TLS estricta: nunca envía credenciales a un extremo con TLS inválido ni baja a HTTP.
    transporte.limpiarHistorial()
    estado.localErrorTLS = true
    esperarMainAsync { await gestor.refrescar(forzarRuta: true) }
    let enviosALocalConErrorTLS = transporte.historial().filter {
      $0.url.host == hostLocal && $0.parametros["api"] == "SYNO.API.Auth"
    }
    verificar(
      gestor.rutaActiva == .tailscale && enviosALocalConErrorTLS.isEmpty,
      "Con error TLS en local nunca envía credenciales allí y conmuta a Tailscale HTTPS válido")

    // Con preferencia soloLocal y TLS inválido: falla explícitamente con error TLS.
    var cfgSoloLocal = cfgBase
    cfgSoloLocal.preferenciaRuta = .soloLocal
    let errorTLS = try? esperarAsync {
      do {
        _ = try await cliente.conectar(
          config: cfgSoloLocal, contrasena: { claveFicticia }, forzarRuta: true)
        return ErrorSynology?.none
      } catch let err as ErrorSynology {
        return err
      }
    }
    verificar(errorTLS == .errorTLS(.local), "Solo local con certificado inválido falla con error TLS")
    estado.localErrorTLS = false

    // Preferencia soloTailscale: conecta siempre por Tailscale aunque LAN esté disponible.
    var cfgSoloTS = cfgBase
    cfgSoloTS.preferenciaRuta = .soloTailscale
    let resSoloTS = try esperarAsync {
      try await cliente.conectar(config: cfgSoloTS, contrasena: { claveFicticia }, forzarRuta: true)
    }
    verificar(resSoloTS.ruta == .tailscale, "Preferencia solo Tailscale usa únicamente la ruta Tailscale")

    // Saneamiento de errores: nunca filtra secretos, OTP ni SID.
    let crudoSensible = "Error passwd=\(claveFicticia)&otp_code=\(otpFicticio)&_sid=sid_demo_99 Cookie: id=sid_demo_99"
    let saneado = UtilSynology.sanitizarMensaje(crudoSensible, secretos: [claveFicticia, otpFicticio])
    verificar(
      !saneado.contains(claveFicticia) && !saneado.contains(otpFicticio) && !saneado.contains("sid_demo_99"),
      "Sanitiza mensajes de error sin filtrar contraseñas, OTP ni SID")

    // 10. Altas HTTP(S), magnet y .torrent (DS2 v2 y fallback DS1 v1) sin duplicados.
    esperarMainAsync { await gestor.refrescar(forzarRuta: true) }
    verificar(gestor.rutaActiva == .local, "Vuelve a red local tras restablecer TLS")

    let antesCreates = estado.createsRecibidos
    var okHTTP = false
    var okMagnet = false
    esperarMainAsync {
      okHTTP = await gestor.agregarEnlace(
        "https://ejemplo.invalid/paquete.tar.gz", destino: "/descargas/linux/")
      okMagnet = await gestor.agregarEnlace(
        "magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa&dn=distro",
        destino: "descargas/torrents")
    }
    verificar(
      okHTTP && okMagnet && estado.createsRecibidos == antesCreates + 2,
      "Añade descargas HTTP(S) y magnet con carpeta destino")

    // Subida de archivo .torrent (DS2 v2 y fallback DS1 v1).
    let dirTemp = raiz.appendingPathComponent("synology-temp", isDirectory: true)
    try fm.createDirectory(at: dirTemp, withIntermediateDirectories: true)
    let torrentV2 = dirTemp.appendingPathComponent("demo-v2.torrent")
    try Data("d8:announce18:http://tracker/ann4:infod4:name7:demo-v2ee".utf8).write(to: torrentV2)
    let torrentInvalido = dirTemp.appendingPathComponent("malo.torrent")
    try Data("no-es-bencode".utf8).write(to: torrentInvalido)

    var okTorV2 = false
    var falloInvalido = false
    esperarMainAsync {
      okTorV2 = await gestor.agregarArchivoTorrent(torrentV2, destino: "descargas/isos")
      falloInvalido = !(await gestor.agregarArchivoTorrent(torrentInvalido, destino: nil))
    }
    verificar(okTorV2 && falloInvalido, "Sube .torrent válido vía DS2 v2 y rechaza .torrent malformado")

    estado.soportarDS2 = false
    let torrentV1 = dirTemp.appendingPathComponent("demo-v1.torrent")
    try Data("d8:announce18:http://tracker/ann4:infod4:name7:demo-v1ee".utf8).write(to: torrentV1)
    var okTorV1 = false
    esperarMainAsync {
      await gestor.refrescar(forzarRuta: true)
      okTorV1 = await gestor.agregarArchivoTorrent(torrentV1, destino: "descargas/isos")
    }
    verificar(okTorV1, "Sube .torrent usando fallback oficial DS1 v1 cuando DS2 no está presente")
    estado.soportarDS2 = true

    // 11. Conmutación sin duplicar altas:
    // (a) Fallo previo al envío (cannotConnectToHost en LAN) -> conmuta a Tailscale y crea UNA vez.
    esperarMainAsync { await gestor.refrescar(forzarRuta: true) }
    let createsAntesFailover = estado.createsRecibidos
    estado.falloCreateLocal = NSURLErrorCannotConnectToHost
    estado.localActiva = true
    let resPreEnvio = try esperarAsync {
      try await cliente.crearTarea(
        origen: .enlace("https://ejemplo.invalid/failover-limpio.iso"),
        destino: "descargas",
        config: cfgBase,
        contrasena: { claveFicticia })
    }
    verificar(
      resPreEnvio == .creada(ruta: .tailscale)
        && estado.createsRecibidos == createsAntesFailover + 1,
      "Fallo previo al envío conmuta a Tailscale y crea una sola vez")

    // (b) Corte ambiguo tras enviar donde el NAS SÍ registró la descarga -> reconcilia sin duplicar.
    esperarMainAsync { await gestor.refrescar(forzarRuta: true) }
    let createsAntesReconciliar = estado.createsRecibidos
    estado.falloCreateLocal = NSURLErrorNetworkConnectionLost
    estado.createLocalAplicaAntesDeCortar = true
    let resReconciliada = try esperarAsync {
      try await cliente.crearTarea(
        origen: .enlace("magnet:?xt=urn:btih:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb&dn=test"),
        destino: "descargas",
        config: cfgBase,
        contrasena: { claveFicticia })
    }
    verificar(
      resReconciliada == .confirmadaTrasReconciliacion(ruta: .tailscale)
        && estado.createsRecibidos == createsAntesReconciliar + 1,
      "Corte ambiguo reconcilia en Tailscale y no duplica el alta")

    // (c) Corte ambiguo donde NO aparece confirmada -> informa altaAmbigua y jamás reenvía a ciegas.
    esperarMainAsync { await gestor.refrescar(forzarRuta: true) }
    let createsAntesAmbigua = estado.createsRecibidos
    estado.falloCreateLocal = NSURLErrorTimedOut
    estado.createLocalAplicaAntesDeCortar = false
    let errAmbigua = try esperarAsync { () -> ErrorSynology? in
      do {
        _ = try await cliente.crearTarea(
          origen: .enlace("https://ejemplo.invalid/corte-incierto.iso"),
          destino: "descargas",
          config: cfgBase,
          contrasena: { claveFicticia })
        return nil
      } catch let err as ErrorSynology {
        return err
      }
    }
    verificar(
      errAmbigua == .altaAmbigua && estado.createsRecibidos == createsAntesAmbigua,
      "Ante corte incierto no reenvía create a ciegas (evita duplicados)")

    // (d) Deduplicación concurrente de enlaces magnet equivalentes (mismo BTIH, distinto orden).
    transporte.retrasoNanosegundos = 80_000_000
    let createsAntesConc = estado.createsRecibidos
    let (r1, r2) = try esperarAsync { () -> (Bool, ErrorSynology?) in
      async let primero: Bool = {
        _ = try await cliente.crearTarea(
          origen: .enlace("magnet:?xt=urn:btih:CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC&dn=uno"),
          destino: "descargas",
          config: cfgBase,
          contrasena: { claveFicticia })
        return true
      }()
      try await Task.sleep(nanoseconds: 15_000_000)
      let segundo: ErrorSynology?
      do {
        _ = try await cliente.crearTarea(
          origen: .enlace("magnet:?dn=dos&xt=urn:btih:cccccccccccccccccccccccccccccccccccccccc"),
          destino: "descargas",
          config: cfgBase,
          contrasena: { claveFicticia })
        segundo = nil
      } catch let err as ErrorSynology {
        segundo = err
      }
      return (try await primero, segundo)
    }
    transporte.retrasoNanosegundos = 0
    verificar(
      r1 && r2 == .yaEnCurso && estado.createsRecibidos == createsAntesConc + 1,
      "Deduplica altas simultáneas del mismo magnet por infohash")

    // 12. Pausar, reanudar y cancelar SIN borrar archivos en disco.
    let archivoSimulado = dirTemp.appendingPathComponent("linux-demo-24.04.iso")
    try Data("contenido-descargado".utf8).write(to: archivoSimulado)
    esperarMainAsync {
      await gestor.refrescar()
      if let t = gestor.tareas.first(where: { $0.id == "dbid_1" }) {
        await gestor.pausar(t)
      }
    }
    verificar(
      estado.ultimaPausa == "dbid_1"
        && gestor.tareas.first(where: { $0.id == "dbid_1" })?.estado == .paused,
      "Pausa una tarea en Download Station")

    esperarMainAsync {
      if let t = gestor.tareas.first(where: { $0.id == "dbid_1" }) {
        await gestor.reanudar(t)
      }
    }
    verificar(
      estado.ultimaReanudacion == "dbid_1"
        && gestor.tareas.first(where: { $0.id == "dbid_1" })?.estado == .downloading,
      "Reanuda una tarea en Download Station")

    // 13. Límites de seeding por tarea y globales BT + degradación cuando API no los expone.
    var limitesLeidos: LimitesSeedingTarea?
    var okLimites = false
    var okGlobales = false
    esperarMainAsync {
      if let t = gestor.tareas.first(where: { $0.id == "dbid_1" }) {
        limitesLeidos = await gestor.obtenerLimitesSeeding(para: t)
        okLimites = await gestor.guardarLimitesSeeding(
          para: t,
          limites: LimitesSeedingTarea(ratioPorcentaje: 200, tiempoMinutos: 1440, maxSubidaKB: 300))
      }
      okGlobales = await gestor.guardarLimitesGlobales(maxDescargaBTKB: 8000, maxSubidaBTKB: 400)
    }
    verificar(
      limitesLeidos == LimitesSeedingTarea(ratioPorcentaje: 150, tiempoMinutos: 120, maxSubidaKB: 100)
        && okLimites
        && estado.limitesBT["dbid_1"]
          == LimitesSeedingTarea(ratioPorcentaje: 200, tiempoMinutos: 1440, maxSubidaKB: 300)
        && okGlobales && estado.configServidor.maxSubidaBTKB == 400,
      "Lee y guarda límites de seeding por tarea y límites globales BT")

    // Cancelar sin borrar archivos (force_complete=false y el archivo local sigue intacto).
    esperarMainAsync {
      if let t = gestor.tareas.first(where: { $0.id == "dbid_1" }) {
        await gestor.cancelarSinBorrarArchivos(t)
      }
    }
    verificar(
      estado.ultimoDelete?.id == "dbid_1"
        && estado.ultimoDelete?.forceComplete == "false"
        && fm.fileExists(atPath: archivoSimulado.path),
      "Cancelar quita la tarea con force_complete=false sin borrar archivos")

    // Cuando el NAS no anuncia SYNO.DownloadStation2.Task.BT, informa noSoportado limpiamente.
    estado.soportarBTConfig = false
    esperarMainAsync { await gestor.refrescar(forzarRuta: true) }
    verificar(
      gestor.capacidades?.soportaLimitesSeedingPorTarea == false,
      "Detecta cuando el NAS no expone límites de seeding por tarea")
    estado.soportarBTConfig = true

    var aceptada = true
    esperarMainAsync { aceptada = await gestor.conectar(contrasenaTemporal: "incorrecta-de-prueba") }
    verificar(!aceptada && almacen.leer(cuenta: cfgBase.claveLlavero) == claveFicticia,
      "La sesión anterior no valida una contraseña distinta ni permite sobrescribir la guardada")
    esperarMainAsync { await gestor.conectar(contrasenaTemporal: claveFicticia) }
    almacen.falla = true
    esperarMainAsync { gestor.borrarContrasenaLlavero() }
    verificar(gestor.ultimoError != nil && gestor.aviso == nil && gestor.tieneContrasenaDisponible
      && almacen.leer(cuenta: cfgBase.claveLlavero) != nil,
      "Un borrado rechazado no anuncia éxito ni oculta la contraseña guardada")
    almacen.falla = false
    esperarMainAsync { gestor.borrarContrasenaLlavero() }
    verificar(gestor.ultimoError == nil && !gestor.tieneContrasenaDisponible && almacen.datos.isEmpty,
      "Reintentar el borrado limpia el error y la credencial")
    almacen.falla = true
    esperarMainAsync { await gestor.conectar(contrasenaTemporal: claveFicticia) }
    verificar(gestor.conectado && gestor.ultimoError != nil && gestor.tieneContrasenaDisponible
      && almacen.datos.isEmpty, "Un fallo al guardar se informa y conserva la sesión en memoria")
    almacen.falla = false
    esperarMainAsync { await gestor.conectar() }
    verificar(almacen.leer(cuenta: cfgBase.claveLlavero) == claveFicticia,
      "Tras el fallo de escritura se puede reintentar sin volver a escribir la contraseña")

    // 14. Sesión efímera (sin Llavero): nunca escribe en almacén y limpia en desconexión.
    var cfgEfimera = cfgBase
    cfgEfimera.guardarEnLlavero = false
    almacen.falla = true
    esperarMainAsync { try? gestor.guardarConfiguracion(cfgEfimera) }
    verificar(gestor.config == cfgBase && gestor.ultimoError != nil && !almacen.datos.isEmpty,
      "Si el Llavero rechaza el borrado no se confirma la sesión efímera")
    almacen.falla = false
    esperarMainAsync {
      try? gestor.guardarConfiguracion(cfgEfimera, contrasenaNueva: claveFicticia)
    }
    verificar(
      almacen.datos.isEmpty && gestor.tieneContrasenaDisponible,
      "En modo efímero quita del Llavero y conserva la clave solo en memoria")
    esperarMainAsync { await gestor.desconectar() }
    verificar(
      !gestor.conectado && !gestor.tieneContrasenaDisponible && almacen.datos.isEmpty,
      "Al desconectar la sesión efímera borra la contraseña de memoria")

    // 15. Resolución de «Abrir carpeta» (carpetaLocalBase y volumen SMB montado).
    let volDescargas = dirTemp.appendingPathComponent("descargas", isDirectory: true)
    let subIsos = volDescargas.appendingPathComponent("isos", isDirectory: true)
    try fm.createDirectory(at: subIsos, withIntermediateDirectories: true)
    let volRed = [
      Ubicacion(
        url: volDescargas, nombre: "descargas", simbolo: "server.rack", color: 0x57c8bf,
        recursoRemoto: "smb://nas-ficticio/descargas", desconectado: false)
    ]
    let volDesconectado = [
      Ubicacion(
        url: volDescargas, nombre: "descargas", simbolo: "server.rack", color: 0x57c8bf,
        recursoRemoto: "smb://nas-ficticio/descargas", desconectado: true)
    ]
    let porSMB = UtilSynology.resolverCarpetaLocal(
      destinoNAS: "descargas/isos", carpetaLocalBase: "", volumenesRed: volRed)
    let porBase = UtilSynology.resolverCarpetaLocal(
      destinoNAS: "descargas/isos", carpetaLocalBase: volDescargas.path, volumenesRed: [])
    let sinMontar = UtilSynology.resolverCarpetaLocal(
      destinoNAS: "descargas/isos", carpetaLocalBase: "", volumenesRed: volDesconectado)
    verificar(
      porSMB?.clave == subIsos.clave && porBase?.clave == subIsos.clave && sinMontar == nil,
      "Resuelve «Abrir carpeta» vía montaje SMB o carpeta base, y la oculta si no está disponible")

    // 16. Integración en menú principal, menú contextual (.torrent vs .pdf) y ventana nativa.
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let nav = Navegador(dirTemp, prefs: Preferencias(valores), portapapeles: pb)
    nav.entrar()
    esperar(nav)
    let barra = nav.menuPrincipal()
    let menuIr = barra.items.first { $0.title == tr("Ir") }?.submenu
    verificar(
      menuIr?.item(withTitle: tr("Download Station…")) != nil,
      "El menú Ir incluye «Download Station…»")

    nav.seleccion = [torrentV2]
    let menuTorrent = nav.contextual()
    verificar(
      menuTorrent.item(withTitle: tr("Enviar a Download Station")) != nil,
      "El menú contextual ofrece «Enviar a Download Station» para archivos .torrent")

    let pdfPrueba = dirTemp.appendingPathComponent("documento.pdf")
    try Data("%PDF-1.4".utf8).write(to: pdfPrueba)
    nav.cargar()
    esperar(nav)
    nav.seleccion = [pdfPrueba]
    let menuPDF = nav.contextual()
    verificar(
      menuPDF.item(withTitle: tr("Enviar a Download Station")) == nil,
      "El menú contextual no muestra «Enviar a Download Station» para archivos que no son .torrent")

    esperarMainAsync {
      GestorVentanaSynology.compartido.abrir(navegador: nav, gestor: gestor)
    }
    verificar(
      GestorVentanaSynology.compartido.estaAbierta,
      "La ventana nativa de Download Station abre correctamente")
    esperarMainAsync {
      GestorVentanaSynology.compartido.cerrar()
    }
    verificar(
      !GestorVentanaSynology.compartido.estaAbierta,
      "La ventana nativa de Download Station cierra limpiamente")
    nav.detener()
  }
}
