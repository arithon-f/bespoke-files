// SPDX-License-Identifier: MIT
import AppKit
import Darwin

// Pruebas destructivas: segundo volumen (imagen montada dentro de `raiz`), Papelera real,
// borrado permanente, enlaces, mayúsculas y extracción. Todo lo que se manda a la Papelera
// lleva el prefijo `dxPrefijo` y su URL queda anotada en `raiz/papelera.txt` antes de verificar
// nada, para que pruebas.sh lo quite aunque una verificación termine el proceso.
extension Pruebas {
  enum DxNodo: Equatable {
    case archivo(Data)
    case carpeta
    case enlace(String)
  }

  static var dxPrefijo: String { "BFDX-" + raiz.lastPathComponent + "-" }
  static var dxEnPapelera = [URL]()

  static func dxAnotarPapelera(_ u: URL) {
    dxEnPapelera.append(u)
    let m = raiz.appendingPathComponent("papelera.txt")
    let linea = Data((u.path + "\n").utf8)
    if let h = try? FileHandle(forWritingTo: m) {
      h.seekToEndOfFile()
      h.write(linea)
      try? h.close()
    } else {
      try? linea.write(to: m)
    }
  }

  // Quita de la Papelera solo lo que anotaron estas pruebas, por su URL exacta.
  static func dxLimpiarPapelera() {
    for u in dxEnPapelera
    where u.deletingLastPathComponent().clave == Papelera.url.clave
      && u.lastPathComponent.hasPrefix(dxPrefijo) && Operaciones.existeEnDisco(u)
    {
      try? fm.removeItem(at: u)
    }
  }

  static func dxHdiutil(_ args: [String]) -> Int32 {
    var rc = dxHdiutilUnaVez(args)
    // Con varios grupos creando y montando imágenes a la vez, hdiutil a veces responde que está ocupado.
    for _ in 0..<3 where rc != 0 && args.first != "detach" {
      Thread.sleep(forTimeInterval: 1)
      rc = dxHdiutilUnaVez(args)
    }
    return rc
  }

  private static func dxHdiutilUnaVez(_ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    do { try p.run() } catch { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
  }

  static func dxDesmontar(_ punto: URL) {
    if dxHdiutil(["detach", "-quiet", punto.path]) != 0 {
      _ = dxHdiutil(["detach", "-quiet", "-force", punto.path])
    }
  }

  static func dxTipo(_ u: URL) -> mode_t? {
    var st = stat()
    return lstat(u.path, &st) == 0 ? st.st_mode & S_IFMT : nil
  }

  // Contenido de un elemento: "." es el propio elemento; los descendientes van con ruta relativa.
  static func dxContenido(_ u: URL) -> [String: DxNodo] {
    var r = [String: DxNodo]()
    func leer(_ x: URL, _ rel: String) {
      switch dxTipo(x) {
      case S_IFLNK?: r[rel] = .enlace((try? fm.destinationOfSymbolicLink(atPath: x.path)) ?? "")
      case S_IFDIR?:
        r[rel] = .carpeta
        for n in (try? fm.contentsOfDirectory(atPath: x.path)) ?? [] {
          leer(x.appendingPathComponent(n), rel == "." ? n : rel + "/" + n)
        }
      case nil: break
      default: r[rel] = .archivo((try? Data(contentsOf: x)) ?? Data())
      }
    }
    leer(u, ".")
    return r
  }

  // Árbol de lo que hay dentro de una carpeta (sin la carpeta misma).
  static func dxArbol(_ u: URL) -> [String: DxNodo] {
    var r = dxContenido(u)
    r.removeValue(forKey: ".")
    return r
  }

  static func dxBytes(_ u: URL) -> Int64 {
    var total: Int64 = 0
    var st = stat()
    guard lstat(u.path, &st) == 0 else { return 0 }
    if st.st_mode & S_IFMT == S_IFDIR {
      for n in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] {
        total += dxBytes(u.appendingPathComponent(n))
      }
    } else if st.st_mode & S_IFMT == S_IFREG {
      total += Int64(st.st_size)
    }
    return total
  }

