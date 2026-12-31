// SPDX-License-Identifier: MIT
import AppKit
import Darwin

extension Pruebas {
  static func probarMotor14() throws {
    let base = raiz.appendingPathComponent("motor14", isDirectory: true)
    let vol = raiz.appendingPathComponent("Vol14", isDirectory: true)
    let imagen = raiz.appendingPathComponent("motor14.dmg")
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    try fm.createDirectory(at: vol, withIntermediateDirectories: true)
    verificar(
      dxHdiutil([
        "create", "-quiet", "-size", "64m", "-fs", "APFS", "-volname", "BF14", imagen.path,
      ]) == 0
        && dxHdiutil([
          "attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", vol.path, imagen.path,
        ]) == 0
        && !Operaciones.mismoVolumen(base, vol), "Segundo volumen de prueba para traslados")
    var montado = true
    defer { if montado { dxDesmontar(vol) } }
    var fallos = 0
    func comprobar(_ ok: Bool, _ texto: String) {
      if !ok { fallos += 1 }
      print((ok ? "OK · " : "FALLÓ · ") + texto)
      fflush(stdout)
    }
    let padre = base.appendingPathComponent("Grupo", isDirectory: true)
    let archivo = padre.appendingPathComponent("Uno.txt")
    try dxEscribir(archivo, "uno")
    let fecha = Date(timeIntervalSince1970: 1_543_200_000)
    for item in [archivo, padre] {
      try fm.setAttributes(
        [.creationDate: fecha, .modificationDate: fecha.addingTimeInterval(200)],
        ofItemAtPath: item.path)
    }
    let grupo = vol.appendingPathComponent("Grupo", isDirectory: true)
    func fechas(_ url: URL) -> Bool {
      guard let s = try? fm.attributesOfItem(atPath: url.path),
        let c = s[.creationDate] as? Date, let m = s[.modificationDate] as? Date
      else { return false }
      return abs(c.timeIntervalSince(fecha)) < 1 && abs(m.timeIntervalSince(fecha) - 200) < 1
    }
    let mov = Operaciones.ejecutar(.mover(vol), sobre: [padre])
    comprobar(
      mov.errores.isEmpty && fechas(grupo) && fechas(grupo.appendingPathComponent("Uno.txt")),
      "Mover entre volúmenes conserva fechas de archivo y directorio")
    let cancelado = Operaciones.ejecutar(
      .deshacer(mov.cambios), sobre: [], politica: .omitir,
      cancelado: { true })
    comprobar(
      cancelado.pendientes.count == 1 && !Operaciones.existeEnDisco(padre)
        && Operaciones.existeEnDisco(grupo),
      "Cancelar Deshacer deja el traslado pendiente sin mover datos")
    if cancelado.cambios.isEmpty {
      let des = Operaciones.ejecutar(.deshacer(mov.cambios), sobre: [])
      let reh = Operaciones.ejecutar(.rehacer(des.cambios), sobre: [])
      comprobar(
        des.errores.isEmpty && reh.errores.isEmpty && fechas(grupo)
          && dxTexto(grupo.appendingPathComponent("Uno.txt")) == "uno",
        "Deshacer y rehacer entre discos conserva datos y fechas")
    }
    let local = base.appendingPathComponent("Local", isDirectory: true)
    try fm.createDirectory(at: local, withIntermediateDirectories: true)
    let lista = ["a", "b", "c"].map { base.appendingPathComponent($0) }
    for x in lista { try dxEscribir(x, x.lastPathComponent) }
    let m = Operaciones.ejecutar(.mover(local), sobre: lista)
    let u = Operaciones.ejecutar(.deshacer(m.cambios), sobre: [])
    let obstaculo = local.appendingPathComponent("b")
    try dxEscribir(obstaculo, "ajeno")
    var h = [[Traslado]]()
    var r = [u.cambios]
    let op = Operacion.rehacer(u.cambios)
    let mitad = Operaciones.ejecutar(op, sobre: [])
    Operaciones.anotarHistorial(op, mitad, historial: &h, rehacer: &r)
    comprobar(
      mitad.errores.count == 1 && h.last?.count == 1 && r.last?.count == 2
        && dxTexto(obstaculo) == "ajeno" && dxTexto(lista[2]) == "c",
      "Rehacer parcial se detiene en la colisión y divide el historial")
    try fm.removeItem(at: obstaculo)
    let reintento = Operacion.rehacer(r.last ?? [])
    let terminado = Operaciones.ejecutar(reintento, sobre: [])
    Operaciones.anotarHistorial(reintento, terminado, historial: &h, rehacer: &r)
    comprobar(
      terminado.errores.isEmpty && h.count == 2 && r.isEmpty && dxTexto(obstaculo) == "b",
      "Reintentar Rehacer ejecuta solo lo pendiente")
    let mutable = base.appendingPathComponent("Cambio.txt")
    try dxEscribir(mutable, "original")
    var cambio = false
    let res = Operaciones.ejecutar(
      .mover(vol), sobre: [mutable], politica: .omitir,
      alAvanzar: { _, bytes, _ in
        if !cambio && bytes > 0 {
          cambio = true
          try? Data("edición".utf8).write(to: mutable, options: .atomic)
        }
      })
    comprobar(
      cambio && !res.errores.isEmpty && dxTexto(mutable) == "edición" && res.completados.isEmpty,
      "Una edición concurrente del original se conserva al mover")
    var pendiente: TemporalCopia? = try TemporalCopia(para: vol.appendingPathComponent("pendiente"))
    let carpetaPendiente = pendiente!.carpeta
    try dxEscribir(pendiente!.contenido, "parcial")
    let perdido = base.appendingPathComponent("Desconexión.bin")
    try Data(count: 4 << 20).write(to: perdido)
    let limite = DispatchWorkItem {
      print("FALLÓ · El traslado quedó bloqueado tras perder el volumen")
      exit(1)
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limite)
    let corte = Operaciones.ejecutar(
      .mover(vol), sobre: [perdido], politica: .omitir,
      alAvanzar: { _, bytes, _ in
        if montado && bytes > 0 {
          montado = dxHdiutil(["detach", "-quiet", "-force", vol.path]) != 0
        }
      })
    limite.cancel()
    comprobar(
      !montado && !corte.errores.isEmpty && corte.completados.isEmpty
        && (try? Data(contentsOf: perdido)) == Data(count: 4 << 20),
      "Al desconectar el volumen durante la copia se conserva el original íntegro")
    pendiente = nil
    TemporalCopia.recuperar()
    if !montado {
      try fm.createDirectory(at: vol, withIntermediateDirectories: true)
      montado =
        dxHdiutil([
          "attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", vol.path, imagen.path,
        ]) == 0
      let estaba = Operaciones.existeEnDisco(carpetaPendiente)
      TemporalCopia.recuperar()
      comprobar(
        montado && estaba && !Operaciones.existeEnDisco(carpetaPendiente)
          && dxNombres(vol).allSatisfy { !$0.hasPrefix(".archivos-tmp-") }
          && dxTexto(grupo.appendingPathComponent("Uno.txt")) == "uno",
        "Al reconectar se recuperan los temporales del volumen ausente sin tocar las copias completas"
      )
    }
    verificar(fallos == 0, "Motor 1.4 sin errores")
  }
}

