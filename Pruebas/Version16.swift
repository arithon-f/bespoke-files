// SPDX-License-Identifier: MIT
import AppKit
import Darwin
import SwiftUI

extension Pruebas {
  static func probarVersion16() throws {
    let nombreSuite = suite + ".v16"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let base = raiz.appendingPathComponent("v16", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    var fallos = [String]()
    func comprobar(_ ok: Bool, _ texto: String) {
      if !ok { fallos.append(texto) }
      print((ok ? "OK · " : "FALLÓ · ") + texto)
      fflush(stdout)
    }
    func girar(_ s: TimeInterval, hasta: () -> Bool = { false }) {
      let limite = Date().addingTimeInterval(s)
      while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    defer { alAvisar = nil }

    // 1. Imagen de disco de solo lectura con una app y un acceso a la carpeta de aplicaciones.
    let apps = base.appendingPathComponent("Aplicaciones", isDirectory: true)
    let fuente = base.appendingPathComponent("fuente-dmg", isDirectory: true)
    let paquete = fuente.appendingPathComponent("Prueba.app/Contents", isDirectory: true)
    try fm.createDirectory(at: apps, withIntermediateDirectories: true)
    try fm.createDirectory(at: paquete, withIntermediateDirectories: true)
    try Data(repeating: 65, count: 40_000).write(to: paquete.appendingPathComponent("Info.plist"))
    try fm.createSymbolicLink(
      at: fuente.appendingPathComponent("Applications"), withDestinationURL: apps)
    let imagen = base.appendingPathComponent("v16.dmg")
    let vol = base.appendingPathComponent("Vol16", isDirectory: true)
    try fm.createDirectory(at: vol, withIntermediateDirectories: true)
    verificar(
      dxHdiutil([
        "create", "-quiet", "-srcfolder", fuente.path, "-volname", "BF16", "-format", "UDZO",
        imagen.path,
      ]) == 0
        && dxHdiutil([
          "attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", vol.path,
          imagen.path,
        ]) == 0, "Imagen de disco de solo lectura montada")
    defer { dxDesmontar(vol) }
    let app = vol.appendingPathComponent("Prueba.app", isDirectory: true)
    let enlace = vol.appendingPathComponent("Applications", isDirectory: true)
    comprobar(
      Operaciones.destinoReal(enlace).clave == apps.clave
        && Operaciones.destinoReal(apps).clave == apps.clave,
      "El acceso a Aplicaciones de la imagen se sigue hasta la carpeta real")
    comprobar(
      Operaciones.soloLectura(app) && !Operaciones.soloLectura(apps),
      "Se distingue el volumen de solo lectura")
    let resumen = Navegador.resumenArchivo(app)
    comprobar(
      !resumen.hasPrefix(legible(0)) && resumen.hasPrefix(legible(40_000)),
      "El conflicto muestra el tamaño real de un paquete · \(resumen)")

    let n = Navegador(vol, prefs: Preferencias(valores))
    n.entrar()
    esperar(n)
    comprobar(
      n.visibles.first { $0.nombre == "Prueba.app" }?.esPaquete == true,
      "La app de la imagen se lee como paquete")
    // Soltar en el acceso: el destino real está en otro volumen y el origen es de solo lectura.
    n.soltar([app], en: enlace, copiar: false, mover: true)
    girar(6) { !n.transferencia }
    let copiada = apps.appendingPathComponent("Prueba.app/Contents/Info.plist")
    comprobar(
      (try? Data(contentsOf: copiada))?.count == 40_000 && fm.fileExists(atPath: app.path)
        && avisos.isEmpty,
      "Trasladar desde la imagen copia la app a la carpeta real sin errores · avisos \(avisos)")
    // Reemplazar una versión ya existente en Aplicaciones desde la imagen de solo lectura.
    try Data(repeating: 66, count: 100).write(to: copiada)
    alPreguntarConflicto = { _, _, _ in (.reemplazar, false) }
    n.soltar([app], en: enlace, copiar: false, mover: false)
    girar(6) { !n.transferencia }
    alPreguntarConflicto = nil
    comprobar(
      (try? Data(contentsOf: copiada))?.count == 40_000 && fm.fileExists(atPath: app.path)
        && avisos.isEmpty,
      "Reemplazar una app existente desde la imagen de solo lectura funciona sin errores · avisos \(avisos)")
    let doc = base.appendingPathComponent("doc16.txt")
    try dxEscribir(doc, "x")
    comprobar(
      n.propuestaSoltar(en: vol).operation == .forbidden,
      "La barra lateral rechaza soltar sobre un volumen de solo lectura")
    n.ejecutar(.copiar(vol), [doc])
    girar(1) { !n.transferencia }
    comprobar(
      avisos.count == 1,
      "Copiar a la imagen avisa una vez que es de solo lectura · \(avisos)")
    comprobar(
      !fm.fileExists(atPath: vol.appendingPathComponent("doc16.txt").path),
      "Nada llega a la imagen de solo lectura")
    avisos = []
    n.moverAPapelera([app], confirmarPapelera: true)
    girar(1) { !n.transferencia }
    comprobar(avisos.count == 1 && fm.fileExists(atPath: app.path), "La Papelera en la imagen se avisa antes sin pedir confirmación")
    avisos = []
    n.detener()

    // 2. Conservar ambos con un paquete deja la extensión al final.
    let otra = apps.appendingPathComponent("Prueba.app", isDirectory: true)
    let dup = Operaciones.ejecutar(.copiar(apps), sobre: [otra], conservar: true)
    comprobar(
      dup.errores.isEmpty
        && fm.fileExists(atPath: apps.appendingPathComponent("Prueba" + tr(" copia") + ".app").path),
      "Duplicar una app la nombra «Prueba copia.app» · \(dup.errores) \((try? fm.contentsOfDirectory(atPath: apps.path)) ?? [])")

    // 3. «Aplicar a todos» no pasa de una carpeta combinada a una carpeta reemplazada por un archivo.
    let origen3 = base.appendingPathComponent("origen3", isDirectory: true)
    let destino3 = base.appendingPathComponent("destino3", isDirectory: true)
    try dxEscribir(origen3.appendingPathComponent("Docs/a.txt"), "a")
    try dxEscribir(origen3.appendingPathComponent("Notas"), "archivo")
    try dxEscribir(destino3.appendingPathComponent("Docs/b.txt"), "b")
    try dxEscribir(destino3.appendingPathComponent("Notas/importante.txt"), "no borrar")
    var preguntas = [String]()
    alPreguntarConflicto = { o, _, _ in
      preguntas.append(o.lastPathComponent)
      return preguntas.count == 1 ? (.reemplazar, true) : (.omitir, false)
    }
    let n3 = Navegador(origen3, prefs: Preferencias(valores))
    n3.entrar()
    esperar(n3)
    n3.ejecutar(
      .copiar(destino3),
      [origen3.appendingPathComponent("Docs", isDirectory: true), origen3.appendingPathComponent("Notas")])
    girar(6) { !n3.transferencia }
    alPreguntarConflicto = nil
    n3.detener()
    comprobar(
      preguntas.count == 2
        && dxTexto(destino3.appendingPathComponent("Notas/importante.txt")) == "no borrar"
        && dxTexto(destino3.appendingPathComponent("Docs/a.txt")) == "a"
        && dxTexto(destino3.appendingPathComponent("Docs/b.txt")) == "b",
      "Aplicar a todos solo vale para conflictos de la misma clase · preguntas \(preguntas)")

    // 4. ⌘Z deshace lo que se veía al pulsarlo, aunque otra operación termine antes en la cola.
    let dir4 = base.appendingPathComponent("deshacer4", isDirectory: true)
    let sub4 = dir4.appendingPathComponent("Sub", isDirectory: true)
    try fm.createDirectory(at: sub4, withIntermediateDirectories: true)
    let f4 = dir4.appendingPathComponent("uno.txt")
    try dxEscribir(f4, "uno")
    let n4 = Navegador(dir4, prefs: Preferencias(valores))
    n4.entrar()
    esperar(n4)
    n4.ejecutar(.mover(sub4), [f4])
    girar(4) { !n4.transferencia && n4.historial.count == 1 }
    let cola = ColaOperaciones.compartida
    let paso = DispatchSemaphore(value: 0)
    cola.encolar(titulo: "V16", total: 1) { _ in paso.wait() }
    n4.deshacer()
    // Crear es rápido: no espera en la cola y entra al historial antes que el ⌘Z encolado.
    n4.ejecutar(.crear(dir4, "Nueva"), [])
    girar(1) { fm.fileExists(atPath: dir4.appendingPathComponent("Nueva").path) }
    paso.signal()
    girar(6) { !n4.transferencia }
    girar(0.3)
    comprobar(
      dxTexto(f4) == "uno" && fm.fileExists(atPath: dir4.appendingPathComponent("Nueva").path),
      "Deshacer en cola revierte el traslado elegido y respeta la carpeta creada después")
    n4.detener()

    // 5. Eliminar inmediatamente un archivo bloqueado.
    let bloqueado = base.appendingPathComponent("bloqueado.txt")
    try dxEscribir(bloqueado, "x")
    _ = chflags(bloqueado.path, UInt32(UF_IMMUTABLE))
    let r5 = Operaciones.ejecutar(.eliminarPermanente, sobre: [bloqueado])
    comprobar(
      r5.errores.isEmpty && !Operaciones.existeEnDisco(bloqueado),
      "Eliminar inmediatamente quita también un archivo bloqueado · \(r5.errores)")

    // 6. Un error de copia dentro de una carpeta nombra el archivo que falló.
    let carpeta6 = base.appendingPathComponent("Carpeta6", isDirectory: true)
    let secreto = carpeta6.appendingPathComponent("secreto.txt")
    try dxEscribir(secreto, "s")
    chmod(secreto.path, 0)
    let destino6 = base.appendingPathComponent("destino6", isDirectory: true)
    try fm.createDirectory(at: destino6, withIntermediateDirectories: true)
    let r6 = Operaciones.ejecutar(.copiar(destino6), sobre: [carpeta6])
    chmod(secreto.path, 0o644)
    comprobar(
      r6.errores.first?.contains("secreto.txt") == true,
      "El error de copia nombra el archivo interno · \(r6.errores)")

    // 7. Fechas numéricas.
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    let fecha = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
    let ahora = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 10))!
    let f = Fechas.actual
    comprobar(
      f.mostrar(fecha, relativa: true, corta: true, ahora: ahora) == "1/12/2026"
        && f.mostrar(fecha, relativa: false, corta: true, ahora: ahora).hasPrefix("1/12/2026 ")
        && f.mostrar(fecha, relativa: true, corta: false, ahora: ahora) != "1/12/2026",
      "Fechas numéricas en modo relativo y absoluto")
    let vieja = try JSONDecoder().decode(Presentacion.self, from: Data("{\"iconos\":true}".utf8))
    comprobar(vieja.iconos && !vieja.fechasCortas, "Una preferencia guardada antes sigue valiendo")

    // 8. Quitar una operación terminada de la lista.
    let t8 = cola.encolar(titulo: "V16 quitar", total: 1) { _ in }
    girar(3) { t8.estado == .completada }
    cola.quitar(t8)
    comprobar(!cola.tareas.contains { $0 === t8 }, "Se quita una sola operación terminada")
    let paso8 = DispatchSemaphore(value: 0)
    let activa = cola.encolar(titulo: "V16 activa", total: 1) { _ in paso8.wait() }
    girar(1) { activa.estado == .ejecutando }
    cola.quitar(activa)
    comprobar(cola.tareas.contains { $0 === activa }, "Una operación en curso no se quita")
    paso8.signal()
    girar(2) { !activa.estado.activa }

    // 9. Soltar en la barra lateral: centro de la fila es la carpeta; los bordes, posición en Favoritos.
    let favorito = Ubicacion(url: apps, nombre: "Apps", simbolo: "folder", color: 0)
    let disco = Ubicacion(url: vol, nombre: "BF16", simbolo: "externaldrive", color: 0)
    let marcos = [
      MarcoLateral(fila: FilaLateral(.favoritos), rect: CGRect(x: 7, y: 40, width: 200, height: 22)),
      MarcoLateral(fila: FilaLateral(.favoritos, favorito), rect: CGRect(x: 7, y: 62, width: 200, height: 28)),
      MarcoLateral(fila: FilaLateral(.discos), rect: CGRect(x: 7, y: 100, width: 200, height: 22)),
      MarcoLateral(fila: FilaLateral(.discos, disco), rect: CGRect(x: 7, y: 122, width: 200, height: 28)),
    ]
    let carpeta: (FilaLateral) -> URL? = { $0.ruta == apps.clave ? apps : $0.ruta == vol.clave ? vol : nil }
    let centro = DestinoLateral.calcular(marcos, y: 76, carpeta: carpeta)
    let borde = DestinoLateral.calcular(marcos, y: 64, carpeta: carpeta)
    let enDisco = DestinoLateral.calcular(marcos, y: 124, carpeta: carpeta)
    let fuera = DestinoLateral.calcular(marcos, y: 300, carpeta: carpeta)
    let cabecera = DestinoLateral.calcular(marcos, y: 12, carpeta: carpeta)
    func esCarpeta(_ d: DestinoLateral?, _ u: URL) -> Bool {
      if case .carpeta(_, let x)? = d { return x.clave == u.clave }
      return false
    }
    func esInsercion(_ d: DestinoLateral?) -> Bool {
      if case .insercion? = d { return true }
      return false
    }
    comprobar(
      esCarpeta(centro, apps) && esInsercion(borde) && esCarpeta(enDisco, vol) && esInsercion(fuera)
        && cabecera == nil,
      "Soltar en la barra lateral distingue la carpeta de la posición en Favoritos")

    // 10. Colores personalizados y búsqueda en vivo de símbolos SF de la barra lateral.
    let buscados = EstiloLateral.buscar("folder")
    comprobar(
      EstiloLateral.rgb(Color(0x3a7bd5)) == 0x3a7bd5 && EstiloLateral.existe("folder")
        && !EstiloLateral.existe("no.existe.simbolo")
        && buscados.count > 5 && buscados.first == "folder",
      "Color personalizado y búsqueda de alternativas SF Symbols · \(buscados.count) alternativas")

    // 10b. Íconos en la columna Clase y transparencia en Ajustes.
    let ePdf = Entrada(
      url: base.appendingPathComponent("a.pdf"), carpeta: false, esAlias: false, esEnlace: false,
      fecha: Date(), creacion: Date(), adicion: Date(), bytes: 10, clase: "PDF", nube: .ninguno)
    let eDir = Entrada(
      url: base.appendingPathComponent("Carpeta"), carpeta: true, esAlias: false, esEnlace: false,
      fecha: Date(), creacion: Date(), adicion: Date(), bytes: 0, clase: "Carpeta", nube: .ninguno)
    let ajViejo = try JSONDecoder().decode(AjustesApp.self, from: Data("{}".utf8))
    let ajAlto = try JSONDecoder().decode(AjustesApp.self, from: Data("{\"transparencia\":0.9}".utf8))
    let colCustom = Colores(grafito: false, acentoPersonalizado: 0x43d9a5)
    comprobar(
      Panel.simboloClase(ePdf).sf == "doc.richtext" && Panel.simboloClase(eDir).sf == "folder"
        && abs(ajViejo.transparencia - 0.45) < 0.001 && abs(ajAlto.transparencia - 0.60) < 0.001
        && ajViejo.colorAcento == nil && colCustom.acento == NSColor(rgb: 0x43d9a5)
        && Miniaturas.esImagen(base.appendingPathComponent("foto.png"))
        && !Miniaturas.esImagen(base.appendingPathComponent("video.mp4"))
        && !Miniaturas.esImagen(base.appendingPathComponent("doc.pdf")),
      "Íconos de Clase, transparencia 45%/60%, color de resaltado y filtro solo imágenes")

    // 11. Extracción de .tar.gz y compresión de carpeta/paquete sin barra final.
    let dirTar = base.appendingPathComponent("tar16", isDirectory: true)
    let srcTar = dirTar.appendingPathComponent("fuente-tar", isDirectory: true)
    try dxEscribir(srcTar.appendingPathComponent("a.txt"), "alfa")
    try dxEscribir(srcTar.appendingPathComponent("b.txt"), "beta")
    let tgz = dirTar.appendingPathComponent("paquete.tar.gz")
    let pTar = Process()
    pTar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    pTar.arguments = ["-czf", tgz.path, "-C", srcTar.path, "a.txt", "b.txt"]
    try pTar.run()
    pTar.waitUntilExit()
    comprobar(pTar.terminationStatus == 0 && AccionArchivo.esArchivoComprimido(tgz), "Se reconoce .tar.gz como comprimido")
    let rTar = Operaciones.ejecutar(.accion(.descomprimir), sobre: [tgz])
    let extTar = dirTar.appendingPathComponent("paquete", isDirectory: true)
    comprobar(
      rTar.errores.isEmpty && rTar.destinos.first?.lastPathComponent == "paquete"
        && dxTexto(extTar.appendingPathComponent("a.txt")) == "alfa"
        && dxTexto(extTar.appendingPathComponent("b.txt")) == "beta",
      "Extraer .tar.gz crea la carpeta sin dejar .tar en el nombre · \(rTar.errores)")
    // Comprimir eligiendo formato (.tar.gz y colisión conservando la doble extensión).
    let rTgz1 = Operaciones.ejecutar(
      .accion(.comprimirFormato(.tarGz)), sobre: [srcTar.appendingPathComponent("a.txt")])
    let rTgz2 = Operaciones.ejecutar(
      .accion(.comprimirFormato(.tarGz)), sobre: [srcTar.appendingPathComponent("a.txt")])
    comprobar(
      rTgz1.errores.isEmpty && rTgz1.destinos.first?.lastPathComponent == "a.txt.tar.gz"
        && rTgz2.errores.isEmpty && rTgz2.destinos.first?.lastPathComponent == "a.txt 2.tar.gz",
      "Comprimir como TAR.GZ nombra y resuelve colisiones sin partir .tar.gz · \(rTgz1.destinos.first?.lastPathComponent ?? "") / \(rTgz2.destinos.first?.lastPathComponent ?? "")")
    let appSinBarra = URL(fileURLWithPath: otra.path, isDirectory: false)
    let rZip = Operaciones.ejecutar(.accion(.comprimir), sobre: [appSinBarra])
    comprobar(
      rZip.errores.isEmpty && rZip.destinos.first?.lastPathComponent == "Prueba.app.zip",
      "Comprimir un paquete sin barra final conserva la carpeta raíz · \(rZip.errores)")
    if let zipApp = rZip.destinos.first {
      let destZip = base.appendingPathComponent("dest-zip", isDirectory: true)
      try fm.createDirectory(at: destZip, withIntermediateDirectories: true)
      let extraido = try AccionArchivo.descomprimir(zipApp, en: destZip)
      comprobar(
        extraido.lastPathComponent == "Prueba.app"
          && fm.fileExists(atPath: extraido.appendingPathComponent("Contents/Info.plist").path),
        "El ZIP del paquete conserva Prueba.app al descomprimir · \(extraido.lastPathComponent)")
    }
    // Comprimir en volumen de solo lectura avisa antes sin error crudo.
    avisos = []
    let nRo = Navegador(vol, prefs: Preferencias(valores))
    nRo.entrar()
    esperar(nRo)
    nRo.ejecutar(.accion(.comprimir), [app])
    girar(1) { !nRo.transferencia }
    comprobar(avisos.count == 1, "Comprimir en volumen de solo lectura avisa antes · \(avisos)")
    nRo.detener()

    // 12. Filtro instantáneo «Solo aquí» (sin subcarpetas ni Spotlight).
    let dirF = base.appendingPathComponent("filtro16", isDirectory: true)
    try dxEscribir(dirF.appendingPathComponent("contrato.pdf"), "p")
    try dxEscribir(dirF.appendingPathComponent("Sub/contrato-sub.pdf"), "p")
    let nF = Navegador(dirF, prefs: Preferencias(valores))
    nF.entrar()
    esperar(nF)
    nF.alcanceBusqueda = .aqui
    nF.consulta = "contrato"
    comprobar(
      !nF.buscandoSpotlight && nF.visibles.map(\.nombre) == ["contrato.pdf"],
      "Solo aquí filtra al instante el nivel actual sin incluir subcarpetas · \(nF.visibles.map(\.nombre))")
    nF.detener()

    // 13. Normalización de rutas pegadas e historial de Ir a la carpeta.
    let dirEsp = base.appendingPathComponent("Carpeta Con Espacios", isDirectory: true)
    try fm.createDirectory(at: dirEsp, withIntermediateDirectories: true)
    let escapada = dirEsp.path.replacingOccurrences(of: " ", with: "\\ ")
    comprobar(
      AutocompletarRuta.normalizar("'\(dirEsp.path)'") == dirEsp.path
        && AutocompletarRuta.normalizar("\"\(dirEsp.path)\"") == dirEsp.path
        && AutocompletarRuta.normalizar(dirEsp.absoluteString) == dirEsp.path
        && AutocompletarRuta.normalizar(escapada) == dirEsp.path,
      "Ir a la carpeta limpia comillas, file:// y espacios escapados")
    RutasRecientes.registrar(dirEsp.path, defaults: valores)
    RutasRecientes.registrar(apps.path, defaults: valores)
    RutasRecientes.registrar(dirEsp.path, defaults: valores)
    comprobar(
      RutasRecientes.leer(valores) == [dirEsp.path, apps.path],
      "Rutas recientes conserva orden sin duplicados")

    // 14. Suma SHA-256 en Información.
    let fHash = base.appendingPathComponent("hola.txt")
    try Data("hola".utf8).write(to: fHash)
    let sha = ModeloInfo.calcularSHA256(fHash)
    comprobar(
      sha == "b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79",
      "SHA-256 calcula la suma exacta del archivo · \(sha ?? "nil")")

    // 15. Expresiones regulares, mayúsculas y capitalización en Renombrado masivo.
    let rItems: [(url: URL, esDir: Bool)] = [
      (base.appendingPathComponent("IMG_001.JPG"), false),
      (base.appendingPathComponent("foto dos.PNG"), false),
    ]
    var planRe = PlanRenombreMasivo()
    planRe.modo = .reemplazar
    planRe.buscar = "img_(\\d+)"
    planRe.reemplazo = "Foto-$1"
    planRe.usarRegex = true
    planRe.distinguirMayusculas = false
    let resRe = planRe.calcular(para: rItems)
    planRe.buscar = "[invalido"
    var planCap = PlanRenombreMasivo()
    planCap.modo = .capitalizacion
    planCap.estiloCapitalizacion = .titulo
    let resCap = planCap.calcular(para: rItems)
    planCap.estiloCapitalizacion = .oracion
    let resOrac = planCap.calcular(para: [(base.appendingPathComponent("FOTO DOS.PNG"), false)])
    comprobar(
      resRe[0].1 == "Foto-001.JPG" && planRe.errorRegex != nil
        && resCap[1].1 == "Foto Dos.PNG" && resOrac[0].1 == "Foto dos.PNG",
      "Renombrado masivo admite regex, insensibilidad a mayúsculas y cambio de capitalización · \(resRe.map(\.1)) \(resCap.map(\.1)) \(resOrac.map(\.1))")

    // 16. Tamaño asíncrono de paquetes (.app) y orden por tamaño.
    CalculadorTamanos.compartido.limpiar()
    let entradaApp = Entrada.desdeURL(otra)!
    var listoTam = false
    _ = CalculadorTamanos.compartido.tamano(para: entradaApp) { listoTam = true }
    girar(3) { listoTam }
    let tamApp = CalculadorTamanos.compartido.tamanoEnCache(entradaApp)
    comprobar(
      tamApp == 40_000,
      "CalculadorTamanos mide y guarda el tamaño real del paquete .app · \(String(describing: tamApp))")

    // 17. Comentarios Spotlight en Información (xattr kMDItemFinderComment).
    let fCom = base.appendingPathComponent("nota-comentario.txt")
    try dxEscribir(fCom, "contenido")
    try ModeloInfo.escribirComentario("Revisar antes del viernes", en: fCom)
    let leidoCom = ModeloInfo.leerComentario(fCom)
    try ModeloInfo.escribirComentario("   ", en: fCom)
    let borradoCom = ModeloInfo.leerComentario(fCom)
    comprobar(
      leidoCom == "Revisar antes del viernes" && borradoCom.isEmpty,
      "Comentarios Spotlight se guardan y se limpian en xattr · '\(leidoCom)' / '\(borradoCom)'")

    // 18. Permisos POSIX por nivel (dueño, grupo, otros) conservando el bit de ejecución.
    let fPerm = base.appendingPathComponent("script-perm.sh")
    try dxEscribir(fPerm, "#!/bin/sh\n")
    try fm.setAttributes([.posixPermissions: 0o754], ofItemAtPath: fPerm.path)
    let nPerm = Navegador(base, prefs: Preferencias(valores))
    let mPerm = ModeloInfo([fPerm], navegador: nPerm)
    mPerm.recargar()
    girar(2) { !mPerm.modoOctal.isEmpty }
    let inicialOk =
      mPerm.permisoDueno == .lecturaEscritura
      && mPerm.permisoGrupo == .soloLectura
      && mPerm.permisoOtros == .soloLectura
    mPerm.definirPrivilegio(nivel: .grupo, valor: .lecturaEscritura)
    girar(2) { mPerm.permisoGrupo == .lecturaEscritura }
    mPerm.definirPrivilegio(nivel: .otros, valor: .sinAcceso)
    girar(2) { mPerm.permisoOtros == .sinAcceso }
    let modoFinal =
      ((try? fm.attributesOfItem(atPath: fPerm.path)[.posixPermissions]) as? NSNumber)?.uint16Value
      ?? 0
    comprobar(
      inicialOk && (modoFinal & 0o777) == 0o770,
      "Permisos por nivel actualizan r/w y conservan ejecución · octal=\(String(modoFinal & 0o777, radix: 8))")
    mPerm.cancelar()
    nPerm.detener()

    // 19. Sonidos nativos de Papelera de Finder presentes en macOS.
    comprobar(
      (fm.fileExists(atPath: SonidoSistema.rutaPapelera)
        || fm.fileExists(atPath: SonidoSistema.rutaPapeleraRespaldo))
        && fm.fileExists(atPath: SonidoSistema.rutaVaciar),
      "Sonidos de Papelera y Vaciar Papelera existen en el sistema")

    // 20. Quick Look usa el ícono cuadrado en lista (no la barra ancha de toda la fila).
    let dirQL = base.appendingPathComponent("ql151", isDirectory: true)
    let fQL = dirQL.appendingPathComponent("documento.txt")
    try dxEscribir(fQL, "hola")
    let nQL = Navegador(dirQL, prefs: Preferencias(valores))
    nQL.entrar()
    esperar(nQL)
    let winQL = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 700, height: 320),
      styleMask: [.titled], backing: .buffered, defer: false)
    let scrollQL = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 320))
    let panelQL = Panel(nQL)
    panelQL.frame = NSRect(x: 0, y: 0, width: 700, height: 320)
    scrollQL.documentView = panelQL
    winQL.contentView = scrollQL
    let marcoQL = panelQL.previewPanel(nil, sourceFrameOnScreenFor: fQL as NSURL)
    comprobar(
      marcoQL.width > 0 && marcoQL.width <= 24 && abs(marcoQL.width - marcoQL.height) < 1,
      "Quick Look encoge sobre el ícono cuadrado en lista · \(marcoQL)")
    // 21. Con transparencia activa, el panel de archivos nunca mueve la ventana al arrastrar.
    nQL.ajustes.transparencia = 0.45
    let scrollPanel = Desplazable()
    scrollPanel.documentView = panelQL
    comprobar(
      !panelQL.mouseDownCanMoveWindow && !scrollPanel.mouseDownCanMoveWindow,
      "Panel y Desplazable nunca mueven la ventana al arrastrar con transparencia activa")
    winQL.close()
    nQL.detener()

    // 22. Cuarentena de aplicaciones (.app): al copiar, mover o reemplazar hacia otra carpeta se
    // marca el bit 0x0100 (como Finder) evitando App Translocation sin quitar Gatekeeper;
    // duplicar en la misma carpeta conserva las banderas originales.
    let leerCuarentena: (URL) -> String? = { u in
      let sz = getxattr(u.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW)
      guard sz > 0 else { return nil }
      var buf = [UInt8](repeating: 0, count: sz)
      guard getxattr(u.path, "com.apple.quarantine", &buf, sz, 0, XATTR_NOFOLLOW) == sz else {
        return nil
      }
      return String(bytes: buf, encoding: .utf8)
    }
    let ponerCuarentena: (URL, String) -> Void = { u, valor in
      _ = valor.withCString { ptr in
        setxattr(u.path, "com.apple.quarantine", ptr, strlen(ptr), 0, XATTR_NOFOLLOW)
      }
    }
    let dirQOrig = base.appendingPathComponent("q-origen", isDirectory: true)
    let dirQDest = base.appendingPathComponent("q-destino", isDirectory: true)
    let appQ = dirQOrig.appendingPathComponent("Demo.app", isDirectory: true)
    let helperQ = appQ.appendingPathComponent("Contents/Frameworks/Helper.app", isDirectory: true)
    let plistQ = appQ.appendingPathComponent("Contents/Info.plist")
    try fm.createDirectory(at: dirQDest, withIntermediateDirectories: true)
    try dxEscribir(plistQ, "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>")
    try dxEscribir(helperQ.appendingPathComponent("Contents/Info.plist"), "helper")
    let qInicial = "0081;6b26d0a2;Helium;A7303683-5853-4A65-9AE6-AF0862D7533A"
    let qUUID = ";A7303683-5853-4A65-9AE6-AF0862D7533A"
    for nodo in [appQ, appQ.appendingPathComponent("Contents"), plistQ, helperQ] {
      ponerCuarentena(nodo, qInicial)
    }
    let esNoTranslocable: (String?) -> Bool = { s in
      guard let s else { return false }
      return s.hasPrefix("0181;") && s.hasSuffix(qUUID)
    }
    // Copiar a otra carpeta marca 0x0100 en raíz, Info.plist y Helper.app conservando el UUID.
    let rQCopia = Operaciones.ejecutar(.copiar(dirQDest), sobre: [appQ])
    let appQDest = dirQDest.appendingPathComponent("Demo.app", isDirectory: true)
    let qRaizCopia = leerCuarentena(appQDest)
    let qPlistCopia = leerCuarentena(appQDest.appendingPathComponent("Contents/Info.plist"))
    let qHelperCopia = leerCuarentena(
      appQDest.appendingPathComponent("Contents/Frameworks/Helper.app"))
    comprobar(
      rQCopia.errores.isEmpty && esNoTranslocable(qRaizCopia) && esNoTranslocable(qPlistCopia)
        && esNoTranslocable(qHelperCopia),
      "Copiar .app en cuarentena a otra carpeta marca 0x0100 igual que Finder · \(qRaizCopia ?? "nil") / \(qHelperCopia ?? "nil")")
    // Reemplazar la .app existente desde otra carpeta también deja 0x0100.
    let rQReemp = Operaciones.ejecutar(.copiar(dirQDest), sobre: [appQ], politica: .reemplazar)
    let qRaizReemp = leerCuarentena(appQDest)
    comprobar(
      rQReemp.errores.isEmpty && esNoTranslocable(qRaizReemp),
      "Reemplazar .app en cuarentena desde otra carpeta marca 0x0100 · \(qRaizReemp ?? "nil")")
    // Duplicar en la misma carpeta NO quita la translocación (conserva 0081).
    let rQDup = Operaciones.ejecutar(.copiar(dirQOrig), sobre: [appQ])
    let qDup = rQDup.destinos.first.flatMap(leerCuarentena)
    comprobar(
      rQDup.errores.isEmpty && qDup?.hasPrefix("0081;") == true && qDup?.hasSuffix(qUUID) == true,
      "Duplicar .app en la misma carpeta conserva 0081 sin levantar translocación · \(qDup ?? "nil")")
    // Mover a otra carpeta en el mismo volumen también marca 0x0100.
    let dirQMov = base.appendingPathComponent("q-movido", isDirectory: true)
    try fm.createDirectory(at: dirQMov, withIntermediateDirectories: true)
    let rQMov = Operaciones.ejecutar(.mover(dirQMov), sobre: [appQ])
    let qMov = leerCuarentena(dirQMov.appendingPathComponent("Demo.app"))
    comprobar(
      rQMov.errores.isEmpty && esNoTranslocable(qMov),
      "Mover .app en cuarentena a otra carpeta marca 0x0100 · \(qMov ?? "nil")")

    try? fm.removeItem(at: base.appendingPathComponent("deshacer4"))
    verificar(fallos.isEmpty, "Versión 1.5 (\(fallos.count) fallos)")
  }
}