  // Temporales del motor o del sistema que una operación pudo dejar en un volumen o carpeta.
  static func dxRestos(_ u: URL) -> [String] {
    var r = [String]()
    func rec(_ x: URL, _ enTemporales: Bool) {
      for n in (try? fm.contentsOfDirectory(atPath: x.path)) ?? [] {
        let h = x.appendingPathComponent(n)
        let tipo = dxTipo(h)
        // Dentro de .TemporaryItems solo cabe la estructura folders.<uid>/TemporaryItems;
        // cualquier otra cosa (p. ej. NSIRD_pruebas_…) es un temporal que quedó.
        let estructura = tipo == S_IFDIR && (n.hasPrefix("folders.") || n == "TemporaryItems")
        if n.hasPrefix(".archivos-tmp") || n.contains("Document Being Saved")
          || (enTemporales && !estructura)
        {
          r.append(h.path)
        }
        if tipo == S_IFDIR { rec(h, enTemporales || n == ".TemporaryItems") }
      }
    }
    rec(u, false)
    // .TemporaryItems no se puede listar (d-wx--x--t), pero su carpeta por usuario sí.
    rec(u.appendingPathComponent(".TemporaryItems/folders.\(getuid())/TemporaryItems"), true)
    return r
  }

  static func dxPonerXattr(_ u: URL, _ valor: String) {
    let d = Array(valor.utf8)
    _ = setxattr(u.path, "com.arithon.prueba", d, d.count, 0, XATTR_NOFOLLOW)
  }

  static func dxXattr(_ u: URL) -> String? {
    var buf = [UInt8](repeating: 0, count: 256)
    let n = getxattr(u.path, "com.arithon.prueba", &buf, buf.count, 0, XATTR_NOFOLLOW)
    return n < 0 ? nil : String(decoding: buf[0..<n], as: UTF8.self)
  }

  static func dxFecha(_ u: URL) -> Date? {
    (try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
  }

  static func dxEscribir(_ u: URL, _ texto: String) throws {
    try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(texto.utf8).write(to: u)
  }

  static func dxTexto(_ u: URL) -> String? {
    (try? Data(contentsOf: u)).map { String(decoding: $0, as: UTF8.self) }
  }

  static func dxNombres(_ u: URL) -> Set<String> {
    Set((try? fm.contentsOfDirectory(atPath: u.path)) ?? [])
  }

  static func dxZip(_ args: [String], en carpeta: URL) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    p.arguments = args
    p.currentDirectoryURL = carpeta
    try? p.run()
    p.waitUntilExit()
  }

  static func probarDestructivas() throws {
    let base = raiz.appendingPathComponent("Destructivas", isDirectory: true)
    let vol = raiz.appendingPathComponent("Volumen2", isDirectory: true)
    let dmg = raiz.appendingPathComponent("volumen2.dmg")
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    try fm.createDirectory(at: vol, withIntermediateDirectories: true)
    let nombreSuite = suite + ".destructivas"
    let defaults = UserDefaults(suiteName: nombreSuite)!
    defer {
      defaults.removePersistentDomain(forName: nombreSuite)
      dxLimpiarPapelera()
      dxDesmontar(vol)
    }
    func ej(
      _ op: Operacion, _ urls: [URL], _ pol: PoliticaConflicto = .omitir,
      cancelado: @escaping () -> Bool = { false },
      alAvanzar: @escaping (Int, Int64, String) -> Void = { _, _, _ in }
    ) -> Resultado {
      Operaciones.ejecutar(
        op, sobre: urls, politica: pol, defaults: defaults, cancelado: cancelado,
        alAvanzar: alAvanzar)
    }
    func listado(_ carpeta: URL, _ n: String) -> URL? {
      try? fm.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil)
        .first { $0.lastPathComponent == n }
    }

    // Segundo volumen: imagen APFS montada con -nobrowse dentro de la carpeta temporal.
    verificar(
      dxHdiutil([
        "create", "-quiet", "-size", "96m", "-fs", "APFS", "-volname", "BFDX", "-layout", "GPTSPUD",
        dmg.path,
      ]) == 0
        && dxHdiutil(["attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", vol.path, dmg.path])
          == 0
        && !Operaciones.mismoVolumen(base, vol),
      "Destructivas: segundo volumen montado en la carpeta temporal")
    let sensible =
      try base.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
      .volumeSupportsCaseSensitiveNames
    verificar(sensible == false, "Destructivas: el volumen de la suite no distingue mayúsculas")

    // Volumen recién montado, escribible y con Papelera funcional (trashItem la crea).
    let fresco = vol.appendingPathComponent("BFDX-fresco.txt")
    try dxEscribir(fresco, "fresco")
    verificar(
      Papelera.soportaPapelera(fresco),
      "Destructivas: un volumen escribible sin .Trashes todavía sí admite Papelera")
    try fm.removeItem(at: fresco)

