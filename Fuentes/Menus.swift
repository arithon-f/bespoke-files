// SPDX-License-Identifier: MIT
import AppKit
import Quartz

func copiarRuta(_ urls: [URL]) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(urls.map { $0.path }.joined(separator: "\n"), forType: .string)
}

final class Accion: NSMenuItem, NSMenuItemValidation {
  var bloque: () -> Void
  var validar: (() -> Bool)?
  var estado: (() -> NSControl.StateValue)?
  var tituloDinamico: (() -> String)?
  var ocultarSiInvalido = false
  init(
    _ nombre: String,
    tecla: String = "",
    mod: NSEvent.ModifierFlags = [],
    validar: (() -> Bool)? = nil,
    estado: (() -> NSControl.StateValue)? = nil,
    tituloDinamico: (() -> String)? = nil,
    accion: @escaping () -> Void
  ) {
    bloque = accion
    self.validar = validar
    self.estado = estado
    self.tituloDinamico = tituloDinamico
    super.init(title: nombre, action: #selector(hacer), keyEquivalent: tecla)
    target = self
    keyEquivalentModifierMask = mod
  }
  required init(coder: NSCoder) { fatalError() }
  @objc private func hacer() { bloque() }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if let tituloDinamico { menuItem.title = tituloDinamico() }
    if let estado { menuItem.state = estado() }
    let ok = validar?() ?? true
    if ocultarSiInvalido { menuItem.isHidden = !ok }
    return ok
  }
}

extension NSMenu {
  func formatoContextual() {
    // La tipografía elegida también en los menús contextuales propios (DINish por defecto).
    let tipografia = AjustesApp.leer().tipografia
    let tam = NSFont.menuFont(ofSize: 0).pointSize
    font = tipografia == .sistema ? .menuFont(ofSize: 0) : tipografia.nsFont(tam)
    showsStateColumn = false
    if #available(macOS 15.2, *) { automaticallyInsertsWritingToolsItems = false }
  }
  @discardableResult
  func alternativa(
    _ titulo: String,
    tecla: String = "",
    mod: NSEvent.ModifierFlags = .option,
    validar: (() -> Bool)? = nil,
    _ accion: @escaping () -> Void
  ) -> Accion {
    let item = Accion(titulo, tecla: tecla, mod: mod, validar: validar, accion: accion)
    item.isAlternate = true
    addItem(item)
    return item
  }
  @discardableResult
  func opcion(
    _ texto: String,
    _ tecla: String = "",
    _ mod: NSEvent.ModifierFlags = .command,
    validar: (() -> Bool)? = nil,
    estado: (() -> NSControl.StateValue)? = nil,
    tituloDinamico: (() -> String)? = nil,
    _ accion: @escaping () -> Void
  ) -> Accion {
    let item = Accion(
      texto,
      tecla: tecla,
      mod: tecla.isEmpty ? [] : mod,
      validar: validar,
      estado: estado,
      tituloDinamico: tituloDinamico,
      accion: accion)
    addItem(item)
    return item
  }
  func grupo(_ nombre: String) -> NSMenu {
    let m = NSMenu(title: nombre)
    if let f = self.font { m.font = f }
    let it = NSMenuItem(title: nombre, action: nil, keyEquivalent: "")
    addItem(it)
    it.submenu = m
    return m
  }
  func separar() { addItem(.separator()) }
}

extension Papelera {
  /// Costura para las pruebas.
  static var consultarContenido: () -> Bool = { hayContenido() }
  /// Lo último que se supo de las Papeleras; mientras no se sabe, se dan por no vacías.
  private(set) static var tieneContenidoGuardado = true
  private static var consultando = false
  /// Responde con lo último que se supo y pide una consulta nueva, una sola a la vez: mirar las
  /// Papeleras recorre todos los volúmenes, también un NAS que no responde, y los menús no esperan.
  @discardableResult static func tieneContenido() -> Bool {
    if !consultando {
      consultando = true
      let consulta = consultarContenido
      DispatchQueue.global(qos: .utility).async {
        let hay = consulta()
        DispatchQueue.main.async {
          tieneContenidoGuardado = hay
          consultando = false
        }
      }
    }
    return tieneContenidoGuardado
  }
  // Una carpeta que no se puede leer no se da por vacía.
  static func hayContenido(en carpetas: [URL] = todasLasPapeleras()) -> Bool {
    carpetas.contains { dir in
      guard let hijos = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
        return true
      }
      return hijos.contains { $0 != ".DS_Store" }
    }
  }
}

