// SPDX-License-Identifier: MIT
import AppKit

// Arrastre sintético con la máscara que AppKit entregaría según las teclas.
private final class Arrastre17: NSObject, NSDraggingInfo {
  let draggingPasteboard: NSPasteboard
  let draggingLocation: NSPoint
  let mascara: NSDragOperation
  weak var draggingDestinationWindow: NSWindow?
  init(_ pb: NSPasteboard, en p: NSPoint, ventana: NSWindow, mascara: NSDragOperation) {
    draggingPasteboard = pb
    draggingLocation = p
    draggingDestinationWindow = ventana
    self.mascara = mascara
  }
  var draggingSourceOperationMask: NSDragOperation { mascara }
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
  static func probarVersion17Panel() throws {
    let base = raiz.appendingPathComponent("v17-panel", isDirectory: true)
    let dir = base.appendingPathComponent("Casos", isDirectory: true)
    let contratos = dir.appendingPathComponent("Contratos", isDirectory: true)
    let fuera = base.appendingPathComponent("Fuera", isDirectory: true)
    func escribir(_ u: URL) throws {
      try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("x".utf8).write(to: u)
    }
    for r in ["anexo.txt", "borrador.txt", "Firmados/uno.txt"] {
      try escribir(contratos.appendingPathComponent(r))
    }
    for i in 1...30 { try escribir(dir.appendingPathComponent(String(format: "Doc %02d.txt", i))) }
    try escribir(dir.appendingPathComponent(" Indice.txt"))
    let suiteP = suite + ".panel17"
    let valores = UserDefaults(suiteName: suiteP)!
    defer { valores.removePersistentDomain(forName: suiteP) }
    let pbN = NSPasteboard.withUniqueName(), pb = NSPasteboard.withUniqueName()
    defer { pbN.releaseGlobally(); pb.releaseGlobally() }
    let nav = Navegador(dir, prefs: Preferencias(valores), portapapeles: pbN)
    let win = crearVentana(nav, guardar: false)
    win.setContentSize(NSSize(width: 900, height: 620))
    var avisos = [String]()
    let avisar0 = alAvisar
    alAvisar = { avisos.append($0) }
    alPreguntarConflicto = { _, existente, _ in
      avisos.append("conflicto con " + existente.lastPathComponent)
      return (nil, false)
    }
    defer { alAvisar = avisar0; alPreguntarConflicto = nil }
    func asentar(_ s: Double = 0.15) {
      let fin = Date().addingTimeInterval(6)
      repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
      while (nav.esperando || nav.transferencia || nav.despliegues.cargando) && Date() < fin
      win.contentView?.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(s))
      if let p = nav.panel, let sc = p.enclosingScrollView { p.ajustar(sc.contentSize) }
    }
    nav.entrar()
    asentar()
    let panel = nav.panel!
    panel.modificadoresFijos = []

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
    func indice(_ nombre: String) -> Int { nav.visibles.firstIndex { $0.nombre == nombre } ?? 0 }
    func punto(_ nombre: String) -> NSPoint { NSPoint(x: 80, y: panel.caja(indice(nombre)).midY) }
    func elegidos() -> [String] { nav.seleccionOrdenada.map(\.lastPathComponent) }
    func existe(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }
    func arrastre(
      _ urls: [URL], sobre p: NSPoint, mods: NSEvent.ModifierFlags = [],
      mascara: NSDragOperation = [.copy, .move]
    ) -> Arrastre17 {
      pb.clearContents()
      pb.writeObjects(urls.map { $0 as NSURL })
      panel.modificadoresFijos = mods
      return Arrastre17(pb, en: panel.convert(p, to: nil), ventana: win, mascara: mascara)
    }
    func anuncio(
      _ urls: [URL], sobre p: NSPoint, mods: NSEvent.ModifierFlags = [],
      mascara: NSDragOperation = [.copy, .move]
    ) -> NSDragOperation {
      let a = arrastre(urls, sobre: p, mods: mods, mascara: mascara)
      defer { panel.draggingExited(a) }
      return panel.draggingEntered(a)
    }
    @discardableResult func soltar(
      _ urls: [URL], sobre p: NSPoint, mods: NSEvent.ModifierFlags = [],
      mascara: NSDragOperation = [.copy, .move]
    ) -> NSDragOperation {
      let a = arrastre(urls, sobre: p, mods: mods, mascara: mascara)
      let op = panel.draggingEntered(a)
      _ = panel.performDragOperation(a)
      panel.draggingEnded(a)
      asentar(0.3)
      return op
    }

