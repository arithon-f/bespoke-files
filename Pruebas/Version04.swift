// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion04(_ n: Navegador) throws {
    // 1. Ícono nativo de Aplicaciones en barra lateral.
    verificar(
      n.favoritos.contains(where: { $0.url.path == "/Applications" && $0.simbolo == "aplicaciones" })
        && iconoAplicaciones != nil && iconoAplicaciones?.isTemplate == true,
      "Ícono nativo de Aplicaciones cargado como template en barra lateral")

    // 2. Menú principal con opciones multiventana.
    let barra = n.menuPrincipal()
    let menuArchivo = barra.items.first { $0.title == tr("Archivo") }!.submenu!
    let menuVentana = barra.items.first { $0.title == tr("Ventana") }!.submenu!
    verificar(
      menuArchivo.item(withTitle: tr("Nueva ventana"))?.keyEquivalent == "n"
        && menuVentana.item(withTitle: tr("Mover pestaña a ventana nueva")) != nil
        && menuVentana.item(withTitle: tr("Combinar todas las ventanas")) != nil,
      "Menú principal incluye Nueva ventana (⌘N), Mover pestaña y Combinar ventanas")

    // 3. Arquitectura multiventana real: abrir, separar pestaña, sincronizar paleta y combinar.
    let appPrueba = Aplicacion()
    Aplicacion.actual = appPrueba
    NSApp.mainMenu = NSMenu(title: "Stub")
    defer {
      for (_, w) in appPrueba.ventanas { w.close() }
      Aplicacion.actual = nil
    }
    let nav1 = appPrueba.abrirVentana(a)
    esperar(nav1)
    verificar(
      NSApp.mainMenu?.items.contains(where: { $0.title == tr("Archivo") }) == true
        && appPrueba.cerrarMenu != nil,
      "Menú principal se instala aunque AppKit prellene un menú inicial")
    let nav2 = appPrueba.abrirVentana(b, alLadoDe: nav1.ventana)
    esperar(nav2)
    verificar(appPrueba.ventanas.count == 2, "Múltiples ventanas independientes abiertas")
    let previoGrafito = nav1.grafito
    nav1.grafito = !previoGrafito
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    verificar(nav2.grafito == nav1.grafito, "Cambiar paleta sincroniza las demás ventanas")
    nav1.grafito = previoGrafito
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))

    nav1.abrirPestana(raiz, reutilizar: false)
    esperar(nav1)
    appPrueba.separarPestana(nav1, indice: 1)
    verificar(
      appPrueba.ventanas.count == 3 && nav1.pestanas.count == 1,
      "Mover pestaña a ventana nueva crea ventana independiente")
    appPrueba.combinarVentanas()
    verificar(
      appPrueba.ventanas.count == 1 && appPrueba.ventanas[0].navegador.pestanas.count == 3,
      "Combinar todas las ventanas reúne todas las pestañas en una sola ventana")
    for (_, w) in appPrueba.ventanas { w.close() }
    Aplicacion.actual = nil

    // 4. Ventana de Info flotante no-modal (múltiples abiertas, cálculo asíncrono, atributos y renombrar).
    let dirInfo = raiz.appendingPathComponent("PruebaInfo", isDirectory: true)
    try fm.createDirectory(at: dirInfo, withIntermediateDirectories: true)
    let docInfo = dirInfo.appendingPathComponent("Documento.pdf")
    try Data(repeating: 65, count: 4096).write(to: docInfo)
    let subDir = dirInfo.appendingPathComponent("Sub", isDirectory: true)
    try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
    try Data(repeating: 66, count: 2048).write(to: subDir.appendingPathComponent("extra.txt"))

    let navInfo = Navegador(dirInfo, prefs: n.prefs)
    let wInfoHost = crearVentana(navInfo, guardar: false)
    navInfo.entrar()
    esperar(navInfo)
    GestorInfo.compartido.abrir([dirInfo], navegador: navInfo)
    GestorInfo.compartido.abrir([docInfo], navegador: navInfo)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    verificar(
      GestorInfo.compartido.cantidadAbiertas == 2,
      "Ventanas de Info flotantes permiten abrir varias a la vez sin bloquear")
    if let wDoc = GestorInfo.compartido.ventanaAbierta(para: docInfo) {
      wDoc.contentView?.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      let host = wDoc.contentView!.superview!
      let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("info.png"))
    } else { verificar(false, "La ventana de Info del documento existe para capturarla") }
    let modelo = ModeloInfo([dirInfo], navegador: navInfo)
    modelo.recargar()
    let limite = Date().addingTimeInterval(4)
    while (modelo.calculando || modelo.tamanoTexto.isEmpty) && Date() < limite {
      RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
    verificar(
      !modelo.calculando
        && (modelo.tamanoTexto.contains("6,144") || modelo.tamanoTexto.contains("6.144")
          || modelo.tamanoTexto.contains("6144")),
      "Info calcula el tamaño recursivo real de carpetas en segundo plano")

    let modeloDoc = ModeloInfo([docInfo], navegador: navInfo)
    modeloDoc.recargar()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    modeloDoc.definirOcultarExtension(true)
    let oculta = (try? docInfo.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension) == true
    modeloDoc.definirOcultarExtension(false)
    let visible = (try? docInfo.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension) == false
    verificar(oculta && visible, "Info oculta la extensión en disco y la vuelve a mostrar")

    modeloDoc.definirBloqueado(true)
    let bloq = (try? docInfo.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable) == true
    modeloDoc.definirBloqueado(false)
    let libre = (try? docInfo.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable) == false
    verificar(bloq && libre, "Info bloquea y desbloquea el archivo (UF_IMMUTABLE)")

    modeloDoc.nombreEditado = "RenombradoInfo.pdf"
    modeloDoc.aplicarNombre()
    let docRen = dirInfo.appendingPathComponent("RenombradoInfo.pdf")
    verificar(
      fm.fileExists(atPath: docRen.path) && !fm.fileExists(atPath: docInfo.path),
      "Info permite renombrar el archivo directamente")
    GestorInfo.compartido.cerrarTodas()
    verificar(GestorInfo.compartido.cantidadAbiertas == 0, "Cierre limpio de ventanas de Info")

    // 5. Renombrado en línea en Panel y Quick Look source frame.
    let inlineOrig = dirInfo.appendingPathComponent("Editable.txt")
    try Data("hola".utf8).write(to: inlineOrig)
    navInfo.cargar()
    esperar(navInfo)
    navInfo.seleccion = [inlineOrig]
    wInfoHost.setContentSize(NSSize(width: 900, height: 540))
    wInfoHost.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    let panel = navInfo.panel!
    verificar(panel.iniciarRenombre(inlineOrig), "Renombrado en línea se abre sobre la fila")
    let edSel = (panel.editorRenombre?.currentEditor() as? NSTextView)?.selectedRange
    verificar(
      edSel == NSRange(location: 0, length: "Editable".count),
      "Renombrado en línea selecciona solo el nombre base sin la extensión")
    panel.cancelarRenombre()
    verificar(panel.editorRenombre == nil && fm.fileExists(atPath: inlineOrig.path), "Escape cancela el renombrado en línea")

    verificar(panel.iniciarRenombre(inlineOrig), "Reabrir renombrado en línea")
    panel.editorRenombre?.stringValue = "EditadoInline.txt"
    panel.confirmarRenombre()
    esperar(navInfo)
    let inlineFin = dirInfo.appendingPathComponent("EditadoInline.txt")
    verificar(
      fm.fileExists(atPath: inlineFin.path) && !fm.fileExists(atPath: inlineOrig.path),
      "Confirmar renombrado en línea mueve el archivo")
    navInfo.deshacer()
    esperar(navInfo)
    verificar(fm.fileExists(atPath: inlineOrig.path), "Deshacer revierte el renombrado en línea")

    let marcoQL = panel.previewPanel(nil, sourceFrameOnScreenFor: inlineOrig as NSURL)
    verificar(marcoQL.width > 0 && marcoQL.height > 0, "Quick Look resuelve el rectángulo en pantalla del archivo")

    // 6. Arrastre y soltar hacia barra lateral / ruta (mover, copiar con ⌥ y fijar favorito).
    let destinoDrop = dirInfo.appendingPathComponent("DestinoDrop", isDirectory: true)
    try fm.createDirectory(at: destinoDrop, withIntermediateDirectories: true)
    navInfo.soltar([inlineOrig], en: destinoDrop, copiar: false)
    esperar(navInfo)
    let movido = destinoDrop.appendingPathComponent(inlineOrig.lastPathComponent)
    verificar(
      fm.fileExists(atPath: movido.path) && !fm.fileExists(atPath: inlineOrig.path),
      "Soltar sobre barra lateral o ruta mueve en el mismo volumen")
    navInfo.soltar([movido], en: dirInfo, copiar: true)
    esperar(navInfo)
    verificar(
      fm.fileExists(atPath: inlineOrig.path) && fm.fileExists(atPath: movido.path),
      "Soltar con ⌥ copia sin borrar el origen")
    let favAntes = navInfo.favoritos.count
    navInfo.agregarFavorito(destinoDrop)
    navInfo.agregarFavorito(destinoDrop)
    verificar(navInfo.favoritos.count == favAntes + 1, "Soltar carpeta en Favoritos la agrega sin duplicar")
    navInfo.favorito(destinoDrop)
    navInfo.detener()
    wInfoHost.close()

    // 7. Nuevas cadenas localizadas v0.4 presentes en inglés y español.
    let enDict = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings")) as? [String: String] ?? [:]
    let esDict = NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings")) as? [String: String] ?? [:]
    verificar(
      Set(enDict.keys) == Set(esDict.keys)
        && enDict["Nueva ventana"] == "New Window"
        && enDict["Combinar todas las ventanas"] == "Merge All Windows"
        && enDict["Mover pestaña a ventana nueva"] == "Move Tab to New Window"
        && enDict["Bloqueado"] == "Locked"
        && enDict["Ocultar extensión"] == "Hide extension"
        && enDict["Cambiar todo…"] == "Change All…"
        && enDict["Permiso de Accesibilidad"] == "Accessibility permission",
      "Cadenas v0.4 completas y consistentes en inglés y español")
  }
}
