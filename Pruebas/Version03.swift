// SPDX-License-Identifier: MIT
import AppKit
import ApplicationServices

extension Pruebas {
  static func probarVersion03(_ n: Navegador) throws {
    // 1. Barra de pestañas y título de Cerrar según cantidad de pestañas.
    NSApp.mainMenu = n.menuPrincipal()
    while n.pestanas.count > 1 { n.cerrar(n.pestanas.count - 1) }
    verificar(
      !n.muestraPestanas && n.cerrarMenu?.title == tr("Cerrar ventana"),
      "Con una sola pestaña se oculta la barra y el menú dice Cerrar ventana")
    n.abrirPestana(b, reutilizar: false)
    verificar(
      n.muestraPestanas && n.cerrarMenu?.title == tr("Cerrar pestaña"),
      "Con dos pestañas se muestra la barra y el menú dice Cerrar pestaña")
    n.cerrar(n.pestanas.count - 1)
    esperar(n)
    verificar(
      !n.muestraPestanas && n.cerrarMenu?.title == tr("Cerrar ventana"),
      "Al volver a una pestaña se oculta la barra y vuelve Cerrar ventana")

    // 2. Estructura, divisores y espaciado tipo Finder en el menú contextual de archivo.
    let pdf = n.visibles.first { $0.url.pathExtension == "pdf" }!.url
    n.seleccion = [pdf]
    let daisy = DaisyDisk.aplicacion
    DaisyDisk.aplicacion = { URL(fileURLWithPath: "/Applications/DaisyDisk.app") }
    let menuArchivo = n.contextual()
    DaisyDisk.aplicacion = daisy
    verificar(!menuArchivo.showsStateColumn, "Menú contextual de archivo sin columna de estado")
    let grupos = menuArchivo.items.split(whereSeparator: { $0.isSeparatorItem }).map {
      $0.filter { !$0.isAlternate }.map { $0.title }
    }
    verificar(
      grupos.count == 5
        && grupos[0] == [tr("Abrir"), tr("Abrir con"), tr("Abrir el disco completo en DaisyDisk")]
        && grupos[1] == [tr("Mover a la Papelera")]
        && grupos[2].first == tr("Obtener información")
        && grupos[2].last == tr("Copiar")
        && grupos[3] == [tr("Compartir…")]
        && grupos[4] == [tr("Acciones rápidas"), tr("Servicios")],
      "Divisores y secciones del menú contextual coinciden con Finder (sin etiquetas), más DaisyDisk")
    let rutaAlt = menuArchivo.items.first { $0.title == tr("Copiar ruta") }
    verificar(
      rutaAlt?.isAlternate == true && rutaAlt?.keyEquivalentModifierMask == .option,
      "Copiar ruta como alternativa con ⌥ sobre Copiar")
    let conIcono = [
      tr("Mover a la Papelera"), tr("Compartir…"), tr("Acciones rápidas"), tr("Servicios"),
    ].compactMap { menuArchivo.item(withTitle: $0) }
    var iconosVisibles = conIcono.count == 4 && conIcono.allSatisfy { $0.image != nil }
    if #available(macOS 27.0, *) {
      iconosVisibles = iconosVisibles && conIcono.allSatisfy { $0.preferredImageVisibility == .visible }
    }
    verificar(iconosVisibles, "Íconos visibles en los elementos de Finder (macOS 27)")

    let abrirCon = menuArchivo.item(withTitle: tr("Abrir con"))!.submenu as! MenuAbrir
    abrirCon.menuNeedsUpdate(abrirCon)
    verificar(
      !abrirCon.showsStateColumn && abrirCon.items.first?.attributedTitle != nil,
      "Submenú Abrir con sin columna de estado y marca de predeterminada")

