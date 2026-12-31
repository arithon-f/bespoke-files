// SPDX-License-Identifier: MIT
import AppKit
import Darwin

// Revisión independiente de los datos de la 1.6: lo que se confirmó puede cambiar antes de su turno.
extension Pruebas {
  static func probarVersion17Datos() throws {
    let base = raiz.appendingPathComponent("v17-datos", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let nombreSuite = suite + ".v17datos"
    let valores = UserDefaults(suiteName: nombreSuite)!
    let registro = TemporalCopia.registro
    TemporalCopia.registro = base.appendingPathComponent("registro-copias", isDirectory: true)
    var portapapeles = [NSPasteboard]()
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    alConfirmar = { _ in true }
    let dmg = base.appendingPathComponent("disco.dmg")
    let vol = base.appendingPathComponent("disco", isDirectory: true)
    let vol2 = base.appendingPathComponent("disco 1", isDirectory: true)
    defer {
      for v in [vol, vol2] where !Operaciones.mismoVolumen(base, v) { dxDesmontar(v) }
      valores.removePersistentDomain(forName: nombreSuite)
      TemporalCopia.registro = registro
      Papelera.raicesFijas = nil
      Operaciones.alPasoReemplazo = nil
      alAvisar = nil
      alConfirmar = nil
      alPreguntarConflicto = nil
      portapapeles.forEach { $0.releaseGlobally() }
    }
    var fallos = 0
    func comprobar(_ ok: Bool, _ texto: String) {
      if !ok { fallos += 1 }
      print((ok ? "OK · " : "FALLÓ · ") + texto)
      fflush(stdout)
    }
    func girar(_ s: TimeInterval, hasta: () -> Bool = { false }) {
      let limite = Date().addingTimeInterval(s)
      while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func carpeta(_ nombre: String, en padre: URL? = nil) throws -> URL {
      let u = (padre ?? base).appendingPathComponent(nombre, isDirectory: true)
      try fm.createDirectory(at: u, withIntermediateDirectories: true)
      return u
    }
    func abrir(_ u: URL) -> Navegador {
      let pb = NSPasteboard.withUniqueName()
      portapapeles.append(pb)
      let n = Navegador(u, prefs: Preferencias(valores), portapapeles: pb)
      n.entrar()
      esperar(n)
      return n
    }
    func taponar() -> () -> Void {
      let paso = DispatchSemaphore(value: 0)
      let t = ColaOperaciones.compartida.encolar(titulo: "V17 datos", total: 1) { _ in paso.wait() }
      girar(2) { t.estado == .ejecutando }
      return { paso.signal() }
    }
    func libre(_ n: Navegador) { girar(8) { !n.transferencia && !n.esperando } }
    func ej(_ op: Operacion, _ urls: [URL] = [], _ pol: PoliticaConflicto = .omitir) -> Resultado {
      Operaciones.ejecutar(op, sobre: urls, politica: pol, defaults: valores)
    }
    func hijo(_ args: [String]) throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
      p.arguments = ["interrumpir", base.path] + args
      p.standardOutput = FileHandle.nullDevice
      try p.run()
      p.waitUntilExit()
      comprobar(p.terminationStatus == 77, "DS: El proceso hijo murió a mitad de «\(args[0])»")
    }

    // DS-1. El existente se guarda mientras se copian los elementos anteriores del mismo trabajo.
    let o1 = try carpeta("ds1 o")
    let d1 = try carpeta("ds1 d")
    for n in ["1.txt", "2.txt", "3.txt"] { try dxEscribir(o1.appendingPathComponent(n), "nuevo") }
    for n in ["1.txt", "2.txt"] { try dxEscribir(d1.appendingPathComponent(n), "mostrado") }
    alPreguntarConflicto = { _, _, _ in (.reemplazar, true) }
    var editado = false
    Operaciones.alPasoReemplazo = { paso in
      guard paso == "colocado", !editado else { return }
      editado = true
      try? Data("guardado después".utf8).write(to: d1.appendingPathComponent("2.txt"), options: .atomic)
    }
    let n1 = abrir(d1)
    n1.ejecutar(.copiar(d1), ["1.txt", "2.txt", "3.txt"].map { o1.appendingPathComponent($0) })
    libre(n1)
    Operaciones.alPasoReemplazo = nil
    comprobar(
      editado && dxTexto(d1.appendingPathComponent("1.txt")) == "nuevo"
        && dxTexto(d1.appendingPathComponent("2.txt")) == "guardado después"
        && dxTexto(d1.appendingPathComponent("3.txt")) == "nuevo"
        && avisos.count == 1 && avisos[0].contains("2.txt"),
      "DS-1: No se reemplaza una versión guardada después de responder · \(avisos)")

    // DS-2. Lo que llega a la Papelera después de confirmar no se vacía.
    let papelera = try carpeta("ds2 papelera")
    Papelera.raicesFijas = [papelera]
    let viejo = papelera.appendingPathComponent("viejo.txt")
    let cambiado = papelera.appendingPathComponent("cambiado.txt")
    try dxEscribir(viejo, "x")
    try dxEscribir(cambiado, "x")
    let n2 = abrir(try carpeta("ds2"))
    var soltar = taponar()
    n2.vaciarPapelera()
    girar(0.4)
    try dxEscribir(papelera.appendingPathComponent("contrato.docx"), "tirado después")
    try fm.removeItem(at: cambiado)
    try dxEscribir(cambiado, "otro archivo, tirado después")
    soltar()
    libre(n2)
    comprobar(
      dxNombres(papelera) == ["contrato.docx", "cambiado.txt"],
      "DS-2: Vaciar elimina solo lo que había al confirmar · \(dxNombres(papelera))")
    let rVacia = ej(.vaciarPapelera)
    comprobar(
      rVacia.completados.isEmpty && dxNombres(papelera).count == 2,
      "DS-2: Vaciar sin nombrar ninguna Papelera no elimina nada")

    // DS-3. Eliminar de forma permanente algo que otro programa cambió después de confirmar.
    let d3 = try carpeta("ds3")
    let informe = d3.appendingPathComponent("Informe.txt")
    let paquete3 = d3.appendingPathComponent("Nota.rtfd", isDirectory: true)
    let igual = d3.appendingPathComponent("Igual.txt")
    try dxEscribir(informe, "borrador")
    try dxEscribir(igual, "x")
    try dxEscribir(paquete3.appendingPathComponent("TXT.rtf"), "borrador")
    let n3 = abrir(d3)
    avisos = []
    soltar = taponar()
    n3.eliminarInmediatamente([informe, paquete3, igual])
    girar(0.4)
    try Data("versión nueva".utf8).write(to: informe, options: .atomic)
    try dxEscribir(paquete3.appendingPathComponent("TXT.rtf"), "versión nueva")
    soltar()
    libre(n3)
    comprobar(
      dxTexto(informe) == "versión nueva" && !Operaciones.existeEnDisco(igual)
        && dxTexto(paquete3.appendingPathComponent("TXT.rtf")) == "versión nueva"
        && avisos.count == 1 && avisos[0].contains("Informe.txt") && avisos[0].contains("Nota.rtfd"),
      "DS-3: Eliminar no toca lo que cambió después de confirmar · \(avisos)")

    // S-2. Eliminar una carpeta en la que se guardó algo más adentro después de confirmar.
    let causa = try carpeta("ds3/Causa")
    try dxEscribir(causa.appendingPathComponent("Anexos/uno.txt"), "uno")
    avisos = []
    soltar = taponar()
    n3.eliminarInmediatamente([causa])
    girar(0.4)
    try dxEscribir(causa.appendingPathComponent("Anexos/dos.txt"), "guardado después")
    soltar()
    libre(n3)
    comprobar(
      dxTexto(causa.appendingPathComponent("Anexos/dos.txt")) == "guardado después" && avisos.count == 1,
      "S-2: Eliminar una carpeta conserva lo que se guardó dentro después de confirmar · \(avisos)")

    // S-3. Con una pregunta de confirmación abierta, la cola principal se sigue atendiendo.
    var atendido = false
    var durante = false
    alConfirmar = { _ in
      DispatchQueue.main.async { atendido = true }
      girar(1) { atendido }
      durante = atendido
      return false
    }
    n3.eliminarInmediatamente([causa])
    girar(2) { atendido }
    libre(n3)
    alConfirmar = { _ in true }
    comprobar(durante, "S-3: Una confirmación abierta no detiene la cola principal")

    // M-2. Omitir y Conservar ambos no se vuelven a preguntar si el existente cambió.
    var preguntas = 0
    alPreguntarConflicto = { _, b, _ in
      preguntas += 1
      return (b.lastPathComponent == "1.txt" ? .omitir : .conservar, false)
    }
    soltar = taponar()
    n1.ejecutar(.copiar(d1), ["1.txt", "2.txt"].map { o1.appendingPathComponent($0) })
    girar(1.5) { preguntas == 2 }
    girar(0.2)
    for n in ["1.txt", "2.txt"] { try dxEscribir(d1.appendingPathComponent(n), "cambió") }
    soltar()
    libre(n1)
    comprobar(
      preguntas == 2 && dxTexto(d1.appendingPathComponent("1.txt")) == "cambió"
        && dxTexto(d1.appendingPathComponent("2.txt")) == "cambió" && dxNombres(d1).count == 4,
      "M-2: Omitir y Conservar ambos valen aunque el existente cambie · \(preguntas), \(dxNombres(d1).sorted())")

    // DS-4. Un paquete que se guarda por dentro mientras se copia el que lo iba a reemplazar.
    for (caso, d) in [
      ("carpeta local", try carpeta("ds4 d")),
      ("nube", try carpeta("ds4 casa/Library/CloudStorage/GoogleDrive-x")),
    ] {
      for paso in ["nuevo", "colocado"] where caso != "nube" || paso == "nuevo" {
        let o = try carpeta("ds4 o").appendingPathComponent("N.rtfd", isDirectory: true)
        let e = d.appendingPathComponent("N.rtfd", isDirectory: true)
        for (u, t) in [(o, "nuevo"), (e, "viejo")] {
          try? fm.removeItem(at: u)
          try dxEscribir(u.appendingPathComponent("TXT.rtf"), t)
        }
        // En «colocado» la versión anterior ya está aparte: quien la tenía abierta puede escribir en ella.
        let abierto = open(e.appendingPathComponent("TXT.rtf").path, O_WRONLY | O_APPEND)
        Operaciones.alPasoReemplazo = {
          guard $0 == paso else { return }
          _ = write(abierto, " y guardado", 11)
          if paso == "nuevo" { try? dxEscribir(e.appendingPathComponent("extra.png"), "imagen") }
        }
        let r = ej(.copiar(d), [o], .reemplazar)
        Operaciones.alPasoReemplazo = nil
        close(abierto)
        let textos = dxArbol(d).values.contains(.archivo(Data("viejo y guardado".utf8)))
        comprobar(
          textos && r.errores.count == 1
            && (paso == "colocado" || Operaciones.existeEnDisco(e.appendingPathComponent("extra.png"))),
          "DS-4: Lo guardado dentro de un paquete durante el reemplazo se conserva (\(caso), \(paso)) · \(r.errores)")
        for n in dxNombres(d) { try? fm.removeItem(at: d.appendingPathComponent(n)) }
      }
    }

    // DS-5. Morir a mitad de un renombrado masivo.
    let d5 = try carpeta("ds5")
    let docs = (0..<6).map { d5.appendingPathComponent("Escritura \($0).pdf") }
    for (i, u) in docs.enumerated() { try dxEscribir(u, "\(i)") }
    try hijo(["renombrar", "3", d5.path])
    comprobar(
      dxNombres(d5).allSatisfy { !$0.hasPrefix(".") } && dxNombres(d5).count == 6,
      "DS-5: Sin nombres que se pisen, el renombrado masivo no pasa por nombres ocultos · \(dxNombres(d5))")
    for cortes in [2, 8] {
      let d = try carpeta("ds5 cruce \(cortes)")
      for i in 0..<6 { try dxEscribir(d.appendingPathComponent("\(i).txt"), "\(i)") }
      try hijo(["cruzar", "\(cortes)", d.path])
      let ocultos = dxNombres(d).filter { $0.hasPrefix(".") }.count
      TemporalCopia.recuperar()
      let textos = Set(dxNombres(d).compactMap { dxTexto(d.appendingPathComponent($0)) })
      comprobar(
        ocultos > 0 && dxNombres(d).allSatisfy { !$0.hasPrefix(".") } && textos.count == 6
          && dxNombres(TemporalCopia.registro).isEmpty,
        "DS-5: Tras morir con \(cortes) cambios hechos, los nombres ocultos vuelven a la vista · \(dxNombres(d).sorted())")
    }

    // DS-6. Un origen que era archivo cuando se eligió y es carpeta cuando llega su turno.
    let o6 = try carpeta("ds6 o")
    let d6 = try carpeta("ds6 d")
    for (pol, nombre) in [(PoliticaConflicto.omitir, "copiar"), (.reemplazar, "reemplazar")] {
      let x = URL(fileURLWithPath: o6.path + "/" + nombre, isDirectory: false)
      try dxEscribir(x, "archivo")
      if pol == .reemplazar { try dxEscribir(d6.appendingPathComponent(nombre), "destino") }
      _ = try x.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey])
      try fm.removeItem(atPath: x.path)
      try dxEscribir(o6.appendingPathComponent(nombre).appendingPathComponent("dentro.txt"), "1")
      let r = ej(.copiar(d6), [x], pol)
      let final = d6.appendingPathComponent(nombre)
      comprobar(
        pol == .reemplazar
          ? r.errores.count == 1 && dxTexto(final) == "destino"
          : r.errores.isEmpty && dxTexto(final.appendingPathComponent("dentro.txt")) == "1",
        "DS-6: Al \(nombre) vale lo que el origen es ahora, no lo que era · \(r.errores)")
    }

