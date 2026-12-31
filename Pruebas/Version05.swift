// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion05(_ n: Navegador) throws {
    // 1. Filtro estricto de miniaturas: solo fotos y videos, nunca PDF/Office/texto ni archivos en la nube.
    for ext in ["jpg", "jpeg", "png", "heic", "webp", "mp4", "mov"] {
      verificar(
        Miniaturas.esFotoOVideo(URL(fileURLWithPath: "/tmp/muestra.\(ext)")),
        "Miniaturas habilitadas para .\(ext)")
    }
    for ext in ["pdf", "docx", "xlsx", "pptx", "txt", "md", "zip", ""] {
      verificar(
        !Miniaturas.esFotoOVideo(URL(fileURLWithPath: "/tmp/doc" + (ext.isEmpty ? "" : ".\(ext)"))),
        "Miniaturas excluyen .\(ext.isEmpty ? "sin-ext" : ext)")
    }

    let dirV5 = raiz.appendingPathComponent("PruebaV5", isDirectory: true)
    try fm.createDirectory(at: dirV5, withIntermediateDirectories: true)
    let foto = dirV5.appendingPathComponent("Foto.png")
    let bmp = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bmp.setColor(.systemTeal, atX: 10, y: 10)
    try bmp.representation(using: .png, properties: [:])!.write(to: foto)

    let entradaEnNube = Entrada(
      url: foto, carpeta: false, esAlias: false, esEnlace: false, fecha: Date(), creacion: Date(),
      adicion: Date(), bytes: 100, clase: "PNG", nube: .enNube)
    var nubeNotificada = false
    let primeraNube = Miniaturas.compartido.imagen(
      para: entradaEnNube, tamano: 58, alListo: { nubeNotificada = true })
    let limNube = Date().addingTimeInterval(1.5)
    while !nubeNotificada && Date() < limNube {
      RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
    verificar(
      primeraNube == nil && !nubeNotificada
        && Miniaturas.compartido.imagen(para: entradaEnNube, tamano: 58, alListo: {}) == nil,
      "Miniaturas nunca descargan archivos solo en la nube: no se lanza ninguna generación ni llega aviso en 1,5 s")

    let entradaLocal = Entrada(
      url: foto, carpeta: false, esAlias: false, esEnlace: false, fecha: Date(), creacion: Date(),
      adicion: Date(), bytes: 100, clase: "PNG", nube: .ninguno)
    var recibida = false
    if Miniaturas.compartido.imagen(para: entradaLocal, tamano: 58, alListo: { recibida = true }) != nil {
      recibida = true
    } else {
      let lim = Date().addingTimeInterval(3)
      while !recibida && Date() < lim { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }
    verificar(
      recibida && Miniaturas.compartido.imagen(para: entradaLocal, tamano: 58, alListo: {}) != nil,
      "QLThumbnailGenerator genera y cachea miniatura real de foto")

    // 2. Atributo com.google.drivefs.item-id#S y acciones de Google Drive en el menú contextual.
    let dirDriveSim = dirV5.appendingPathComponent("Library/CloudStorage/GoogleDrive-test", isDirectory: true)
    try fm.createDirectory(at: dirDriveSim, withIntermediateDirectories: true)
    let simDrive = dirDriveSim.appendingPathComponent("ContratoDrive.docx")
    try Data("drive".utf8).write(to: simDrive)
    let fakeID = "1AbC_dEf-1234567890"
    let bytesID = Array(fakeID.utf8)
    let rc = setxattr(simDrive.path, "com.google.drivefs.item-id#S", bytesID, bytesID.count, 0, 0)
    verificar(
      rc == 0 && Nube.driveID(simDrive) == fakeID
        && Nube.enlaceDrive(simDrive)?.absoluteString == "https://drive.google.com/open?id=\(fakeID)",
      "Lectura de com.google.drivefs.item-id#S y enlace web de Google Drive")

    let suiteV5 = UserDefaults(suiteName: suite + ".v5")!
    defer { suiteV5.removePersistentDomain(forName: suite + ".v5") }
    let prefsV5 = Preferencias(suiteV5)
    let nav = Navegador(dirDriveSim, prefs: prefsV5)
    let win = crearVentana(nav, guardar: false)
    nav.entrar()
    esperar(nav)
    nav.seleccion = [simDrive]
    let menuDrive = nav.contextual()
    verificar(
      menuDrive.item(withTitle: tr("Abrir en Google Drive")) != nil
        && menuDrive.item(withTitle: tr("Copiar enlace de Google Drive")) != nil
        && menuDrive.item(withTitle: tr("Mostrar en Finder")) != nil,
      "Menú contextual en Drive ofrece abrir/copiar enlace y Mostrar en Finder")
    nav.ir(dirV5)
    esperar(nav)

    // 3. Retrocompatibilidad de Presentacion v0.1 + columnas opcionales y redimensionables.
    let jsonViejo = Data(#"{"iconos":true,"columna":"Modificación","ascendente":false}"#.utf8)
    let decodificada = try JSONDecoder().decode(Presentacion.self, from: jsonViejo)
    verificar(
      decodificada.iconos && decodificada.columna == .fecha && !decodificada.ascendente
        && decodificada.carpetasArriba && decodificada.fechasRelativas
        && decodificada.alturaFila == 24 && decodificada.tamanoIcono == 58
        && decodificada.miniaturas && decodificada.columnasVisibles == [.fecha, .tamano, .clase],
      "Preferencias antiguas de Presentacion decodifican con valores por defecto intactos")

    nav.alternarColumna(.creacion, visible: true)
    nav.alternarColumna(.adicion, visible: true)
    nav.definirAnchoColumna(.fecha, ancho: 210)
    let tabla = Tabla(ancho: 1100, visibles: nav.vista.columnasVisibles, anchos: nav.anchosColumna)
    verificar(
      tabla.activas.contains(.creacion) && tabla.activas.contains(.adicion)
        && tabla.medida(.fecha) == 210,
      "Columnas opcionales y redimensionamiento se reflejan en Tabla")
    nav.definirAnchoColumna(.fecha, ancho: 20)
    verificar(nav.anchosColumna[Columna.fecha.rawValue] == 72, "Ancho mínimo de columna acotado a 72 pt")
    nav.restablecerAnchosColumna()
    verificar(nav.anchosColumna.isEmpty, "Restablecer anchos de columna limpia el guardado")

    // 4. Opciones de visualización (⌘J): carpetas primero, fechas absolutas, predeterminado y captura.
    let sub = dirV5.appendingPathComponent("ZZZ_Carpeta", isDirectory: true)
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    nav.cargar()
    esperar(nav)
    verificar(nav.visibles.first?.carpeta == true, "Carpetas arriba por defecto")
    nav.actualizarVista { $0.carpetasArriba = false }
    nav.reordenarActual()
    verificar(nav.visibles.first?.carpeta == false, "Desactivar Carpetas primero mezcla por orden alfabético")
    nav.actualizarVista { $0.carpetasArriba = true }
    nav.reordenarActual()

    let ahora = Date()
    let (relFecha, absFecha) = (
      Fechas.actual.mostrar(ahora, ahora: ahora), Fechas.actual.mostrar(ahora, relativa: false)
    )
    let partes = Calendar.current.dateComponents([.year, .day, .minute], from: ahora)
    verificar(
      relFecha == tr("Ahora") && absFecha.contains(String(partes.year!))
        && absFecha.contains(String(partes.day!))
        && absFecha.contains(String(format: "%02d", partes.minute!)),
      "Fechas absolutas cuando fechasRelativas es false")

    nav.actualizarVista { $0.alturaFila = 30; $0.tamanoIcono = 72 }
    nav.guardarPredeterminada(nav.vista)
    let otraCarpeta = dirV5.appendingPathComponent("Otra", isDirectory: true)
    try fm.createDirectory(at: otraCarpeta, withIntermediateDirectories: true)
    verificar(
      prefsV5[otraCarpeta].alturaFila == 30 && prefsV5[otraCarpeta].tamanoIcono == 72,
      "Usar como predeterminado aplica a carpetas sin ajuste propio")

    GestorVista.compartido.abrir(navegador: nav)
    verificar(GestorVista.compartido.estaAbierta, "Panel flotante de Opciones de visualización (⌘J) abre")
    if let wv = NSApp.windows.first(where: { $0 is VentanaOpcionesVista }) {
      func capturarOpciones(_ nombre: String) throws {
        wv.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        let host = wv.contentView!.superview!
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(
          to: raiz.deletingLastPathComponent().appendingPathComponent(nombre + ".png"))
      }
      try capturarOpciones("opciones-vista")
      nav.actualizarVista { $0.alturaFila = 28 }
      verificar(prefsV5.tienePersonalizada(nav.url), "El primer cambio en ⌘J crea una vista propia")
      try capturarOpciones("opciones-propia")
      nav.restablecerVistaCarpeta()
      verificar(!prefsV5.tienePersonalizada(nav.url) && nav.vista.alturaFila == 30,
        "Restablecer en ⌘J recupera la vista predeterminada")
    } else { verificar(false, "La ventana de Opciones de visualización existe para capturarla") }
    GestorVista.compartido.cerrar()
    verificar(!GestorVista.compartido.estaAbierta, "Panel ⌘J cierra limpiamente")

    // 5. Ventana de Ajustes (⌘,) y personalización global + barra lateral.
    GestorAjustes.compartido.abrir(navegador: nav)
    verificar(GestorAjustes.compartido.estaAbierta, "Ventana de Ajustes (⌘,) abre")
    if let wa = GestorAjustes.compartido.ventanaActual {
      wa.contentView?.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      let host = wa.contentView!.superview!
      let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ajustes.png"))
    } else { verificar(false, "La ventana de Ajustes existe para capturarla") }
    nav.actualizarAjustes { a in
      a.tipografia = .sistema
      a.tamanoLetra = 15
      a.filasAlternas = false
      a.enterRenombra = true
      a.confirmarPapelera = false
      a.seccionesOcultas = [.red]
    }
    let recargado = AjustesApp.leer(suiteV5)
    verificar(
      recargado.tipografia == .sistema && recargado.tamanoLetra == 15
        && !recargado.filasAlternas && recargado.enterRenombra && !recargado.confirmarPapelera
        && !nav.gruposVisibles.contains(.red),
      "Ajustes globales y secciones ocultas persisten en UserDefaults")

    let fav0 = nav.favoritos[0]
    let filaFav = FilaLateral(.favoritos, fav0)
    nav.lateral.definirSimbolo(filaFav, "star")
    nav.lateral.definirColor(filaFav, 0xff7b72)
    let lateralRec = AjustesLateral.leer(suiteV5)
    verificar(
      lateralRec.simbolo(.favoritos, fav0) == "star" && lateralRec.color(.favoritos, fav0) == 0xff7b72,
      "Ícono y color personalizados de la barra lateral persisten")
    GestorAjustes.compartido.cerrar()

    // 6. Menú principal incluye ⌘, (Ajustes) y ⌘J (Opciones de visualización).
    let barra = nav.menuPrincipal()
    let mApp = barra.items.first { $0.title == "Bespoke Files" }!.submenu!
    let mVer = barra.items.first { $0.title == tr("Visualización") }!.submenu!
    verificar(
      mApp.item(withTitle: tr("Ajustes…"))?.keyEquivalent == ","
        && mVer.item(withTitle: tr("Mostrar opciones de visualización"))?.keyEquivalent == "j",
      "Menú principal expone Ajustes (⌘,) y Opciones de visualización (⌘J)")

    // 7. Lectura real de estado de nube en Google Drive (solo si --unidades).
    if CommandLine.arguments.contains("--unidades"),
      let drive = Ubicacion.nube().first(where: { $0.simbolo == "drive" })
    {
      let myDrive = drive.url.appendingPathComponent("My Drive")
      let target = fm.fileExists(atPath: myDrive.path) ? myDrive : drive.url
      if let entradas = try? Entrada.leer(target, ocultos: false), !entradas.isEmpty {
        let conNube = entradas.filter { $0.nube != .ninguno }.count
        let conID = entradas.prefix(5).filter { Nube.driveID($0.url) != nil }.count
        verificar(
          conNube > 0 && conID > 0,
          "Lectura real de Google Drive detecta estado de sincronización (\(conNube)/\(entradas.count)) e IDs (\(conID)/5)")
      }
    }

    nav.detener()
    win.close()

    // 8. Cadenas v0.5 completas en inglés y español.
    let enDict = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings")) as? [String: String] ?? [:]
    let esDict = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings")) as? [String: String] ?? [:]
    verificar(
      Set(enDict.keys) == Set(esDict.keys)
        && enDict["Ajustes…"] == "Settings…"
        && enDict["Mostrar opciones de visualización"] == "Show View Options"
        && enDict["Descargar ahora"] == "Download Now"
        && enDict["Quitar descarga"] == "Remove Download"
        && enDict["Abrir en Google Drive"] == "Open in Google Drive"
        && enDict["Mostrar en Finder"] == "Reveal in Finder",
      "Cadenas v0.5 completas y consistentes en inglés y español")
  }
}