extension NSWindow {
  static var arrastresAnotados = 0
  @objc func anotarArrastre(with event: NSEvent) { Self.arrastresAnotados += 1 }
}

extension Pruebas {
  static func probarBarra14() throws {
    let base = raiz.appendingPathComponent("Barra14", isDirectory: true)
    let uno = base.appendingPathComponent("Primero", isDirectory: true)
    let dos = base.appendingPathComponent("Segundo", isDirectory: true)
    let doc = base.appendingPathComponent("Archivo.txt")
    for carpeta in [uno, dos] {
      try fm.createDirectory(at: carpeta, withIntermediateDirectories: true)
    }
    try dxEscribir(doc, "original")
    let valores = UserDefaults(suiteName: suite + ".barra14")!
    valores.set([String](), forKey: "favoritos")
    let n = Navegador(base, prefs: Preferencias(valores))
    let titulo = FilaLateral(.favoritos)
    let marco = MarcoLateral(fila: titulo, rect: CGRect(x: 7, y: 40, width: 200, height: 22))
    let vacia = MarcoLateral.insercion([marco], origen: nil, y: 200)!
    verificar(
      n.gruposVisibles.contains(.favoritos) && vacia.y == 62,
      "Favoritos vacío sigue recibiendo accesos")
    let proveedores = [uno, dos].map { NSItemProvider(object: $0 as NSURL) }
    var recibidas = [URL]()
    extraerURLs(proveedores) { recibidas = $0 }
    let espera = Date().addingTimeInterval(4)
    while recibidas.isEmpty && Date() < espera {
      RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
    verificar(
      recibidas.map(\.clave) == [uno.clave, dos.clave],
      "Las URL del arrastre conservan el orden de los proveedores")
    n.insertarFavoritos(recibidas.map(Navegador.acceso), en: vacia)
    func filas() -> [MarcoLateral] {
      [marco]
        + n.favoritos.enumerated().map { i, u in
          MarcoLateral(
            fila: FilaLateral(.favoritos, u),
            rect: CGRect(x: 7, y: 62 + i * 28, width: 200, height: 28))
        }
    }
    let medio = MarcoLateral.insercion(filas(), origen: nil, y: 80)!
    verificar(
      medio.y == 90 && medio.destino.ruta == dos.clave, "La barra de inserción cae entre las filas")
    n.insertarFavoritos([doc, doc].map(Navegador.acceso), en: medio)
    n.cargarFavoritos()
    verificar(
      n.favoritos.map(\.url) == [uno, doc, dos] && n.favoritos[1].esArchivo,
      "Arrastrar un archivo lo fija en posición sin duplicarlo y persiste el tipo")
    let segundo = filas()[3].fila
    n.lateral.nombrar(segundo, "Alias")
    n.soltarFila(segundo, fuera: false, en: MarcoLateral.insercion(filas(), origen: segundo, y: 30))
    n.cargarFavoritos()
    verificar(
      n.favoritos.map(\.url) == [dos, uno, doc]
        && n.lateral.nombre(.favoritos, n.favoritos[0]) == "Alias",
      "Reordenar arriba conserva el alias al recargar")
    n.soltarFila(
      segundo, fuera: false, en: MarcoLateral.insercion(filas(), origen: segundo, y: 300))
    verificar(n.favoritos.map(\.url) == [uno, doc, dos], "Reordenar al final sigue la misma línea")
    n.soltarFila(filas()[2].fila, fuera: true, en: nil)
    n.soltarFila(FilaLateral(.discos, n.favoritos[0]), fuera: true, en: nil)
    n.cargarFavoritos()
    verificar(
      n.favoritos.map(\.url) == [uno, dos] && dxTexto(doc) == "original" && dxNombres(uno).isEmpty,
      "Sacar de la barra solo quita el acceso y respeta otras secciones")
    let ventana = crearVentana(n, guardar: false)
    defer {
      n.detener()
      ventana.close()
    }
    n.entrar()
    esperar(n)
    ventana.alphaValue = 0
    ventana.ignoresMouseEvents = true
    ventana.orderBack(nil)
    ventana.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    func enviar(_ tipo: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
      let e = NSEvent.mouseEvent(
        with: tipo, location: NSPoint(x: x, y: ventana.frame.height - y),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: ventana.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
      NSApp.sendEvent(e)
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    // La ventana se arrastra desde cualquier parte vacía de la barra, nunca desde una fila o un título.
    // macOS puede quedarse con el mouseUp: por eso no se envía, y el reordenamiento que sigue debe andar igual.
    let mover = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.performDrag(with:)))!
    let anotar = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.anotarArrastre(with:)))!
    method_exchangeImplementations(mover, anotar)
    defer { method_exchangeImplementations(mover, anotar) }
    NSWindow.arrastresAnotados = 0
    enviar(.leftMouseDown, 100, ventana.frame.height - 30)
    enviar(.leftMouseDragged, 130, ventana.frame.height - 60)
    verificar(NSWindow.arrastresAnotados == 1, "Arrastrar el espacio vacío de la barra mueve la ventana")
    enviar(.leftMouseDown, 8, 81)
    enviar(.leftMouseUp, 8, 81)
    verificar(NSWindow.arrastresAnotados == 2, "El margen junto a las filas también mueve la ventana")
    // Arriba: la franja de los botones entera (5 a 37 pt) y lo vacío junto al título de una sección.
    let gruposAntes = n.gruposVisibles
    for (x, y) in [(120.0, 8.0), (120, 20), (120, 34), (160, 42), (160, 56)] {
      NSWindow.arrastresAnotados = 0
      enviar(.leftMouseDown, x, y)
      enviar(.leftMouseDragged, x, y + 40)
      enviar(.leftMouseDragged, x, 190)
      enviar(.leftMouseUp, x, 190)
      verificar(
        NSWindow.arrastresAnotados > 0 && n.gruposVisibles == gruposAntes,
        "Arrastrar desde arriba de la barra mueve la ventana · y=\(Int(y))")
    }
    NSWindow.arrastresAnotados = 0
    enviar(.leftMouseDown, 70, 81)
    enviar(.leftMouseDragged, 70, 91)
    enviar(.leftMouseDragged, 70, 118)
    try guardar(ventana, "arrastre-lateral14")
    enviar(.leftMouseUp, 70, 118)
    verificar(
      n.favoritos.map(\.url) == [dos, uno] && n.url == base,
      "Arrastre real en la ventana reordena sin navegar")
    enviar(.leftMouseDown, 40, 56)
    enviar(.leftMouseDragged, 40, 90)
    enviar(.leftMouseDragged, 40, 185)
    enviar(.leftMouseUp, 40, 185)
    verificar(n.gruposVisibles != gruposAntes, "Arrastrar el nombre de una sección la sigue reordenando")
    n.mover(FilaLateral(.favoritos), FilaLateral(n.gruposVisibles[0]), despues: false)
    verificar(n.gruposVisibles == gruposAntes, "La sección vuelve a su lugar")
    enviar(.leftMouseDown, 40, 56)
    enviar(.leftMouseUp, 40, 56)
    verificar(NSWindow.arrastresAnotados == 0, "Las filas y los títulos de la barra no mueven la ventana")
    enviar(.leftMouseDown, 70, 81)
    enviar(.leftMouseDragged, 100, 81)
    enviar(.leftMouseDragged, 340, 81)
    NSApp.sendEvent(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: ventana.windowNumber,
        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false,
        keyCode: 53)!)
    enviar(.leftMouseUp, 340, 81)
    verificar(
      n.favoritos.map(\.url) == [dos, uno],
      "Escape conserva el favorito al cancelar fuera de la barra")
    enviar(.leftMouseDown, 70, 81)
    enviar(.leftMouseDragged, 100, 81)
    enviar(.leftMouseDragged, 340, 81)
    enviar(.leftMouseUp, 340, 81)
    verificar(
      n.favoritos.map(\.url) == [uno] && fm.fileExists(atPath: dos.path),
      "Soltar fuera de la barra en la ventana quita el favorito, la carpeta queda")
    enviar(.leftMouseDown, 70, 81)
    enviar(.leftMouseUp, 70, 81)
    esperar(n)
    verificar(n.url.clave == uno.clave, "Un clic normal sigue abriendo el favorito")
  }
}
