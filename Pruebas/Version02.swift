// SPDX-License-Identifier: MIT
import AppKit
import PDFKit

extension Pruebas {
  static func luces(_ w: NSWindow) {
    w.contentView?.superview?.layoutSubtreeIfNeeded()
    w.update()
    w.displayIfNeeded()
    let tipos: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    let rects = tipos.compactMap { w.standardWindowButton($0) }.map {
      $0.convert($0.bounds, to: nil)
    }
    let h = w.contentView!.convert(w.contentView!.bounds, to: nil).maxY
    verificar(
      rects.count == 3 && abs(rects[0].midX - 24) < 0.5
        && rects.allSatisfy { abs(h - $0.midY - 21) < 0.5 } && rects[2].midX > rects[1].midX
        && rects[1].midX > rects[0].midX,
      "Semáforo centrado a 21 pt en ventana de \(Int(w.frame.width)) pt")
  }
  static func ubicaciones() -> [Ubicacion] {
    [a, b, raiz].map { Ubicacion(url: $0, nombre: $0.titulo, simbolo: "drive", color: 0x44bbcc) }
  }
  static func prepararBarra(_ n: Navegador) {
    n.nube = ubicaciones()
    n.lateral.nombrar(FilaLateral(.nube, n.nube[1]), "Oficina")
    n.lateral.nombrar(FilaLateral(.nube), "Cuentas")
    n.mover(FilaLateral(.nube), FilaLateral(.favoritos), despues: false)
    n.mover(FilaLateral(.nube, n.nube[1]), FilaLateral(.nube, n.nube[0]), despues: false)
    n.mover(
      FilaLateral(.favoritos, n.favoritos[1]), FilaLateral(.favoritos, n.favoritos[0]),
      despues: false)
  }
  static func comprobarBarra(_ n: Navegador) {
    n.nube = ubicaciones()
    verificar(
      n.favoritos.first?.nombre == "Escritorio" && n.gruposVisibles.first == .nube
        && n.lateral.nombre(.nube) == "Cuentas",
      "Orden de grupos y favoritos y títulos al reiniciar")
    verificar(
      n.filas(.nube).first?.url == b && n.lateral.nombre(.nube, n.nube[1]) == "Oficina"
        && fm.fileExists(atPath: b.path), "Nombre local y posición sin cambiar ruta")
    n.nube.remove(at: 0)
    n.mover(FilaLateral(.nube, n.nube[0]), FilaLateral(.nube, n.nube[1]), despues: true)
    n.nube = ubicaciones()
    verificar(n.filas(.nube).map { $0.url } == [raiz, a, b], "Reconexión de unidad tras reordenar")
    verificar(
      !n.mover(
        FilaLateral(.nube, n.nube[0]), FilaLateral(.favoritos, n.favoritos[0]), despues: false),
      "Los grupos conservan su función")
    n.lateral.nombrar(FilaLateral(.nube, n.nube[1]), "")
    verificar(n.lateral.nombre(.nube, n.nube[1]) == b.titulo, "Restaurar nombre original")
    n.lateral = AjustesLateral()
    n.prefs.valores.removeObject(forKey: "favoritos")
    n.cargarFavoritos()
  }
  static func probarMenu(_ n: Navegador) throws {
    let url = n.visibles.first { $0.url.pathExtension == "pdf" }!.url
    n.seleccion = [url]
    NSApp.mainMenu = n.menuPrincipal()
    let menu = n.contextual()
    let titulos = menu.items.map { $0.title }
    verificar(
      [
        "Abrir", "Abrir con", "Obtener información", "Renombrar", "Mover a la Papelera", "Duplicar",
        "Crear alias", "Vista rápida", "Cortar", "Copiar", "Compartir…", "Acciones rápidas",
        "Servicios",
      ].allSatisfy { titulos.contains($0) } && !titulos.contains("Etiquetas")
        && titulos.contains(where: { $0.hasPrefix("Comprimir") }),
      "Menú de archivo con acciones de la referencia sin etiquetas")
    let con = menu.item(withTitle: "Abrir con")!.submenu as! MenuAbrir
    con.menuNeedsUpdate(con)
    verificar(
      con.items.first?.title.contains("predeterminada") == true && con.items.first?.image != nil
        && con.items.last?.title == "Otra…" && con.item(withTitle: "App Store…") != nil,
      "Abrir con resuelve la aplicación predeterminada del PDF y su ícono")
    let p = NSPasteboard.withUniqueName()
    defer { p.releaseGlobally() }
    let panel = n.panel!
    verificar(
      panel.validRequestor(forSendType: .fileURL, returnType: nil) != nil
        && panel.writeSelection(to: p, types: [.fileURL]) && leerURLs(p).first?.clave == url.clave,
      "Servicios recibe URL de archivo")
    let principal = NSApp.servicesMenu
    menu.delegate?.menuWillOpen?(menu)
    verificar(
      principal != nil && menu.item(withTitle: "Servicios")?.submenu === principal
        && principal?.supermenu === menu && principal?.delegate != nil,
      "Submenú Servicios nativo activo")
    menu.delegate?.menuDidClose?(menu)
    verificar(
      NSApp.servicesMenu === principal && principal?.supermenu !== menu
        && principal?.supermenu != nil, "Se restaura el menú principal de Servicios")
    n.seleccion = [n.visibles.first { $0.carpeta }!.url]
    verificar(n.contextual().item(withTitle: "Abrir en otra pestaña") != nil, "Menú de carpeta")
    n.seleccion = [url, n.visibles.first!.url]
    verificar(
      n.contextual().item(withTitle: "Renombrar") == nil
        && panel.writeSelection(to: p, types: [Panel.nombres])
        && (p.propertyList(forType: Panel.nombres) as? [String])?.count == 2,
      "Selección múltiple para servicios de rutas")
  }
  static func probarAcciones() throws {
    let carpeta = raiz.appendingPathComponent("Prueba de acciones", isDirectory: true)
    try fm.createDirectory(at: carpeta, withIntermediateDirectories: false)
    let texto = carpeta.appendingPathComponent("-Árbol 1.txt")
    try Data("prueba".utf8).write(to: texto)
    let copia = AccionArchivo.duplicar.ejecutar([texto])
    verificar(
      copia.errores.isEmpty && copia.destinos.first?.lastPathComponent == "-Árbol 1 copia.txt",
      "Duplicar sin sobrescribir")
    let alias = AccionArchivo.alias.ejecutar([texto])
    let referencia = try URL(
      resolvingAliasFileAt: alias.destinos.first!, options: [.withoutUI, .withoutMounting])
    verificar(referencia.clave == texto.clave, "Alias de Finder con destino correcto")
    let zip = try AccionArchivo.comprimir([texto, copia.destinos.first!], en: carpeta)
    let zip2 = try AccionArchivo.comprimir([texto, copia.destinos.first!], en: carpeta)
    let zip3 = try AccionArchivo.comprimir([texto], en: carpeta)
    verificar(zip2 != zip && zip3 != zip, "Archivos ZIP independientes")
    for (i, z) in [zip, zip3].enumerated() {
      let extraido = carpeta.appendingPathComponent("extraido\(i)", isDirectory: true)
      let t = Process()
      t.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
      t.arguments = ["-x", "-k", z.path, extraido.path]
      try t.run()
      t.waitUntilExit()
      let original = try Data(contentsOf: extraido.appendingPathComponent(texto.lastPathComponent))
      verificar(
        t.terminationStatus == 0 && original == Data("prueba".utf8)
          && (i > 0
            || fm.fileExists(
              atPath: extraido.appendingPathComponent(copia.destinos[0].lastPathComponent).path)),
        "Descomprimir y comparar contenido ZIP \(i+1)")
    }
    let grupo = carpeta.appendingPathComponent("extraido0", isDirectory: true)
    let vinculo = AccionArchivo.alias.ejecutar([grupo])
    let nav = Navegador(carpeta, prefs: Preferencias(UserDefaults(suiteName: suite)!))
    nav.entrar()
    esperar(nav)
    nav.seleccion = Set(
      nav.visibles.filter { $0.esAlias && $0.url.clave == vinculo.destinos.first?.clave }.map {
        $0.url
      })
    nav.abrirSeleccion()
    esperar(nav)
    verificar(nav.url.clave == grupo.clave, "Abrir alias de carpeta en Archivos")
    nav.detener()
    let zipGrupo = try AccionArchivo.comprimir([grupo], en: carpeta)
    let desempaquetado = carpeta.appendingPathComponent("directorio")
    let proceso = Process()
    proceso.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    proceso.arguments = ["-x", "-k", zipGrupo.path, desempaquetado.path]
    try proceso.run()
    proceso.waitUntilExit()
    verificar(
      fm.fileExists(
        atPath: desempaquetado.appendingPathComponent("extraido0").appendingPathComponent(
          texto.lastPathComponent
        ).path), "ZIP conserva el nombre de la carpeta")
    let imagen = carpeta.appendingPathComponent("Muestra.png")
    let bmp = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 44, pixelsHigh: 29, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try bmp.representation(using: .png, properties: [:])!.write(to: imagen)
    let giro = AccionArchivo.girar.ejecutar([imagen])
    let convertido = AccionArchivo.jpeg.ejecutar([imagen])
    let rotacion = try Data(contentsOf: giro.destinos[0])
    verificar(
      giro.errores.isEmpty && convertido.errores.isEmpty
        && NSBitmapImageRep(data: rotacion)?.pixelsWide == 29,
      "Girar copia de imagen y convertir a JPEG")
    let pdf = try AccionArchivo.hacerPDF([imagen], en: carpeta, girar: false)
    let combinado = try AccionArchivo.hacerPDF([pdf, imagen], en: carpeta, girar: false)
    let rotado = try AccionArchivo.hacerPDF([combinado], en: carpeta, girar: true)
    verificar(
      PDFDocument(url: rotado)?.pageCount == 2
        && PDFDocument(url: rotado)?.page(at: 0)?.rotation == 270
        && PDFDocument(url: combinado)?.page(at: 0)?.rotation == 0,
      "Combinar PDF e imagen y girar sin tocar el original")
  }
}