    // 3. Menú contextual en espacio vacío con conteo de elementos en portapapeles.
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let navVacio = Navegador(a, prefs: n.prefs, portapapeles: pb)
    navVacio.entrar()
    esperar(navVacio)
    navVacio.seleccion = []
    pb.clearContents()
    pb.writeObjects([pdf as NSURL])
    let menuVacio1 = navVacio.contextual()
    verificar(
      !menuVacio1.showsStateColumn
        && menuVacio1.items.first?.title == tr("Nueva carpeta")
        && menuVacio1.item(withTitle: tr("Pegar elemento")) != nil
        && menuVacio1.item(withTitle: tr("Visualización"))?.submenu?.showsStateColumn == true
        && menuVacio1.item(withTitle: tr("Ordenar por"))?.submenu?.showsStateColumn == true,
      "Menú de espacio vacío con divisores, Pegar elemento y marcas en submenús")
    pb.clearContents()
    pb.writeObjects([pdf as NSURL, navVacio.visibles.first!.url as NSURL])
    let menuVacio2 = navVacio.contextual()
    verificar(
      menuVacio2.item(withTitle: tr("Pegar %@ elementos", "2")) != nil,
      "Menú de espacio vacío muestra conteo al pegar varios elementos")
    navVacio.detener()

    // 4. Divisores del menú principal y atajo oculto ⌘L.
    let barra = NSApp.mainMenu!
    let menuIr = barra.items.first { $0.title == tr("Ir") }!.submenu!
    let ocultoL = menuIr.items.first { $0.keyEquivalent == "l" && $0.isHidden }
    let visibleG = menuIr.items.first { $0.keyEquivalent == "g" && !$0.isHidden }
    verificar(
      ocultoL?.allowsKeyEquivalentWhenHidden == true && visibleG != nil
        && menuIr.items.contains(where: { $0.isSeparatorItem }),
      "Menú Ir con divisores, ⇧⌘G visible y ⌘L oculto funcional")

    // 5. Localización en inglés y español (tablas completas y válidas).
    let enURL = URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings")
    let esURL = URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings")
    let enDict = NSDictionary(contentsOf: enURL) as? [String: String] ?? [:]
    let esDict = NSDictionary(contentsOf: esURL) as? [String: String] ?? [:]
    verificar(
      !enDict.isEmpty && Set(enDict.keys) == Set(esDict.keys)
        && enDict["Mover a la Papelera"] == "Move to Bin"
        && enDict["Favoritos"] == "Favourites"
        && enDict["Cerrar ventana"] == "Close Window"
        && enDict["Conectar al servidor…"] == "Connect to Server…"
        && enDict["Acciones rápidas"] == "Quick Actions"
        && enDict["Servicios"] == "Services"
        && esDict["Mover a la Papelera"] == "Mover a la Papelera"
        && esDict["Cerrar ventana"] == "Cerrar ventana",
      "Tablas de localización en inglés británico y español completas y consistentes")

    let enInfo = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/InfoPlist.strings")) as? [String: String] ?? [:]
    let esInfo = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/InfoPlist.strings")) as? [String: String] ?? [:]
    verificar(
      !enInfo.isEmpty && Set(enInfo.keys) == Set(esInfo.keys) && enInfo["Carpeta"] == "Folder",
      "InfoPlist.strings presente y consistente en inglés y español")

    // 6. Detección de «Connect to Server…» en Finder (solo lectura, sin disparar diálogo).
    if AXIsProcessTrusted(),
      let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
    {
      let item = Servidor.comando(finder)
      let tecla = item.flatMap { Servidor.atributo($0, kAXMenuItemCmdCharAttribute) as? String }
      let mod = item.flatMap { Servidor.atributo($0, kAXMenuItemCmdModifiersAttribute) as? NSNumber }
      let activo = item.flatMap { Servidor.atributo($0, kAXEnabledAttribute) as? Bool }
      verificar(
        item != nil && tecla?.uppercased() == "K" && mod?.intValue == 0 && activo == true,
        "Localización del comando Connect to Server (⌘K) de Finder vía Accesibilidad")
    } else {
      print("Aviso · Sin Accesibilidad o sin Finder no se comprobó el comando Connect to Server (⌘K)")
    }
  }
}