    // 1. Mover entre volúmenes: archivo y carpeta con subcarpetas, fecha y atributo extendido.
    let A = base.appendingPathComponent("A", isDirectory: true)
    let escritura = A.appendingPathComponent("Escritura.pdf")
    try fm.createDirectory(at: A, withIntermediateDirectories: false)
    try Data((0..<300_000).map { UInt8($0 % 251) }).write(to: escritura)
    let exp = A.appendingPathComponent("Expediente", isDirectory: true)
    try dxEscribir(exp.appendingPathComponent("Pruebas/Anexos/anexo 1.txt"), "anexo uno")
    try dxEscribir(exp.appendingPathComponent("Pruebas/declaración.txt"), "declaración")
    try dxEscribir(exp.appendingPathComponent("demanda.docx"), "demanda")
    try fm.createDirectory(
      at: exp.appendingPathComponent("Vacía"), withIntermediateDirectories: false)
    let marcados = ["Escritura.pdf", "Expediente", "Expediente/demanda.docx", "Expediente/Pruebas"]
    for m in marcados { dxPonerXattr(A.appendingPathComponent(m), "xattr " + m) }
    let rels = [
      "Expediente/Pruebas/Anexos/anexo 1.txt", "Expediente/Pruebas/Anexos",
      "Expediente/Pruebas/declaración.txt", "Expediente/Pruebas", "Expediente/demanda.docx",
      "Expediente/Vacía", "Expediente", "Escritura.pdf",
    ]
    var fechas = [String: Date]()
    for (i, rel) in rels.enumerated() {
      let f = Date(timeIntervalSince1970: 1_500_000_000 + Double(i) * 86_400)
      try fm.setAttributes([.modificationDate: f], ofItemAtPath: A.appendingPathComponent(rel).path)
      fechas[rel] = f
    }
    let antesA = dxArbol(A)
    let antesEscritura = dxContenido(escritura)
    let antesExp = dxContenido(exp)
    let recibido = vol.appendingPathComponent("Recibido", isDirectory: true)
    try fm.createDirectory(at: recibido, withIntermediateDirectories: false)
    var violaciones = [String]()
    var consultas = 0
    let pares = [
      (escritura, recibido.appendingPathComponent("Escritura.pdf"), antesEscritura),
      (exp, recibido.appendingPathComponent("Expediente"), antesExp),
    ]
    let rMov = ej(
      .mover(recibido), [escritura, exp],
      cancelado: {
        consultas += 1
        for (o, d, antes) in pares {
          if Operaciones.existeEnDisco(o) {
            if dxContenido(o) != antes { violaciones.append("origen incompleto: " + o.lastPathComponent) }
          } else if dxContenido(d) != antes {
            violaciones.append("origen borrado antes de completar " + d.lastPathComponent)
          }
        }
        return false
      })
    verificar(
      rMov.errores.isEmpty && consultas > 0 && violaciones.isEmpty,
      "Mover entre volúmenes: el origen sigue completo hasta que su destino está completo "
        + violaciones.joined(separator: ", "))
    verificar(
      dxArbol(recibido) == antesA && dxArbol(A).isEmpty,
      "Mover entre volúmenes: destino idéntico al origen y origen desaparecido")
    verificar(
      fechas.allSatisfy { rel, f in
        dxFecha(recibido.appendingPathComponent(rel)).map { abs($0.timeIntervalSince(f)) < 1 } == true
      },
      "Mover entre volúmenes conserva la fecha de modificación de archivos y carpetas")
    verificar(
      marcados.allSatisfy { dxXattr(recibido.appendingPathComponent($0)) == "xattr " + $0 },
      "Mover entre volúmenes conserva los atributos extendidos")

    // 2. Cancelar a mitad de un traslado entre volúmenes: carpeta y archivo grande.
    let C = base.appendingPathComponent("C", isDirectory: true)
    let grande = C.appendingPathComponent("Expediente grande", isDirectory: true)
    try dxEscribir(grande.appendingPathComponent("a.txt"), "pequeño")
    try fm.createDirectory(
      at: grande.appendingPathComponent("sub"), withIntermediateDirectories: false)
    try Data(repeating: 0x41, count: 16 << 20).write(
      to: grande.appendingPathComponent("sub/uno.bin"))
    try Data(repeating: 0x42, count: 16 << 20).write(
      to: grande.appendingPathComponent("sub/dos.bin"))
    let video = C.appendingPathComponent("Audiencia.mov")
    try Data(repeating: 0x43, count: 32 << 20).write(to: video)
    let antesC = dxArbol(C)
    for (item, nombre) in [(grande, "Carpeta"), (video, "Archivo")] {
      let destino = vol.appendingPathComponent("Cancelado " + nombre, isDirectory: true)
      try fm.createDirectory(at: destino, withIntermediateDirectories: false)
      let total = dxBytes(item)
      var cancelar = false
      var aMitad = false
      var detalle = "sin avance"
      let r = ej(
        .mover(destino), [item], cancelado: { cancelar },
        alAvanzar: { _, bytes, _ in
          guard !cancelar, bytes > 0 else { return }
          cancelar = true
          let enDestino = dxBytes(destino)
          aMitad =
            !dxNombres(destino).isEmpty
            && !Operaciones.existeEnDisco(destino.appendingPathComponent(item.lastPathComponent))
            && bytes < total && enDestino < total
          detalle = "\(bytes) de \(total) bytes informados, \(enDestino) en destino"
        })
      verificar(aMitad, "Cancelar traslado (\(nombre)): la cancelación ocurre a mitad · " + detalle)
      verificar(
        dxArbol(C) == antesC && dxArbol(destino).isEmpty && r.cambios.isEmpty
          && dxRestos(vol).isEmpty,
        "Cancelar traslado (\(nombre)) entre volúmenes deja el origen intacto y ningún parcial")
    }

