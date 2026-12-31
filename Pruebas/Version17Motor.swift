// SPDX-License-Identifier: MIT
import AppKit
import Darwin

// Motor 1.6. Primero la red (M3, M4, M5, M6 y M8: rutas que no tenían prueba) y después cada hallazgo
// MC. Todo ocurre en la carpeta temporal o en imágenes montadas dentro de ella.
extension Pruebas {
  static func probarVersion17Motor() throws {
    try conMotor17("v17-motor", ["apfs", "exfat", "sensible", "chico"]) { m in
      try m.discoLleno()
      try m.sinRenombradoExclusivo()
      try m.cancelarReemplazo()
      try m.cancelarAlTerminar()
      try m.duplicarAlTerminar()
      try m.carpetasDeNube()
      try m.carpetaConSeleccionAMedias()
      try m.paquetesConTrabas()
      try m.gemelosAlCombinar()
      try m.combinarSigueTrasUnFallo()
      try m.mismoNombreEnLaSeleccion()
      try m.reemplazarEnlaces()
      try m.origenBloqueado()
      try m.enlaceDentroDeSuDestino()
      try m.cuarentenaBloqueada()
      try m.canales()
      try m.cancelarCarpetaConSeleccion()
      try m.padreEnlazado()
      try m.archivoContraCarpeta()
      try m.destinoEditadoDuranteLaCopia()
      try m.nombres()
    }
  }

  static func probarReemplazo17() throws {
    try conMotor17("v17-reemplazo", ["apfs", "exfat"]) { m in
      try m.matarEnCadaPaso()
      try m.cancelarEnCadaPaso()
      try m.volverAtras()
    }
  }

  static func probarVolumenPerdido17(_ volumen: String, _ pasos: [String]) throws {
    try conMotor17("v17-" + volumen, [volumen]) { try $0.perderElVolumen(volumen, pasos) }
  }

  private static func conMotor17(
    _ nombre: String, _ volumenes: [String], _ probar: (Motor17) throws -> Void
  ) throws {
    let base = raiz.appendingPathComponent(nombre, isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let registro = TemporalCopia.registro
    TemporalCopia.registro = base.appendingPathComponent("registro", isDirectory: true)
    defer { TemporalCopia.registro = registro }
    let m = Motor17(base)
    defer { m.terminar() }
    try m.montar(volumenes)
    try probar(m)
    verificar(m.fallos == 0, "Motor 1.6 sin errores (\(nombre))")
  }

  /// Proceso hijo: reemplaza y muere en el paso pedido, sin limpiar nada. Argumentos: paso, copiar o
  /// mover, origen y carpeta de destino.
  static func interrumpirReemplazo(_ args: [String]) {
    let paso = args[0]
    Operaciones.alPasoReemplazo = { if $0 == paso { _exit(77) } }
    let carpeta = URL(fileURLWithPath: args[3], isDirectory: true)
    let r = Operaciones.ejecutar(
      args[1] == "mover" ? .mover(carpeta) : .copiar(carpeta), sobre: [URL(fileURLWithPath: args[2])],
      politica: .reemplazar,
      alAvanzar: { _, bytes, _ in if paso == "mitad" && bytes > 0 { _exit(77) } })
    print(r.errores)
    exit(r.errores.isEmpty ? 0 : 1)
  }
}

final class Motor17 {
  typealias P = Pruebas
  let fm = FileManager.default
  let base: URL
  var fallos = 0
  init(_ base: URL) { self.base = base }

  // Admiten intercambio: apfs, sensible (distingue mayúsculas), chico (para llenarlo) y perdido. No lo
  // admiten, ni tampoco el renombrado exclusivo: exfat y perdidofat.
  static let formatos: [String: (fs: String, tam: String)] = [
    "apfs": ("APFS", "96m"), "exfat": ("ExFAT", "64m"), "sensible": ("Case-sensitive APFS", "32m"),
    "chico": ("APFS", "24m"), "perdido": ("APFS", "32m"), "perdidofat": ("ExFAT", "32m"),
  ]
  var montados = [String]()
  func vol(_ nombre: String) -> URL {
    base.appendingPathComponent("vol-" + nombre, isDirectory: true)
  }
  var apfs: URL { vol("apfs") }
  var exfat: URL { vol("exfat") }
  var sensible: URL { vol("sensible") }
  var chico: URL { vol("chico") }

  func comprobar(_ ok: Bool, _ texto: String) {
    if !ok { fallos += 1 }
    print((ok ? "OK · " : "FALLÓ · ") + texto)
    fflush(stdout)
  }
  func conectar(_ punto: URL) -> Bool {
    try? fm.createDirectory(at: punto, withIntermediateDirectories: true)
    // Vale lo que quedó montado: con el equipo cargado, hdiutil a veces responde error habiéndolo hecho.
    _ = P.dxHdiutil([
      "attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", punto.path,
      punto.appendingPathExtension("dmg").path,
    ])
    return !Operaciones.mismoVolumen(base, punto)
  }
  func montar(_ nombres: [String]) throws {
    montados = nombres
    var listos = 0
    let candado = NSLock()
    DispatchQueue.concurrentPerform(iterations: nombres.count) { i in
      let f = Self.formatos[nombres[i]]!
      let punto = vol(nombres[i])
      guard
        P.dxHdiutil([
          "create", "-quiet", "-size", f.tam, "-fs", f.fs, "-volname", "BF17",
          punto.appendingPathExtension("dmg").path,
        ]) == 0, conectar(punto)
      else { return }
      candado.lock()
      listos += 1
      candado.unlock()
    }
    P.verificar(listos == nombres.count, "V17-motor: volúmenes de prueba montados")
  }
  func terminar() { for n in montados { P.dxDesmontar(vol(n)) } }

  func carpeta(_ ruta: String, en padre: URL? = nil) throws -> URL {
    let u = (padre ?? base).appendingPathComponent(ruta, isDirectory: true)
    try fm.createDirectory(at: u, withIntermediateDirectories: true)
    return u
  }
  func ej(
    _ op: Operacion, _ urls: [URL], _ pol: PoliticaConflicto = .omitir,
    cancelado: @escaping () -> Bool = { false },
    alAvanzar: @escaping (Int, Int64, String) -> Void = { _, _, _ in }
  ) -> Resultado {
    Operaciones.ejecutar(
      op, sobre: urls, politica: pol, defaults: P.prefs.valores, cancelado: cancelado,
      alAvanzar: alAvanzar)
  }
  func ocultos(_ u: URL) -> [String] { P.dxRestos(u) }
  func texto(_ u: URL) -> String? { P.dxTexto(u) }

