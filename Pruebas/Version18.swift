// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarBusqueda18() throws {
    let nombreSuite = suite + ".v18b"
    let valores = UserDefaults(suiteName: nombreSuite)!
    let indexada = BuscadorSpotlight.indexada
    BuscadorSpotlight.indexada = { _ in false }
    defer {
      valores.removePersistentDomain(forName: nombreSuite)
      BuscadorSpotlight.indexada = indexada
    }
    let base = raiz.appendingPathComponent("v18-busqueda.noindex", isDirectory: true)
    let dia: TimeInterval = 86400
    for (ruta, dias) in [
      ("Zeta/Causas/Contrato.docx", 0.0), ("Acme/Causas/Contrato.docx", 3),
      ("Acme/Causas/Contrato viejo.DOC", 200), ("Acme/Contrato firmado.pdf", 0),
      ("Contrato suelto.docx", 800),
    ] {
      let u = base.appendingPathComponent(ruta)
      try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
      try dxEscribir(u, ruta)
      try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-dias * dia)], ofItemAtPath: u.path)
    }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let n = Navegador(base, prefs: Preferencias(valores), portapapeles: pb)
    n.iniciar()
    esperar(n)
    func buscado() -> [String] {
      let fin = Date().addingTimeInterval(10)
      repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) } while n.buscandoSpotlight && Date() < fin
      return n.visibles.map { String($0.url.path.dropFirst(base.path.count + 1)) }.sorted()
    }
    n.consulta = "contrato"
    verificar(buscado().count == 5, "La búsqueda parte sin filtros")
    n.filtroBusqueda = .word
    let word = buscado()
    verificar(
      word == [
        "Acme/Causas/Contrato viejo.DOC", "Acme/Causas/Contrato.docx", "Contrato suelto.docx",
        "Zeta/Causas/Contrato.docx",
      ], "El filtro Word reúne .doc y .docx, y nada más · \(word)")
    var porFecha = [Int]()
    for f in FechaBusqueda.allCases {
      n.fechaBusqueda = f
      porFecha.append(buscado().count)
    }
    verificar(porFecha == [4, 1, 2, 2, 3], "La fecha acota la búsqueda por días completos · \(porFecha)")
    n.alcanceBusqueda = .aqui
    verificar(buscado().isEmpty, "La fecha también vale en «Solo aquí»")
    n.fechaBusqueda = .cualquiera
    verificar(
      buscado() == ["Contrato suelto.docx"] && !n.tabla(1000).activas.contains(.ubicacion),
      "«Solo aquí» no muestra la columna Ubicación: todo está en la misma carpeta")
    n.alcanceBusqueda = .carpeta
    n.filtroBusqueda = .todos
    _ = buscado()
    let ubicaciones = Set(n.visibles.map { n.ubicacionMostrada($0.url) })
    verificar(
      ubicaciones == ["Zeta › Causas", "Acme › Causas", "Acme", n.nombre(base)]
        && n.tabla(1000).activas.prefix(2) == [.nombre, .ubicacion],
      "Cada resultado dice en qué carpeta está · \(ubicaciones)")
    n.ordenar(.ubicacion)
    let orden = n.visibles.filter { !$0.carpeta }.map { n.ubicacionMostrada($0.url) }
    verificar(
      orden == [n.nombre(base), "Acme", "Acme › Causas", "Acme › Causas", "Zeta › Causas"],
      "Se puede ordenar por ubicación · \(orden)")
    n.alternarColumna(.creacion, visible: true)
    let guardada = Preferencias(valores)[base]
    n.fechaBusqueda = .semana
    _ = buscado()
    let w = crearVentana(n, guardar: false)
    w.setContentSize(NSSize(width: 1180, height: 420))
    try guardar(w, "busqueda18")
    n.guardarPosicion()
    n.ir(base.appendingPathComponent("Acme"))
    esperar(n)
    let limpia = n.fechaBusqueda == .cualquiera && n.consulta.isEmpty
    n.atras()
    esperar(n)
    verificar(
      limpia && n.fechaBusqueda == .semana && buscado().count == 3, "Atrás recupera la búsqueda con su fecha")
    n.ordenar(.ubicacion)
    n.guardarPredeterminada(n.vista)
    verificar(n.prefs.predeterminada.columna == .nombre && n.vista.columna == .ubicacion,
      "La búsqueda conserva Ubicación sin convertirla en orden predeterminado")
    verificar(n.opcionesOrden.columnas.last?.titulo == Columna.ubicacion.titulo,
      "El menú ofrece Ubicación durante la búsqueda")
    let otra = Navegador(base, prefs: Preferencias(valores), portapapeles: pb)
    var cambios = 0
    let observacion = n.objectWillChange.sink { cambios += 1 }
    otra.ordenar(.fecha)
    verificar(cambios > 0 && n.vista.columna == .ubicacion && n.prefs.tienePersonalizada(base),
      "Otra ventana cambia el orden propio y actualiza ⌘J sin perder Ubicación")
    observacion.cancel()
    otra.restablecerVistaCarpeta()
    otra.detener()
    n.consulta = ""
    verificar(
      guardada.columna == .nombre && guardada.columnasVisibles.contains(.creacion)
        && n.vista.columna == .nombre && !n.tabla(1000).activas.contains(.ubicacion)
        && !Columna.ordenables.contains(.ubicacion),
      "Al cerrar la búsqueda vuelve el orden de la carpeta, que nunca guarda la ubicación")
    let f = BuscadorSpotlight.predicado(texto: "a", filtro: .word, fecha: .hoy).predicateFormat
    verificar(
      f.contains("*.docx") && f.contains("kMDItemTextContent") && f.contains("kMDItemFSContentChangeDate"),
      "Word busca también en el contenido y la fecha llega a Spotlight")
    n.detener()
    w.close()
  }
}

