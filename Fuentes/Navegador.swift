// SPDX-License-Identifier: MIT
import AppKit
import Combine
import NetFS

final class Navegador: ObservableObject {
  let prefs: Preferencias
  let portapapeles: NSPasteboard
  static let cambioCompartido = Notification.Name("ArchivosEstadoCompartido")
  static weak var cerrarMenuGlobal: NSMenuItem?
  private var sincronizando = false
  weak var cerrarMenu: NSMenuItem?
  var muestraPestanas: Bool { ajustes.barraPestanasSiempre || pestanas.count > 1 }
  var tituloCerrar: String { pestanas.count > 1 ? tr("Cerrar pestaña") : tr("Cerrar ventana") }
  @Published var pestanas: [Pestana] {
    didSet {
      if oldValue.count != pestanas.count {
        cerrarMenu?.title = tituloCerrar
        Aplicacion.actual?.actualizarMenus()
      }
    }
  }
  @Published var indice = 0
  private(set) var pestanasCerradas = [Visita]()
  var tienePestanasCerradas: Bool { !pestanasCerradas.isEmpty }
  var url: URL { pestanas[indice].actual.url }
  @Published var vista: Presentacion
  @Published var ajustes: AjustesApp
  @Published var anchosColumna: [String: Double]
  @Published var mostrarLateral: Bool {
    didSet {
      if !mostrarLateral && focoLateral != nil { enfocarPanel() }
      prefs.valores.set(mostrarLateral, forKey: "barra.lateral.visible")
    }
  }
  @Published var grafito: Bool {
    didSet {
      guard !sincronizando else { return }
      prefs.valores.set(grafito, forKey: "grafito")
      aplicarFondoVentana()
      NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
    }
  }
  @Published var ocultos = false
  private var limpiandoBusqueda = false
  @Published var consulta = "" { didSet { if !limpiandoBusqueda { actualizarBusqueda() } } }
  @Published var alcanceBusqueda: AlcanceBusqueda = .carpeta {
    didSet { if !limpiandoBusqueda { actualizarBusqueda() } }
  }
  @Published var filtroBusqueda: FiltroBusqueda = .todos {
    didSet { if !limpiandoBusqueda { actualizarBusqueda() } }
  }
  @Published var fechaBusqueda: FechaBusqueda = .cualquiera {
    didSet { if !limpiandoBusqueda { actualizarBusqueda() } }
  }
  @Published var buscandoSpotlight = false
  /// La búsqueda llegó al límite de resultados o se hizo solo por nombre (sin índice de Spotlight).
  @Published var busquedaTruncada = false
  @Published var busquedaPorNombre = false
  /// El recorrido sin índice se detuvo antes de revisar toda la carpeta.
  @Published var busquedaIncompleta = false
  /// La carpeta está en un volumen que ya no está montado; la pestaña conserva su dirección.
  @Published var desconectada = false
  @Published var visibles = [Entrada]() { didSet { indices = nil } }
  /// Posición de cada elemento visible por su clave; se arma al primer uso después de cada cambio.
  private var indices: [String: Int]?
  func indice(de u: URL) -> Int? {
    if indices == nil {
      indices = Dictionary(
        visibles.enumerated().map { ($1.clave, $0) }, uniquingKeysWith: { primero, _ in primero })
    }
    return indices?[u.clave]
  }
  func entrada(de u: URL) -> Entrada? { indice(de: u).map { visibles[$0] } }
  @Published var seleccion = Set<URL>() {
    didSet {
      if seleccion != oldValue { panel?.actualizarRapido() }
    }
  }
  @Published var esperando = false
  @Published var error: String?
  /// La carpeta no se pudo leer porque macOS la protege (como la Papelera sin Acceso total al disco).
  @Published var protegida = false
  /// Cuándo se abrió una imagen de disco desde esta ventana.
  var imagenAbierta: Date?
  @Published var lateral: AjustesLateral {
    didSet {
      guard !sincronizando else { return }
      lateral.guardar(prefs.valores)
      NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
    }
  }
  @Published var favoritos = [Ubicacion]()
  @Published var nube = [Ubicacion]()
  @Published var discos = [Ubicacion]()
  @Published var red = [Ubicacion]()
  @Published var servidoresFijados = [ServidorFijado]()
  @Published var transferencia = false
  private var operacionesActivas = 0
  private(set) var detenido = false
  private var cortadosLocal = [URL]()
  private var cambioCorteLocal = -1
  private var suscripcionCorte: AnyCancellable?
  private var usaCorteCompartido: Bool { portapapeles === EstadoCorte.portapapeles }
  var cortados: [URL] {
    get { usaCorteCompartido ? EstadoCorte.compartido.cortados : cortadosLocal }
    set {
      if usaCorteCompartido {
        EstadoCorte.compartido.cortados = newValue
      } else {
        objectWillChange.send()
        cortadosLocal = newValue
        panel?.needsDisplay = true
      }
    }
  }
  var cambioCorte: Int {
    get { usaCorteCompartido ? EstadoCorte.compartido.cambioCorte : cambioCorteLocal }
    set {
      if usaCorteCompartido {
        EstadoCorte.compartido.cambioCorte = newValue
      } else {
        cambioCorteLocal = newValue
      }
    }
  }
  var historial = [[Traslado]]()
  var pilaRehacer = [[Traslado]]()
  /// Pasos de ⌘Z y ⇧⌘Z ya pedidos que esperan su turno en la cola.
  var historialPedido = Set<UUID>()
  var esperaRenombre: AnyCancellable?
  weak var panel: Panel?
  weak var ventana: NSWindow?
  let despliegues = Despliegues()
  private var originales = [Entrada]() { didSet { versionOriginales += 1 } }
  private var versionOriginales = 0
  private var resultadosSpotlight = [Entrada]() { didSet { versionResultados += 1 } }
  private var versionResultados = 0
  private let buscador = BuscadorSpotlight()
  private var loteSpotlight: (urls: [URL], terminada: Bool, token: Int)?
  /// Búsqueda cuyo lote se está leyendo.
  private var leyendoSpotlight: Int?
  private var solicitud = 0, ubicacionesID = 0, busquedaID = 0
  /// Sube con cada navegación: lo que termina tarde solo mueve la ventana si nadie navegó entretanto.
  private var navegacion = 0
  /// Lectura en curso y si hay que repetirla al volver: con un NAS que no responde, recargar la misma
  /// carpeta (al despertar, al montar, por el vigía) no deja otro hilo colgado.
  private var leyendo: (clave: String, ocultos: Bool)?
  private var releer = false
  private let relectura = Relectura()
  private let avisosTamano = Relectura()
  /// Tramos del recorrido por nombre que se han pedido: ⌘R lo repite con el mismo alcance.
  private var tramos = 1
  private var reconectando = false, buscandoVolumen = false
  private var vigia: DispatchSourceFileSystemObject?
  private var observadores = [NSObjectProtocol]()
  private var observadorEstado: NSObjectProtocol?
  private var reloj: Timer?
  var revision = 0
  var objetivo: URL?
  var desplazamiento: CGFloat?
  weak var receptorLateral: ReceptorLateral?
  @Published var focoLateral: String?
  @Published var focoBusqueda = false
  var ubicacionActiva: String? {
    let ruta = url.clave
    return (favoritos + nube + discos + red).map { $0.url.clave }.filter {
      ruta == $0 || ruta.hasPrefix($0 == "/" ? "/" : $0 + "/")
    }.max { $0.count < $1.count }
  }
  var volumen: Ubicacion? {
    (red + discos).filter {
      $0.url.path == "/" || url.path == $0.url.path || url.path.hasPrefix($0.url.path + "/")
    }.max { $0.url.path.count < $1.url.path.count }
  }
  var volumenExpulsable: URL? {
    let montados = discos + red
    if seleccion.count == 1, let sel = seleccion.first,
      let v = montados.first(where: { $0.expulsable && $0.url.clave == sel.clave })
    {
      return v.url
    }
    if let v = volumen, v.expulsable {
      return v.url
    }
    return nil
  }
  var seleccionOrdenada: [URL] { visibles.compactMap { seleccion.contains($0.url) ? $0.url : nil } }

