// SPDX-License-Identifier: MIT
import AppKit
import CryptoKit
import ImageIO
import PDFKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

enum PrivilegioPOSIX: Int, CaseIterable, Hashable {
  case lecturaEscritura = 6
  case soloLectura = 4
  case soloEscritura = 2
  case sinAcceso = 0

  var titulo: String {
    switch self {
    case .lecturaEscritura: return tr("Lectura y escritura")
    case .soloLectura: return tr("Solo lectura")
    case .soloEscritura: return tr("Solo escritura")
    case .sinAcceso: return tr("Sin acceso")
    }
  }

  static func desdeBits(_ bits: UInt16) -> Self {
    switch bits & 6 {
    case 6: return .lecturaEscritura
    case 4: return .soloLectura
    case 2: return .soloEscritura
    default: return .sinAcceso
    }
  }
}

enum NivelPermiso { case dueno, grupo, otros }

final class VentanaInfo: NSPanel {
  weak var modelo: ModeloInfo?
  // Mientras se escribe el nombre, Escape solo lo descarta, como en la lista; el siguiente cierra.
  override func cancelOperation(_ sender: Any?) {
    guard let editor = firstResponder as? NSTextView, editor.isFieldEditor, let modelo else {
      return close()
    }
    modelo.descartarNombre()
    // Al terminar la edición, el campo devuelve al modelo el texto que tenga el editor.
    if editor.isEditable { editor.string = modelo.nombreEditado }
    makeFirstResponder(nil)
  }
}

final class GestorInfo: NSObject, NSWindowDelegate {
  static let compartido = GestorInfo()
  private var abiertas = [String: (ventana: NSWindow, modelo: ModeloInfo)]()
  private var observadorEstado: NSObjectProtocol?

  override init() {
    super.init()
    observadorEstado = NotificationCenter.default.addObserver(
      forName: Navegador.cambioCompartido, object: nil, queue: .main
    ) { [weak self] aviso in
      guard let self else { return }
      let origen = aviso.object as? Navegador
      let defecto = UserDefaults.standard.bool(forKey: "grafito")
      for (_, par) in self.abiertas {
        if let origen, let nav = par.modelo.navegador, nav.prefs.valores !== origen.prefs.valores {
          continue
        }
        let g = origen?.grafito ?? par.modelo.navegador?.grafito ?? defecto
        let aj = origen?.ajustes ?? par.modelo.navegador?.ajustes ?? AjustesApp.leer()
        if par.modelo.grafito != g { par.modelo.grafito = g }
        if par.modelo.ajustes != aj { par.modelo.ajustes = aj }
        let trans = aj.transparencia > 0.001
        par.ventana.isOpaque = !trans
        par.ventana.backgroundColor = trans ? .clear : Colores(grafito: g).fondo
      }
    }
  }