  // M3. Disco lleno al copiar, reemplazar y combinar: lo que había queda igual y no quedan temporales.
  func discoLleno() throws {
    let o = try carpeta("M3")
    let grande = o.appendingPathComponent("Audiencia.mov")
    try Data(repeating: 0x47, count: 12 << 20).write(to: grande)
    let causa = try carpeta("M3/Causa")
    try fm.copyItem(at: grande, to: causa.appendingPathComponent("b1.bin"))
    try fm.copyItem(at: grande, to: causa.appendingPathComponent("b2.bin"))
    let d = try carpeta("d", en: chico)
    let viejo = Data(repeating: 0x56, count: 1 << 20)
    try viejo.write(to: d.appendingPathComponent("Audiencia.mov"))
    try viejo.write(to: d.appendingPathComponent("Causa/b1.bin").creandoPadre())
    try viejo.write(to: d.appendingPathComponent("Causa/b2.bin"))
    let relleno = chico.appendingPathComponent("relleno")
    fm.createFile(atPath: relleno.path, contents: nil)
    let h = try FileHandle(forWritingTo: relleno)
    let libre = {
      (try? URL(fileURLWithPath: self.chico.path).resourceValues(forKeys: [.volumeAvailableCapacityKey])
        .volumeAvailableCapacity) ?? 0
    }
    while libre() > 6 << 20 {
      do { try h.write(contentsOf: Data(repeating: 1, count: 1 << 20)); try h.synchronize() } catch { break }
    }
    try h.close()
    let antes = P.dxArbol(d)
    let antesO = P.dxArbol(o)
    let copiaA = try carpeta("nueva", en: chico)
    for (nombre, op, item, pol) in [
      ("Copiar", Operacion.copiar(copiaA), grande, PoliticaConflicto.omitir),
      ("Reemplazar al copiar", .copiar(d), grande, .reemplazar),
      ("Reemplazar al mover", .mover(d), grande, .reemplazar),
      ("Combinar al copiar", .copiar(d), causa, .reemplazar),
      ("Combinar al mover", .mover(d), causa, .reemplazar),
    ] {
      let r = ej(op, [item], pol)
      let archivo = item == causa ? ".bin" : "Audiencia.mov"
      comprobar(
        r.errores.count == 1 && r.errores[0].contains(archivo) && r.completados.isEmpty
          && P.dxArbol(d) == antes && P.dxArbol(o) == antesO && P.dxNombres(copiaA).isEmpty
          && ocultos(chico).isEmpty && P.dxNombres(TemporalCopia.registro).isEmpty,
        "M3: \(nombre) con el disco lleno deja todo como estaba y nombra el archivo · \(r.errores), restos \(ocultos(chico))")
    }
    try fm.removeItem(at: relleno)
  }

  // M4. Sin renombrado exclusivo (como SMB): lo que aparece con el nombre final no se pisa.
  func sinRenombradoExclusivo() throws {
    let rv = try URL(fileURLWithPath: exfat.path).resourceValues(
      forKeys: [.volumeSupportsExclusiveRenamingKey, .volumeSupportsSwapRenamingKey])
    comprobar(
      rv.volumeSupportsExclusiveRenaming == false && rv.volumeSupportsSwapRenaming == false,
      "M4: el volumen ExFAT no admite renombrado exclusivo ni intercambio")
    let o = try carpeta("M4")
    for (nombre, mover) in [("Copiar", false), ("Mover", true)] {
      let item = o.appendingPathComponent("Acta \(nombre).bin")
      let datos = Data(repeating: 0x4d, count: 8 << 20)
      try datos.write(to: item)
      let d = try carpeta("M4 \(nombre)", en: exfat)
      let real = d.appendingPathComponent(item.lastPathComponent)
      var ocupado = false
      let r = ej(
        mover ? .mover(d) : .copiar(d), [item],
        alAvanzar: { _, bytes, _ in
          guard !ocupado, bytes > 0 else { return }
          ocupado = (try? Data("ocupante".utf8).write(to: real, options: .withoutOverwriting)) != nil
        })
      comprobar(
        ocupado && texto(real) == "ocupante" && (try? Data(contentsOf: item)) == datos
          && r.errores.count == 1 && r.cambios.isEmpty && P.dxNombres(d) == [item.lastPathComponent],
        "M4: \(nombre) sin renombrado exclusivo no pisa lo que apareció con el nombre final · \(r.errores)")
    }
  }

  // M5. Cancelar un Reemplazar a mitad de un archivo grande entre volúmenes.
  func cancelarReemplazo() throws {
    let o = try carpeta("M5")
    let grande = o.appendingPathComponent("Audiencia.mov")
    let datos = Data(repeating: 0x35, count: 16 << 20)
    try datos.write(to: grande)
    for (vol, tipo) in [(apfs, "APFS"), (exfat, "ExFAT")] {
      for mover in [false, true] {
        let d = try carpeta("M5 \(mover)", en: vol)
        try P.dxEscribir(d.appendingPathComponent("Audiencia.mov"), "viejo")
        var cortar = false
        let r = ej(
          mover ? .mover(d) : .copiar(d), [grande], .reemplazar, cancelado: { cortar },
          alAvanzar: { _, bytes, _ in if bytes > 0 { cortar = true } })
        comprobar(
          cortar && r.errores.isEmpty && r.completados.isEmpty && !r.rompeHistorial
            && P.dxArbol(d) == ["Audiencia.mov": .archivo(Data("viejo".utf8))]
            && (try? Data(contentsOf: grande)) == datos && ocultos(vol).isEmpty
            && P.dxNombres(TemporalCopia.registro).isEmpty,
          "M5: Cancelar Reemplazar al \(mover ? "mover" : "copiar") (\(tipo)) conserva los dos archivos · \(r.errores), \(ocultos(vol))")
      }
    }
  }

  // Cancelar justo cuando un elemento quedó hecho: ese cuenta y se puede deshacer; el siguiente no empieza.
  func cancelarAlTerminar() throws {
    for (vol, tipo) in [(base, "mismo volumen"), (apfs, "otro volumen")] {
      for mover in [false, true] {
        for combinar in [false, true] {
          let caso = "\(mover ? "Mover" : "Copiar")\(combinar ? " combinando" : "") (\(tipo))"
          let o = try carpeta("Fin o \(caso)")
          let d = try carpeta("Fin d \(caso)", en: vol)
          let (a, b) = (o.appendingPathComponent("a"), o.appendingPathComponent("b.txt"))
          try P.dxEscribir(a.appendingPathComponent("x.txt"), "x")
          try P.dxEscribir(b, "b")
          if combinar { try P.dxEscribir(d.appendingPathComponent("a/previo.txt"), "previo") }
          let x = d.appendingPathComponent("a/x.txt")
          let r = ej(
            mover ? .mover(d) : .copiar(d), [a, b], .reemplazar,
            cancelado: { Operaciones.existeEnDisco(x) })
          comprobar(
            r.errores.isEmpty && r.completados == [a] && r.destinos.map(\.lastPathComponent) == ["a"]
              && r.cambios.count == (combinar ? 0 : 1) && texto(x) == "x" && texto(b) == "b"
              && Operaciones.existeEnDisco(a) != mover && P.dxNombres(d) == ["a"],
            "Cancelar al terminar un elemento lo cuenta: \(caso) · \(r.errores), \(r.completados.count) hechos, \(r.cambios.count) por deshacer")
        }
      }
    }
  }

  func duplicarAlTerminar() throws {
    let o = try carpeta("Fin duplicar")
    let (a, b) = (o.appendingPathComponent("a.txt"), o.appendingPathComponent("b.txt"))
    try P.dxEscribir(a, "a")
    try P.dxEscribir(b, "b")
    let r = ej(.accion(.duplicar), [a, b], cancelado: { P.dxNombres(o).filter { !$0.hasPrefix(".") }.count > 2 })
    comprobar(
      r.errores.isEmpty && r.completados == [a] && r.cambios.count == 1 && P.dxNombres(o).count == 3,
      "Cancelar al terminar de duplicar un elemento lo cuenta · \(r.errores), \(r.cambios.count) por deshacer")
  }