extension Navegador {
  func esFavorita(_ u: URL) -> Bool { favoritos.contains { $0.url.clave == u.clave } }
  // El alias o enlace seleccionado, si la selección es solo uno.
  var aliasSeleccionado: URL? {
    guard seleccion.count == 1, let u = seleccion.first,
      let e = entrada(de: u), e.esAlias || e.esEnlace
    else { return nil }
    return e.url
  }
  // ⌘⌫ mueve a la Papelera y, dentro de ella, saca lo seleccionado, como en Finder.
  var tituloPapelera: String {
    Papelera.esPapelera(url) ? tr("Sacar de la Papelera") : tr("Mover a la Papelera")
  }
  var puedeUsarPapelera: Bool {
    guard Papelera.esPapelera(url) else { return !seleccion.isEmpty }
    return seleccion.contains { Papelera.origen(de: $0, defaults: prefs.valores) != nil }
  }
  func usarPapelera() { Papelera.esPapelera(url) ? sacarDePapelera() : trash() }
  func contextual() -> NSMenu {
    let urls = seleccionSinDescendientes
    if !urls.isEmpty {
      let carpeta = urls.count == 1 ? visibles.first { $0.url == urls[0] && $0.carpeta }?.url : nil
      return menuSeleccion(urls, carpeta: carpeta)
    }
    let m = NSMenu()
    m.formatoContextual()
    if !Papelera.esPapelera(url) {
      m.opcion(tr("Nueva carpeta")) { self.nuevaCarpetaInmediata() }
      m.opcion(tr("Nuevo archivo")) { self.nuevoArchivo() }
      m.separar()
    }
    m.opcion(tr("Obtener información")) { self.informacion([self.url]) }
    m.opcion(tr("Copiar ruta")) { copiarRuta([self.url]) }
    if !Papelera.esPapelera(url) {
      m.opcion(tr("Abrir carpeta en Terminal")) { self.abrirEnTerminal(self.url) }
      opcionesDaisyDisk(m, url)
    }
    m.opcion(tr("Mostrar en Finder")) { Nube.mostrarEnFinder([self.url]) }
    if Nube.esDeDrive(url), let enlace = Nube.enlaceDrive(url) {
      m.separar()
      m.opcion(tr("Abrir en Google Drive")) { NSWorkspace.shared.open(enlace) }
      m.simbolo("globe")
      m.opcion(tr("Copiar enlace de Google Drive")) {
        let p = NSPasteboard.general
        p.clearContents()
        p.setString(enlace.absoluteString, forType: .string)
      }
      m.simbolo("link")
    }
    let pegables = leerURLs(portapapeles)
    if !pegables.isEmpty && !Papelera.esPapelera(url) {
      m.separar()
      let texto =
        pegables.count == 1
        ? tr("Pegar elemento") : tr("Pegar %@ elementos", Idioma.numero(pegables.count))
      m.opcion(texto) { self.pegar() }
      m.alternativa(tr("Mover elementos aquí")) { self.moverAlPegar(en: self.url) }
    }
    m.separar()
    let ver = m.grupo(tr("Visualización"))
    ver.opcion(tr("Íconos")) { self.modo(true) }
    ver.opcion(tr("Lista")) { self.modo(false) }
    ver.items[vista.iconos ? 0 : 1].state = .on
    let ordenar = m.grupo(tr("Ordenar por"))
    for c in columnasOrdenables {
      ordenar.opcion(c.titulo) { self.elegirOrden(c) }
      if vista.columna == c { ordenar.items.last?.state = .on }
    }
    ordenar.separar()
    ordenar.opcion(vista.columna.esFecha ? tr("Más antiguos primero") : tr("Ascendente")) {
      self.ordenar(self.vista.columna, ascendente: true)
    }
    ordenar.opcion(vista.columna.esFecha ? tr("Más recientes primero") : tr("Descendente")) {
      self.ordenar(self.vista.columna, ascendente: false)
    }
    ordenar.items[ordenar.items.count - (vista.ascendente ? 2 : 1)].state = .on
    m.separar()
    m.opcion(tr("Mostrar opciones de visualización")) { GestorVista.compartido.abrir(navegador: self) }
    m.opcion(tr("Actualizar")) {
      self.actualizar()
      self.actualizarUbicaciones()
    }
    return m
  }