    // DS-7. Un traslado entre volúmenes que no pudo borrar todo el original.
    verificar(
      dxHdiutil(["create", "-quiet", "-size", "24m", "-fs", "APFS", "-volname", "BF17D", dmg.path]) == 0,
      "V17-datos: imagen de prueba creada")
    func montar(_ v: URL) -> Bool {
      try? fm.createDirectory(at: v, withIntermediateDirectories: true)
      _ = dxHdiutil(["attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", v.path, dmg.path])
      return !Operaciones.mismoVolumen(base, v)
    }
    verificar(montar(vol), "V17-datos: imagen de prueba montada")
    let caso7 = try carpeta("ds7/Caso")
    for n in ["a.txt", "z.txt"] { try dxEscribir(caso7.appendingPathComponent(n), n) }
    let nota7 = try carpeta("ds7").appendingPathComponent("antes.txt")
    try dxEscribir(nota7, "x")
    var hist = [ej(.renombrar("después.txt"), [nota7]).cambios]
    var reh = [[Traslado]]()
    chflags(caso7.appendingPathComponent("z.txt").path, UInt32(UF_IMMUTABLE))
    let r7 = ej(.mover(vol), [caso7])
    Operaciones.anotarHistorial(.mover(vol), r7, historial: &hist, rehacer: &reh)
    chflags(caso7.appendingPathComponent("z.txt").path, 0)
    comprobar(
      r7.errores.count == 1 && r7.completados.isEmpty && hist.isEmpty && r7.fallidos.isEmpty
        && dxNombres(vol.appendingPathComponent("Caso")) == ["a.txt", "z.txt"],
      "DS-7: Un traslado a medias no deja que ⌘Z deshaga otra cosa anterior · \(r7.errores), \(hist.count)")
    let caso8 = try carpeta("ds7/Causa")
    for n in ["a.txt", "z.txt"] { try dxEscribir(caso8.appendingPathComponent(n), n) }
    let r8 = ej(.mover(vol), [caso8])
    Operaciones.anotarHistorial(.mover(vol), r8, historial: &hist, rehacer: &reh)
    let z = vol.appendingPathComponent("Causa/z.txt")
    chflags(z.path, UInt32(UF_IMMUTABLE))
    let u8 = ej(.deshacer(hist.last ?? []))
    Operaciones.anotarHistorial(.deshacer(hist.last ?? []), u8, historial: &hist, rehacer: &reh)
    chflags(z.path, 0)
    comprobar(
      r8.errores.isEmpty && u8.errores.count == 1 && hist.isEmpty && dxNombres(caso8) == ["a.txt", "z.txt"],
      "DS-7: Deshacer que no puede borrar la copia lo dice una vez y sale del historial · \(u8.errores), \(hist.count)")

