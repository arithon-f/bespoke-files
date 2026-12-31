// SPDX-License-Identifier: MIT
import AppKit
import Darwin

// Defectos que encontró la revisión independiente de la 1.2. Las comprobaciones se anotan y la suite
// falla al final, después de quitar bloqueos y permisos, para que la carpeta temporal se pueda borrar.
extension Pruebas {
  static func probarVersion13Revision() throws {
    let nombreSuite = suite + ".v13r"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    var fallos = [String]()
    func comprobar(_ ok: Bool, _ mensaje: String) {
      print((ok ? "OK · " : "FALLÓ · ") + mensaje)
      fflush(stdout)
      if !ok { fallos.append(mensaje) }
    }
    func girar(_ s: TimeInterval, hasta: () -> Bool = { false }) {
      let limite = Date().addingTimeInterval(s)
      while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func ej(
      _ op: Operacion, _ urls: [URL], _ pol: PoliticaConflicto = .omitir,
      cancelado: @escaping () -> Bool = { false },
      alAvanzar: @escaping (Int, Int64, String) -> Void = { _, _, _ in }
    ) -> Resultado {
      Operaciones.ejecutar(
        op, sobre: urls, politica: pol, defaults: valores, cancelado: cancelado, alAvanzar: alAvanzar)
    }
    func bloqueado(_ u: URL) -> Bool {
      var st = stat()
      return lstat(u.path, &st) == 0 && st.st_flags & UInt32(UF_IMMUTABLE) != 0
    }
    func bloquear(_ u: URL, _ si: Bool = true) { _ = lchflags(u.path, si ? UInt32(UF_IMMUTABLE) : 0) }
    func chmodACL(_ args: [String], _ u: URL) {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/chmod")
      p.arguments = args + [u.path]
      p.standardError = FileHandle.nullDevice
      try? p.run()
      p.waitUntilExit()
    }
    func tieneACL(_ u: URL) -> Bool {
      guard let a = acl_get_link_np(u.path, ACL_TYPE_EXTENDED) else { return false }
      acl_free(UnsafeMutableRawPointer(a))
      return true
    }
    func permisos(_ u: URL, _ modo: Int) {
      try? fm.setAttributes([.posixPermissions: modo], ofItemAtPath: u.path)
    }
    // Deja todo lo de una carpeta de prueba sin bloqueos ni ACL.
    func liberar(_ u: URL) {
      var todos = [u]
      if let e = fm.enumerator(at: u, includingPropertiesForKeys: nil) {
        todos += e.compactMap { $0 as? URL }
      }
      for x in todos {
        bloquear(x, false)
        chmodACL(["-N"], x)
      }
    }
    let base = raiz.appendingPathComponent("V13Revision", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    defer { liberar(base) }

    // M1. Copiar o duplicar un elemento bloqueado o con una ACL que prohíbe borrarlo.
    let o1 = base.appendingPathComponent("M1 origen", isDirectory: true)
    let firmado = o1.appendingPathComponent("Firmado.pdf")
    let causa = o1.appendingPathComponent("Causa", isDirectory: true)
    let docs = o1.appendingPathComponent("Documentos", isDirectory: true)
    try dxEscribir(firmado, "firmado")
    try dxEscribir(causa.appendingPathComponent("a.txt"), "a")
    try dxEscribir(docs.appendingPathComponent("b.txt"), "b")
    bloquear(firmado)
    bloquear(causa)
    chmodACL(["+a", "everyone deny delete"], docs)
    for (nombre, item, hijo) in [
      ("un archivo bloqueado", firmado, nil as String?), ("una carpeta bloqueada", causa, "a.txt"),
      ("una carpeta con ACL que prohíbe borrarla", docs, "b.txt"),
    ] {
      let d = base.appendingPathComponent("M1 destino " + nombre, isDirectory: true)
      try fm.createDirectory(at: d, withIntermediateDirectories: true)
      let r = ej(.copiar(d), [item])
      let copia = d.appendingPathComponent(item.lastPathComponent)
      let conserva = item == docs ? tieneACL(copia) : bloqueado(copia)
      let dentro = hijo.map { fm.fileExists(atPath: copia.appendingPathComponent($0).path) } ?? true
      comprobar(
        r.errores.isEmpty && dxNombres(d) == [item.lastPathComponent] && conserva && dentro,
        "Revisión: copiar \(nombre) funciona, conserva su protección y no deja temporales · errores \(r.errores), destino \(dxNombres(d).sorted()), protegida \(conserva)")
    }
    let rDup = ej(.accion(.duplicar), [firmado])
    comprobar(
      rDup.errores.isEmpty && dxNombres(o1).filter { $0.hasPrefix(".archivos-tmp") }.isEmpty
        && dxNombres(o1).count == 4,
      "Revisión: duplicar un archivo bloqueado funciona y no deja temporales · errores \(rDup.errores), carpeta \(dxNombres(o1).sorted())")

    // M2. Cancelar una copia con elementos bloqueados dentro no deja el temporal oculto.
    let exp = base.appendingPathComponent("M2 origen/Expediente", isDirectory: true)
    for n in ["a.bin", "b.bin", "c.bin"] {
      let f = exp.appendingPathComponent(n)
      try fm.createDirectory(at: exp, withIntermediateDirectories: true)
      try Data(count: 1 << 20).write(to: f)
      bloquear(f)
    }
    let d2 = base.appendingPathComponent("M2 destino", isDirectory: true)
    try fm.createDirectory(at: d2, withIntermediateDirectories: true)
    var cancelar = false
    let r2 = ej(
      .copiar(d2), [exp], cancelado: { cancelar },
      alAvanzar: { _, bytes, _ in if bytes > 0 { cancelar = true } })
    comprobar(
      cancelar && dxNombres(d2).isEmpty && r2.errores.isEmpty,
      "Revisión: cancelar una copia con archivos bloqueados no deja nada en el destino · destino \(dxNombres(d2).sorted()), errores \(r2.errores)")

    // M2. Si el temporal no se puede quitar, el error lo nombra.
    let o3 = base.appendingPathComponent("M3 origen/Anexos", isDirectory: true)
    for n in ["a.bin", "b.bin"] {
      try fm.createDirectory(at: o3, withIntermediateDirectories: true)
      try Data(count: 1 << 20).write(to: o3.appendingPathComponent(n))
    }
    let d3 = base.appendingPathComponent("M3 destino", isDirectory: true)
    try fm.createDirectory(at: d3, withIntermediateDirectories: true)
    let r3 = ej(.copiar(d3), [o3], alAvanzar: { _, bytes, _ in if bytes > 0 { permisos(d3, 0o555) } })
    let restos3 = dxNombres(d3).filter { $0.hasPrefix(".archivos-tmp") }
    permisos(d3, 0o755)
    comprobar(
      restos3.count == 1 && r3.errores.count == 1 && r3.errores[0].contains(restos3.first ?? "?")
        && !fm.fileExists(atPath: d3.appendingPathComponent("Anexos").path),
      "Revisión: si el temporal de una copia fallida no se puede quitar, el error lo nombra · errores \(r3.errores), restos \(restos3)")

    // M4. Un Reemplazar que falla sin cambiar nada no corta el historial; uno que reemplaza, sí.
    let o4 = base.appendingPathComponent("M4 origen/Contrato.txt")
    let d4 = base.appendingPathComponent("M4 destino", isDirectory: true)
    try dxEscribir(o4, "nuevo")
    try dxEscribir(d4.appendingPathComponent("Contrato.txt"), "viejo")
    permisos(d4, 0o555)
    let r4 = ej(.copiar(d4), [o4], .reemplazar)
    permisos(d4, 0o755)
    let quedoViejo = dxTexto(d4.appendingPathComponent("Contrato.txt")) == "viejo"
    let r4b = ej(.copiar(d4), [o4], .reemplazar)
    comprobar(
      !r4.errores.isEmpty && quedoViejo && !r4.rompeHistorial && r4b.errores.isEmpty
        && r4b.rompeHistorial && dxTexto(d4.appendingPathComponent("Contrato.txt")) == "nuevo",
      "Revisión: un Reemplazar que falla sin cambiar nada conserva el historial y uno que reemplaza lo corta · falló \(r4.errores.count), corta \(r4.rompeHistorial), luego corta \(r4b.rompeHistorial)")

    // I1. Una lectura colgada de resultados de una búsqueda no detiene la búsqueda siguiente.
    let dirB = base.appendingPathComponent("I1", isDirectory: true)
    try dxEscribir(dirB.appendingPathComponent("colgado.txt"), "x")
    try dxEscribir(dirB.appendingPathComponent("otra.txt"), "x")
    let n1 = Navegador(dirB, prefs: Preferencias(valores))
    n1.entrar()
    esperar(n1)
    let candado = NSLock()
    var leidos = [String]()
    let paso = DispatchSemaphore(value: 0)
    Entrada.consultaDeRuta = { u in
      guard !Thread.isMainThread, u.deletingLastPathComponent().clave == dirB.clave else { return }
      candado.withLock { leidos.append(u.lastPathComponent) }
      if u.lastPathComponent == "colgado.txt" { paso.wait() }
    }
    n1.leerResultadosSpotlight([dirB.appendingPathComponent("colgado.txt")], terminada: true, token: -1)
    girar(2) { candado.withLock { leidos.count } >= 1 }
    n1.leerResultadosSpotlight([dirB.appendingPathComponent("otra.txt")], terminada: true, token: -2)
    girar(1) { candado.withLock { leidos.count } >= 2 }
    let conColgado = candado.withLock { leidos }
    paso.signal()
    girar(0.3)
    Entrada.consultaDeRuta = nil
    comprobar(
      conColgado == ["colgado.txt", "otra.txt"],
      "Revisión: con la lectura de una búsqueda colgada, la búsqueda siguiente lee sus resultados · leídos \(conColgado)")
    n1.detener()

    // I2. Abrir dos veces una carpeta por su enlace simbólico reutiliza la pestaña.
    let realI2 = base.appendingPathComponent("I2 real", isDirectory: true)
    let enlaceI2 = base.appendingPathComponent("I2 enlace")
    try fm.createDirectory(at: realI2, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: enlaceI2, withDestinationURL: realI2)
    let n2 = Navegador(dirB, prefs: Preferencias(valores))
    n2.entrar()
    esperar(n2)
    n2.abrirPestana(enlaceI2)
    esperar(n2)
    n2.abrirPestana(enlaceI2)
    esperar(n2)
    comprobar(
      n2.pestanas.count == 2 && n2.url.clave == realI2.resolvingSymlinksInPath().clave,
      "Revisión: abrir dos veces una carpeta por su enlace reutiliza la pestaña · \(n2.pestanas.map { $0.actual.url.lastPathComponent })")
    n2.detener()

    // I3. El menú consulta la Papelera sin esperar al disco, y una sola vez a la vez.
    var consultas = 0
    var enPrincipal = false
    let pasoPapelera = DispatchSemaphore(value: 0)
    let consultaOriginal = Papelera.consultarContenido
    Papelera.consultarContenido = {
      candado.withLock {
        consultas += 1
        if Thread.isMainThread { enPrincipal = true }
      }
      pasoPapelera.wait()
      return false
    }
    let inicio = Date()
    let antes = Papelera.tieneContenido()
    _ = Papelera.tieneContenido()
    let demora = Date().timeIntervalSince(inicio)
    girar(1) { candado.withLock { consultas } >= 1 }
    let lanzadas = candado.withLock { consultas }
    pasoPapelera.signal()
    girar(1) { !Papelera.tieneContenidoGuardado }
    let despues = Papelera.tieneContenidoGuardado
    Papelera.consultarContenido = consultaOriginal
    for _ in 0..<4 { pasoPapelera.signal() }
    comprobar(
      antes && demora < 0.2 && lanzadas == 1 && !enPrincipal && !despues,
      "Revisión: validar «Vaciar Papelera» no espera al disco ni acumula consultas · demora \(demora), consultas \(lanzadas), en el hilo principal \(enPrincipal), después \(despues)")

    // I4. Una operación que falla después de cerrar su ventana avisa igual.
    let o5 = base.appendingPathComponent("I4 origen/doc.txt")
    let d5 = base.appendingPathComponent("I4 destino", isDirectory: true)
    try dxEscribir(o5, "x")
    try fm.createDirectory(at: d5, withIntermediateDirectories: true)
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    let cola = ColaOperaciones.compartida
    let pasoCola = DispatchSemaphore(value: 0)
    cola.encolar(titulo: "V13R", total: 1) { _ in pasoCola.wait() }
    let n5 = Navegador(o5.deletingLastPathComponent(), prefs: Preferencias(valores))
    n5.entrar()
    esperar(n5)
    n5.ejecutar(.copiar(d5), [o5])
    girar(0.3)
    permisos(d5, 0o555)
    n5.detener()
    pasoCola.signal()
    girar(3) { !n5.transferencia }
    girar(0.2)
    permisos(d5, 0o755)
    alAvisar = nil
    comprobar(
      avisos.count == 1 && !fm.fileExists(atPath: d5.appendingPathComponent("doc.txt").path),
      "Revisión: una copia que falla con su ventana ya cerrada avisa el error · avisos \(avisos)")

    liberar(base)
    verificar(fallos.isEmpty, "Revisión de la 1.2 (\(fallos.count) fallos)")
  }
}
