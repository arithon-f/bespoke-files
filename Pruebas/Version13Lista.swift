// SPDX-License-Identifier: MIT
import AppKit

// Arrastre sintético para probar la decisión de soltar sin iniciar una sesión de arrastre real.
private final class ArrastreFalso: NSObject, NSDraggingInfo {
  let draggingPasteboard: NSPasteboard
  let draggingLocation: NSPoint
  weak var draggingDestinationWindow: NSWindow?
  init(_ pb: NSPasteboard, en p: NSPoint, ventana: NSWindow) {
    draggingPasteboard = pb
    draggingLocation = p
    draggingDestinationWindow = ventana
  }
  var draggingSourceOperationMask: NSDragOperation { [.copy, .move] }
  var draggedImageLocation: NSPoint { draggingLocation }
  var draggedImage: NSImage? { nil }
  var draggingSource: Any? { nil }
  var draggingSequenceNumber: Int { 1 }
  func slideDraggedImage(to screenPoint: NSPoint) {}
  var draggingFormation: NSDraggingFormation = .default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  func enumerateDraggingItems(
    options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
    classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }
  func resetSpringLoading() {}
}

extension Pruebas {
  static func probarVersion13Lista() throws {
    let dir = raiz.appendingPathComponent("PruebaLista13", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    for c in ["Carpeta A", "Carpeta B", "Carpeta C"] {
      try fm.createDirectory(at: dir.appendingPathComponent(c), withIntermediateDirectories: true)
    }
    for i in 1...40 {
      try Data(repeating: 65, count: 1000 * i).write(
        to: dir.appendingPathComponent(String(format: "Archivo %02d.txt", i)))
    }
    let suiteL = UserDefaults(suiteName: suite + ".lista13")!
    defer { suiteL.removePersistentDomain(forName: suite + ".lista13") }
    let nav = Navegador(dir, prefs: Preferencias(suiteL))
    let win = crearVentana(nav, guardar: false)
    nav.entrar()
    esperar(nav)
    nav.actualizarVista { $0.miniaturas = false }
    win.setContentSize(NSSize(width: 900, height: 520))
    func asentar() {
      win.contentView?.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.2))
      if let p = nav.panel, let s = p.enclosingScrollView { p.ajustar(s.contentSize) }
    }
    asentar()
    let panel = nav.panel!
    let clip = panel.enclosingScrollView!.contentView