    // INT-1. Una fila desplegada pertenece a su carpeta, no a la de la ventana.
    nav.despliegues.alternar(nav.visibles[indice("Contratos")], en: nav)
    asentar()
    let anexo = contratos.appendingPathComponent("anexo.txt")
    comprobar(
      anuncio([anexo], sobre: punto("anexo.txt")) == []
        && anuncio([anexo], sobre: punto("borrador.txt")) == [],
      "Soltar un archivo desplegado sobre su fila o la de un hermano no hace nada")
    soltar([anexo], sobre: punto("borrador.txt"))
    comprobar(
      existe(anexo) && !existe(dir.appendingPathComponent("anexo.txt")),
      "Un arrastre corto no saca un archivo de su carpeta desplegada")
    comprobar(
      anuncio([anexo], sobre: punto("Contratos")) == [],
      "Soltar un archivo sobre la carpeta que ya lo contiene no hace nada")
    comprobar(
      anuncio([anexo], sobre: punto("Doc 05.txt")) == .move,
      "Un archivo desplegado sí se puede llevar a la carpeta de la ventana")
    let nuevo = fuera.appendingPathComponent("nuevo.txt")
    try escribir(nuevo)
    soltar([nuevo], sobre: punto("anexo.txt"))
    comprobar(
      existe(contratos.appendingPathComponent("nuevo.txt")) && !existe(dir.appendingPathComponent("nuevo.txt")),
      "Lo que se suelta sobre una fila desplegada llega a esa carpeta")
    soltar([anexo], sobre: punto("borrador.txt"), mods: .option, mascara: .copy)
    comprobar(
      existe(contratos.appendingPathComponent("anexo copia.txt")) && existe(anexo),
      "⌥arrastrar dentro de una carpeta desplegada duplica ahí")

    // INT-11. ⌘← y ⌘→ no cambian la selección.
    clic(punto("Contratos"))
    tecla(124, mods: .command)
    comprobar(elegidos() == ["Contratos"], "⌘→ en una carpeta desplegada no agrega su primer elemento")
    clic(punto("borrador.txt"))
    tecla(123, mods: .command)
    comprobar(elegidos() == ["borrador.txt"], "⌘← en un elemento desplegado no agrega su carpeta")
    nav.despliegues.alternar(nav.visibles[indice("Contratos")], en: nav)
    asentar()

    // INT-1 en resultados de búsqueda: solo las carpetas reciben.
    try escribir(anexo)
    let otro = fuera.appendingPathComponent("otro.txt")
    try escribir(otro)
    nav.alcanceBusqueda = .aqui
    nav.consulta = "o"
    asentar()
    nav.visibles = [Entrada.desdeURL(contratos)!, Entrada.desdeURL(anexo)!]
    comprobar(
      anuncio([anexo], sobre: punto("anexo.txt")) == []
        && anuncio([otro], sobre: punto("anexo.txt")) == []
        && anuncio([otro], sobre: NSPoint(x: 80, y: 400)) == []
        && anuncio([otro], sobre: punto("Contratos")) == .move,
      "En una búsqueda solo las carpetas reciben lo que se suelta")
    nav.consulta = ""
    asentar()

    // INT-3. AppKit reduce la máscara a .generic cuando se mantiene ⌘.
    let opComando = soltar([otro], sobre: punto("Contratos"), mods: .command, mascara: .generic)
    comprobar(
      opComando == .generic && !existe(otro) && existe(contratos.appendingPathComponent("otro.txt")),
      "⌘arrastrar mueve aunque la máscara solo traiga .generic")
    clic(punto("Doc 01.txt"))
    clic(punto("Doc 03.txt"), mods: .shift)
    panel.mouseDown(with: raton(.leftMouseDown, punto("Doc 02.txt"), mods: .command))
    let alPresionar = elegidos()
    panel.mouseUp(with: raton(.leftMouseUp, punto("Doc 02.txt")))
    comprobar(
      alPresionar == ["Doc 01.txt", "Doc 02.txt", "Doc 03.txt"]
        && elegidos() == ["Doc 01.txt", "Doc 03.txt"],
      "⌘clic sobre un elegido lo quita al soltar el botón, no al presionarlo")