  // M6. Operaciones coordinadas en una ruta de nube (imita la ruta; no hay proveedor de por medio).
  func carpetasDeNube() throws {
    let local = try carpeta("M6")
    let drive = try carpeta("M6 casa/Library/CloudStorage/GoogleDrive-x/Mi unidad")
    comprobar(Nube.esEnNube(drive) && !Nube.esEnNube(local), "M6: la carpeta de prueba se trata como nube")
    for (n, t) in [("Acta.txt", "nueva"), ("Causa/comun.txt", "nuevo"), ("Causa/solo.txt", "solo")] {
      try P.dxEscribir(local.appendingPathComponent(n), t)
    }
    let acta = local.appendingPathComponent("Acta.txt")
    let causa = local.appendingPathComponent("Causa", isDirectory: true)
    let antesLocal = P.dxArbol(local)
    let r1 = ej(.copiar(drive), [acta, causa])
    comprobar(r1.errores.isEmpty && P.dxArbol(drive) == antesLocal, "M6: Copiar a la nube · \(r1.errores)")
    try P.dxEscribir(drive.appendingPathComponent("Acta.txt"), "vieja")
    try P.dxEscribir(drive.appendingPathComponent("Causa/comun.txt"), "viejo")
    try P.dxEscribir(drive.appendingPathComponent("Causa/previo.txt"), "previo")
    var esperado = antesLocal
    esperado["Causa/previo.txt"] = .archivo(Data("previo".utf8))
    let r2 = ej(.copiar(drive), [acta, causa], .reemplazar)
    comprobar(
      r2.errores.isEmpty && P.dxArbol(drive) == esperado && P.dxArbol(local) == antesLocal,
      "M6: Reemplazar y Combinar al copiar a la nube · \(r2.errores)")
    try P.dxEscribir(drive.appendingPathComponent("Acta.txt"), "vieja")
    try P.dxEscribir(drive.appendingPathComponent("Causa/comun.txt"), "viejo")
    let r3 = ej(.mover(drive), [acta, causa], .reemplazar)
    comprobar(
      r3.errores.isEmpty && r3.completados.count == 2 && P.dxArbol(drive) == esperado
        && P.dxNombres(local).isEmpty && ocultos(drive).isEmpty,
      "M6: Reemplazar y Combinar al mover a la nube · \(r3.errores), local \(P.dxNombres(local))")
    let r4 = ej(.mover(local), [drive.appendingPathComponent("Acta.txt"), drive.appendingPathComponent("Causa", isDirectory: true)])
    comprobar(
      r4.errores.isEmpty && P.dxNombres(drive).isEmpty && P.dxArbol(local) == esperado,
      "M6: Mover fuera de la nube · \(r4.errores)")
    let r5 = ej(.deshacer(r4.cambios), [])
    comprobar(
      r5.errores.isEmpty && P.dxArbol(drive) == esperado && P.dxNombres(local).isEmpty,
      "M6: Deshacer lo devuelve a la nube · \(r5.errores)")
  }

  // M8. «Nueva carpeta con la selección» que falla en el segundo elemento.
  func carpetaConSeleccionAMedias() throws {
    let d = try carpeta("M8")
    let items = ["uno.txt", "dos.txt", "tres.txt"].map { d.appendingPathComponent($0) }
    for u in items { try P.dxEscribir(u, u.lastPathComponent) }
    let antes = P.dxArbol(d)
    _ = lchflags(items[1].path, UInt32(UF_IMMUTABLE))
    let r = ej(.carpetaConSeleccion(d, "Grupo"), items)
    _ = lchflags(items[1].path, 0)
    comprobar(
      r.errores.count == 1 && r.completados == [items[0]] && r.cambios.count == 2
        && P.dxNombres(d) == ["Grupo", "dos.txt", "tres.txt"]
        && texto(d.appendingPathComponent("Grupo/uno.txt")) == "uno.txt",
      "M8: Si el segundo elemento no se puede mover, el primero queda contado · \(r.errores)")
    let u = ej(.deshacer(r.cambios), [])
    comprobar(
      u.errores.isEmpty && P.dxArbol(d) == antes,
      "M8: Deshacer devuelve el primero y quita la carpeta · \(u.errores)")
  }

  // MARK: hallazgos MC

  func bloquear(_ u: URL, _ si: Bool = true) { _ = lchflags(u.path, si ? UInt32(UF_IMMUTABLE) : 0) }
  func bloqueado(_ u: URL) -> Bool {
    var st = stat()
    return lstat(u.path, &st) == 0 && st.st_flags & UInt32(UF_IMMUTABLE) != 0
  }
  func acl(_ args: [String], _ u: URL) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/chmod")
    p.arguments = args + [u.path]
    try? p.run()
    p.waitUntilExit()
  }
  /// Paquete con versión y un archivo de peso, para que haya avance que cortar.
  @discardableResult
  func paquete(_ nombre: String, en carpeta: URL, _ version: String, peso: Int = 0) throws -> URL {
    let u = carpeta.appendingPathComponent(nombre, isDirectory: true)
    try P.dxEscribir(u.appendingPathComponent("Contents/version"), version)
    try Data(repeating: UInt8(version.utf8.first!), count: peso).write(
      to: u.appendingPathComponent("Contents/datos"))
    return u
  }
  func version(_ u: URL) -> String? { texto(u.appendingPathComponent("Contents/version")) }
  func sinRestos(_ lugares: URL...) -> Bool {
    lugares.allSatisfy { ocultos($0).isEmpty } && P.dxNombres(TemporalCopia.registro).isEmpty
  }

  // MC-1. El elemento anterior contiene algo que cuesta borrar.
  func paquetesConTrabas() throws {
    let trabas: [(String, (URL) throws -> Void)] = [
      ("archivo bloqueado", { u in
        let x = u.appendingPathComponent("Contents/traba")
        try P.dxEscribir(x, "t")
        self.bloquear(x)
      }),
      ("carpeta de solo lectura", { u in
        try P.dxEscribir(u.appendingPathComponent("Contents/Sub/t"), "t")
        chmod(u.appendingPathComponent("Contents/Sub").path, 0o555)
      }),
      ("ACL que prohíbe borrar", { u in
        let x = u.appendingPathComponent("Contents/traba")
        try P.dxEscribir(x, "t")
        self.acl(["+a", "everyone deny delete"], x)
      }),
    ]
    let nube = "Library/CloudStorage/GoogleDrive-x"
    for (nt, trabar) in trabas {
      for (nombre, mover, destino) in [
        ("mover en el mismo volumen", true, base), ("mover entre volúmenes", true, apfs),
        ("copiar", false, apfs), ("mover a la nube", true, base.appendingPathComponent(nube)),
      ] {
        let o = try carpeta("MC1 o \(nt) \(nombre)")
        let d = try carpeta("MC1 d \(nt) \(nombre)", en: destino)
        let x = try paquete("X.app", en: o, "NUEVA")
        try trabar(paquete("X.app", en: d, "VIEJA"))
        let r = ej(mover ? .mover(d) : .copiar(d), [x], .reemplazar)
        comprobar(
          r.errores.isEmpty && r.completados.count == 1 && version(d.appendingPathComponent("X.app")) == "NUEVA"
            && P.dxNombres(d) == ["X.app"] && Operaciones.existeEnDisco(x) == !mover && sinRestos(d, apfs),
          "MC-1: Reemplazar un paquete al \(nombre) con \(nt) dentro del anterior · \(r.errores), \(P.dxNombres(d))")
      }
    }
    // Dentro de dos carpetas que se combinan.
    let o = try carpeta("MC1 mezcla/o/Causa")
    let d = try carpeta("MC1 mezcla/d")
    try paquete("Nota.rtfd", en: o, "NUEVA")
    try trabas[0].1(paquete("Nota.rtfd", en: carpeta("Causa", en: d), "VIEJA"))
    let r = ej(.mover(d), [o], .reemplazar)
    comprobar(
      r.errores.isEmpty && version(d.appendingPathComponent("Causa/Nota.rtfd")) == "NUEVA"
        && !Operaciones.existeEnDisco(o) && sinRestos(d),
      "MC-1: Reemplazar un paquete dentro de una mezcla · \(r.errores)")
    // Lo anterior no se puede eliminar del todo: el nuevo queda puesto y los restos, a la vista.
    for (nombre, mover, destino) in [
      ("mover en el mismo volumen", true, base), ("mover entre volúmenes", true, apfs),
      ("copiar", false, apfs), ("mover a la nube", true, base.appendingPathComponent(nube)),
      ("mover a ExFAT", true, exfat),
    ] {
      let o = try carpeta("MC1 resto o \(nombre)")
      let d = try carpeta("MC1 resto d \(nombre)", en: destino)
      let x = try paquete("X.app", en: o, "NUEVA")
      let viejo = try paquete("X.app", en: d, "VIEJA")
      let cerrada = viejo.appendingPathComponent("Contents/Cerrada", isDirectory: true)
      try P.dxEscribir(cerrada.appendingPathComponent("a/b"), "resto")
      if destino != exfat {
        bloquear(cerrada.appendingPathComponent("a/b"))
        chmod(cerrada.path, 0)
      }
      let r = ej(mover ? .mover(d) : .copiar(d), [x], .reemplazar)
      let visible = "X" + tr(" (versión anterior)") + ".app"
      if destino == exfat {
        // ExFAT no guarda permisos ni bloqueos: se elimina entero.
        comprobar(r.errores.isEmpty && P.dxNombres(d) == ["X.app"], "MC-1: Reemplazar un paquete en ExFAT · \(r.errores)")
      } else {
        comprobar(
          r.errores.count == 1 && r.errores[0].contains(visible) && r.completados.count == 1
            && version(d.appendingPathComponent("X.app")) == "NUEVA" && P.dxNombres(d) == ["X.app", visible]
            && texto(d.appendingPathComponent(visible + "/Contents/Cerrada/a/b")) == "resto"
            && Operaciones.existeEnDisco(x) == !mover && sinRestos(d, apfs),
          "MC-1: Si lo anterior no se puede eliminar del todo (\(nombre)), el nuevo queda y los restos se ven · \(r.errores), \(P.dxNombres(d))")
        // Repetir la operación tampoco puede perder la versión nueva.
        let otra = try paquete("X.app", en: o, "NUEVA 2")
        let r2 = ej(mover ? .mover(d) : .copiar(d), [otra], .reemplazar)
        comprobar(
          r2.errores.isEmpty && version(d.appendingPathComponent("X.app")) == "NUEVA 2",
          "MC-1: Repetir el reemplazo (\(nombre)) deja la versión que se pidió · \(r2.errores)")
        let resto = d.appendingPathComponent(visible + "/Contents/Cerrada")
        chmod(resto.path, 0o755)
        bloquear(resto.appendingPathComponent("a/b"), false)
      }
    }
  }

