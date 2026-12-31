// SPDX-License-Identifier: MIT
import AppKit
import UniformTypeIdentifiers

extension NSMenu {
  func simbolo(_ sf: String) {
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
    guard let item = items.last else { return }
    item.image = NSImage(systemSymbolName: sf, accessibilityDescription: nil)?
      .withSymbolConfiguration(config)
    if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
  }
}

// El menú del sistema se actualiza al abrirse, con la selección vigente como solicitante.
final class MenuSeleccion: NSMenu, NSMenuDelegate {
  weak var destino: NSMenuItem?
  private var original: NSMenuItem?
  override init(title: String) {
    super.init(title: title)
    delegate = self
  }
  required init(coder: NSCoder) { fatalError() }
  func menuWillOpen(_ menu: NSMenu) {
    // Un NSMenu solo puede tener un padre. Se conserva el delegado de Servicios de AppKit.
    guard let destino, let servicios = NSApp.servicesMenu, let padre = servicios.supermenu,
      let item = padre.items.first(where: { $0.submenu === servicios }), item !== destino
    else { return }
    original = item
    item.submenu = nil
    destino.submenu = servicios
  }
  func menuDidClose(_ menu: NSMenu) {
    guard let item = original, let servicios = destino?.submenu else { return }
    destino?.submenu = nil
    item.submenu = servicios
    original = nil
  }
}

extension Panel: NSServicesMenuRequestor {
  static let nombres = NSPasteboard.PasteboardType("NSFilenamesPboardType")
  static let tiposServicio: [NSPasteboard.PasteboardType] = [.fileURL, .URL, nombres]
  func writeSelection(to p: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
    let archivos = n.seleccionOrdenada
    guard !archivos.isEmpty else { return false }
    if types.contains(.fileURL) || types.contains(.URL) {
      p.clearContents()
      return p.writeObjects(archivos as [NSURL])
    }
    if types.contains(Self.nombres) {
      p.declareTypes([Self.nombres], owner: nil)
      return p.setPropertyList(archivos.map { $0.path }, forType: Self.nombres)
    }
    return false
  }
}

final class MenuAbrir: NSMenu, NSMenuDelegate {
  let urls: [URL]
  init(_ urls: [URL]) {
    self.urls = urls
    super.init(title: tr("Abrir con"))
    formatoContextual()
    delegate = self
    opcion(tr("Otra…")) { Self.elegir(urls) }
  }
  required init(coder: NSCoder) { fatalError() }
  static func abrir(_ archivos: [URL], con app: URL) {
    NSWorkspace.shared.open(
      archivos, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()
    ) { _, error in
      if let error { DispatchQueue.main.async { avisar(error.localizedDescription) } }
    }
  }
  static func elegir(_ urls: [URL]) {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.applicationBundle]
    p.canChooseDirectories = false
    p.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    p.title = tr("Elegir aplicación")
    p.prompt = tr("Abrir")
    if p.runModal() == .OK, let app = p.url { abrir(urls, con: app) }
  }
  static func nombre(_ app: URL) -> String {
    let etiqueta = FileManager.default.displayName(atPath: app.path)
    return etiqueta.hasSuffix(".app") ? String(etiqueta.dropLast(4)) : etiqueta
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    guard let primero = urls.first else { return }
    let ws = NSWorkspace.shared
    var extensiones = Set<String>()
    let muestra = urls.filter {
      extensiones.insert($0.hasDirectoryPath ? "/" : $0.pathExtension.lowercased()).inserted
    }
    var aplicaciones = Set(ws.urlsForApplications(toOpen: primero))
    var principal = ws.urlForApplication(toOpen: primero)
    for u in muestra.dropFirst() {
      aplicaciones.formIntersection(ws.urlsForApplications(toOpen: u))
      if ws.urlForApplication(toOpen: u) != principal { principal = nil }
    }
    if let principal { aplicaciones.remove(principal) }
    removeAllItems()
    var vistos = Set<String>()
    func agregar(_ app: URL, _ predeterminada: Bool) {
      let id = Bundle(url: app)?.bundleIdentifier ?? app.path
      guard id != "com.arithon.archivos", vistos.insert(id).inserted else { return }
      let base = Self.nombre(app)
      let sufijo = predeterminada ? tr(" (predeterminada)") : ""
      let nombre = base + sufijo
      let elegidos = urls
      opcion(nombre) { Self.abrir(elegidos, con: app) }
      if predeterminada, let item = items.last {
        let texto = NSMutableAttributedString(
          string: nombre, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        texto.addAttribute(
          .foregroundColor, value: NSColor.secondaryLabelColor,
          range: NSRange(location: (base as NSString).length, length: (sufijo as NSString).length))
        item.attributedTitle = texto
      }
      let icono = ws.icon(forFile: app.path).copy() as? NSImage
      icono?.size = NSSize(width: 16, height: 16)
      items.last?.image = icono
      if #available(macOS 27.0, *) { items.last?.preferredImageVisibility = .visible }
    }
    if let principal { agregar(principal, true) }
    if !items.isEmpty { separar() }
    for app in aplicaciones.sorted(by: {
      Self.nombre($0).localizedStandardCompare(Self.nombre($1)) == .orderedAscending
    }) {
      agregar(app, false)
    }
    if items.last?.isSeparatorItem == false { separar() }
    let elegidos = urls
    opcion("App Store…") {
      var enlace = URLComponents(string: "macappstore://itunes.apple.com/search")
      enlace?.queryItems = [
        URLQueryItem(
          name: "term", value: primero.pathExtension.isEmpty ? "files" : primero.pathExtension)
      ]
      if let url = enlace?.url { NSWorkspace.shared.open(url) }
    }
    opcion(tr("Otra…")) { Self.elegir(elegidos) }
  }
}