  func abrir(_ archivos: [URL], navegador: Navegador) {
    guard !archivos.isEmpty else { return }
    let clave = archivos.map { $0.clave }.sorted().joined(separator: "\n")
    if let existente = abiertas[clave] {
      existente.modelo.grafito = navegador.grafito
      existente.modelo.ajustes = navegador.ajustes
      let trans = navegador.ajustes.transparencia > 0.001
      existente.ventana.isOpaque = !trans
      existente.ventana.backgroundColor = trans ? .clear : Colores(grafito: navegador.grafito).fondo
      existente.modelo.aviso = nil
      existente.modelo.recargar()
      existente.ventana.makeKeyAndOrderFront(nil)
      return
    }
    let modelo = ModeloInfo(archivos, navegador: navegador)
    let altoPantalla = (navegador.ventana?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
    let altoInicial = min(790, max(540, altoPantalla - 80))
    let w = VentanaInfo(
      contentRect: NSRect(x: 0, y: 0, width: 310, height: altoInicial),
      styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
      backing: .buffered, defer: false)
    w.isFloatingPanel = false
    w.hidesOnDeactivate = false
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.titlebarSeparatorStyle = .none
    w.isMovableByWindowBackground = true
    let trans = navegador.ajustes.transparencia > 0.001
    w.isOpaque = !trans
    w.backgroundColor = trans ? .clear : Colores(grafito: navegador.grafito).fondo
    w.minSize = NSSize(width: 286, height: 360)
    w.maxSize = NSSize(width: 480, height: 900)
    let nombreTitulo: String = {
      guard archivos.count == 1 else { return "" }
      let u = archivos[0]
      if u.path == "/" || (try? u.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true,
        let vol = try? u.resourceValues(forKeys: [.volumeNameKey]).volumeName, !vol.isEmpty
      {
        return vol
      }
      return navegador.nombre(u)
    }()
    w.title =
      archivos.count == 1
      ? tr("Información de «%@»", nombreTitulo)
      : tr("Información (%@ elementos)", Idioma.numero(archivos.count))
    w.modelo = modelo
    let host = NSHostingView(rootView: VistaInfo(m: modelo))
    host.sizingOptions = []
    w.contentView = host
    w.delegate = self
    if let origen = navegador.ventana ?? NSApp.keyWindow {
      let desplazamiento = CGFloat(abiertas.count % 6) * 22
      var p = NSPoint(
        x: origen.frame.maxX - w.frame.width - 28 - desplazamiento,
        y: origen.frame.maxY - w.frame.height - 46 - desplazamiento)
      if let vis = (origen.screen ?? NSScreen.main)?.visibleFrame {
        p.x = max(vis.minX + 12, min(p.x, vis.maxX - w.frame.width - 12))
        p.y = max(vis.minY + 12, min(p.y, vis.maxY - w.frame.height - 12))
      }
      w.setFrameOrigin(p)
    } else {
      w.center()
    }
    modelo.alCambiarRuta = { [weak self, weak w] vieja, nueva in
      guard let self, let w, let par = self.abiertas.removeValue(forKey: vieja) else { return }
      self.abiertas[nueva] = par
      w.title = tr("Información de «%@»", URL(fileURLWithPath: nueva).titulo)
    }
    abiertas[clave] = (w, modelo)
    modelo.recargar()
    w.makeKeyAndOrderFront(nil)
    Aplicacion.actual?.actualizarMenus()
  }

  func ventanaAbierta(para url: URL) -> NSWindow? {
    abiertas[url.clave]?.ventana
  }

  var cantidadAbiertas: Int { abiertas.count }

  func cerrarTodas() {
    let lista = Array(abiertas.values)
    abiertas.removeAll()
    for (w, m) in lista {
      // La app termina: lo pendiente se guarda antes de seguir.
      m.cerrar(asincrono: false)
      w.close()
    }
  }

  func windowDidBecomeKey(_ notification: Notification) {
    let w = notification.object as? NSWindow
    abiertas.values.first { $0.ventana === w }?.modelo.revisar()
  }
  func windowWillClose(_ notification: Notification) {
    guard let w = notification.object as? NSWindow,
      let clave = abiertas.first(where: { $0.value.ventana === w })?.key
    else { return }
    if let par = abiertas.removeValue(forKey: clave) {
      par.modelo.cerrar()
    }
    Aplicacion.actual?.actualizarMenus()
  }
}

final class ModeloInfo: ObservableObject {
  @Published var urls: [URL]
  weak var navegador: Navegador?
  @Published var grafito: Bool
  @Published var ajustes: AjustesApp
  @Published var icono = NSImage()
  @Published var nombreEditado = ""
  @Published var clase = ""
  @Published var simboloClase: (sf: String, rgb: Int) = ("doc", 0x8f9bb0)
  @Published var tamanoTexto = ""
  @Published var tamanoCorto = ""
  @Published var calculando = false
  @Published var ubicacion = ""
  @Published var ubicacionMigas = ""
  @Published var ubicacionMultiple = false
  @Published var creacion = ""
  @Published var modificacion = ""
  @Published var modificacionCorta = ""
  @Published var estadoNube: String?
  @Published var original: URL?
  @Published var esVolumen = false
  @Published var formatoVolumen: String?
  @Published var capacidadVolumen: String?
  @Published var disponibleVolumen: String?
  @Published var usadoVolumen: String?
  @Published var dimensiones: String?
  @Published var paginasPDF: Int?
  @Published var bloqueado = false
  @Published var ocultarExtension = false
  @Published var tieneExtension = false
  @Published var esEnlace = false
  @Published var esCarpeta = false
  @Published var esUnico = true
  @Published var puedeEditarNombre = false
  @Published var puedeBloquear = false
  @Published var comentario = ""
  @Published var puedeComentar = false
  @Published var aplicaciones = [URL]()
  @Published var appPredeterminada: URL?
  @Published var appElegida: URL?
  @Published var tipoUT: UTType?
  @Published var permisosTexto = ""
  @Published var propietario = ""
  @Published var duenoNombre = ""
  @Published var grupoNombre = ""
  @Published var permisoDueno: PrivilegioPOSIX = .lecturaEscritura
  @Published var permisoGrupo: PrivilegioPOSIX = .soloLectura
  @Published var permisoOtros: PrivilegioPOSIX = .soloLectura
  @Published var modoOctal = ""
  @Published var puedeCambiarPermisos = false
  @Published var carpetasMulti = 0
  @Published var archivosMulti = 0
  @Published var sha256: String?
  @Published var calculandoHash = false
  @Published var puedeCalcularHash = false
  @Published var vistaPrevia: NSImage?
  @Published var cargandoPrevia = false
  @Published var aviso: String?
  var alCambiarRuta: ((String, String) -> Void)?

  private let candado = NSLock()
  private var generacion = 0
  private var renombrando = false
  /// Cambios pedidos mientras se renombra: se aplican al terminar, ya con la ruta nueva.
  private var alRenombrar = [() -> Void]()
  private var cerrada = false
  /// El elemento que muestra la ventana. Si la ruta pasa a ser de otro, no se escribe en ella.
  private var identidad: [UInt64]?
  /// Cómo estaba el elemento en la última lectura.
  private var vista: Huella?
  /// La sección «Vista previa» está abierta: se vuelve a cargar con cada recarga.
  var previaAbierta = false
  private var comentarioOriginal = ""
  private var soloEnNubeItem = false

  init(_ urls: [URL], navegador: Navegador) {
    self.urls = urls
    self.navegador = navegador
    self.grafito = navegador.grafito
    self.ajustes = navegador.ajustes
    self.esUnico = urls.count == 1
    if let primero = urls.first {
      self.nombreEditado = primero.path == "/" ? navegador.nombre(primero) : primero.lastPathComponent
    }
  }

  /// Guarda lo pendiente al cerrarse la ventana; lo que falle ya solo se puede avisar aparte.
  func cerrar(asincrono: Bool = true) {
    cancelar()
    guardarPendientes(asincrono: asincrono)
  }

  func cancelar() {
    candado.lock()
    generacion += 1
    cerrada = true
    candado.unlock()
  }

  private func guardarPendientes(asincrono: Bool = false) {
    guardarComentarioSiCambio()
    aplicarNombre(asincrono: asincrono)
  }

  private func informar(_ error: String) {
    if cerrada { avisar(error) } else { aviso = error }
  }

  private static func identidad(_ u: URL) -> [UInt64]? {
    var s = stat()
    guard lstat(u.path, &s) == 0 else { return nil }
    return [UInt64(truncatingIfNeeded: s.st_dev), s.st_ino]
  }

  private static func comprobar(_ u: URL, es identidad: [UInt64]?) throws {
    guard let identidad, Self.identidad(u) == identidad else {
      throw Fallo(
        tr(
          "«%@» ya no es el elemento que abriste en esta ventana, así que no se aplicó el cambio. Vuelve a obtener su información.",
          u.lastPathComponent))
    }
  }

  /// Toda escritura de esta ventana pasa por aquí o por `aplicarNombre`.
  private func editar(_ cambio: @escaping (URL) throws -> Void) {
    guard esUnico else { return }
    if renombrando {
      alRenombrar.append { self.editar(cambio) }
      return
    }
    guard let u = urls.first else { return }
    do {
      try Self.comprobar(u, es: identidad)
      try cambio(u)
    } catch { informar(error.localizedDescription) }
  }

  private func tokenActual() -> Int {
    candado.lock()
    defer { candado.unlock() }
    return generacion
  }

  /// Al volver a la ventana: si otra app guardó el documento, muestra el de ahora y permite editarlo.
  func revisar() {
    guard esUnico, !renombrando, let vista, let u = urls.first else { return }
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard Operaciones.existeEnDisco(u), !vista.vale(para: u) else { return }
      DispatchQueue.main.async { self?.recargar() }
    }
  }

  func recargar() {
    candado.lock()
    generacion += 1
    let token = generacion
    candado.unlock()
    // URL nuevas: las que llegan de la lista traen guardados el tamaño, las fechas y el bloqueo de entonces.
    let objetivos = urls.map { URL(fileURLWithPath: $0.path, isDirectory: $0.hasDirectoryPath) }
    guard let primero = objetivos.first else { return }
    esUnico = objetivos.count == 1
    sha256 = nil
    calculandoHash = false
    puedeCalcularHash = false

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self else { return }
      let fm = FileManager.default
      let claves: Set<URLResourceKey> = [
        .localizedTypeDescriptionKey, .creationDateKey, .contentModificationDateKey,
        .fileSizeKey, .totalFileAllocatedSizeKey, .isDirectoryKey, .isPackageKey,
        .isVolumeKey, .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeLocalizedFormatDescriptionKey,
        .isReadableKey, .isWritableKey, .isAliasFileKey, .isSymbolicLinkKey,
        .isUserImmutableKey, .hasHiddenExtensionKey, .contentTypeKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
        .ubiquitousItemIsDownloadingKey, .ubiquitousItemIsUploadingKey,
        .ubiquitousItemHasUnresolvedConflictsKey,
      ]
      let fecha = DateFormatter()
      fecha.locale = Idioma.locale
      fecha.dateStyle = .long
      fecha.timeStyle = .short

      let nodo = Self.identidad(primero)
      let huella = Huella(primero, dentro: .nada)
      let ic = NSWorkspace.shared.icon(forFile: primero.path)
      let valores = objetivos.compactMap { try? $0.resourceValues(forKeys: claves) }
      let padres = Set(objetivos.map { $0.deletingLastPathComponent().clave })
      let multiUbic = objetivos.count > 1 && padres.count > 1
      let ubic = multiUbic ? tr("Varias ubicaciones") : primero.deletingLastPathComponent().path

      if objetivos.count == 1, let v = valores.first {
        let esVol = v.isVolume == true || primero.path == "/"
        let esDirReal = v.isDirectory == true
        let esPaq = v.isPackage == true
        let dir = esDirReal && !esPaq
        let cls = v.localizedTypeDescription ?? (dir ? tr("Carpeta") : tr("Archivo"))
        let crea = v.creationDate.map { fecha.string(from: $0) } ?? "—"
        let mod = v.contentModificationDate.map { fecha.string(from: $0) } ?? "—"
        var orig: URL?
        if v.isAliasFile == true && v.isSymbolicLink != true {
          orig = try? URL(resolvingAliasFileAt: primero, options: [.withoutUI, .withoutMounting])
        } else if v.isSymbolicLink == true {
          // Un enlace roto no se resuelve: se muestra su destino tal como está escrito.
          if let destino = try? fm.destinationOfSymbolicLink(atPath: primero.path) {
            orig = URL(fileURLWithPath: destino, relativeTo: primero.deletingLastPathComponent())
              .standardizedFileURL
          }
        }
        var nube: String?
        if v.isUbiquitousItem == true {
          if v.ubiquitousItemHasUnresolvedConflicts == true {
            nube = tr("Conflicto de sincronización")
          } else if v.ubiquitousItemIsUploading == true {
            nube = tr("Subiendo…")
          } else if v.ubiquitousItemIsDownloading == true {
            nube = tr("Descargando…")
          } else if !dir {
            nube =
              v.ubiquitousItemDownloadingStatus == .notDownloaded
              ? tr("Solo en la nube") : tr("Descargado")
          }
        }
        let attrs = try? fm.attributesOfItem(atPath: primero.path)
        let owner = attrs?[.ownerAccountName] as? String ?? ""
        let group = attrs?[.groupOwnerAccountName] as? String ?? ""
        let posix = (attrs?[.posixPermissions] as? NSNumber)?.uint16Value ?? 0
        let permStr = Self.formatoPermisos(posix)
        let acceso: String
        switch (v.isReadable == true, v.isWritable == true) {
        case (true, true): acceso = tr("Lectura y escritura")
        case (true, false): acceso = tr("Solo lectura")
        case (false, true): acceso = tr("Solo escritura")
        case (false, false): acceso = tr("Sin acceso")
        }

        var formatoVol: String?
        var capVol: String?
        var dispVol: String?
        var usadoVol: String?
        var tamInicial = ""
        let necesitaCalculo = esDirReal && !esVol

        if esVol {
          if let fmt = v.volumeLocalizedFormatDescription, !fmt.isEmpty {
            formatoVol = fmt
          }
          if let totalInt = v.volumeTotalCapacity {
            let total = Int64(totalInt)
            capVol = legible(total)
            if let dispInt = v.volumeAvailableCapacity {
              let disp = Int64(dispInt)
              let usado = max(0, total - disp)
              dispVol = legible(disp)
              usadoVol = legible(usado)
              tamInicial =
                total > 0 ? tr("%@ usados de %@", legible(usado), legible(total)) : legible(total)
            } else {
              tamInicial = legible(total)
            }
          }
        } else if necesitaCalculo {
          tamInicial = tr("Calculando…")
        } else {
          let bytes = Int64(v.fileSize ?? 0)
          let asignado = v.totalFileAllocatedSize.map { Int64($0) }
          let enDisco: Int64?
          if let asig = asignado,
            (bytes > 0 && asig == 0) || abs(asig - bytes) > max(4096, bytes / 10)
          {
            enDisco = asig
          } else {
            enDisco = nil
          }
          tamInicial = Self.formatoTamano(bytes, elementos: nil, enDisco: enDisco)
        }

        let ut = v.contentType ?? UTType(filenameExtension: primero.pathExtension)
        // «Cambiar todo…» en un enlace o alias se refiere al documento al que lleva.
        var tipoAbrir = ut
        if v.isAliasFile == true || v.isSymbolicLink == true {
          tipoAbrir = (try? orig?.resolvingSymlinksInPath().resourceValues(forKeys: [.contentTypeKey]))?
            .contentType
          if tipoAbrir?.conforms(to: .folder) == true { tipoAbrir = nil }
        }
        var dim: String?
        var pags: Int?
        let soloEnNube = v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus == .notDownloaded
        if !esDirReal && !esVol && !soloEnNube {
          if ut?.conforms(to: .image) == true,
            let src = CGImageSourceCreateWithURL(primero as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Int,
            let h = props[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0
          {
            let orient = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            dim = (5...8).contains(orient) ? "\(h) × \(w)" : "\(w) × \(h)"
          } else if ut?.conforms(to: .pdf) == true,
            let doc = PDFDocument(url: primero), doc.pageCount > 0
          {
            pags = doc.pageCount
          }
        }

        var apps = [URL]()
        var defApp: URL?
        if !dir && !esVol {
          let ws = NSWorkspace.shared
          defApp = ws.urlForApplication(toOpen: primero)
          var todas = Set(ws.urlsForApplications(toOpen: primero))
          if let defApp { todas.remove(defApp) }
          let ordenadas = todas.sorted {
            MenuAbrir.nombre($0).localizedStandardCompare(MenuAbrir.nombre($1)) == .orderedAscending
          }
          if let defApp { apps.append(defApp) }
          apps.append(contentsOf: ordenadas)
        }
        let extVisible = !dir && !esVol && !primero.pathExtension.isEmpty
        let raiz = primero.path == "/"
        let fechaCorta = DateFormatter()
        fechaCorta.locale = Idioma.locale
        fechaCorta.dateStyle = .short
        fechaCorta.timeStyle = .short
        let modCorta = v.contentModificationDate.map { fechaCorta.string(from: $0) } ?? "—"
        let comentarioActual = esVol ? "" : Self.leerComentario(primero)
        let migas: String = {
          if esVol { return primero.path }
          let padre = primero.deletingLastPathComponent()
          let nombreVol =
            (try? padre.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Mac"
          let partes = padre.pathComponents.filter { $0 != "/" }
          return ([nombreVol] + partes).joined(separator: " ▸ ")
        }()
        let tamCortoInicial: String = {
          if esVol {
            return capVol ?? ""
          }
          if necesitaCalculo { return "" }
          return legible(Int64(v.fileSize ?? 0))
        }()
        let simClase: (sf: String, rgb: Int) = {
          if esVol { return ("internaldrive", 0xb2bed1) }
          let tmpEntrada = Entrada(
            url: primero, carpeta: dir, esAlias: v.isAliasFile == true && v.isSymbolicLink != true,
            esEnlace: v.isSymbolicLink == true, fecha: .distantPast, creacion: .distantPast,
            adicion: .distantPast, bytes: 0, clase: cls, nube: .ninguno, esPaquete: esPaq)
          return Panel.simboloClase(tmpEntrada)
        }()
        let esDueno = owner == NSUserName()
        let enPapelera = Papelera.esEnAlgunaPapelera(primero)
        let nombreMostrar = esVol ? (v.volumeName ?? primero.titulo) : primero.lastPathComponent

        DispatchQueue.main.async {
          guard self.tokenActual() == token else { return }
          self.icono = ic
          // Lo escrito y sin guardar se conserva, salvo que la ruta sea ahora de otro elemento.
          let mismo = nodo != nil && nodo == self.identidad
          self.identidad = nodo
          self.vista = huella
          if !mismo || esVol { self.nombreEditado = nombreMostrar }
          self.esEnlace = v.isSymbolicLink == true
          self.esCarpeta = dir || esVol
          self.esVolumen = esVol
          self.formatoVolumen = formatoVol
          self.capacidadVolumen = capVol
          self.disponibleVolumen = dispVol
          self.usadoVolumen = usadoVol
          self.dimensiones = dim
          self.paginasPDF = pags
          self.clase = cls
          self.simboloClase = simClase
          self.tamanoTexto = tamInicial
          self.tamanoCorto = tamCortoInicial
          self.calculando = necesitaCalculo
          self.ubicacion = ubic
          self.ubicacionMigas = migas
          self.ubicacionMultiple = false
          self.creacion = crea
          self.modificacion = mod
          self.modificacionCorta = modCorta
          self.estadoNube = nube
          self.original = orig
          self.bloqueado = v.isUserImmutable == true
          self.ocultarExtension = v.hasHiddenExtension == true
          self.tieneExtension = extVisible
          self.puedeEditarNombre = !raiz && !esVol && !enPapelera && v.isUserImmutable != true
          self.puedeBloquear = !raiz && !esVol && esDueno
          if !mismo || self.comentario == self.comentarioOriginal { self.comentario = comentarioActual }
          self.comentarioOriginal = comentarioActual
          self.puedeComentar = !raiz && !esVol && v.isWritable == true && v.isUserImmutable != true
          self.aplicaciones = apps
          self.appPredeterminada = defApp
          self.appElegida = defApp ?? apps.first
          self.tipoUT = tipoAbrir
          self.propietario = group.isEmpty ? owner : "\(owner) (\(group))"
          self.duenoNombre = owner
          self.grupoNombre = group
          self.permisoDueno = PrivilegioPOSIX.desdeBits((posix >> 6) & 7)
          self.permisoGrupo = PrivilegioPOSIX.desdeBits((posix >> 3) & 7)
          self.permisoOtros = PrivilegioPOSIX.desdeBits(posix & 7)
          self.modoOctal = permStr
          self.permisosTexto = acceso
          // Los permisos de un enlace se escribirían en su destino.
          self.puedeCambiarPermisos =
            !raiz && !esVol && esDueno && v.isUserImmutable != true && v.isSymbolicLink != true
          self.puedeCalcularHash = !esDirReal && !esVol && !soloEnNube && v.isSymbolicLink != true
          self.soloEnNubeItem = soloEnNube
          self.vistaPrevia = nil
          self.cargandoPrevia = false
          if self.previaAbierta { self.cargarVistaPrevia() }
        }
        if necesitaCalculo {
          self.calcularTamanoAsync(objetivos, token: token, mostrarElementos: !esPaq)
        }
      } else {
        let dirs = valores.filter { $0.isDirectory == true && $0.isPackage != true }.count
        let archs = valores.count - dirs
        DispatchQueue.main.async {
          guard self.tokenActual() == token else { return }
          self.icono = ic
          self.esCarpeta = dirs > 0
          self.esVolumen = false
          self.formatoVolumen = nil
          self.capacidadVolumen = nil
          self.disponibleVolumen = nil
          self.usadoVolumen = nil
          self.dimensiones = nil
          self.paginasPDF = nil
          self.carpetasMulti = dirs
          self.archivosMulti = archs
          self.ubicacion = ubic
          self.ubicacionMigas = ubic
          self.ubicacionMultiple = multiUbic
          self.tamanoTexto = tr("Calculando…")
          self.tamanoCorto = ""
          self.calculando = true
          self.aplicaciones = []
          self.puedeEditarNombre = false
          self.puedeBloquear = false
          self.puedeComentar = false
          self.puedeCambiarPermisos = false
          self.puedeCalcularHash = false
          self.vistaPrevia = nil
        }
        self.calcularTamanoAsync(objetivos, token: token, mostrarElementos: false)
      }
    }
  }

  private func calcularTamanoAsync(_ objetivos: [URL], token: Int, mostrarElementos: Bool) {
    DispatchQueue.global(qos: .utility).async { [weak self] in
      guard let self else { return }
      let fm = FileManager.default
      var total: Int64 = 0
      var cuenta = 0
      let claves: [URLResourceKey] = [.isDirectoryKey, .isVolumeKey, .fileSizeKey]
      let elegidas = Set(objetivos.map { $0.clave })
      for raiz in objetivos {
        if self.tokenActual() != token { return }
        let rv = try? raiz.resourceValues(forKeys: Set(claves))
        if rv?.isVolume == true || raiz.path == "/" { continue }
        // Lo que está dentro de otra carpeta elegida ya se suma con ella.
        var padre = raiz.deletingLastPathComponent()
        while padre.path != "/" && !elegidas.contains(padre.clave) { padre.deleteLastPathComponent() }
        if padre.path != "/" { continue }
        if rv?.isDirectory == true {
          guard let en = fm.enumerator(
            at: raiz, includingPropertiesForKeys: claves, options: [], errorHandler: nil)
          else { continue }
          for case let u as URL in en {
            cuenta += 1
            if cuenta % 128 == 0 && self.tokenActual() != token { return }
            let iv = try? u.resourceValues(forKeys: Set(claves))
            if iv?.isDirectory != true {
              total += Int64(iv?.fileSize ?? 0)
            }
          }
        } else {
          cuenta += 1
          total += Int64(rv?.fileSize ?? 0)
        }
      }
      guard self.tokenActual() == token else { return }
      let texto = Self.formatoTamano(total, elementos: mostrarElementos ? cuenta : nil)
      let corto = legible(total)
      DispatchQueue.main.async {
        guard self.tokenActual() == token else { return }
        self.tamanoTexto = texto
        self.tamanoCorto = corto
        self.calculando = false
      }
    }
  }

  static func formatoBytesExactos(_ bytes: Int64) -> String {
    if bytes == 1 { return tr("1 byte") }
    return tr("%@ bytes", bytes.formatted(.number.locale(Idioma.locale)))
  }

  static func formatoTamano(_ bytes: Int64, elementos: Int?, enDisco: Int64? = nil) -> String {
    let base: String
    if let enDisco {
      let discoTxt = enDisco == 0 ? tr("%@ bytes", "0") : legible(enDisco)
      base = "\(legible(bytes)) (\(discoTxt) \(tr("en disco")))"
    } else {
      base = "\(legible(bytes)) (\(formatoBytesExactos(bytes)))"
    }
    guard let elementos else { return base }
    let items = tr(elementos == 1 ? "%@ elemento" : "%@ elementos", Idioma.numero(elementos))
    return base + " · " + items
  }

  static func formatoPermisos(_ modo: UInt16) -> String {
    let bits: [(UInt16, Character)] = [
      (0o400, "r"), (0o200, "w"), (0o100, "x"),
      (0o040, "r"), (0o020, "w"), (0o010, "x"),
      (0o004, "r"), (0o002, "w"), (0o001, "x"),
    ]
    return String(bits.map { (modo & $0.0) != 0 ? $0.1 : "-" })
  }

  func aplicarNombreSiCambio() {
    aplicarNombre(asincrono: true)
  }

  func descartarNombre() {
    if let u = urls.first, !esVolumen { nombreEditado = u.lastPathComponent }
  }

  func aplicarNombre(asincrono: Bool = false) {
    guard esUnico, !esVolumen, !renombrando, let u = urls.first,
      nombreEditado != u.lastPathComponent
    else { return }
    let escrito = nombreEditado.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !escrito.isEmpty, escrito != u.lastPathComponent else { return descartarNombre() }
    // Antes de preguntar: el diálogo le quita el foco al campo y eso vuelve a llamar aquí.
    renombrando = true
    let id = identidad
    let nav = navegador
    let terminar = {
      self.renombrando = false
      let esperaban = self.alRenombrar
      self.alRenombrar = []
      esperaban.forEach { $0() }
    }
    guard let nuevo = confirmarExtension(de: u, a: escrito), nuevo != u.lastPathComponent else {
      descartarNombre()
      return terminar()
    }
    let renombrar = { () -> Resultado in
      do { try Self.comprobar(u, es: id) } catch {
        var r = Resultado()
        r.errores = [error.localizedDescription]
        return r
      }
      return Operaciones.ejecutar(.renombrar(nuevo), sobre: [u])
    }
    // Retiene el modelo hasta terminar: si la ventana ya se cerró, un error todavía se avisa.
    let finalizar: (Resultado) -> Void = { res in
      if let dest = res.destinos.first {
        self.urls = [dest]
        self.nombreEditado = dest.lastPathComponent
        self.aviso = nil
        if let nav, !res.cambios.isEmpty {
          nav.historial.append(res.cambios)
          if nav.historial.count > 50 { nav.historial.removeFirst(nav.historial.count - 50) }
          nav.pilaRehacer.removeAll()
        }
        self.alCambiarRuta?(u.clave, dest.clave)
        for n in Aplicacion.actual?.ventanas.map({ $0.navegador }) ?? [nav].compactMap({ $0 }) {
          n.seguirRenombre(de: u, a: dest)
        }
        nav?.cargar()
        if !self.cerrada { self.recargar() }
      } else if let err = res.errores.first {
        self.descartarNombre()
        self.informar(err)
      }
      terminar()
    }
    if asincrono {
      DispatchQueue.global(qos: .userInitiated).async {
        let res = renombrar()
        DispatchQueue.main.async { finalizar(res) }
      }
    } else {
      finalizar(renombrar())
    }
  }

  func definirBloqueado(_ valor: Bool) {
    aviso = nil
    guardarPendientes()
    editar { ruta in
      var u = ruta
      var rv = URLResourceValues()
      rv.isUserImmutable = valor
      try u.setResourceValues(rv)
      self.bloqueado = valor
      self.recargar()
    }
  }

  func definirOcultarExtension(_ valor: Bool) {
    aviso = nil
    editar { ruta in
      var u = ruta
      var rv = URLResourceValues()
      rv.hasHiddenExtension = valor
      try u.setResourceValues(rv)
      self.ocultarExtension = valor
    }
  }

  func definirPrivilegio(nivel: NivelPermiso, valor: PrivilegioPOSIX) {
    guard puedeCambiarPermisos else { return }
    aviso = nil
    guardarPendientes()
    editar { u in
      let attrs = try FileManager.default.attributesOfItem(atPath: u.path)
      guard let actual = (attrs[.posixPermissions] as? NSNumber)?.uint16Value else { return }
      let desplazamiento: UInt16
      switch nivel {
      case .dueno: desplazamiento = 6
      case .grupo: desplazamiento = 3
      case .otros: desplazamiento = 0
      }
      // Conserva el bit de ejecución (x) si existía (carpetas o ejecutables); cambia r y w.
      let mascaraRW: UInt16 = 6 << desplazamiento
      let nuevosBits = UInt16(valor.rawValue) << desplazamiento
      let nuevo = (actual & ~mascaraRW) | nuevosBits
      try FileManager.default.setAttributes([.posixPermissions: nuevo], ofItemAtPath: u.path)
      self.recargar()
    }
  }

  private static let xattrComentario = "com.apple.metadata:kMDItemFinderComment"

  static func leerComentario(_ u: URL) -> String {
    let sz = getxattr(u.path, xattrComentario, nil, 0, 0, XATTR_NOFOLLOW)
    guard sz > 0, sz < 65_536 else { return "" }
    var buf = [UInt8](repeating: 0, count: sz)
    guard getxattr(u.path, xattrComentario, &buf, sz, 0, XATTR_NOFOLLOW) == sz else { return "" }
    let data = Data(buf)
    if let s = try? PropertyListSerialization.propertyList(from: data, format: nil) as? String {
      return s
    }
    return String(data: data, encoding: .utf8) ?? ""
  }

  static func escribirComentario(_ texto: String, en u: URL) throws {
    let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    if limpio.isEmpty {
      if removexattr(u.path, xattrComentario, XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
      return
    }
    let data = try PropertyListSerialization.data(
      fromPropertyList: texto, format: .binary, options: 0)
    let rc = data.withUnsafeBytes { raw in
      setxattr(u.path, xattrComentario, raw.baseAddress, data.count, 0, XATTR_NOFOLLOW)
    }
    if rc != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
  }

  func guardarComentarioSiCambio() {
    guard puedeComentar, comentario != comentarioOriginal else { return }
    let texto = comentario
    editar { u in
      try Self.escribirComentario(texto, en: u)
      self.comentarioOriginal = texto
      self.aviso = nil
    }
  }

  func cargarVistaPrevia() {
    guard esUnico, vistaPrevia == nil, !cargandoPrevia, !soloEnNubeItem, let u = urls.first else {
      return
    }
    let token = tokenActual()
    cargandoPrevia = true
    let req = QLThumbnailGenerator.Request(
      fileAt: u, size: CGSize(width: 240, height: 220), scale: 2, representationTypes: .all)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
      DispatchQueue.main.async {
        guard let self, self.tokenActual() == token else { return }
        self.cargandoPrevia = false
        self.vistaPrevia = rep?.nsImage ?? self.icono
      }
    }
  }

  func cambiarTodas() {
    guard let app = appElegida, let tipo = tipoUT else { return }
    let nombreApp = MenuAbrir.nombre(app)
    let nombreTipo = tipo.localizedDescription ?? tipo.preferredFilenameExtension ?? clase
    guard confirmar(
      tr("¿Abrir todos los documentos «%@» con %@?", nombreTipo, nombreApp),
      boton: tr("Cambiar todo"))
    else { return }
    Task { @MainActor [weak self] in
      do {
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: tipo)
        self?.aviso = nil
        self?.recargar()
      } catch {
        self?.aviso = error.localizedDescription
      }
    }
  }

  func abrirConElegida() {
    guard let app = appElegida else { return }
    MenuAbrir.abrir(urls, con: app)
  }

  func elegirOtraAplicacion() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.applicationBundle]
    p.canChooseDirectories = false
    p.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    p.title = tr("Elegir aplicación")
    p.prompt = tr("Elegir")
    guard p.runModal() == .OK, let app = p.url else { return }
    if !aplicaciones.contains(app) { aplicaciones.append(app) }
    appElegida = app
  }