  // MC-2. Dos nombres que solo difieren en mayúsculas llegan a un volumen que no los distingue.
  func gemelosAlCombinar() throws {
    for mover in [true, false] {
      let o = try carpeta("MC2 \(mover)/Causa", en: sensible)
      let d = try carpeta("MC2 \(mover)")
      for i in 1...3 {
        try P.dxEscribir(o.appendingPathComponent("Informe\(i).txt"), "MAY\(i)")
        try P.dxEscribir(o.appendingPathComponent("informe\(i).txt"), "min\(i)")
      }
      try P.dxEscribir(o.appendingPathComponent("Anexos/uno.txt"), "Anexos")
      try P.dxEscribir(o.appendingPathComponent("anexos/uno.txt"), "anexos")
      try P.dxEscribir(d.appendingPathComponent("Causa/informe3.txt"), "previo")
      let antes = P.dxArbol(o)
      let r = ej(mover ? .mover(d) : .copiar(d), [o], .reemplazar)
      var textos = [String]()
      for n in P.dxArbol(d.appendingPathComponent("Causa")).values {
        if case .archivo(let x) = n { textos.append(String(decoding: x, as: UTF8.self)) }
      }
      comprobar(
        r.errores.isEmpty
          && textos.sorted() == ["Anexos", "MAY1", "MAY2", "MAY3", "anexos", "min1", "min2", "min3"]
          && (mover ? !Operaciones.existeEnDisco(o) : P.dxArbol(o) == antes) && sinRestos(d),
        "MC-2: Combinar al \(mover ? "mover" : "copiar") conserva los nombres que solo difieren en mayúsculas · \(textos.sorted()), \(r.errores)")
    }
  }

  // MC-3 y TP-05. Un elemento que falla no detiene los demás, y el error dice dónde está dentro de la carpeta.
  func combinarSigueTrasUnFallo() throws {
    for mover in [true, false] {
      let o = try carpeta("MC3 \(mover)/o/Causa")
      let d = try carpeta("MC3 \(mover)/d")
      for i in 1...6 {
        try P.dxEscribir(o.appendingPathComponent("Sub/\(i)"), "N")
        try P.dxEscribir(d.appendingPathComponent("Causa/Sub/\(i)"), "V")
      }
      let tres = d.appendingPathComponent("Causa/Sub/3")
      let cuatro = d.appendingPathComponent("Causa/Sub/4")
      bloquear(tres)
      try fm.removeItem(at: cuatro)
      try fm.linkItem(at: o.appendingPathComponent("Sub/4"), to: cuatro)
      let r = ej(mover ? .mover(d) : .copiar(d), [o], .reemplazar)
      bloquear(tres, false)
      let final = (1...6).map { texto(d.appendingPathComponent("Causa/Sub/\($0)")) ?? "-" }.joined()
      comprobar(
        r.errores.count == 2 && r.errores.contains { $0.hasPrefix("Causa/Sub/3 · ") }
          && r.errores.contains { $0.hasPrefix("Causa/Sub/4 · ") } && final == "NNVNNN"
          && P.dxNombres(o.appendingPathComponent("Sub")) == (mover ? ["3", "4"] : ["1", "2", "3", "4", "5", "6"])
          && r.completados.isEmpty == mover && sinRestos(d),
        "MC-3: Combinar al \(mover ? "mover" : "copiar") sigue con lo demás y nombra cada fallo · \(final), \(r.errores)")
    }
  }

  // MC-4.
  func mismoNombreEnLaSeleccion() throws {
    for mover in [true, false] {
      let o = try carpeta("MC4 \(mover)")
      let d = try carpeta("MC4 \(mover) d")
      let items = ["a", "b"].map { o.appendingPathComponent("\($0)/Doc.txt") }
      for u in items { try P.dxEscribir(u, u.deletingLastPathComponent().lastPathComponent) }
      let r = ej(mover ? .mover(d) : .copiar(d), items)
      let copia = "Doc" + tr(" copia") + ".txt"
      comprobar(
        r.errores.isEmpty && r.completados == items && P.dxNombres(d) == ["Doc.txt", copia]
          && texto(d.appendingPathComponent("Doc.txt")) == "a" && texto(d.appendingPathComponent(copia)) == "b",
        "MC-4: \(mover ? "Mover" : "Copiar") dos elementos con el mismo nombre conserva ambos · \(r.errores)")
    }
  }

  // MC-5. Lo existente es un enlace: se reemplaza el enlace y no lo que apunta.
  func reemplazarEnlaces() throws {
    let objetivo = try carpeta("MC5 objetivo")
    try P.dxEscribir(objetivo.appendingPathComponent("r.txt"), "ORIGINAL")
    let antes = P.dxArbol(objetivo)
    let nube = base.appendingPathComponent("Library/CloudStorage/GoogleDrive-x")
    for (nombre, destino) in [("mismo volumen", base), ("entre volúmenes", apfs), ("nube", nube)] {
      for mover in [true, false] {
        for (clase, apunta) in [
          ("archivo", objetivo.appendingPathComponent("r.txt").path), ("carpeta", objetivo.path),
          ("nada", "/no/existe"),
        ] {
          let o = try carpeta("MC5 o \(nombre) \(mover) \(clase)")
          let d = try carpeta("MC5 d \(nombre) \(mover) \(clase)", en: destino)
          let x = o.appendingPathComponent("X.txt")
          try P.dxEscribir(x, "nuevo")
          try fm.createSymbolicLink(atPath: d.appendingPathComponent("X.txt").path, withDestinationPath: apunta)
          let r = ej(mover ? .mover(d) : .copiar(d), [x], .reemplazar)
          comprobar(
            r.errores.isEmpty && P.dxArbol(d) == ["X.txt": .archivo(Data("nuevo".utf8))]
              && P.dxArbol(objetivo) == antes && Operaciones.existeEnDisco(x) == !mover && sinRestos(d),
            "MC-5: Reemplazar un enlace a \(clase) (\(nombre), \(mover ? "mover" : "copiar")) · \(r.errores)")
        }
      }
    }
    // Un paquete reemplaza al enlace a una carpeta; una carpeta, no. Lo apuntado no cambia nunca.
    for (item, cambia) in [("P.rtfd", true), ("Causa", false)] {
      for barra in [true, false] {
        let o = try carpeta("MC5 carpeta o \(item) \(barra)")
        let d = try carpeta("MC5 carpeta d \(item) \(barra)")
        try P.dxEscribir(o.appendingPathComponent(item + "/n.txt"), "nuevo")
        let e = d.appendingPathComponent(item)
        try fm.createSymbolicLink(atPath: e.path, withDestinationPath: objetivo.path)
        let r = ej(.mover(d), [o.appendingPathComponent(item, isDirectory: barra)], .reemplazar)
        comprobar(
          r.errores.isEmpty == cambia && P.dxTipo(e) == (cambia ? S_IFDIR : S_IFLNK)
            && P.dxArbol(objetivo) == antes && sinRestos(d)
            && Operaciones.existeEnDisco(o.appendingPathComponent(item + "/n.txt")) == !cambia,
          "MC-5: \(item) sobre un enlace a carpeta, URL \(barra ? "con" : "sin") barra · \(r.errores)")
      }
    }
    // Y al revés: un enlace reemplaza a un archivo.
    let d = try carpeta("MC5 inverso")
    let l = try carpeta("MC5 inverso o").appendingPathComponent("X.txt")
    try fm.createSymbolicLink(atPath: l.path, withDestinationPath: "/no/existe")
    try P.dxEscribir(d.appendingPathComponent("X.txt"), "viejo")
    let r = ej(.copiar(d), [l], .reemplazar)
    comprobar(
      r.errores.isEmpty && P.dxArbol(d) == ["X.txt": .enlace("/no/existe")],
      "MC-5: Un enlace reemplaza a un archivo · \(r.errores)")
  }

