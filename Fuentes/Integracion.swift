// SPDX-License-Identifier: MIT
import AppKit
import CoreServices
import ServiceManagement

// Solicitudes de mostrar una selección dirigidas a la propia aplicación.
extension Aplicacion {
  func registrarEventos() {
    NSAppleEventManager.shared().setEventHandler(
      self, andSelector: #selector(revelar(_:respuesta:)),
      forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(kAEMakeObjectsVisible))
  }
  static func destinos(_ objeto: NSAppleEventDescriptor) -> [URL] {
    if objeto.descriptorType == typeAEList {
      return (0..<objeto.numberOfItems).flatMap { i in
        objeto.atIndex(i + 1).map { destinos($0) } ?? []
      }
    }
    if let u = objeto.fileURLValue, u.isFileURL { return [u] }
    if let ruta = objeto.stringValue, ruta.hasPrefix("/") { return [URL(fileURLWithPath: ruta)] }
    return []
  }
  @objc func revelar(_ evento: NSAppleEventDescriptor, respuesta: NSAppleEventDescriptor) {
    guard let direct = evento.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
      return
    }
    let items = Self.destinos(direct)
    if !items.isEmpty { mostrar(items) }
  }
  func mostrar(_ items: [URL]) {
    // Antes de terminar el arranque se guarda, igual que las carpetas recibidas.
    guard lista else {
      porMostrar.append(contentsOf: items)
      return
    }
    var carpetas = [URL]()
    for item in items {
      let padre = item.deletingLastPathComponent()
      if !carpetas.contains(where: { $0.clave == padre.clave }) { carpetas.append(padre) }
    }
    var ultima: NSWindow?
    for p in carpetas {
      let grupo = items.filter { $0.deletingLastPathComponent().clave == p.clave }
      let nav = abrirCarpeta(p, enfocar: grupo.first)
      nav.seleccion = Set(grupo)
      ultima = nav.ventana
    }
    traerAlFrente(ultima)
  }
}

// Adaptación del observador de redirigir-finder. Vive solo durante la prueba elegida en el menú.
struct VentanaFinder: Equatable {
  let id: Int32
  let nombre: String
  let ruta: String
}

enum DecisionFinder: Equatable {
  case redirigir(id: Int32, url: URL)
  case dejarEnFinder
  case reintentar
}

final class Integracion: ObservableObject {
  static let compartida = Integracion()
  private static let llavePermanente = "integracion.permanente.v1"
  private let finder = "com.apple.finder"
  /// Todos los AppleScript de la app pasan por esta cola, de a uno: varios `NSAppleScript` a la vez en
  /// hilos distintos se bloquean entre sí.
  static let colaScripts = DispatchQueue(label: "com.arithon.archivos.applescript", qos: .userInitiated)
  /// Ejecuta un AppleScript en `colaScripts` con un límite corto para cada orden; nil si falla o vence.
  static func ejecutarScript(_ cuerpo: String) -> NSAppleEventDescriptor? {
    var err: NSDictionary?
    let r = NSAppleScript(source: "with timeout of 3 seconds\n\(cuerpo)\nend timeout\n")?
      .executeAndReturnError(&err)
    return err == nil ? r : nil
  }
  private let sistemaAX: AXUIElement = {
    let el = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(el, 0.25)
    return el
  }()
  private var vigilante: AXObserver?
  private var reintento: DispatchWorkItem?
  private var esperaReintento: TimeInterval = 0
  /// Ventanas de Finder movidas fuera de pantalla mientras se resuelve si se redirigen, con su posición.
  private var desplazadas = [(ventana: AXUIElement, posicion: CFTypeRef)]()
  private var tapClic: CFMachPort?
  private var fuenteTap: CFRunLoopSource?
  private var proceso: Process?
  private var entrada: Pipe?
  private var avisos = [NSObjectProtocol]()
  private var previa: String?
  private var ultima: String?
  private var instante = Date.distantPast
  private var ultimoClicDock = Date.distantPast
  private var ultimoClicEsFinder = false
  var ignorarHasta = Date.distantPast
  @Published private(set) var activa = false
  @Published private(set) var modoPermanente: Bool =
    UserDefaults.standard.bool(forKey: "integracion.permanente.v1")
  weak var opcion: NSMenuItem?