    // H-1. Con el disco desconectado, los pasos encadenados de un lote esperan todos.
    let lote = try carpeta("h1", en: vol)
    for n in ["1", "2", "3"] { try dxEscribir(lote.appendingPathComponent(n + ".txt"), n) }
    let rh = ej(.renombrarLote(["1", "2", "3"].map {
      (lote.appendingPathComponent($0 + ".txt"), "\(Int($0)! + 1).txt")
    }))
    hist = [rh.cambios]
    dxDesmontar(vol)
    let sinDisco = ej(.deshacer(hist[0]))
    Operaciones.anotarHistorial(.deshacer(hist[0]), sinDisco, historial: &hist, rehacer: &reh)
    let esperan = hist.first?.count
    verificar(montar(vol), "V17-datos: el disco se reconecta")
    let conDisco = ej(.deshacer(hist.first ?? []))
    comprobar(
      rh.errores.isEmpty && sinDisco.errores.count == 1 && esperan == 3 && conDisco.errores.isEmpty
        && ["1", "2", "3"].allSatisfy { dxTexto(lote.appendingPathComponent($0 + ".txt")) == $0 },
      "H-1: Deshacer un lote sin el disco no pierde pasos · \(sinDisco.errores), \(esperan ?? 0), \(dxNombres(lote).sorted())")