/// DaisyDisk analiza solo la carpeta o el disco que recibe. Sin la app instalada, las opciones no aparecen.
enum DaisyDisk {
  /// Costuras para las pruebas.
  static var aplicacion: () -> URL? = {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.daisydiskapp.DaisyDiskStandAlone")
  }
  static var abrir: (URL, URL) -> Void = { carpeta, app in MenuAbrir.abrir([carpeta], con: app) }

  /// Disco donde está un elemento, siguiendo los enlaces como hace DaisyDisk con las carpetas.
  static func disco(de u: URL) throws -> URL {
    let raiz = URL(fileURLWithPath: "/", isDirectory: true)
    let v = try u.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeURLKey]).volume ?? raiz
    // macOS reparte el disco interno en volúmenes ocultos: Safari, por ejemplo, está en Preboot.
    return v.path.hasPrefix("/System/Volumes/") ? raiz : v
  }
  /// Consulta el disco fuera del hilo principal: un NAS que no responde no detiene la ventana.
  static func abrirDisco(de u: URL, con app: URL) {
    DispatchQueue.global(qos: .userInitiated).async {
      let disco = Result { try Self.disco(de: u) }
      DispatchQueue.main.async {
        switch disco {
        case .success(let d): abrir(d, app)
        case .failure(let error): avisar(error.localizedDescription)
        }
      }
    }
  }
}

extension Navegador {
  func esDisco(_ u: URL) -> Bool { u.path == "/" || (discos + red).contains { $0.url.clave == u.clave } }
  /// La carpeta sola y el disco completo; un archivo solo tiene la segunda, y un disco, la primera.
  func opcionesDaisyDisk(_ m: NSMenu, _ u: URL, carpeta: Bool = true) {
    guard let app = DaisyDisk.aplicacion() else { return }
    if carpeta { m.opcion(tr("Abrir en DaisyDisk")) { DaisyDisk.abrir(u, app) } }
    if !esDisco(u) {
      m.opcion(tr("Abrir el disco completo en DaisyDisk")) { DaisyDisk.abrirDisco(de: u, con: app) }
    }
  }
  func informacion(_ archivos: [URL]) {
    GestorInfo.compartido.abrir(archivos, navegador: self)
  }

