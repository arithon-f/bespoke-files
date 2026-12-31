// SPDX-License-Identifier: MIT
import AppKit
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Entrada de un ZIP o TAR armado byte a byte, para nombres y rutas que las herramientas no dejan crear.
private struct EntradaCruda {
  var nombre: [UInt8]
  var datos = Data()
  var modo: UInt32 = 0o100644
  var banderas: UInt16 = 0
  var tipo: Character = "0"
  var enlace = ""
  init(_ nombre: String, _ texto: String = "", modo: UInt32 = 0o100644, tipo: Character = "0", enlace: String = "") {
    self.nombre = Array(nombre.utf8)
    datos = Data(texto.utf8)
    self.modo = modo
    self.tipo = tipo
    self.enlace = enlace
  }
}

private func crc(_ d: Data) -> UInt32 {
  ~d.reduce(~UInt32(0)) { c, b in
    (0..<8).reduce(c ^ UInt32(b)) { x, _ in x & 1 == 1 ? (x >> 1) ^ 0xEDB8_8320 : x >> 1 }
  }
}

private func zipCrudo(_ entradas: [EntradaCruda], zip64: Bool = false) -> Data {
  func n(_ v: UInt32, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(v >> (8 * UInt32($0)) & 255) }) }
  var cuerpo = Data()
  var central = Data()
  for e in entradas {
    let comun =
      n(UInt32(e.banderas), 2) + n(0, 2) + n(0x5a21_0000, 4) + n(crc(e.datos), 4)
      + n(UInt32(e.datos.count), 4) + n(UInt32(e.datos.count), 4) + n(UInt32(e.nombre.count), 2) + n(0, 2)
    central +=
      n(0x0201_4b50, 4) + n(0x0314, 2) + n(20, 2) + comun + n(0, 6) + n(e.modo << 16, 4)
      + n(UInt32(cuerpo.count), 4) + Data(e.nombre)
    cuerpo += n(0x0403_4b50, 4) + n(20, 2) + comun + Data(e.nombre) + e.datos
  }
  let total = UInt32(entradas.count)
  if zip64 {
    // Como en los archivos de más de 4 GB: el final corto solo dice «mira el otro registro».
    let campos: [(UInt32, Int)] = [
      (0x0606_4b50, 4), (44, 4), (0, 4), (45, 2), (45, 2), (0, 4), (0, 4), (total, 4), (0, 4), (total, 4),
      (0, 4), (UInt32(central.count), 4), (0, 4), (UInt32(cuerpo.count), 4), (0, 4),
      (0x0706_4b50, 4), (0, 4), (UInt32(cuerpo.count + central.count), 4), (0, 4), (1, 4),
      (0x0605_4b50, 4), (0, 4), (0xffff, 2), (0xffff, 2), (.max, 4), (.max, 4), (0, 2),
    ]
    return campos.reduce(cuerpo + central) { $0 + n($1.0, $1.1) }
  }
  return cuerpo + central + n(0x0605_4b50, 4) + n(0, 4) + n(total, 2) + n(total, 2)
    + n(UInt32(central.count), 4) + n(UInt32(cuerpo.count), 4) + n(0, 2)
}

private func tarCrudo(_ entradas: [EntradaCruda]) -> Data {
  var r = Data()
  for e in entradas {
    var h = Data(count: 512)
    func poner(_ s: String, _ en: Int) { h.replaceSubrange(en..<en + s.utf8.count, with: Data(s.utf8)) }
    h.replaceSubrange(0..<e.nombre.count, with: Data(e.nombre))
    poner(String(format: "%07o", e.modo & 0o7777), 100)
    poner("0000000", 108)
    poner("0000000", 116)
    poner(String(format: "%011o", e.datos.count), 124)
    poner("00000000000", 136)
    poner("        ", 148)
    poner(String(e.tipo), 156)
    poner(e.enlace, 157)
    poner("ustar", 257)
    poner("00", 263)
    poner(String(format: "%06o", h.reduce(0) { $0 + Int($1) }), 148)
    h[154] = 0
    r += h + e.datos + Data(count: (512 - e.datos.count % 512) % 512)
  }
  return r + Data(count: 1024)
}

