// SPDX-License-Identifier: MIT
import AppKit
import ApplicationServices
import SwiftUI

final class VentanaArchivos: NSWindow {
  // Mantener los botones reales, con sus acciones, espaciado y comportamiento en pantalla completa.
  func centrarBotones() {
    guard !styleMask.contains(.fullScreen), let host = contentView,
      let rojo = standardWindowButton(.closeButton)
    else { return }
    let actual = rojo.convert(rojo.bounds, to: nil)
    let alto = host.convert(host.bounds, to: nil).maxY
    let dx = 24 - actual.midX
    let dy = alto - 21 - actual.midY
    guard abs(dx) > 0.1 || abs(dy) > 0.1 else { return }
    for tipo: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
      guard let b = standardWindowButton(tipo), let padre = b.superview else { continue }
      let r = b.convert(b.bounds, to: nil).offsetBy(dx: dx, dy: dy)
      b.setFrameOrigin(padre.convert(r, from: nil).origin)
    }
  }
  override func update() {
    super.update()
    centrarBotones()
  }
  override func displayIfNeeded() {
    centrarBotones()
    super.displayIfNeeded()
  }
}
func crearVentana(_ n: Navegador, guardar: Bool = true) -> NSWindow {
  let w = VentanaArchivos(
    contentRect: NSRect(x: 0, y: 0, width: 1080, height: 695),
    styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
    backing: .buffered, defer: false)
  w.isReleasedWhenClosed = false
  w.tabbingMode = .disallowed
  w.appearance = NSAppearance(named: .darkAqua)
  w.titlebarAppearsTransparent = true
  w.titleVisibility = .hidden
  w.titlebarSeparatorStyle = .none
  w.isMovableByWindowBackground = true
  // SwiftUI vuelve a calcular el mínimo al presentar el contenido.
  let minimo = NSSize(width: 760, height: 480)
  let host = NSHostingView(
    rootView: Marco(n: n).frame(minWidth: minimo.width, minHeight: minimo.height))
  host.safeAreaRegions = []
  host.sizingOptions = [.minSize]
  w.contentView = host
  w.minSize = minimo
  w.center()
  if guardar { w.setFrameAutosaveName("Archivos principal") }
  w.centrarBotones()
  n.ventana = w
  n.aplicarFondoVentana()
  return w
}

struct SesionVentana: Codable, Equatable {
  var x: Double
  var y: Double
  var ancho: Double
  var alto: Double
  var pestanas: [String]
  var indice: Int
  /// Volumen de cada pestaña, para reconocerlo aunque la app se abra antes de que esté montado.
  var volumenes: [Montaje?]? = nil
}

final class Aplicacion: NSObject, NSApplicationDelegate, NSWindowDelegate {
  static weak var actual: Aplicacion?
  static let llaveSesion = "sesion.ventanas.v1"
  var sesionDefaults: UserDefaults = .standard
  var ventanas = [(navegador: Navegador, ventana: NSWindow)]()
  weak var cerrarMenu: NSMenuItem?
  private var menuInstalado = false
  private var restaurandoSesion = false
  private var relojUbicaciones: Timer?
  var pendientes = [URL]()
  var porMostrar = [URL]()
  var lista = false
  var activo: Navegador? {
    if let kw = NSApp.keyWindow, let par = ventanas.first(where: { $0.ventana === kw }) {
      return par.navegador
    }
    if let mw = NSApp.mainWindow, let par = ventanas.first(where: { $0.ventana === mw }) {
      return par.navegador
    }
    return ventanas.last?.navegador
  }
  var n: Navegador? { activo }
  var principal: NSWindow? { activo?.ventana ?? ventanas.first?.ventana }
  private var puedePersistirSesion: Bool {
    NSApp.activationPolicy() == .regular || sesionDefaults !== UserDefaults.standard
  }

  private func instalarMenuPrincipal() {
    guard !menuInstalado else { return }
    menuInstalado = true
    NSApp.mainMenu = Navegador.menuPrincipal()
    cerrarMenu = Navegador.cerrarMenuGlobal
  }