    // DS-8. Tras morir a mitad de un reemplazo, el disco vuelve en otra ruta y la carpeta cambió de nombre.
    let o9 = try carpeta("ds8 o", en: vol)
    let d9 = try carpeta("ds8 d", en: vol)
    try dxEscribir(o9.appendingPathComponent("a.txt"), "NUEVA")
    try dxEscribir(d9.appendingPathComponent("a.txt"), "VIEJA")
    try hijo(["nuevo", "mover", o9.appendingPathComponent("a.txt").path, d9.path])
    try fm.moveItem(at: d9, to: vol.appendingPathComponent("ds8 otra"))
    dxDesmontar(vol)
    verificar(montar(vol2), "V17-datos: la imagen vuelve en otra ruta")
    TemporalCopia.recuperar()
    let otra = vol2.appendingPathComponent("ds8 otra")
    let versiones = Set(
      (dxNombres(otra).map { otra.appendingPathComponent($0) }
        + dxNombres(vol2.appendingPathComponent("ds8 o")).map {
          vol2.appendingPathComponent("ds8 o").appendingPathComponent($0)
        }).filter { !$0.lastPathComponent.hasPrefix(".") }.compactMap { dxTexto($0) })
    comprobar(
      versiones == ["NUEVA", "VIEJA"] && dxRestos(vol2).isEmpty && dxNombres(TemporalCopia.registro).isEmpty,
      "DS-8: Un reemplazo cortado se recupera aunque el disco vuelva en otra ruta y la carpeta tenga otro nombre · \(versiones), \(dxRestos(vol2))")