    // INT-4. ⇧ con flechas desde una selección hecha fuera de la lista.
    func elegirFuera(_ i: ClosedRange<Int>) {
      clic(NSPoint(x: 2, y: 2))
      nav.seleccion = Set(i.map { dir.appendingPathComponent(String(format: "Doc %02d.txt", $0)) })
    }
    func docs(_ i: ClosedRange<Int>) -> [String] { i.map { String(format: "Doc %02d.txt", $0) } }
    elegirFuera(5...5)
    for _ in 1...3 { tecla(126, mods: .shift) }
    comprobar(elegidos() == docs(2...5), "⇧↑ conserva el elemento de partida: \(elegidos())")
    elegirFuera(5...7)
    tecla(126, mods: .shift)
    comprobar(elegidos() == docs(4...7), "⇧↑ extiende hacia arriba un grupo recién pegado")
    elegirFuera(5...7)
    tecla(125, mods: .shift)
    comprobar(elegidos() == docs(5...8), "⇧↓ extiende hacia abajo un grupo recién pegado")

    // INT-5. El clic en uno de varios elegidos vale de inmediato.
    clic(punto("Doc 01.txt"))
    clic(punto("Doc 03.txt"), mods: .shift)
    clic(punto("Doc 02.txt"))
    comprobar(elegidos() == ["Doc 02.txt"], "Un clic en uno de varios elegidos deja solo ese al instante")
    tecla(125)
    comprobar(elegidos() == ["Doc 03.txt"], "↓ parte del elemento en que se hizo clic")

    // INT-6 y UX-10. Cerrar el editor sin cambios no renombra; cambiar la extensión pregunta.
    let indiceTxt = dir.appendingPathComponent(" Indice.txt")
    panel.iniciarRenombre(indiceTxt)
    panel.confirmarRenombre()
    asentar(0.3)
    comprobar(
      (try fm.contentsOfDirectory(atPath: dir.path)).contains(" Indice.txt"),
      "Abrir y cerrar el editor no quita el espacio inicial del nombre")
    defer { alPreguntarExtension = nil }
    var preguntas = 0
    func renombrar(_ de: String, _ a: String, _ respuesta: Bool?) {
      alPreguntarExtension = { _, _ in preguntas += 1; return respuesta }
      panel.iniciarRenombre(dir.appendingPathComponent(de))
      panel.editorRenombre?.stringValue = a
      panel.confirmarRenombre()
      asentar(0.3)
    }
    renombrar("Doc 28.txt", "Acta.pdf", nil)
    renombrar("Doc 29.txt", "Minuta.pdf", false)
    renombrar("Doc 30.txt", "Oficio.pdf", true)
    let enDisco = Set(try fm.contentsOfDirectory(atPath: dir.path))
    comprobar(
      preguntas == 3 && enDisco.isSuperset(of: ["Doc 28.txt", "Minuta.txt", "Oficio.pdf"])
        && enDisco.isDisjoint(with: ["Acta.pdf", "Acta.txt", "Minuta.pdf", "Doc 29.txt"]),
      "Renombrar en la lista pregunta antes de cambiar la extensión y respeta la respuesta")

    // INT-9. Mover el puntero con miles de archivos tomados cuesta lo mismo que con uno.
    let muchos = (1...4000).map { dir.appendingPathComponent("Tomado \($0).txt") }
    let info = arrastre(muchos, sobre: punto("Doc 10.txt"))
    _ = panel.draggingEntered(info)
    let tiempos = (1...8).map { _ -> Double in
      let t = DispatchTime.now().uptimeNanoseconds
      _ = panel.draggingUpdated(info)
      return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
    }
    panel.draggingExited(info)
    comprobar(
      tiempos.min()! < 15, "Arrastrar 4.000 archivos no pesa en cada movimiento (\(tiempos.min()!) ms)")