  static func calcularSHA256(_ url: URL, cancelado: () -> Bool = { false }) -> String? {
    guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? fh.close() }
    var hasher = SHA256()
    while true {
      if cancelado() { return nil }
      do {
        // Sin el autoreleasepool, cada bloque leído sigue en memoria hasta terminar el archivo.
        let quedaMas = try autoreleasepool { () -> Bool in
          guard let datos = try fh.read(upToCount: 1_048_576), !datos.isEmpty else { return false }
          hasher.update(data: datos)
          return true
        }
        if !quedaMas { break }
      } catch {
        return nil
      }
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  func calcularHash() {
    guard puedeCalcularHash, !calculandoHash, let u = urls.first else { return }
    let token = tokenActual()
    calculandoHash = true
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let resultado = Self.calcularSHA256(u, cancelado: { self?.tokenActual() != token })
      DispatchQueue.main.async { [weak self] in
        guard let self, self.tokenActual() == token else { return }
        self.calculandoHash = false
        if let resultado {
          self.sha256 = resultado
        } else {
          self.aviso = tr("No se pudo calcular la suma SHA-256.")
        }
      }
    }
  }

  func pegarIcono() {
    guard let img = NSImage(pasteboard: .general) else {
      aviso = tr("No hay ninguna imagen en el portapapeles.")
      return
    }
    definirIcono(img)
  }