extension Pruebas {
  static func probarReintento18() throws {
    let nombreSuite = suite + ".v18r"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let base = raiz.appendingPathComponent("v18-reintento", isDirectory: true)
    let cola = ColaOperaciones.compartida
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally(); alAvisar = nil; alPreguntarConflicto = nil }
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    func escribir(_ ruta: String, _ texto: String) throws -> URL {
      let u = base.appendingPathComponent(ruta)
      try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
      try dxEscribir(u, texto)
      return u
    }
    func permiso(_ u: URL, _ modo: Int) { chmod(u.path, mode_t(modo)) }
    func fecha(_ u: URL) -> Date? {
      (try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
    }
    func nodo(_ u: URL) -> UInt64? {
      ((try? fm.attributesOfItem(atPath: u.path))?[.systemFileNumber] as? NSNumber)?.uint64Value
    }
    func libre(_ n: Navegador) {
      let fin = Date().addingTimeInterval(8)
      repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) } while (n.transferencia || n.esperando) && Date() < fin
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    // Copiar: un archivo suelto y otro muy adentro de una carpeta que se combina no se pueden leer.
    let suelto = try escribir("de/Suelto.txt", "suelto"), bien = try escribir("de/Bien.txt", "bien")
    let hondo = try escribir("de/Causa/Anexos/Hondo.txt", "hondo")
    _ = try escribir("de/Causa/Anexos/Otro.txt", "otro")
    _ = try escribir("a/Causa/Anexos/Previo.txt", "previo")
    let a = base.appendingPathComponent("a", isDirectory: true), de = base.appendingPathComponent("de", isDirectory: true)
    permiso(suelto, 0)
    permiso(hondo, 0)
    let n = Navegador(a, prefs: Preferencias(valores), portapapeles: pb)
    n.entrar()
    esperar(n)
    alPreguntarConflicto = { _, _, _ in (.reemplazar, true) }
    n.ejecutar(.copiar(a), [suelto, bien, de.appendingPathComponent("Causa", isDirectory: true)])
    libre(n)
    let falla = cola.tareas[0]
    let otro = a.appendingPathComponent("Causa/Anexos/Otro.txt"), copiado = a.appendingPathComponent("Bien.txt")
    let antes = [nodo(otro), nodo(copiado)]
    verificar(
      falla.errores.count == 2 && avisos.count == 1 && falla.reintentar != nil && dxTexto(copiado) == "bien",
      "Una copia con errores ofrece reintentar · \(falla.errores)")
    // Todavía no se puede: vuelve a fallar y se vuelve a ofrecer.
    permiso(suelto, 0o644)
    falla.reintentar?()
    libre(n)
    verificar(
      !cola.tareas.contains { $0 === falla } && falla.reintentar == nil
        && dxTexto(a.appendingPathComponent("Suelto.txt")) == "suelto",
      "Reintentar copia lo que ya se puede y reemplaza la fila de la operación anterior")
    guard let queda = cola.tareas.first(where: { $0.reintentar != nil }) else {
      verificar(false, "Lo que vuelve a fallar se puede reintentar otra vez")
      return
    }
    permiso(hondo, 0o644)
    queda.reintentar?()
    libre(n)
    verificar(
      dxTexto(a.appendingPathComponent("Causa/Anexos/Hondo.txt")) == "hondo"
        && dxTexto(a.appendingPathComponent("Causa/Anexos/Previo.txt")) == "previo"
        && [nodo(otro), nodo(copiado)] == antes && !cola.tareas.contains { $0.reintentar != nil }
        && dxNombres(a) == ["Bien.txt", "Causa", "Suelto.txt"],
      "Se copia solo el archivo que faltaba, en su carpeta, sin tocar los que ya estaban")