  // MC-6. El origen está bloqueado y reemplaza a otro; la copia queda bloqueada como él.
  func origenBloqueado() throws {
    let nube = base.appendingPathComponent("Library/CloudStorage/GoogleDrive-x")
    for (nombre, destino) in [("mismo volumen", base), ("entre volúmenes", apfs), ("nube", nube)] {
      let o = try carpeta("MC6 o \(nombre)").appendingPathComponent("a.txt")
      let d = try carpeta("MC6 d \(nombre)", en: destino)
      try P.dxEscribir(o, "nuevo")
      try P.dxEscribir(d.appendingPathComponent("a.txt"), "viejo")
      bloquear(o)
      let r = ej(.copiar(d), [o], .reemplazar)
      let copia = d.appendingPathComponent("a.txt")
      comprobar(
        r.errores.isEmpty && texto(copia) == "nuevo" && bloqueado(copia) && bloqueado(o)
          && P.dxNombres(d) == ["a.txt"] && sinRestos(d),
        "MC-6: Un archivo bloqueado reemplaza a otro (\(nombre)) y la copia queda bloqueada · \(r.errores)")
      bloquear(o, false)
      bloquear(copia, false)
    }
    // Lo existente bloqueado sigue sin tocarse.
    let o = try carpeta("MC6 existente o").appendingPathComponent("a.txt")
    let d = try carpeta("MC6 existente d")
    let e = d.appendingPathComponent("a.txt")
    try P.dxEscribir(o, "nuevo")
    try P.dxEscribir(e, "viejo")
    for (nombre, poner, quitar) in [
      ("bloqueado", { self.bloquear(e) }, { self.bloquear(e, false) }),
      ("con ACL que prohíbe borrarlo", { self.acl(["+a", "everyone deny delete"], e) }, { self.acl(["-N"], e) }),
    ] as [(String, () -> Void, () -> Void)] {
      for mover in [false, true] {
        poner()
        let r = ej(mover ? .mover(d) : .copiar(d), [o], .reemplazar)
        quitar()
        comprobar(
          r.errores.count == 1 && texto(e) == "viejo" && texto(o) == "nuevo" && !r.rompeHistorial
            && P.dxNombres(d) == ["a.txt"] && sinRestos(d),
          "MC-6: Un archivo existente \(nombre) no se reemplaza al \(mover ? "mover" : "copiar") y el origen vuelve a su lugar · \(r.errores)")
      }
    }
  }

  // MC-7.
  func enlaceDentroDeSuDestino() throws {
    let p = try carpeta("MC7/P")
    let d = try carpeta("MC7/P/d")
    let l = base.appendingPathComponent("MC7/enlace")
    try fm.createSymbolicLink(atPath: l.path, withDestinationPath: p.path)
    let r = ej(.copiar(d), [l])
    let r2 = ej(.copiar(d), [l], .reemplazar)
    let r3 = ej(.mover(p), [l])
    comprobar(
      r.errores.isEmpty && r2.errores.isEmpty && r3.errores.isEmpty
        && P.dxArbol(p) == ["d": .carpeta, "d/enlace": .enlace(p.path), "enlace": .enlace(p.path)],
      "MC-7: Un enlace se copia y se mueve dentro de la carpeta a la que apunta · \(r.errores + r2.errores + r3.errores)")
    let r4 = ej(.copiar(d), [p])
    comprobar(!r4.errores.isEmpty && P.dxNombres(d) == ["enlace"], "MC-7: La carpeta misma sigue sin poder copiarse dentro de sí")
  }

  // MC-8.
  func cuarentenaBloqueada() throws {
    func marca(_ u: URL) -> String {
      var buf = [CChar](repeating: 0, count: 200)
      return getxattr(u.path, "com.apple.quarantine", &buf, 199, 0, XATTR_NOFOLLOW) > 0 ? String(cString: buf) : "-"
    }
    let a = try paquete("Traba.app", en: carpeta("MC8"), "X")
    let q = "0081;5f000000;Safari;X"
    setxattr(a.path, "com.apple.quarantine", q, q.utf8.count, 0, 0)
    bloquear(a)
    let d = try carpeta("MC8 d")
    let copia = d.appendingPathComponent("Traba.app")
    for pol in [PoliticaConflicto.omitir, .reemplazar] {
      bloquear(copia, false)
      let r = ej(.copiar(d), [a], pol)
      comprobar(
        r.errores.isEmpty && marca(copia).hasPrefix("0181;") && bloqueado(copia) && marca(a) == q,
        "MC-8: La copia de una app bloqueada lleva la marca de Finder y sigue bloqueada (\(pol)) · \(marca(copia)), \(r.errores)")
    }
    bloquear(a, false)
    bloquear(copia, false)
  }

  // MC-9.
  func canales() throws {
    for mover in [false, true] {
      let o = try carpeta("MC9 \(mover)/Trabajo")
      try P.dxEscribir(o.appendingPathComponent("a.txt"), "a")
      try P.dxEscribir(o.appendingPathComponent("Sub/b.txt"), "b")
      let tubo = o.appendingPathComponent("Sub/tubo")
      mkfifo(tubo.path, 0o600)
      let d = try carpeta("MC9 \(mover)", en: apfs)
      let r = ej(mover ? .mover(d) : .copiar(d), [o])
      comprobar(
        P.dxArbol(d.appendingPathComponent("Trabajo")).keys.sorted() == ["Sub", "Sub/b.txt", "a.txt"]
          && r.errores.contains { $0.hasPrefix("Trabajo/Sub/tubo · ") } && P.dxTipo(tubo) == S_IFIFO
          && Operaciones.existeEnDisco(o.appendingPathComponent("a.txt")) == !mover
          && r.completados.isEmpty == mover && sinRestos(apfs),
        "MC-9: \(mover ? "Mover" : "Copiar") una carpeta con un canal copia lo demás y lo informa · \(r.errores)")
      let m = try carpeta("MC9 mezcla \(mover)", en: apfs)
      let previo = m.appendingPathComponent("Trabajo/previo.txt")
      try P.dxEscribir(previo, "p")
      try P.dxEscribir(o.appendingPathComponent("Sub/b.txt"), "b")
      let rm = ej(mover ? .mover(m) : .copiar(m), [o], .reemplazar)
      comprobar(
        rm.errores.contains { $0.hasPrefix("Trabajo/Sub/tubo · ") } && texto(previo) == "p"
          && texto(m.appendingPathComponent("Trabajo/Sub/b.txt")) == "b" && P.dxTipo(tubo) == S_IFIFO,
        "MC-9: Combinar al \(mover ? "mover" : "copiar") una carpeta con un canal también · \(rm.errores)")
      // Un canal que quede en la carpeta temporal colgaría la limpieza de pruebas.sh.
      unlink(tubo.path)
    }
  }

