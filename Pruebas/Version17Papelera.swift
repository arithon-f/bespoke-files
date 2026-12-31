// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion17Papelera() throws {
    let base = raiz.appendingPathComponent("v17-papelera", isDirectory: true)
    let nombreSuite = suite + ".v17papelera"
    let defaults = UserDefaults(suiteName: nombreSuite)!
    defer {
      defaults.removePersistentDomain(forName: nombreSuite)
      Papelera.raicesFijas = nil
      Papelera.simularSinPapelera = false
      alConfirmar = nil
      alAvisar = nil
    }
    try v17Vaciar(base.appendingPathComponent("vaciar", isDirectory: true), defaults)
    try v17Rapidez(base.appendingPathComponent("rapidez", isDirectory: true), defaults)
    try v17Historial(base.appendingPathComponent("historial", isDirectory: true), defaults)
    try v17Ventana(base.appendingPathComponent("ventana", isDirectory: true), defaults)
    try v17Disco(base.appendingPathComponent("disco", isDirectory: true), defaults)
  }

  private static func v17Ejecutar(
    _ op: Operacion, _ urls: [URL] = [], _ defaults: UserDefaults,
    cancelado: @escaping () -> Bool = { false }
  ) -> Resultado {
    Operaciones.ejecutar(op, sobre: urls, politica: .omitir, defaults: defaults, cancelado: cancelado)
  }

  private static func v17Girar(_ segundos: TimeInterval = 5, hasta: () -> Bool) {
    let limite = Date().addingTimeInterval(segundos)
    while !hasta(), Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  }

  // M2, MD-5 y UX-08: vaciar, con Papeleras de mentira.
  private static func v17Vaciar(_ base: URL, _ defaults: UserDefaults) throws {
    let p1 = base.appendingPathComponent("uno", isDirectory: true)
    let p2 = base.appendingPathComponent("Disco Dos/.Trashes/501", isDirectory: true)
    let p3 = base.appendingPathComponent("Disco Tres/.Trashes/501", isDirectory: true)
    let fuera = base.appendingPathComponent("fuera.txt")
    verificar(!Papelera.vaciadoPermitido, "La suite no puede vaciar la Papelera real")
    for d in [p1, p2, p3] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
    try dxEscribir(fuera, "se queda")
    Papelera.raicesFijas = [p1, p2, p3]
    defer { Papelera.raicesFijas = nil }

    let bloqueado = p1.appendingPathComponent("bloqueado.txt")
    try dxEscribir(bloqueado, "x")
    chflags(bloqueado.path, UInt32(UF_IMMUTABLE))
    let cerrada = p2.appendingPathComponent("cerrada", isDirectory: true)
    try dxEscribir(cerrada.appendingPathComponent("dentro.txt"), "x")
    chmod(cerrada.path, 0)
    let ilegible = p3.appendingPathComponent("ilegible.txt")
    try dxEscribir(ilegible, "x")
    try fm.createSymbolicLink(at: p1.appendingPathComponent("enlace"), withDestinationURL: fuera)
    let desconectado = URL(fileURLWithPath: "/Volumes/BFDX-no-conectado/.Trashes/501/acta.txt")
    for u in [bloqueado, cerrada, ilegible, desconectado] {
      Papelera.registrar(
        origen: base.appendingPathComponent("de " + u.lastPathComponent), enPapelera: u,
        defaults: defaults)
    }
    chmod(p3.path, 0)
    let r = v17Ejecutar(.vaciarPapelera, [p1, p2, p3], defaults)
    chmod(p3.path, 0o700)
    verificar(
      r.completados.count == 3 && dxNombres(p1).isEmpty && dxNombres(p2).isEmpty
        && dxTexto(fuera) == "se queda",
      "M2: Vaciar borra lo bloqueado y lo que no se puede leer, solo dentro de las Papeleras · \(r.errores)")
    verificar(
      r.errores.count == 1 && r.errores[0].contains("Disco Tres") && dxTexto(ilegible) == "x",
      "M2: Una Papelera que no se puede leer se informa con el nombre de su disco · \(r.errores)")

    for n in ["a.txt", "b.txt", "c.txt"] { try dxEscribir(p1.appendingPathComponent(n), n) }
    for n in ["a.txt", "b.txt", "c.txt"] {
      let u = p1.appendingPathComponent(n)
      Papelera.registrar(origen: base.appendingPathComponent("de " + n), enPapelera: u, defaults: defaults)
    }
    var consultas = 0
    let rc = v17Ejecutar(.vaciarPapelera, [p1], defaults) {
      consultas += 1
      return consultas > 2
    }
    let quedan = dxNombres(p1)
    verificar(
      rc.errores.isEmpty && !quedan.isEmpty && quedan.count + rc.completados.count == 3
        && quedan.allSatisfy {
          Papelera.origen(de: p1.appendingPathComponent($0), defaults: defaults) != nil
        } && rc.completados.allSatisfy { Papelera.origen(de: $0, defaults: defaults) == nil },
      "M2: Al cancelar, lo que queda conserva su ubicación original y lo eliminado la olvida · quedan \(quedan.count)")
    let r2 = v17Ejecutar(.vaciarPapelera, [p1], defaults)
    verificar(
      r2.errores.isEmpty && dxNombres(p1).isEmpty && dxTexto(ilegible) == "x",
      "UX-08: Vaciar solo toca las Papeleras que nombró la pregunta")
    verificar(
      Papelera.origen(de: ilegible, defaults: defaults) != nil
        && Papelera.origen(de: desconectado, defaults: defaults) != nil,
      "MD-5: Vaciar conserva las ubicaciones originales de los discos que no se vaciaron")
    try? fm.removeItem(at: ilegible)
  }

  // MD-2: deshacer y rehacer cientos de elementos en tiempo lineal; el intercambio sigue bien.
  private static func v17Rapidez(_ base: URL, _ defaults: UserDefaults) throws {
    let o = base.appendingPathComponent("o", isDirectory: true)
    let d = base.appendingPathComponent("d", isDirectory: true)
    for u in [o, d] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
    let archivos = (0..<400).map { o.appendingPathComponent("e\($0).txt") }
    for u in archivos { try Data(u.lastPathComponent.utf8).write(to: u) }
    let m = v17Ejecutar(.mover(d), archivos, defaults)
    let t0 = Date()
    let u = v17Ejecutar(.deshacer(m.cambios), [], defaults)
    let t1 = Date()
    let h = v17Ejecutar(.rehacer(u.cambios), [], defaults)
    let t2 = Date()
    let tiempos = (t1.timeIntervalSince(t0), t2.timeIntervalSince(t1))
    verificar(
      m.errores.isEmpty && u.errores.isEmpty && h.errores.isEmpty && u.destinos.count == 400
        && dxNombres(d).count == 400 && dxNombres(o).isEmpty && tiempos.0 < 6 && tiempos.1 < 6,
      "MD-2: Deshacer y rehacer un traslado de 400 elementos toma segundos y no minutos · \(tiempos)")

    let a = base.appendingPathComponent("a.txt")
    let b = base.appendingPathComponent("b.txt")
    try dxEscribir(a, "A")
    try dxEscribir(b, "B")
    let r = v17Ejecutar(.renombrarLote([(a, "b.txt"), (b, "a.txt")]), [], defaults)
    let ur = v17Ejecutar(.deshacer(r.cambios), [], defaults)
    let vuelta = [dxTexto(a), dxTexto(b)]
    let hr = v17Ejecutar(.rehacer(ur.cambios), [], defaults)
    verificar(
      r.errores.isEmpty && ur.errores.isEmpty && hr.errores.isEmpty && vuelta == ["A", "B"]
        && dxTexto(a) == "B" && dxTexto(b) == "A" && dxRestos(base).isEmpty,
      "MD-2: Deshacer y rehacer un intercambio de nombres sigue pasando por nombres temporales")

    // MD-16f: falla a mitad del intercambio. Si se puede volver atrás no queda nada oculto; si no, el
    // error dice qué quedó oculto y de qué archivo era.
    struct Corte: Error {}
    for reversible in [true, false] {
      var movimientos = 0
      var motivo = ""
      do {
        try Operaciones.intercambiar([(a, b), (b, a)]) { desde, hacia in
          movimientos += 1
          if movimientos == 4 || (!reversible && movimientos > 4) { throw Corte() }
          try fm.moveItem(at: desde, to: hacia)
        }
      } catch { motivo = error.localizedDescription }
      let ocultos = dxNombres(base).filter { $0.hasPrefix(".archivos-tmp-") }
      if reversible {
        verificar(
          !motivo.isEmpty && ocultos.isEmpty && dxTexto(a) == "B" && dxTexto(b) == "A",
          "MD-16f: Un intercambio que falla a mitad deja cada nombre como estaba")
      } else {
        verificar(
          ocultos.count == 1 && motivo.contains(ocultos.first!) && motivo.contains("«b.txt»"),
          "MD-16f: Si algo queda con un nombre oculto, el error lo nombra · \(motivo)")
      }
    }
  }

  // MD-6 y UX-04: un paso imposible se informa y se quita; uno que puede reintentarse se queda.
  private static func v17Historial(_ base: URL, _ defaults: UserDefaults) throws {
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    var hist = [[Traslado]]()
    var reh = [[Traslado]]()
    func ej(_ op: Operacion, _ urls: [URL] = []) -> Resultado {
      let r = v17Ejecutar(op, urls, defaults)
      Operaciones.anotarHistorial(op, r, historial: &hist, rehacer: &reh)
      return r
    }
    let a = base.appendingPathComponent("a.txt")
    try dxEscribir(a, "a")
    _ = ej(.renombrar("b.txt"), [a])
    let nota = ej(.crearArchivo(base, "nota.txt")).destinos[0]
    try "guardado por otra app".write(to: nota, atomically: true, encoding: .utf8)
    let u1 = ej(.deshacer(hist.last!))
    verificar(
      u1.errores.count == 1 && u1.errores[0].contains("nota.txt") && u1.pendientes.isEmpty
        && hist.count == 1 && dxTexto(nota) == "guardado por otra app",
      "MD-6: Un paso que ya no se puede deshacer se informa con su nombre y sale del historial · \(u1.errores)")
    // Un volumen sin UUID (como un NAS) se reconoce por su dirección, también en su raíz; aquí, /dev.
    var perdido = false
    if case .perdido? = IdentidadArchivo(URL(fileURLWithPath: "/dev/null"))?
      .estado(en: URL(fileURLWithPath: "/dev/BFDX-no-existe"))
    {
      perdido = true
    }
    verificar(perdido, "MD-6: Lo que falta en la raíz de un volumen sin UUID también sale del historial")
    let u2 = ej(.deshacer(hist.last!))
    verificar(
      u2.errores.isEmpty && dxTexto(a) == "a" && hist.isEmpty,
      "MD-6: El siguiente ⌘Z llega a la operación anterior")

    // Varios pasos: el que cambió se queda donde está y los demás vuelven.
    let o = base.appendingPathComponent("o", isDirectory: true)
    let d = base.appendingPathComponent("d", isDirectory: true)
    try fm.createDirectory(at: d, withIntermediateDirectories: true)
    let tres = ["1.txt", "2.txt", "3.txt"].map { o.appendingPathComponent($0) }
    for u in tres { try dxEscribir(u, u.lastPathComponent) }
    _ = ej(.mover(d), tres)
    try "nuevo".write(to: d.appendingPathComponent("2.txt"), atomically: true, encoding: .utf8)
    let u3 = ej(.deshacer(hist.last!))
    verificar(
      u3.errores.count == 1 && u3.errores[0].contains("2.txt") && dxNombres(o) == ["1.txt", "3.txt"]
        && dxNombres(d) == ["2.txt"] && hist.isEmpty && reh.last?.count == 2,
      "MD-6: Si uno de varios cambió, los demás vuelven a su sitio · \(u3.errores)")

    // Rehacer: igual.
    try "otro".write(to: o.appendingPathComponent("1.txt"), atomically: true, encoding: .utf8)
    let h3 = ej(.rehacer(reh.last!))
    verificar(
      h3.errores.count == 1 && h3.errores[0].contains("1.txt") && h3.pendientes.isEmpty
        && dxNombres(d) == ["2.txt", "3.txt"] && dxNombres(o) == ["1.txt"],
      "MD-6: Rehacer también salta lo que cambió y sigue con lo demás · \(h3.errores)")

    // Colisión en el origen: se puede reintentar, así que el paso se queda.
    hist = []
    let c = base.appendingPathComponent("c.txt")
    try dxEscribir(c, "c")
    _ = ej(.renombrar("c2.txt"), [c])
    try dxEscribir(c, "ocupante")
    let u4 = ej(.deshacer(hist.last!))
    let seguia = hist.count == 1
    try fm.removeItem(at: c)
    let u5 = ej(.deshacer(hist.last ?? []))
    verificar(
      !u4.errores.isEmpty && seguia && u5.errores.isEmpty && dxTexto(c) == "c",
      "MD-6: Con el nombre original ocupado, el paso queda pendiente y se puede reintentar · \(u4.errores)")

    // Un volumen sin Papelera nunca va a poder: se informa y se quita.
    let s = ej(.crearArchivo(base, "sin.txt")).destinos[0]
    Papelera.simularSinPapelera = true
    let u6 = ej(.deshacer(hist.last!))
    Papelera.simularSinPapelera = false
    verificar(
      u6.errores.count == 1 && u6.errores[0].contains("sin.txt") && Operaciones.existeEnDisco(s)
        && hist.isEmpty,
      "MD-6: Sin Papelera, el paso se informa, el archivo se queda y el historial sigue · \(u6.errores)")
  }

  // MD-1, UX-08, UX-13 y E8: lo que hace una ventana con la Papelera a la vista.
  private static func v17Ventana(_ base: URL, _ defaults: UserDefaults) throws {
    let p1 = base.appendingPathComponent("uno", isDirectory: true)
    let p2 = base.appendingPathComponent("Disco Dos/.Trashes/501", isDirectory: true)
    let docs = base.appendingPathComponent("docs", isDirectory: true)
    let doc = docs.appendingPathComponent("Contrato.pdf")
    let enP1 = p1.appendingPathComponent("tirado.txt")
    let enP2 = p2.appendingPathComponent("del disco.txt")
    for u in [doc, enP1, enP2] { try dxEscribir(u, u.lastPathComponent) }
    try dxEscribir(p2.appendingPathComponent(".oculto"), "x")
    Papelera.registrar(origen: docs.appendingPathComponent("tirado.txt"), enPapelera: enP1, defaults: defaults)
    Papelera.registrar(origen: docs.appendingPathComponent("del disco.txt"), enPapelera: enP2, defaults: defaults)
    Papelera.raicesFijas = [p1, p2]
    var preguntas = [String]()
    var avisos = [String]()
    var respuesta = false
    alConfirmar = { preguntas.append($0); return respuesta }
    alAvisar = { avisos.append($0) }
    defer {
      Papelera.raicesFijas = nil
      alConfirmar = nil
      alAvisar = nil
    }
    let n = Navegador(p1, prefs: Preferencias(defaults))
    n.entrar()
    esperar(n)
    defer { n.detener() }
    verificar(
      Set(n.visibles.map(\.nombre)) == ["tirado.txt", "del disco.txt"],
      "UX-08: La Papelera muestra lo eliminado en todos los discos · \(n.visibles.map(\.nombre))")

    n.moverAPapelera([doc], confirmarPapelera: true)
    let alInstante = preguntas.count
    n.moverAPapelera([doc], confirmarPapelera: true)
    v17Girar { !n.transferencia }
    verificar(
      preguntas == [tr("¿Mover «%@» a la Papelera?", "Contrato.pdf")] && dxTexto(doc) != nil,
      "MD-1: Soltar un documento en la Papelera abierta lo manda a la Papelera, no lo elimina · \(preguntas)")
    verificar(
      alInstante == 0, "E8: La revisión previa va fuera del hilo principal y pregunta una sola vez")
    preguntas = []
    n.moverAPapelera([enP1, enP2], confirmarPapelera: false)
    v17Girar { !n.transferencia }
    verificar(
      preguntas.isEmpty && avisos.isEmpty && dxTexto(enP1) != nil && dxTexto(enP2) != nil,
      "MD-1: Soltar en la Papelera algo que ya está en ella no ofrece eliminarlo · \(preguntas)")

    n.seleccion = [enP2]
    n.eliminarInmediatamente()
    let alInstante2 = preguntas.count
    v17Girar { !n.transferencia }
    verificar(
      alInstante2 == 0 && preguntas.count == 1 && dxTexto(enP2) != nil,
      "E8: «Eliminar inmediatamente» también revisa antes sin detener la ventana")

    preguntas = []
    n.vaciarPapelera()
    v17Girar { !n.transferencia }
    verificar(
      preguntas.count == 1 && preguntas[0].contains("«Disco Dos»") && dxTexto(enP1) != nil,
      "UX-08: Vaciar nombra los discos que incluye, y cancelar no toca nada · \(preguntas)")

    preguntas = []
    n.seleccion = Set(n.visibles.map(\.url))
    n.trash()
    v17Girar { !n.transferencia }
    esperar(n)
    verificar(
      preguntas.isEmpty && avisos.isEmpty
        && dxNombres(docs) == ["Contrato.pdf", "tirado.txt", "del disco.txt"]
        && dxNombres(p1).isEmpty && n.visibles.isEmpty,
      "UX-13: ⌘⌫ en la Papelera devuelve cada elemento a su lugar · \(preguntas) \(avisos)")

    try dxEscribir(enP1, "x")
    try dxEscribir(enP2, "x")
    respuesta = true
    n.vaciarPapelera()
    v17Girar { !n.transferencia }
    esperar(n)
    verificar(
      dxNombres(p1).isEmpty && dxNombres(p2).isEmpty && dxNombres(docs).count == 3 && avisos.isEmpty,
      "UX-08: Vaciar con confirmación elimina lo de las Papeleras nombradas · \(avisos)")
  }

  // MD-4, MD-5 y MD-6 con un disco de verdad: su Papelera es la de la imagen y no la del usuario.
  private static func v17Disco(_ base: URL, _ defaults: UserDefaults) throws {
    let vol = base.appendingPathComponent("vol", isDirectory: true)
    let docs = base.appendingPathComponent("docs", isDirectory: true)
    let dmg = base.appendingPathComponent("v17.dmg")
    for u in [vol, docs] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
    func montar() -> Bool {
      dxHdiutil(["attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", vol.path, dmg.path]) == 0
    }
    verificar(
      dxHdiutil([
        "create", "-quiet", "-size", "40m", "-fs", "APFS", "-volname", "V17", "-layout", "GPTSPUD", dmg.path,
      ]) == 0 && montar(), "V17: disco de prueba montado")
    defer { dxDesmontar(vol) }
    let papelera = vol.appendingPathComponent(".Trashes/\(getuid())", isDirectory: true)

    // Más de 400 elementos de una vez.
    let lote = vol.appendingPathComponent("lote", isDirectory: true)
    try fm.createDirectory(at: lote, withIntermediateDirectories: false)
    let muchos = (0..<450).map { lote.appendingPathComponent(dxPrefijo + "\($0).txt") }
    for u in muchos { try Data("x".utf8).write(to: u) }
    let rm = v17Ejecutar(.papelera, muchos, defaults)
    for c in rm.cambios { dxAnotarPapelera(c.destino) }
    let sin = rm.cambios.filter { Papelera.origen(de: $0.destino, defaults: defaults) == nil }.count
    verificar(
      rm.errores.isEmpty && rm.cambios.count == 450 && sin == 0
        && rm.cambios.allSatisfy { $0.destino.path.hasPrefix(vol.path) },
      "MD-5: Se recuerda la ubicación original de los 450 elementos eliminados juntos · sin ubicación \(sin)")
    let sm = v17Ejecutar(.sacarDePapelera, rm.cambios.map(\.destino), defaults)
    verificar(
      sm.errores.isEmpty && dxNombres(lote).count == 450,
      "MD-5: Los 450 vuelven a su carpeta · \(sm.errores.count) errores")

    // Deshacer una copia la manda a la Papelera con su origen registrado.
    Papelera.raicesFijas = [papelera]
    defer { Papelera.raicesFijas = nil }
    let fuente = docs.appendingPathComponent(dxPrefijo + "copia.txt")
    try dxEscribir(fuente, "copia")
    let rc = v17Ejecutar(.copiar(vol), [fuente], defaults)
    let uc = v17Ejecutar(.deshacer(rc.cambios), [], defaults)
    let enPapelera = papelera.appendingPathComponent(fuente.lastPathComponent)
    verificar(
      rc.errores.isEmpty && uc.errores.isEmpty && dxTexto(enPapelera) == "copia"
        && Papelera.origen(de: enPapelera, defaults: defaults)?.clave == rc.destinos[0].clave,
      "MD-5: Lo que se deshace y va a la Papelera se puede sacar de ella")
    let sc = v17Ejecutar(.sacarDePapelera, [enPapelera], defaults)
    let usc = v17Ejecutar(.deshacer(sc.cambios), [], defaults)
    verificar(
      sc.errores.isEmpty && usc.errores.isEmpty && dxTexto(enPapelera) == "copia"
        && Papelera.origen(de: enPapelera, defaults: defaults)?.clave == rc.destinos[0].clave,
      "MD-5: Deshacer «Sacar de la Papelera» vuelve a recordar la ubicación original")

    // Nueva carpeta con la selección: lo que cambió dentro no se va a la Papelera con la carpeta.
    let s1 = vol.appendingPathComponent("s1.txt")
    let s2 = vol.appendingPathComponent("s2.txt")
    try dxEscribir(s1, "s1")
    try dxEscribir(s2, "s2")
    let g = v17Ejecutar(.carpetaConSeleccion(vol, dxPrefijo + "Grupo"), [s1, s2], defaults)
    let grupo = g.destinos[0]
    try "editado".write(to: grupo.appendingPathComponent("s1.txt"), atomically: true, encoding: .utf8)
    let ug = v17Ejecutar(.deshacer(g.cambios), [], defaults)
    verificar(
      g.errores.isEmpty && ug.pendientes.isEmpty && dxTexto(s2) == "s2"
        && dxTexto(grupo.appendingPathComponent("s1.txt")) == "editado",
      "MD-6: Al deshacer una carpeta con la selección, el documento editado se queda en ella · \(ug.errores)")

    // Con el disco desconectado el paso espera; al volver a conectarlo se deshace y se puede sacar.
    let m1 = vol.appendingPathComponent("m1.txt")
    try dxEscribir(m1, "m1")
    let rr = v17Ejecutar(.renombrar("m2.txt"), [m1], defaults)
    let viejo = papelera.appendingPathComponent("viejo.txt")
    try dxEscribir(viejo, "viejo")
    let id = try URL(fileURLWithPath: viejo.path).resourceValues(forKeys: [.fileResourceIdentifierKey])
      .fileResourceIdentifier as! Data
    let mapa: [String: [String: Any]] = [
      viejo.clave: [
        "rutaPapelera": viejo.clave, "rutaOriginal": vol.appendingPathComponent("de antes.txt").path,
        "idArchivo": id.base64EncodedString(), "fecha": 0,
      ]
    ]
    let actual = try JSONSerialization.jsonObject(with: defaults.data(forKey: Papelera.llaveV2)!)
      as! [String: Any]
    defaults.set(
      try JSONSerialization.data(withJSONObject: actual.merging(mapa) { $1 }), forKey: Papelera.llaveV2)
    dxDesmontar(vol)
    let ud = v17Ejecutar(.deshacer(rr.cambios), [], defaults)
    verificar(
      ud.errores.count == 1 && ud.errores[0].contains("m2.txt") && ud.pendientes.count == 1,
      "MD-6: Con el disco desconectado, el paso queda pendiente · \(ud.errores)")
    verificar(montar(), "V17: disco de prueba montado otra vez")
    let ur = v17Ejecutar(.deshacer(ud.pendientes), [], defaults)
    verificar(
      ur.errores.isEmpty && dxTexto(m1) == "m1",
      "MD-6: Al volver a conectar el disco, deshacer funciona · \(ur.errores)")
    verificar(
      Papelera.origen(de: enPapelera, defaults: defaults)?.clave == rc.destinos[0].clave,
      "MD-4: Tras reconectar el disco se sigue conociendo la ubicación original")
    verificar(
      Papelera.origen(de: viejo, defaults: defaults)?.lastPathComponent == "de antes.txt",
      "MD-4: Lo eliminado con versiones anteriores también se puede sacar tras reconectar el disco")
    try? fm.removeItem(at: viejo)
    try dxEscribir(viejo, "otro archivo con el mismo nombre")
    verificar(
      Papelera.origen(de: viejo, defaults: defaults) == nil,
      "MD-4: Un archivo distinto con el mismo nombre no hereda la ubicación original")
    let sr = v17Ejecutar(.sacarDePapelera, [enPapelera], defaults)
    verificar(
      sr.errores.isEmpty && dxTexto(rc.destinos[0]) == "copia",
      "MD-4: «Sacar de la Papelera» funciona después de reconectar el disco · \(sr.errores)")
  }
}