    // Si entretanto apareció algo con ese nombre, se pregunta: reintentar nunca reemplaza por su cuenta.
    let c = try escribir("de/Choque.txt", "nuevo")
    permiso(c, 0)
    alPreguntarConflicto = nil
    n.ejecutar(.copiar(a), [c])
    libre(n)
    permiso(c, 0o644)
    let ajeno = try escribir("a/Choque.txt", "ajeno")
    var preguntas = 0
    alPreguntarConflicto = { _, _, _ in preguntas += 1; return (.conservar, false) }
    cola.tareas[0].reintentar?()
    libre(n)
    verificar(
      preguntas == 1 && dxTexto(ajeno) == "ajeno"
        && dxTexto(a.appendingPathComponent("Choque" + tr(" copia") + ".txt")) == "nuevo",
      "Al reintentar, un nombre que apareció después se vuelve a preguntar")

    // Mover: queda en el origen lo que no pudo salir y se reintenta como traslado.
    let m1 = try escribir("mover/Uno.txt", "1"), m2 = try escribir("mover/Dos.txt", "2")
    let destino = base.appendingPathComponent("b", isDirectory: true)
    try fm.createDirectory(at: destino, withIntermediateDirectories: true)
    chflags(m2.path, UInt32(UF_IMMUTABLE))
    n.ejecutar(.mover(destino), [m1, m2])
    libre(n)
    let mov = cola.tareas[0]
    chflags(m2.path, 0)
    let ofrecido = mov.reintentar != nil
    mov.reintentar?()
    libre(n)
    verificar(
      ofrecido && dxNombres(destino) == ["Dos.txt", "Uno.txt"]
        && !fm.fileExists(atPath: m1.path) && !fm.fileExists(atPath: m2.path),
      "Un traslado con errores se reintenta como traslado")

    // Si la repetición no llega a empezar, lo que falta no se olvida.
    let falta = try escribir("de/Falta.txt", "falta")
    permiso(falta, 0)
    alPreguntarConflicto = nil
    n.ejecutar(.copiar(a), [falta])
    libre(n)
    permiso(falta, 0o644)
    let fila = cola.tareas[0]
    n.desconectada = true
    fila.reintentar?()
    libre(n)
    n.desconectada = false
    let sinDisco = fila.reintentar != nil && cola.tareas.contains { $0 === fila }
    let tapa = try escribir("a/Falta.txt", "tapa")
    alPreguntarConflicto = { _, _, _ in (nil, false) }
    fila.reintentar?()
    libre(n)
    let trasCancelar = fila.reintentar != nil && cola.tareas.contains { $0 === fila } && dxTexto(tapa) == "tapa"
    try fm.removeItem(at: tapa)
    fila.reintentar?()
    libre(n)
    verificar(
      sinDisco && trasCancelar && dxTexto(tapa) == "falta" && !cola.tareas.contains { $0 === fila },
      "Sin el disco, o al cancelar la pregunta, se puede reintentar otra vez · \(sinDisco) \(trasCancelar)")