    // 3. Reemplazar al mover, en el mismo volumen y entre volúmenes.
    for (nombre, destino) in [
      ("mismo volumen", base.appendingPathComponent("R destino", isDirectory: true)),
      ("entre volúmenes", vol.appendingPathComponent("R destino", isDirectory: true)),
    ] {
      let origen = base.appendingPathComponent("R origen", isDirectory: true)
      let o = origen.appendingPathComponent("Informe.txt")
      try dxEscribir(o, "nuevo " + nombre)
      try dxEscribir(destino.appendingPathComponent("Informe.txt"), "viejo")
      let r = ej(.mover(destino), [o], .reemplazar)
      verificar(
        r.errores.isEmpty && dxArbol(destino) == ["Informe.txt": .archivo(Data(("nuevo " + nombre).utf8))]
          && dxArbol(origen).isEmpty && dxRestos(vol).isEmpty && dxRestos(base).isEmpty,
        "Reemplazar al mover (\(nombre)): contenido nuevo, origen desaparecido y sin temporales")
    }

    // 4. Combinar carpetas al mover (caso normal), en el mismo volumen y entre volúmenes.
    for (nombre, padre) in [
      ("mismo volumen", base.appendingPathComponent("M destino", isDirectory: true)),
      ("entre volúmenes", vol.appendingPathComponent("M destino", isDirectory: true)),
    ] {
      let padreO = base.appendingPathComponent("M origen", isDirectory: true)
      let o = padreO.appendingPathComponent("Causa", isDirectory: true)
      let d = padre.appendingPathComponent("Causa", isDirectory: true)
      try dxEscribir(o.appendingPathComponent("solo origen.txt"), "o")
      try dxEscribir(o.appendingPathComponent("Escritos/primero.txt"), "o1")
      try dxEscribir(o.appendingPathComponent("común.txt"), "del origen")
      try dxEscribir(d.appendingPathComponent("solo destino.txt"), "d")
      try dxEscribir(d.appendingPathComponent("común.txt"), "del destino")
      let r = ej(.mover(padre), [o], .reemplazar)
      let esperado: [String: DxNodo] = [
        "solo origen.txt": .archivo(Data("o".utf8)), "Escritos": .carpeta,
        "Escritos/primero.txt": .archivo(Data("o1".utf8)),
        "común.txt": .archivo(Data("del origen".utf8)),
        "solo destino.txt": .archivo(Data("d".utf8)),
      ]
      verificar(
        r.errores.isEmpty && dxArbol(d) == esperado && dxNombres(padre) == ["Causa"]
          && dxArbol(padreO).isEmpty && dxRestos(vol).isEmpty,
        "Combinar carpetas al mover (\(nombre)): destino con todo, común del origen y origen eliminado")
    }

