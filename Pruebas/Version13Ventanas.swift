// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

extension Pruebas {
  static func probarVersion13Ventanas() throws {
    let dir = raiz.appendingPathComponent("PruebaV13Ventanas", isDirectory: true)
    let sub = dir.appendingPathComponent("Carpeta", isDirectory: true)
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    let doc = dir.appendingPathComponent("Informe.txt")
    try Data("informe".utf8).write(to: doc)
    let enlace = dir.appendingPathComponent("Enlace a Informe")
    try fm.createSymbolicLink(at: enlace, withDestinationURL: doc)
    let suiteV13 = suite + ".v13ventanas"
    let valores = UserDefaults(suiteName: suiteV13)!
    defer { valores.removePersistentDomain(forName: suiteV13) }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let n = Navegador(dir, prefs: Preferencias(valores), portapapeles: pb)
    n.entrar()
    esperar(n)

    // 1. Soltar en barra lateral, pestaña o ruta: la misma regla que la lista.
    verificar(
      !Navegador.copiaAlSoltar(mismoVolumen: true, opcion: false, comando: false)
        && Navegador.copiaAlSoltar(mismoVolumen: false, opcion: false, comando: false)
        && Navegador.copiaAlSoltar(mismoVolumen: true, opcion: true, comando: false)
        && !Navegador.copiaAlSoltar(mismoVolumen: false, opcion: false, comando: true),
      "Soltar: mueve en el mismo volumen, copia entre volúmenes, ⌥ copia y ⌘ fuerza mover")
    let otroVolumen = URL(fileURLWithPath: "/dev", isDirectory: true)
    verificar(
      !mismoVolumen(doc, otroVolumen) && mismoVolumen(doc, sub)
        && !n.copiaAlSoltar([doc], en: sub, opcion: false, comando: false)
        && n.copiaAlSoltar([doc], en: otroVolumen, opcion: false, comando: false)
        && !n.copiaAlSoltar([doc], en: otroVolumen, opcion: false, comando: true)
        && n.copiaAlSoltar([doc], en: sub, opcion: true, comando: false),
      "Soltar decide por volumen real: /dev está en otro volumen y ⌘ lo vuelve traslado")

    // 2. Menú contextual dentro de la Papelera sin acciones que editan ni pegan.
    pb.clearContents()
    pb.writeObjects([doc as NSURL])
    n.seleccion = [sub]
    let editar = ["Renombrar", "Duplicar", "Crear alias", "Cortar"].map { tr($0) }
    func sinEdicion(_ m: NSMenu) -> Bool {
      let t = m.items.map { $0.title }
      return editar.allSatisfy { !t.contains($0) }
        && !t.contains(tr("Comprimir «%@»", sub.lastPathComponent))
        && !t.contains(tr("Pegar dentro de «%@»", sub.lastPathComponent))
    }
    let fuera = n.menuSeleccion([sub], carpeta: sub, enPapelera: false)
    let dentro = n.menuSeleccion([sub], carpeta: sub, enPapelera: true)
    verificar(
      !sinEdicion(fuera) && sinEdicion(dentro)
        && dentro.item(withTitle: tr("Eliminar inmediatamente…")) != nil
        && dentro.item(withTitle: tr("Copiar")) != nil,
      "Contextual en la Papelera sin Renombrar, Comprimir, Duplicar, Crear alias, Cortar ni Pegar")

    // 3. «Vaciar Papelera…» solo con algo que vaciar.
    let pap = dir.appendingPathComponent("PapeleraSimulada", isDirectory: true)
    try fm.createDirectory(at: pap, withIntermediateDirectories: true)
    let vaciaAntes = !Papelera.hayContenido(en: [pap])
    try Data().write(to: pap.appendingPathComponent(".DS_Store"))
    let soloDS = !Papelera.hayContenido(en: [pap])
    try Data("x".utf8).write(to: pap.appendingPathComponent("algo.txt"))
    verificar(
      vaciaAntes && soloDS && Papelera.hayContenido(en: [pap])
        && Papelera.hayContenido(en: [dir.appendingPathComponent("no existe")]),
      "Papelera vacía (o solo con .DS_Store) deshabilita Vaciar; una carpeta ilegible no cuenta como vacía")

    // 4. Barra de menús: Vista rápida ⌘Y, Mostrar original, Ayuda y atajos de Finder.
    let barra = n.menuPrincipal()
    func grupo(_ t: String) -> NSMenu? { barra.items.first { $0.title == tr(t) }?.submenu }
    let mArchivo = grupo("Archivo")!
    let mVer = grupo("Visualización")!
    let rapida = mArchivo.item(withTitle: tr("Vista rápida"))
    let original = mArchivo.item(withTitle: tr("Mostrar original"))
    let alias = mArchivo.item(withTitle: tr("Crear alias"))
    let lateral = mVer.item(withTitle: tr("Ocultar barra lateral"))
    verificar(
      rapida?.keyEquivalent == "y" && rapida?.keyEquivalentModifierMask == .command
        && original != nil && original?.keyEquivalent == ""
        && alias?.keyEquivalent == "a" && alias?.keyEquivalentModifierMask == [.control, .command]
        && lateral?.keyEquivalent == "s" && lateral?.keyEquivalentModifierMask == [.control, .command]
        && mVer.item(withTitle: tr("Actualizar"))?.keyEquivalent == "r",
      "Archivo con Vista rápida (⌘Y), Mostrar original sin atajo, Crear alias ⌃⌘A y barra lateral ⌃⌘S")
    verificar(
      barra.items.last?.title == tr("Ayuda") && NSApp.helpMenu === barra.items.last?.submenu,
      "Menú Ayuda registrado como helpMenu para el buscador de comandos")
    var atajos = [String: String]()
    var repetidos = [String]()
    func recorrer(_ m: NSMenu) {
      for it in m.items {
        if let s = it.submenu { recorrer(s) }
        guard !it.keyEquivalent.isEmpty else { continue }
        let clave = it.keyEquivalent.lowercased() + "·\(it.keyEquivalentModifierMask.rawValue)"
        if let previo = atajos[clave], previo != it.title { repetidos.append(previo + " / " + it.title) }
        atajos[clave] = it.title
      }
    }
    recorrer(barra)
    verificar(repetidos.isEmpty, "Ningún atajo repetido en la barra de menús \(repetidos)")
    n.seleccion = [enlace]
    let conEnlace = n.aliasSeleccionado?.clave == enlace.clave
    n.seleccion = [doc]
    verificar(
      conEnlace && n.aliasSeleccionado == nil,
      "Mostrar original solo se habilita con un alias o enlace seleccionado")

    // 7. Marcas nativas: títulos sin «✓» y la marca en el ítem correcto.
    n.ordenar(.tamano, ascendente: false)
    n.alternarColumna(.creacion, visible: true)
    let orden = n.opcionesOrden
    let cols = n.opcionesColumnas
    verificar(
      (orden.columnas + orden.sentido + cols).allSatisfy { !$0.titulo.contains("✓") }
        && orden.columnas.filter { $0.marcada }.map { $0.titulo } == [Columna.tamano.titulo]
        && orden.sentido.map { $0.marcada } == [false, true]
        && cols.map { $0.marcada }
          == Columna.opcionales.map { n.vista.columnasVisibles.contains($0) },
      "Ordenar por y columnas usan la marca del ítem, no un «✓» en el título")
    n.alternarColumna(.creacion, visible: false)
    n.ordenar(.nombre, ascendente: true)

    // 6. Barra de ruta: colapsa los del medio y conserva primero y último.
    let anchos: [CGFloat] = [60, 90, 120, 80, 100]
    verificar(
      Marco.colapsarRuta(anchos: anchos, disponible: 600, separador: 18, elipsis: 26).isEmpty
        && Marco.colapsarRuta(anchos: anchos, disponible: 330, separador: 18, elipsis: 26) == 1..<3
        && Marco.colapsarRuta(anchos: anchos, disponible: 250, separador: 18, elipsis: 26) == 1..<4
        && Marco.colapsarRuta(anchos: anchos, disponible: 150, separador: 18, elipsis: 26) == 0..<4
        && Marco.colapsarRuta(anchos: [400], disponible: 100, separador: 18, elipsis: 26).isEmpty,
      "La ruta colapsa los segmentos del medio y solo agrupa el primero si no queda otra")

    // 9. Espacio libre: la misma cifra en la barra lateral y en la franja.
    verificar(
      Lateral.espacioLibre(171_790_000_000) == "172 GB"
        && Lateral.espacioLibre(171_790_000_000) != legible(171_790_000_000),
      "Espacio libre redondeado igual en la barra lateral y la franja (172 GB)")

    // 10. Aumentar contraste refuerza bordes tenues y no toca los demás.
    verificar(
      opacidadBorde(0.08, contraste: false) == 0.08 && opacidadBorde(0.08, contraste: true) >= 0.35
        && opacidadBorde(0.5, contraste: true) == 0.5,
      "Bordes y separadores tenues se refuerzan con Aumentar contraste")

    // Capturas: ruta colapsada, espacio libre y columnas de fecha.
    let profunda = dir.appendingPathComponent(
      "Expedientes del estudio/Clientes con contrato vigente/Contratos de arriendo/Anexos firmados",
      isDirectory: true)
    try fm.createDirectory(at: profunda, withIntermediateDirectories: true)
    n.discos = [
      Ubicacion(
        url: URL(fileURLWithPath: "/"), nombre: "Macintosh HD", simbolo: "internaldrive",
        color: 0xb2bed1, libre: 171_790_000_000, total: 1_000_000_000_000)
    ]
    n.ir(profunda)
    esperar(n)
    let w = crearVentana(n, guardar: false)
    w.setContentSize(NSSize(width: 760, height: 420))
    try guardar(w, "v13-ruta")
    GestorIrRuta.compartido.abrir(navegador: n)
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    if let wir = NSApp.windows.first(where: { $0 is VentanaIrRuta }) {
      let h = wir.contentView!.superview!
      let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds)!
      h.cacheDisplay(in: h.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("v13-ir-carpeta.png"))
    }
    GestorIrRuta.compartido.cerrar()
    GestorVista.compartido.abrir(navegador: n)
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    if let wv = NSApp.windows.first(where: { $0 is VentanaOpcionesVista }) {
      let h = wv.contentView!.superview!
      let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds)!
      h.cacheDisplay(in: h.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("v13-opciones-vista.png"))
    }
    GestorVista.compartido.cerrar()
    n.ir(dir)
    esperar(n)
    n.modo(false)
    for c in [Columna.creacion, .adicion] { n.alternarColumna(c, visible: true) }
    n.ordenar(.fecha, ascendente: false)
    w.setContentSize(NSSize(width: 1180, height: 420))
    try guardar(w, "v13-columnas")

    // 11-13. Textos: columnas, submenú unificado y frases corregidas en los dos idiomas.
    n.seleccion = []
    verificar(
      n.contextual().item(withTitle: tr("Visualización"))?.submenu?.items.map { $0.title }
        == [tr("Íconos"), tr("Lista")],
      "El contextual usa Visualización > Íconos / Lista, como el menú principal")
    let enDict =
      NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings"))
      as? [String: String] ?? [:]
    let esDict =
      NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings"))
      as? [String: String] ?? [:]
    verificar(
      Set(enDict.keys) == Set(esDict.keys)
        && esDict["Modificación"] == "Fecha de modificación"
        && esDict["Creación"] == "Fecha de creación"
        && enDict["Modificación"] == "Date Modified" && enDict["Creación"] == "Date Created"
        && enDict["Fecha de adición"] == "Date Added"
        && enDict["Orden"] == "Order" && enDict["Restablecer vista"] == "Reset View"
        && enDict["Restaurar ícono y color"] == "Reset Icon and Colour"
        && enDict["Creando archivo"] == "Creating File"
        && enDict["Abrir al iniciar sesión"] == "Open at login"
        && enDict["Solo en la nube"] == "Cloud Only" && enDict["Ayuda"] == "Help"
        && esDict.values.contains { $0.contains("reemplazará temporalmente a ForkLift como visor") }
        && ["Ver", "Ver como lista", "Ver como íconos", "Sentido", "Restablecer carpeta"]
          .allSatisfy { enDict[$0] == nil },
      "Textos de columnas, orden, vista, ícono e integración corregidos en inglés y español")
    // Encabezado de columna a 152 pt: 7 + 2 de margen y 14 de flecha cuando ordena por ella.
    let fuente = din(13, ajustes: n.ajustes)
    var anchos13 = [String]()
    let caben = [Columna.fecha, .creacion, .adicion].allSatisfy { c in
      [esDict[c.rawValue]!, enDict[c.rawValue]!].allSatisfy { t in
        let ancho = ceil((t as NSString).size(withAttributes: [.font: fuente]).width) + 9 + 14
        anchos13.append("\(t) \(Int(ancho))")
        return ancho <= Tabla.anchoBase(c)
      }
    }
    verificar(caben, "Encabezados de fecha caben en 152 pt con la flecha de orden: \(anchos13)")
    n.detener()
    w.close()
  }
}