    var fallos = [String]()
    func comprobar(_ ok: Bool, _ texto: String) {
      print((ok ? "OK · " : "FALLÓ · ") + texto)
      if !ok { fallos.append(texto) }
    }
    func raton(
      _ tipo: NSEvent.EventType, _ p: NSPoint, clics: Int = 1, mods: NSEvent.ModifierFlags = []
    ) -> NSEvent {
      NSEvent.mouseEvent(
        with: tipo, location: panel.convert(p, to: nil), modifierFlags: mods,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
        context: nil, eventNumber: 0, clickCount: clics, pressure: 1)!
    }
    func clic(_ p: NSPoint, clics: Int = 1, mods: NSEvent.ModifierFlags = []) {
      panel.mouseDown(with: raton(.leftMouseDown, p, clics: clics, mods: mods))
      panel.mouseUp(with: raton(.leftMouseUp, p, clics: clics, mods: mods))
    }
    func tecla(_ codigo: UInt16, mods: NSEvent.ModifierFlags = []) {
      panel.keyDown(
        with: NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: mods,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
          context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
          keyCode: codigo)!)
    }
    func pausa() { RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.3)) }
    func url(_ i: Int) -> URL { nav.visibles[i].url }
    func indice(_ u: URL) -> Int { nav.visibles.firstIndex { $0.url.clave == u.clave } ?? -1 }
    func indice(_ nombre: String) -> Int { nav.visibles.firstIndex { $0.nombre == nombre } ?? -1 }
    func enNombre(_ i: Int) -> NSPoint { NSPoint(x: 46, y: panel.caja(i).midY) }
    func enVacio(_ i: Int) -> NSPoint { NSPoint(x: 300, y: panel.caja(i).midY) }
    func recargar() {
      nav.cargar()
      esperar(nav)
      asentar()
    }

    // 1. Lista: la parte vacía de la fila inicia un recuadro; el clic simple sigue seleccionando.
    comprobar(
      nav.visibles.count == 43 && panel.enContenido(5, enNombre(5))
        && !panel.enContenido(5, enVacio(5)),
      "Lista: el nombre cuenta como contenido y la parte vacía de la fila no")
    if !panel.enContenido(5, enVacio(5)) {
      nav.seleccion = []
      panel.mouseDown(with: raton(.leftMouseDown, enVacio(5)))
      comprobar(nav.seleccion == [url(5)], "Lista: un clic en la parte vacía de una fila la selecciona")
      panel.mouseDragged(with: raton(.leftMouseDragged, enVacio(8)))
      panel.mouseUp(with: raton(.leftMouseUp, enVacio(8)))
      comprobar(
        nav.seleccion == Set((5...8).map(url)),
        "Lista: arrastrar desde la parte vacía de una fila dibuja un recuadro de selección")
      clic(enNombre(5))
      panel.mouseDown(with: raton(.leftMouseDown, enVacio(8), mods: .shift))
      let temblor = NSPoint(x: enVacio(8).x + 1, y: enVacio(8).y)
      panel.mouseDragged(with: raton(.leftMouseDragged, temblor, mods: .shift))
      panel.mouseUp(with: raton(.leftMouseUp, temblor, mods: .shift))
      comprobar(
        nav.seleccion == Set((5...8).map(url)),
        "⇧clic en la parte vacía de una fila extiende aunque el puntero tiemble")
    }

    // 2. El ancla de ⇧ y el cursor sobreviven a las recargas.
    clic(enNombre(5))
    let ancla = url(5)
    try Data("0".utf8).write(to: dir.appendingPathComponent("Archivo 00.txt"))
    recargar()
    let ia = indice(ancla)
    clic(enNombre(ia + 3), mods: .shift)
    comprobar(
      ia == 6 && nav.seleccion == Set((ia...ia + 3).map(url)),
      "⇧clic extiende desde el ancla aunque la carpeta se haya recargado")
    clic(enNombre(10))
    let actual = url(10)
    try fm.removeItem(at: dir.appendingPathComponent("Archivo 00.txt"))
    recargar()
    let ic = indice(actual)
    tecla(125, mods: .shift)
    comprobar(
      ic == 9 && nav.seleccion == [url(ic), url(ic + 1)],
      "⇧↓ extiende desde el cursor aunque la carpeta se haya recargado")
    clic(enNombre(5))
    nav.seleccion = [url(20)]
    recargar()
    tecla(125)
    comprobar(nav.seleccion == [url(21)], "Tras una selección hecha fuera de la lista, ↓ parte de ella")
    clic(enNombre(5))
    nav.seleccion = [url(20)]
    recargar()
    clic(enNombre(22), mods: .shift)
    comprobar(
      nav.seleccion == Set((20...22).map(url)),
      "Tras una selección hecha fuera de la lista, ⇧clic extiende desde ella")

    // 3. Doble clic sobre una selección múltiple abre todos los elementos.
    let pestanas = nav.pestanas.count
    nav.seleccion = Set((0...2).map(url))
    clic(enNombre(1))
    clic(enNombre(1), clics: 2)
    comprobar(
      nav.pestanas.count == pestanas + 3,
      "Doble clic sobre una selección múltiple abre todos los seleccionados")
    while nav.pestanas.count > pestanas { nav.cerrar(nav.pestanas.count - 1) }
    nav.elegir(0)
    nav.ir(dir)
    esperar(nav)
    asentar()

    // 4. Primer clic en una ventana de fondo.
    let primero = raton(.leftMouseDown, enNombre(4))
    comprobar(panel.acceptsFirstMouse(for: primero), "El primer clic en una ventana de fondo llega a la lista")
    nav.seleccion = []
    panel.mouseDown(with: primero)
    panel.mouseUp(with: raton(.leftMouseUp, enNombre(4)))
    comprobar(nav.seleccion == [url(4)], "El primer clic en una ventana de fondo selecciona el elemento")

    // 6. Renombrar con un clic pausado sobre el nombre.
    clic(enNombre(7))
    pausa()
    clic(enNombre(7))
    pausa()
    comprobar(
      panel.editorRenombre != nil && nav.seleccion == [url(7)],
      "Un clic pausado sobre el nombre del único seleccionado inicia el renombrado")
    panel.cancelarRenombre()
    clic(NSPoint(x: 22, y: panel.caja(7).midY))
    pausa()
    comprobar(panel.editorRenombre == nil, "Un clic pausado sobre el ícono no renombra")
    let activador = raton(.leftMouseDown, enNombre(7))
    _ = panel.acceptsFirstMouse(for: activador)
    panel.mouseDown(with: activador)
    panel.mouseUp(with: raton(.leftMouseUp, enNombre(7)))
    pausa()
    comprobar(panel.editorRenombre == nil, "El clic que activa la ventana no renombra")
    clic(enNombre(0))
    pausa()
    let carpetaA = url(0)
    clic(enNombre(0))
    clic(enNombre(0), clics: 2)
    esperar(nav)
    pausa()
    comprobar(
      panel.editorRenombre == nil && nav.url.clave == carpetaA.clave,
      "Un doble clic sobre el nombre abre y no renombra")
    panel.cancelarRenombre()
    nav.ir(dir)
    esperar(nav)
    asentar()

    // 5. Teclado en la lista.
    clic(enNombre(5))
    let sel = nav.seleccion
    tecla(123)
    tecla(124)
    tecla(124, mods: .command)
    tecla(123, mods: .command)
    comprobar(nav.seleccion == sel, "En la lista, ← y → (también con ⌘) no cambian la selección")
    panel.movimientoReducidoFijo = true
    tecla(119)
    comprobar(
      nav.seleccion == sel && clip.bounds.minY > 0
        && abs(clip.bounds.maxY - panel.frame.height) < 1,
      "Fin lleva la vista al final sin cambiar la selección")
    tecla(115)
    comprobar(nav.seleccion == sel && clip.bounds.minY == 0, "Inicio vuelve arriba sin cambiar la selección")

    // 8. Reducir movimiento.
    clip.setBoundsOrigin(.zero)
    tecla(121)
    comprobar(clip.bounds.minY > 0, "Con Reducir movimiento, Av Pág desplaza sin animación")
    panel.movimientoReducidoFijo = false
    clip.setBoundsOrigin(.zero)
    tecla(121)
    let alInstante = clip.bounds.minY
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    // Con la pantalla apagada las animaciones no avanzan: no hay nada que comprobar.
    if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
      print("OMITIDA · Sin Reducir movimiento, Av Pág se anima (pantalla apagada)")
    } else {
      comprobar(alInstante == 0 && clip.bounds.minY > 0, "Sin Reducir movimiento, Av Pág se anima")
    }
    panel.movimientoReducidoFijo = nil
    clip.setBoundsOrigin(.zero)

    // 5. ⌥arrastrar dentro de la misma carpeta duplica.
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let origen = url(indice("Archivo 01.txt"))
    pb.clearContents()
    pb.writeObjects([origen as NSURL])
    let info = ArrastreFalso(pb, en: panel.convert(enVacio(10), to: nil), ventana: win)
    panel.modificadoresFijos = []
    comprobar(panel.draggingEntered(info) == [], "Sin ⌥, soltar en la misma carpeta no hace nada")
    panel.draggingExited(info)
    panel.modificadoresFijos = .option
    let op = panel.draggingEntered(info)
    let hecho = panel.performDragOperation(info)
    let copia = dir.appendingPathComponent("Archivo 01 copia.txt")
    let limite = Date().addingTimeInterval(4)
    while !fm.fileExists(atPath: copia.path) && Date() < limite {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    esperar(nav)
    comprobar(
      op == .copy && hecho && fm.fileExists(atPath: copia.path) && fm.fileExists(atPath: origen.path),
      "⌥arrastrar dentro de la misma carpeta duplica")
    panel.modificadoresFijos = nil
    try? fm.removeItem(at: copia)
    recargar()

    // 7. VoiceOver en la lista.
    let filas = (panel.accessibilityRows() ?? []).compactMap { $0 as? NSAccessibilityElement }
    let dibujadas = Int(clip.bounds.height / panel.paso) + 1
    comprobar(
      panel.isAccessibilityElement() && panel.accessibilityRole() == .table
        && filas.count == nav.visibles.count && filas.count > dibujadas
        && (panel.accessibilityChildren() ?? []).count == filas.count,
      "VoiceOver recorre la lista entera como tabla aunque solo se dibujen las filas visibles")
    if filas.count == nav.visibles.count {
    let i9 = indice("Archivo 09.txt")
    let e9 = nav.visibles[i9]
    let etiqueta = filas[i9].accessibilityLabel() ?? ""
    comprobar(
      filas[i9].accessibilityRole() == .row && etiqueta.hasPrefix("Archivo 09.txt")
        && etiqueta.contains(e9.clase) && etiqueta.contains(legible(Int64(e9.bytes)))
        && etiqueta.contains(Columna.fecha.titulo),
      "Cada fila dice su nombre, su tipo, su fecha y su tamaño: «\(etiqueta)»")
    comprobar(
      filas[i9].accessibilityFrame() == NSAccessibility.screenRect(fromView: panel, rect: panel.caja(i9))
        && (filas[i9].accessibilityParent() as AnyObject?) === panel,
      "Cada fila tiene su marco en pantalla y a la lista como padre")
    nav.seleccion = [url(i9)]
    let elegidas = (panel.accessibilitySelectedRows() ?? []).compactMap { $0 as? NSAccessibilityElement }
    comprobar(
      elegidas.count == 1 && elegidas[0] === filas[i9] && filas[i9].isAccessibilitySelected()
        && !filas[3].isAccessibilitySelected(),
      "VoiceOver ve la selección")
    let foco = panel.accessibilityFocusedUIElement as? NSAccessibilityElement
    comprobar(foco === filas[i9], "El foco de VoiceOver sigue a la selección")
    let ultima = filas[filas.count - 1]
    ultima.setAccessibilityFocused(true)
    comprobar(
      nav.seleccion == [url(filas.count - 1)]
        && panel.visibleRect.intersects(panel.caja(filas.count - 1)),
      "Mover el foco de VoiceOver a una fila fuera de la vista la selecciona y la muestra")
    filas[3].setAccessibilitySelected(true)
    comprobar(nav.seleccion == [url(3)], "Seleccionar una fila desde VoiceOver cambia la selección")
    panel.setAccessibilitySelectedRows([filas[4], filas[5]])
    comprobar(nav.seleccion == [url(4), url(5)], "VoiceOver puede elegir varias filas")
    try Data("0".utf8).write(to: dir.appendingPathComponent("Archivo 00.txt"))
    recargar()
    let filas2 = (panel.accessibilityRows() ?? []).compactMap { $0 as? NSAccessibilityElement }
    comprobar(
      filas2.count == filas.count + 1 && filas2[indice("Archivo 09.txt")] === filas[i9],
      "Cada archivo conserva su elemento de accesibilidad al recargar")
    comprobar(
      [
        #selector(NSAccessibilityElement.accessibilityPerformShowMenu),
        #selector(NSAccessibilityElement.accessibilityPerformPress),
      ].allSatisfy {
        type(of: filas[0]).instanceMethod(for: $0) != NSAccessibilityElement.instanceMethod(for: $0)
      },
      "Cada fila ofrece las acciones de abrir y mostrar el menú")
    panel.iniciarRenombre(url(5))
    comprobar(
      (panel.accessibilityChildren() ?? []).contains { ($0 as AnyObject) === panel.editorRenombre },
      "El campo de renombrado sigue siendo accesible")
    panel.cancelarRenombre()
    }

    // 8. Aumentar contraste.
    nav.modo(true)
    asentar()
    let i4 = 4
    nav.seleccion = [url(i4)]
    let r4 = panel.caja(i4)
    let lado = panel.ladoIcono
    func brillo(_ contraste: Bool?) -> CGFloat {
      panel.contrasteFijo = contraste
      let rep = panel.bitmapImageRepForCachingDisplay(in: r4)!
      panel.cacheDisplay(in: r4, to: rep)
      let s = CGFloat(rep.pixelsWide) / r4.width
      let x = r4.midX - lado / 2 - 1 - r4.minX
      let y = lado / 2
      return rep.colorAt(x: Int(x * s), y: Int(y * s))?.usingColorSpace(.sRGB)?.brightnessComponent ?? -1
    }
    let normal = brillo(nil)
    let apagado = brillo(false)
    let reforzado = brillo(true)
    panel.contrasteFijo = nil
    comprobar(
      normal == apagado && reforzado > apagado + 0.05,
      "Con Aumentar contraste se refuerza el borde del ícono seleccionado (\(apagado) → \(reforzado))")

    // 1. Cuadrícula: el elemento es el ícono y la etiqueta.
    let celdaCarpeta = panel.caja(0)
    let borde = NSPoint(x: celdaCarpeta.minX + 4, y: celdaCarpeta.midY)
    let espacio = ArrastreFalso(pb, en: panel.convert(borde, to: nil), ventana: win)
    panel.modificadoresFijos = []
    comprobar(panel.draggingEntered(espacio) == [],
      "Soltar entre íconos no mueve el archivo a la carpeta vecina")
    panel.draggingExited(espacio)
    let centro = NSPoint(x: celdaCarpeta.midX, y: celdaCarpeta.minY + lado / 2)
    let sobre = ArrastreFalso(pb, en: panel.convert(centro, to: nil), ventana: win)
    comprobar(panel.draggingEntered(sobre) == .move, "Soltar encima del ícono sí entra en la carpeta")
    panel.draggingExited(sobre)
    panel.modificadoresFijos = nil
    let hueco = NSPoint(x: r4.minX + 3, y: r4.minY + 3)
    nav.seleccion = [url(i4)]
    panel.mouseDown(with: raton(.leftMouseDown, hueco))
    comprobar(nav.seleccion.isEmpty, "Cuadrícula: un clic entre íconos deselecciona")
    if nav.seleccion.isEmpty {
      panel.mouseDragged(with: raton(.leftMouseDragged, NSPoint(x: r4.minX + 8, y: r4.minY + 20)))
      let sinTocar = nav.seleccion.isEmpty
      panel.mouseDragged(with: raton(.leftMouseDragged, NSPoint(x: r4.midX, y: r4.minY + lado / 2)))
      panel.mouseUp(with: raton(.leftMouseUp, NSPoint(x: r4.midX, y: r4.minY + lado / 2)))
      comprobar(
        sinTocar && nav.seleccion == [url(i4)],
        "Cuadrícula: el recuadro empieza entre íconos y marca solo lo que toca")
    }
    nav.seleccion = [url(i4)]
    _ = panel.menu(for: raton(.rightMouseDown, hueco))
    comprobar(nav.seleccion.isEmpty, "Cuadrícula: el clic derecho entre íconos es el menú de la carpeta")
    _ = panel.menu(for: raton(.rightMouseDown, NSPoint(x: r4.midX, y: r4.minY + lado / 2)))
    comprobar(nav.seleccion == [url(i4)], "Cuadrícula: el clic derecho sobre el ícono es el menú del elemento")
    clic(NSPoint(x: r4.midX, y: r4.minY + lado + 10))
    comprobar(nav.seleccion == [url(i4)], "Cuadrícula: un clic sobre la etiqueta selecciona")

    // 7. VoiceOver en la cuadrícula.
    let celdas = (panel.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
    comprobar(
      panel.accessibilityRole() == .grid && celdas.count == nav.visibles.count
        && celdas.first?.accessibilityRole() == .cell
        && (panel.accessibilitySelectedChildren() ?? []).count == 1,
      "La cuadrícula se expone como rejilla de celdas con su selección")
    nav.modo(false)
    asentar()
    let carpetaB = url(1)
    let filas3 = (panel.accessibilityRows() ?? []).compactMap { $0 as? NSAccessibilityElement }
    if filas3.count > 1 {
      _ = filas3[1].accessibilityPerformPress()
      esperar(nav)
    }
    comprobar(nav.url.clave == carpetaB.clave, "La acción de abrir de VoiceOver abre el elemento")

    nav.detener()
    win.close()
    verificar(fallos.isEmpty, "Lista y cuadrícula como Finder (\(fallos.count) fallos)")
  }
}
