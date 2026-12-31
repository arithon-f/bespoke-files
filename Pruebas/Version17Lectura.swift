// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  private static func girar(_ segundos: TimeInterval, hasta: () -> Bool = { false }) {
    let limite = Date().addingTimeInterval(segundos)
    while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  }
  private static func asentar(_ w: NSWindow) {
    let host = w.contentView!.superview!
    for _ in 0..<2 {
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
  }

  static func probarVersion17Lectura() throws {
    let nombreSuite = suite + ".v17l"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let prefsL = Preferencias(valores)
    // Sin índice: Spotlight no se mete a medias con los archivos recién creados.
    let base = raiz.appendingPathComponent("v17-lectura.noindex", isDirectory: true)
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    func carpeta(_ ruta: String, _ archivos: [String] = []) throws -> URL {
      let u = base.appendingPathComponent(ruta, isDirectory: true)
      try fm.createDirectory(at: u, withIntermediateDirectories: true)
      for a in archivos { try dxEscribir(u.appendingPathComponent(a), a) }
      return u
    }
    func abrir(_ u: URL) -> Navegador {
      let n = Navegador(u, prefs: prefsL, portapapeles: pb)
      n.entrar()
      esperar(n)
      return n
    }
    func nombres(_ n: Navegador) -> [String] { n.visibles.map(\.nombre) }
    let indexadaPrevia = BuscadorSpotlight.indexada, plazoPrevio = BuscadorSpotlight.plazo
    defer {
      BuscadorSpotlight.indexada = indexadaPrevia
      BuscadorSpotlight.plazo = plazoPrevio
      alAvisar = nil
    }

    let id = UUID()
    let origen = EntradaCarpeta(pestana: id, ruta: "/a")
    let destino = EntradaCarpeta(pestana: id, ruta: "/b")
    verificar(destino.animar(desde: origen, intervalo: 1, omitir: false)
      && origen.animar(desde: destino, intervalo: 1, omitir: false),
      "El fundido acompaña la ida y la vuelta")
    for anterior in [nil, destino, EntradaCarpeta(pestana: UUID(), ruta: "/a")] {
      verificar(!destino.animar(desde: anterior, intervalo: 1, omitir: false),
        "Sin fundido al iniciar, recargar o cambiar de pestaña")
    }
    verificar(!destino.animar(desde: origen, intervalo: 0.08, omitir: false)
      && !destino.animar(desde: origen, intervalo: 1, omitir: true),
      "Navegación rápida y contraste aumentado omiten el fundido")

    try probarConsulta17()

    // UX-01: «Solo aquí» y el recorrido por nombre usan la misma regla.
    let contratos = try carpeta("contratos", [
      "Arriendo - Contrato 2024.docx", "Contrato_arriendo.docx", "Contrato de arriendo.pdf",
      "Contrato arriendo.pdf", "Contrato de trabajo.pdf",
    ])
    let n = abrir(contratos)
    n.alcanceBusqueda = .aqui
    n.consulta = "contrato arriendo"
    let sueltas = n.visibles.count
    n.consulta = "\"contrato arriendo\""
    verificar(sueltas == 4 && nombres(n) == ["Contrato arriendo.pdf"],
      "UX-01: dos palabras se buscan por separado y las comillas piden la frase exacta (\(sueltas))")
    n.detener()

    // UX-02, UX-16, TP-01, E15 y M10: qué dice la búsqueda en cada caso.
    let muchos = try carpeta("muchos")
    for i in 0..<30 {
      let c = try carpeta("muchos/Cliente \(i)/Antecedentes")
      for j in 0..<170 { fm.createFile(atPath: c.path + "/Escrito \(j).txt", contents: Data()) }
    }
    try dxEscribir(muchos.appendingPathComponent("Cliente 29/Antecedentes/Contrato unico.txt"), "x")
    var consultadas = 0
    let candado = NSLock()
    BuscadorSpotlight.indexada = { _ in candado.withLock { consultadas += 1 }; return false }
    let b = abrir(muchos)
    func buscar(_ t: String) {
      b.consulta = t
      girar(20) { !b.buscandoSpotlight }
    }
    buscar("contrato unico")
    verificar(
      nombres(b) == ["Contrato unico.txt"] && b.busquedaPorNombre && !b.busquedaIncompleta
        && !b.busquedaTruncada,
      "M10: sin índice se revisan los más de 5.000 elementos y aparece el documento")
    buscar("noexistezz")
    verificar(
      b.visibles.isEmpty && b.busquedaPorNombre && !b.busquedaIncompleta && !b.busquedaTruncada,
      "M10: sin índice y sin coincidencias, la búsqueda terminó y no pide un término más preciso")
    BuscadorSpotlight.plazo = 0
    buscar("contrato unico")
    let detenida = b.visibles.isEmpty && b.busquedaIncompleta && !b.busquedaTruncada
    var tramos = 0
    while b.busquedaIncompleta && tramos < 200 {
      b.continuarBusqueda()
      girar(5) { !b.buscandoSpotlight }
      tramos += 1
    }
    verificar(
      detenida && tramos > 1 && nombres(b) == ["Contrato unico.txt"],
      "UX-02: un recorrido detenido avisa que quedó incompleto y continuar llega al documento (\(tramos) tramos)")
    BuscadorSpotlight.plazo = plazoPrevio
    buscar("escrito")
    verificar(
      b.busquedaTruncada && !b.busquedaIncompleta && b.visibles.count == Recorrido.limite,
      "UX-02: el límite de resultados tiene su propio aviso (\(b.visibles.count))")
    BuscadorSpotlight.indexada = { _ in candado.withLock { consultadas += 1 }; return true }
    buscar("noexistezz")
    verificar(
      b.visibles.isEmpty && !b.busquedaPorNombre && !b.busquedaIncompleta && !b.busquedaTruncada,
      "E15 y UX-16: en una carpeta indexada sin coincidencias no se recorre ni se dice que falta el índice")
    b.detener()
    let sinIndice = try carpeta("ajena.noindex", ["a.txt"])
    verificar(!indexadaPrevia(sinIndice), "Una carpeta .noindex se reconoce sin índice")
    let falsaNube = try carpeta("casa/Library/CloudStorage/GoogleDrive-x/Causas", ["Contrato.txt"])
    let antesNube = consultadas
    BuscadorSpotlight.indexada = { _ in candado.withLock { consultadas += 1 }; return false }
    let nn = abrir(falsaNube)
    nn.consulta = "noexistezz"
    girar(10) { !nn.buscandoSpotlight }
    verificar(
      !nn.buscandoSpotlight && consultadas == antesNube && !nn.busquedaPorNombre,
      "Una cuenta de nube no se recorre al buscar")
    nn.detener()
    var r = Recorrido(base.appendingPathComponent("casa", isDirectory: true))
    while !r.completo { r.avanzar(ConsultaBusqueda("contrato", .todos), ocultos: true, montajes: []) }
    verificar(r.encontrados.isEmpty, "El recorrido por nombre no entra a las cuentas de nube que encuentra")

    // UX-06: los resultados siguen a los archivos.
    let casos = try carpeta("casos")
    for c in ["A", "B", "C"] { try dxEscribir(casos.appendingPathComponent("\(c)/Contrato \(c).docx"), c) }
    let s = abrir(casos)
    s.consulta = "contrato"
    girar(10) { !s.buscandoSpotlight }
    let tres = s.visibles.count
    try fm.removeItem(at: casos.appendingPathComponent("A/Contrato A.docx"))
    try fm.moveItem(
      at: casos.appendingPathComponent("B/Contrato B.docx"),
      to: casos.appendingPathComponent("B/Contrato B firmado.docx"))
    s.cargar()
    girar(5) { s.visibles.count == 2 && !s.esperando }
    verificar(
      tres == 3 && nombres(s) == ["Contrato B firmado.docx", "Contrato C.docx"],
      "UX-06: al releer desaparece lo borrado y se ve el nombre nuevo de lo renombrado · \(nombres(s))")
    try dxEscribir(casos.appendingPathComponent("D/Contrato D.docx"), "D")
    s.actualizar()
    girar(10) { !s.buscandoSpotlight && s.visibles.count == 3 }
    verificar(nombres(s).contains("Contrato D.docx"), "UX-06: ⌘R vuelve a buscar")

    // UX-07: la búsqueda se conserva al cambiar de pestaña, entrar a una carpeta y volver.
    s.filtroBusqueda = .nombre
    girar(10) { !s.buscandoSpotlight }
    let elegido = s.visibles[1].url
    s.seleccion = [elegido]
    s.abrirPestana(contratos)
    esperar(s)
    let otraSinBusqueda = s.consulta.isEmpty && s.visibles.count == 5
    s.elegir(0)
    esperar(s)
    girar(1)
    let trasPestana = s.consulta == "contrato" && s.filtroBusqueda == .nombre && s.visibles.count == 3
      && s.seleccion.map(\.clave) == [elegido.clave] && s.busquedaPorNombre
    s.ir(casos.appendingPathComponent("C"))
    esperar(s)
    let enCarpeta = s.consulta.isEmpty && nombres(s) == ["Contrato C.docx"]
    s.atras()
    esperar(s)
    girar(1)
    verificar(
      otraSinBusqueda && trasPestana && enCarpeta && s.consulta == "contrato" && s.visibles.count == 3,
      "UX-07: la búsqueda vuelve con su filtro, sus resultados y su selección (\(otraSinBusqueda) \(trasPestana) \(enCarpeta) \(s.consulta) \(s.visibles.count))")
    s.ir(casos)
    esperar(s)
    verificar(s.consulta.isEmpty && s.visibles.count == 4, "UX-07: ir a la misma carpeta deja la búsqueda")

    // UX-18: reabrir una pestaña cuya carpeta ya no existe lo dice.
    let fugaz = try carpeta("fugaz", ["x"])
    s.abrirPestana(fugaz)
    esperar(s)
    s.cerrar(s.indice)
    esperar(s)
    try fm.removeItem(at: fugaz)
    s.reabrirPestanaCerrada()
    girar(5) { s.error != nil }
    verificar(
      s.pestanas.count == 3 && s.url.clave == fugaz.clave && s.error != nil,
      "UX-18: reabrir una pestaña cuya carpeta ya no existe la muestra con el error · \(s.pestanas.count) \(s.url.lastPathComponent)")
    // E5: y si la carpeta vuelve a crearse, se nota sola.
    _ = try carpeta("fugaz", ["dos", "tres"])
    girar(5) { s.visibles.count == 2 }
    verificar(s.error == nil && s.visibles.count == 2, "E5: una carpeta borrada y vuelta a crear se muestra sola")

    // UX-18: alias y enlaces rotos avisan; un enlace a un volumen ausente conserva la dirección.
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    let roto = base.appendingPathComponent("roto")
    try fm.createSymbolicLink(at: roto, withDestinationURL: base.appendingPathComponent("no-esta"))
    s.mostrarOriginal(roto)
    girar(3) { !avisos.isEmpty }
    let originalAlias = try carpeta("para-alias", ["o.txt"]).appendingPathComponent("o.txt")
    let alias = base.appendingPathComponent("alias")
    try URL.writeBookmarkData(
      originalAlias.bookmarkData(options: .suitableForBookmarkFile), to: alias)
    var encontrado = false
    if case .existe(let u, esCarpeta: false) = Navegador.original(de: alias) { encontrado = u.clave == originalAlias.clave }
    try fm.removeItem(at: originalAlias)
    s.mostrarOriginal(alias)
    girar(3) { avisos.count == 2 }
    verificar(
      encontrado && avisos.count == 2 && avisos[0].contains("roto") && avisos[1].contains("alias"),
      "UX-18: «Mostrar original» avisa cuando el original no se encuentra · \(avisos)")
    let lejos = base.appendingPathComponent("lejos")
    try fm.createSymbolicLink(
      atPath: lejos.path, withDestinationPath: "/Volumes/NAS-inexistente-BF/Casos/doc.txt")
    s.mostrarOriginal(lejos)
    girar(3) { s.desconectada }
    verificar(
      s.desconectada && s.url.path == "/Volumes/NAS-inexistente-BF/Casos",
      "UX-18: el original en un servidor desconectado abre su dirección para poder conectarla")
    avisos = []
    s.ejecutar(.crear(s.url, "x"), [])
    verificar(
      avisos.count == 1 && !s.transferencia,
      "No se escribe en una ruta de /Volumes sin su volumen")
    s.detener()

    try probarCambios17(carpeta: carpeta, abrir: abrir)
    try probarTamanos17(carpeta: carpeta, prefsL: prefsL, abrir: abrir)
    try probarVolumen17(carpeta: carpeta, valores: valores, abrir: abrir)
  }

  private static func probarConsulta17() throws {
    let t = { (s: String) in ConsultaBusqueda(s, .todos).terminos }
    verificar(
      t("contrato  arriendo") == ["contrato", "arriendo"]
        && t("\"contrato de arriendo\" 2024") == ["contrato de arriendo", "2024"]
        && t("“a b” c") == ["a b", "c"] && t("\"sin cerrar") == ["sin cerrar"] && t("\"") == ["\""],
      "UX-01: palabras sueltas y frases entre comillas")
    let p = BuscadorSpotlight.predicado(texto: "contrato arriendo", filtro: .pdf)
    let doc = { (nombre: String, texto: String) in
      [
        "kMDItemFSName": nombre, "kMDItemTextContent": texto,
        "kMDItemContentTypeTree": "com.adobe.pdf",
      ]
    }
    verificar(
      p.evaluate(with: doc("Contrato.pdf", "de Arriendo")) && !p.evaluate(with: doc("Contrato.pdf", "nada")),
      "UX-01: Spotlight pide cada palabra en el nombre o en el contenido")
    verificar(
      Nube.argumentosFinder(["/a/b/uno", "/a/b/dos", "/a/c"]) == ["-a", "Finder", "/a/b", "/a"],
      "IG-5: el respaldo abre la carpeta con Finder y no con el visor predeterminado")
    let u = URL(string: "smb://nas.local/Casos")!
    let mensajes = [EHOSTDOWN, ENOENT, EAUTH, 9999].map { Servidor.mensaje($0, u) }
    verificar(
      Set(mensajes).count == 4 && mensajes.allSatisfy { !$0.contains("%@") && $0.contains("nas.local") },
      "TP-04: cada causa de conexión fallida tiene su mensaje")
  }

  private static func probarCambios17(
    carpeta: (String, [String]) throws -> URL, abrir: (URL) -> Navegador
  ) throws {
    // E1: con cambios que no paran, la lista se actualiza igual.
    let viva = try carpeta("viva", [])
    let n = abrir(viva)
    var k = 0, vistos = 0
    let fin = Date().addingTimeInterval(4)
    while Date() < fin && vistos == 0 {
      fm.createFile(atPath: viva.path + "/f\(k)", contents: Data())
      k += 1
      girar(0.1)
      vistos = n.visibles.count
    }
    verificar(vistos > 0, "E1: una carpeta que cambia sin parar se actualiza mientras cambia (\(vistos) de \(k))")
    girar(5) { n.visibles.count == k && !n.esperando }
    verificar(n.visibles.count == k, "E1: al parar los cambios la lista queda completa")
    // E4: un archivo que crece en su lugar.
    let crece = viva.appendingPathComponent("f0")
    try Data(count: 5000).write(to: crece, options: [])
    girar(1)
    n.refrescarAlActivar()
    let sinProgreso = !n.esperando
    girar(5) { n.entrada(de: crece)?.bytes == 5000 }
    verificar(
      sinProgreso && n.entrada(de: crece)?.bytes == 5000,
      "E4: al activar la ventana se ve el tamaño nuevo de un archivo que creció en su lugar")
    girar(0.5)
    let revision = n.revision
    n.refrescarAlActivar()
    girar(1)
    verificar(n.revision == revision, "E4: un refresco sin cambios no redibuja la lista")
    n.detener()

    // E6: lo que se crea mientras se lee la carpeta por primera vez no se pierde.
    let lenta = try carpeta("lenta", [])
    for i in 0..<3000 { fm.createFile(atPath: lenta.path + "/a\(i)", contents: nil) }
    let e6 = Navegador(lenta, prefs: prefs, portapapeles: .withUniqueName())
    let escritor = DispatchGroup()
    e6.entrar()
    DispatchQueue.global(qos: .userInitiated).async(group: escritor) {
      for i in 0..<40 {
        fm.createFile(atPath: lenta.path + "/b\(i)", contents: nil)
        usleep(3000)
      }
    }
    escritor.wait()
    girar(8) { e6.visibles.count == 3040 }
    verificar(
      e6.visibles.count == 3040,
      "E6: lo que llega mientras se lee la carpeta aparece (\(e6.visibles.count) de 3040)")
    // E12: ordenar durante la carga no olvida las carpetas desplegadas.
    let arbol = try carpeta("arbol", [])
    let hija = try carpeta("arbol/hija", ["nieto"])
    e6.ir(arbol)
    esperar(e6)
    e6.despliegues.alternar(e6.visibles[0], en: e6)
    girar(3) { e6.visibles.count == 2 }
    e6.ir(hija)
    esperar(e6)
    e6.atras()
    e6.reordenarActual()
    girar(3) { e6.visibles.count == 2 }
    verificar(e6.visibles.count == 2, "E12: ordenar mientras carga conserva las carpetas desplegadas")
    e6.detener()

    // INT-7: pasar rápido por una pestaña no pierde su posición.
    let larga = try carpeta("larga", (0..<120).map { String(format: "f%03d", $0) })
    let p = Navegador(larga, prefs: prefs, portapapeles: .withUniqueName())
    let w = crearVentana(p, guardar: false)
    p.entrar()
    esperar(p)
    asentar(w)
    p.panel?.scroll(NSPoint(x: 0, y: 500))
    asentar(w)
    p.abrirPestana(arbol)
    esperar(p)
    asentar(w)
    p.elegir(0)
    p.elegir(1)
    esperar(p)
    asentar(w)
    p.elegir(0)
    esperar(p)
    asentar(w)
    verificar(p.panel?.visibleRect.minY == 500,
      "INT-7: una pestaña por la que se pasó sin cargar conserva su posición (\(p.panel?.visibleRect.minY ?? -1))")
    // V17: dos ventanas en la misma carpeta comparten sus opciones.
    let q = Navegador(larga, prefs: prefs, portapapeles: .withUniqueName())
    q.iniciar()
    esperar(q)
    p.iniciar()
    esperar(p)
    p.actualizarVista { $0.alturaFila = 33 }
    let recibida = q.vista.alturaFila
    q.actualizarVista { $0.fechasRelativas = false }
    verificar(
      recibida == 33 && p.vista.alturaFila == 33 && !p.vista.fechasRelativas,
      "V17: cambiar una opción en una ventana no revive las antiguas de la otra (\(recibida))")
    q.detener()
    p.detener()
    w.close()
  }

  private static func probarTamanos17(
    carpeta: (String, [String]) throws -> URL, prefsL: Preferencias, abrir: (URL) -> Navegador
  ) throws {
    let calc = CalculadorTamanos.compartido
    let u = try carpeta("tamanos", [])
    for i in 0..<120 {
      let c = u.appendingPathComponent(String(format: "c%03d/sub", i), isDirectory: true)
      try fm.createDirectory(at: c, withIntermediateDirectories: true)
      try Data(count: (i + 1) * 1000).write(to: c.appendingPathComponent("x"))
    }
    var p = Presentacion()
    p.columna = .tamano
    p.ascendente = false
    p.calcularTamanos = true
    prefsL[u] = p
    let n = abrir(u)
    girar(15) { n.visibles.first?.nombre == "c119" && n.visibles.last?.nombre == "c000" }
    verificar(
      n.visibles.prefix(3).map(\.nombre) == ["c119", "c118", "c117"] && n.visibles.last?.nombre == "c000",
      "E2: ordenar por tamaño mide y ordena todas las carpetas, no solo las visibles")
    try Data(count: 5_000_000).write(to: u.appendingPathComponent("c000/sub/y"))
    n.actualizar()
    girar(10) { n.visibles.first?.nombre == "c000" }
    verificar(
      n.visibles.first.flatMap(calc.tamanoEnCache) == 5_001_000,
      "E3: ⌘R vuelve a medir una carpeta que cambió por dentro")
    n.detener()

    // E11: dejar de esperar en una ventana no cancela lo que pidió otra.
    calc.limpiar()
    let grande = Entrada.desdeURL(u)!
    let a = NSObject(), b = NSObject()
    var listo = (false, false)
    calc.tamano(para: grande, dueno: a) { listo.0 = true }
    calc.tamano(para: grande, dueno: b) { listo.1 = true }
    calc.cancelarPendientes(de: b)
    girar(5) { listo.0 }
    verificar(listo == (true, false), "E11: navegar en una ventana no cancela los tamaños de otra")
    // E10
    let nube = try carpeta("casa/Library/CloudStorage/GoogleDrive-x/Grande", ["a"])
    verificar(
      !CalculadorTamanos.elegible(Entrada.desdeURL(nube)!) && CalculadorTamanos.elegible(grande),
      "E10: las carpetas de la nube no se recorren para medirlas")

    // E11 y E16: miniaturas.
    let fotos = try carpeta("fotos", [])
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let png = rep.representation(using: .png, properties: [:])!
    for i in 0..<450 { try png.write(to: fotos.appendingPathComponent("f\(i).png")) }
    let es = try Entrada.leer(fotos, ocultos: false)
    var generadas = 0
    func faltan() -> Int {
      es.filter { Miniaturas.compartido.imagen(para: $0, tamano: 58, dueno: a) { generadas += 1 } == nil }.count
    }
    _ = faltan()
    _ = Miniaturas.compartido.imagen(para: es[449], tamano: 58, dueno: b) {}
    Miniaturas.compartido.cancelarPendientes(de: b)
    var restantes = 450
    girar(40) {
      restantes = faltan()
      return restantes == 0
    }
    girar(0.3)
    verificar(
      restantes == 0 && faltan() == 0 && generadas <= 460,
      "E16: 450 miniaturas a la vez quedan todas en memoria sin volver a generarse (faltan \(restantes), generadas \(generadas))")
  }

  private static func probarVolumen17(
    carpeta: (String, [String]) throws -> URL, valores: UserDefaults, abrir: (URL) -> Navegador
  ) throws {
    // IG-6: restaurar la sesión con el servidor desconectado conserva la pestaña.
    let local = try carpeta("sesion", ["a"])
    let nas = "/Volumes/NAS-inexistente-BF/Casos"
    let volumen = Montaje(ruta: "/Volumes/NAS-inexistente-BF", recurso: URL(string: "smb://nas/Casos"), uuid: nil)
    let app = Aplicacion()
    app.sesionDefaults = valores
    valores.set(
      try JSONEncoder().encode([
        SesionVentana(
          x: 80, y: 80, ancho: 900, alto: 600, pestanas: [local.path, nas], indice: 1,
          volumenes: [nil, volumen])
      ]), forKey: Aplicacion.llaveSesion)
    let restaurada = app.restaurarSesionGuardada()
    let nav = app.ventanas[0].navegador
    girar(5) { nav.desconectada }
    app.guardarSesion()
    let guardada = try JSONDecoder().decode(
      [SesionVentana].self, from: valores.data(forKey: Aplicacion.llaveSesion)!)
    verificar(
      restaurada && nav.desconectada && nav.url.path == nas && !nav.esperando && nav.error == nil
        && guardada[0].pestanas == [local.path, nas] && guardada[0].volumenes == [nil, volumen],
      "IG-6: una pestaña de un servidor desconectado conserva su dirección al restaurar la sesión")

    // UX-17: volver a conectar monta el mismo recurso y la pestaña sigue ahí, aunque cambie la ruta.
    let montar = Navegador.montarRecurso
    defer { Navegador.montarRecurso = montar }
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    var pedido: URL?
    var responder: ((Int32, String?) -> Void)?
    Navegador.montarRecurso = { pedido = $0; responder = $1 }
    nav.reconectar()
    let progreso = nav.esperando && nav.desconectada
    responder?(EHOSTDOWN, nil)
    girar(2) { !nav.esperando }
    verificar(
      progreso && pedido == volumen.recurso && nav.desconectada && nav.url.path == nas && avisos.count == 1,
      "UX-17: volver a conectar muestra progreso y, si falla, explica la causa · \(avisos)")
    let otraRuta = try carpeta("NAS-1/Casos", ["uno", "dos"])
    nav.reconectar()
    responder?(0, otraRuta.deletingLastPathComponent().path)
    girar(5) { nav.visibles.count == 2 }
    verificar(
      !nav.desconectada && nav.url.clave == otraRuta.clave && nav.visibles.count == 2,
      "UX-17: al conectar, la pestaña vuelve a su carpeta aunque el recurso se monte en otra ruta")
    for (_, w) in app.ventanas { w.close() }

    // Un volumen real que se desmonta y vuelve en otra ruta.
    let img = raiz.appendingPathComponent("v17.dmg")
    let m1 = raiz.appendingPathComponent("v17-vol", isDirectory: true)
    let m2 = raiz.appendingPathComponent("v17-vol-2", isDirectory: true)
    guard
      dxHdiutil(["create", "-quiet", "-size", "20m", "-fs", "APFS", "-volname", "BFDX17", img.path]) == 0,
      dxHdiutil(["attach", "-quiet", "-nobrowse", "-mountpoint", m1.path, img.path]) == 0
    else { return verificar(false, "Montar la imagen de prueba de lectura") }
    defer {
      dxDesmontar(m1)
      dxDesmontar(m2)
    }
    let dentro = m1.appendingPathComponent("Casos", isDirectory: true)
    try dxEscribir(dentro.appendingPathComponent("doc.txt"), "x")
    try dxEscribir(dentro.appendingPathComponent("otro.txt"), "x")
    let v = abrir(dentro)
    v.seleccion = [v.visibles[1].url]
    dxDesmontar(m1)
    v.perderVolumen(m1)
    verificar(
      v.desconectada && v.url.clave == dentro.clave && v.visibles.isEmpty,
      "UX-17: al desaparecer el volumen la pestaña conserva su dirección")
    v.cargar()
    girar(3) { !v.esperando }
    let sigue = v.desconectada && v.url.clave == dentro.clave
    _ = dxHdiutil(["attach", "-quiet", "-nobrowse", "-mountpoint", m2.path, img.path])
    v.cargar()
    girar(5) { v.visibles.count == 2 }
    verificar(
      sigue && !v.desconectada && v.url.clave == m2.appendingPathComponent("Casos").clave
        && v.seleccion.map(\.lastPathComponent) == ["otro.txt"],
      "UX-17: el mismo volumen se reconoce aunque vuelva en otra ruta, con su selección · \(v.url.path) \(v.seleccion.count)")
    v.detener()
    // El disco de inicio aparece en /Volumes como un enlace a la raíz.
    let inicio = try fm.contentsOfDirectory(atPath: "/Volumes").first {
      (try? fm.destinationOfSymbolicLink(atPath: "/Volumes/" + $0)) == "/"
    }
    // S-4. El mismo recurso, montado en la misma ruta con otra forma del nombre del servidor.
    let porNombre = Montaje(ruta: "/Volumes/Casos", recurso: URL(string: "smb://nas.local/Casos"), uuid: nil)
    let porIP = Montaje(ruta: "/Volumes/Casos", recurso: URL(string: "smb://10.0.0.5/Casos"), uuid: nil)
    let otro = Montaje(ruta: "/Volumes/Casos", recurso: URL(string: "smb://10.0.0.5/Otro"), uuid: nil)
    let lejos = Montaje(ruta: "/Volumes/Casos-1", recurso: URL(string: "smb://10.0.0.5/Casos"), uuid: nil)
    verificar(
      porNombre.mismo(porIP) && !porNombre.mismo(otro) && !porNombre.mismo(lejos),
      "S-4: Un recurso en la misma ruta es el mismo aunque el servidor responda con otro nombre")
    verificar(
      Montaje.ausente(URL(fileURLWithPath: nas))
        && inicio.map { Montaje.ausente(URL(fileURLWithPath: "/Volumes/\($0)/Users")) } != true
        && !Montaje.ausente(dentro) && Montaje.leer(en: dentro) == nil,
      "Una ruta de /Volumes sin volumen se reconoce ausente")
  }
}