    // UI-1. La barra de desplazamiento del sistema no angosta las filas.
    let scroll = panel.enclosingScrollView!
    NotificationCenter.default.post(
      name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    scroll.scrollerStyle = .legacy
    asentar()
    comprobar(
      scroll.contentSize.width == scroll.frame.width,
      "Las filas usan todo el ancho aunque el sistema pida barras siempre visibles")

    // UI-2. El editor de la lista no invade la fila siguiente.
    nav.actualizarAjustes { $0.tamanoLetra = 16 }
    nav.actualizarVista { $0.alturaFila = 22 }
    asentar()
    panel.iniciarRenombre(dir.appendingPathComponent("Doc 04.txt"))
    comprobar(
      panel.caja(indice("Doc 04.txt")).contains(panel.editorRenombre!.frame),
      "El editor de nombre cabe en su fila con letra 16 y filas de 22 puntos")
    panel.cancelarRenombre()
    nav.actualizarAjustes { $0.tamanoLetra = 14 }
    nav.actualizarVista { $0.alturaFila = 24 }
    asentar()

    // INT-8. Las promesas antiguas entregan varios archivos por receptor, sin decir cuántos.
    let prometidos = ["Doc 11.txt", "Doc 12.txt", "Doc 13.txt"].map { dir.appendingPathComponent($0) }
    nav.seleccion = []
    for u in prometidos { panel.recibirPromesa(u, nil, en: dir) }
    for i in 1...7 {
      panel.recibirPromesa(prometidos[0], CocoaError(.fileWriteNoPermission, userInfo: [
        NSLocalizedDescriptionKey: "Falla \(i)"]), en: dir)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    asentar()
    comprobar(
      nav.seleccion.map(\.lastPathComponent).sorted() == prometidos.map(\.lastPathComponent)
        && avisos.count == 1 && avisos[0].contains("Falla 5") && !avisos[0].contains("Falla 6")
        && avisos[0].contains("7"),
      "Se reciben todos los archivos prometidos y el aviso dice cuántos fallaron")
    avisos = []

    // E8. Un destino que no responde no detiene la app; al responder, el arrastre sigue.
    let leer0 = ArrastreArchivos.leer
    let destapar = DispatchSemaphore(value: 0)
    ArrastreArchivos.leer = { carpeta, muestras in
      if carpeta.lastPathComponent == "Contratos" { destapar.wait() }
      return leer0(carpeta, muestras)
    }
    let doc14 = dir.appendingPathComponent("Doc 14.txt")
    panel.scroll(.zero)
    let lento = arrastre([doc14], sobre: punto("Contratos"))
    let t0 = Date()
    let sinRespuesta = panel.draggingEntered(lento)
    for _ in 1...20 { _ = panel.draggingUpdated(lento) }
    let demora = Date().timeIntervalSince(t0)
    destapar.signal()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let yaResponde = panel.draggingUpdated(lento)
    panel.draggingExited(lento)
    ArrastreArchivos.leer = leer0
    comprobar(
      sinRespuesta == [] && demora < 1.5 && yaResponde == .move,
      "Arrastrar sobre un volumen que no responde no congela la app (\(demora) s)")

    // E9. Los íconos de un NAS que no responde no retienen a los locales.
    let leerIcono0 = Panel.leerIcono
    let marca = NSImage(size: NSSize(width: 7, height: 7))
    Panel.leerIcono = { ruta in
      if ruta.contains("/nas/") { destapar.wait() }
      return marca
    }
    func enlace(_ ruta: String, remota: Bool) -> Entrada {
      Entrada(
        url: URL(fileURLWithPath: ruta), carpeta: false, esAlias: false, esEnlace: true,
        fecha: .distantPast, creacion: .distantPast, adicion: .distantPast, bytes: 0, clase: "",
        nube: .ninguno, remota: remota)
    }
    _ = panel.icono(enlace("/nas/a.txt", remota: true), asincrono: true)
    let local = enlace(dir.path + "/b.txt", remota: false)
    _ = panel.icono(local, asincrono: true)
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    comprobar(
      panel.icono(local, asincrono: true) === marca,
      "El ícono local llega aunque el de un NAS siga esperando")
    destapar.signal()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    Panel.leerIcono = leerIcono0

    // UI-3. La etiqueta de la cuadrícula conserva el final del nombre.
    let largo = "Contrato de prestación de servicios profesionales entre dos sociedades (versión final v2).docx"
    try escribir(dir.appendingPathComponent(largo))
    nav.modo(true)
    nav.cargar()
    asentar()
    let iLargo = indice(largo)
    let etiqueta = panel.etiqueta(iLargo)
    let visible = etiqueta.texto.replacingOccurrences(of: "\u{200B}", with: "")
    comprobar(
      etiqueta.cortado && visible.hasPrefix("Contrato") && visible.hasSuffix("v2).docx")
        && panel.marcoEtiqueta(iLargo).width == panel.caja(iLargo).width - 4
        && !panel.etiqueta(indice("Doc 14.txt")).cortado,
      "La cuadrícula acorta los nombres por el medio: «\(visible)»")
    let columnas14 = panel.pasoColumnaIcono
    nav.actualizarVista { $0.tamanoIcono = 44 }
    nav.actualizarAjustes { $0.tamanoLetra = 16 }
    let columnas16 = panel.pasoColumnaIcono
    nav.actualizarAjustes { $0.tamanoLetra = 14 }
    nav.actualizarVista { $0.tamanoIcono = 58 }
    nav.modo(false)
    asentar()
    comprobar(columnas14 == 102 && columnas16 > 105, "Las celdas de íconos crecen con la letra")

    // UI-6. Cualquier color de resaltado deja legibles la pestaña activa y la selección.
    var ilegibles = [String]()
    for grafito in [false, true] {
      for rgb in [0x000000, 0x14205a, 0x0000ff, 0xff0000, 0x808080, 0xffff00, 0xffffff] {
        let c = Colores(grafito: grafito, acentoPersonalizado: rgb)
        if c.acentoTexto.contraste(con: c.fondo) < 4.5 || NSColor.white.contraste(con: c.elegido) < 4.5 {
          ilegibles.append(String(rgb, radix: 16))
        }
      }
      let propio = Colores(grafito: grafito)
      if propio.acentoTexto.contraste(con: propio.acento) > 1.001 { ilegibles.append("propio") }
    }
    comprobar(
      ilegibles.isEmpty && Colores(grafito: false, acentoPersonalizado: 0x43d9a5).acentoTexto
        .contraste(con: NSColor(rgb: 0x43d9a5)) < 1.001,
      "El texto se lee con cualquier color de resaltado y los ofrecidos no cambian: \(ilegibles)")

    // UI-8. La selección se atenúa cuando el teclado está en otra parte.
    nav.seleccion = [dir.appendingPathComponent("Doc 02.txt")]
    func colorFila() -> NSColor {
      let r = panel.caja(indice("Doc 02.txt"))
      let rep = panel.bitmapImageRepForCachingDisplay(in: r)!
      panel.cacheDisplay(in: r, to: rep)
      return rep.colorAt(x: rep.pixelsWide / 2, y: 3)!
    }
    nav.enfocarPanel()
    let conTeclado = colorFila()
    win.makeFirstResponder(nav.receptorLateral)
    let sinTeclado = colorFila()
    nav.enfocarPanel()
    comprobar(
      conTeclado.contraste(con: sinTeclado) > 1.05 && colorFila().contraste(con: conTeclado) < 1.01,
      "La selección se ve inactiva mientras el teclado está en la barra lateral")

    // UI-10. Los anchos por defecto crecen con la letra; los elegidos por el usuario no.
    let grande = Tabla(ancho: 1100, visibles: [.fecha, .tamano], anchos: ["Tamaño": 100], letra: 16)
    let fuente16 = { () -> NSFont in var a = AjustesApp(); a.tamanoLetra = 16; return din(13, ajustes: a) }()
    comprobar(
      grande.medida(.fecha)
        >= ceil(("Fecha de modificación" as NSString).size(withAttributes: [.font: fuente16]).width) + 23
        && grande.medida(.tamano) == (Columna.tamano.rawValue == "Tamaño" ? 100 : 92 * 16 / 14)
        && Tabla.anchoBase(.fecha, letra: 12) == 152,
      "A letra 16 cabe «Fecha de modificación» con su flecha")

    // UX-18. En la Papelera no se renombra, ni con F2 ni con un segundo clic pausado.
    let papelera = base.appendingPathComponent("Papelera", isDirectory: true)
    try escribir(papelera.appendingPathComponent("Borrado.txt"))
    let raices0 = Papelera.raicesFijas
    Papelera.raicesFijas = [papelera]
    nav.ir(papelera)
    asentar()
    clic(punto("Borrado.txt"))
    tecla(120)
    let conF2 = panel.editorRenombre != nil
    panel.cancelarRenombre()
    clic(NSPoint(x: 50, y: panel.caja(0).midY))
    RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.3))
    comprobar(
      elegidos() == ["Borrado.txt"] && !conF2 && panel.editorRenombre == nil,
      "En la Papelera no se renombra con F2 ni con un segundo clic")
    panel.cancelarRenombre()
    Papelera.raicesFijas = raices0
    nav.ir(dir)
    asentar()

    comprobar(avisos.isEmpty, "Sin avisos inesperados: \(avisos)")
    nav.detener()
    win.close()
    verificar(fallos.isEmpty, "Panel de la 1.6 (\(fallos.count) fallos)")
  }
}