    // 5. Papelera real: enviar, deshacer, rehacer y «Volver a poner».
    let P = base.appendingPathComponent("P", isDirectory: true)
    let pArchivo = P.appendingPathComponent(dxPrefijo + "Contrato.txt")
    let pCarpeta = P.appendingPathComponent(dxPrefijo + "Carpeta", isDirectory: true)
    try dxEscribir(pArchivo, "contrato firmado")
    try dxEscribir(pCarpeta.appendingPathComponent("Sub/anexo.txt"), "anexo")
    try dxEscribir(P.appendingPathComponent("Se queda.txt"), "se queda")
    let antesP = dxArbol(P)
    let cArchivo = dxContenido(pArchivo)
    let cCarpeta = dxContenido(pCarpeta)
    let rP = ej(.papelera, [pArchivo, pCarpeta])
    for c in rP.cambios { dxAnotarPapelera(c.destino) }
    let enPapelera = rP.cambios.map { $0.destino }
    verificar(
      rP.errores.isEmpty && rP.sinPapelera.isEmpty && enPapelera.count == 2
        && enPapelera.allSatisfy {
          $0.deletingLastPathComponent().clave == Papelera.url.clave
            && $0.lastPathComponent.hasPrefix(dxPrefijo)
        },
      "Papelera: los dos elementos van a la Papelera del usuario")
    verificar(
      dxNombres(P) == ["Se queda.txt"] && dxContenido(enPapelera[0]) == cArchivo
        && dxContenido(enPapelera[1]) == cCarpeta,
      "Papelera: salen de la carpeta y están en la Papelera con su contenido")
    let uP = ej(.deshacer(rP.cambios), [])
    verificar(
      uP.errores.isEmpty && dxArbol(P) == antesP
        && !enPapelera.contains(where: Operaciones.existeEnDisco),
      "Papelera: deshacer devuelve ambos a su sitio con su contenido")
    let hP = ej(.rehacer(uP.cambios), [])
    for c in hP.cambios { dxAnotarPapelera(c.destino) }
    let enPapelera2 = hP.cambios.map { $0.destino }
    verificar(
      hP.errores.isEmpty && enPapelera2.count == 2 && dxNombres(P) == ["Se queda.txt"]
        && enPapelera2.allSatisfy { $0.deletingLastPathComponent().clave == Papelera.url.clave }
        && dxContenido(enPapelera2[0]) == cArchivo && dxContenido(enPapelera2[1]) == cCarpeta
        && Papelera.origen(de: enPapelera2[0], defaults: defaults)?.clave == pArchivo.clave,
      "Papelera: rehacer los vuelve a mandar a la Papelera y registra su origen")
    let sP = ej(.sacarDePapelera, enPapelera2)
    verificar(
      sP.errores.isEmpty && dxArbol(P) == antesP
        && !enPapelera2.contains(where: Operaciones.existeEnDisco)
        && enPapelera2.allSatisfy { Papelera.origen(de: $0, defaults: defaults) == nil },
      "Papelera: «Volver a poner» los devuelve a su ubicación original y olvida el registro")

    // «Volver a poner» cuando la carpeta original ya no existe.
    let P2 = base.appendingPathComponent("P2", isDirectory: true)
    let huerfano = P2.appendingPathComponent(dxPrefijo + "Huérfano.txt")
    try dxEscribir(huerfano, "huérfano")
    let rH = ej(.papelera, [huerfano])
    for c in rH.cambios { dxAnotarPapelera(c.destino) }
    verificar(
      rH.errores.isEmpty && rH.cambios.count == 1
        && Papelera.origen(de: rH.cambios[0].destino, defaults: defaults)?.clave == huerfano.clave,
      "Papelera: envío del huérfano con su origen registrado")
    try fm.removeItem(at: P2)
    let tH = rH.cambios[0].destino
    let sH = ej(.sacarDePapelera, [tH])
    verificar(
      !sH.errores.isEmpty && !Operaciones.existeEnDisco(P2) && dxTexto(tH) == "huérfano",
      "Papelera: sin carpeta original, «Volver a poner» falla y deja el elemento en la Papelera")

    // «Volver a poner» cuando el nombre original está ocupado.
    let P3 = base.appendingPathComponent("P3", isDirectory: true)
    let ocupado = P3.appendingPathComponent(dxPrefijo + "Ocupado.txt")
    try dxEscribir(ocupado, "original")
    let rO = ej(.papelera, [ocupado])
    for c in rO.cambios { dxAnotarPapelera(c.destino) }
    verificar(rO.errores.isEmpty && rO.cambios.count == 1, "Papelera: envío del que se ocupará")
    try dxEscribir(ocupado, "ocupante")
    let tO = rO.cambios[0].destino
    let sO = ej(.sacarDePapelera, [tO])
    verificar(
      sO.errores.isEmpty && !Operaciones.existeEnDisco(tO)
        && dxArbol(P3) == [
          dxPrefijo + "Ocupado.txt": .archivo(Data("ocupante".utf8)),
          dxPrefijo + "Ocupado copia.txt": .archivo(Data("original".utf8)),
        ],
      "Papelera: con el nombre ocupado, «Volver a poner» conserva ambos sin pisar el existente")
    dxLimpiarPapelera()
    verificar(
      !dxEnPapelera.contains(where: Operaciones.existeEnDisco),
      "Papelera: no queda en la Papelera nada de estas pruebas")