    // Lo que nunca va a resultar se informa, pero no se ofrece repetirlo.
    let enCasa = Operaciones.ejecutar(.mover(a), sobre: [tapa], politica: .omitir)
    let causa = a.appendingPathComponent("Causa", isDirectory: true)
    let enSi = Operaciones.ejecutar(
      .copiar(causa.appendingPathComponent("Anexos", isDirectory: true)), sobre: [causa], politica: .omitir)
    verificar(
      enCasa.errores.count == 1 && enCasa.fallidos.isEmpty && enSi.errores.count == 1 && enSi.fallidos.isEmpty,
      "Mover a la misma carpeta o copiar una carpeta dentro de sí misma no ofrece reintentar")

    // El tiempo que se tarda en responder no cuenta como duración de la operación.
    let minimo = AvisoFin.minimo, activa = AvisoFin.enPrimerPlano
    var fines = 0
    AvisoFin.minimo = 1
    AvisoFin.enPrimerPlano = { false }
    AvisoFin.alMostrar = { _, _ in fines += 1 }
    defer { AvisoFin.alMostrar = nil; AvisoFin.minimo = minimo; AvisoFin.enPrimerPlano = activa }
    alPreguntarConflicto = { _, _, _ in Thread.sleep(forTimeInterval: 1.5); return (.conservar, false) }
    n.ejecutar(.copiar(a), [falta])
    libre(n)
    verificar(
      fines == 0 && fm.fileExists(atPath: a.appendingPathComponent("Falta" + tr(" copia") + ".txt").path),
      "Demorarse en responder un conflicto no hace notificar una copia corta")

    // Un canal del sistema se informa, pero nunca se podrá copiar: no se ofrece repetirlo.
    let tubo = try escribir("tubos/T/nota.txt", "x").deletingLastPathComponent()
    mkfifo(tubo.appendingPathComponent("canal").path, 0o644)
    let d = Operaciones.ejecutar(.copiar(destino), sobre: [tubo], politica: .omitir)
    // pruebas.sh se quedaría esperando al abrirlo para limpiar.
    unlink(tubo.appendingPathComponent("canal").path)
    verificar(d.errores.count == 1 && d.fallidos.isEmpty, "Lo que nunca se podrá copiar no se ofrece repetir")
    n.detener()
  }

  static func probarAvisoFin18() throws {
    let cola = ColaOperaciones.compartida
    let minimo = AvisoFin.minimo, activa = AvisoFin.enPrimerPlano
    var avisos = [(String, String)]()
    AvisoFin.alMostrar = { avisos.append(($0, $1)) }
    defer { AvisoFin.alMostrar = nil; AvisoFin.minimo = minimo; AvisoFin.enPrimerPlano = activa }
    func correr(_ titulo: String, _ trabajo: @escaping (TareaOperacion) -> Void) {
      let t = cola.encolar(titulo: titulo, total: 1, tituloCompletado: titulo + " listo", trabajo: trabajo)
      let fin = Date().addingTimeInterval(5)
      repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } while t.estado.activa && Date() < fin
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    AvisoFin.enPrimerPlano = { false }
    correr("Corta") { _ in }
    AvisoFin.minimo = 0
    AvisoFin.enPrimerPlano = { true }
    correr("A la vista") { _ in }
    verificar(avisos.isEmpty, "Una operación corta, o con la app a la vista, no notifica")
    AvisoFin.enPrimerPlano = { false }
    correr("Larga") { _ in }
    correr("Mala") { t in DispatchQueue.main.async { t.terminar(completados: 0, bytes: 0, errores: ["No se pudo", "Otro"]) } }
    correr("Cancelada") { $0.cancelar() }
    verificar(
      avisos.count == 2 && avisos[0].0 == "Larga listo" && avisos[1].0 == "Mala"
        && avisos[1].1 == tr("Terminó con %@ errores.", "2"),
      "Una operación larga notifica al terminar, dice si hubo errores y calla si se canceló · \(avisos)")
  }
}