  // MC-10.
  func cancelarCarpetaConSeleccion() throws {
    let o = try carpeta("MC10", en: apfs).appendingPathComponent("grande.bin")
    try Data(count: 4 << 20).write(to: o)
    let d = try carpeta("MC10")
    var consultas = 0
    let r = ej(.carpetaConSeleccion(d, "Grupo"), [o], cancelado: { consultas += 1; return consultas > 3 })
    comprobar(
      r.errores.isEmpty && r.completados.isEmpty && Operaciones.existeEnDisco(o)
        && P.dxNombres(d.appendingPathComponent("Grupo")).isEmpty,
      "MC-10: Cancelar «Nueva carpeta con la selección» no muestra un error · \(r.errores)")
  }

  // MC-11.
  func padreEnlazado() throws {
    let real = try carpeta("MC11/real/C")
    try P.dxEscribir(real.appendingPathComponent("Sub/a.txt"), "a")
    let enlace = base.appendingPathComponent("MC11/enlace")
    try fm.createSymbolicLink(at: enlace, withDestinationURL: real.deletingLastPathComponent())
    let d = try carpeta("MC11", en: apfs)
    let r = ej(.mover(d), [enlace.appendingPathComponent("C", isDirectory: true)])
    comprobar(
      r.errores.isEmpty && r.completados.count == 1 && !Operaciones.existeEnDisco(real)
        && texto(d.appendingPathComponent("C/Sub/a.txt")) == "a",
      "MC-11: Mover entre volúmenes a través de un enlace quita el original · \(r.errores)")
  }

  // TP-02. Un archivo y una carpeta homónimos nunca se reemplazan entre sí.
  func archivoContraCarpeta() throws {
    for mover in [false, true] {
      for origenCarpeta in [false, true] {
        for (nombre, destino) in [("mismo volumen", base), ("entre volúmenes", apfs)] {
          let o = try carpeta("TP2 o \(nombre) \(mover) \(origenCarpeta)")
          let d = try carpeta("TP2 d \(nombre) \(mover) \(origenCarpeta)", en: destino)
          let (conCarpeta, conArchivo) = origenCarpeta ? (o, d) : (d, o)
          try P.dxEscribir(conCarpeta.appendingPathComponent("Notas/importante.txt"), "no borrar")
          try P.dxEscribir(conArchivo.appendingPathComponent("Notas"), "archivo")
          let antesO = P.dxArbol(o)
          let antesD = P.dxArbol(d)
          let r = ej(mover ? .mover(d) : .copiar(d), [o.appendingPathComponent("Notas")], .reemplazar)
          comprobar(
            r.errores.count == 1 && r.completados.isEmpty && !r.rompeHistorial && P.dxArbol(o) == antesO
              && P.dxArbol(d) == antesD,
            "TP-02: \(origenCarpeta ? "Una carpeta no reemplaza a un archivo" : "Un archivo no reemplaza a una carpeta") al \(mover ? "mover" : "copiar") (\(nombre)) · \(r.errores)")
        }
      }
    }
  }

  // El usuario guarda el documento existente mientras se copia el que lo iba a reemplazar.
  func destinoEditadoDuranteLaCopia() throws {
    let nube = apfs.appendingPathComponent("Library/CloudStorage/GoogleDrive-x")
    for (nombre, destino) in [("APFS", apfs), ("ExFAT", exfat), ("nube", nube)] {
      let o = try carpeta("Edicion o \(nombre)").appendingPathComponent("a.bin")
      let datos = Data(repeating: 7, count: 8 << 20)
      try datos.write(to: o)
      let d = try carpeta("Edicion", en: destino)
      let e = d.appendingPathComponent("a.bin")
      try P.dxEscribir(e, "viejo")
      var editado = false
      let r = ej(
        .mover(d), [o], .reemplazar,
        alAvanzar: { _, bytes, _ in
          guard !editado, bytes > 0 else { return }
          editado = (try? Data("edición nueva".utf8).write(to: e, options: .atomic)) != nil
        })
      comprobar(
        editado && r.errores.count == 1 && texto(e) == "edición nueva" && (try? Data(contentsOf: o)) == datos
          && P.dxNombres(d) == ["a.bin"] && sinRestos(d),
        "Reemplazar no pisa lo que se guardó durante la copia (\(nombre)) · \(r.errores)")
    }
  }

  // MD-16b, UX-10 y TP-07.
  func nombres() throws {
    let d = try carpeta("MD16")
    let largo = String(repeating: "x", count: 240)
    let a = d.appendingPathComponent(largo + "a.txt")
    let b = d.appendingPathComponent(largo + "b.txt")
    try P.dxEscribir(a, "a")
    try P.dxEscribir(b, "b")
    let r = ej(.renombrarLote([(a, b.lastPathComponent), (b, a.lastPathComponent)]), [])
    let bien = r.errores.isEmpty && texto(a) == "b" && texto(b) == "a"
    let u = ej(.deshacer(r.cambios), [])
    let vuelto = u.errores.isEmpty && texto(a) == "a" && texto(b) == "b"
    let h = ej(.rehacer(u.cambios), [])
    comprobar(
      bien && vuelto && h.errores.isEmpty && texto(a) == "b" && P.dxNombres(d).count == 2,
      "MD-16b: Intercambiar nombres largos en lote, deshacer y rehacer · \(r.errores + u.errores + h.errores)")
    let informe = try carpeta("UX10").appendingPathComponent("Informe.pdf")
    try P.dxEscribir(informe, "i")
    let rv = ej(.renombrar(".pdf"), [informe])
    comprobar(
      rv.errores.count == 1 && rv.cambios.isEmpty && texto(informe) == "i",
      "UX-10: Renombrar no deja un nombre vacío antes de la extensión · \(rv.errores)")
    let o = try carpeta("TP7 o").appendingPathComponent("a.bin")
    try Data(count: 4 << 20).write(to: o)
    let t = try carpeta("TP7", en: apfs)
    let rt = ej(.copiar(t), [o], alAvanzar: { _, bytes, _ in if bytes > 0 { chmod(t.path, 0o555) } })
    chmod(t.path, 0o755)
    let resto = P.dxNombres(t).first ?? "?"
    let unido = tr("En la carpeta de destino quedó un elemento oculto que no se pudo quitar: %@.", resto)
    comprobar(
      rt.errores.count == 1 && rt.errores[0].contains(". " + unido),
      "TP-07: Las dos frases de un error se separan con punto · \(rt.errores)")
    TemporalCopia.recuperar()
  }
}

// MARK: - La secuencia de reemplazo, paso a paso

extension Motor17 {
  static let peso = 300_000
  struct Caso {
    let nombre: String
    let mover: Bool
    let paquete: Bool
    let paso: String
    let base: URL
    let origen: URL
    let destino: URL
    var salida: Int32 = -1
    var item: String { paquete ? "Nota.rtfd" : "Contrato.docx" }
    var o: URL { origen.appendingPathComponent(item) }
    var d: URL { destino.appendingPathComponent(item) }
    var registro: URL { base.appendingPathComponent("registro-copias", isDirectory: true) }
  }