  func restaurarIcono() { definirIcono(nil) }

  // En un enlace, el ícono caería en su destino.
  private func definirIcono(_ img: NSImage?) {
    guard !esEnlace else { return }
    aviso = nil
    editar { u in
      guard NSWorkspace.shared.setIcon(img, forFile: u.path) || img == nil else {
        throw Fallo(tr("No se pudo aplicar el ícono personalizado."))
      }
      self.recargar()
      self.navegador?.cargar()
    }
  }

  func mostrarOriginal() {
    guard let orig = original else { return }
    let carpeta = orig.deletingLastPathComponent()
    navegador?.ir(carpeta, enfocar: orig)
    navegador?.ventana?.makeKeyAndOrderFront(nil)
  }
}

extension Navegador {
  /// Las pestañas que muestran la carpeta renombrada, o algo dentro de ella, siguen a su nombre nuevo.
  func seguirRenombre(de vieja: URL, a nueva: URL) {
    let nivel = vieja.standardizedFileURL.pathComponents.count
    func seguir(_ u: URL) -> URL {
      guard u.clave == vieja.clave || u.clave.hasPrefix(vieja.clave + "/") else { return u }
      let resto = u.standardizedFileURL.pathComponents.dropFirst(nivel).joined(separator: "/")
      return resto.isEmpty
        ? nueva : nueva.appendingPathComponent(resto, isDirectory: u.hasDirectoryPath)
    }
    func seguir(_ v: inout Visita) {
      v.url = seguir(v.url)
      v.enlace = v.enlace.map(seguir)
      v.seleccion = Set(v.seleccion.map(seguir))
      v.desplegadas = Set(v.desplegadas.map(seguir))
    }
    guardarPosicion()
    let antes = url.clave
    var nuevas = pestanas
    for i in nuevas.indices {
      seguir(&nuevas[i].actual)
      for j in nuevas[i].antes.indices { seguir(&nuevas[i].antes[j]) }
      for j in nuevas[i].despues.indices { seguir(&nuevas[i].despues[j]) }
    }
    pestanas = nuevas
    if url.clave != antes { entrar() }
  }
}