    // 6. Eliminar permanentemente: desaparece exactamente lo pedido.
    let E = base.appendingPathComponent("E", isDirectory: true)
    let eObjetivo = base.appendingPathComponent("E objetivo", isDirectory: true)
    try dxEscribir(eObjetivo.appendingPathComponent("no tocar.txt"), "intacto")
    try dxEscribir(E.appendingPathComponent("borrar.txt"), "b")
    try dxEscribir(E.appendingPathComponent("queda.txt"), "q")
    try dxEscribir(E.appendingPathComponent("Borrar carpeta/Sub/x.txt"), "x")
    try dxEscribir(E.appendingPathComponent("Queda carpeta/y.txt"), "y")
    try fm.createSymbolicLink(
      atPath: E.appendingPathComponent("enlace a borrar").path, withDestinationPath: eObjetivo.path)
    let antesE = dxArbol(E).filter {
      !$0.key.hasPrefix("borrar.txt") && !$0.key.hasPrefix("Borrar carpeta")
        && $0.key != "enlace a borrar"
    }
    let antesObjetivo = dxArbol(eObjetivo)
    let rE = ej(
      .eliminarPermanente,
      ["borrar.txt", "Borrar carpeta", "enlace a borrar"].compactMap { listado(E, $0) })
    verificar(
      rE.errores.isEmpty && rE.completados.count == 3 && dxArbol(E) == antesE
        && dxArbol(eObjetivo) == antesObjetivo,
      "Eliminar permanentemente borra exactamente lo pedido y no sigue enlaces")

    // 7. Deshacer y rehacer de mover y de renombrar un solo elemento.
    let D = base.appendingPathComponent("D", isDirectory: true)
    let dOrigen = D.appendingPathComponent("Origen", isDirectory: true)
    let dDestino = D.appendingPathComponent("Destino", isDirectory: true)
    let dArchivo = dOrigen.appendingPathComponent("Poder.pdf")
    try dxEscribir(dArchivo, "poder")
    try fm.createDirectory(at: dDestino, withIntermediateDirectories: false)
    for (nombre, carpeta) in [
      ("mismo volumen", dDestino), ("entre volúmenes", vol.appendingPathComponent("D destino")),
    ] {
      try fm.createDirectory(at: carpeta, withIntermediateDirectories: true)
      let m = ej(.mover(carpeta), [dArchivo])
      let movido: [String: DxNodo] = ["Poder.pdf": .archivo(Data("poder".utf8))]
      verificar(
        m.errores.isEmpty && dxArbol(carpeta) == movido && dxArbol(dOrigen).isEmpty,
        "Mover un elemento (\(nombre))")
      let u = ej(.deshacer(m.cambios), [])
      verificar(
        u.errores.isEmpty && dxArbol(dOrigen) == movido && dxArbol(carpeta).isEmpty,
        "Deshacer mover (\(nombre)) lo devuelve al origen")
      let h = ej(.rehacer(u.cambios), [])
      verificar(
        h.errores.isEmpty && dxArbol(carpeta) == movido && dxArbol(dOrigen).isEmpty,
        "Rehacer mover (\(nombre)) lo vuelve a llevar al destino")
      let u2 = ej(.deshacer(h.cambios), [])
      verificar(
        u2.errores.isEmpty && dxArbol(dOrigen) == movido, "Deshacer tras rehacer (\(nombre))")
    }
    let ren = ej(.renombrar("Poder notarial.pdf"), [dArchivo])
    let renombrado: [String: DxNodo] = ["Poder notarial.pdf": .archivo(Data("poder".utf8))]
    let original: [String: DxNodo] = ["Poder.pdf": .archivo(Data("poder".utf8))]
    verificar(ren.errores.isEmpty && dxArbol(dOrigen) == renombrado, "Renombrar un elemento")
    let uRen = ej(.deshacer(ren.cambios), [])
    verificar(
      uRen.errores.isEmpty && dxArbol(dOrigen) == original,
      "Deshacer renombrar recupera el nombre anterior")
    let hRen = ej(.rehacer(uRen.cambios), [])
    verificar(
      hRen.errores.isEmpty && dxArbol(dOrigen) == renombrado, "Rehacer renombrar vuelve al nombre nuevo")