extension Pruebas {
  static func probarVersion17Acciones() throws {
    // Se informan todos los fallos y no solo el primero.
    var fallos = 0
    func comprobar(_ ok: Bool, _ texto: String) {
      if !ok { fallos += 1 }
      print((ok ? "OK · " : "FALLÓ · ") + texto)
    }
    let base = raiz.appendingPathComponent("v17-acciones", isDirectory: true)
    func carpeta(_ nombre: String) throws -> URL {
      let u = base.appendingPathComponent(nombre, isDirectory: true)
      try fm.createDirectory(at: u, withIntermediateDirectories: true)
      return u
    }
    func correr(_ programa: String, _ args: [String], en: URL) -> Int32 {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: programa)
      p.arguments = args
      p.currentDirectoryURL = en
      p.standardError = FileHandle.nullDevice
      try? p.run()
      p.waitUntilExit()
      return p.terminationStatus
    }
    func extraer(_ u: URL) -> Resultado { Operaciones.ejecutar(.accion(.descomprimir), sobre: [u]) }
    /// Extrae y comprueba que falló sin dejar nada nuevo en la carpeta ni tocar el archivo.
    func rechaza(_ u: URL) -> Bool {
      let antes = dxArbol(u.deletingLastPathComponent())
      let r = extraer(u)
      return r.errores.count == 1 && r.destinos.isEmpty && r.cambios.isEmpty
        && dxArbol(u.deletingLastPathComponent()) == antes
    }
    try probarExtraccion17(comprobar, carpeta, correr, extraer, rechaza)
    try probarCompresion17(comprobar, carpeta, correr, extraer)
    try probarImagenes17(comprobar, carpeta)
    probarRenombre17(comprobar)
    verificar(fallos == 0, "Acciones y renombrado masivo de la 1.6")
  }

  private static func probarExtraccion17(
    _ comprobar: (Bool, String) -> Void, _ carpeta: (String) throws -> URL,
    _ correr: (String, [String], URL) -> Int32, _ extraer: (URL) -> Resultado, _ rechaza: (URL) -> Bool
  ) throws {
    let tar = "/usr/bin/tar"
    // M9: todos los formatos, ida y vuelta, y el mismo archivo dañado.
    let formatos = try carpeta("formatos")
    var semilla: UInt64 = 7
    let ruido = Data((0..<300_000).map { _ in
      semilla = semilla &* 6_364_136_223_846_793_005 &+ 1
      return UInt8(truncatingIfNeeded: semilla >> 40)
    })
    let causa = formatos.appendingPathComponent("Causa ñandú", isDirectory: true)
    try dxEscribir(causa.appendingPathComponent("Resolución.txt"), "resolución")
    try ruido.write(to: causa.appendingPathComponent("foto.bin"))
    for f in FormatoArchivo.allCases {
      let sitio = try carpeta("formatos/" + f.rawValue)
      let r = Operaciones.ejecutar(.accion(.comprimirFormato(f)), sobre: [causa])
      guard let hecho = r.destinos.first else {
        comprobar(false, "Comprimir \(f.rawValue) · \(r.errores)")
        continue
      }
      let u = sitio.appendingPathComponent(hecho.lastPathComponent)
      try fm.moveItem(at: hecho, to: u)
      let ida = extraer(u)
      comprobar(
        ida.errores.isEmpty && ida.destinos.first?.lastPathComponent == "Causa ñandú"
          && dxArbol(ida.destinos.first ?? sitio) == dxArbol(causa),
        "Comprimir y extraer \(f.rawValue) devuelve lo mismo · \(ida.errores)")
      // Un TAR sin comprimir no lleva suma del contenido: ahí se prueba cortado.
      var malo = try Data(contentsOf: u)
      if f == .tar { malo = malo.prefix(malo.count / 2) } else { malo[malo.count / 2] ^= 1 }
      let danado = try carpeta("formatos/" + f.rawValue + "-dañado").appendingPathComponent(
        "dañado" + f.extensionArchivo)
      try malo.write(to: danado)
      comprobar(rechaza(danado), "MD-7: un \(f.rawValue) dañado se informa y no deja nada")
    }
    // La suma va al final: se comprueba aunque sobre relleno después del último elemento.
    let gz = try carpeta("relleno").appendingPathComponent("relleno.tar.gz")
    let plano = gz.deletingPathExtension()
    try (tarCrudo([EntradaCruda("a.txt", "a")]) + Data(count: 409_600)).write(to: plano)
    _ = correr("/usr/bin/gzip", ["-n", plano.path], base17)
    comprobar(extraer(gz).errores.isEmpty, "Un TAR.GZ con relleno al final se extrae")
    var cola = try Data(contentsOf: gz)
    cola[cola.count - 6] ^= 1
    let gzMalo = try carpeta("relleno-dañado").appendingPathComponent("relleno.tar.gz")
    try cola.write(to: gzMalo)
    comprobar(rechaza(gzMalo), "MD-7: la suma de un TAR.GZ se comprueba hasta el final")

    // Extraer nunca escribe fuera de la carpeta de extracción ni a través de un enlace.
    let malos = try carpeta("maliciosos")
    let victima = try carpeta("maliciosos/victima")
    let secreto = victima.appendingPathComponent("secreto.txt")
    try dxEscribir(secreto, "intacto")
    let absoluta = victima.appendingPathComponent("absoluta.txt").path
    let enlace = EntradaCruda("lnk", victima.path, modo: 0o120777)
    // La ruta absoluta no cabe en los 100 bytes de un encabezado TAR: ese caso usa una corta.
    let corta = "/tmp/" + raiz.lastPathComponent + "-absoluta.txt"
    let casos: [(String, Data)] = [
      ("sube.zip", zipCrudo([EntradaCruda("ok.txt", "ok"), EntradaCruda("../../victima/sube.txt", "malo")])),
      ("absoluta.zip", zipCrudo([EntradaCruda("ok.txt", "ok"), EntradaCruda(absoluta, "malo")])),
      ("enlace.zip", zipCrudo([enlace, EntradaCruda("lnk/secreto.txt", "malo")])),
      ("sube.tar", tarCrudo([EntradaCruda("ok.txt", "ok"), EntradaCruda("../../victima/sube.txt", "malo")])),
      ("absoluta.tar", tarCrudo([EntradaCruda("ok.txt", "ok"), EntradaCruda(corta, "malo")])),
      ("enlace.tar", tarCrudo([
        EntradaCruda("lnk", tipo: "2", enlace: "../../victima"), EntradaCruda("lnk/secreto.txt", "malo"),
      ])),
      ("duro.tar", tarCrudo([
        EntradaCruda("h", tipo: "1", enlace: "../../victima/secreto.txt"), EntradaCruda("h", "malo"),
      ])),
      ("duro-enlace.tar", tarCrudo([
        EntradaCruda("lnk", tipo: "2", enlace: "../../victima"),
        EntradaCruda("h", tipo: "1", enlace: "lnk/secreto.txt"), EntradaCruda("h", "malo"),
      ])),
    ]
    let victimaAntes = dxArbol(victima)
    for (nombre, datos) in casos {
      let u = try carpeta("maliciosos/caso-" + nombre).appendingPathComponent(nombre)
      try datos.write(to: u)
      // Con cuarentena se recorre lo extraído para marcarlo: tampoco debe seguir los enlaces.
      let valor = Array("0081;5f000000;Prueba;".utf8)
      _ = setxattr(u.path, "com.apple.quarantine", valor, valor.count, 0, 0)
      _ = extraer(u)
      let fuera = Set(try fm.contentsOfDirectory(atPath: malos.path)).subtracting(["victima"])
      comprobar(
        dxArbol(victima) == victimaAntes && fuera.allSatisfy { $0.hasPrefix("caso-") }
          && getxattr(secreto.path, "com.apple.quarantine", nil, 0, 0, 0) < 0
          && !fm.fileExists(atPath: corta),
        "Extraer \(nombre) no escribe fuera de su carpeta")
    }

    // MD-8: nombres de Windows (CP850, sin la marca de UTF-8).
    let windows = try carpeta("windows").appendingPathComponent("windows.zip")
    let cp850 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatin1.rawValue))
    func oem(_ s: String) throws -> EntradaCruda {
      var e = EntradaCruda("", s)
      e.nombre = Array(s.data(using: String.Encoding(rawValue: cp850))!)
      return e
    }
    try zipCrudo([oem("Resolución N° 5.pdf"), oem("Año 2026/Demanda ñandú.docx")]).write(to: windows)
    let rWin = extraer(windows)
    let dWin = rWin.destinos.first ?? windows
    comprobar(
      dxTexto(dWin.appendingPathComponent("Resolución N° 5.pdf")) == "Resolución N° 5.pdf"
        && dxTexto(dWin.appendingPathComponent("Año 2026/Demanda ñandú.docx")) != nil,
      "MD-8: los nombres con tilde de un ZIP de Windows se leen bien · \(rWin.errores) \(dxNombres(dWin))")
    var marcado = EntradaCruda("Año.txt", "utf8")
    marcado.banderas = 0x800
    let utf8 = try carpeta("windows/utf8").appendingPathComponent("utf8.zip")
    try zipCrudo([marcado, EntradaCruda("Ñuble.txt", "sin marca")]).write(to: utf8)
    let dUtf = extraer(utf8).destinos.first ?? utf8
    comprobar(
      dxTexto(dUtf.appendingPathComponent("Año.txt")) == "utf8"
        && dxTexto(dUtf.appendingPathComponent("Ñuble.txt")) == "sin marca",
      "MD-8: los nombres en UTF-8, con marca o sin ella, no cambian")

    let grande = try carpeta("windows/zip64").appendingPathComponent("grande.zip")
    try zipCrudo([oem("Año.txt"), oem("b.txt")], zip64: true).write(to: grande)
    let rG = extraer(grande)
    comprobar(
      dxTexto((rG.destinos.first ?? grande).appendingPathComponent("Año.txt")) == "Año.txt",
      "MD-8: también con el índice ZIP64 de los archivos muy grandes · \(rG.errores)")

    // MD-9: la cuarentena del archivo descargado llega a todo lo extraído.
    for (ext, args) in [("tar.gz", ["-czf"]), ("zip", [])] {
      let q = try carpeta("cuarentena-" + ext)
      let app = q.appendingPathComponent("Fuente/P.app", isDirectory: true)
      try dxEscribir(app.appendingPathComponent("Contents/MacOS/run"), "#!/bin/sh")
      try dxEscribir(q.appendingPathComponent("Fuente/leeme.txt"), "l")
      try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.appendingPathComponent("Contents/MacOS/run").path)
      try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: q.appendingPathComponent("Fuente/leeme.txt").path)
      let u = q.appendingPathComponent("bajado." + ext)
      if args.isEmpty { dxZip(["-c", "-k", "Fuente", u.path], en: q) } else {
        _ = correr(tar, args + [u.path, "-C", q.appendingPathComponent("Fuente").path, "P.app", "leeme.txt"], q)
      }
      let valor = Array("0083;5f000000;Safari;".utf8)
      setxattr(u.path, "com.apple.quarantine", valor, valor.count, 0, 0)
      let r = extraer(u)
      let d = r.destinos.first ?? q
      let marcas = ["P.app", "P.app/Contents/MacOS", "P.app/Contents/MacOS/run", "leeme.txt"].map {
        getxattr(d.appendingPathComponent($0).path, "com.apple.quarantine", nil, 0, 0, 0) > 0
      }
      let modo = try fm.attributesOfItem(atPath: d.appendingPathComponent("leeme.txt").path)[.posixPermissions] as? Int
      comprobar(
        r.errores.isEmpty && marcas.allSatisfy { $0 } && modo == 0o444,
        "MD-9: lo extraído de un .\(ext) descargado conserva la cuarentena · \(marcas) \(r.errores)")
    }

    // MD-14: la única carpeta del archivo es de solo lectura.
    let soloLectura = [
      EntradaCruda("mod/", modo: 0o040555, tipo: "5"), EntradaCruda("mod/a.txt", "a", modo: 0o100444),
    ]
    for (nombre, datos) in [("ro.zip", zipCrudo(soloLectura)), ("ro.tar", tarCrudo(soloLectura))] {
      let u = try carpeta("solo-lectura-" + nombre).appendingPathComponent(nombre)
      try datos.write(to: u)
      let r = extraer(u)
      let d = u.deletingLastPathComponent().appendingPathComponent("mod")
      let modo = (try? fm.attributesOfItem(atPath: d.path))?[.posixPermissions] as? Int
      comprobar(
        r.errores.isEmpty && dxTexto(d.appendingPathComponent("a.txt")) == "a" && modo == 0o555,
        "MD-14: \(nombre) con su carpeta de solo lectura se extrae y conserva sus permisos · \(r.errores)")
      chmod(d.path, 0o755)
    }

    // MD-16c: con contraseña, el mensaje lo dice.
    let clave = try carpeta("clave")
    try dxEscribir(clave.appendingPathComponent("a.txt"), "a")
    _ = correr("/usr/bin/zip", ["-q", "-P", "clave", "clave.zip", "a.txt"], clave)
    let conClave = clave.appendingPathComponent("clave.zip")
    comprobar(
      extraer(conClave).errores.first?.contains("contraseña") == true && rechaza(conClave),
      "MD-16c: un ZIP con contraseña lo dice")

    // MD-16e: nombres que solo difieren en mayúsculas; el disco del Mac no los distingue.
    let iguales = [
      EntradaCruda("Caso/", modo: 0o040755, tipo: "5"), EntradaCruda("Caso/Ñandú [1].txt", "UNO"),
      EntradaCruda("Caso/ñandú [1].txt", "DOS"), EntradaCruda("Caso/otro.txt", "otro"),
    ]
    for (nombre, datos) in [("iguales.zip", zipCrudo(iguales)), ("iguales.tar", tarCrudo(iguales))] {
      let u = try carpeta("iguales-" + nombre).appendingPathComponent(nombre)
      try datos.write(to: u)
      let r = extraer(u)
      let d = u.deletingLastPathComponent().appendingPathComponent("Caso")
      let textos = Set(dxNombres(d).compactMap { dxTexto(d.appendingPathComponent($0)) })
      comprobar(
        r.errores.isEmpty && dxNombres(d).count == 3 && textos == ["UNO", "DOS", "otro"],
        "MD-16e: \(nombre) conserva los dos nombres que solo difieren en mayúsculas · \(dxNombres(d)) \(r.errores)")
    }

    // Cancelar a mitad de camino no deja nada.
    let cancelable = formatos.appendingPathComponent("zip/Causa ñandú.zip")
    let antes = dxArbol(cancelable.deletingLastPathComponent())
    let cancelada = AccionArchivo.descomprimir.ejecutar([cancelable], cancelado: { true })
    comprobar(
      cancelada.destinos.isEmpty && cancelada.cambios.isEmpty
        && dxArbol(cancelable.deletingLastPathComponent()) == antes,
      "Cancelar una extracción no deja nada")
    // Cancelar justo cuando el resultado apareció: ya está hecho, así que cuenta y se puede deshacer.
    for (accion, caso) in [(AccionArchivo.comprimir, "comprimir"), (.descomprimir, "extraer"), (.alias, "crear un alias")] {
      let sitio = raiz.appendingPathComponent("v17-al-terminar-" + caso, isDirectory: true)
      try fm.createDirectory(at: sitio, withIntermediateDirectories: true)
      let previo = sitio.appendingPathComponent(cancelable.lastPathComponent)
      try fm.copyItem(at: cancelable, to: previo)
      let r = accion.ejecutar([previo, previo], cancelado: { dxNombres(sitio).count > 1 })
      verificar(
        r.errores.isEmpty && r.completados.first == previo && r.cambios.count == 1
          && r.destinos.count == 1 && dxNombres(sitio).count == 2,
        "Cancelar al terminar de \(caso) cuenta lo que quedó hecho")
    }
  }

  private static var base17: URL { raiz.appendingPathComponent("v17-acciones", isDirectory: true) }

  private static func probarCompresion17(
    _ comprobar: (Bool, String) -> Void, _ carpeta: (String) throws -> URL,
    _ correr: (String, [String], URL) -> Int32, _ extraer: (URL) -> Resultado
  ) throws {
    // MD-15: nombres que tar tomaría por opciones.
    for f in FormatoArchivo.allCases {
      let d = try carpeta("guion-" + f.rawValue)
      let us = ["-v", "-notas.txt", "@lista.txt", "ok.txt"].map { d.appendingPathComponent($0) }
      for u in us { try dxEscribir(u, u.lastPathComponent) }
      let r = Operaciones.ejecutar(.accion(.comprimirFormato(f)), sobre: us)
      let dentro = r.destinos.first.map { extraer($0) }?.destinos.first ?? d
      comprobar(
        r.errores.isEmpty && dentro != d && us.allSatisfy { dxTexto(dentro.appendingPathComponent($0.lastPathComponent)) == $0.lastPathComponent },
        "MD-15: \(f.rawValue) con nombres que empiezan con guion o arroba · \(r.errores)")
    }

    // MD-11: lo que no se puede leer se informa, también con varios elementos.
    let d = try carpeta("ilegible")
    let caso = d.appendingPathComponent("Caso", isDirectory: true)
    let reservado = caso.appendingPathComponent("Reservado", isDirectory: true)
    try dxEscribir(reservado.appendingPathComponent("contrato.pdf"), "contrato")
    let otro = d.appendingPathComponent("otro.txt")
    try dxEscribir(otro, "otro")
    chmod(reservado.path, 0)
    let rI = Operaciones.ejecutar(.accion(.comprimir), sobre: [caso, otro])
    comprobar(
      rI.errores.count == 1 && rI.destinos.isEmpty && dxNombres(d) == ["Caso", "otro.txt"],
      "MD-11: comprimir varios con una carpeta ilegible falla sin dejar un ZIP incompleto · \(rI.errores)")
    chmod(reservado.path, 0o755)
    let contrato = reservado.appendingPathComponent("contrato.pdf")
    dxPonerXattr(contrato, "etiqueta")
    dxPonerXattr(otro, "recurso")
    // Los dos modos de escribir una tilde en disco: Finder y las copias desde Windows difieren.
    let tildes = ["\u{f3}.txt", "o\u{301}2.txt"]
    for n in tildes {
      close(open(caso.path + "/" + n, O_CREAT | O_WRONLY, 0o644))
      setxattr(caso.path + "/" + n, "com.arithon.prueba", "t", 1, 0, 0)
    }
    let rA = Operaciones.ejecutar(.accion(.comprimir), sobre: [caso, otro])
    let dA = rA.destinos.first.map { extraer($0) }?.destinos.first ?? d
    comprobar(
      rA.errores.isEmpty && dA != d && dxNombres(dA) == ["Caso", "otro.txt"]
        && dxXattr(dA.appendingPathComponent("otro.txt")) == "recurso"
        && dxXattr(dA.appendingPathComponent("Caso/Reservado/contrato.pdf")) == "etiqueta"
        && tildes.allSatisfy { dxXattr(dA.appendingPathComponent("Caso/" + $0)) == "t" },
      "MD-11: un ZIP de varios elementos conserva los atributos de cada archivo · \(rA.errores) \(dxNombres(dA))")

    // MD-8 en el otro sentido: los nombres con tilde llevan la marca de UTF-8.
    let t = try carpeta("tildes")
    let tilde = t.appendingPathComponent("Resolución.txt")
    let simple = t.appendingPathComponent("simple.txt")
    try dxEscribir(tilde, "r")
    try dxEscribir(simple, "s")
    for us in [[tilde], [tilde, simple]] {
      let z = Operaciones.ejecutar(.accion(.comprimir), sobre: us).destinos.first
      let datos = try z.map { try Data(contentsOf: $0) } ?? Data()
      var marcas = 0
      for (firma, en) in [([0x50, 0x4b, 3, 4], 6), ([0x50, 0x4b, 1, 2], 8)] as [([UInt8], Int)] {
        var desde = datos.startIndex
        while let r = datos.range(of: Data(firma), in: desde..<datos.endIndex) {
          let largo = Int(datos[r.lowerBound + en + 20]) + Int(datos[r.lowerBound + en + 21]) << 8
          let inicio = r.lowerBound + (en == 6 ? 30 : 46)
          let nombre = datos[inicio..<inicio + largo]
          if String(decoding: nombre, as: UTF8.self) == "Resolución.txt", datos[r.lowerBound + en + 1] & 8 != 0 { marcas += 1 }
          desde = r.upperBound
        }
      }
      comprobar(marcas == 2, "MD-8: el ZIP de \(us.count) marca sus nombres con tilde como UTF-8")
      let vuelta = z.map { extraer($0) }
      comprobar(vuelta?.errores.isEmpty == true, "Y se vuelve a extraer · \(vuelta?.errores ?? [])")
    }

    // MD-16d: un enlace se guarda como enlace, solo o acompañado.
    let e = try carpeta("enlaces")
    try dxEscribir(e.appendingPathComponent("Destino/a.txt"), "a")
    let enlace = e.appendingPathComponent("Enlace")
    try fm.createSymbolicLink(atPath: enlace.path, withDestinationPath: "Destino")
    let rE = Operaciones.ejecutar(.accion(.comprimir), sobre: [enlace])
    let dE = rE.destinos.first.map { extraer($0) }?.destinos.first
    comprobar(
      dE != nil && dE?.lastPathComponent == "Enlace 2"
        && (try? fm.destinationOfSymbolicLink(atPath: dE!.path)) == "Destino",
      "MD-16d: comprimir un enlace solo guarda el enlace · \(rE.errores) \(dE?.lastPathComponent ?? "-")")

    // UX-18: resultados de carpetas distintas, en la carpeta que muestra la ventana y con sus rutas.
    let v = try carpeta("varias")
    let uno = v.appendingPathComponent("A/x.txt")
    let dos = v.appendingPathComponent("B/C/x.txt")
    try dxEscribir(uno, "uno")
    try dxEscribir(dos, "dos")
    dxPonerXattr(dos, "etiqueta")
    for f in FormatoArchivo.allCases {
      let r = Operaciones.ejecutar(.accion(.comprimirFormato(f, en: v)), sobre: [uno, dos])
      let x = r.destinos.first.map { extraer($0) }?.destinos.first ?? v
      comprobar(
        r.errores.isEmpty && r.destinos.first?.deletingLastPathComponent().clave == v.clave && x != v
          && dxTexto(x.appendingPathComponent("A/x.txt")) == "uno"
          && dxTexto(x.appendingPathComponent("B/C/x.txt")) == "dos"
          && dxXattr(x.appendingPathComponent("B/C/x.txt")) == "etiqueta",
        "UX-18: comprimir en \(f.rawValue) elementos de carpetas distintas · \(r.errores)")
    }
    let mismos = Operaciones.ejecutar(.accion(.comprimirFormato(.zip, en: v)), sobre: [dos])
    comprobar(
      mismos.destinos.first?.deletingLastPathComponent().lastPathComponent == "C"
        && AccionArchivo.puedeComprimir([uno, dos], en: v)
        && !AccionArchivo.puedeComprimir([uno, dos], en: v.appendingPathComponent("A"))
        && AccionArchivo.puedeComprimir([uno], en: v.appendingPathComponent("B")),
      "UX-18: fuera de la ventana no se ofrece, y uno solo se guarda junto a su original")
    for f in [FormatoArchivo.zip, .tarGz] {
      let r = Operaciones.ejecutar(
        .accion(.comprimirFormato(f, en: v)), sobre: [v.appendingPathComponent("B", isDirectory: true), dos])
      let x = r.destinos.first.map { extraer($0) }?.destinos.first ?? v
      comprobar(
        r.errores.isEmpty && x.lastPathComponent.hasPrefix("B ") && dxTexto(x.appendingPathComponent("C/x.txt")) == "dos",
        "UX-18: una carpeta y algo que está dentro de ella, en \(f.rawValue) · \(r.errores) \(x.lastPathComponent)")
    }
    let nav = Navegador(v, prefs: prefs)
    func ofrece(_ us: [URL]) -> Bool {
      nav.menuSeleccion(us, carpeta: nil, enPapelera: false).items.contains { $0.title == tr("Comprimir como") }
    }
    comprobar(
      ofrece([uno, dos]) && ofrece([contrato]) && !ofrece([uno, contrato]),
      "UX-18: el menú ofrece comprimir solo lo que se puede")
    nav.detener()
  }

  private static func probarImagenes17(
    _ comprobar: (Bool, String) -> Void, _ carpeta: (String) throws -> URL
  ) throws {
    let d = try carpeta("imagenes")
    func imagen(_ ancho: Int, _ alto: Int, _ gris: CGFloat) -> CGImage {
      let c = CGContext(
        data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      c.setFillColor(gray: gris, alpha: 1)
      c.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
      return c.makeImage()!
    }
    func escribir(_ nombre: String, _ tipo: UTType, _ imagenes: [CGImage], _ props: [CFString: Any]) -> URL {
      let u = d.appendingPathComponent(nombre)
      let dest = CGImageDestinationCreateWithURL(u as CFURL, tipo.identifier as CFString, imagenes.count, nil)!
      for i in imagenes { CGImageDestinationAddImage(dest, i, props as CFDictionary) }
      CGImageDestinationFinalize(dest)
      return u
    }
    func propiedades(_ u: URL?) -> [CFString: Any] {
      guard let u, let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return [:] }
      return CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] ?? [:]
    }
    let dpi: [CFString: Any] = [kCGImagePropertyDPIWidth: 100, kCGImagePropertyDPIHeight: 100]
    // MD-3: un TIFF escaneado de tres páginas.
    let tif = escribir("Escaneo.tiff", .tiff, [imagen(850, 1100, 0.2), imagen(850, 1100, 0.5), imagen(1100, 850, 0.9)], dpi)
    let original = try Data(contentsOf: tif)
    let pdf = try AccionArchivo.hacerPDF([tif], en: d, girar: false)
    let hojas = PDFDocument(url: pdf)
    let tamanos = (0..<(hojas?.pageCount ?? 0)).map { hojas!.page(at: $0)!.bounds(for: .mediaBox).size }
    func gris(_ i: Int) -> CGFloat {
      guard let p = hojas?.page(at: i) else { return -1 }
      let t = NSBitmapImageRep(data: p.thumbnail(of: NSSize(width: 60, height: 60), for: .mediaBox).tiffRepresentation!)!
      return t.colorAt(x: t.pixelsWide / 2, y: t.pixelsHigh / 2)?.usingColorSpace(.sRGB)?.redComponent ?? -1
    }
    comprobar(
      tamanos == [CGSize(width: 612, height: 792), CGSize(width: 612, height: 792), CGSize(width: 792, height: 612)],
      "MD-3: crear un PDF conserva todas las páginas del TIFF y su tamaño · \(tamanos)")
    comprobar(
      abs(gris(0) - 0.2) < 0.1 && abs(gris(1) - 0.5) < 0.1 && abs(gris(2) - 0.9) < 0.1,
      "MD-3: cada página lleva su propia imagen, en orden · \(gris(0)) \(gris(1)) \(gris(2))")
    let combinado = try AccionArchivo.hacerPDF([pdf, tif], en: d, girar: false)
    comprobar(PDFDocument(url: combinado)?.pageCount == 6, "MD-3: combinar un PDF y un TIFF no pierde páginas")
    for a in [AccionArchivo.png, .jpeg, .girar] {
      let antes = dxNombres(d)
      let r = Operaciones.ejecutar(.accion(a), sobre: [tif])
      comprobar(
        r.errores.count == 1 && r.errores[0].contains("3") && dxNombres(d) == antes && (try? Data(contentsOf: tif)) == original,
        "MD-3: \(a) no convierte un TIFF de varias páginas en una sola imagen · \(r.errores)")
    }

    // MD-13: fecha, ubicación y resolución.
    let foto = escribir(
      "Foto.jpg", .jpeg, [imagen(800, 400, 0.4)],
      [
        kCGImagePropertyOrientation: 6, kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300,
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00"],
        kCGImagePropertyGPSDictionary: [
          kCGImagePropertyGPSLatitude: 33.4, kCGImagePropertyGPSLatitudeRef: "S",
          kCGImagePropertyGPSLongitude: 70.6, kCGImagePropertyGPSLongitudeRef: "W",
        ],
      ])
    let fotoAntes = try Data(contentsOf: foto)
    for (a, medida) in [(AccionArchivo.png, [400, 800]), (.jpeg, [400, 800]), (.girar, [800, 400])] {
      let r = Operaciones.ejecutar(.accion(a), sobre: [foto])
      let p = propiedades(r.destinos.first)
      let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
      let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
      comprobar(
        r.errores.isEmpty && exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:05:01 10:00:00"
          && abs((gps[kCGImagePropertyGPSLatitude] as? Double ?? 0) - 33.4) < 0.001
          && abs((p[kCGImagePropertyDPIWidth] as? Double ?? 0) - 300) < 1
          && (p[kCGImagePropertyOrientation] as? Int ?? 1) == 1
          && [p[kCGImagePropertyPixelWidth] as? Int, p[kCGImagePropertyPixelHeight] as? Int] == medida
          && exif[kCGImagePropertyExifPixelXDimension] as? Int ?? medida[0] == medida[0],
        "MD-13: \(a) conserva fecha, ubicación y resolución, sin girar dos veces · \(r.errores) \(p)")
    }
    let distinta = escribir(
      "Fax.png", .png, [imagen(400, 200, 0.4)], [kCGImagePropertyDPIWidth: 200, kCGImagePropertyDPIHeight: 100])
    let pG = propiedades(Operaciones.ejecutar(.accion(.girar), sobre: [distinta]).destinos.first)
    comprobar(
      abs((pG[kCGImagePropertyDPIWidth] as? Double ?? 0) - 100) < 1
        && abs((pG[kCGImagePropertyDPIHeight] as? Double ?? 0) - 200) < 1,
      "MD-13: al girar, la resolución horizontal y la vertical se intercambian")
    comprobar(try Data(contentsOf: foto) == fotoAntes, "La foto original no cambia")

    // MD-12: marcadores, enlaces internos y propiedades del PDF.
    let doc = PDFDocument()
    for i in 0..<3 {
      doc.insert(PDFPage(image: NSImage(cgImage: imagen(200, 300, CGFloat(i) / 3), size: NSSize(width: 200, height: 300)))!, at: i)
    }
    let raizMarcas = PDFOutline()
    let marca = PDFOutline()
    marca.label = "Cláusula tercera"
    marca.destination = PDFDestination(page: doc.page(at: 2)!, at: NSPoint(x: 0, y: 250))
    let hija = PDFOutline()
    hija.label = "Letra a)"
    hija.destination = PDFDestination(page: doc.page(at: 1)!, at: NSPoint(x: 0, y: 200))
    marca.insertChild(hija, at: 0)
    raizMarcas.insertChild(marca, at: 0)
    doc.outlineRoot = raizMarcas
    doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Contrato"]
    let interno = PDFAnnotation(bounds: NSRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
    interno.destination = PDFDestination(page: doc.page(at: 2)!, at: NSPoint(x: 5, y: 100))
    doc.page(at: 0)!.addAnnotation(interno)
    let web = PDFAnnotation(bounds: NSRect(x: 10, y: 50, width: 50, height: 20), forType: .link, withProperties: nil)
    web.url = URL(string: "https://example.com/")
    doc.page(at: 0)!.addAnnotation(web)
    let contrato = d.appendingPathComponent("Contrato.pdf")
    doc.write(to: contrato)
    let contratoAntes = try Data(contentsOf: contrato)
    func resumen(_ u: URL?) -> String {
      guard let u, let p = PDFDocument(url: u) else { return "-" }
      func indice(_ x: PDFDestination?) -> Int { x?.page.map { p.index(for: $0) } ?? -1 }
      func marcas(_ o: PDFOutline?) -> String {
        guard let o else { return "" }
        return (0..<o.numberOfChildren).map { i in
          let h = o.child(at: i)!
          return "\(h.label ?? "")→\(indice(h.destination))[\(marcas(h))]"
        }.joined(separator: ",")
      }
      let enlaces = (0..<p.pageCount).flatMap { i in
        p.page(at: i)!.annotations.map { "\(i)→" + ($0.url?.host ?? String(indice($0.destination))) }.sorted()
      }
      return "\(p.pageCount) \(p.documentAttributes?[PDFDocumentAttribute.titleAttribute] ?? "-") "
        + marcas(p.outlineRoot) + " " + enlaces.joined(separator: ",") + " \(p.page(at: 0)!.rotation)"
    }
    let girado = Operaciones.ejecutar(.accion(.girar), sobre: [contrato])
    comprobar(
      resumen(girado.destinos.first) == "3 Contrato Cláusula tercera→2[Letra a)→1[]] 0→2,0→example.com 270",
      "MD-12: girar conserva marcadores, enlaces y propiedades · \(resumen(girado.destinos.first))")
    let portada = escribir("Portada.png", .png, [imagen(200, 300, 0.9)], [:])
    let unido = Operaciones.ejecutar(.accion(.pdf), sobre: [portada, contrato, contrato])
    comprobar(
      resumen(unido.destinos.first)
        == "7 - Cláusula tercera→3[Letra a)→2[]],Cláusula tercera→6[Letra a)→5[]] 1→3,1→example.com,4→6,4→example.com 0",
      "MD-12: combinar reconstruye marcadores y enlaces de cada documento · \(resumen(unido.destinos.first))")
    comprobar(try Data(contentsOf: contrato) == contratoAntes, "El PDF original no cambia")

    let protegido = d.appendingPathComponent("Protegido.pdf")
    doc.write(to: protegido, withOptions: [.ownerPasswordOption: "clave"])
    let rO = Operaciones.ejecutar(.accion(.girar), sobre: [protegido])
    comprobar(
      rO.errores.isEmpty && resumen(rO.destinos.first).hasSuffix(" 270"),
      "MD-12: girar un PDF con contraseña solo de propietario · \(rO.errores) \(resumen(rO.destinos.first))")
    let acostado = escribir("Acostado.tiff", .tiff, [imagen(200, 100, 0.2)], [kCGImagePropertyOrientation: 6])
    let acostados = escribir(
      "Acostados.tiff", .tiff, [imagen(200, 100, 0.2), imagen(200, 100, 0.8)], [kCGImagePropertyOrientation: 6])
    func hoja(_ u: URL, _ i: Int) throws -> CGSize? {
      PDFDocument(url: try AccionArchivo.hacerPDF([u], en: d, girar: false))?.page(at: i)?.bounds(for: .mediaBox).size
    }
    let (h1, h2, h3) = (try hoja(acostado, 0), try hoja(acostados, 0), try hoja(acostados, 1))
    comprobar(
      h1 == CGSize(width: 100, height: 200) && h1 == h2 && h2 == h3,
      "MD-3: cada página del TIFF respeta su orientación · \(String(describing: [h1, h2, h3]))")

    // Una acción que falla o se cancela a medias no deja nada ni toca los originales.
    let roto = d.appendingPathComponent("Roto.pdf")
    try contratoAntes.prefix(300).write(to: roto)
    let rota = d.appendingPathComponent("Rota.jpg")
    try fotoAntes.prefix(120).write(to: rota)
    let antes = dxArbol(d)
    let rP = Operaciones.ejecutar(.accion(.pdf), sobre: [contrato, roto])
    let rG = Operaciones.ejecutar(.accion(.girar), sobre: [roto])
    let rC = Operaciones.ejecutar(.accion(.png), sobre: [rota])
    var llamadas = 0
    let rX = AccionArchivo.pdf.ejecutar([contrato, foto, tif], cancelado: { llamadas += 1; return llamadas > 4 })
    comprobar(
      [rP, rG, rC].allSatisfy { $0.errores.count == 1 && $0.destinos.isEmpty && $0.cambios.isEmpty }
        && rX.destinos.isEmpty && rX.cambios.isEmpty && dxArbol(d) == antes,
      "Un PDF o una imagen dañados, o cancelar a medias, no dejan nada y los originales no cambian")
  }

  private static func probarRenombre17(_ comprobar: (Bool, String) -> Void) {
    let a = URL(fileURLWithPath: "/tmp/a.txt")
    let b = URL(fileURLWithPath: "/tmp/b.txt")
    var plan = PlanRenombreMasivo()
    plan.modo = .formato
    plan.estiloFormato = .contador
    plan.nombrePersonalizado = "a"
    plan.numeroInicial = 20_261_222_001
    comprobar(
      plan.calcular(para: [(a, false), (b, false)]).map(\.1) == ["a20261222001.txt", "a20261222002.txt"],
      "V16: un contador con forma de fecha no se desborda · \(plan.calcular(para: [(a, false)])[0].1)")
    plan.numeroInicial = .max
    let alto = plan.calcular(para: [(a, false), (b, false)]).map(\.1)
    comprobar(
      alto == ["a999999999999999999.txt", "a1000000000000000000.txt"],
      "V16: el mayor número inicial no cierra la app · \(alto)")

    // MD-10: una expresión con repeticiones anidadas se detiene, sin ocupar el hilo principal.
    var re = PlanRenombreMasivo()
    re.usarRegex = true
    re.buscar = "(\\w+\\s?)+$"
    re.reemplazo = "x"
    let largo = URL(fileURLWithPath: "/tmp/" + String(repeating: "a", count: 60) + "!.txt")
    func conLimite(_ p: PlanRenombreMasivo, _ u: URL) -> (pares: [(URL, String)]?, segundos: Double, giros: Int) {
      var pares: [(URL, String)]?
      let inicio = Date()
      Task { @MainActor in pares = await PlanRenombreMasivo.calcularConLimite(p, para: [(u, false)], ahora: Date()) }
      var giros = 0
      while pares == nil, Date().timeIntervalSince(inicio) < 15 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        giros += 1
      }
      return (pares, Date().timeIntervalSince(inicio), giros)
    }
    let caro = conLimite(re, largo)
    comprobar(
      caro.pares?.isEmpty == true && caro.segundos < 8 && caro.giros > 10,
      "MD-10: la expresión costosa se detiene y la ventana sigue respondiendo · \(caro.segundos) s, \(caro.giros) giros")
    re.buscar = "(\\d{4})-(\\d{2})"
    re.reemplazo = "$2.$1 ñ"
    let fechas = URL(fileURLWithPath: "/tmp/😀 2026-05 y 2025-12.txt")
    comprobar(
      conLimite(re, fechas).pares?.first?.1 == "😀 05.2026 ñ y 12.2025 ñ.txt",
      "MD-10: el reemplazo con grupos da lo mismo que antes · \(re.calcular(para: [fechas])[0].1)")
    re.buscar = "^|$"
    re.reemplazo = "_"
    comprobar(re.calcular(para: [a])[0].1 == "_a_.txt", "MD-10: también con coincidencias vacías")

    // La ventana real, fuera de pantalla: Retorno aplica la vista previa solo cuando está calculada.
    func ventana(_ patron: String, _ urls: [URL], durante: Double) -> (pares: [(URL, String)], pausa: Double) {
      var p = PlanRenombreMasivo()
      p.usarRegex = true
      p.buscar = patron
      p.reemplazo = "x"
      var aplicados = [(URL, String)]()
      let w = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 470, height: 280), styleMask: [.titled],
        backing: .buffered, defer: false)
      w.isReleasedWhenClosed = false
      w.contentView = NSHostingView(
        rootView: VistaRenombreMasivo(
          urls: urls, grafito: false, plan: p, cerrar: {}, aplicar: { aplicados = $0 }))
      var pausa = 0.0
      let inicio = Date()
      while Date().timeIntervalSince(inicio) < durante, aplicados.isEmpty {
        let t = Date()
        w.contentView?.layoutSubtreeIfNeeded()
        let retorno = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
          context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        _ = w.performKeyEquivalent(with: retorno)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        pausa = max(pausa, Date().timeIntervalSince(t))
      }
      w.close()
      return (aplicados, pausa)
    }
    comprobar(
      ventana("[ab]", [a, b], durante: 1.5).pares.isEmpty,
      "La ventana no deja aplicar nombres repetidos")
    let valida = ventana("^", [a, b], durante: 10)
    comprobar(
      valida.pares.map(\.1) == ["xa.txt", "xb.txt"],
      "MD-10: la ventana aplica la vista previa ya calculada · \(valida.pares.map(\.1))")
    let costosa = ventana("(\\w+\\s?)+$", [largo, a], durante: 2.5)
    comprobar(
      costosa.pares.isEmpty && costosa.pausa < 1,
      "MD-10: con una expresión costosa la ventana no se detiene ni deja aplicar · \(costosa.pausa) s")
  }
}