  static var abrirAlIniciarSesion: Bool {
    get { SMAppService.mainApp.status == .enabled }
    set {
      do {
        if newValue {
          try SMAppService.mainApp.register()
        } else {
          try SMAppService.mainApp.unregister()
        }
      } catch {
        avisar(error.localizedDescription)
      }
    }
  }

  // Las pruebas sustituyen estas cuatro: ninguna lee ni cambia el visor o los agentes de verdad.
  static var leerVisor: () -> String = {
    UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["NSFileViewer"]
      as? String ?? ""
  }
  /// Dónde está ForkLift, o nil si ya no está instalado (también si quedó en la Papelera).
  static var forklift: () -> URL? = {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.binarynights.ForkLift")
      .flatMap { $0.path.contains("/.Trash") ? nil : $0 }
  }
  /// Con el modo permanente activo, otro programa cambió el visor: true vuelve a usar Bespoke Files,
  /// false restaura el visor anterior y nil no toca nada.
  static var preguntarVisorCambiado: (String) -> Bool? = { actual in
    let alerta = NSAlert()
    alerta.messageText = tr("Bespoke Files ya no es el visor del sistema")
    alerta.informativeText = tr(
      "Algo cambió el visor a %@ mientras el modo permanente estaba activo. RedirigirFinder puede haber quedado desactivado, y las carpetas se pueden estar abriendo en Finder.",
      actual)
    alerta.addButton(withTitle: tr("Usar Bespoke Files"))
    alerta.addButton(withTitle: tituloVolver)
    alerta.addButton(withTitle: tr("Ahora no")).keyEquivalent = "\u{1b}"
    switch alerta.runModal() {
    case .alertFirstButtonReturn: return true
    case .alertSecondButtonReturn: return false
    default: return nil
    }
  }

  static var visorActualID: String { leerVisor() }

  // El instalador de la app no incluye RedirigirFinder. Siempre se permite salir del modo activo.
  var ofreceIntegracion: Bool {
    if modoPermanente || proceso != nil { return true }
    guard Self.visorActualID == "com.binarynights.ForkLift", Self.forklift() != nil else { return false }
    let agente = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents/com.arithon.redirigir-finder.plist")
    return FileManager.default.fileExists(atPath: agente.path)
  }

  static var tituloVolver: String {
    forklift() == nil ? tr("Volver a Finder") : tr("Volver a ForkLift")
  }

  static var nombreVisorActual: String { compartida.nombreVisorActual }