  init(_ carpeta: URL, prefs: Preferencias = Preferencias(), portapapeles: NSPasteboard = .general)
  {
    self.portapapeles = portapapeles
    self.prefs = prefs
    let aj = AjustesApp.leer(prefs.valores)
    ajustes = aj
    anchosColumna = prefs.anchosColumna
    mostrarLateral = prefs.valores.object(forKey: "barra.lateral.visible") as? Bool ?? true
    ocultos = aj.mostrarOcultosPorDefecto
    lateral = .leer(prefs.valores)
    servidoresFijados = ServidorFijado.leer(prefs.valores)
    grafito = prefs.valores.bool(forKey: "grafito")
    // Los enlaces se resuelven al cargar, fuera del hilo principal.
    let real = carpeta.standardizedFileURL
    pestanas = [Pestana(real)]
    vista = prefs[real]
    cargarFavoritos()
    if usaCorteCompartido {
      suscripcionCorte = EstadoCorte.compartido.$cortados
        .dropFirst()
        .sink { [weak self] _ in
          let refrescar = {
            self?.objectWillChange.send()
            self?.panel?.needsDisplay = true
          }
          if Thread.isMainThread { refrescar() } else { DispatchQueue.main.async(execute: refrescar) }
        }
    }
  }
  /// Con operaciones suyas en curso el navegador se retiene a sí mismo: cerrar la ventana no deja sin
  /// hacer las que todavía esperan en la cola.
  private var retenido: Navegador?
  func iniciarOperacion() {
    operacionesActivas += 1
    transferencia = operacionesActivas > 0
    retenido = self
  }
  func finalizarOperacion() {
    operacionesActivas = max(0, operacionesActivas - 1)
    transferencia = operacionesActivas > 0
    if !transferencia { retenido = nil }
  }
  func iniciar(enfocar: URL? = nil) {
    guard !detenido else { return }
    actualizarUbicaciones()
    let centro = NSWorkspace.shared.notificationCenter
    for n in [
      NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
      NSWorkspace.didRenameVolumeNotification, NSWorkspace.didWakeNotification,
    ] {
      observadores.append(
        centro.addObserver(forName: n, object: nil, queue: .main) { [weak self] aviso in
          guard let self, !self.detenido else { return }
          // Una imagen de disco abierta desde esta ventana: al montarse se muestra su contenido.
          if aviso.name == NSWorkspace.didMountNotification,
            let abierta = self.imagenAbierta, Date().timeIntervalSince(abierta) < 30,
            let vol = aviso.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
            Montaje.tabla().contains(where: { $0.local && $0.ruta == vol.clave })
          {
            self.imagenAbierta = nil
            self.ir(vol)
          }
          if aviso.name == NSWorkspace.didUnmountNotification,
            let vol = aviso.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
          {
            self.perderVolumen(vol)
          }
          self.actualizarUbicaciones()
          self.cargar()
        })
    }
    observadorEstado = NotificationCenter.default.addObserver(
      forName: Self.cambioCompartido, object: nil, queue: .main
    ) { [weak self] aviso in
      guard let self, !self.detenido, (aviso.object as AnyObject?) !== self else { return }
      if let carpeta = aviso.userInfo?["vista"] as? String {
        if carpeta == self.url.clave { self.releerVista() }
        return
      }
      self.sincronizando = true
      self.grafito = self.prefs.valores.bool(forKey: "grafito")
      self.ajustes = AjustesApp.leer(self.prefs.valores)
      self.aplicarFondoVentana()
      self.anchosColumna = self.prefs.anchosColumna
      self.lateral = .leer(self.prefs.valores)
      self.servidoresFijados = ServidorFijado.leer(self.prefs.valores)
      self.cargarFavoritos()
      self.releerVista()
      self.panel?.needsDisplay = true
      self.sincronizando = false
    }
    if Aplicacion.actual == nil {
      reloj = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
        self?.refrescarDesdePulso(nube: nil, discos: nil, red: nil)
      }
    }
    entrar(enfocar)
  }
  func refrescarDesdePulso(nube: [Ubicacion]?, discos: [Ubicacion]?, red: [Ubicacion]?) {
    guard !detenido else { return }
    panel?.needsDisplay = true
    if let nube, let discos, let red {
      self.nube = nube
      self.discos = discos
      self.red = red
    } else {
      actualizarUbicaciones()
    }
    // Un archivo que crece o se reescribe en su lugar no avisa a la carpeta.
    if ventana?.occlusionState.contains(.visible) == true { refrescarAlActivar() }
  }
  func refrescarAlActivar() {
    guard !esperando, !desconectada, Date() > relectura.libreDesde else { return }
    cargar(silenciosa: true)
  }
  func detener() {
    detenido = true
    despliegues.reiniciar()
    solicitud += 1
    ubicacionesID += 1
    busquedaID += 1
    buscador.detener()
    vigia?.cancel()
    vigia = nil
    relectura.cancelar()
    avisosTamano.cancelar()
    Miniaturas.compartido.cancelarPendientes(de: self)
    CalculadorTamanos.compartido.cancelarPendientes(de: self)
    reloj?.invalidate()
    reloj = nil
    suscripcionCorte?.cancel()
    suscripcionCorte = nil
    observadores.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    observadores.removeAll()
    if let observadorEstado {
      NotificationCenter.default.removeObserver(observadorEstado)
      self.observadorEstado = nil
    }
  }
  func actualizarUbicaciones() {
    guard !detenido else { return }
    ubicacionesID += 1
    let token = ubicacionesID
    SondaUbicaciones.compartida.pedir(para: self) { [weak self] cuentas, volumenes in
      guard let self, !self.detenido, self.ubicacionesID == token else { return }
      self.nube = cuentas
      if let volumenes {
        self.discos = volumenes.0
        self.red = volumenes.1
      }
    }
  }
  func cargarFavoritos() {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser
    let iniciales = [
      home, home.appendingPathComponent("Desktop"), home.appendingPathComponent("Downloads"),
      home.appendingPathComponent("Documents"),
      URL(fileURLWithPath: "/Applications", isDirectory: true),
    ]
    let rutas = prefs.valores.stringArray(forKey: "favoritos") ?? iniciales.map { $0.path }
    let documentos = Set(prefs.valores.stringArray(forKey: "favoritos.archivos") ?? [])
    favoritos = rutas.map { path in
      let documento = documentos.contains(path.precomposedStringWithCanonicalMapping)
      let u = URL(fileURLWithPath: path, isDirectory: !documento)
      if documento {
        return Ubicacion(url: u, nombre: u.titulo, simbolo: "doc", color: 0xffb452, esArchivo: true)
      }
      let i = iniciales.firstIndex(where: { $0.path == path }) ?? 5
      return Ubicacion(
        url: u,
        nombre: [NSUserName(), tr("Escritorio"), tr("Descargas"), tr("Documentos"), tr("Aplicaciones"), u.titulo][
          i],
        simbolo: [
          "house", "desktopcomputer", "arrow.down.circle", "doc.text", "aplicaciones", "folder",
        ][i], color: [0xffb55e, 0x56a7ff, 0x43d9a5, 0x769fff, 0xbb8aff, 0xffb452][i])
    }
  }
  func favorito(_ u: URL) {
    if let i = favoritos.firstIndex(where: { $0.url.clave == u.clave }) {
      lateral.nombrar(FilaLateral(.favoritos, favoritos[i]), "")
      favoritos.remove(at: i)
    } else {
      favoritos.append(Ubicacion(url: u, nombre: u.titulo, simbolo: "folder", color: 0xffb452))
    }
    guardarFavoritos()
  }
  func agregarFavorito(_ u: URL) {
    guard !esFavorita(u) else { return }
    favorito(u)
  }
  var inicioNuevaVentana: URL {
    ajustes.inicioVentana.destino(ultimaRuta: prefs.valores.string(forKey: "ultima.carpeta"))
  }
  func abrirEnNuevaVentana(_ carpeta: URL, enfocar: URL? = nil) {
    if let app = Aplicacion.actual {
      app.abrirVentana(carpeta, enfocar: enfocar, alLadoDe: ventana)
    } else {
      abrirPestana(carpeta, enfocar: enfocar, reutilizar: false)
    }
  }
  func separarPestana(_ i: Int) {
    Aplicacion.actual?.separarPestana(self, indice: i)
  }
  func nombre(_ u: URL) -> String {
    (favoritos + nube + discos + red).first { $0.url.path == u.path }?.nombre ?? u.titulo
  }
  func guardarPosicion() {
    // Sin su volumen la lista está vacía: vale lo que se guardó antes.
    guard !desconectada else { return }
    var visita = pestanas[indice].actual
    visita.desplegadas = despliegues.abiertas
    visita.seleccion = seleccion
    // Si el panel aún no llega a la posición guardada, vale esa y no la que muestra.
    visita.offset = desplazamiento ?? panel?.visibleRect.minY ?? 0
    visita.busqueda =
      textoBuscado.isEmpty
      ? nil
      : BusquedaGuardada(
        texto: consulta, alcance: alcanceBusqueda, filtro: filtroBusqueda, fecha: fechaBusqueda,
        resultados: resultadosSpotlight, recorrido: buscador.recorrido, terminada: !buscandoSpotlight)
    pestanas[indice].actual = visita
  }
  func ir(_ destino: URL, enfocar: URL? = nil) {
    guardarPosicion()
    pestanas[indice].ir(destino.standardizedFileURL)
    pestanas[indice].actual.busqueda = nil
    entrar(enfocar)
  }
  func atras() {
    guard !pestanas[indice].antes.isEmpty else { return }
    guardarPosicion()
    pestanas[indice].volver()
    entrar()
  }
  func adelante() {
    guard !pestanas[indice].despues.isEmpty else { return }
    guardarPosicion()
    pestanas[indice].avanzar()
    entrar()
  }
  /// Salta varias carpetas del historial de la pestaña de una vez (menú de Atrás y Adelante).
  func saltarHistorial(atras: Bool, pasos: Int) {
    let disponibles = atras ? pestanas[indice].antes.count : pestanas[indice].despues.count
    guard pasos > 0, pasos <= disponibles else { return }
    guardarPosicion()
    for _ in 0..<pasos {
      if atras { pestanas[indice].volver() } else { pestanas[indice].avanzar() }
    }
    entrar()
  }
  func subir() { if url.path != "/" { ir(url.deletingLastPathComponent(), enfocar: url) } }
  func elegir(_ i: Int) {
    guard pestanas.indices.contains(i), i != indice else { return }
    guardarPosicion()
    indice = i
    entrar()
  }
  func abrirPestana(_ ruta: URL, enfocar: URL? = nil, reutilizar: Bool = true) {
    let real = ruta.standardizedFileURL
    if reutilizar, let i = pestanas.firstIndex(where: { $0.actual.muestra(real) }) {
      elegir(i)
      if let f = enfocar {
        consulta = ""
        seleccion = [f]
        objetivo = f
        cargar()
      }
      return
    }
    guardarPosicion()
    pestanas.append(Pestana(real))
    indice = pestanas.count - 1
    entrar(enfocar)
  }
  func cerrar(_ i: Int, registrar: Bool = true) {
    guard pestanas.indices.contains(i) else { return }
    if pestanas.count == 1 {
      ventana?.performClose(nil)
      return
    }
    if registrar {
      if i == indice { guardarPosicion() }
      pestanasCerradas.append(pestanas[i].actual)
      if pestanasCerradas.count > 20 { pestanasCerradas.removeFirst() }
    }
    let cambiar = i == indice
    if i < indice || indice == pestanas.count - 1 { indice -= 1 }
    pestanas.remove(at: i)
    if cambiar { entrar() }
    Aplicacion.actual?.guardarSesion()
  }
  /// Si la carpeta ya no existe, la pestaña lo dice en vez de no hacer nada.
  func reabrirPestanaCerrada() {
    guard let visita = pestanasCerradas.popLast() else { return }
    guardarPosicion()
    var pestana = Pestana(visita.url)
    pestana.actual = visita
    pestana.cargada = true
    pestanas.append(pestana)
    indice = pestanas.count - 1
    entrar()
  }
  func moverPestana(de origen: Int, a destino: Int) {
    guard pestanas.indices.contains(origen), pestanas.indices.contains(destino), origen != destino
    else { return }
    let activoID = pestanas[indice].id
    let movida = pestanas.remove(at: origen)
    pestanas.insert(movida, at: destino)
    if let nuevoIndice = pestanas.firstIndex(where: { $0.id == activoID }) {
      indice = nuevoIndice
    }
    Aplicacion.actual?.guardarSesion()
  }
  func entrar(_ enfocar: URL? = nil) {
    guard !detenido else { return }
    navegacion += 1
    Miniaturas.compartido.cancelarPendientes(de: self)
    CalculadorTamanos.compartido.cancelarPendientes(de: self)
    vigia?.cancel()
    vigia = nil
    relectura.cancelar()
    avisosTamano.cancelar()
    vista = prefs[url]
    originales = []
    visibles = []
    error = nil
    protegida = false
    desconectada = false
    let busqueda = pestanas[indice].actual.busqueda
    limpiandoBusqueda = true
    consulta = busqueda?.texto ?? ""
    alcanceBusqueda = busqueda?.alcance ?? .carpeta
    filtroBusqueda = busqueda?.filtro ?? .todos
    fechaBusqueda = busqueda?.fecha ?? .cualquiera
    limpiandoBusqueda = false
    ventana?.title = nombre(url)
    prefs.valores.set(url.path, forKey: "ultima.carpeta")
    focoBusqueda = false
    cargar()
    reponerVisita(enfocar)
    Aplicacion.actual?.guardarSesion()
    DispatchQueue.main.async { [weak self] in self?.enfocarPanel() }
  }
  /// Selección, posición, carpetas desplegadas y resultados que tenía la visita.
  private func reponerVisita(_ enfocar: URL? = nil) {
    let visita = pestanas[indice].actual
    despliegues.reiniciar(visita.desplegadas)
    seleccion = enfocar.map { [$0] } ?? visita.seleccion
    objetivo = enfocar
    desplazamiento = visita.offset
    soltarBusqueda()
    guard buscaEnSubcarpetas, let b = visita.busqueda else { return }
    resultadosSpotlight = b.resultados
    if let r = b.recorrido, b.terminada {
      buscador.reponer(r)
      anotarBusqueda(terminada: true)
      filtrar()
    } else {
      lanzarBusqueda(desde: b.recorrido, conservando: true)
    }
  }
  func enfocarPanel() {
    focoBusqueda = false
    if let panel { ventana?.makeFirstResponder(panel) }
  }
  /// ⌘R: relee la carpeta y además vuelve a medir los tamaños y a buscar.
  func actualizar() {
    CalculadorTamanos.compartido.renovar(de: self)
    cargar()
    if buscaEnSubcarpetas, !desconectada { lanzarBusqueda(conservando: true) }
  }
  /// `silenciosa` es el refresco de fondo: no muestra progreso, no trae nada de la nube y no redibuja si
  /// todo sigue igual.
  func cargar(silenciosa: Bool = false) {
    guard !detenido else { return }
    if let l = leyendo, l.clave == url.clave, l.ocultos == ocultos {
      if !silenciosa {
        releer = true
        esperando = true
      }
      return
    }
    solicitud += 1
    let token = solicitud
    let entrada = navegacion
    let destino = url
    let visita = pestanas[indice].actual
    let mostrar = ocultos
    let orden = vista
    let previas = silenciosa ? originales : nil
    leyendo = (destino.clave, mostrar)
    releer = false
    if !silenciosa { esperando = true }
    DispatchQueue.global(qos: silenciosa ? .utility : .userInitiated).async { [weak self] in
      if visita.ausente {
        DispatchQueue.main.async { [weak self] in
          guard let self, !self.detenido, self.solicitud == token else { return }
          self.perderVolumen()
        }
        return
      }
      let inicio = Date()
      let real = Entrada.resolverCarpeta(destino)
      // Vigilar antes de leer: lo que cambie mientras tanto deja pedida otra lectura.
      let (vigia, exacta) = Self.vigilar(real) { [weak self] in
        guard let self, !self.detenido, self.navegacion == entrada else { return }
        self.relectura.pedir { [weak self] in self?.cargar() }
      }
      let previa = silenciosa ? Nube.impedirDescargas() : nil
      let res = Result {
        orden.ordenar(
          Papelera.esPapelera(real)
            ? try Papelera.listar(ocultos: mostrar).compactMap(Entrada.desdeURL)
            : try Entrada.leer(resuelta: real, ocultos: mostrar))
      }
      if let previa { Nube.restaurarDescargas(previa) }
      let volumen = Montaje.leer(en: real)
      let igual = previas != nil && (try? res.get()) == previas
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.detenido, self.solicitud == token else {
          vigia?.cancel()
          return
        }
        self.leyendo = nil
        self.relectura.leida(en: Date().timeIntervalSince(inicio))
        if case .failure(let e) = res {
          if silenciosa, Self.errorPOSIX(e) == EDEADLK {
            // La nube retiró la carpeta de este Mac: el refresco de fondo no la trae de vuelta.
            vigia?.cancel()
            if self.releer { self.cargar() } else { self.esperando = false }
            return
          }
          // Carpeta guardada (sesión, última carpeta) que ya no existe: la pestaña abre la carpeta personal.
          let casa = FileManager.default.homeDirectoryForCurrentUser
          if !self.pestanas[self.indice].cargada, (e as? CocoaError)?.code == .fileReadNoSuchFile,
            destino.clave != casa.clave
          {
            vigia?.cancel()
            self.pestanas[self.indice].actual = Visita(url: casa)
            self.entrar()
            return
          }
        }
        if real.clave != destino.clave {
          // Era un enlace: la pestaña queda en la carpeta real, como al navegar a ella.
          self.pestanas[self.indice].actual.url = real
          self.pestanas[self.indice].actual.enlace = destino
          self.vista = self.prefs[real]
          self.ventana?.title = self.nombre(real)
          self.prefs.valores.set(real.path, forKey: "ultima.carpeta")
          Aplicacion.actual?.guardarSesion()
        }
        self.esperando = false
        self.vigia?.cancel()
        self.vigia = vigia
        if self.desconectada {
          self.desconectada = false
          self.reponerVisita()
        }
        switch res {
        case .success(let items):
          if !self.pestanas[self.indice].cargada { self.pestanas[self.indice].cargada = true }
          if self.pestanas[self.indice].actual.volumen != volumen {
            self.pestanas[self.indice].actual.volumen = volumen
            Aplicacion.actual?.guardarSesion()
          }
          if !exacta { self.releer = true }
          self.despliegues.refrescar(en: self, silenciosa: silenciosa)
          if !igual || self.error != nil {
            self.error = nil
            self.protegida = false
            self.originales = orden == self.vista ? items : self.vista.ordenar(items)
            self.filtrar()
          }
          self.revisarResultados()
        case .failure(let e):
          self.protegida = Papelera.esPapelera(real) ? Self.sinPermiso(e) : Self.protegidaPorMacOS(e)
          self.error = e.localizedDescription
          self.despliegues.reiniciar()
          self.originales = []
          self.filtrar()
          self.seleccion = []
        }
        if self.releer {
          self.releer = false
          self.cargar()
        }
      }
    }
  }
  static let ajustesAccesoTotal = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
  static func errorPOSIX(_ e: Error) -> Int32? {
    let ns = e as NSError
    if ns.domain == NSPOSIXErrorDomain { return Int32(ns.code) }
    if let sub = ns.userInfo[NSUnderlyingErrorKey] as? Error { return errorPOSIX(sub) }
    return nil
  }
  static func sinPermiso(_ e: Error) -> Bool {
    (e as? CocoaError)?.code == .fileReadNoPermission || [EPERM, EACCES].contains(errorPOSIX(e))
  }
  /// EPERM al leer es la protección de privacidad de macOS (TCC); EACCES son permisos POSIX.
  static func protegidaPorMacOS(_ e: Error) -> Bool { errorPOSIX(e) == EPERM }
  /// Acceso total al disco: la Papelera del usuario solo se puede leer con ese permiso.
  static var tieneAccesoTotal: Bool {
    (try? FileManager.default.contentsOfDirectory(atPath: Papelera.url.path)) != nil
  }
  /// Vigila la carpeta o, si no existe, la primera de las que la contienen que sí existe, para notar que
  /// volvió a crearse. Dice si es la carpeta misma.
  private static func vigilar(
    _ carpeta: URL, _ alCambiar: @escaping () -> Void
  ) -> (DispatchSourceFileSystemObject?, Bool) {
    var u = carpeta
    var fd = open(u.path, O_EVTONLY | O_CLOEXEC)
    while fd < 0, errno == ENOENT, u.path != "/" {
      u = u.deletingLastPathComponent()
      fd = open(u.path, O_EVTONLY | O_CLOEXEC)
    }
    guard fd >= 0 else { return (nil, true) }
    let fuente = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke], queue: .main)
    fuente.setCancelHandler { close(fd) }
    fuente.setEventHandler(handler: alCambiar)
    fuente.resume()
    return (fuente, u == carpeta)
  }

  // MARK: Búsqueda

  private var textoBuscado: String { consulta.trimmingCharacters(in: .whitespacesAndNewlines) }
  /// «Solo aquí» es un filtro instantáneo del nivel actual, sin Spotlight ni subcarpetas.
  private var buscaEnSubcarpetas: Bool { !textoBuscado.isEmpty && alcanceBusqueda != .aqui }
  var muestraUbicacion: Bool { buscaEnSubcarpetas }
  /// La carpeta de un resultado, desde la que se busca o desde la cuenta de nube o el disco que lo contiene.
  func ubicacionMostrada(_ u: URL) -> String {
    let padre = u.deletingLastPathComponent().path
    if padre == url.path { return nombre(url) }
    func resto(_ base: String) -> String? {
      let raiz = base == "/" ? "/" : base + "/"
      guard padre.hasPrefix(raiz) else { return nil }
      return padre.dropFirst(raiz.count).split(separator: "/").joined(separator: " › ")
    }
    if alcanceBusqueda != .mac, let r = resto(url.path) { return r }
    let casa = URL(fileURLWithPath: NSHomeDirectory())
    let bases = [casa] + (nube + red + discos).map(\.url)
    for base in bases.sorted(by: { $0.path.count > $1.path.count }) {
      if padre == base.path { return nombre(base) }
      if let r = resto(base.path) { return nombre(base) + " › " + r }
    }
    return padre
  }
  private func soltarBusqueda() {
    busquedaID += 1
    buscador.detener()
    resultadosSpotlight = []
    buscandoSpotlight = false
    tramos = 1
    busquedaTruncada = false
    busquedaPorNombre = false
    busquedaIncompleta = false
  }
  func actualizarBusqueda() {
    guard !detenido, !desconectada else { return }
    soltarBusqueda()
    // El orden por ubicación es solo de los resultados: sin ellos vuelve el de la carpeta.
    if !buscaEnSubcarpetas, vista.columna == .ubicacion {
      (vista.columna, vista.ascendente) = ordenGuardado
      originales = vista.ordenar(originales)
    }
    if buscaEnSubcarpetas { lanzarBusqueda() } else { filtrar() }
  }
  /// `conservando` deja a la vista los resultados anteriores hasta tener los nuevos completos.
  private func lanzarBusqueda(
    desde: Recorrido? = nil, conservando: Bool = false, plazo: TimeInterval? = nil
  ) {
    busquedaID += 1
    let token = busquedaID
    buscandoSpotlight = true
    busquedaIncompleta = false
    filtrar()
    buscador.buscar(
      ConsultaBusqueda(textoBuscado, filtroBusqueda, fechaBusqueda), carpeta: url, alcance: alcanceBusqueda,
      ocultos: ocultos, desde: desde, plazo: plazo ?? BuscadorSpotlight.plazo * Double(tramos)
    ) { [weak self] urls, terminada in
      guard let self, !self.detenido, self.busquedaID == token, terminada || !conservando else { return }
      self.anotarBusqueda(terminada: terminada)
      self.leerResultadosSpotlight(urls, terminada: terminada, token: token)
    }
  }
  private func anotarBusqueda(terminada: Bool) {
    busquedaTruncada = buscador.truncado
    busquedaPorNombre = buscador.recorrido != nil
    busquedaIncompleta = terminada && buscador.recorrido.map { !$0.completo && !$0.lleno } == true
  }
  /// Sigue el recorrido por nombre donde se detuvo.
  func continuarBusqueda() {
    guard busquedaIncompleta, let r = buscador.recorrido else { return }
    tramos += 1
    lanzarBusqueda(desde: r, plazo: BuscadorSpotlight.plazo)
  }
  /// Quita de los resultados lo que ya no existe. Sin índice nadie avisa de los cambios, así que además
  /// se mira si en la misma carpeta quedó con otro nombre que también coincide.
  private func revisarResultados() {
    guard buscaEnSubcarpetas, !buscandoSpotlight, !resultadosSpotlight.isEmpty else { return }
    let token = busquedaID, version = versionResultados
    let previas = resultadosSpotlight
    let regla = ConsultaBusqueda(textoBuscado, filtroBusqueda, fechaBusqueda)
    let porNombre = busquedaPorNombre, mostrar = ocultos
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      var urls = [URL](), carpetas = Set<URL>()
      for e in previas {
        // Una URL nueva no arrastra los atributos leídos antes.
        let u = URL(fileURLWithPath: e.url.path, isDirectory: e.url.hasDirectoryPath)
        if Operaciones.existeEnDisco(u) { urls.append(u) } else { carpetas.insert(u.deletingLastPathComponent()) }
      }
      if porNombre {
        var vistas = Set(urls.map(\.clave))
        for c in carpetas {
          for e in (try? Entrada.leer(resuelta: c, ocultos: mostrar)) ?? []
          where regla.coincide(e.url, nombre: e.nombre, carpeta: e.carpeta, fecha: e.fecha)
            && vistas.insert(e.clave).inserted {
            urls.append(e.url)
          }
        }
      }
      DispatchQueue.main.async {
        guard let self, self.busquedaID == token, self.versionResultados == version else { return }
        self.leerResultadosSpotlight(urls, terminada: true, token: token)
      }
    }
  }
  var busquedaPausada: Bool { buscador.pausada }
  func pausarBusqueda(_ pausar: Bool) { buscador.pausada = pausar }
  /// Los atributos de los resultados se leen de a un lote por búsqueda; si llegan varios mientras
  /// tanto, solo se lee el último. Una búsqueda nueva no espera a la lectura de la anterior, que puede
  /// estar colgada en un NAS que no responde.
  func leerResultadosSpotlight(_ urls: [URL], terminada: Bool, token: Int) {
    loteSpotlight = (urls, terminada, token)
    leerLoteSpotlight()
  }
  private func leerLoteSpotlight() {
    guard let lote = loteSpotlight, leyendoSpotlight != lote.token else { return }
    loteSpotlight = nil
    leyendoSpotlight = lote.token
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let entradas = lote.urls.compactMap { Entrada.desdeURL($0) }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if self.leyendoSpotlight == lote.token { self.leyendoSpotlight = nil }
        if !self.detenido, self.busquedaID == lote.token {
          if lote.terminada, self.buscandoSpotlight { self.buscandoSpotlight = false }
          if self.resultadosSpotlight != entradas {
            self.resultadosSpotlight = entradas
            self.filtrar()
          }
        }
        self.leerLoteSpotlight()
      }
    }
  }
  func notificarTamanoCalculado() {
    avisosTamano.pedir { [weak self] in
      guard let self, !self.detenido else { return }
      if self.vista.columna == .tamano { return self.reordenarPorTamano() }
      self.revision += 1
      self.panel?.needsDisplay = true
    }
  }
  /// Los tamaños llegan de a poco: cada tanda se ordena fuera del hilo principal.
  private func reordenarPorTamano() {
    let base = originales, orden = vista, version = versionOriginales, inicio = Date()
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let ordenadas = orden.ordenar(base)
      DispatchQueue.main.async {
        guard let self, !self.detenido else { return }
        self.avisosTamano.leida(en: Date().timeIntervalSince(inicio))
        guard self.vista == orden else { return }
        guard self.versionOriginales == version else { return self.notificarTamanoCalculado() }
        self.originales = ordenadas
        self.despliegues.ordenar(orden)
        self.filtrar(medir: false)
        self.panel?.needsDisplay = true
      }
    }
  }

  func filtrar(medir: Bool = true) {
    revision += 1
    if textoBuscado.isEmpty {
      visibles = despliegues.filas(originales, en: self)
    } else {
      despliegues.ocultarNiveles()
      let regla = ConsultaBusqueda(textoBuscado, filtroBusqueda, fechaBusqueda)
      let locales =
        alcanceBusqueda == .mac
        ? [] : originales.filter { regla.coincide($0.url, nombre: $0.nombre, carpeta: $0.carpeta, fecha: $0.fecha) }
      if resultadosSpotlight.isEmpty {
        // Ya vienen ordenados.
        visibles = locales
      } else {
        var vistos = Set<String>()
        visibles = vista.ordenar((locales + resultadosSpotlight).filter { vistos.insert($0.clave).inserted })
      }
    }
    // El orden por tamaño necesita el de todos, no solo el de las filas dibujadas.
    if medir, vista.columna == .tamano, !visibles.isEmpty {
      CalculadorTamanos.compartido.medir(visibles, carpetas: vista.calcularTamanos, dueno: self) {
        [weak self] in self?.notificarTamanoCalculado()
      }
    }
    if !esperando, !seleccion.isEmpty {
      var nuevas = seleccion.intersection(visibles.map { $0.url })
      let faltantes = seleccion.subtracting(nuevas)
      if !faltantes.isEmpty {
        nuevas.formUnion(faltantes.compactMap { entrada(de: $0)?.url })
        if permiteDesplegar && despliegues.cargando {
          nuevas.formUnion(faltantes.filter { despliegues.pendiente($0) })
        }
      }
      if nuevas != seleccion { seleccion = nuevas }
    }
  }
  func redCompleta() -> [Ubicacion] {
    var lista = red
    let activos = Set(red.compactMap { $0.recursoRemoto?.lowercased() })
    let nombres = Set(red.map { $0.nombre.lowercased() })
    for fijado in servidoresFijados {
      if activos.contains(fijado.recurso.lowercased())
        || nombres.contains(fijado.nombre.lowercased())
      {
        continue
      }
      lista.append(
        Ubicacion(
          url: URL(fileURLWithPath: "/Volumes/" + fijado.nombre, isDirectory: true),
          nombre: fijado.nombre, simbolo: "server.rack", color: 0x57c8bf,
          recursoRemoto: fijado.recurso, desconectado: true))
    }
    return lista
  }
  func estaFijado(_ u: Ubicacion) -> Bool {
    guard let rec = u.recursoRemoto else { return false }
    return servidoresFijados.contains { $0.recurso.caseInsensitiveCompare(rec) == .orderedSame }
  }
  func fijarServidor(_ u: Ubicacion) {
    guard let rec = u.recursoRemoto else { return }
    if let idx = servidoresFijados.firstIndex(where: {
      $0.recurso.caseInsensitiveCompare(rec) == .orderedSame
    }) {
      servidoresFijados.remove(at: idx)
    } else {
      servidoresFijados.append(ServidorFijado(nombre: u.nombre, recurso: rec))
    }
    ServidorFijado.guardar(servidoresFijados, en: prefs.valores)
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  func quitarServidorFijado(_ recurso: String) {
    servidoresFijados.removeAll { $0.recurso.caseInsensitiveCompare(recurso) == .orderedSame }
    ServidorFijado.guardar(servidoresFijados, en: prefs.valores)
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  /// Adónde lleva un alias o un enlace.
  enum Original {
    case existe(URL, esCarpeta: Bool)
    /// Está en un volumen que no está montado; un alias sabe cómo montarlo y un enlace no.
    case sinVolumen(URL, esAlias: Bool)
    case perdido
  }
  /// Consulta el disco: solo fuera del hilo principal. `montar` conecta el volumen del original si falta.
  static func original(de u: URL, montar: Bool = false) -> Original {
    let v = try? u.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
    let destino: URL
    if v?.isAliasFile == true, v?.isSymbolicLink != true {
      let opciones: URL.BookmarkResolutionOptions = montar ? [] : [.withoutUI, .withoutMounting]
      if let hallado = try? URL(resolvingAliasFileAt: u, options: opciones) {
        destino = hallado
      } else {
        let guardada = (try? URL.bookmarkData(withContentsOf: u)).flatMap {
          URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: $0)?.path
        }
        guard let guardada, Montaje.ausente(URL(fileURLWithPath: guardada)) else { return .perdido }
        return .sinVolumen(URL(fileURLWithPath: guardada), esAlias: true)
      }
    } else if let texto = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) {
      let directo = URL(fileURLWithPath: texto, relativeTo: u.deletingLastPathComponent())
        .standardizedFileURL
      destino = directo.resolvingSymlinksInPath()
      if Montaje.ausente(destino) { return .sinVolumen(destino, esAlias: false) }
    } else {
      return .perdido
    }
    guard let r = try? destino.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else {
      return .perdido
    }
    return .existe(destino, esCarpeta: r.isDirectory == true && r.isPackage != true)
  }
  /// Resuelve un alias o enlace sin ocupar el hilo principal y avisa si no se puede llegar al original.
  private func conOriginal(
    de u: URL, montar: Bool = false, aunqueNavegue: Bool = false,
    _ usar: @escaping (URL, Bool) -> Void
  ) {
    esperando = true
    let vigente = navegacion
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let resultado = Self.original(de: u, montar: montar)
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.detenido, aunqueNavegue || self.navegacion == vigente else { return }
        if self.leyendo == nil { self.esperando = false }
        switch resultado {
        case .existe(let original, let esCarpeta): usar(original, esCarpeta)
        case .sinVolumen(let original, esAlias: false):
          // La pestaña queda en esa dirección, con la opción de volver a conectar.
          self.ir(original.deletingLastPathComponent(), enfocar: original)
        case .sinVolumen(let original, esAlias: true):
          let volumen = Montaje.raizEnVolumes(original).map { ($0 as NSString).lastPathComponent } ?? ""
          guard !montar else { return }
          // Fuera de este bloque, como en avisar: la pregunta no deja sin atender la cola principal.
          RunLoop.main.perform {
            if confirmar(
              tr(
                "El original de «%@» está en «%@», que no está conectado. ¿Quieres conectarlo?",
                u.lastPathComponent, volumen), boton: tr("Conectar"))
            {
              self.conOriginal(de: u, montar: true, aunqueNavegue: aunqueNavegue, usar)
            }
          }
        case .perdido: avisar(tr("No se encontró el original de «%@».", u.lastPathComponent))
        }
      }
    }
  }
  func mostrarOriginal(_ u: URL) {
    conOriginal(de: u) { [weak self] original, _ in
      self?.ir(original.deletingLastPathComponent(), enfocar: original)
    }
  }
  func modo(_ iconos: Bool) {
    vista.iconos = iconos
    guardarVista()
    filtrar()
    objetivo = seleccionOrdenada.first
    desplazamiento = 0
    enfocarPanel()
  }
  func ordenar(_ columna: Columna, ascendente: Bool? = nil) {
    if let ascendente {
      vista.columna = columna
      vista.ascendente = ascendente
    } else {
      vista.ordenar(columna)
    }
    guardarVista()
    reordenarActual()
    objetivo = seleccionOrdenada.first
    if objetivo == nil { desplazamiento = 0 }
    enfocarPanel()
  }
  func reordenarActual() {
    originales = vista.ordenar(originales)
    despliegues.ordenar(vista)
    filtrar()
  }
  /// Las otras ventanas que muestran esta carpeta releen sus opciones, para no volver a guardar las antiguas.
  private func guardarVista() {
    var v = vista
    if v.columna == .ubicacion { (v.columna, v.ascendente) = ordenGuardado }
    prefs[url] = v
    avisarVista()
  }
  private var ordenGuardado: (Columna, Bool) {
    let v = prefs[url]
    return (v.columna, v.ascendente)
  }
  private func avisarVista() {
    NotificationCenter.default.post(
      name: Self.cambioCompartido, object: self, userInfo: ["vista": url.clave])
  }
  private func releerVista() {
    var nueva = prefs[url]
    if muestraUbicacion && vista.columna == .ubicacion {
      nueva.columna = .ubicacion
      nueva.ascendente = vista.ascendente
    }
    // Puede haber cambiado sólo la personalización que indica ⌘J, sin alterar el orden de búsqueda.
    guard nueva != vista else {
      objectWillChange.send()
      return
    }
    vista = nueva
    revision += 1
    reordenarActual()
    panel?.needsDisplay = true
  }
  func actualizarVista(_ cambio: (inout Presentacion) -> Void) {
    let media = vista.calcularTamanos
    cambio(&vista)
    guardarVista()
    if vista.columna == .tamano, vista.calcularTamanos != media { reordenarActual() }
    revision += 1
    panel?.needsDisplay = true
  }
  func alternarColumna(_ col: Columna, visible: Bool) {
    guard Columna.opcionales.contains(col) else { return }
    actualizarVista { $0.mostrarColumna(col, visible: visible) }
  }

  var columnasOrdenables: [Columna] {
    Columna.ordenables + (muestraUbicacion ? [.ubicacion] : [])
  }

  func elegirOrden(_ columna: Columna) {
    guard columna != vista.columna, columnasOrdenables.contains(columna) else { return }
    ordenar(columna)
  }
  func definirAnchoColumna(_ col: Columna, ancho: Double) {
    guard col != .nombre else { return }
    let limpio = max(72, min(340, ancho.rounded()))
    anchosColumna[col.rawValue] = limpio
    prefs.anchosColumna = anchosColumna
    panel?.needsDisplay = true
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  func restablecerAnchosColumna() {
    anchosColumna = [:]
    prefs.anchosColumna = [:]
    panel?.needsDisplay = true
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  func guardarPredeterminada(_ nueva: Presentacion) {
    var persistente = nueva
    if nueva.columna == .ubicacion {
      (persistente.columna, persistente.ascendente) = ordenGuardado
    }
    prefs.predeterminada = persistente
    prefs.restablecer(url)
    vista = nueva
    revision += 1
    reordenarActual()
    panel?.needsDisplay = true
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  func guardarPredeterminadaSinLimpiar(_ p: Presentacion) {
    guard p != prefs.predeterminada, p.columna != .ubicacion else { return }
    objectWillChange.send()
    prefs.predeterminada = p
    if !prefs.tienePersonalizada(url) { releerVista() }
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  private static func estaDentro(_ ruta: URL, de volumen: URL) -> Bool {
    let r = ruta.clave
    let v = volumen.clave
    if v == "/" { return false }
    return r == v || r.hasPrefix(v + "/")
  }
  /// Carpeta que se abre al expulsar el volumen desde la app; no consulta el disco.
  private func destinoSeguro(fueraDe volumen: URL) -> URL {
    let inicio = inicioNuevaVentana
    let punto = Montaje.punto(de: inicio)
    let local = Montaje.tabla().contains { $0.ruta == punto && $0.local }
    return local && !Self.estaDentro(inicio, de: volumen) && !Montaje.ausente(inicio)
      ? inicio : FileManager.default.homeDirectoryForCurrentUser
  }
  func redirigirSiDesmontado(_ volumen: URL) {
    let destino = destinoSeguro(fueraDe: volumen)
    var actualAfectada = false
    for i in pestanas.indices {
      if Self.estaDentro(pestanas[i].actual.url, de: volumen) {
        pestanas[i].ir(destino)
        if i == indice { actualAfectada = true }
      }
    }
    if actualAfectada { entrar() }
  }

  // MARK: Volumen desconectado

  /// El volumen de la carpeta visible dejó de estar: la pestaña conserva su dirección y lo que mostraba
  /// vuelve cuando se monte otra vez, en esa ruta o en otra.
  func perderVolumen(_ volumen: URL? = nil) {
    if let volumen, !Self.estaDentro(url, de: volumen) { return }
    guardarPosicion()
    desconectada = true
    solicitud += 1
    leyendo = nil
    releer = false
    esperando = reconectando
    vigia?.cancel()
    vigia = nil
    relectura.cancelar()
    soltarBusqueda()
    despliegues.reiniciar()
    originales = []
    error = nil
    protegida = false
    filtrar()
    seleccion = []
    guard let perdido = pestanas[indice].actual.volumen, !buscandoVolumen else { return }
    buscandoVolumen = true
    let vigente = navegacion
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let ruta = perdido.rutaActual()
      DispatchQueue.main.async {
        guard let self else { return }
        self.buscandoVolumen = false
        guard !self.detenido, self.desconectada, self.navegacion == vigente, let ruta, ruta != perdido.ruta
        else { return }
        self.pestanas[self.indice].actual.mudar(de: perdido.ruta, a: ruta)
        self.cargar()
      }
    }
  }
  /// Vuelve a montar el recurso de red de la pestaña; si es un disco, solo revisa si ya está.
  func reconectar() {
    guard desconectada, !reconectando else { return }
    let visita = pestanas[indice].actual
    let raiz = visita.volumen?.ruta ?? Montaje.raizEnVolumes(url)
    let fijado = servidoresFijados.first { "/Volumes/" + $0.nombre == raiz }
    guard let recurso = visita.volumen?.recurso ?? fijado.flatMap({ URL(string: $0.recurso) }) else {
      return cargar()
    }
    reconectando = true
    esperando = true
    let vigente = navegacion
    Self.montarRecurso(recurso) { [weak self] estado, ruta in
      guard let self, !self.detenido else { return }
      self.reconectando = false
      self.actualizarUbicaciones()
      if ruta == nil, estado != 0, !Self.canceloMontaje(estado) { avisar(Servidor.mensaje(estado, recurso)) }
      guard self.navegacion == vigente else { return }
      if let ruta, let raiz, self.desconectada {
        self.pestanas[self.indice].actual.mudar(de: raiz, a: ruta)
        // El recurso es el que se pidió: vale aunque responda con otro nombre de servidor.
        self.pestanas[self.indice].actual.volumen = nil
      }
      self.cargar()
    }
  }
  /// Una ruta de /Volumes sin su volumen está en el disco de inicio: ahí no se escribe nada.
  func volumenAusente(_ op: Operacion) -> Bool {
    let destino: URL
    switch op {
    case .mover(let u), .copiar(let u), .crear(let u, _), .crearArchivo(let u, _),
      .carpetaConSeleccion(let u, _):
      destino = u
    default: return false
    }
    guard Montaje.ausente(destino) || (desconectada && destino.clave == url.clave) else { return false }
    avisar(tr("«%@» no está conectado, así que no se puede guardar nada ahí.", nombre(destino)))
    return true
  }
  func expulsar(_ u: URL) {
    guard u.path != "/" else { return }
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      do {
        try NSWorkspace.shared.unmountAndEjectDevice(at: u)
        DispatchQueue.main.async { [weak self] in
          guard let self, !self.detenido else { return }
          if let app = Aplicacion.actual {
            for (nav, _) in app.ventanas { nav.redirigirSiDesmontado(u) }
          } else {
            self.redirigirSiDesmontado(u)
          }
          self.actualizarUbicaciones()
        }
      } catch {
        DispatchQueue.main.async {
          avisar(error.localizedDescription)
        }
      }
    }
  }
  private func resolverTerminal() -> URL? {
    let ws = NSWorkspace.shared
    let fm = FileManager.default
    let pref = ajustes.terminalPreferida.trimmingCharacters(in: .whitespacesAndNewlines)
    let prefLower = pref.lowercased()

    func buscarPorID(_ id: String, rutaRespaldo: String? = nil) -> URL? {
      if let u = ws.urlForApplication(withBundleIdentifier: id) { return u }
      if let r = rutaRespaldo, fm.fileExists(atPath: r) { return URL(fileURLWithPath: r) }
      return nil
    }

    if !pref.isEmpty && prefLower != "auto" && prefLower != "automatica" && prefLower != "automática"
    {
      if pref.hasPrefix("/"), fm.fileExists(atPath: pref) {
        return URL(fileURLWithPath: pref)
      }
      if let u = ws.urlForApplication(withBundleIdentifier: pref) {
        return u
      }
      switch prefLower {
      case "kitty":
        if let u = buscarPorID("net.kovidgoyal.kitty", rutaRespaldo: "/Applications/kitty.app") {
          return u
        }
      case "ghostty":
        if let u = buscarPorID("com.mitchellh.ghostty", rutaRespaldo: "/Applications/Ghostty.app") {
          return u
        }
      case "terminal":
        if let u = buscarPorID(
          "com.apple.Terminal", rutaRespaldo: "/System/Applications/Utilities/Terminal.app")
        {
          return u
        }
      case "iterm", "iterm2":
        if let u = buscarPorID("com.googlecode.iterm2", rutaRespaldo: "/Applications/iTerm.app") {
          return u
        }
      case "warp":
        if let u = buscarPorID("dev.warp.Warp-Stable", rutaRespaldo: "/Applications/Warp.app") {
          return u
        }
      default:
        let candidato = "/Applications/\(pref).app"
        if fm.fileExists(atPath: candidato) { return URL(fileURLWithPath: candidato) }
      }
    }

    let orden: [(String, String)] = [
      ("net.kovidgoyal.kitty", "/Applications/kitty.app"),
      ("com.mitchellh.ghostty", "/Applications/Ghostty.app"),
      ("com.apple.Terminal", "/System/Applications/Utilities/Terminal.app"),
    ]
    for (id, ruta) in orden {
      if let u = buscarPorID(id, rutaRespaldo: ruta) { return u }
    }
    return nil
  }
  func abrirEnTerminal(_ carpeta: URL) {
    guard let appURL = resolverTerminal() else {
      avisar(tr("No se encontró ninguna aplicación de terminal disponible."))
      return
    }
    NSWorkspace.shared.open(
      [carpeta], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()
    ) { _, error in
      if let error {
        DispatchQueue.main.async { avisar(error.localizedDescription) }
      }
    }
  }
  func descomprimir(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    ejecutar(.accion(.descomprimir), urls)
  }
  func restablecerVistaCarpeta() {
    prefs.restablecer(url)
    avisarVista()
    vista = prefs[url]
    revision += 1
    reordenarActual()
    panel?.needsDisplay = true
  }
  func aplicarFondoVentana() {
    guard let w = ventana else { return }
    let transparente = ajustes.transparencia > 0.001
    w.isOpaque = !transparente
    w.backgroundColor = transparente ? .clear : Colores(grafito: grafito).fondo
    panel?.needsDisplay = true
  }
  func actualizarAjustes(_ cambio: (inout AjustesApp) -> Void) {
    cambio(&ajustes)
    ajustes.guardar(prefs.valores)
    aplicarFondoVentana()
    NotificationCenter.default.post(name: Self.cambioCompartido, object: self)
  }
  func abrirSeleccion() {
    let items = visibles.filter { seleccion.contains($0.url) }
    if items.count > 12 && !confirmar(tr("¿Abrir %@ elementos?", Idioma.numero(items.count)), boton: tr("Abrir")) { return }
    for item in items {
      if item.esAlias {
        conOriginal(de: item.url, aunqueNavegue: items.count > 1) { [weak self] original, esCarpeta in
          guard esCarpeta else {
            NSWorkspace.shared.open(original)
            return
          }
          if items.count == 1 { self?.ir(original) } else { self?.abrirPestana(original) }
        }
      } else if item.carpeta {
        if items.count == 1 { ir(item.url) } else { abrirPestana(item.url) }
      } else {
        if item.url.pathExtension.lowercased() == "dmg" { imagenAbierta = Date() }
        NSWorkspace.shared.open(item.url)
      }
    }
  }
  func irRuta() {
    GestorIrRuta.compartido.abrir(navegador: self)
  }
  func abrirRutaDirecta(_ str: String) {
    let vigente = navegacion
    let base = url
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let limpio = AutocompletarRuta.normalizar(str)
      guard !limpio.isEmpty else { return }
      let esServidor = limpio.lowercased().hasPrefix("smb://")
      let path = (limpio as NSString).expandingTildeInPath
      let dest = URL(fileURLWithPath: path, isDirectory: true, relativeTo: base).absoluteURL
        .standardizedFileURL
      var dir: ObjCBool = false
      let existe = !esServidor && FileManager.default.fileExists(atPath: dest.path, isDirectory: &dir)
      let esDir = dir.boolValue
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.detenido, self.navegacion == vigente else { return }
        if esServidor {
          self.montar(limpio)
        } else if !existe {
          avisar(tr("No se encontró la ruta."))
        } else if esDir {
          RutasRecientes.registrar(dest.path, defaults: self.prefs.valores)
          self.ir(dest)
        } else {
          RutasRecientes.registrar(dest.deletingLastPathComponent().path, defaults: self.prefs.valores)
          self.ir(
            dest.deletingLastPathComponent(),
            enfocar: URL(fileURLWithPath: dest.path, isDirectory: false))
        }
      }
    }
  }
  func montar(_ str: String) {
    guard let destino = URL(string: str), destino.scheme?.lowercased() == "smb",
      destino.host != nil, destino.password == nil
    else {
      avisar(tr("Usa smb://servidor/recurso sin contraseña."))
      return
    }
    let vigente = navegacion
    Self.montarRecurso(destino) { [weak self] estado, ruta in
      guard let self, !self.detenido else { return }
      self.actualizarUbicaciones()
      if let ruta {
        guard self.navegacion == vigente else { return }
        self.ir(URL(fileURLWithPath: ruta, isDirectory: true))
      } else if estado != 0, !Self.canceloMontaje(estado) {
        avisar(Servidor.mensaje(estado, destino))
      }
    }
  }
  static func canceloMontaje(_ estado: Int32) -> Bool {
    estado == ECANCELED || estado == Int32(userCanceledErr)
  }
  /// Costura para las pruebas: monta un recurso de red y entrega el código y la ruta de montaje.
  static var montarRecurso: (URL, @escaping (Int32, String?) -> Void) -> Void = { destino, listo in
    var pedido: AsyncRequestID?
    let estado = NetFSMountURLAsync(destino as CFURL, nil, nil, nil, nil, nil, &pedido, .main) {
      estado, _, rutas in listo(estado, (rutas as? [String])?.first)
    }
    if estado != 0 { listo(estado, nil) }
  }
}