  func escribir(_ u: URL, _ paquete: Bool, _ version: String) throws {
    if paquete {
      try self.paquete(u.lastPathComponent, en: u.deletingLastPathComponent(), version, peso: Self.peso)
    } else {
      try Data(repeating: UInt8(version.utf8.first!), count: Self.peso).write(to: u)
    }
  }
  /// Versiones completas que se ven en una carpeta: nombre → versión.
  func versiones(_ carpeta: URL, _ paquete: Bool) -> [String: String] {
    var r = [String: String]()
    for n in P.dxNombres(carpeta) where !n.hasPrefix(".") {
      let u = carpeta.appendingPathComponent(n)
      let datos = (try? Data(contentsOf: paquete ? u.appendingPathComponent("Contents/datos") : u)) ?? Data()
      let version = datos.first == UInt8(ascii: "N") ? "NUEVA" : datos.first == UInt8(ascii: "V") ? "VIEJA" : "?"
      let entera = datos == Data(repeating: datos.first ?? 0, count: Self.peso)
        && (!paquete || self.version(u) == version)
      r[n] = entera ? version : "incompleta"
    }
    return r
  }
  func preparar(_ grupo: String, pasos: (String, Bool) -> [String]) throws -> [Caso] {
    var casos = [Caso]()
    let nube = "Library/CloudStorage/GoogleDrive-x"
    for (nombre, mover, volO, volD) in [
      ("mover en APFS", true, apfs, apfs), ("copiar a APFS", false, base, apfs),
      ("mover a APFS", true, base, apfs), ("mover en ExFAT", true, exfat, exfat),
      ("copiar a ExFAT", false, base, exfat), ("mover a ExFAT", true, base, exfat),
      ("mover en la nube", true, apfs, apfs.appendingPathComponent(nube)),
      ("copiar a la nube", false, base, apfs.appendingPathComponent(nube)),
    ] {
      for paquete in [false, true] {
        for paso in pasos(nombre, paquete) {
          let id = "\(grupo) \(nombre) \(paquete ? "paquete" : "archivo") \(paso)"
          let c = Caso(
            nombre: id, mover: mover, paquete: paquete, paso: paso, base: try carpeta(id),
            origen: try carpeta(id + "/o", en: volO), destino: try carpeta(id + "/d", en: volD))
          casos.append(c)
        }
      }
    }
    return casos
  }
  /// Pasos por los que pasa cada recorrido; en «mitad» hay una copia a medias.
  static func pasos(_ nombre: String) -> [String] {
    if nombre.contains("nube") { return ["mitad", "nuevo", "colocado", "borrado"] }
    let copia = nombre == "mover en APFS" || nombre == "mover en ExFAT" ? [] : ["mitad"]
    let fuera = nombre.hasSuffix("ExFAT") ? ["fuera"] : []
    return ["apartado"] + copia + ["nuevo"] + fuera + ["colocado", "borrado"]
  }
  /// Tras recuperar: o todo quedó como antes, o la operación está completa. La anterior solo puede faltar si
  /// la nueva ya está en su sitio, y nada queda oculto ni a medias.
  func estado(_ c: Caso) -> String? {
    let o = versiones(c.origen, c.paquete)
    let d = versiones(c.destino, c.paquete)
    let todas = Array(o.values) + Array(d.values)
    if todas.contains("incompleta") || todas.contains("?") { return "versión incompleta" }
    if !todas.contains("NUEVA") { return "falta la nueva" }
    if d[c.item] != "NUEVA" && !d.values.contains("VIEJA") { return "falta la anterior" }
    if !c.mover && o != [c.item: "NUEVA"] { return "cambió el origen de una copia" }
    if d[c.item] == nil { return "el nombre quedó vacío" }
    if d[c.item] == "VIEJA" && o[c.item] != "NUEVA" { return "ni antes ni después" }
    let restos = P.dxNombres(c.destino).filter { $0.hasPrefix(".archivos-tmp") }
    if !restos.isEmpty { return "restos ocultos \(restos)" }
    return nil
  }