extension Pruebas {
  static func probarConflictos18() throws {
    let nombreSuite = suite + ".v18c"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let base = raiz.appendingPathComponent("v18-conflictos", isDirectory: true)
    let pb = NSPasteboard.withUniqueName()
    var abiertas = [PreguntaConflicto]()
    alPresentarConflicto = { abiertas.append($0) }
    defer { pb.releaseGlobally(); alPresentarConflicto = nil }
    func escribir(_ ruta: String, _ texto: String, hace dias: Double = 0) throws {
      let u = base.appendingPathComponent(ruta)
      try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
      try dxEscribir(u, texto)
      try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-dias * 86400)], ofItemAtPath: u.path)
    }
    for (lado, dias) in [("de", 1.0), ("a", 5)] {
      try escribir("\(lado)/Demanda.docx", lado, hace: dias)
      try escribir("\(lado)/Contestación.docx", lado, hace: 6 - dias)
      try escribir("\(lado)/Poder.pdf", lado, hace: dias)
      try escribir("\(lado)/Causa/Acta.txt", lado)
      try escribir("\(lado)/Causa/Solo \(lado).txt", lado)
    }
    try escribir("de/Notas", "archivo")
    try escribir("a/Notas/dentro.txt", "importante")
    try escribir("de/Libre.txt", "libre")
    let de = base.appendingPathComponent("de", isDirectory: true), a = base.appendingPathComponent("a", isDirectory: true)
    let nombres = ["Demanda.docx", "Contestación.docx", "Poder.pdf", "Causa", "Notas", "Libre.txt"]
    let fuentes = nombres.map { de.appendingPathComponent($0, isDirectory: $0 == "Causa") }
    let n = Navegador(a, prefs: Preferencias(valores), portapapeles: pb)
    n.entrar()
    esperar(n)
    func girar(_ s: TimeInterval, _ listo: () -> Bool) {
      let fin = Date().addingTimeInterval(s)
      while !listo() && Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func en(_ ruta: String) -> String? { dxTexto(a.appendingPathComponent(ruta)) }

    // Una sola pregunta con todos, y nada se toca hasta responder.
    let antes = dxArbol(a)
    n.ejecutar(.copiar(a), fuentes)
    girar(4) { !abiertas.isEmpty }
    let casos = abiertas[0].conflictos
    verificar(
      abiertas.count == 1 && casos.map(\.origen.lastPathComponent) == Array(nombres.prefix(5)) && dxArbol(a) == antes,
      "Todos los conflictos llegan en una sola pregunta, antes de copiar nada")
    let marca = tr("%@ (más reciente)", "")
    verificar(
      casos[0].resumenes.origen.hasSuffix(marca) && !casos[0].resumenes.existente.hasSuffix(marca)
        && casos[1].resumenes.existente.hasSuffix(marca) && !casos[1].resumenes.origen.hasSuffix(marca)
        && !casos[3].resumenes.origen.hasSuffix(marca) && !casos[3].resumenes.existente.hasSuffix(marca),
      "Se marca cuál de los dos archivos es más reciente, y ninguna carpeta")

    // «Para todos»: cada botón cambia solo lo suyo, y un archivo nunca reemplaza a una carpeta.
    var respondido: [PoliticaConflicto]??
    let modelo = ModeloConflictos(casos) { respondido = .some($0) }
    let inicial = modelo.politicas
    modelo.aplicar(.reemplazar)
    let soloArchivos = modelo.politicas
    modelo.aplicar(.reemplazar, carpetas: true)
    let conCarpetas = modelo.politicas
    modelo.aplicar(.omitir)
    verificar(
      inicial == Array(repeating: .conservar, count: 5)
        && soloArchivos == [.reemplazar, .reemplazar, .reemplazar, .conservar, .conservar]
        && conCarpetas == [.reemplazar, .reemplazar, .reemplazar, .reemplazar, .conservar]
        && modelo.politicas == Array(repeating: .omitir, count: 5)
        && casos[4].opciones == [.conservar, .omitir] && respondido == nil,
      "«Para todos» separa archivos de carpetas y nunca reemplaza una carpeta con un archivo")

    // La hoja, dibujada.
    let hoja = abiertas[0].construir(grafito: false, ajustes: n.ajustes)
    hoja.setFrameOrigin(NSPoint(x: -30000, y: -30000))
    hoja.orderBack(nil)
    girar(0.3) { false }
    let vista = hoja.contentView!
    let rep = vista.bitmapImageRepForCachingDisplay(in: vista.bounds)!
    vista.cacheDisplay(in: vista.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(
      to: raiz.deletingLastPathComponent().appendingPathComponent("conflictos18.png"))
    hoja.orderOut(nil)

    // El existente de uno cambia con la lista abierta: solo ese se vuelve a preguntar.
    try escribir("a/Poder.pdf", "editado")
    abiertas[0].responder([.reemplazar, .omitir, .reemplazar, .reemplazar, .conservar])
    girar(4) { abiertas.count == 2 }
    let segunda = abiertas.last!.conflictos.map(\.origen.lastPathComponent)
    let intacto = en("Demanda.docx") == "a"
    abiertas.last!.responder([.conservar])
    girar(8) { !n.transferencia }
    esperar(n)
    verificar(segunda == ["Poder.pdf"] && intacto, "Solo se repite la pregunta de lo que cambió con la lista abierta")
    verificar(
      en("Demanda.docx") == "de" && en("Contestación.docx") == "a" && en("Poder.pdf") == "editado"
        && en("Poder" + tr(" copia") + ".pdf") == "de" && en("Causa/Acta.txt") == "de"
        && en("Causa/Solo a.txt") == "a" && en("Causa/Solo de.txt") == "de"
        && en("Notas/dentro.txt") == "importante" && en("Notas" + tr(" copia")) == "archivo" && en("Libre.txt") == "libre",
      "Cada elemento recibe la respuesta que se le dio")

    // Cancelar no copia ni lo que no tenía conflicto.
    try fm.removeItem(at: a.appendingPathComponent("Libre.txt"))
    let previo = dxArbol(a)
    n.ejecutar(.copiar(a), fuentes)
    girar(4) { abiertas.count == 3 }
    abiertas.last!.responder(nil)
    girar(4) { !n.transferencia }
    verificar(dxArbol(a) == previo && abiertas.count == 3, "Cancelar en la lista no copia nada")

    // La hoja de verdad, en una ventana fuera de toda pantalla: Escape cancela y Return conserva ambos.
    alPresentarConflicto = nil
    let oculta = NSWindow(
      contentRect: NSRect(x: -30000, y: -30000, width: 800, height: 600), styleMask: [.borderless],
      backing: .buffered, defer: false)
    oculta.isReleasedWhenClosed = false
    oculta.orderFront(nil)
    n.ventana = oculta
    func tecla(_ c: String, _ codigo: UInt16) -> Bool {
      n.ejecutar(.copiar(a), Array(fuentes.prefix(2)))
      girar(4) { oculta.attachedSheet != nil }
      girar(0.3) { false }
      guard let h = oculta.attachedSheet else { return false }
      let hecho = h.performKeyEquivalent(
        with: NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: h.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c,
          isARepeat: false, keyCode: codigo)!)
      girar(6) { !n.transferencia }
      return hecho && oculta.attachedSheet == nil
    }
    let escape = tecla("\u{1b}", 53), sinCambios = dxArbol(a) == previo
    let retorno = tecla("\r", 36)
    verificar(
      escape && sinCambios && retorno && en("Demanda.docx") == "de" && en("Contestación.docx") == "a"
        && en("Contestación" + tr(" copia") + ".docx") == "de",
      "En la hoja, Escape cancela y Return conserva ambos · \(escape) \(sinCambios) \(retorno)")
    n.ventana = nil
    oculta.close()
    n.detener()
  }
}