extension InicioVentana {
  /// Como `resolver`, pero sin comprobar en disco la última carpeta, que puede estar en un NAS que no
  /// responde; si ya no existe, la pestaña abre la carpeta personal al cargarla, y si falta su volumen lo dice.
  func destino(ultimaRuta: String?) -> URL {
    guard self == .ultima, let ultimaRuta else { return resolver(ultimaRuta: nil) }
    return URL(fileURLWithPath: ultimaRuta, isDirectory: true)
  }
}

/// Una sola consulta de ubicaciones (nube y volúmenes) a la vez para toda la app. Con un montaje que no
/// responde, quienes piden mientras tanto se atienden con una sola pasada más al volver, en vez de dejar
/// un hilo colgado por cada petición.
final class SondaUbicaciones {
  static let compartida = SondaUbicaciones()
  /// Costuras para las pruebas.
  var leerNube: () -> [Ubicacion] = Ubicacion.nube
  var leerVolumenes: () -> ([Ubicacion], [Ubicacion]) = Ubicacion.volumenes
  typealias Entrega = ([Ubicacion], ([Ubicacion], [Ubicacion])?) -> Void
  private let cola = DispatchQueue(label: "com.arithon.archivos.ubicaciones", qos: .utility)
  private var ocupada = false
  private var siguientes = [ObjectIdentifier: Entrega]()
  func pedir(para dueno: AnyObject, _ entregar: @escaping Entrega) {
    if ocupada {
      siguientes[ObjectIdentifier(dueno)] = entregar
    } else {
      lanzar([entregar])
    }
  }
  private func lanzar(_ entregas: [Entrega]) {
    ocupada = true
    let nube = leerNube, volumenes = leerVolumenes
    cola.async {
      let cuentas = nube()
      DispatchQueue.main.async { entregas.forEach { $0(cuentas, nil) } }
      let v = volumenes()
      DispatchQueue.main.async {
        entregas.forEach { $0(cuentas, v) }
        self.ocupada = false
        if !self.siguientes.isEmpty {
          let otras = Array(self.siguientes.values)
          self.siguientes = [:]
          self.lanzar(otras)
        }
      }
    }
  }
}