  func matarEnCadaPaso() throws {
    var casos = try preparar("K") { nombre, _ in Self.pasos(nombre) }
    DispatchQueue.concurrentPerform(iterations: casos.count) { i in
      try? self.escribir(casos[i].o, casos[i].paquete, "NUEVA")
      try? self.escribir(casos[i].d, casos[i].paquete, "VIEJA")
    }
    // Los procesos se reparten de a cuatro: cada uno muere en su paso.
    let candado = NSLock()
    let cola = OperationQueue()
    cola.maxConcurrentOperationCount = 4
    let copia = casos
    var salidas = [Int32](repeating: -1, count: casos.count)
    for (i, c) in copia.enumerated() {
      cola.addOperation {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        p.arguments = ["interrumpir", c.base.path, c.paso, c.mover ? "mover" : "copiar", c.o.path, c.destino.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        candado.lock()
        salidas[i] = p.terminationStatus
        candado.unlock()
      }
    }
    cola.waitUntilAllOperationsAreFinished()
    for i in casos.indices { casos[i].salida = salidas[i] }
    let registro = TemporalCopia.registro
    defer { TemporalCopia.registro = registro }
    for c in casos {
      TemporalCopia.registro = c.registro
      let sinRecuperar = versiones(c.destino, c.paquete)[c.item]
      // Donde el volumen sabe intercambiar, el nombre nunca queda vacío, ni siquiera antes de recuperar.
      let siempre = c.nombre.contains("ExFAT") || sinRecuperar == "VIEJA" || sinRecuperar == "NUEVA"
      TemporalCopia.recuperar()
      let mal = estado(c)
      let fichas = P.dxNombres(c.registro)
      let detalle = "o \(versiones(c.origen, c.paquete)), d \(versiones(c.destino, c.paquete))"
      // Repetir lo que quedó pendiente termina el reemplazo y no pierde la versión nueva.
      var repetido = true
      if Operaciones.existeEnDisco(c.o) {
        let r = ej(c.mover ? .mover(c.destino) : .copiar(c.destino), [c.o], .reemplazar)
        repetido = r.errores.isEmpty && versiones(c.destino, c.paquete)[c.item] == "NUEVA"
      }
      comprobar(
        c.salida == 77 && siempre && mal == nil && fichas.isEmpty && repetido,
        "\(c.nombre): morir ahí no pierde nada · salida \(c.salida), \(mal ?? "bien"), fichas \(fichas.count), repetido \(repetido), \(detalle)")
      for u in [c.origen, c.destino] { try? fm.removeItem(at: u) }
    }
    // Morir mientras se elimina la versión anterior: lo que quedaba de ella vuelve a la vista.
    let c = Caso(
      nombre: "K borrando", mover: true, paquete: true, paso: "colocado", base: try carpeta("K borrando"),
      origen: try carpeta("K borrando/o", en: apfs), destino: try carpeta("K borrando/d", en: apfs))
    try escribir(c.o, true, "NUEVA")
    try escribir(c.d, true, "VIEJA")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    p.arguments = ["interrumpir", c.base.path, c.paso, "mover", c.o.path, c.destino.path]
    try p.run()
    p.waitUntilExit()
    let oculta = P.dxNombres(c.destino).first { $0.hasPrefix(".archivos-tmp") } ?? "?"
    let dentro = c.destino.appendingPathComponent(oculta).appendingPathComponent("nuevo/Contents")
    try? fm.removeItem(at: dentro.appendingPathComponent("datos"))
    TemporalCopia.registro = c.registro
    TemporalCopia.recuperar()
    let visible = "Nota" + tr(" (versión anterior)") + ".rtfd"
    comprobar(
      version(c.d) == "NUEVA" && version(c.destino.appendingPathComponent(visible)) == "VIEJA"
        && P.dxNombres(c.destino) == ["Nota.rtfd", visible] && P.dxNombres(c.registro).isEmpty,
      "K: Morir al eliminar la versión anterior deja la nueva puesta y los restos a la vista · \(P.dxNombres(c.destino))")
  }

  // Cancelar en cada paso: antes de colocar la nueva todo queda igual; después, la operación termina.
  func cancelarEnCadaPaso() throws {
    defer { Operaciones.alPasoReemplazo = nil }
    for c in try preparar("C", pasos: { nombre, paquete in paquete ? Self.pasos(nombre) : [] }) {
      try escribir(c.o, true, "NUEVA")
      try escribir(c.d, true, "VIEJA")
      var cortar = false
      Operaciones.alPasoReemplazo = { if $0 == c.paso { cortar = true } }
      let r = ej(
        c.mover ? .mover(c.destino) : .copiar(c.destino), [c.o], .reemplazar, cancelado: { cortar },
        alAvanzar: { _, bytes, _ in if c.paso == "mitad" && bytes > 0 { cortar = true } })
      let mal = estado(c)
      comprobar(
        cortar && r.errores.isEmpty && mal == nil && P.dxNombres(TemporalCopia.registro).isEmpty,
        "\(c.nombre): cancelar ahí no pierde nada · \(mal ?? "bien"), \(r.errores)")
      for u in [c.origen, c.destino] { try? fm.removeItem(at: u) }
    }
  }

  // Fallos a mitad del cambio, con el nombre original ocupado por otro.
  func volverAtras() throws {
    defer { Operaciones.alPasoReemplazo = nil }
    // Sin intercambio: aparece otro elemento con el nombre justo cuando la anterior está aparte.
    let o = try carpeta("Atras/o", en: exfat)
    let d = try carpeta("Atras/d", en: exfat)
    let a = o.appendingPathComponent("a.txt")
    let e = d.appendingPathComponent("a.txt")
    try P.dxEscribir(a, "nuevo")
    try P.dxEscribir(e, "viejo")
    Operaciones.alPasoReemplazo = { if $0 == "fuera" { try? P.dxEscribir(e, "ocupante") } }
    let r = ej(.mover(d), [a], .reemplazar)
    let visible = "a" + tr(" (versión anterior)") + ".txt"
    comprobar(
      texto(e) == "ocupante" && texto(d.appendingPathComponent(visible)) == "viejo" && texto(a) == "nuevo"
        && r.errores.count == 1 && r.errores[0].contains(visible) && r.completados.isEmpty && sinRestos(d),
      "Volver atrás con el nombre ocupado deja las tres versiones a la vista · \(r.errores), \(P.dxNombres(d))")
    // Alguien guarda la anterior en el instante del cambio: esa edición no se elimina.
    for (nombre, volumen, paso) in [("APFS", apfs, "colocado"), ("ExFAT", exfat, "fuera")] {
      let o = try carpeta("Instante/o", en: volumen)
      let d = try carpeta("Instante/d", en: volumen)
      try P.dxEscribir(o.appendingPathComponent("a.txt"), "nuevo")
      try P.dxEscribir(d.appendingPathComponent("a.txt"), "viejo")
      Operaciones.alPasoReemplazo = {
        guard $0 == paso, let oculta = P.dxNombres(d).first(where: { $0.hasPrefix(".archivos-tmp") }) else { return }
        try? P.dxEscribir(d.appendingPathComponent(oculta + (paso == "fuera" ? "/anterior" : "/nuevo")), "edición")
      }
      let r = ej(.mover(d), [o.appendingPathComponent("a.txt")], .reemplazar)
      comprobar(
        r.errores.count == 1 && texto(d.appendingPathComponent("a.txt")) == "nuevo"
          && texto(d.appendingPathComponent(visible)) == "edición" && sinRestos(d),
        "Lo que se guarda en el instante del cambio queda a la vista (\(nombre)) · \(r.errores)")
    }
    // Con intercambio: no se puede colocar y el nombre del origen ya lo tomó otro.
    let o2 = try carpeta("Atras 2/o")
    let d2 = try carpeta("Atras 2/d")
    let a2 = o2.appendingPathComponent("a.txt")
    let e2 = d2.appendingPathComponent("a.txt")
    try P.dxEscribir(a2, "nuevo")
    try P.dxEscribir(e2, "viejo")
    bloquear(e2)
    Operaciones.alPasoReemplazo = { if $0 == "nuevo" { try? P.dxEscribir(a2, "ocupante") } }
    let r2 = ej(.mover(d2), [a2], .reemplazar)
    bloquear(e2, false)
    let visible2 = "a" + tr(" (recuperado)") + ".txt"
    comprobar(
      texto(e2) == "viejo" && texto(a2) == "ocupante" && texto(o2.appendingPathComponent(visible2)) == "nuevo"
        && r2.errores.count == 1 && r2.errores[0].contains(visible2) && sinRestos(d2),
      "Volver atrás con el origen ocupado deja la versión nueva a la vista junto a él · \(r2.errores), \(P.dxNombres(o2))")
    // Un nombre muy largo también vuelve a la vista.
    let largo = String(repeating: "ñ", count: 120) + "abcdef.txt"
    try P.dxEscribir(o.appendingPathComponent(largo), "nuevo")
    try P.dxEscribir(d.appendingPathComponent(largo), "viejo")
    Operaciones.alPasoReemplazo = {
      if $0 == "fuera" { try? P.dxEscribir(d.appendingPathComponent(largo), "ocupante") }
    }
    let r3 = ej(.mover(d), [o.appendingPathComponent(largo)], .reemplazar)
    let textos = P.dxNombres(d).compactMap { texto(d.appendingPathComponent($0)) }
    comprobar(
      textos.contains("ocupante") && textos.filter { $0 == "viejo" }.count == 2
        && texto(o.appendingPathComponent(largo)) == "nuevo" && sinRestos(d),
      "Un nombre muy largo también vuelve a la vista · \(r3.errores)")
  }

  // Se pierde el volumen en cada paso; al volver a conectarlo, nada falta.
  func perderElVolumen(_ nombreVol: String, _ pasos: [String]) throws {
    defer { Operaciones.alPasoReemplazo = nil }
    let v = vol(nombreVol)
    for mismo in [true, false] {
      for paso in pasos {
        let id = "P \(nombreVol) \(mismo ? "mover dentro" : "mover desde el Mac") \(paso)"
        let c = Caso(
          nombre: id, mover: true, paquete: true, paso: paso, base: base,
          origen: try carpeta(id + "/o", en: mismo ? v : base), destino: try carpeta(id + "/d", en: v))
        try escribir(c.o, true, "NUEVA")
        try escribir(c.d, true, "VIEJA")
        var perdido = false
        Operaciones.alPasoReemplazo = {
          guard $0 == paso, !perdido else { return }
          for _ in 0..<3 where !perdido {
            _ = P.dxHdiutil(["detach", "-quiet", "-force", v.path])
            perdido = !Operaciones.existeEnDisco(c.destino)
          }
        }
        let r = ej(.mover(c.destino), [c.o], .reemplazar)
        Operaciones.alPasoReemplazo = nil
        let nuevaAntes = mismo || versiones(c.origen, true)[c.item] == "NUEVA"
        let vuelve = conectar(v)
        // El reintento automático puede haber empezado ya: se espera a que termine uno u otro.
        let limite = Date().addingTimeInterval(8)
        repeat {
          TemporalCopia.recuperar()
          Thread.sleep(forTimeInterval: 0.05)
        } while !P.dxNombres(TemporalCopia.registro).isEmpty && Date() < limite
        let mal = estado(c)
        comprobar(
          perdido && vuelve && !r.errores.isEmpty && nuevaAntes && mal == nil
            && P.dxNombres(TemporalCopia.registro).isEmpty,
          "\(id): perder el volumen ahí no pierde nada · \(mal ?? "bien"), perdido \(perdido), vuelve \(vuelve), fichas \(P.dxNombres(TemporalCopia.registro).count), \(r.errores), o \(versiones(c.origen, true)), d \(versiones(c.destino, true))")
        for u in [c.origen, c.destino] { try? fm.removeItem(at: u) }
      }
    }
  }
}

extension URL {
  fileprivate func creandoPadre() throws -> URL {
    try FileManager.default.createDirectory(
      at: deletingLastPathComponent(), withIntermediateDirectories: true)
    return self
  }
}