    // 8. Enlaces simbólicos: copiar y mover enlace a archivo, a carpeta y roto.
    let S = base.appendingPathComponent("S", isDirectory: true)
    let sObjetivos = base.appendingPathComponent("S objetivos", isDirectory: true)
    let sArchivo = sObjetivos.appendingPathComponent("apuntado.txt")
    let sCarpeta = sObjetivos.appendingPathComponent("Carpeta apuntada", isDirectory: true)
    try dxEscribir(sArchivo, "apuntado")
    try dxEscribir(sCarpeta.appendingPathComponent("dentro.txt"), "dentro")
    try fm.createDirectory(at: S, withIntermediateDirectories: false)
    let roto = raiz.appendingPathComponent("no existe/BFDX-roto").path
    try fm.createSymbolicLink(
      atPath: S.appendingPathComponent("a archivo").path, withDestinationPath: sArchivo.path)
    try fm.createSymbolicLink(
      atPath: S.appendingPathComponent("a carpeta").path, withDestinationPath: sCarpeta.path)
    try fm.createSymbolicLink(
      atPath: S.appendingPathComponent("roto").path, withDestinationPath: roto)
    let enlaces: [String: DxNodo] = [
      "a archivo": .enlace(sArchivo.path), "a carpeta": .enlace(sCarpeta.path), "roto": .enlace(roto),
    ]
    let antesObjetivos = dxArbol(sObjetivos)
    verificar(dxArbol(S) == enlaces, "Enlaces: preparación")
    for (nombre, carpeta) in [
      ("mismo volumen", base.appendingPathComponent("S copia", isDirectory: true)),
      ("entre volúmenes", vol.appendingPathComponent("S copia", isDirectory: true)),
    ] {
      try fm.createDirectory(at: carpeta, withIntermediateDirectories: false)
      let urls = (try fm.contentsOfDirectory(at: S, includingPropertiesForKeys: nil))
      let r = ej(.copiar(carpeta), urls)
      verificar(
        r.errores.isEmpty && dxArbol(carpeta) == enlaces && dxArbol(S) == enlaces
          && dxArbol(sObjetivos) == antesObjetivos,
        "Enlaces: copiar (\(nombre)) los conserva como enlaces sin copiar ni tocar lo apuntado")
    }
    for (nombre, carpeta) in [
      ("mismo volumen", base.appendingPathComponent("S movido", isDirectory: true)),
      ("entre volúmenes", vol.appendingPathComponent("S movido", isDirectory: true)),
    ] {
      try fm.createDirectory(at: carpeta, withIntermediateDirectories: false)
      let urls = (try fm.contentsOfDirectory(at: S, includingPropertiesForKeys: nil))
      let r = ej(.mover(carpeta), urls)
      verificar(
        r.errores.isEmpty && dxArbol(carpeta) == enlaces && dxArbol(S).isEmpty
          && dxArbol(sObjetivos) == antesObjetivos,
        "Enlaces: mover (\(nombre)) los conserva como enlaces sin tocar lo apuntado")
      // Devolverlos para el siguiente traslado.
      for n in enlaces.keys {
        try fm.moveItem(at: carpeta.appendingPathComponent(n), to: S.appendingPathComponent(n))
      }
    }

    // 9. Nombres que solo difieren en mayúsculas.
    let N = base.appendingPathComponent("N", isDirectory: true)
    let nMay = N.appendingPathComponent("Contrato.pdf")
    try dxEscribir(nMay, "contrato")
    let rN = ej(.renombrar("contrato.pdf"), [nMay])
    verificar(
      rN.errores.isEmpty && dxArbol(N) == ["contrato.pdf": .archivo(Data("contrato".utf8))],
      "Renombrar cambiando solo mayúsculas deja el nombre nuevo en el directorio")
    let uN = ej(.deshacer(rN.cambios), [])
    verificar(
      uN.errores.isEmpty && dxArbol(N) == ["Contrato.pdf": .archivo(Data("contrato".utf8))],
      "Deshacer un cambio solo de mayúsculas recupera el nombre anterior")
    let nOrigen = base.appendingPathComponent("N origen", isDirectory: true)
    let nDestino = base.appendingPathComponent("N destino", isDirectory: true)
    try dxEscribir(nOrigen.appendingPathComponent("a.pdf"), "minúscula")
    try dxEscribir(nDestino.appendingPathComponent("A.pdf"), "MAYÚSCULA")
    let aMin = nOrigen.appendingPathComponent("a.pdf")
    let rOmitir = ej(.copiar(nDestino), [aMin])
    verificar(
      !rOmitir.errores.isEmpty
        && dxArbol(nDestino) == ["A.pdf": .archivo(Data("MAYÚSCULA".utf8))],
      "Copiar a.pdf donde está A.pdf no lo pisa")
    let rConservar = ej(.copiar(nDestino), [aMin], .conservar)
    verificar(
      rConservar.errores.isEmpty
        && dxArbol(nDestino) == [
          "A.pdf": .archivo(Data("MAYÚSCULA".utf8)), "a copia.pdf": .archivo(Data("minúscula".utf8)),
        ] && dxTexto(aMin) == "minúscula",
      "Copiar a.pdf donde está A.pdf con «Conservar ambos» crea una copia aparte")