private struct SeccionInfo<Contenido: View>: View {
  let titulo: String
  @Binding var abierta: Bool
  let ajustes: AjustesApp
  let acento: Color
  let segundo: Color
  @ViewBuilder let contenido: () -> Contenido

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: { abierta.toggle() }) {
        HStack(spacing: 6) {
          Image(systemName: abierta ? "chevron.down" : "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(abierta ? acento.opacity(0.9) : segundo)
            .frame(width: 11, alignment: .center)
          Text(titulo + ":")
            .font(.interfaz(12.5, ajustes, peso: .semibold))
            .foregroundStyle(Color(0xf1f2f6))
          Spacer(minLength: 0)
        }
        .padding(.vertical, 6.5)
        .contentShape(Rectangle())
      }.buttonStyle(.plain)
      if abierta {
        contenido()
          .padding(.top, 2)
          .padding(.bottom, 9)
      }
    }
  }
}

private struct SelectorAppDIN: View {
  let aplicaciones: [URL]
  let predeterminada: URL?
  @Binding var seleccion: URL?
  let ajustes: AjustesApp
  let superficie: Color

  private func etiqueta(_ app: URL) -> String {
    MenuAbrir.nombre(app) + (app == predeterminada ? tr(" (predeterminada)") : "")
  }

  private func iconoApp(_ app: URL) -> NSImage {
    let img = NSWorkspace.shared.icon(forFile: app.path)
    img.size = NSSize(width: 16, height: 16)
    return img
  }