  var nombreVisorActual: String {
    let id = Self.visorActualID
    guard !id.isEmpty else { return "Finder" }
    if id == "com.arithon.archivos" { return "Bespoke Files" }
    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      return MenuAbrir.nombre(appURL)
    }
    return id
  }

  private func actualizarTituloMenu() {
    if proceso != nil || modoPermanente {
      opcion?.title = Self.tituloVolver
    } else {
      opcion?.title = tr("Probar integración con Finder…")
    }
  }

  private static func leerLinea(_ fh: FileHandle) -> String {
    var buf = Data()
    while true {
      let chunk = fh.availableData
      if chunk.isEmpty { break }
      buf.append(chunk)
      if buf.contains(0x0A) { break }
    }
    let texto = String(data: buf, encoding: .utf8) ?? ""
    return texto.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
  }

  private static var entornoSesion: [String: String] {
    [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
      "FORKLIFT": forklift()?.path ?? "",
    ]
  }

  static var ejecutarSesion: (String) -> Bool = { argumento in
    guard let script = Bundle.main.url(forResource: "sesion", withExtension: "sh") else {
      return false
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [script.path, argumento]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    p.environment = entornoSesion
    do {
      try p.run()
      p.waitUntilExit()
      return p.terminationStatus == 0
    } catch {
      return false
    }
  }

  static func elegirVentanaFinder(
    ventanas: [VentanaFinder], titulo: String, desdeFinder: Bool
  ) -> DecisionFinder {
    let objetivo = titulo.precomposedStringWithCanonicalMapping
    guard !objetivo.isEmpty else { return .reintentar }
    let coincidente =
      ventanas
      .filter { $0.nombre.precomposedStringWithCanonicalMapping == objetivo }
      .max(by: { $0.id < $1.id })
    guard let elegida = coincidente else { return .reintentar }
    guard !elegida.ruta.isEmpty else { return .dejarEnFinder }
    if desdeFinder && ventanas.count > 1 { return .dejarEnFinder }
    return .redirigir(id: elegida.id, url: URL(fileURLWithPath: elegida.ruta, isDirectory: true))
  }

  func activarSiPermanente() {
    let guardado = UserDefaults.standard.bool(forKey: Self.llavePermanente)
    guard guardado else {
      if modoPermanente { modoPermanente = false }
      // Puede faltar restaurar el visor o sólo cargar el agente de una prueba interrumpida.
      let marca = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/com.arithon.archivos/prueba-finder.pid")
      if FileManager.default.fileExists(atPath: marca.path) {
        // Fuera del hilo principal: un launchctl lento no congela el arranque.
        DispatchQueue.global(qos: .utility).async {
          guard !Self.ejecutarSesion("--reparar") else { return }
          DispatchQueue.main.async { avisar(Self.fallaRestaurar) }
        }
      }
      return
    }
    if Self.visorActualID == "com.arithon.archivos" {
      // Repite la activación en cada arranque: deja RedirigirFinder deshabilitado aunque el modo
      // se haya activado con una versión que solo lo descargaba, o algo lo haya vuelto a habilitar.
      DispatchQueue.global(qos: .utility).async {
        guard !Self.ejecutarSesion("--permanente") else { return }
        DispatchQueue.main.async {
          avisar(
            tr("No se pudo desactivar RedirigirFinder, así que algunas carpetas se pueden abrir en otra aplicación. Sal de Bespoke Files y vuelve a abrirlo para intentarlo de nuevo."))
        }
      }
    } else {
      modoPermanente = false
      actualizarTituloMenu()
      // Sin respuesta, el modo sigue guardado y se vuelve a preguntar en el próximo arranque.
      guard let usar = Self.preguntarVisorCambiado(nombreVisorActual) else { return }
      guard usar else { return restaurar() }
      guard Self.ejecutarSesion("--reactivar") else {
        avisar(tr("No se pudo activar el modo visor permanente."))
        return
      }
    }
    modoPermanente = true
    guard !activa, proceso == nil else {
      actualizarTituloMenu()
      return
    }
    // Sin Accesibilidad o con Finder sin responder, la observación sigue reintentando hasta funcionar.
    iniciarObservacion(yaObservando: false, reintentos: 5)
  }

  private static var fallaRestaurar: String {
    tr("No se pudo restaurar el visor anterior. Comprueba el estado de RedirigirFinder.")
  }

  /// Si la restauración falla a medias, el modo queda según el visor que haya quedado en el sistema.
  private func restaurar() {
    let bien = Self.ejecutarSesion("--restaurar")
    if bien || Self.visorActualID != "com.arithon.archivos" {
      modoPermanente = false
      UserDefaults.standard.set(false, forKey: Self.llavePermanente)
      terminar()
    }
    if !bien { avisar(Self.fallaRestaurar) }
  }

  func alternarModoPermanente() {
    if modoPermanente || (Self.visorActualID == "com.arithon.archivos" && proceso == nil) {
      let pregunta =
        Self.forklift() == nil
        ? tr("¿Volver a usar Finder como visor predeterminado del sistema?\n\nForkLift ya no está instalado, así que RedirigirFinder quedará desactivado.")
        : tr("¿Restaurar ForkLift y RedirigirFinder como visor predeterminado del sistema?")
      if confirmar(pregunta, boton: tr("Restaurar")) { restaurar() }
      return
    }

    guard
      confirmar(
        tr("¿Usar Bespoke Files como visor permanente del sistema?\n\nSe desactivará RedirigirFinder y se establecerá Bespoke Files como visor predeterminado en lugar de ForkLift. Puedes revertirlo en cualquier momento desde Ajustes. Mantén ⌥ para usar Finder."),
        boton: tr("Usar como visor permanente"))
    else { return }
    guard
      AXIsProcessTrustedWithOptions(
        [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    else {
      avisar(
        tr("Autoriza Bespoke Files en Accesibilidad y vuelve a elegir esta opción. ForkLift sigue activo."))
      return
    }
    Self.colaScripts.async {
      let accesible = Self.ejecutarScript("tell application \"Finder\" to count Finder windows") != nil
      DispatchQueue.main.async { [self] in
        guard !modoPermanente else { return }
        guard accesible else {
          avisar(tr("No se pudo acceder a Finder. Se mantiene el visor existente."))
          return
        }
        if proceso != nil { terminar() }
        guard Self.ejecutarSesion("--permanente") else {
          avisar(tr("No se pudo activar el modo visor permanente."))
          return
        }
        modoPermanente = true
        UserDefaults.standard.set(true, forKey: Self.llavePermanente)
        iniciarObservacion(yaObservando: false, reintentos: 5)
      }
    }
  }

  func alternar() {
    if proceso != nil {
      terminar()
      return
    }
    if modoPermanente {
      alternarModoPermanente()
      return
    }
    guard
      confirmar(
        tr("¿Recibir las aperturas de Finder en Bespoke Files hasta salir?\n\nSe pausará RedirigirFinder y Bespoke Files reemplazará temporalmente a ForkLift como visor de archivos. Se necesitan permisos de Accesibilidad y Automatización de Finder. Mantén ⌥ para usar Finder."),
        boton: tr("Probar"))
    else { return }
    guard
      AXIsProcessTrustedWithOptions(
        [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    else {
      avisar(
        tr("Autoriza Bespoke Files en Accesibilidad y vuelve a elegir esta opción. ForkLift sigue activo."))
      return
    }
    Self.colaScripts.async {
      let accesible = Self.ejecutarScript("tell application \"Finder\" to count Finder windows") != nil
      DispatchQueue.main.async { self.iniciarPrueba(accesible: accesible) }
    }
  }

  private func iniciarPrueba(accesible: Bool) {
    guard proceso == nil else { return }
    guard accesible, let script = Bundle.main.url(forResource: "sesion", withExtension: "sh"),
      observar()
    else {
      avisar(tr("No se pudo acceder a Finder. Se mantiene el visor existente."))
      return
    }
    let p = Process()
    let canal = Pipe()
    let salida = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [script.path, "--sesion"]
    p.standardInput = canal
    p.standardOutput = salida
    p.environment = Self.entornoSesion
    do { try p.run() } catch {
      retirar()
      avisar(error.localizedDescription)
      return
    }
    guard Self.leerLinea(salida.fileHandleForReading) == "OK" else {
      try? canal.fileHandleForWriting.close()
      if p.isRunning { p.terminate() }
      p.waitUntilExit()
      retirar()
      avisar(
        tr("No se pudo iniciar la prueba. Comprueba que RedirigirFinder siga instalado y ForkLift sea el visor actual.")
      )
      return
    }
    entrada = canal
    proceso = p
    iniciarObservacion(yaObservando: true, reintentos: 5)
  }

  private func iniciarObservacion(yaObservando: Bool, reintentos: Int) {
    activa = true
    actualizarTituloMenu()
    vigilarClicsDock()
    let centro = NSWorkspace.shared.notificationCenter
    ultima = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    avisos.append(
      centro.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
      ) { [weak self] aviso in
        guard let self else { return }
        self.previa = self.ultima
        self.ultima =
          (aviso.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
          .bundleIdentifier
        if self.ultima == self.finder {
          self.instante = Date()
          if self.vigilante == nil { self.reintentarAhora() }
        }
      })
    avisos.append(
      centro.addObserver(
        forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
      ) { [weak self] aviso in
        guard let self,
          (aviso.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
            .bundleIdentifier == self.finder
        else { return }
        self.esperaReintento = 0
        self.reintentarObservar(restantes: 5)
      })
    avisos.append(
      centro.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
        [weak self] _ in
        if self?.vigilante == nil { self?.reintentarAhora() }
      })
    if !yaObservando {
      reintentarObservar(restantes: reintentos)
    }
  }

  private func reintentarAhora() {
    // Solo en modo permanente: la prueba temporal termina al agotar sus cinco intentos.
    guard proceso == nil else { return }
    esperaReintento = 0
    reintentarObservar(restantes: 1)
  }

  private func reintentarObservar(restantes: Int) {
    guard activa else { return }
    reintento?.cancel()
    reintento = nil
    if observar() {
      esperaReintento = 0
      if tapClic == nil { vigilarClicsDock() }
      return
    }
    let espera: TimeInterval
    if restantes > 1 {
      espera = 0.3
    } else if proceso != nil {
      terminar()
      return
    } else {
      // Modo permanente: sin Accesibilidad o con Finder ocupado, sigue probando con pausas crecientes.
      esperaReintento = min(max(esperaReintento * 2, 2), 60)
      espera = esperaReintento
    }
    let tarea = DispatchWorkItem { [weak self] in
      self?.reintentarObservar(restantes: max(1, restantes - 1))
    }
    reintento = tarea
    DispatchQueue.main.asyncAfter(deadline: .now() + espera, execute: tarea)
  }

  func terminar() {
    retirar()
    for d in desplazadas {
      AXUIElementSetAttributeValue(d.ventana, kAXPositionAttribute as CFString, d.posicion)
    }
    desplazadas = []
    guard let p = proceso else {
      activa = false
      actualizarTituloMenu()
      return
    }
    try? entrada?.fileHandleForWriting.close()
    p.waitUntilExit()
    if p.terminationStatus != 0 {
      avisar(
        tr("No se pudo comprobar la restauración de RedirigirFinder. Revisa el agente antes de continuar.")
      )
    }
    entrada = nil
    proceso = nil
    activa = false
    actualizarTituloMenu()
  }

  private func retirar() {
    reintento?.cancel()
    reintento = nil
    if let v = vigilante {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(v), .defaultMode)
    }
    vigilante = nil
    if let tap = tapClic {
      CGEvent.tapEnable(tap: tap, enable: false)
    }
    if let src = fuenteTap {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
    }
    tapClic = nil
    fuenteTap = nil
    avisos.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    avisos.removeAll()
  }

  private func observar() -> Bool {
    if let v = vigilante {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(v), .defaultMode)
    }
    vigilante = nil
    guard
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: finder).first?
        .processIdentifier
    else { return false }
    var nuevo: AXObserver?
    AXObserverCreate(pid, { _, ventana, _, _ in Integracion.compartida.nueva(ventana) }, &nuevo)
    guard let v = nuevo,
      AXObserverAddNotification(
        v, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString, nil)
        == .success
    else { return false }
    vigilante = v
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(v), .defaultMode)
    return true
  }

  private func atributo(_ e: AXUIElement, _ clave: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, clave as CFString, &v) == .success ? v : nil
  }

  private static func cercaDeBordePantalla(_ puntoQuartz: CGPoint, margen: CGFloat = 140) -> Bool {
    let pantallas = NSScreen.screens
    guard let principal = pantallas.first else { return true }
    let altoPrincipal = principal.frame.maxY
    for s in pantallas {
      let r = CGRect(
        x: s.frame.minX,
        y: altoPrincipal - s.frame.maxY,
        width: s.frame.width,
        height: s.frame.height)
      if r.insetBy(dx: -2, dy: -2).contains(puntoQuartz) {
        let dx = min(abs(puntoQuartz.x - r.minX), abs(r.maxX - puntoQuartz.x))
        let dy = min(abs(puntoQuartz.y - r.minY), abs(r.maxY - puntoQuartz.y))
        return dx <= margen || dy <= margen
      }
    }
    return false
  }

  private func enElDock(en punto: CGPoint? = nil) -> AXUIElement? {
    let pt: CGPoint
    if let punto {
      pt = punto
    } else {
      let p = NSEvent.mouseLocation
      let alto = NSScreen.screens.first?.frame.maxY ?? 0
      pt = CGPoint(x: p.x, y: alto - p.y)
    }
    guard Self.cercaDeBordePantalla(pt, margen: 140) else { return nil }
    var e: AXUIElement?
    var pid: pid_t = 0
    guard
      AXUIElementCopyElementAtPosition(sistemaAX, Float(pt.x), Float(pt.y), &e) == .success,
      let e,
      AXUIElementGetPid(e, &pid) == .success,
      NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock"
    else { return nil }
    return e
  }

  private func vigilarClicsDock() {
    let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: mask,
        callback: { _, tipo, evento, _ in
          if tipo == .tapDisabledByTimeout || tipo == .tapDisabledByUserInput {
            if let tap = Integracion.compartida.tapClic { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(evento)
          }
          let pt = evento.location
          DispatchQueue.main.async {
            let inst = Integracion.compartida
            if let dock = inst.enElDock(en: pt) {
              inst.ultimoClicDock = Date()
              inst.ultimoClicEsFinder =
                (inst.atributo(dock, kAXURLAttribute) as? URL)?.lastPathComponent == "Finder.app"
            } else {
              inst.ultimoClicDock = .distantPast
              inst.ultimoClicEsFinder = false
            }
          }
          return Unmanaged.passUnretained(evento)
        },
        userInfo: nil)
    else { return }
    tapClic = tap
    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    fuenteTap = src
    if let src { CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes) }
    CGEvent.tapEnable(tap: tap, enable: true)
  }

  private func listarVentanasFinder() -> [VentanaFinder]? {
    // Un plazo vencido (-1712) no se ignora por ventana: corta el script entero.
    guard
      let res = Self.ejecutarScript(
        """
        tell application "Finder"
          set ids to id of every Finder window
          set out to {}
          repeat with i in ids
            set wid to i as integer
            set wname to ""
            set wpath to ""
            try
              set wname to name of Finder window id wid
            on error number n
              if n is -1712 then error number n
            end try
            try
              set wpath to POSIX path of ((target of Finder window id wid) as alias)
            on error number n
              if n is -1712 then error number n
            end try
            set end of out to {wid, wname, wpath}
          end repeat
          return out
        end tell
        """)
    else { return nil }
    var lista = [VentanaFinder]()
    guard res.numberOfItems > 0 else { return lista }
    for idx in 1...res.numberOfItems {
      guard let item = res.atIndex(idx), item.numberOfItems >= 3 else { continue }
      let id = item.atIndex(1)?.int32Value ?? 0
      let nombre = item.atIndex(2)?.stringValue ?? ""
      let ruta = item.atIndex(3)?.stringValue ?? ""
      if id != 0 { lista.append(VentanaFinder(id: id, nombre: nombre, ruta: ruta)) }
    }
    return lista
  }

  @discardableResult
  private func cerrarVentanaFinder(id: Int32) -> Bool {
    Self.ejecutarScript("tell application \"Finder\" to close Finder window id \(id)") != nil
  }

  private func iconoDeFinder(_ w: AXUIElement) {
    var cerrada = false
    if let cerrar = atributo(w, kAXCloseButtonAttribute),
      CFGetTypeID(cerrar) == AXUIElementGetTypeID()
    {
      cerrada = AXUIElementPerformAction(cerrar as! AXUIElement, kAXPressAction as CFString) == .success
    }
    if !cerrada, let titulo = atributo(w, kAXTitleAttribute) as? String {
      Self.colaScripts.async { [weak self] in
        guard let self,
          let ventanas = self.listarVentanasFinder(),
          case .redirigir(let id, _) = Self.elegirVentanaFinder(
            ventanas: ventanas, titulo: titulo, desdeFinder: false)
        else { return }
        _ = self.cerrarVentanaFinder(id: id)
      }
    }
    guard let app = NSApp.delegate as? Aplicacion else { return }
    if let win = app.principal {
      if win.isMiniaturized { win.deminiaturize(nil) }
      win.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } else {
      app.abrirVentana(app.inicioPorDefecto())
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  private func nueva(_ w: AXUIElement) {
    AXUIElementSetMessagingTimeout(w, 1)
    guard activa, Date() > ignorarHasta, !NSEvent.modifierFlags.contains(.option),
      atributo(w, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
    else { return }
    let dock = enElDock()
    let clicDockReciente = Date().timeIntervalSince(ultimoClicDock) < 2
    let esIconoFinder =
      ((dock.flatMap { atributo($0, kAXURLAttribute) as? URL }?.lastPathComponent) == "Finder.app")
      || (clicDockReciente && ultimoClicEsFinder)
    if esIconoFinder {
      ultimoClicDock = .distantPast
      iconoDeFinder(w)
      return
    }
    let desdeDock = dock != nil || clicDockReciente
    if clicDockReciente { ultimoClicDock = .distantPast }
    let origen =
      desdeDock
      ? "com.apple.dock"
      : (ultima != finder ? ultima : (Date().timeIntervalSince(instante) < 1 ? previa : finder))
    if origen == finder {
      resolver(w, desdeFinder: true, intento: 0)
      return
    }
    // Mover temporalmente fuera de pantalla para reducir el destello, solo si no hay otra ventana en Finder.
    if let f = NSRunningApplication.runningApplications(withBundleIdentifier: finder).first {
      let appAX = AXUIElementCreateApplication(f.processIdentifier)
      AXUIElementSetMessagingTimeout(appAX, 1)
      let ventanas = atributo(appAX, kAXWindowsAttribute) as? [AXUIElement] ?? []
      if !ventanas.contains(where: {
        !CFEqual($0, w) && atributo($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
      }) {
        var lejos = CGPoint(x: 100_000, y: 100_000)
        if let volver = atributo(w, kAXPositionAttribute), let val = AXValueCreate(.cgPoint, &lejos) {
          desplazadas.append((w, volver))
          AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, val)
        }
      }
    }
    resolver(w, desdeFinder: false, intento: 0)
  }

  /// Devuelve a su sitio una ventana de Finder que se había movido fuera de pantalla.
  private func devolver(_ w: AXUIElement) {
    guard let i = desplazadas.firstIndex(where: { CFEqual($0.ventana, w) }) else { return }
    AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, desplazadas.remove(at: i).posicion)
  }

  private func resolver(_ w: AXUIElement, desdeFinder: Bool, intento: Int) {
    guard activa, NSApp.delegate is Aplicacion else {
      devolver(w)
      return
    }
    let titulo = (atributo(w, kAXTitleAttribute) as? String) ?? ""
    Self.colaScripts.async { [weak self] in
      guard let self else { return }
      // Si Finder no responde o el script falla, la ventana vuelve a su sitio de inmediato.
      guard let ventanas = self.listarVentanasFinder() else {
        DispatchQueue.main.async { self.devolver(w) }
        return
      }
      switch Self.elegirVentanaFinder(ventanas: ventanas, titulo: titulo, desdeFinder: desdeFinder) {
      case .reintentar:
        DispatchQueue.main.async {
          if self.activa && intento < 10 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
              self.resolver(w, desdeFinder: desdeFinder, intento: intento + 1)
            }
          } else {
            self.devolver(w)
          }
        }
      case .dejarEnFinder:
        DispatchQueue.main.async { self.devolver(w) }
      case .redirigir(let id, let url):
        let cerrada = self.cerrarVentanaFinder(id: id)
        DispatchQueue.main.async {
          if cerrada {
            self.desplazadas.removeAll { CFEqual($0.ventana, w) }
            (NSApp.delegate as? Aplicacion)?.abrir([(url, nil)])
          } else {
            self.devolver(w)
          }
        }
      }
    }
  }
}