  private func iniciarMonitorUbicaciones() {
    relojUbicaciones?.invalidate()
    relojUbicaciones = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      guard let self, !self.ventanas.isEmpty else { return }
      self.consultarUbicaciones()
    }
  }
  func consultarUbicaciones() {
    SondaUbicaciones.compartida.pedir(para: self) { [weak self] cuentas, volumenes in
      guard let self, let volumenes else { return }
      for (nav, _) in self.ventanas {
        nav.refrescarDesdePulso(nube: cuentas, discos: volumenes.0, red: volumenes.1)
      }
    }
  }

  func guardarSesion() {
    guard puedePersistirSesion, !restaurandoSesion else { return }
    let datos = ventanas.map { par -> SesionVentana in
      let f = par.ventana.frame
      return SesionVentana(
        x: Double(f.origin.x),
        y: Double(f.origin.y),
        ancho: Double(f.size.width),
        alto: Double(f.size.height),
        pestanas: par.navegador.pestanas.map { $0.actual.url.path },
        indice: par.navegador.indice,
        volumenes: par.navegador.pestanas.map { $0.actual.volumen })
    }
    if let encoded = try? JSONEncoder().encode(datos) {
      sesionDefaults.set(encoded, forKey: Self.llaveSesion)
    }
  }

  func restaurarSesionGuardada() -> Bool {
    guard puedePersistirSesion else { return false }
    guard let data = sesionDefaults.data(forKey: Self.llaveSesion),
      let guardadas = try? JSONDecoder().decode([SesionVentana].self, from: data),
      !guardadas.isEmpty
    else { return false }
    restaurandoSesion = true
    defer { restaurandoSesion = false }
    var abiertas = 0
    for s in guardadas {
      // Sin consultar el disco: una carpeta que ya no existe abre la carpeta personal al cargarla.
      // Si lo que falta es su volumen, la pestaña conserva la dirección.
      let pestanas = s.pestanas.enumerated().map { i, ruta in
        Pestana(
          URL(fileURLWithPath: ruta, isDirectory: true),
          volumen: s.volumenes.flatMap { $0.indices.contains(i) ? $0[i] : nil })
      }
      guard let primera = pestanas.first else { continue }
      let nav = abrirVentana(primera.actual.url, pestana: primera)
      nav.pestanas.append(contentsOf: pestanas.dropFirst())
      let idxSeguro = max(0, min(s.indice, nav.pestanas.count - 1))
      if idxSeguro != nav.indice {
        nav.indice = idxSeguro
        nav.entrar()
      }
      if let w = nav.ventana, s.ancho >= w.minSize.width, s.alto >= w.minSize.height {
        var rect = NSRect(x: s.x, y: s.y, width: s.ancho, height: s.alto)
        let enPantalla = NSScreen.screens.contains { $0.visibleFrame.intersects(rect) }
        if !enPantalla, let vis = NSScreen.main?.visibleFrame {
          rect.origin.x = vis.minX + (vis.width - rect.width) / 2
          rect.origin.y = vis.minY + (vis.height - rect.height) / 2
        }
        w.setFrame(rect, display: true)
      }
      abiertas += 1
    }
    if abiertas > 0 {
      actualizarMenus()
      guardarSesion()
      return true
    }
    return false
  }

  @objc private func recuperarCopias(_ notification: Notification) {
    DispatchQueue.global(qos: .utility).async { TemporalCopia.recuperar() }
  }

  func applicationWillFinishLaunching(_ notification: Notification) {
    Self.actual = self
    registrarEventos()
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    Self.actual = self
    lista = true
    NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(recuperarCopias(_:)),
      name: NSWorkspace.didMountNotification, object: nil)
    recuperarCopias(notification)
    instalarMenuPrincipal()
    iniciarMonitorUbicaciones()
    abrirAlIniciar()
    Integracion.compartida.activarSiPermanente()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
      self?.verificarAccesibilidadInicial()
    }
  }
  /// Restaura primero la sesión guardada y suma después lo que otra app pidió abrir o mostrar.
  func abrirAlIniciar() {
    let (abrir, mostrar) = (pendientes, porMostrar)
    pendientes = []
    porMostrar = []
    if AjustesApp.leer().restaurarSesion { _ = restaurarSesionGuardada() }
    if !abrir.isEmpty || mostrar.isEmpty { recibir(abrir) }
    if !mostrar.isEmpty { self.mostrar(mostrar) }
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    guard lista else {
      pendientes.append(contentsOf: urls)
      return
    }
    recibir(urls)
  }
  @discardableResult func abrirVentana(
    _ carpeta: URL, enfocar: URL? = nil, pestana: Pestana? = nil, alLadoDe origen: NSWindow? = nil
  ) -> Navegador {
    let nav = Navegador(carpeta)
    if let pestana { nav.pestanas = [pestana] }
    let primera = ventanas.isEmpty
    let w = crearVentana(nav, guardar: primera)
    w.delegate = self
    if let origen {
      var r = origen.frame.offsetBy(dx: 24, dy: -24)
      if let vis = (origen.screen ?? NSScreen.main)?.visibleFrame {
        if r.maxX > vis.maxX { r.origin.x = vis.minX + 40 }
        if r.minY < vis.minY { r.origin.y = vis.maxY - r.height - 20 }
      }
      w.setFrame(r, display: false)
    }
    ventanas.append((nav, w))
    instalarMenuPrincipal()
    nav.iniciar(enfocar: enfocar)
    w.makeKeyAndOrderFront(nil)
    actualizarMenus()
    guardarSesion()
    return nav
  }
  func separarPestana(_ nav: Navegador, indice i: Int) {
    guard nav.pestanas.count > 1, nav.pestanas.indices.contains(i) else { return }
    nav.guardarPosicion()
    let tab = nav.pestanas[i]
    nav.cerrar(i, registrar: false)
    abrirVentana(tab.actual.url, pestana: tab, alLadoDe: nav.ventana)
  }
  func combinarVentanas() {
    guard ventanas.count > 1, let destino = activo, let wDestino = destino.ventana else { return }
    let otras = ventanas.filter { $0.ventana !== wDestino && !$0.navegador.transferencia }
    guard !otras.isEmpty else {
      if ventanas.contains(where: { $0.ventana !== wDestino && $0.navegador.transferencia }) {
        avisar(tr("Espera a que termine la operación de archivos."))
      }
      return
    }
    destino.guardarPosicion()
    for (nav, w) in otras {
      nav.guardarPosicion()
      destino.pestanas.append(contentsOf: nav.pestanas)
      w.close()
    }
    wDestino.makeKeyAndOrderFront(nil)
    actualizarMenus()
    guardarSesion()
  }
  func actualizarMenus() {
    if let kw = NSApp.keyWindow, !(kw is VentanaArchivos) {
      cerrarMenu?.title = tr("Cerrar ventana")
    } else if let nav = activo {
      cerrarMenu?.title = nav.tituloCerrar
    } else {
      cerrarMenu?.title = tr("Cerrar ventana")
    }
  }
  func inicioPorDefecto() -> URL {
    AjustesApp.leer().inicioVentana.destino(
      ultimaRuta: UserDefaults.standard.string(forKey: "ultima.carpeta"))
  }
  func recibir(_ urls: [URL]) {
    let locales = urls.filter { $0.isFileURL }
    guard !locales.isEmpty else { return abrir([]) }
    // Saber si cada ruta es carpeta, archivo o paquete exige el disco: se clasifica fuera del hilo principal.
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let rutas = locales.map(Entrada.carpetaYFoco)
      DispatchQueue.main.async { self?.abrir(rutas) }
    }
  }
  /// Abre cada carpeta con el elemento que hay que enfocar en ella.
  func abrir(_ rutas: [(URL, URL?)]) {
    if rutas.isEmpty && ventanas.isEmpty { abrirVentana(inicioPorDefecto()) }
    var ultima: NSWindow?
    for (p, f) in rutas { ultima = abrirCarpeta(p, enfocar: f).ventana }
    traerAlFrente(ultima)
  }
  /// Muestra la carpeta en la pestaña que ya la tiene, primero en la ventana activa y luego en las
  /// demás; si ninguna la tiene, en una pestaña nueva de la activa.
  @discardableResult func abrirCarpeta(_ p: URL, enfocar f: URL?) -> Navegador {
    guard let activo else { return abrirVentana(p, enfocar: f) }
    let conElla = ([activo] + ventanas.map { $0.navegador }).first {
      $0.pestanas.contains { $0.actual.muestra(p) }
    }
    let nav = conElla ?? activo
    nav.abrirPestana(p, enfocar: f)
    return nav
  }
  func traerAlFrente(_ w: NSWindow?) {
    let objetivo = w ?? principal
    if objetivo?.isMiniaturized == true { objetivo?.deminiaturize(nil) }
    objetivo?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if ventanas.isEmpty {
      abrirVentana(inicioPorDefecto())
    } else {
      if principal?.isMiniaturized == true { principal?.deminiaturize(nil) }
      principal?.makeKeyAndOrderFront(nil)
    }
    return true
  }
  func windowDidBecomeKey(_ notification: Notification) {
    if let w = notification.object as? NSWindow,
      let par = ventanas.first(where: { $0.ventana === w })
    {
      par.navegador.pausarBusqueda(false)
      par.navegador.refrescarAlActivar()
      GestorVista.compartido.enfocar(par.navegador)
      GestorAjustes.compartido.enfocar(par.navegador)
      GestorVentanaSynology.compartido.enfocar(par.navegador)
    }
    actualizarMenus()
  }
  func windowDidResignKey(_ notification: Notification) {
    if let w = notification.object as? NSWindow, let par = ventanas.first(where: { $0.ventana === w }) {
      par.navegador.pausarBusqueda(true)
    }
  }
  func windowDidBecomeMain(_ notification: Notification) { actualizarMenus() }
  func windowDidEndLiveResize(_ notification: Notification) { guardarSesion() }
  func windowWillClose(_ notification: Notification) {
    guard let w = notification.object as? NSWindow,
      let idx = ventanas.firstIndex(where: { $0.ventana === w })
    else { return }
    if ventanas.count == 1 {
      guardarSesion()
    }
    ventanas[idx].navegador.detener()
    ventanas.remove(at: idx)
    if !ventanas.isEmpty {
      guardarSesion()
    }
    actualizarMenus()
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  /// Pregunta si detener las operaciones en curso para salir; las pruebas la sustituyen.
  var preguntarSalida: () -> Bool = { alertaSalida().runModal() == .alertSecondButtonReturn }
  /// Return deja todo como está: un ⌘Q por error no detiene una copia.
  static func alertaSalida() -> NSAlert {
    let alerta = NSAlert()
    alerta.messageText = tr("¿Detener las operaciones en curso y salir?")
    alerta.informativeText = tr(
      "Las operaciones que no han terminado se detendrán. Lo que ya se hizo no se revierte.")
    alerta.addButton(withTitle: tr("No salir"))
    alerta.addButton(withTitle: tr("Detener y salir")).hasDestructiveAction = true
    return alerta
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard ColaOperaciones.compartida.hayActivas else { return .terminateNow }
    guard preguntarSalida() else { return .terminateCancel }
    detenerOperaciones(plazo: 5) { NSApp.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }
  /// Cancela las operaciones de la cola y llama a `alTerminar` cuando acabaron o venció el plazo.
  func detenerOperaciones(plazo: TimeInterval, alTerminar: @escaping () -> Void) {
    ColaOperaciones.compartida.activas.forEach { $0.cancelar() }
    let limite = Date().addingTimeInterval(plazo)
    func revisar() {
      // La cola principal también se atiende mientras AppKit espera la respuesta de salida.
      if !ColaOperaciones.compartida.hayActivas || Date() >= limite { return alTerminar() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { revisar() }
    }
    revisar()
  }
  func applicationDidBecomeActive(_ notification: Notification) {
    let cambio = NSPasteboard.general.changeCount
    let corte = EstadoCorte.compartido
    if corte.cambioCorte != cambio && !corte.cortados.isEmpty {
      corte.cortados = []
      corte.cambioCorte = -1
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    if !ventanas.isEmpty {
      guardarSesion()
    }
    relojUbicaciones?.invalidate()
    relojUbicaciones = nil
    Integracion.compartida.terminar()
    GestorInfo.compartido.cerrarTodas()
    GestorVista.compartido.cerrar()
    GestorAjustes.compartido.cerrar()
    GestorRenombreMasivo.compartido.cerrar()
    GestorIrRuta.compartido.cerrar()
    GestorVentanaSynology.compartido.cerrar()
    GestorSynology.compartido.cerrarSesionEfimera()
    for (nav, _) in ventanas { nav.detener() }
  }
  func verificarAccesibilidadInicial() {
    guard NSApp.activationPolicy() == .regular else { return }
    var ajustes = AjustesApp.leer()
    guard !AXIsProcessTrusted(), ajustes.preguntarAccesibilidad,
      !UserDefaults.standard.bool(forKey: "accesibilidad.omitida")
    else { return }
    let alerta = NSAlert()
    alerta.messageText = tr("Permiso de Accesibilidad")
    alerta.informativeText = tr(
      "Bespoke Files usa Accesibilidad para abrir la ventana nativa «Conectar al servidor» (⌘K) de Finder y para la prueba opcional de integración con Finder. Puedes autorizarlo ahora o hacerlo más tarde.")
    alerta.addButton(withTitle: tr("Abrir Accesibilidad…"))
    alerta.addButton(withTitle: tr("Más tarde"))
    alerta.addButton(withTitle: tr("No volver a preguntar"))
    let respuesta = alerta.runModal()
    if respuesta == .alertFirstButtonReturn {
      _ = AXIsProcessTrustedWithOptions(
        [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
      {
        NSWorkspace.shared.open(url)
      }
    } else if respuesta == .alertThirdButtonReturn {
      ajustes.preguntarAccesibilidad = false
      ajustes.guardar()
      NotificationCenter.default.post(name: Navegador.cambioCompartido, object: nil)
    }
  }
}