extension Pruebas {
  static func probarDaisyDisk18() throws {
    let nombreSuite = suite + ".v18d"
    let valores = UserDefaults(suiteName: nombreSuite)!
    let (aplicacion, abrir) = (DaisyDisk.aplicacion, DaisyDisk.abrir)
    defer {
      valores.removePersistentDomain(forName: nombreSuite)
      (DaisyDisk.aplicacion, DaisyDisk.abrir) = (aplicacion, abrir)
    }
    let base = raiz.appendingPathComponent("v18-daisy", isDirectory: true)
    let sub = base.appendingPathComponent("Carpeta", isDirectory: true)
    let doc = base.appendingPathComponent("nota.txt")
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    try dxEscribir(doc, "nota")
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let n = Navegador(base, prefs: Preferencias(valores), portapapeles: pb)
    n.entrar()
    esperar(n)
    let app = URL(fileURLWithPath: "/Applications/DaisyDisk.app")
    var abiertas = [URL]()
    DaisyDisk.aplicacion = { app }
    DaisyDisk.abrir = { url, con in if con == app { abiertas.append(url) } }
    func opcion(_ seleccion: Set<URL>) -> Accion? {
      n.seleccion = seleccion
      return n.contextual().item(withTitle: tr("Abrir en DaisyDisk")) as? Accion
    }
    let carpeta = n.visibles.first { $0.carpeta }!.url
    let archivo = n.visibles.first { !$0.carpeta }!.url
    opcion([carpeta])?.bloque()
    opcion([])?.bloque()
    verificar(
      abiertas.map { $0.clave } == [sub.clave, base.clave],
      "DaisyDisk recibe la carpeta elegida o, en el espacio vacío, la que se está viendo · \(abiertas)")
    verificar(
      opcion([archivo]) == nil && opcion([carpeta, archivo]) == nil,
      "DaisyDisk no se ofrece para archivos ni para varios elementos")
    let lateral = Lateral(visible: .constant(true), n: n)
    func enLateral(_ u: URL) -> Accion? {
      lateral.menuFila(.favoritos, Ubicacion(url: u, nombre: "Fila", simbolo: "folder", color: 0))
        .item(withTitle: tr("Abrir en DaisyDisk")) as? Accion
    }
    abiertas = []
    enLateral(sub)?.bloque()
    verificar(
      abiertas == [sub] && enLateral(fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) == nil,
      "La barra lateral abre la carpeta en DaisyDisk y no lo ofrece en la Papelera")
    // El disco completo: también para archivos, y sobre un segundo volumen de verdad.
    let tituloDisco = tr("Abrir el disco completo en DaisyDisk")
    func delDisco(_ m: NSMenu) -> URL? {
      abiertas = []
      (m.item(withTitle: tituloDisco) as? Accion)?.bloque()
      let fin = Date().addingTimeInterval(5)
      while abiertas.isEmpty && Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
      return abiertas.first
    }
    func menu(_ seleccion: Set<URL>) -> NSMenu {
      n.seleccion = seleccion
      return n.contextual()
    }
    let desde = [menu([archivo]), menu([carpeta]), menu([])].map { delDisco($0)?.path }
    verificar(desde == ["/", "/", "/"], "El disco completo se abre desde archivo, carpeta y espacio vacío · \(desde)")
    verificar(
      menu([carpeta, archivo]).item(withTitle: tituloDisco) == nil,
      "El disco completo no se ofrece para varios elementos")
    let vol = base.appendingPathComponent("Volumen", isDirectory: true)
    let dmg = base.appendingPathComponent("v18.dmg")
    verificar(
      dxHdiutil(["create", "-quiet", "-size", "10m", "-fs", "APFS", "-volname", "V18", dmg.path]) == 0
        && dxHdiutil(["attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", vol.path, dmg.path]) == 0,
      "Volumen de prueba para DaisyDisk")
    defer { _ = dxHdiutil(["detach", "-quiet", "-force", vol.path]) }
    let otro = vol.appendingPathComponent("otro.txt")
    try dxEscribir(otro, "otro")
    let enlace = base.appendingPathComponent("enlace.txt")
    try fm.createSymbolicLink(at: enlace, withDestinationURL: otro)
    let reales = try [otro, enlace, URL(fileURLWithPath: "/Applications/Safari.app")].map {
      try DaisyDisk.disco(de: $0).clave
    }
    verificar(
      reales == [vol.clave, vol.clave, "/"],
      "Cada elemento da su propio disco, y los volúmenes ocultos del sistema, el interno · \(reales)")
    n.discos = [Ubicacion(url: vol, nombre: "V18", simbolo: "externaldrive", color: 0)]
    let filaDisco = lateral.menuFila(.discos, n.discos[0])
    verificar(
      filaDisco.item(withTitle: tr("Abrir en DaisyDisk")) != nil
        && filaDisco.item(withTitle: tituloDisco) == nil,
      "Sobre un disco no se repite la opción del disco completo")
    let filaArchivo = Ubicacion(url: otro, nombre: "otro", simbolo: "doc", color: 0, esArchivo: true)
    verificar(
      delDisco(lateral.menuFila(.favoritos, filaArchivo))?.clave == vol.clave,
      "Un archivo de la barra lateral abre su disco")
    DaisyDisk.aplicacion = { nil }
    verificar(
      [menu([carpeta]), menu([archivo]), menu([])].allSatisfy { m in
        !m.items.contains { $0.title.contains("DaisyDisk") }
      }, "Sin DaisyDisk instalado, las opciones no aparecen")
    n.detener()
  }
}