  static func edicionTexto(_ selector: Selector) -> Bool {
    guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
    if selector == Selector(("undo:")) {
      editor.undoManager?.undo()
    } else if selector == Selector(("redo:")) {
      editor.undoManager?.redo()
    } else {
      NSApp.sendAction(selector, to: editor, from: nil)
    }
    return true
  }

  func edicion(_ selector: Selector, _ accion: () -> Void) {
    if !Self.edicionTexto(selector), NSApp.modalWindow == nil {
      accion()
    }
  }

  func menuPrincipal() -> NSMenu {
    let barra = Self.menuPrincipal(respaldo: self)
    cerrarMenu = Self.cerrarMenuGlobal
    return barra
  }

  static func menuPrincipal(respaldo: Navegador? = nil) -> NSMenu {
    let actual: () -> Navegador? = { [weak respaldo] in Aplicacion.actual?.activo ?? respaldo }
    func editandoTexto() -> Bool { NSApp.keyWindow?.firstResponder is NSTextView }
    // Con Vista rápida u Opciones de visualización delante, los atajos siguen yendo a la ventana de archivos.
    func ventanaPrincipalActiva() -> Bool {
      if NSApp.keyWindow is VentanaArchivos { return true }
      let auxiliar =
        NSApp.keyWindow is VentanaOpcionesVista
        || (QLPreviewPanel.sharedPreviewPanelExists() && NSApp.keyWindow === QLPreviewPanel.shared())
      return auxiliar && NSApp.mainWindow is VentanaArchivos
    }
    func navegadorVentana() -> Navegador? {
      guard NSApp.modalWindow == nil, ventanaPrincipalActiva() else { return nil }
      return actual()
    }
    func navegadorEnFoco() -> Navegador? {
      guard NSApp.modalWindow == nil, ventanaPrincipalActiva(), !editandoTexto() else { return nil }
      guard actual()?.focoLateral == nil else { return nil }
      return actual()
    }
    func irA(_ carpeta: URL) {
      if let n = navegadorVentana() {
        n.ir(carpeta)
      } else if let app = Aplicacion.actual {
        app.abrirVentana(carpeta)
      } else if let n = actual() {
        n.ir(carpeta)
      }
    }

    let barra = NSMenu()

    let app = barra.grupo("Bespoke Files")
    app.opcion(tr("Acerca de Bespoke Files")) {
      GestorAcercaDe.compartido.abrir(grafito: actual()?.grafito ?? UserDefaults.standard.bool(forKey: "grafito"))
    }
    app.separar()
    app.opcion(tr("Ajustes…"), ",") {
      if let n = actual() {
        GestorAjustes.compartido.abrir(navegador: n)
      } else if let aplicacion = Aplicacion.actual {
        let n = aplicacion.abrirVentana(aplicacion.inicioPorDefecto())
        GestorAjustes.compartido.abrir(navegador: n)
      }
    }
    app.separar()
    let itemIntegracion = app.opcion(
      tr("Probar integración con Finder…"),
      validar: { Integracion.compartida.ofreceIntegracion },
      tituloDinamico: {
        (Integracion.compartida.activa || Integracion.compartida.modoPermanente)
          ? Integracion.tituloVolver : tr("Probar integración con Finder…")
      }
    ) { Integracion.compartida.alternar() }
    itemIntegracion.ocultarSiInvalido = true
    Integracion.compartida.opcion = itemIntegracion
    app.separar()
    NSApp.servicesMenu = app.grupo(tr("Servicios"))
    NSApp.registerServicesMenuSendTypes(Panel.tiposServicio, returnTypes: [])
    app.separar()
    app.opcion(tr("Ocultar Bespoke Files"), "h") { NSApp.hide(nil) }
    app.opcion(tr("Ocultar otros"), "h", [.option, .command]) { NSApp.hideOtherApplications(nil) }
    app.opcion(tr("Mostrar todo")) { NSApp.unhideAllApplications(nil) }
    app.separar()
    app.opcion(tr("Salir de Bespoke Files"), "q") { NSApp.terminate(nil) }

    let archivo = barra.grupo(tr("Archivo"))
    archivo.opcion(
      tr("Nueva ventana"), "n", validar: { NSApp.modalWindow == nil }
    ) {
      if let aplicacion = Aplicacion.actual {
        let base = aplicacion.activo
        aplicacion.abrirVentana(
          base?.inicioNuevaVentana ?? aplicacion.inicioPorDefecto(), alLadoDe: base?.ventana)
      } else if let n = actual() {
        n.abrirEnNuevaVentana(n.inicioNuevaVentana)
      }
    }
    archivo.opcion(
      tr("Nueva carpeta"), "n", [.shift, .command],
      validar: { navegadorEnFoco().map { !Papelera.esPapelera($0.url) } ?? false }
    ) { navegadorEnFoco()?.nuevaCarpetaInmediata() }
    archivo.opcion(
      tr("Nueva carpeta con la selección"), "n", [.control, .command],
      validar: {
        navegadorEnFoco().map { !$0.seleccion.isEmpty && !Papelera.esPapelera($0.url) } ?? false
      }
    ) { navegadorEnFoco()?.nuevaCarpetaConSeleccion() }
    archivo.opcion(
      tr("Nuevo archivo"),
      validar: { navegadorEnFoco().map { !Papelera.esPapelera($0.url) } ?? false }
    ) { navegadorEnFoco()?.nuevoArchivo() }
    archivo.opcion(
      tr("Nueva pestaña"), "t", validar: { navegadorVentana() != nil }
    ) {
      if let n = navegadorVentana() { n.abrirPestana(n.url, reutilizar: false) }
    }
    archivo.opcion(
      tr("Reabrir pestaña cerrada"), "t", [.shift, .command],
      validar: { navegadorVentana()?.tienePestanasCerradas == true }
    ) { navegadorVentana()?.reabrirPestanaCerrada() }
    archivo.opcion(
      tr("Abrir"), "o",
      validar: { navegadorEnFoco().map { !$0.seleccion.isEmpty } ?? false }
    ) { navegadorEnFoco()?.abrirSeleccion() }
    // Con Vista rápida abierta, la ventana clave es su panel: ⌘Y la cierra.
    func vistaRapidaAbierta() -> Bool {
      QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }
    archivo.opcion(
      tr("Vista rápida"), "y",
      validar: { vistaRapidaAbierta() || navegadorEnFoco().map { !$0.seleccion.isEmpty } ?? false }
    ) {
      if vistaRapidaAbierta() {
        QLPreviewPanel.shared().orderOut(nil)
      } else {
        navegadorEnFoco()?.panel?.rapido()
      }
    }
    let itemCerrar = archivo.opcion(
      respaldo?.tituloCerrar ?? tr("Cerrar ventana"), "w",
      validar: { NSApp.keyWindow != nil },
      tituloDinamico: {
        if let kw = NSApp.keyWindow, !(kw is VentanaArchivos) {
          return tr("Cerrar ventana")
        }
        return actual()?.tituloCerrar ?? tr("Cerrar ventana")
      }
    ) {
      if let kw = NSApp.keyWindow, !(kw is VentanaArchivos) {
        kw.performClose(nil)
      } else if let n = actual() {
        n.cerrar(n.indice)
      }
    }
    Self.cerrarMenuGlobal = itemCerrar
    let cerrarVentana = archivo.opcion(
      tr("Cerrar ventana"), "w", [.shift, .command],
      validar: { (navegadorVentana()?.pestanas.count ?? 0) > 1 }
    ) { navegadorVentana()?.ventana?.performClose(nil) }
    cerrarVentana.ocultarSiInvalido = true
    archivo.separar()
    archivo.opcion(
      tr("Obtener información"), "i",
      validar: { navegadorVentana() != nil }
    ) {
      if let n = navegadorVentana() {
        if let lateral = n.ubicacionEnFocoLateral, !lateral.desconectado {
          n.informacion([lateral.url])
        } else {
          n.informacion(n.seleccion.isEmpty ? [n.url] : n.seleccionOrdenada)
        }
      }
    }
    archivo.opcion(
      tr("Renombrar"), "\u{f705}", [],
      validar: {
        navegadorEnFoco().map { !$0.seleccion.isEmpty && !Papelera.esPapelera($0.url) } ?? false
      }
    ) { navegadorEnFoco()?.renombrar() }
    archivo.opcion(
      tr("Duplicar"), "d",
      validar: {
        navegadorEnFoco().map { !$0.seleccion.isEmpty && !Papelera.esPapelera($0.url) } ?? false
      }
    ) {
      if let n = navegadorEnFoco(), !n.seleccion.isEmpty {
        n.ejecutar(.accion(.duplicar), n.seleccionSinDescendientes)
      }
    }
    archivo.opcion(
      tr("Crear alias"), "a", [.control, .command],
      validar: {
        navegadorEnFoco().map { !$0.seleccion.isEmpty && !Papelera.esPapelera($0.url) } ?? false
      }
    ) {
      if let n = navegadorEnFoco(), !n.seleccion.isEmpty {
        n.ejecutar(.accion(.alias), n.seleccionOrdenada)
      }
    }
    archivo.opcion(
      tr("Mostrar original"), validar: { navegadorEnFoco()?.aliasSeleccionado != nil }
    ) {
      if let n = navegadorEnFoco(), let u = n.aliasSeleccionado { n.mostrarOriginal(u) }
    }
    archivo.separar()
    archivo.opcion(
      tr("Expulsar"), "e",
      validar: {
        if let n = navegadorVentana(), let lateral = n.ubicacionEnFocoLateral {
          return lateral.expulsable && !lateral.desconectado
        }
        return navegadorEnFoco()?.volumenExpulsable != nil
      }
    ) {
      if let n = navegadorVentana(), let lateral = n.ubicacionEnFocoLateral,
        lateral.expulsable, !lateral.desconectado
      {
        n.expulsar(lateral.url)
      } else if let n = navegadorEnFoco(), let vol = n.volumenExpulsable {
        n.expulsar(vol)
      }
    }
    archivo.separar()
    archivo.opcion(
      tr("Mover a la Papelera"), "\u{8}",
      validar: { navegadorEnFoco()?.puedeUsarPapelera ?? false },
      tituloDinamico: { actual()?.tituloPapelera ?? tr("Mover a la Papelera") }
    ) { navegadorEnFoco()?.usarPapelera() }
    archivo.opcion(
      tr("Eliminar inmediatamente…"), "\u{8}", [.option, .command],
      validar: { navegadorEnFoco().map { !$0.seleccion.isEmpty } ?? false }
    ) { navegadorEnFoco()?.eliminarInmediatamente() }
    archivo.opcion(
      tr("Vaciar Papelera…"), "\u{8}", [.shift, .command],
      validar: { navegadorEnFoco() != nil && Papelera.tieneContenido() }
    ) { navegadorEnFoco()?.vaciarPapelera() }

    let ed = barra.grupo(tr("Edición"))
    ed.opcion(
      tr("Deshacer"), "z",
      validar: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.undoManager?.canUndo == true
        }
        return navegadorEnFoco().map { !$0.historial.isEmpty } ?? false
      },
      tituloDinamico: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.undoManager?.undoMenuItemTitle ?? tr("Deshacer")
        }
        return navegadorEnFoco()?.historial.last?.first?.etiqueta ?? tr("Deshacer")
      }
    ) {
      if !Self.edicionTexto(Selector(("undo:"))) { navegadorEnFoco()?.deshacer() }
    }
    ed.opcion(
      tr("Rehacer"), "z", [.shift, .command],
      validar: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.undoManager?.canRedo == true
        }
        return navegadorEnFoco().map { !$0.pilaRehacer.isEmpty } ?? false
      },
      tituloDinamico: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.undoManager?.redoMenuItemTitle ?? tr("Rehacer")
        }
        return tr("Rehacer")
      }
    ) {
      if !Self.edicionTexto(Selector(("redo:"))) { navegadorEnFoco()?.rehacer() }
    }
    ed.separar()
    ed.opcion(
      tr("Cortar"), "x",
      validar: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.isEditable && editor.selectedRange().length > 0
        }
        return navegadorEnFoco().map { !$0.seleccion.isEmpty && !Papelera.esPapelera($0.url) }
          ?? false
      }
    ) {
      if !Self.edicionTexto(#selector(NSText.cut(_:))) { navegadorEnFoco()?.copiar(true) }
    }
    ed.opcion(
      tr("Copiar"), "c",
      validar: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.selectedRange().length > 0
        }
        return navegadorEnFoco().map { !$0.seleccion.isEmpty } ?? false
      }
    ) {
      if !Self.edicionTexto(#selector(NSText.copy(_:))) { navegadorEnFoco()?.copiar(false) }
    }
    ed.opcion(
      tr("Pegar"), "v",
      validar: {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
          return editor.isEditable
            && NSPasteboard.general.canReadObject(forClasses: [NSString.self], options: nil)
        }
        return navegadorEnFoco().map {
          !Papelera.esPapelera($0.url) && !leerURLs($0.portapapeles).isEmpty
        } ?? false
      }
    ) {
      if !Self.edicionTexto(#selector(NSText.paste(_:))) { navegadorEnFoco()?.pegar() }
    }
    ed.alternativa(
      tr("Mover elementos aquí"), tecla: "v", mod: [.option, .command],
      validar: {
        navegadorEnFoco().map {
          !Papelera.esPapelera($0.url) && !leerURLs($0.portapapeles).isEmpty
        } ?? false
      }
    ) {
      if let n = navegadorEnFoco() { n.moverAlPegar(en: n.url) }
    }
    ed.opcion(
      tr("Copiar ruta"), "c", [.option, .command],
      validar: { navegadorEnFoco() != nil }
    ) {
      if let n = navegadorEnFoco() {
        copiarRuta(n.seleccion.isEmpty ? [n.url] : n.seleccionOrdenada)
      }
    }
    ed.opcion(
      tr("Seleccionar todo"), "a",
      validar: {
        if NSApp.keyWindow?.firstResponder is NSTextView { return true }
        return navegadorEnFoco().map { !$0.visibles.isEmpty } ?? false
      }
    ) {
      if !Self.edicionTexto(#selector(NSText.selectAll(_:))), let n = navegadorEnFoco() {
        n.seleccion = Set(n.visibles.map { $0.url })
      }
    }
    ed.separar()
    ed.opcion(
      tr("Buscar en esta carpeta"), "f", validar: { navegadorVentana() != nil }
    ) { navegadorVentana()?.focoBusqueda = true }

    let ver = barra.grupo(tr("Visualización"))
    ver.opcion(
      tr("Íconos"), "1",
      validar: { navegadorVentana() != nil },
      estado: { actual()?.vista.iconos == true ? .on : .off }
    ) { navegadorVentana()?.modo(true) }
    ver.opcion(
      tr("Lista"), "2",
      validar: { navegadorVentana() != nil },
      estado: { actual()?.vista.iconos == false ? .on : .off }
    ) { navegadorVentana()?.modo(false) }
    ver.separar()
    let orden = ver.grupo(tr("Ordenar por"))
    for c in Columna.ordenables + [.ubicacion] {
      let item = orden.opcion(
        c.titulo,
        validar: { navegadorVentana()?.columnasOrdenables.contains(c) == true },
        estado: { actual()?.vista.columna == c ? .on : .off }
      ) { navegadorVentana()?.elegirOrden(c) }
      item.ocultarSiInvalido = c == .ubicacion
    }
    orden.separar()
    orden.opcion(
      tr("Ascendente"),
      validar: { navegadorVentana() != nil },
      estado: { actual()?.vista.ascendente == true ? .on : .off },
      tituloDinamico: {
        actual()?.vista.columna.esFecha == true ? tr("Más antiguos primero") : tr("Ascendente")
      }
    ) {
      if let n = navegadorVentana() { n.ordenar(n.vista.columna, ascendente: true) }
    }
    orden.opcion(
      tr("Descendente"),
      validar: { navegadorVentana() != nil },
      estado: { actual()?.vista.ascendente == false ? .on : .off },
      tituloDinamico: {
        actual()?.vista.columna.esFecha == true ? tr("Más recientes primero") : tr("Descendente")
      }
    ) {
      if let n = navegadorVentana() { n.ordenar(n.vista.columna, ascendente: false) }
    }
    ver.separar()
    ver.opcion(
      tr("Ocultar barra lateral"), "s", [.control, .command],
      validar: { navegadorVentana() != nil },
      tituloDinamico: {
        actual()?.mostrarLateral == true ? tr("Ocultar barra lateral") : tr("Mostrar barra lateral")
      }
    ) { navegadorVentana()?.mostrarLateral.toggle() }
    ver.opcion(
      tr("Mostrar archivos ocultos"), ".", [.shift, .command],
      validar: { navegadorVentana() != nil },
      tituloDinamico: {
        actual()?.ocultos == true ? tr("Ocultar archivos ocultos") : tr("Mostrar archivos ocultos")
      }
    ) {
      if let n = navegadorVentana() {
        n.ocultos.toggle()
        n.cargar()
      }
    }
    ver.opcion(
      tr("Actualizar"), "r", validar: { navegadorVentana() != nil }
    ) {
      if let n = navegadorVentana() {
        n.actualizar()
        n.actualizarUbicaciones()
      }
    }
    let actualizarF5 = ver.opcion(
      tr("Actualizar"), "\u{f708}", [], validar: { navegadorVentana() != nil }
    ) {
      if let n = navegadorVentana() {
        n.actualizar()
        n.actualizarUbicaciones()
      }
    }
    actualizarF5.isHidden = true
    actualizarF5.allowsKeyEquivalentWhenHidden = true
    ver.separar()
    ver.opcion(
      tr("Mostrar opciones de visualización"), "j",
      validar: { actual() != nil },
      tituloDinamico: {
        GestorVista.compartido.tituloAccion
      }
    ) {
      if let n = actual() { GestorVista.compartido.alternar(navegador: n) }
    }

    let ir = barra.grupo(tr("Ir"))
    ir.opcion(
      tr("Atrás"), "[",
      validar: { navegadorEnFoco().map { !$0.pestanas[$0.indice].antes.isEmpty } ?? false }
    ) { navegadorEnFoco()?.atras() }
    ir.opcion(
      tr("Adelante"), "]",
      validar: { navegadorEnFoco().map { !$0.pestanas[$0.indice].despues.isEmpty } ?? false }
    ) { navegadorEnFoco()?.adelante() }
    ir.opcion(
      tr("Carpeta superior"), "\u{f700}",
      validar: { navegadorEnFoco().map { $0.url.path != "/" } ?? false }
    ) { navegadorEnFoco()?.subir() }
    ir.separar()
    let puedeIr = { NSApp.modalWindow == nil && !editandoTexto() }
    ir.opcion(tr("Carpeta personal"), "h", [.shift, .command], validar: puedeIr) {
      irA(FileManager.default.homeDirectoryForCurrentUser)
    }
    ir.opcion(tr("Escritorio"), "d", [.shift, .command], validar: puedeIr) {
      irA(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true))
    }
    ir.opcion(tr("Documentos"), "o", [.shift, .command], validar: puedeIr) {
      irA(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true))
    }
    ir.opcion(tr("Descargas"), "l", [.option, .command], validar: puedeIr) {
      irA(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true))
    }
    ir.opcion(tr("Aplicaciones"), "a", [.shift, .command], validar: puedeIr) {
      irA(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }
    ir.opcion(tr("Disco interno"), "c", [.shift, .command], validar: puedeIr) {
      irA(URL(fileURLWithPath: "/", isDirectory: true))
    }
    ir.separar()
    let irL = ir.opcion(tr("Ir a la carpeta…"), "l", validar: { navegadorVentana() != nil }) {
      navegadorVentana()?.irRuta()
    }
    irL.isHidden = true
    irL.allowsKeyEquivalentWhenHidden = true
    ir.opcion(
      tr("Ir a la carpeta…"), "g", [.shift, .command], validar: { navegadorVentana() != nil }
    ) { navegadorVentana()?.irRuta() }
    ir.opcion(
      tr("Conectar al servidor…"), "k",
      validar: { NSApp.modalWindow == nil && (actual() != nil || Aplicacion.actual != nil) }
    ) {
      if let n = actual() {
        n.conectar()
      } else if let aplicacion = Aplicacion.actual {
        let n = aplicacion.abrirVentana(aplicacion.inicioPorDefecto())
        n.conectar()
      }
    }
    ir.opcion(
      tr("Download Station…"), "k", [.option, .command],
      validar: { NSApp.modalWindow == nil && (actual() != nil || Aplicacion.actual != nil) }
    ) {
      if let n = actual() {
        GestorVentanaSynology.compartido.abrir(navegador: n)
      } else if let aplicacion = Aplicacion.actual {
        let n = aplicacion.abrirVentana(aplicacion.inicioPorDefecto())
        GestorVentanaSynology.compartido.abrir(navegador: n)
      }
    }

    let v = barra.grupo(tr("Ventana"))
    v.opcion(
      tr("Minimizar"), "m",
      validar: { NSApp.keyWindow?.styleMask.contains(.miniaturizable) == true }
    ) {
      NSApp.keyWindow?.miniaturize(nil)
    }
    v.separar()
    let tabAnterior: () -> Void = {
      if let n = navegadorVentana(), n.pestanas.count > 1 {
        n.elegir((n.indice + n.pestanas.count - 1) % n.pestanas.count)
      }
    }
    let tabSiguiente: () -> Void = {
      if let n = navegadorVentana(), n.pestanas.count > 1 {
        n.elegir((n.indice + 1) % n.pestanas.count)
      }
    }
    let hayVariasPestanas = { (navegadorVentana()?.pestanas.count ?? 0) > 1 }
    v.opcion(tr("Pestaña anterior"), "[", [.shift, .command], validar: hayVariasPestanas, tabAnterior)
    let prevCtrlTab = v.opcion(
      tr("Pestaña anterior"), "\t", [.control, .shift], validar: hayVariasPestanas, tabAnterior)
    prevCtrlTab.isHidden = true
    prevCtrlTab.allowsKeyEquivalentWhenHidden = true
    v.opcion(tr("Pestaña siguiente"), "]", [.shift, .command], validar: hayVariasPestanas, tabSiguiente)
    let nextCtrlTab = v.opcion(
      tr("Pestaña siguiente"), "\t", .control, validar: hayVariasPestanas, tabSiguiente)
    nextCtrlTab.isHidden = true
    nextCtrlTab.allowsKeyEquivalentWhenHidden = true
    v.opcion(
      tr("Mover pestaña a ventana nueva"), validar: hayVariasPestanas
    ) {
      if let n = navegadorVentana() { n.separarPestana(n.indice) }
    }
    v.opcion(
      tr("Combinar todas las ventanas"),
      validar: { (Aplicacion.actual?.ventanas.count ?? 0) > 1 }
    ) { Aplicacion.actual?.combinarVentanas() }
    NSApp.windowsMenu = v

    // El sistema agrega el buscador de comandos al menú Ayuda.
    NSApp.helpMenu = barra.grupo(tr("Ayuda"))
    return barra
  }
}