  func rapidas(_ m: NSMenu, _ urls: [URL], carpeta: URL?) {
    let imagenes = urls.allSatisfy { AccionArchivo.imagen($0) }
    let pdfs = urls.allSatisfy { AccionArchivo.esPDF($0) }
    if imagenes || pdfs {
      m.opcion(tr("Girar a la izquierda en una copia")) { self.ejecutar(.accion(.girar), urls) }
    }
    if imagenes {
      let convertir = m.grupo(tr("Convertir imagen"))
      convertir.formatoContextual()
      convertir.opcion("JPEG") { self.ejecutar(.accion(.jpeg), urls) }
      convertir.opcion("PNG") { self.ejecutar(.accion(.png), urls) }
    }
    if (urls.count > 1 || imagenes)
      && urls.allSatisfy({ AccionArchivo.imagen($0) || AccionArchivo.esPDF($0) })
    {
      m.opcion(urls.count > 1 ? tr("Combinar en PDF") : tr("Crear PDF")) {
        self.ejecutar(.accion(.pdf), urls)
      }
    }
    if !m.items.isEmpty { m.separar() }
    m.opcion(tr("Copiar ruta")){copiarRuta(urls)}
    m.opcion(tr("Copiar nombres")) {
      let p = NSPasteboard.general
      p.clearContents()
      p.setString(urls.map { $0.lastPathComponent }.joined(separator: "\n"), forType: .string)
    }
    let directorio = carpeta ?? url
    m.opcion(tr("Abrir carpeta en Terminal")) { self.abrirEnTerminal(directorio) }
    m.opcion(tr("Mostrar en Finder")) { Nube.mostrarEnFinder(urls) }
  }
  func menuSeleccion(_ urls: [URL], carpeta: URL?, enPapelera: Bool? = nil) -> NSMenu {
    let papelera = enPapelera ?? Papelera.esPapelera(url)
    let m = MenuSeleccion(title: "")
    m.formatoContextual()
    m.allowsContextMenuPlugIns = false
    let unicaEntrada = urls.count == 1 ? entrada(de: urls[0]) : nil
    m.opcion(tr("Abrir")) { self.abrirSeleccion() }
    let abrir = NSMenuItem(title: tr("Abrir con"), action: nil, keyEquivalent: "")
    abrir.submenu = MenuAbrir(urls)
    m.addItem(abrir)
    if let entrada = unicaEntrada, entrada.esPaquete {
      m.opcion(tr("Mostrar contenido del paquete")) { self.ir(urls[0]) }
    }
    if let u = carpeta {
      m.opcion(tr("Abrir en otra pestaña")) { self.abrirPestana(u, reutilizar: false) }
      m.opcion(tr("Abrir en ventana nueva")) { self.abrirEnNuevaVentana(u) }
      opcionesDaisyDisk(m, u)
      m.opcion(esFavorita(u) ? tr("Quitar de favoritos") : tr("Añadir a favoritos")) { self.favorito(u) }
    } else if urls.count == 1 {
      opcionesDaisyDisk(m, urls[0], carpeta: false)
    }
    if urls.count == 1,
      urls[0].deletingLastPathComponent().clave != url.clave
    {
      m.opcion(tr("Mostrar en carpeta contenedora")) {
        self.ir(urls[0].deletingLastPathComponent(), enfocar: urls[0])
      }
    }
    if let entrada = unicaEntrada, entrada.esAlias || entrada.esEnlace {
      m.opcion(tr("Mostrar original")) { self.mostrarOriginal(urls[0]) }
    }
    if urls.count == 1,
      let vol = (discos + red).first(where: { $0.expulsable && $0.url.clave == urls[0].clave })
    {
      m.separar()
      m.opcion(tr("Expulsar")) { self.expulsar(vol.url) }
      m.simbolo("eject")
    }
    m.separar()
    if papelera {
      if urls.contains(where: { Papelera.origen(de: $0, defaults: prefs.valores) != nil }) {
        m.opcion(tr("Sacar de la Papelera")) { self.sacarDePapelera() }
        m.simbolo("arrow.uturn.backward")
      }
      m.opcion(tr("Eliminar inmediatamente…")) { self.eliminarInmediatamente() }
      m.simbolo("trash")
    } else {
      m.opcion(tr("Mover a la Papelera")) { self.trash() }
      m.simbolo("trash")
      m.alternativa(tr("Eliminar inmediatamente…")) { self.eliminarInmediatamente() }
    }
    m.separar()
    m.opcion(tr("Obtener información")) { self.informacion(urls) }
    if !papelera {
      if urls.count == 1 {
        m.opcion(tr("Renombrar")) { self.renombrar() }
      } else {
        m.opcion(tr("Renombrar %@ elementos…", Idioma.numero(urls.count))) { self.renombrar() }
      }
    }
    if urls.count > 1 && !papelera {
      m.opcion(tr("Nueva carpeta con la selección")) { self.nuevaCarpetaConSeleccion() }
    }
    let archivo = urls[0].lastPathComponent
    let nombreCorto =
      archivo.count > 47 ? String(archivo.prefix(30)) + "…" + String(archivo.suffix(14)) : archivo
    let comprimir = urls.count==1 ? tr("Comprimir «%@»",nombreCorto):tr("Comprimir %@ elementos",Idioma.numero(urls.count))
    if !papelera, AccionArchivo.puedeComprimir(urls, en: url) {
      let ventana = url
      m.opcion(comprimir) { self.ejecutar(.accion(.comprimirFormato(.zip, en: ventana)), urls) }
      let formatos = m.grupo(tr("Comprimir como"))
      formatos.formatoContextual()
      for fmt in FormatoArchivo.allCases {
        formatos.opcion(fmt.titulo) { self.ejecutar(.accion(.comprimirFormato(fmt, en: ventana)), urls) }
      }
    }
    let todosComprimidos =
      !urls.isEmpty
      && urls.allSatisfy { u in
        AccionArchivo.esArchivoComprimido(u)
          && !(entrada(de: u)?.carpeta ?? u.hasDirectoryPath)
      }
    if todosComprimidos {
      m.opcion(tr("Extraer aquí")) { self.descomprimir(urls) }
    }
    let todosTorrents =
      !papelera && !urls.isEmpty
      && urls.allSatisfy { u in
        u.pathExtension.lowercased() == "torrent"
          && !(entrada(de: u)?.carpeta ?? u.hasDirectoryPath)
      }
    if todosTorrents {
      m.opcion(tr("Enviar a Download Station")) {
        GestorVentanaSynology.compartido.enviarTorrents(urls, navegador: self)
      }
      m.simbolo("arrow.down.circle")
    }
    if !papelera {
      m.opcion(tr("Duplicar")) { self.ejecutar(.accion(.duplicar), urls) }
      m.opcion(urls.count == 1 ? tr("Crear alias") : tr("Crear alias de los elementos")) {
        self.ejecutar(.accion(.alias), urls)
      }
    }
    m.opcion(tr("Vista rápida")) { self.panel?.rapido() }
    if !papelera { m.opcion(tr("Cortar")) { self.copiar(true) } }
    m.opcion(tr("Copiar")) { self.copiar(false) }
    m.alternativa(tr("Copiar ruta")) { copiarRuta(urls) }
    if let u = carpeta, !papelera,
      portapapeles.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    {
      m.opcion(tr("Pegar dentro de «%@»", nombreCorto)) { self.pegar(en: u) }
      m.alternativa(tr("Mover elementos aquí")) { self.moverAlPegar(en: u) }
    }
    let seleccionadas = visibles.filter { seleccion.contains($0.url) }
    let enNube = seleccionadas.filter { $0.nube != .ninguno || Nube.esEnNube($0.url) }
    let enlace = urls.count == 1 && Nube.esDeDrive(urls[0]) ? Nube.enlaceDrive(urls[0]) : nil
    if !enNube.isEmpty || enlace != nil {
      m.separar()
      if enNube.contains(where: { $0.nube == .enNube || $0.carpeta }) {
        m.opcion(tr("Descargar ahora")) { Nube.descargar(urls, navegador: self) }
        m.simbolo("icloud.and.arrow.down")
      }
      if enNube.contains(where: { $0.nube == .descargado && !$0.carpeta }) {
        m.opcion(tr("Quitar descarga")) { Nube.quitarDescarga(urls, navegador: self) }
        m.simbolo("icloud.slash")
      }
      if let enlace {
        m.opcion(tr("Abrir en Google Drive")) { NSWorkspace.shared.open(enlace) }
        m.simbolo("globe")
        m.opcion(tr("Copiar enlace de Google Drive")) {
          let p = NSPasteboard.general
          p.clearContents()
          p.setString(enlace.absoluteString, forType: .string)
        }
        m.simbolo("link")
      }
      m.opcion(tr("Mostrar en Finder")) { Nube.mostrarEnFinder(urls) }
      m.simbolo("folder")
    }
    m.separar()
    let compartir = NSSharingServicePicker(items: urls).standardShareMenuItem
    compartir.title = tr("Compartir…")
    m.addItem(compartir)
    m.simbolo("square.and.arrow.up")
    m.separar()
    let acciones = m.grupo(tr("Acciones rápidas"))
    acciones.formatoContextual()
    m.simbolo("gearshape")
    rapidas(acciones, urls, carpeta: carpeta)
    _ = m.grupo(tr("Servicios"))
    m.destino = m.items.last
    m.simbolo("gearshape.2")
    return m
  }
}