    // 10. Extraer un zip cuando ya existe lo que la extracción crearía.
    let Z = base.appendingPathComponent("Z", isDirectory: true)
    let zFuente = base.appendingPathComponent("Z fuente", isDirectory: true)
    try dxEscribir(zFuente.appendingPathComponent("doc.txt"), "del zip")
    try dxEscribir(zFuente.appendingPathComponent("Causa/nuevo.txt"), "nuevo del zip")
    try dxEscribir(zFuente.appendingPathComponent("Lote/a.txt"), "a del zip")
    try dxEscribir(zFuente.appendingPathComponent("Lote/b.txt"), "b del zip")
    try fm.createDirectory(at: Z, withIntermediateDirectories: false)
    dxZip(["-c", "-k", "doc.txt", Z.appendingPathComponent("doc.zip").path], en: zFuente)
    dxZip(
      ["-c", "-k", "--keepParent", "Causa", Z.appendingPathComponent("Causa.zip").path], en: zFuente)
    dxZip(["-c", "-k", "Lote", Z.appendingPathComponent("Lote.zip").path], en: zFuente)
    try dxEscribir(Z.appendingPathComponent("doc.txt"), "existente")
    try dxEscribir(Z.appendingPathComponent("Causa/viejo.txt"), "viejo")
    try dxEscribir(Z.appendingPathComponent("Lote"), "un archivo llamado Lote")
    let zips = ["doc.zip", "Causa.zip", "Lote.zip"]
    let antesZ = dxArbol(Z)
    let rZ = ej(.accion(.descomprimir), zips.map { Z.appendingPathComponent($0) })
    var esperadoZ = antesZ
    esperadoZ["doc 2.txt"] = .archivo(Data("del zip".utf8))
    esperadoZ["Causa 2"] = .carpeta
    esperadoZ["Causa 2/nuevo.txt"] = .archivo(Data("nuevo del zip".utf8))
    esperadoZ["Lote 2"] = .carpeta
    esperadoZ["Lote 2/a.txt"] = .archivo(Data("a del zip".utf8))
    esperadoZ["Lote 2/b.txt"] = .archivo(Data("b del zip".utf8))
    verificar(
      rZ.errores.isEmpty && dxArbol(Z) == esperadoZ,
      "Extraer zip junto a nombres existentes no pisa ni mezcla nada")

    // 11. Volumen sin Papelera.
    // Escribible pero con la Papelera inutilizable (.Trashes es un archivo): error, nada se borra.
    let trashes = vol.appendingPathComponent(".Trashes")
    verificar(!Operaciones.existeEnDisco(trashes), "Sin Papelera: el volumen aún no tiene .Trashes")
    try dxEscribir(trashes, "bloqueo")
    let vRota = vol.appendingPathComponent("BFDX-papelera rota.txt")
    try dxEscribir(vRota, "rota")
    let rRota = ej(.papelera, [vRota])
    for c in rRota.cambios { dxAnotarPapelera(c.destino) }
    verificar(
      !rRota.errores.isEmpty && rRota.sinPapelera.isEmpty && rRota.cambios.isEmpty
        && dxTexto(vRota) == "rota",
      "Papelera inutilizable: el motor informa un error y no borra nada")
    try fm.removeItem(at: trashes)
    // Solo lectura: trashItem responde que el volumen no tiene Papelera.
    let vCarpeta = vol.appendingPathComponent("Sin papelera", isDirectory: true)
    let vSinPapelera = vCarpeta.appendingPathComponent("BFDX-sin papelera.txt")
    try dxEscribir(vSinPapelera, "sin papelera")
    let antesVol = dxArbol(vCarpeta)
    dxDesmontar(vol)
    verificar(
      dxHdiutil([
        "attach", "-quiet", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", vol.path,
        dmg.path,
      ]) == 0 && !Operaciones.mismoVolumen(base, vol),
      "Sin Papelera: imagen montada de solo lectura")
    let rSin = ej(.papelera, [vSinPapelera])
    for c in rSin.cambios { dxAnotarPapelera(c.destino) }
    verificar(
      rSin.errores.isEmpty && rSin.sinPapelera.map { $0.clave } == [vSinPapelera.clave]
        && rSin.cambios.isEmpty && dxArbol(vCarpeta) == antesVol,
      "Sin Papelera: el motor lo aparta para borrado definitivo sin tocar el disco · "
        + "errores \(rSin.errores), sinPapelera \(rSin.sinPapelera.map { $0.path })")
    let rSinBorrar = ej(.eliminarPermanente, [vSinPapelera])
    verificar(
      !rSinBorrar.errores.isEmpty && dxArbol(vCarpeta) == antesVol,
      "Sin Papelera: el borrado definitivo en solo lectura falla sin tocar nada")
    dxDesmontar(vol)
  }
}