  var body: some View {
    Button(action: abrir) {
      HStack(spacing: 7) {
        if let app = seleccion {
          Image(nsImage: iconoApp(app)).resizable().scaledToFit().frame(width: 16, height: 16)
          Text(etiqueta(app)).lineLimit(1).truncationMode(.middle)
        } else {
          Text("—").foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 8.5, weight: .semibold))
          .opacity(0.75)
      }
      .font(.interfaz(12.5, ajustes))
      .padding(.leading, 8).padding(.trailing, 8).frame(maxWidth: .infinity).frame(height: 26)
      .background(superficie, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.11), lineWidth: 1))
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  private func abrir() {
    let menu = NSMenu()
    menu.font = ajustes.tipografia.nsFont(13)
    var marcado: NSMenuItem?
    for app in aplicaciones {
      let item = Accion(etiqueta(app)) { seleccion = app }
      let img = NSWorkspace.shared.icon(forFile: app.path)
      img.size = NSSize(width: 16, height: 16)
      item.image = img
      if app == seleccion {
        item.state = .on
        marcado = item
      }
      menu.addItem(item)
    }
    menu.popUp(positioning: marcado, at: NSEvent.mouseLocation, in: nil)
  }
}

private struct SelectorPrivilegioDIN: View {
  let valor: PrivilegioPOSIX
  let habilitado: Bool
  let ajustes: AjustesApp
  let segundo: Color
  let alElegir: (PrivilegioPOSIX) -> Void

  var body: some View {
    if habilitado {
      Button(action: abrir) {
        HStack(spacing: 4) {
          Text(valor.titulo).lineLimit(1).truncationMode(.tail)
          Spacer(minLength: 2)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(segundo)
        }
        .font(.interfaz(12, ajustes))
        .foregroundStyle(Color(0xe8eaf0))
        .contentShape(Rectangle())
      }.buttonStyle(.plain)
    } else {
      HStack {
        Text(valor.titulo).font(.interfaz(12, ajustes)).foregroundStyle(segundo).lineLimit(1)
        Spacer(minLength: 0)
      }
    }
  }

  private func abrir() {
    let menu = NSMenu()
    menu.font = ajustes.tipografia.nsFont(13)
    var marcado: NSMenuItem?
    for opcion in PrivilegioPOSIX.allCases {
      let item = Accion(opcion.titulo) {
        if opcion != valor { alElegir(opcion) }
      }
      if opcion == valor {
        item.state = .on
        marcado = item
      }
      menu.addItem(item)
    }
    menu.popUp(positioning: marcado, at: NSEvent.mouseLocation, in: nil)
  }
}

struct VistaInfo: View {
  @ObservedObject var m: ModeloInfo
  @FocusState private var editandoNombre: Bool
  @FocusState private var editandoComentario: Bool
  @State private var rutaCopiada = false
  @State private var copiaToken = 0
  @State private var secGeneral = true
  @State private var secMasInfo = false
  @State private var secNombre = true
  @State private var secComentarios = false
  @State private var secAbrirCon = true
  @State private var secPrevia = false
  @State private var secPermisos = true

