// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

extension Pruebas {
  static func probarVersion10(_ n: Navegador) throws {
    let dirV10 = raiz.appendingPathComponent("PruebaV10", isDirectory: true)
    try fm.createDirectory(at: dirV10, withIntermediateDirectories: true)
    let suiteV10 = UserDefaults(suiteName: suite + ".v10")!
    defer { suiteV10.removePersistentDomain(forName: suite + ".v10") }
    let prefsV10 = Preferencias(suiteV10)

    // 1. C1: Auto-reemplazo por symlink o misma carpeta nunca borra el origen; copia en misma carpeta duplica.
    let subC1 = dirV10.appendingPathComponent("CarpetaValiosa", isDirectory: true)
    try fm.createDirectory(at: subC1, withIntermediateDirectories: true)
    let archValioso = subC1.appendingPathComponent("Contrato.txt")
    try Data("intacto".utf8).write(to: archValioso)
    let linkPadre = dirV10.appendingPathComponent("EnlaceAlPadre")
    try fm.createSymbolicLink(at: linkPadre, withDestinationURL: dirV10)
    let resSelf = Operaciones.ejecutar(.mover(linkPadre), sobre: [subC1], politica: .reemplazar)
    verificar(
      !resSelf.errores.isEmpty && fm.fileExists(atPath: archValioso.path)
        && (try? Data(contentsOf: archValioso)) == Data("intacto".utf8),
      "C1: Mover carpeta sobre sí misma vía symlink se rechaza sin borrar el origen")

    // 2. C2: lstat detecta symlinks rotos y copyfile con COPYFILE_EXCL nunca borra destinos preexistentes.
    let roto = dirV10.appendingPathComponent("EnlaceRoto")
    try fm.createSymbolicLink(atPath: roto.path, withDestinationPath: "/ruta/que/no/existe/12345")
    verificar(
      !fm.fileExists(atPath: roto.path) && Operaciones.existeEnDisco(roto),
      "C2: Operaciones.existeEnDisco detecta symlinks rotos mediante lstat")
    let existente = dirV10.appendingPathComponent("Preexistente.txt")
    try Data("original-protegido".utf8).write(to: existente)
    var falloEEXIST = false
    do {
      try Operaciones.copiarConProgreso(
        origen: archValioso, destino: existente, permitirClon: false, cancelado: { false },
        alAvance: { _, _ in })
    } catch let e as NSError {
      falloEEXIST = e.domain == NSPOSIXErrorDomain && e.code == Int(EEXIST)
    }
    verificar(
      falloEEXIST && (try? Data(contentsOf: existente)) == Data("original-protegido".utf8),
      "C2: copyfile usa COPYFILE_EXCL y jamás elimina un archivo preexistente al fallar")

    // 3. C3: Renombrado masivo (Nombre y fecha único, cambio solo de mayúsculas, intercambio A<->B con Deshacer/Rehacer).
    let dirLote = dirV10.appendingPathComponent("Lote10", isDirectory: true)
    try fm.createDirectory(at: dirLote, withIntermediateDirectories: true)
    let fA = dirLote.appendingPathComponent("A.pdf")
    let fB = dirLote.appendingPathComponent("B.pdf")
    let fC = dirLote.appendingPathComponent("C.pdf")
    try Data("AAA".utf8).write(to: fA)
    try Data("BBB".utf8).write(to: fB)
    try Data("CCC".utf8).write(to: fC)

    var planFecha = PlanRenombreMasivo()
    planFecha.modo = .formato
    planFecha.estiloFormato = .fecha
    planFecha.nombrePersonalizado = "Informe "
    let paresFecha = planFecha.calcular(para: [fA, fB, fC])
    let nombresFecha = Set(paresFecha.map { $0.1.lowercased() })
    verificar(
      nombresFecha.count == 3,
      "C3: Renombrado masivo Formato → Nombre y fecha desambigua colisiones para múltiples archivos")

    // Cambio solo de mayúsculas (A.pdf -> a.pdf).
    let resCase = Operaciones.ejecutar(.renombrarLote([(fA, "a.pdf")]), sobre: [])
    let enDiscoMin = try fm.contentsOfDirectory(atPath: dirLote.path)
    verificar(
      resCase.errores.isEmpty && enDiscoMin.contains("a.pdf") && !enDiscoMin.contains("A.pdf")
        && (try? Data(contentsOf: fA)) == Data("AAA".utf8),
      "C3: Renombrado masivo permite cambios solo de mayúsculas en APFS")
    let resCaseVuelta = Operaciones.ejecutar(
      .renombrarLote([(dirLote.appendingPathComponent("a.pdf"), "A.pdf")]), sobre: [])
    let enDiscoMay = try fm.contentsOfDirectory(atPath: dirLote.path)
    verificar(
      resCaseVuelta.errores.isEmpty && enDiscoMay.contains("A.pdf") && !enDiscoMay.contains("a.pdf"),
      "C3: El renombrado de vuelta a mayúsculas se refleja en disco")

    // Intercambio A.pdf <-> B.pdf y Deshacer / Rehacer en dos fases.
    let resSwap = Operaciones.ejecutar(.renombrarLote([(fA, "B.pdf"), (fB, "A.pdf")]), sobre: [])
    verificar(
      resSwap.errores.isEmpty
        && (try? Data(contentsOf: fA)) == Data("BBB".utf8)
        && (try? Data(contentsOf: fB)) == Data("AAA".utf8),
      "C3: Intercambio A↔B en renombrado masivo funciona")
    let undoSwap = Operaciones.ejecutar(.deshacer(resSwap.cambios), sobre: [])
    verificar(
      undoSwap.errores.isEmpty
        && (try? Data(contentsOf: fA)) == Data("AAA".utf8)
        && (try? Data(contentsOf: fB)) == Data("BBB".utf8),
      "C3: Deshacer revierte intercambios A↔B en dos fases sin colisión")
    let redoSwap = Operaciones.ejecutar(.rehacer(undoSwap.cambios), sobre: [])
    verificar(
      redoSwap.errores.isEmpty
        && (try? Data(contentsOf: fA)) == Data("BBB".utf8)
        && (try? Data(contentsOf: fB)) == Data("AAA".utf8),
      "C3: Rehacer vuelve a aplicar intercambios A↔B en dos fases")

    // 4. Nueva carpeta auto-numerada + Deshacer creación (Traslado creado).
    let c1 = Operaciones.ejecutar(.crear(dirLote, "Carpeta sin título"), sobre: [])
    let c2 = Operaciones.ejecutar(.crear(dirLote, "Carpeta sin título"), sobre: [])
    verificar(
      c1.errores.isEmpty && c2.errores.isEmpty
        && c2.destinos.first?.lastPathComponent == "Carpeta sin título 2",
      "Nueva carpeta auto-numera nombres duplicados en vez de fallar")
    let undoCrear = Operaciones.ejecutar(.deshacer(c2.cambios), sobre: [])
    verificar(
      undoCrear.errores.isEmpty && !Operaciones.existeEnDisco(c2.destinos[0]),
      "Deshacer elimina la carpeta recién creada")

    // 5. Corte (⌘X) compartido entre ventanas distintas (EstadoCorte.compartido).
    let dirW1 = dirV10.appendingPathComponent("Ventana1", isDirectory: true)
    let dirW2 = dirV10.appendingPathComponent("Ventana2", isDirectory: true)
    try fm.createDirectory(at: dirW1, withIntermediateDirectories: true)
    try fm.createDirectory(at: dirW2, withIntermediateDirectories: true)
    let movible = dirW1.appendingPathComponent("EntreVentanas.txt")
    try Data("corte-real".utf8).write(to: movible)
    let pbCorte = NSPasteboard.withUniqueName()
    EstadoCorte.portapapeles = pbCorte
    defer {
      EstadoCorte.portapapeles = .general
      pbCorte.releaseGlobally()
    }
    let navW1 = Navegador(dirW1, prefs: prefsV10, portapapeles: pbCorte)
    let navW2 = Navegador(dirW2, prefs: prefsV10, portapapeles: pbCorte)
    navW1.entrar(); esperar(navW1)
    navW2.entrar(); esperar(navW2)
    navW1.seleccion = [movible]
    navW1.copiar(true)
    verificar(
      navW2.cortados.contains(movible),
      "Cortar en Ventana 1 comparte el estado de corte con Ventana 2")
    navW2.pegar()
    esperar(navW2)
    let enW2 = dirW2.appendingPathComponent("EntreVentanas.txt")
    verificar(
      fm.fileExists(atPath: enW2.path) && !fm.fileExists(atPath: movible.path)
        && navW1.cortados.isEmpty,
      "Pegar en Ventana 2 mueve el archivo cortado desde Ventana 1 y limpia el corte")
    navW1.detener(); navW2.detener()

    // 6. Extraer ZIP (AccionArchivo.descomprimir).
    let paraZip = dirV10.appendingPathComponent("CarpetaZip", isDirectory: true)
    try fm.createDirectory(at: paraZip, withIntermediateDirectories: true)
    try Data("contenido-zip".utf8).write(to: paraZip.appendingPathComponent("doc.txt"))
    let resZip = Operaciones.ejecutar(.accion(.comprimir), sobre: [paraZip])
    let zipURL = resZip.destinos.first
    let dirExtraer = dirV10.appendingPathComponent("ExtraerAqui", isDirectory: true)
    try fm.createDirectory(at: dirExtraer, withIntermediateDirectories: true)
    var okExtract = false
    if let zipURL {
      let zipEnDir = dirExtraer.appendingPathComponent(zipURL.lastPathComponent)
      try fm.copyItem(at: zipURL, to: zipEnDir)
      let resExt = Operaciones.ejecutar(.accion(.descomprimir), sobre: [zipEnDir])
      let extraido = resExt.destinos.first
      okExtract =
        resExt.errores.isEmpty && extraido != nil
        && (try? Data(contentsOf: extraido!.appendingPathComponent("doc.txt")))
          == Data("contenido-zip".utf8)
    }
    verificar(okExtract, "Acción Extraer aquí descomprime archivos ZIP limpiamente sin abrir Finder")

    // 7. Spotlight PDF busca tanto nombre como contenido (kMDItemTextContent).
    let predPDF = BuscadorSpotlight.predicado(texto: "12345678", filtro: .pdf).predicateFormat
    verificar(
      predPDF.contains("kMDItemTextContent") && predPDF.contains("kMDItemFSName")
        && predPDF.contains("com.adobe.pdf"),
      "Filtro PDF de Spotlight busca por nombre y texto completo dentro del PDF")

    // 8. Info en volúmenes (sin enumeración recursiva) y en paquetes (.rtfd con tamaño real).
    let navInfo = Navegador(dirV10, prefs: prefsV10)
    let modVol = ModeloInfo([URL(fileURLWithPath: "/", isDirectory: true)], navegador: navInfo)
    modVol.recargar()
    let limVol = Date().addingTimeInterval(3)
    while modVol.capacidadVolumen == nil && Date() < limVol {
      RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
    verificar(
      modVol.esVolumen && !modVol.calculando && modVol.capacidadVolumen != nil
        && modVol.disponibleVolumen != nil,
      "Info en volúmenes (/) muestra capacidad y espacio libre sin enumerar todo el disco")

    let paq = dirV10.appendingPathComponent("Nota.rtfd", isDirectory: true)
    try fm.createDirectory(at: paq, withIntermediateDirectories: true)
    try Data(repeating: 0x33, count: 16_384).write(to: paq.appendingPathComponent("TXT.rtf"))
    let entradaPaq = try Entrada.leer(dirV10, ocultos: false).first { $0.url.clave == paq.clave }
    verificar(entradaPaq?.esPaquete == true, "Entrada detecta paquetes (.rtfd/.app)")
    let modPaq = ModeloInfo([paq], navegador: navInfo)
    modPaq.recargar()
    let limPaq = Date().addingTimeInterval(3)
    while (modPaq.calculando || modPaq.tamanoTexto.isEmpty) && Date() < limPaq {
      RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
    verificar(
      !modPaq.calculando && (modPaq.tamanoTexto.contains("16.384") || modPaq.tamanoTexto.contains("16,384") || modPaq.tamanoTexto.contains("16384")),
      "Info calcula el tamaño real de paquetes en vez de mostrar 0 bytes")

    // 9. Ciclo de vida, pestañas cerradas (⇧⌘T), reordenamiento, guardarPredeterminadaSinLimpiar y recuento con bytes.
    let appV10 = Aplicacion()
    verificar(
      !appV10.applicationShouldTerminateAfterLastWindowClosed(NSApp),
      "Cerrar la última ventana mantiene viva la aplicación (sin apagar la integración con Finder)")

    navInfo.entrar(); esperar(navInfo)
    navInfo.abrirPestana(dirLote, reutilizar: false); esperar(navInfo)
    navInfo.abrirPestana(dirW1, reutilizar: false); esperar(navInfo)
    navInfo.moverPestana(de: 2, a: 0)
    verificar(
      navInfo.pestanas[0].actual.url.clave == dirW1.clave,
      "Arrastrar pestañas reordena correctamente")
    navInfo.cerrar(0)
    verificar(navInfo.tienePestanasCerradas, "Cerrar pestaña la registra en el historial cerrado")
    navInfo.reabrirPestanaCerrada(); esperar(navInfo)
    verificar(
      navInfo.url.clave == dirW1.clave,
      "Reabrir pestaña cerrada (⇧⌘T) restaura la última pestaña cerrada")

    navInfo.ordenar(.tamano)
    let vistaPropia = navInfo.vista
    var def = navInfo.prefs.predeterminada
    def.alturaFila = 28
    navInfo.guardarPredeterminadaSinLimpiar(def)
    verificar(
      navInfo.prefs.predeterminada.alturaFila == 28 && navInfo.vista.columna == vistaPropia.columna,
      "Ajustar valores por defecto en Apariencia no borra la vista personalizada de la carpeta abierta")

    // Algunas regiones agrupan los miles sólo a partir de cinco cifras.
    let rec = Idioma.recuento(12345, seleccion: 2, bytesSeleccion: 4_200_000)
    verificar(
      rec.contains("12" + (Idioma.locale.groupingSeparator ?? ".") + "345") && rec.contains("MB"),
      "Idioma.recuento agrupa miles y muestra el tamaño total de los elementos seleccionados")

    // 10. Capturas visuales de las pantallas ajustadas en 1.0 (Ajustes Integración/Lateral, Info Volumen, Ir a carpeta, Renombre masivo).
    GestorAjustes.compartido.abrir(navegador: navInfo)
    if let wa = GestorAjustes.compartido.ventanaActual {
      GestorAjustes.compartido.seleccionar(.integracion, animado: false)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      let h1 = wa.contentView!.superview!
      let r1 = h1.bitmapImageRepForCachingDisplay(in: h1.bounds)!
      h1.cacheDisplay(in: h1.bounds, to: r1)
      try r1.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ajustes-integracion-v10.png"))

      GestorAjustes.compartido.seleccionar(.lateral, animado: false)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      let h2 = wa.contentView!.superview!
      let r2 = h2.bitmapImageRepForCachingDisplay(in: h2.bounds)!
      h2.cacheDisplay(in: h2.bounds, to: r2)
      try r2.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ajustes-lateral-v10.png"))
    } else { verificar(false, "La ventana de Ajustes existe para capturarla") }
    GestorAjustes.compartido.cerrar()

    GestorInfo.compartido.abrir([URL(fileURLWithPath: "/", isDirectory: true)], navegador: navInfo)
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    if let wv = GestorInfo.compartido.ventanaAbierta(para: URL(fileURLWithPath: "/", isDirectory: true)) {
      let hv = wv.contentView!.superview!
      let rv = hv.bitmapImageRepForCachingDisplay(in: hv.bounds)!
      hv.cacheDisplay(in: hv.bounds, to: rv)
      try rv.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("info-volumen-v10.png"))
    } else { verificar(false, "La ventana de Info del volumen existe para capturarla") }
    GestorInfo.compartido.cerrarTodas()

    GestorIrRuta.compartido.abrir(navegador: navInfo)
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    if let wir = NSApp.windows.first(where: { $0 is VentanaIrRuta }) {
      let hir = wir.contentView!.superview!
      let rir = hir.bitmapImageRepForCachingDisplay(in: hir.bounds)!
      hir.cacheDisplay(in: hir.bounds, to: rir)
      try rir.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ir-carpeta-v10.png"))
    } else { verificar(false, "La ventana Ir a la carpeta existe para capturarla") }
    GestorIrRuta.compartido.cerrar()

    GestorRenombreMasivo.compartido.abrir([fA, fB, fC], navegador: navInfo)
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    if let wren = NSApp.windows.first(where: { $0 is VentanaRenombreMasivo }) {
      let hren = wren.contentView!.superview!
      let rren = hren.bitmapImageRepForCachingDisplay(in: hren.bounds)!
      hren.cacheDisplay(in: hren.bounds, to: rren)
      try rren.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("renombre-v10.png"))
    } else { verificar(false, "La ventana de renombrado masivo existe para capturarla") }
    GestorRenombreMasivo.compartido.cerrar()
    navInfo.detener()

    // Captura de la ventana Acerca de.
    GestorAcercaDe.compartido.abrir(grafito: false)
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    verificar(GestorAcercaDe.compartido.ventana?.isVisible == true, "La ventana Acerca de se abre")
    if let wac = GestorAcercaDe.compartido.ventana {
      let hac = wac.contentView!.superview!
      let rac = hac.bitmapImageRepForCachingDisplay(in: hac.bounds)!
      hac.cacheDisplay(in: hac.bounds, to: rac)
      try rac.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("acerca-de.png"))
      wac.close()
    } else { verificar(false, "La ventana Acerca de existe para capturarla") }

    // 11. Cadenas v1.0 completas y consistentes en inglés británico y español.
    let enDict =
      NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings"))
      as? [String: String] ?? [:]
    let esDict =
      NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings"))
      as? [String: String] ?? [:]
    verificar(
      Set(enDict.keys) == Set(esDict.keys)
        && enDict["Lectura y escritura"] == "Read & Write"
        && enDict["Reabrir pestaña cerrada"] == "Reopen Closed Tab"
        && enDict["Extraer aquí"] == "Extract Here"
        && enDict["Usar Bespoke Files como visor permanente…"] == "Use Bespoke Files as Permanent Viewer…"
        && enDict["Abrir al iniciar sesión"] == "Open at login",
      "Cadenas v1.0 completas y consistentes en inglés británico y español")
  }
}
