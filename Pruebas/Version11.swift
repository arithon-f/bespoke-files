// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion11() throws {
    let base = raiz.appendingPathComponent("PruebaV11", isDirectory: true)
    func escribir(_ texto: String, _ u: URL) throws {
      try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(texto.utf8).write(to: u)
    }
    func leer(_ u: URL) -> String? {
      (try? Data(contentsOf: u)).flatMap { String(data: $0, encoding: .utf8) }
    }
    func textos(_ dir: URL) -> [String] {
      var out = [String]()
      let en = fm.enumerator(at: dir, includingPropertiesForKeys: nil)
      while let u = en?.nextObject() as? URL {
        if let s = leer(u) { out.append(s) }
      }
      return out.sorted()
    }

    // 1. Combinar una carpeta con su propio ancestro.
    let p = base.appendingPathComponent("D1/P", isDirectory: true)
    let y = p.appendingPathComponent("E/E/E/y.pdf")
    try escribir("y", y)
    let r1 = Operaciones.ejecutar(
      .mover(p), sobre: [p.appendingPathComponent("E/E", isDirectory: true)], politica: .reemplazar)
    verificar(
      leer(y) == "y" && !r1.errores.isEmpty,
      "V11-1: Combinar P/E/E con P/E (su ancestro) se rechaza y y.pdf sigue en su sitio")
    let q = base.appendingPathComponent("D1/Q", isDirectory: true)
    let z = q.appendingPathComponent("exp/Exp/Exp/z.pdf")
    try escribir("z", z)
    let r1b = Operaciones.ejecutar(
      .mover(q), sobre: [q.appendingPathComponent("exp/Exp", isDirectory: true)],
      politica: .reemplazar)
    verificar(
      leer(z) == "z" && !r1b.errores.isEmpty,
      "V11-1: El rechazo también vale si el ancestro difiere solo en mayúsculas")
    let l = base.appendingPathComponent("D1/L", isDirectory: true)
    let hermano = l.appendingPathComponent("E/hermano.pdf")
    try escribir("hermano", hermano)
    try escribir("fuera", base.appendingPathComponent("D1/Fuera/f.txt"))
    try fm.createSymbolicLink(
      at: l.appendingPathComponent("E/E"),
      withDestinationURL: base.appendingPathComponent("D1/Fuera", isDirectory: true))
    for op in [Operacion.copiar(l), .mover(l)] {
      let r1d = Operaciones.ejecutar(op, sobre: [l.appendingPathComponent("E/E")], politica: .reemplazar)
      verificar(
        leer(hermano) == "hermano"
          && r1d.errores.first?.contains(tr("No se puede combinar ni reemplazar una carpeta con algo que está dentro de ella.")) == true,
        "V11-1: El rechazo también vale si el origen es un enlace simbólico dentro de la carpeta")
    }
    let m = base.appendingPathComponent("D1/M", isDirectory: true)
    let origenM = m.appendingPathComponent("A/Carpeta", isDirectory: true)
    try escribir("a", origenM.appendingPathComponent("a.txt"))
    try escribir("b", m.appendingPathComponent("B/Carpeta/b.txt"))
    var llamadas = 0
    let r1c = Operaciones.ejecutar(
      .mover(m.appendingPathComponent("B", isDirectory: true)), sobre: [origenM],
      politica: .reemplazar,
      cancelado: {
        llamadas += 1
        if llamadas == 2 { try? Data("tardío".utf8).write(to: origenM.appendingPathComponent("tardio.txt")) }
        return false
      })
    verificar(
      llamadas >= 2 && r1c.errores.isEmpty && textos(m) == ["a", "b", "tardío"],
      "V11-1: Lo que aparece en el origen durante una mezcla no se borra al terminar")

    // 2. Dos orígenes homónimos con «reemplazar» en una misma operación.
    let d2 = base.appendingPathComponent("D2", isDirectory: true)
    let destino2 = d2.appendingPathComponent("Destino", isDirectory: true)
    try escribir("viejo", destino2.appendingPathComponent("Informe.pdf"))
    try escribir("uno", d2.appendingPathComponent("Caso1/Informe.pdf"))
    try escribir("dos", d2.appendingPathComponent("Caso2/Informe.pdf"))
    _ = Operaciones.ejecutar(
      .mover(destino2),
      sobre: [d2.appendingPathComponent("Caso1/Informe.pdf"), d2.appendingPathComponent("Caso2/Informe.pdf")],
      politica: .reemplazar)
    verificar(
      textos(destino2) == ["dos", "uno"],
      "V11-2: Un segundo Informe.pdf no reemplaza al que la misma operación acaba de colocar")
    let destino2b = d2.appendingPathComponent("DestinoB", isDirectory: true)
    let nfc = "Resolución.pdf".precomposedStringWithCanonicalMapping
    let nfd = "RESOLUCIÓN.pdf".decomposedStringWithCanonicalMapping
    try escribir("vieja", destino2b.appendingPathComponent(nfc))
    try escribir("tres", d2.appendingPathComponent("Caso3").appendingPathComponent(nfc))
    try escribir("cuatro", d2.appendingPathComponent("Caso4").appendingPathComponent(nfd))
    _ = Operaciones.ejecutar(
      .mover(destino2b),
      sobre: [
        d2.appendingPathComponent("Caso3").appendingPathComponent(nfc),
        d2.appendingPathComponent("Caso4").appendingPathComponent(nfd),
      ],
      politica: .reemplazar)
    verificar(
      textos(destino2b) == ["cuatro", "tres"],
      "V11-2: La protección trata igual mayúsculas y las normalizaciones NFC y NFD")
    let destino2c = d2.appendingPathComponent("DestinoC", isDirectory: true)
    try escribir("be", destino2c.appendingPathComponent("Carpeta/b.txt"))
    try escribir("cinco", d2.appendingPathComponent("Caso5/Carpeta/a.txt"))
    try escribir("seis", d2.appendingPathComponent("Caso6/Carpeta/a.txt"))
    _ = Operaciones.ejecutar(
      .mover(destino2c),
      sobre: [
        d2.appendingPathComponent("Caso5/Carpeta", isDirectory: true),
        d2.appendingPathComponent("Caso6/Carpeta", isDirectory: true),
      ],
      politica: .reemplazar)
    verificar(
      textos(destino2c) == ["be", "cinco", "seis"],
      "V11-2: Una segunda carpeta homónima no se combina con la recién colocada")

    // 3. Tipos distintos dentro de una mezcla.
    let d3 = base.appendingPathComponent("D3", isDirectory: true)
    let a3 = d3.appendingPathComponent("A/Carpeta", isDirectory: true)
    let b3 = d3.appendingPathComponent("B/Carpeta", isDirectory: true)
    try escribir("dentro", a3.appendingPathComponent("X/x.txt"))
    try escribir("y-origen", a3.appendingPathComponent("Y"))
    try escribir("ok", a3.appendingPathComponent("ok.txt"))
    try escribir("archivo", b3.appendingPathComponent("X"))
    try escribir("zeta", b3.appendingPathComponent("Y/z.txt"))
    let r3 = Operaciones.ejecutar(
      .mover(d3.appendingPathComponent("B", isDirectory: true)), sobre: [a3], politica: .reemplazar)
    verificar(
      leer(b3.appendingPathComponent("X")) == "archivo"
        && leer(b3.appendingPathComponent("Y/z.txt")) == "zeta"
        && leer(a3.appendingPathComponent("X/x.txt")) == "dentro"
        && leer(a3.appendingPathComponent("Y")) == "y-origen"
        && leer(b3.appendingPathComponent("ok.txt")) == "ok"
        && r3.errores.count == 2,
      "V11-3: En una mezcla, archivo y carpeta homónimos quedan intactos, se informan y el resto se mezcla")

    // 4. Deshacer una creación sin Papelera (costura Papelera.simularSinPapelera).
    let d4 = base.appendingPathComponent("D4", isDirectory: true)
    try fm.createDirectory(at: d4, withIntermediateDirectories: true)
    Papelera.simularSinPapelera = true
    defer { Papelera.simularSinPapelera = false }
    let c4 = Operaciones.ejecutar(.crear(d4, "Nueva"), sobre: [])
    let escrito = d4.appendingPathComponent("Nueva/escrito.docx")
    try escribir("importante", escrito)
    let u4 = Operaciones.ejecutar(.deshacer(c4.cambios), sobre: [])
    verificar(
      leer(escrito) == "importante" && !u4.errores.isEmpty,
      "V11-4: Sin Papelera, deshacer una carpeta creada que ya tiene contenido falla y no borra nada")
    let a4 = Operaciones.ejecutar(.crearArchivo(d4, "Notas.txt"), sobre: [])
    let notas = d4.appendingPathComponent("Notas.txt")
    try escribir("texto", notas)
    let ua4 = Operaciones.ejecutar(.deshacer(a4.cambios), sobre: [])
    verificar(
      leer(notas) == "texto" && !ua4.errores.isEmpty,
      "V11-4: Sin Papelera, deshacer un archivo creado y luego editado falla y no lo borra")
    let v4 = Operaciones.ejecutar(.crear(d4, "Vacía"), sobre: [])
    let uv4 = Operaciones.ejecutar(.deshacer(v4.cambios), sobre: [])
    verificar(
      uv4.errores.isEmpty && !Operaciones.existeEnDisco(v4.destinos[0]),
      "V11-4: Sin Papelera, deshacer una carpeta creada que sigue vacía la elimina")
    // Con Papelera real: una imagen de disco montada aquí tiene su propia .Trashes, fuera de ~/.Trash.
    Papelera.simularSinPapelera = false
    func hdiutil(_ argumentos: [String]) -> Bool {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
      p.arguments = argumentos
      p.standardOutput = FileHandle.nullDevice
      guard (try? p.run()) != nil else { return false }
      p.waitUntilExit()
      return p.terminationStatus == 0
    }
    let imagen = d4.appendingPathComponent("V11.dmg")
    let vol = d4.appendingPathComponent("Volumen", isDirectory: true)
    try fm.createDirectory(at: vol, withIntermediateDirectories: true)
    let montada =
      hdiutil(["create", "-size", "8m", "-fs", "HFS+", "-volname", "PruebaV11", "-quiet", imagen.path])
      && hdiutil(["attach", imagen.path, "-nobrowse", "-mountpoint", vol.path, "-quiet"])
    defer { _ = hdiutil(["detach", vol.path, "-force", "-quiet"]) }
    verificar(montada, "V11-4: Imagen de disco montada dentro de la carpeta temporal")
    let s1 = vol.appendingPathComponent("s1.txt")
    let s2 = vol.appendingPathComponent("s2.txt")
    try escribir("uno", s1)
    try escribir("dos", s2)
    let g4 = Operaciones.ejecutar(.carpetaConSeleccion(vol, "Grupo"), sobre: [s1, s2])
    try escribir("bloqueo", s1)
    let ug4 = Operaciones.ejecutar(.deshacer(g4.cambios), sobre: [])
    let ok4 =
      g4.errores.isEmpty && !ug4.errores.isEmpty && leer(s1) == "bloqueo"
      && leer(vol.appendingPathComponent("Grupo/s1.txt")) == "uno"
    let desmontada = hdiutil(["detach", vol.path, "-quiet"])
    verificar(
      ok4, "V11-4: Deshacer «Nueva carpeta con la selección» se detiene si un elemento no puede volver")
    verificar(desmontada, "V11-4: Imagen de disco desmontada")
  }
}