  var colores: Colores {
    Colores(grafito: m.grafito, acentoPersonalizado: m.ajustes.colorAcento)
  }
  var tinta: Bool { !m.grafito }
  var acento: Color { Color(nsColor: colores.acento) }
  var segundo: Color { Color(nsColor: colores.secundario) }
  var opacidadFondo: Double { max(0.40, min(1, 1 - m.ajustes.transparencia)) }
  var superficie: Color { Color(nsColor: colores.alterna).opacity(0.85) }
  var banda: Color { Color(m.grafito ? 0x2b2b2c : 0x262930).opacity(opacidadFondo) }
  var degradadoCabecera: LinearGradient {
    LinearGradient(
      colors: (tinta
        ? [Color(0x35435a), Color(0x243145), Color(0x192332)]
        : [Color(0x414247), Color(0x2b2c31), Color(0x33363d)]
      ).map { $0.opacity(max(0.48, 1 - m.ajustes.transparencia * 0.92)) },
      startPoint: .topTrailing, endPoint: .bottomLeading)
  }
  private var anchoEtiqueta: CGFloat { m.ajustes.tipografia == .mono ? 100 : 82 }
  private var tituloVentana: String {
    m.esUnico
      ? tr("Información de «%@»", m.nombreEditado)
      : tr("Información (%@ elementos)", Idioma.numero(m.urls.count))
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        HStack {
          Spacer(minLength: 66)
          Text(tituloVentana)
            .font(.interfaz(12, m.ajustes, peso: .medium))
            .foregroundStyle(Color(0xe6ebf4).opacity(0.9))
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 66)
        }
        .frame(height: 28)
        encabezado
          .padding(.horizontal, 13)
          .padding(.top, 4)
          .padding(.bottom, 11)
      }
      .background(degradadoCabecera)
      .overlay(alignment: .bottom) {
        Rectangle().fill(.white.opacity(opacidadBorde(0.1))).frame(height: 1)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          SeccionInfo(
            titulo: tr("General"), abierta: $secGeneral, ajustes: m.ajustes, acento: acento,
            segundo: segundo
          ) {
            general
          }
          if m.esUnico {
            Divider().opacity(0.55)
            SeccionInfo(
              titulo: tr("Más información"), abierta: $secMasInfo, ajustes: m.ajustes,
              acento: acento, segundo: segundo
            ) {
              masInfo
            }
          }
          if m.esUnico && !m.esVolumen {
            Divider().opacity(0.55)
            SeccionInfo(
              titulo: tr("Nombre y extensión"), abierta: $secNombre, ajustes: m.ajustes,
              acento: acento, segundo: segundo
            ) {
              nombreYExtension
            }
            Divider().opacity(0.55)
            SeccionInfo(
              titulo: tr("Comentarios"), abierta: $secComentarios, ajustes: m.ajustes,
              acento: acento, segundo: segundo
            ) {
              comentarios
            }
          }
          if m.esUnico && !m.esCarpeta && !m.esVolumen {
            Divider().opacity(0.55)
            SeccionInfo(
              titulo: tr("Abrir con"), abierta: $secAbrirCon, ajustes: m.ajustes, acento: acento,
              segundo: segundo
            ) {
              abrirCon
            }
          }
          if m.esUnico && !m.esVolumen {
            Divider().opacity(0.55)
            SeccionInfo(
              titulo: tr("Vista previa"), abierta: $secPrevia, ajustes: m.ajustes, acento: acento,
              segundo: segundo
            ) {
              vistaPreviaContenido
            }
          }
          if m.esUnico {
            Divider().opacity(0.55)
            SeccionInfo(
              titulo: tr("Compartir y permisos"), abierta: $secPermisos, ajustes: m.ajustes,
              acento: acento, segundo: segundo
            ) {
              permisos
            }
          }
          if let aviso = m.aviso {
            Text(aviso).font(.interfaz(12, m.ajustes)).foregroundStyle(Color(0xff7b72))
              .fixedSize(horizontal: false, vertical: true)
              .padding(.top, 8)
          }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 4)
      }
      Divider().opacity(0.6)
      HStack {
        if m.original != nil {
          BotonDIN(tr("Mostrar original"), m.ajustes) { m.mostrarOriginal() }
        }
        Spacer()
        BotonDIN(
          rutaCopiada ? tr("Copiada") : tr("Copiar ruta"), m.ajustes,
          color: rutaCopiada ? acento : Color(0xf1f2f6)
        ) {
          copiarRuta(m.urls)
          copiaToken += 1
          let token = copiaToken
          rutaCopiada = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiaToken == token { rutaCopiada = false }
          }
        }
      }
      .padding(.horizontal, 13)
      .padding(.vertical, 8)
      .background(banda)
    }
    .font(.interfaz(12.5, m.ajustes))
    .tint(acento)
    .background {
      ZStack {
        if m.ajustes.transparencia > 0.001 {
          FondoTranslucido()
        }
        Color(nsColor: colores.fondo).opacity(opacidadFondo)
      }
      .ignoresSafeArea()
    }
    .foregroundStyle(Color(0xf1f2f6))
    .environment(\.colorScheme, .dark)
    .ignoresSafeArea(.all, edges: .top)
    .onChange(of: secPrevia) { _, abierta in
      m.previaAbierta = abierta
      if abierta { m.cargarVistaPrevia() }
    }
  }

  private func menuIcono() -> NSMenu {
    let menu = NSMenu()
    menu.formatoContextual()
    menu.opcion(tr("Pegar ícono desde el portapapeles")) { m.pegarIcono() }
    menu.opcion(tr("Restaurar ícono original")) { m.restaurarIcono() }
    return menu
  }

  var encabezado: some View {
    HStack(alignment: .center, spacing: 11) {
      Group {
        if m.icono.size.width > 0 {
          Image(nsImage: m.icono).resizable().scaledToFit()
        } else {
          Image(systemName: m.esCarpeta ? "folder" : "doc").resizable().scaledToFit()
            .padding(6).foregroundStyle(segundo)
        }
      }
      .frame(width: 40, height: 40)
      .overlay {
        if m.esUnico && !m.esVolumen && !m.esEnlace {
          MenuContextualLateral(construir: menuIcono)
        }
      }
      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(
            m.esUnico
              ? m.nombreEditado
              : tr("%@ elementos", Idioma.numero(m.urls.count))
          )
          .font(.interfaz(13.5, m.ajustes, peso: .semibold))
          .lineLimit(1)
          .truncationMode(.middle)
          Spacer(minLength: 4)
          if m.calculando && m.tamanoCorto.isEmpty {
            ProgressView().controlSize(.mini)
          } else if !m.tamanoCorto.isEmpty {
            Text(m.tamanoCorto)
              .font(.interfaz(13, m.ajustes, peso: .medium))
              .foregroundStyle(Color(0xe4e6ee))
              .fixedSize()
          }
        }
        if m.esUnico {
          Text(tr("Modificación: %@", m.modificacionCorta))
            .font(.interfaz(11.5, m.ajustes))
            .foregroundStyle(segundo)
            .lineLimit(1)
        } else {
          Text(m.tamanoTexto)
            .font(.interfaz(11.5, m.ajustes))
            .foregroundStyle(segundo)
            .lineLimit(1)
        }
      }
    }
  }

  var general: some View {
    VStack(alignment: .leading, spacing: 6) {
      if m.esUnico {
        HStack(alignment: .top, spacing: 8) {
          Text(tr("Clase") + ":").font(.interfaz(12, m.ajustes)).foregroundStyle(segundo)
            .frame(width: anchoEtiqueta, alignment: .trailing)
          HStack(spacing: 5) {
            Image(systemName: m.simboloClase.sf)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(Color(m.simboloClase.rgb))
            Text(m.clase).font(.interfaz(12, m.ajustes))
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        HStack(alignment: .top, spacing: 8) {
          Text(tr("Tamaño") + ":").font(.interfaz(12, m.ajustes)).foregroundStyle(segundo)
            .frame(width: anchoEtiqueta, alignment: .trailing)
          HStack(spacing: 5) {
            if m.calculando { ProgressView().controlSize(.mini) }
            Text(m.tamanoTexto).font(.interfaz(12, m.ajustes))
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        fila(tr("Ubicación"), m.ubicacionMigas, seleccionable: true)
        fila(tr("Creación"), m.creacion)
        fila(tr("Modificación"), m.modificacion)
        if let nube = m.estadoNube { fila(tr("Nube"), nube) }
        if let orig = m.original { fila(tr("Original"), orig.path, seleccionable: true) }
        if m.puedeCalcularHash {
          HStack(alignment: .top, spacing: 8) {
            Text(m.sha256 != nil ? "SHA-256:" : "")
              .font(.interfaz(12, m.ajustes)).foregroundStyle(segundo)
              .frame(width: anchoEtiqueta, alignment: .trailing)
            if let hash = m.sha256 {
              VStack(alignment: .leading, spacing: 4) {
                Text(hash)
                  .font(.system(size: 10.5, design: .monospaced))
                  .foregroundStyle(Color(0xe6e8ee))
                  .textSelection(.enabled)
                  .fixedSize(horizontal: false, vertical: true)
                BotonDIN(tr("Copiar SHA-256"), m.ajustes, tam: 11.5) {
                  let pb = NSPasteboard.general
                  pb.clearContents()
                  pb.setString(hash, forType: .string)
                }.controlSize(.mini)
              }
            } else if m.calculandoHash {
              HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(tr("Calculando SHA-256…")).font(.interfaz(12, m.ajustes)).foregroundStyle(segundo)
              }
            } else {
              BotonDIN(tr("Calcular SHA-256"), m.ajustes, tam: 11.5) { m.calcularHash() }
            }
            Spacer(minLength: 0)
          }.padding(.top, 2)
        }
        if !m.esVolumen {
          filaAlineada {
            Toggle(
              tr("Bloqueado"),
              isOn: Binding(get: { m.bloqueado }, set: { m.definirBloqueado($0) })
            ).toggleStyle(.checkbox).disabled(!m.puedeBloquear)
          }.padding(.top, 4)
        }
      } else {
        fila(tr("Carpetas"), Idioma.numero(m.carpetasMulti))
        fila(tr("Archivos"), Idioma.numero(m.archivosMulti))
        fila(tr("Ubicación"), m.ubicacion, seleccionable: !m.ubicacionMultiple)
      }
    }
  }

  @ViewBuilder var masInfo: some View {
    let tieneDatos =
      m.dimensiones != nil || m.paginasPDF != nil
      || (m.esVolumen
        && (m.formatoVolumen != nil || m.capacidadVolumen != nil
          || m.disponibleVolumen != nil || m.usadoVolumen != nil))
    if tieneDatos {
      VStack(alignment: .leading, spacing: 6) {
        if m.esVolumen {
          if let formato = m.formatoVolumen { fila(tr("Formato"), formato) }
          if let cap = m.capacidadVolumen { fila(tr("Capacidad"), cap) }
          if let disp = m.disponibleVolumen { fila(tr("Disponible"), disp) }
          if let usado = m.usadoVolumen { fila(tr("Usado"), usado) }
        }
        if let dim = m.dimensiones { fila(tr("Dimensiones"), dim) }
        if let pags = m.paginasPDF { fila(tr("Páginas"), Idioma.numero(pags)) }
      }
    } else {
      Text("—").font(.interfaz(12, m.ajustes)).foregroundStyle(segundo).padding(.leading, 4)
    }
  }

  var nombreYExtension: some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField("", text: $m.nombreEditado)
        .textFieldStyle(.plain)
        .font(.interfaz(12.5, m.ajustes))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(superficie, in: RoundedRectangle(cornerRadius: 6))
        .overlay(
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(editandoNombre ? acento : .white.opacity(0.12), lineWidth: 1)
        )
        .disabled(!m.puedeEditarNombre)
        .focused($editandoNombre)
        .onSubmit { m.aplicarNombreSiCambio() }
        .onChange(of: editandoNombre) { antes, ahora in
          if antes && !ahora { m.aplicarNombreSiCambio() }
        }
      if m.tieneExtension {
        Toggle(
          tr("Ocultar extensión"),
          isOn: Binding(get: { m.ocultarExtension }, set: { m.definirOcultarExtension($0) })
        )
        .toggleStyle(.checkbox)
        .font(.interfaz(12, m.ajustes))
        .disabled(m.bloqueado)
      }
    }
  }

  var comentarios: some View {
    TextEditor(text: $m.comentario)
      .font(.interfaz(12, m.ajustes))
      .scrollContentBackground(.hidden)
      .padding(6)
      .frame(height: 54)
      .background(superficie, in: RoundedRectangle(cornerRadius: 6))
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(editandoComentario ? acento : .white.opacity(0.11), lineWidth: 1)
      )
      .disabled(!m.puedeComentar)
      .focused($editandoComentario)
      .onChange(of: editandoComentario) { antes, ahora in
        if antes && !ahora { m.guardarComentarioSiCambio() }
      }
  }

  var abrirCon: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !m.aplicaciones.isEmpty {
        SelectorAppDIN(
          aplicaciones: m.aplicaciones,
          predeterminada: m.appPredeterminada,
          seleccion: $m.appElegida,
          ajustes: m.ajustes,
          superficie: superficie)
      }
      Text(tr("Usa esta aplicación para abrir todos los documentos como este."))
        .font(.interfaz(11.5, m.ajustes))
        .foregroundStyle(segundo)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        BotonDIN(tr("Cambiar todo…"), m.ajustes) { m.cambiarTodas() }
          .disabled(m.appElegida == nil || m.tipoUT == nil)
        BotonDIN(tr("Otra…"), m.ajustes) { m.elegirOtraAplicacion() }
        Spacer(minLength: 0)
        BotonDIN(tr("Abrir"), m.ajustes) { m.abrirConElegida() }
          .disabled(m.appElegida == nil)
      }
    }
  }

  var vistaPreviaContenido: some View {
    HStack {
      Spacer(minLength: 0)
      if let img = m.vistaPrevia {
        Image(nsImage: img)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: 240, maxHeight: 200)
          .clipShape(RoundedRectangle(cornerRadius: 6))
          .overlay(
            RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.1), lineWidth: 1)
          )
      } else if m.cargandoPrevia {
        ProgressView().controlSize(.small).frame(height: 80)
      } else {
        Image(nsImage: m.icono).resizable().scaledToFit().frame(width: 96, height: 96)
      }
      Spacer(minLength: 0)
    }.padding(.vertical, 6)
  }

  var permisos: some View {
    let yo = NSUserName()
    let nombreDueno: String = {
      guard !m.duenoNombre.isEmpty else { return "—" }
      return m.duenoNombre == yo ? tr("%@ (yo)", m.duenoNombre) : m.duenoNombre
    }()
    let nombreGrupo = m.grupoNombre.isEmpty ? "—" : m.grupoNombre
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(m.permisosTexto).font(.interfaz(12, m.ajustes)).foregroundStyle(Color(0xe6e8ee))
        Spacer(minLength: 4)
        if !m.modoOctal.isEmpty {
          Text(m.modoOctal)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(segundo)
        }
      }
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          Text(tr("Nombre"))
            .font(.interfaz(11.5, m.ajustes, peso: .medium))
            .foregroundStyle(segundo)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
          Rectangle().fill(.white.opacity(0.1)).frame(width: 1)
          Text(tr("Privilegio"))
            .font(.interfaz(11.5, m.ajustes, peso: .medium))
            .foregroundStyle(segundo)
            .frame(width: 124, alignment: .leading)
            .padding(.horizontal, 8)
        }
        .frame(height: 24)
        .background(superficie)
        Divider().opacity(0.5)
        filaPermiso(
          simbolo: "person.circle", nombre: nombreDueno, valor: m.permisoDueno,
          nivel: .dueno, alterno: false)
        filaPermiso(
          simbolo: "person.2", nombre: nombreGrupo, valor: m.permisoGrupo,
          nivel: .grupo, alterno: true)
        filaPermiso(
          simbolo: "person.2", nombre: tr("Todos"), valor: m.permisoOtros,
          nivel: .otros, alterno: false)
      }
      .background(Color(nsColor: colores.fondo).opacity(0.55))
      .clipShape(RoundedRectangle(cornerRadius: 6))
      .overlay(
        RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.12), lineWidth: 1)
      )
    }
  }

  private func filaPermiso(
    simbolo: String, nombre: String, valor: PrivilegioPOSIX, nivel: NivelPermiso, alterno: Bool
  ) -> some View {
    HStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: simbolo)
          .font(.system(size: 12))
          .foregroundStyle(segundo)
          .frame(width: 15)
        Text(nombre)
          .font(.interfaz(12, m.ajustes))
          .lineLimit(1)
          .truncationMode(.tail)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 8)
      Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
      SelectorPrivilegioDIN(
        valor: valor,
        habilitado: m.puedeCambiarPermisos,
        ajustes: m.ajustes,
        segundo: segundo
      ) { nuevo in
        m.definirPrivilegio(nivel: nivel, valor: nuevo)
      }
      .frame(width: 124)
      .padding(.horizontal, 8)
    }
    .frame(height: 26)
    .background(alterno ? superficie.opacity(0.55) : .clear)
  }

  func filaAlineada<C: View>(@ViewBuilder _ contenido: () -> C) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Spacer().frame(width: anchoEtiqueta)
      contenido().font(.interfaz(12, m.ajustes))
      Spacer(minLength: 0)
    }
  }

  func fila(_ titulo: String, _ valor: String, seleccionable: Bool = false) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Text(titulo + ":").font(.interfaz(12, m.ajustes)).foregroundStyle(segundo)
        .multilineTextAlignment(.trailing)
        .frame(width: anchoEtiqueta, alignment: .trailing)
      if seleccionable {
        Text(valor).font(.interfaz(12, m.ajustes)).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text(valor).font(.interfaz(12, m.ajustes))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}
