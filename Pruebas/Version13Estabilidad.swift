// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  // Deja que SwiftUI y AppKit apliquen los cambios pendientes de una ventana que no está en pantalla.
  private static func asentar(_ w: NSWindow) {
    let host = w.contentView!.superview!
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    host.layoutSubtreeIfNeeded()
  }
  private static func girar(_ segundos: TimeInterval, hasta: () -> Bool = { false }) {
    let limite = Date().addingTimeInterval(segundos)
    while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  }

  static func probarVersion13Estabilidad() throws {
    let nombreSuite = suite + ".v13e"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let prefsE = Preferencias(valores)
    let contador = NSLock()

    // 9. Cambiar el orden conserva a la vista lo seleccionado.
    let dir = raiz.appendingPathComponent("V13Orden", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    for i in 0..<80 { try Data().write(to: dir.appendingPathComponent(String(format: "f%02d.txt", i))) }
    let n9 = Navegador(dir, prefs: prefsE)
    let w9 = crearVentana(n9, guardar: false)
    w9.setContentSize(NSSize(width: 760, height: 480))
    n9.entrar()
    esperar(n9)
    let elegido = dir.appendingPathComponent("f05.txt")
    n9.seleccion = [elegido]
    asentar(w9)
    n9.ordenar(.nombre, ascendente: false)
    asentar(w9)
    let i9 = n9.visibles.firstIndex { $0.url.clave == elegido.clave } ?? 0
    verificar(
      i9 > 60 && n9.panel.map { $0.visibleRect.intersects($0.caja(i9)) } == true,
      "V13: cambiar el orden deja a la vista el elemento seleccionado")

    // 8. Una ruta directa que termina tarde no mueve la ventana si ya se navegó a otra parte.
    n9.abrirRutaDirecta(a.path)
    n9.ir(b)
    esperar(n9)
    girar(0.3)
    esperar(n9)
    verificar(
      n9.url.clave == b.clave,
      "V13: una ruta directa que llega tarde no mueve la ventana si ya se navegó a otra parte")
    n9.abrirRutaDirecta(a.path)
    girar(2) { n9.url.clave == a.clave }
    esperar(n9)
    verificar(n9.url.clave == a.clave, "V13: sin otra navegación, la ruta directa sí lleva a su carpeta")
    n9.detener()
    w9.close()

    // 1. Navegar, abrir pestañas, restaurar la sesión y recibir rutas no consultan el disco en el hilo principal.
    let real = raiz.appendingPathComponent("V13Real", isDirectory: true)
    try fm.createDirectory(at: real, withIntermediateDirectories: true)
    let doc = real.appendingPathComponent("doc.txt")
    try Data("doc".utf8).write(to: doc)
    let enlace = raiz.appendingPathComponent("V13Enlace")
    try fm.createSymbolicLink(at: enlace, withDestinationURL: real)
    var enMain = [String]()
    Entrada.consultaDeRuta = { u in if Thread.isMainThread { enMain.append(u.path) } }
    let n1 = Navegador(enlace, prefs: prefsE)
    n1.entrar()
    esperar(n1)
    let resuelta = n1.url.clave == real.clave && n1.visibles.count == 1
    n1.ir(a)
    esperar(n1)
    n1.abrirPestana(enlace, reutilizar: false)
    esperar(n1)
    let resueltaPestana = n1.url.clave == real.clave
    n1.detener()
    let app1 = Aplicacion()
    app1.sesionDefaults = valores
    let sesion = [
      SesionVentana(x: 80, y: 80, ancho: 900, alto: 600, pestanas: [enlace.path, b.path], indice: 0)
    ]
    valores.set(try JSONEncoder().encode(sesion), forKey: Aplicacion.llaveSesion)
    let restaurada = app1.restaurarSesionGuardada()
    let nav1 = app1.ventanas.first?.navegador
    if let nav1 { esperar(nav1) }
    app1.recibir([URL(fileURLWithPath: doc.path, isDirectory: false)])
    girar(3) { nav1?.seleccion == [doc] || nav1?.seleccion.first?.lastPathComponent == "doc.txt" }
    if let nav1 { esperar(nav1) }
    Entrada.consultaDeRuta = nil
    verificar(
      resuelta && resueltaPestana && restaurada && nav1?.url.clave == real.clave
        && nav1?.pestanas.count == 2,
      "V13: los enlaces a carpetas se resuelven al cargar, también al restaurar la sesión y al recibir rutas")
    verificar(
      enMain.isEmpty,
      "V13: navegar, abrir pestañas, restaurar la sesión y recibir rutas no consultan el disco en el hilo principal (\(enMain.count) consultas)"
    )
    let paquetes = raiz.appendingPathComponent("V13Paquetes", isDirectory: true)
    let paquete = paquetes.appendingPathComponent("Informe.app", isDirectory: true)
    try fm.createDirectory(at: paquete, withIntermediateDirectories: true)
    app1.recibir([paquete])
    girar(3) { nav1?.url.clave == paquetes.clave || nav1?.url.clave == paquete.clave }
    if let nav1 { esperar(nav1) }
    verificar(
      nav1?.url.clave == paquetes.clave && nav1?.seleccion.map { $0.clave } == [paquete.clave],
      "V13: un paquete recibido se muestra seleccionado en su carpeta, sin entrar en él")
    for (_, w) in app1.ventanas { w.close() }
    let n0 = Navegador(raiz.appendingPathComponent("V13NoExiste", isDirectory: true), prefs: prefsE)
    n0.entrar()
    girar(6) { !n0.esperando }
    verificar(
      n0.url.clave == fm.homeDirectoryForCurrentUser.clave && n0.error == nil,
      "V13: una carpeta guardada que ya no existe abre la carpeta personal al cargarla")
    n0.detener()

    // 2. Con un montaje colgado, las consultas de ubicaciones y las recargas no se acumulan.
    let sonda = SondaUbicaciones.compartida
    let leerVolumenesPrevio = sonda.leerVolumenes
    var lecturas = 0
    let paso = DispatchSemaphore(value: 0)
    sonda.leerVolumenes = {
      contador.lock()
      lecturas += 1
      contador.unlock()
      paso.wait()
      return ([], [])
    }
    let n2 = Navegador(dir, prefs: prefsE)
    let app2 = Aplicacion()
    for _ in 0..<4 {
      n2.actualizarUbicaciones()
      app2.consultarUbicaciones()
    }
    girar(3) { contador.withLock { lecturas } >= 1 }
    girar(0.3)
    let lanzadas = contador.withLock { lecturas }
    paso.signal()
    girar(2) { contador.withLock { lecturas } >= 2 }
    paso.signal()
    girar(0.3)
    sonda.leerVolumenes = leerVolumenesPrevio
    verificar(lanzadas == 1, "V13: con una consulta de ubicaciones colgada no se lanza otra (\(lanzadas))")
    verificar(
      contador.withLock { lecturas } == 2,
      "V13: las peticiones que llegaron durante la consulta se atienden con una sola pasada más")

    var cargas = 0
    let pasoCarga = DispatchSemaphore(value: 0)
    Entrada.consultaDeRuta = { u in
      guard u.clave == dir.clave, !Thread.isMainThread else { return }
      contador.lock()
      cargas += 1
      contador.unlock()
      pasoCarga.wait()
    }
    n2.entrar()
    for _ in 0..<4 { n2.cargar() }
    girar(3) { contador.withLock { cargas } >= 1 }
    girar(0.3)
    let cargasLanzadas = contador.withLock { cargas }
    pasoCarga.signal()
    girar(2) { contador.withLock { cargas } >= 2 }
    pasoCarga.signal()
    girar(2) { !n2.esperando }
    let cargasTotales = contador.withLock { cargas }
    Entrada.consultaDeRuta = nil
    for _ in 0..<6 { pasoCarga.signal() }
    verificar(
      cargasLanzadas == 1 && cargasTotales == 2 && !n2.esperando && n2.visibles.count == 80,
      "V13: las recargas de una carpeta que no responde se juntan en una sola lectura más (\(cargasLanzadas))")
    esperar(n2)

    // 6. Los resultados de Spotlight se leen de a un lote, el más reciente, y la búsqueda se pausa sin la ventana activa.
    var leidos = [String]()
    var simultaneas = 0
    var maximo = 0
    let pasoLote = DispatchSemaphore(value: 0)
    Entrada.consultaDeRuta = { u in
      guard !Thread.isMainThread, u.deletingLastPathComponent().clave == dir.clave else { return }
      contador.lock()
      leidos.append(u.lastPathComponent)
      simultaneas += 1
      maximo = max(maximo, simultaneas)
      contador.unlock()
      if u.lastPathComponent == "f00.txt" { pasoLote.wait() }
      contador.lock()
      simultaneas -= 1
      contador.unlock()
    }
    for i in 0..<5 {
      n2.leerResultadosSpotlight(
        [dir.appendingPathComponent(String(format: "f%02d.txt", i))], terminada: true, token: -1)
    }
    girar(3) { contador.withLock { leidos.count } >= 1 }
    girar(0.3)
    pasoLote.signal()
    girar(1) { contador.withLock { leidos.count } >= 2 }
    girar(0.2)
    Entrada.consultaDeRuta = nil
    verificar(
      contador.withLock { maximo == 1 && leidos == ["f00.txt", "f04.txt"] },
      "V13: los resultados de Spotlight se leen de a un lote y solo el más reciente (\(leidos))")
    n2.detener()

    let app6 = Aplicacion()
    let n6 = app6.abrirVentana(dir)
    esperar(n6)
    let w6 = n6.ventana!
    app6.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: w6))
    let pausada = n6.busquedaPausada
    app6.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: w6))
    verificar(
      pausada && !n6.busquedaPausada,
      "V13: la búsqueda deja de actualizarse sin la ventana activa y vuelve al activarla")

    // 7. Cerrar una ventana con una copia en curso se permite y la copia termina; salir pregunta y puede detenerlas.
    let destino7 = raiz.appendingPathComponent("V13Destino", isDirectory: true)
    try fm.createDirectory(at: destino7, withIntermediateDirectories: true)
    let cola = ColaOperaciones.compartida
    let pasoCola = DispatchSemaphore(value: 0)
    let tapon = cola.encolar(titulo: "V13", total: 1) { _ in pasoCola.wait() }
    let copiado = destino7.appendingPathComponent("doc.txt")
    weak var debil: Navegador?
    autoreleasepool {
      let n7 = app6.abrirVentana(dir)
      esperar(n7)
      n7.ejecutar(.copiar(destino7), [doc])
      debil = n7
      n7.ventana?.close()
    }
    girar(0.3)
    pasoCola.signal()
    girar(5) { fm.fileExists(atPath: copiado.path) && debil == nil }
    verificar(
      tapon.estado == .completada && fm.fileExists(atPath: copiado.path),
      "V13: una copia en cola sigue y termina después de cerrar su ventana")
    verificar(debil == nil, "V13: al terminar la copia se libera el navegador de la ventana cerrada")
    n6.iniciarOperacion()
    w6.performClose(nil)
    let permitido = !app6.ventanas.contains { $0.ventana === w6 }
    n6.finalizarOperacion()
    verificar(permitido, "V13: cerrar una ventana con una operación en curso se permite")

    let larga = cola.encolar(titulo: "V13 larga", total: 1) { t in
      while !t.estaCancelada { usleep(10_000) }
    }
    girar(2) { larga.estado == .ejecutando }
    app6.preguntarSalida = { false }
    let respuesta = app6.applicationShouldTerminate(NSApp)
    verificar(
      respuesta == .terminateCancel && larga.estado == .ejecutando,
      "V13: al salir con operaciones en curso se pregunta y «Seguir copiando» no las toca")
    var terminado = false
    app6.detenerOperaciones(plazo: 3) { terminado = true }
    girar(4) { terminado }
    verificar(
      terminado && larga.estado == .cancelada && !cola.hayActivas,
      "V13: «Detener y salir» cancela las operaciones y espera a que terminen antes de salir")
  }
}