    // DS-9. Intercambio de nombres en el que uno cambió: el otro no puede bloquear ⌘Z.
    for editar in ["A.txt", "B.txt"] {
      let d = try carpeta("ds9 " + editar)
      let (a, b) = (d.appendingPathComponent("A.txt"), d.appendingPathComponent("B.txt"))
      try dxEscribir(a, "a")
      try dxEscribir(b, "b")
      hist = [ej(.renombrarLote([(a, "B.txt"), (b, "A.txt")])).cambios]
      try Data("editado".utf8).write(to: d.appendingPathComponent(editar), options: .atomic)
      let op = Operacion.deshacer(hist[0])
      let u = ej(op)
      Operaciones.anotarHistorial(op, u, historial: &hist, rehacer: &reh)
      comprobar(
        !u.errores.isEmpty && hist.isEmpty && dxNombres(d) == ["A.txt", "B.txt"]
          && dxTexto(d.appendingPathComponent(editar)) == "editado",
        "DS-9: Un intercambio que ya no se puede deshacer sale del historial (cambió \(editar)) · \(u.errores)")
    }
    verificar(fallos == 0, "Datos 1.6 sin errores")
  }

  /// Proceso hijo: renombra en lote y muere tras tantos cambios de nombre. Argumentos: clase, cuántos, carpeta.
  static func interrumpirLote(_ args: [String]) {
    let d = URL(fileURLWithPath: args[2], isDirectory: true)
    var quedan = Int(args[1])!
    Operaciones.alPasoReemplazo = {
      guard $0 == "renombrado" else { return }
      quedan -= 1
      if quedan == 0 { _exit(77) }
    }
    let pares = (0..<6).map { i in
      args[0] == "cruzar"
        ? (d.appendingPathComponent("\(i).txt"), "\((i + 1) % 6).txt")
        : (d.appendingPathComponent("Escritura \(i).pdf"), "Doc \(i).pdf")
    }
    _ = Operaciones.ejecutar(.renombrarLote(pares), sobre: [])
    exit(1)
  }
}
