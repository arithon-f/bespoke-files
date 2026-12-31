// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion06(_ n: Navegador) throws {
    let dirV6 = raiz.appendingPathComponent("PruebaV6", isDirectory: true)
    try fm.createDirectory(at: dirV6, withIntermediateDirectories: true)
    let suiteV6 = UserDefaults(suiteName: suite + ".v6")!
    defer { suiteV6.removePersistentDomain(forName: suite + ".v6") }
    let prefsV6 = Preferencias(suiteV6)

    // 1. Resolución de symlinks de carpetas (como ~/<cuenta> - Google Drive).
    let realDir = dirV6.appendingPathComponent("DriveReal", isDirectory: true)
    try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
    try Data("ok".utf8).write(to: realDir.appendingPathComponent("Doc.txt"))
    let symlinkDir = dirV6.appendingPathComponent("Acceso - Google Drive")
    try fm.createSymbolicLink(at: symlinkDir, withDestinationURL: realDir)
    let nav = Navegador(dirV6, prefs: prefsV6)
    let win = crearVentana(nav, guardar: false)
    nav.entrar()
    esperar(nav)
    nav.ir(symlinkDir)
    esperar(nav)
    verificar(
      nav.url.clave == realDir.clave && nav.visibles.count == 1 && nav.error == nil,
      "Navegar a un symlink de carpeta resuelve el destino real sin error")

    if CommandLine.arguments.contains("--unidades") {
      let home = fm.homeDirectoryForCurrentUser
      if let linkDrive = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil))?
        .first(where: { $0.lastPathComponent.hasSuffix(" - Google Drive") })
      {
        let resuelta = Entrada.resolverCarpeta(linkDrive)
        verificar(
          resuelta.path.contains("/Library/CloudStorage/GoogleDrive-"),
          "Symlink real de Google Drive en home resuelve a CloudStorage")
      }
      if let drive = Ubicacion.nube().first(where: { $0.simbolo == "drive" }) {
        let myDrive = drive.url.appendingPathComponent("My Drive")
        let target = fm.fileExists(atPath: myDrive.path) ? myDrive : drive.url
        if let entradas = try? Entrada.leer(target, ocultos: false) {
          let carpetasDescargadas = entradas.filter { $0.carpeta && $0.nube == .descargado }.count
          verificar(
            carpetasDescargadas == 0,
            "Carpetas en Google Drive nunca muestran insignia falsa de descargadas")
        }
      }
    }

    let antiguos = try JSONDecoder().decode(AjustesApp.self, from: Data("{}".utf8))
    verificar(!antiguos.seccionesCompactas, "La barra lateral conserva la separación original al actualizar")
    nav.actualizarAjustes { $0.seccionesCompactas = true }
    verificar(AjustesApp.leer(suiteV6).seccionesCompactas, "La separación compacta se guarda")
    nav.actualizarAjustes { $0.seccionesCompactas = false }
    verificar(!antiguos.barraPestanasSiempre && antiguos.fundirCarpetas,
      "Las preferencias anteriores conservan la navegación y la barra automática")
    nav.actualizarAjustes { $0.barraPestanasSiempre = true; $0.fundirCarpetas = false }
    verificar(nav.muestraPestanas && nav.tituloCerrar == tr("Cerrar ventana")
      && !AjustesApp.leer(suiteV6).fundirCarpetas && AjustesApp.leer(suiteV6).barraPestanasSiempre,
      "La barra permanente con una pestaña mantiene Cerrar ventana y ambas preferencias se guardan")
    nav.actualizarAjustes { $0.barraPestanasSiempre = false; $0.fundirCarpetas = true }
    var pred = prefsV6.predeterminada
    pred.mostrarColumna(.creacion, visible: true)
    pred.mostrarColumna(.clase, visible: false)
    pred.iconos = true
    pred.ordenar(.fecha)
    nav.guardarPredeterminadaSinLimpiar(pred)
    verificar(nav.vista == pred && pred.columnasVisibles == [.fecha, .creacion, .tamano]
      && !pred.ascendente, "Las carpetas sin vista propia reciben modo, columnas y orden de Ajustes")
    nav.elegirOrden(.fecha)
    verificar(!nav.vista.ascendente, "Elegir el orden activo en un menú no invierte el sentido")

    // 2. Ajustes nativos con NSToolbar estilo Mimestream (.preference).
    GestorAjustes.compartido.abrir(navegador: nav)
    if let wa = GestorAjustes.compartido.ventanaActual {
      verificar(
        wa.toolbarStyle == .preference && wa.toolbar?.items.count == 5,
        "Ajustes usa NSToolbar nativo estilo preference con 5 pestañas")
      GestorAjustes.compartido.seleccionar(.vista, animado: false)
      RunLoop.main.run(until: Date().addingTimeInterval(0.2))
      let marco = wa.contentView!.superview!
      let imagen = marco.bitmapImageRepForCachingDisplay(in: marco.bounds)!
      marco.cacheDisplay(in: marco.bounds, to: imagen)
      try imagen.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ajustes-vista.png"))
      verificar(wa.title == tr("Vista"), "Vista tiene su propia pestaña en Ajustes")
      GestorAjustes.compartido.seleccionar(.apariencia, animado: false)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      verificar(
        wa.title == tr("Apariencia"),
        "Cambiar pestaña en Ajustes actualiza el título nativo de la ventana")
      let host = wa.contentView!.superview!
      let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ajustes-apariencia.png"))
    } else { verificar(false, "La ventana de Ajustes existe para comprobar su barra y capturarla") }
    GestorAjustes.compartido.cerrar()

    // 3. Cola de operaciones con progreso y cancelación.
    let cola = ColaOperaciones.compartida
    let dirCola = dirV6.appendingPathComponent("Cola", isDirectory: true)
    try fm.createDirectory(at: dirCola, withIntermediateDirectories: true)
    let cargaCola = Data(repeating: 0x41, count: 2 * 1024 * 1024)
    let colaOrig1 = dirCola.appendingPathComponent("uno.bin")
    let colaOrig2 = dirCola.appendingPathComponent("dos.bin")
    try cargaCola.write(to: colaOrig1)
    try cargaCola.write(to: colaOrig2)
    // Tarea completada: copia real de dos archivos; el avance sale de los bytes realmente copiados.
    let colaDestOK = dirCola.appendingPathComponent("OK", isDirectory: true)
    try fm.createDirectory(at: colaDestOK, withIntermediateDirectories: true)
    let tareaOK = cola.encolar(titulo: "Prueba cola", total: 2, bytesTotales: Int64(cargaCola.count * 2)) { t in
      var bytes: Int64 = 0
      for (i, o) in [colaOrig1, colaOrig2].enumerated() {
        _ = try? Operaciones.copiarConProgreso(
          origen: o, destino: colaDestOK.appendingPathComponent(o.lastPathComponent),
          cancelado: { t.estaCancelada }
        ) { delta, nombre in
          bytes += delta
          t.registrarProgreso(completados: i, bytesHechos: bytes, elemento: nombre)
        }
        t.registrarProgreso(completados: i + 1, bytesHechos: bytes, elemento: o.lastPathComponent, forzarUI: true)
      }
    }
    let limCola = Date().addingTimeInterval(5)
    while tareaOK.estado.activa && Date() < limCola {
      RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    verificar(
      tareaOK.estado == .completada && tareaOK.completados == 2
        && tareaOK.bytesHechos == Int64(cargaCola.count * 2)
        && (try? Data(contentsOf: colaDestOK.appendingPathComponent("uno.bin"))) == cargaCola
        && (try? Data(contentsOf: colaDestOK.appendingPathComponent("dos.bin"))) == cargaCola,
      "Cola ejecuta y completa tareas: los bytes y los elementos contados son los copiados en disco")
    // Tarea cancelada a mitad: el primer archivo se copia, la tarea se cancela desde el hilo principal
    // mientras el trabajo espera, y el segundo no debe llegar a copiarse.
    let colaDestCanc = dirCola.appendingPathComponent("Cancelada", isDirectory: true)
    try fm.createDirectory(at: colaDestCanc, withIntermediateDirectories: true)
    let primeroCopiado = DispatchSemaphore(value: 0)
    let yaCancelada = DispatchSemaphore(value: 0)
    let tareaCanc = cola.encolar(titulo: "Cancelable", total: 2, bytesTotales: Int64(cargaCola.count * 2)) { t in
      for (i, o) in [colaOrig1, colaOrig2].enumerated() {
        if i == 1 {
          primeroCopiado.signal()
          _ = yaCancelada.wait(timeout: .now() + 5)
        }
        _ = try? Operaciones.copiarConProgreso(
          origen: o, destino: colaDestCanc.appendingPathComponent(o.lastPathComponent),
          cancelado: { t.estaCancelada }
        ) { delta, nombre in
          t.registrarProgreso(completados: i, bytesHechos: Int64(cargaCola.count), elemento: nombre)
        }
        if t.estaCancelada { break }
        t.registrarProgreso(completados: i + 1, bytesHechos: Int64(cargaCola.count), elemento: o.lastPathComponent, forzarUI: true)
      }
    }
    verificar(primeroCopiado.wait(timeout: .now() + 5) == .success, "La tarea cancelable llegó a copiar su primer archivo")
    tareaCanc.cancelar()
    yaCancelada.signal()
    let limCanc = Date().addingTimeInterval(5)
    while tareaCanc.estado.activa && Date() < limCanc {
      RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    verificar(
      tareaCanc.estado == .cancelada && tareaCanc.completados == 1
        && (try? Data(contentsOf: colaDestCanc.appendingPathComponent("uno.bin"))) == cargaCola
        && !fm.fileExists(atPath: colaDestCanc.appendingPathComponent("dos.bin").path),
      "Cancelación de tarea de cola detiene la operación real: queda cancelada y el segundo archivo no se copia")
    cola.limpiarTerminadas()

    // 4. Conflictos completos: Reemplazar archivo y Combinar carpetas.
    let origenConf = dirV6.appendingPathComponent("OrigenConf", isDirectory: true)
    let destConf = dirV6.appendingPathComponent("DestConf", isDirectory: true)
    try fm.createDirectory(at: origenConf, withIntermediateDirectories: true)
    try fm.createDirectory(at: destConf, withIntermediateDirectories: true)
    let fOrig = origenConf.appendingPathComponent("Nota.txt")
    let fDest = destConf.appendingPathComponent("Nota.txt")
    try Data("nuevo".utf8).write(to: fOrig)
    try Data("viejo".utf8).write(to: fDest)
    let resReemp = Operaciones.ejecutar(.copiar(destConf), sobre: [fOrig], politica: .reemplazar)
    verificar(
      resReemp.errores.isEmpty && (try? Data(contentsOf: fDest)) == Data("nuevo".utf8)
        && (try? Data(contentsOf: fOrig)) == Data("nuevo".utf8)
        && (try? fm.contentsOfDirectory(atPath: destConf.path)) == ["Nota.txt"],
      "Conflicto Reemplazar deja el contenido del origen, sin tocarlo y sin restos en el destino")

    let cOrig = origenConf.appendingPathComponent("Paquete", isDirectory: true)
    let cDest = destConf.appendingPathComponent("Paquete", isDirectory: true)
    try fm.createDirectory(at: cOrig, withIntermediateDirectories: true)
    try fm.createDirectory(at: cDest, withIntermediateDirectories: true)
    try Data("solo-origen".utf8).write(to: cOrig.appendingPathComponent("A.txt"))
    try Data("solo-dest".utf8).write(to: cDest.appendingPathComponent("B.txt"))
    try Data("actualizado".utf8).write(to: cOrig.appendingPathComponent("Comun.txt"))
    try Data("anterior".utf8).write(to: cDest.appendingPathComponent("Comun.txt"))
    let resMix = Operaciones.ejecutar(.copiar(destConf), sobre: [cOrig], politica: .reemplazar)
    verificar(
      resMix.errores.isEmpty
        && fm.fileExists(atPath: cDest.appendingPathComponent("A.txt").path)
        && fm.fileExists(atPath: cDest.appendingPathComponent("B.txt").path)
        && (try? Data(contentsOf: cDest.appendingPathComponent("Comun.txt"))) == Data("actualizado".utf8),
      "Conflicto Combinar fusiona carpetas conservando ambos lados y actualizando coincidencias")

    // 5. Renombrado masivo (Reemplazar, Añadir, Formato + intercambio A<->B) y Deshacer/Rehacer.
    let dirLote = dirV6.appendingPathComponent("Lote", isDirectory: true)
    try fm.createDirectory(at: dirLote, withIntermediateDirectories: true)
    let l1 = dirLote.appendingPathComponent("Informe_01.txt")
    let l2 = dirLote.appendingPathComponent("Informe_02.txt")
    try Data("1".utf8).write(to: l1)
    try Data("2".utf8).write(to: l2)
    var plan = PlanRenombreMasivo()
    plan.modo = .reemplazar
    plan.buscar = "Informe"
    plan.reemplazo = "Reporte"
    let pares = plan.calcular(para: [l1, l2])
    verificar(
      pares.map { $0.1 } == ["Reporte_01.txt", "Reporte_02.txt"],
      "PlanRenombreMasivo calcula reemplazo preservando extensiones")
    let resLote = Operaciones.ejecutar(.renombrarLote(pares), sobre: [])
    let trasLote = try fm.contentsOfDirectory(atPath: dirLote.path).sorted()
    verificar(
      resLote.errores.isEmpty && trasLote == ["Reporte_01.txt", "Reporte_02.txt"],
      "Renombrado masivo aplica en disco")
    let resUndo = Operaciones.ejecutar(.deshacer(resLote.cambios), sobre: [])
    let trasUndo = try fm.contentsOfDirectory(atPath: dirLote.path).sorted()
    verificar(
      resUndo.errores.isEmpty && trasUndo == ["Informe_01.txt", "Informe_02.txt"]
        && (try? Data(contentsOf: l1)) == Data("1".utf8) && (try? Data(contentsOf: l2)) == Data("2".utf8),
      "Deshacer revierte renombrado masivo: todos los nombres viejos vuelven y los nuevos desaparecen")
    let resRedo = Operaciones.ejecutar(.rehacer(resUndo.cambios), sobre: [])
    let trasRedo = try fm.contentsOfDirectory(atPath: dirLote.path).sorted()
    verificar(
      resRedo.errores.isEmpty && trasRedo == ["Reporte_01.txt", "Reporte_02.txt"]
        && (try? Data(contentsOf: dirLote.appendingPathComponent("Reporte_01.txt"))) == Data("1".utf8)
        && (try? Data(contentsOf: dirLote.appendingPathComponent("Reporte_02.txt"))) == Data("2".utf8),
      "Rehacer vuelve a aplicar el renombrado masivo: todos los nombres nuevos, ninguno viejo")

    // 6. Nueva carpeta con la selección.
    let sel1 = dirLote.appendingPathComponent("Reporte_01.txt")
    let sel2 = dirLote.appendingPathComponent("Reporte_02.txt")
    let resGrupo = Operaciones.ejecutar(.carpetaConSeleccion(dirLote, "Agrupados"), sobre: [sel1, sel2])
    let nuevaDir = dirLote.appendingPathComponent("Agrupados")
    verificar(
      resGrupo.errores.isEmpty
        && fm.fileExists(atPath: nuevaDir.appendingPathComponent("Reporte_01.txt").path)
        && fm.fileExists(atPath: nuevaDir.appendingPathComponent("Reporte_02.txt").path),
      "Nueva carpeta con la selección agrupa los elementos elegidos")

    // 7. Papelera: registro de origen y Sacar de la Papelera (Put Back).
    let dirTrashSim = dirV6.appendingPathComponent("TrashSim", isDirectory: true)
    try fm.createDirectory(at: dirTrashSim, withIntermediateDirectories: true)
    let enTrash = dirTrashSim.appendingPathComponent("Rescatable.txt")
    try Data("rescate".utf8).write(to: enTrash)
    let origRescate = dirV6.appendingPathComponent("Rescatable.txt")
    Papelera.registrar(origen: origRescate, enPapelera: enTrash, defaults: suiteV6)
    let resPutBack = Operaciones.ejecutar(
      .sacarDePapelera, sobre: [enTrash], politica: .conservar, defaults: suiteV6)
    verificar(
      resPutBack.errores.isEmpty && fm.fileExists(atPath: origRescate.path)
        && !fm.fileExists(atPath: enTrash.path),
      "Sacar de la Papelera devuelve el archivo a su carpeta original")

    // 8. Spotlight por defecto en carpeta actual + predicados + captura de barra de búsqueda.
    nav.ir(a)
    esperar(nav)
    verificar(nav.alcanceBusqueda == .carpeta, "Búsqueda Spotlight parte siempre en la carpeta actual")
    let marcas: [FiltroBusqueda: [String]] = [
      .todos: ["kMDItemFSName", "kMDItemTextContent"], .nombre: ["kMDItemFSName"],
      .carpetas: ["kMDItemFSName", "public.folder"],
      .pdf: ["kMDItemFSName", "kMDItemTextContent", "com.adobe.pdf"],
      .imagenes: ["kMDItemFSName", "public.image"],
      .word: ["kMDItemFSName", "kMDItemTextContent", "*.docx"],
    ]
    verificar(marcas.count == FiltroBusqueda.allCases.count, "Hay una expectativa de predicado por cada filtro de búsqueda")
    var formatos = Set<String>()
    for f in FiltroBusqueda.allCases {
      let formato = BuscadorSpotlight.predicado(texto: "anexo", filtro: f).predicateFormat
      formatos.insert(formato)
      verificar(
        formato.contains("anexo") && marcas[f]!.allSatisfy { formato.contains($0) },
        "Predicado de Spotlight del filtro \(f) contiene el texto y sus condiciones")
    }
    verificar(
      formatos.count == FiltroBusqueda.allCases.count
        && !BuscadorSpotlight.predicado(texto: "anexo", filtro: .nombre).predicateFormat.contains("kMDItemTextContent"),
      "Cada filtro de búsqueda produce un predicado distinto y por nombre no mira el contenido")
    nav.consulta = "anexo"
    win.setContentSize(NSSize(width: 980, height: 600))
    win.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    let hostBusq = win.contentView!.superview!
    let repBusq = hostBusq.bitmapImageRepForCachingDisplay(in: hostBusq.bounds)!
    hostBusq.cacheDisplay(in: hostBusq.bounds, to: repBusq)
    try repBusq.representation(using: .png, properties: [:])!.write(
      to: raiz.deletingLastPathComponent().appendingPathComponent("busqueda.png"))
    nav.consulta = ""

    // 9. Selección por recuadro (marquee) en Panel.
    let panel = nav.panel!
    nav.seleccion = []
    let recuadro = NSRect(x: 0, y: 0, width: 400, height: 50)
    let esperadas = Set(nav.visibles.indices.filter { panel.caja($0).intersects(recuadro) }.map { nav.visibles[$0].url })
    panel.actualizarSeleccionRecuadro(recuadro)
    verificar(
      esperadas.count >= 2 && esperadas.count < nav.visibles.count && nav.seleccion == esperadas
        && nav.seleccion.contains(nav.visibles[0].url)
        && !nav.seleccion.contains(nav.visibles[nav.visibles.count - 1].url),
      "Selección por recuadro marca exactamente las filas que el recuadro cubre")

    // 10. Autocompletado de «Ir a la carpeta…».
    let sugs = AutocompletarRuta.sugerencias(para: dirV6.path + "/Driv", base: dirV6)
    verificar(
      sugs.contains(where: { $0.hasSuffix("/DriveReal/") }),
      "Autocompletado de Ir a la carpeta sugiere directorios coincidentes")
    let sugsHome = AutocompletarRuta.sugerencias(para: "~/Des", base: dirV6)
    verificar(
      sugsHome.contains(where: { $0.hasPrefix("~/Desktop") }),
      "Autocompletado expande ~ y conserva prefijo legible")

    // 11. Servidores SMB fijados desconectados en barra lateral.
    let smbTest = Ubicacion(
      url: URL(fileURLWithPath: "/Volumes/NAS", isDirectory: true), nombre: "NAS",
      simbolo: "server.rack", color: 0x57c8bf, recursoRemoto: "smb://nas.local/NAS")
    nav.fijarServidor(smbTest)
    nav.red = []
    let redMostrada = nav.redCompleta()
    verificar(
      redMostrada.count == 1 && redMostrada[0].desconectado
        && redMostrada[0].recursoRemoto == "smb://nas.local/NAS",
      "Servidor SMB fijado permanece visible y atenuado al desconectarse")
    nav.quitarServidorFijado("smb://nas.local/NAS")
    verificar(nav.redCompleta().isEmpty, "Quitar servidor fijado lo elimina de la barra lateral")

    // 12. Menús v0.6 y paridad EN/ES.
    let barra = nav.menuPrincipal()
    let mArchivo = barra.items.first { $0.title == tr("Archivo") }!.submenu!
    let mEdicion = barra.items.first { $0.title == tr("Edición") }!.submenu!
    verificar(
      mArchivo.item(withTitle: tr("Nueva carpeta con la selección")) != nil
        && mArchivo.item(withTitle: tr("Vaciar Papelera…")) != nil
        && mArchivo.item(withTitle: tr("Eliminar inmediatamente…")) != nil
        && mEdicion.item(withTitle: tr("Rehacer")) != nil,
      "Menú principal incluye Nueva carpeta con selección, Vaciar Papelera, Eliminar y Rehacer")

    let enDict = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings")) as? [String: String] ?? [:]
    let esDict = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings")) as? [String: String] ?? [:]
    verificar(
      Set(enDict.keys) == Set(esDict.keys)
        && enDict["Papelera"] == "Bin"
        && enDict["Vaciar Papelera…"] == "Empty Bin…"
        && enDict["Sacar de la Papelera"] == "Put Back"
        && enDict["Esta carpeta"] == "This Folder"
        && enDict["Este Mac"] == "This Mac"
        && enDict["Operaciones"] == "Operations",
      "Cadenas v0.6 completas y consistentes en inglés y español")

    nav.detener()
    win.close()
  }
}
