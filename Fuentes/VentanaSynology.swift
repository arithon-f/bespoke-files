// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class VentanaSynology: NSWindow {
  override func cancelOperation(_ sender: Any?) { close() }
}

final class ContenedorSynology: ObservableObject {
  @Published var navegador: Navegador
  @Published var gestor: GestorSynology
  @Published var torrentsPendientes: [URL] = []

  init(navegador: Navegador, gestor: GestorSynology) {
    self.navegador = navegador
    self.gestor = gestor
  }
}

final class GestorVentanaSynology: NSObject, NSWindowDelegate {
  static let compartido = GestorVentanaSynology()

  private var ventana: NSWindow?
  private var contenedor: ContenedorSynology?

  var estaAbierta: Bool { ventana?.isVisible == true }
  var ventanaActual: NSWindow? { ventana }

  func abrir(
    navegador: Navegador,
    gestor: GestorSynology = .compartido,
    torrentsPendientes: [URL] = []
  ) {
    if let w = ventana, let c = contenedor {
      c.navegador = navegador
      c.gestor = gestor
      if !torrentsPendientes.isEmpty {
        c.torrentsPendientes.append(contentsOf: torrentsPendientes)
      }
      w.makeKeyAndOrderFront(nil)
      gestor.iniciarObservacion()
      return
    }
    let c = ContenedorSynology(navegador: navegador, gestor: gestor)
    c.torrentsPendientes = torrentsPendientes
    contenedor = c

    let w = VentanaSynology(
      contentRect: NSRect(x: 0, y: 0, width: 650, height: 540),
      styleMask: [.titled, .closable, .resizable, .miniaturizable],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.title = tr("Download Station")
    w.minSize = NSSize(width: 560, height: 420)
    w.backgroundColor = Colores(grafito: navegador.grafito).fondo
    w.contentView = NSHostingView(rootView: RaizSynology(contenedor: c))
    w.delegate = self
    w.center()
    ventana = w
    gestor.iniciarObservacion()
    w.makeKeyAndOrderFront(nil)
    Aplicacion.actual?.actualizarMenus()
  }

  func enviarTorrents(_ urls: [URL], navegador: Navegador, gestor: GestorSynology = .compartido) {
    let torrents = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }
    guard !torrents.isEmpty else { return }
    abrir(navegador: navegador, gestor: gestor, torrentsPendientes: torrents)
  }

  func enfocar(_ navegador: Navegador) {
    guard let c = contenedor, c.navegador !== navegador else { return }
    c.navegador = navegador
    ventana?.backgroundColor = Colores(grafito: navegador.grafito).fondo
  }

  func cerrar() {
    contenedor?.gestor.detenerObservacion()
    ventana?.close()
    ventana = nil
    contenedor = nil
  }

  func windowWillClose(_ notification: Notification) {
    contenedor?.gestor.detenerObservacion()
    ventana = nil
    contenedor = nil
    Aplicacion.actual?.actualizarMenus()
  }
}

struct BotonSynology: View {
  @ObservedObject var gestor = GestorSynology.compartido
  let navegador: Navegador
  let acento: Color
  let segundo: Color
  @State private var encima = false

  var body: some View {
    if gestor.config.estaConfigurada {
      Button(action: { GestorVentanaSynology.compartido.abrir(navegador: navegador, gestor: gestor) }) {
        ZStack {
          if gestor.descargasActivas > 0 {
            Circle().stroke(.white.opacity(0.18), lineWidth: 2).frame(width: 17, height: 17)
            Circle()
              .trim(from: 0, to: max(0.08, gestor.progresoGlobal))
              .stroke(acento, style: StrokeStyle(lineWidth: 2, lineCap: .round))
              .rotationEffect(.degrees(-90))
              .frame(width: 17, height: 17)
            Image(systemName: "externaldrive.fill").font(.system(size: 7.5, weight: .semibold))
              .foregroundStyle(.white)
          } else {
            Image(systemName: "arrow.down.circle").font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(gestor.conectado ? acento : segundo)
          }
        }
        .frame(width: 26, height: 25)
        .background(.white.opacity(encima ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
      }
      .onHover { encima = $0 }
      .help(
        gestor.rutaActiva.map { tr("Download Station · %@", $0.titulo) } ?? tr("Download Station")
      )
      .accessibilityLabel(tr("Download Station"))
    }
  }
}

private struct RaizSynology: View {
  @ObservedObject var contenedor: ContenedorSynology
  var body: some View {
    VistaSynology(
      n: contenedor.navegador, gestor: contenedor.gestor, contenedor: contenedor)
  }
}

struct VistaSynology: View {
  @ObservedObject var n: Navegador
  @ObservedObject var gestor: GestorSynology
  @ObservedObject var contenedor: ContenedorSynology

  @State private var editandoConfig = false
  @State private var mostrandoLimitesGlobales = false
  @State private var enlaceNuevo = ""
  @State private var destinoNuevo = ""
  @State private var contrasenaTemporal = ""
  @State private var codigoOTP = ""
  @State private var arrastrandoEncima = false

  // Borrador de configuración
  @State private var nombre = ""
  @State private var rutaLocal = ""
  @State private var rutaTailscale = ""
  @State private var usuario = ""
  @State private var contrasenaConfig = ""
  @State private var destinoPorDefecto = ""
  @State private var carpetaLocalBase = ""
  @State private var preferenciaRuta: PreferenciaRutaNAS = .automatica
  @State private var guardarEnLlavero = true

  var colores: Colores { Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento) }
  var fondo: Color { Color(nsColor: colores.fondo) }
  var tarjeta: Color { Color(nsColor: colores.alterna) }
  var acento: Color { Color(nsColor: colores.acento) }
  var segundo: Color { Color(nsColor: colores.secundario) }

  var body: some View {
    VStack(spacing: 0) {
      encabezado
      Divider()
      if let err = gestor.ultimoError, !err.isEmpty {
        franjaAviso(texto: err, color: Color(0xff7b72), simbolo: "exclamationmark.triangle.fill")
      } else if let aviso = gestor.aviso, !aviso.isEmpty {
        franjaAviso(texto: aviso, color: Color(0x43d9a5), simbolo: "checkmark.circle.fill")
      }
      if editandoConfig || !gestor.config.estaConfigurada {
        panelConfiguracion
      } else if !gestor.conectado {
        panelAcceso
      } else {
        VStack(spacing: 0) {
          barraAgregar
          Divider()
          listaTareas
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(fondo)
    .foregroundStyle(Color(0xf1f2f6))
    .font(.interfaz(13, n.ajustes))
    .tint(acento)
    .environment(\.colorScheme, .dark)
    .overlay {
      if arrastrandoEncima, gestor.conectado, !editandoConfig {
        ZStack {
          fondo.opacity(0.86)
          VStack(spacing: 10) {
            Image(systemName: "arrow.down.doc").font(.system(size: 32)).foregroundStyle(acento)
            Text(tr("Suelta archivos .torrent o enlaces para añadirlos al NAS"))
              .font(.interfaz(14, n.ajustes, peso: .medium))
          }
          .padding(24)
          .background(tarjeta, in: RoundedRectangle(cornerRadius: 12))
          .overlay(
            RoundedRectangle(cornerRadius: 12)
              .strokeBorder(acento, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
        }
        .padding(14)
        .allowsHitTesting(false)
      }
    }
    .onDrop(of: [.fileURL, .url, .utf8PlainText], isTargeted: $arrastrandoEncima) { proveedores in
      manejarSoltar(proveedores)
    }
    .onAppear {
      cargarBorrador()
      destinoNuevo = gestor.config.destinoPorDefecto
      if gestor.config.estaConfigurada && !gestor.conectado && gestor.tieneContrasenaDisponible {
        Task {
          let ok = await gestor.conectar()
          if ok { await procesarPendientes() }
        }
      } else if gestor.conectado {
        Task {
          await gestor.refrescar()
          await procesarPendientes()
        }
      }
    }
    .onChange(of: contenedor.torrentsPendientes) { _, _ in
      if gestor.conectado {
        Task { await procesarPendientes() }
      }
    }
  }

  private var encabezado: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          Text(gestor.config.nombreMostrado).font(.interfaz(14, n.ajustes, peso: .semibold))
          if let ruta = gestor.rutaActiva, gestor.conectado {
            HStack(spacing: 5) {
              Circle()
                .fill(ruta == .local ? Color(0x43d9a5) : Color(0x57c8bf))
                .frame(width: 7, height: 7)
              Text(ruta.titulo).font(.interfaz(11.5, n.ajustes, peso: .medium))
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(.white.opacity(0.08), in: Capsule())
          } else if gestor.config.estaConfigurada {
            Text(tr("Desconectado")).font(.interfaz(11.5, n.ajustes)).foregroundStyle(segundo)
          }
        }
        if let srv = gestor.configServidor, gestor.conectado {
          let subidaTexto =
            srv.maxSubidaBTKB > 0 ? "\(srv.maxSubidaBTKB) KB/s" : tr("Sin límite")
          Text(tr("Límite global de subida BT: %@", subidaTexto))
            .font(.interfaz(11, n.ajustes)).foregroundStyle(segundo)
        }
      }
      Spacer()
      if gestor.cargando {
        ProgressView().controlSize(.small)
      }
      if gestor.conectado && !editandoConfig {
        if gestor.capacidades?.soportaConfigServidor == true {
          BotonDIN(tr("Límites BT"), n.ajustes) {
            mostrandoLimitesGlobales.toggle()
          }
          .popover(isPresented: $mostrandoLimitesGlobales, arrowEdge: .bottom) {
            EditorLimitesGlobalesBT(
              gestor: gestor, ajustes: n.ajustes, grafito: n.grafito,
              cerrar: { mostrandoLimitesGlobales = false })
          }
        }
        BotonDIN(tr("Actualizar"), n.ajustes) {
          Task { await gestor.refrescar(forzarRuta: true) }
        }
        BotonDIN(tr("Desconectar"), n.ajustes) {
          Task { await gestor.desconectar() }
        }
      }
      if gestor.config.estaConfigurada {
        BotonDIN(editandoConfig ? tr("Volver") : tr("Conexión"), n.ajustes) {
          if !editandoConfig { cargarBorrador() }
          editandoConfig.toggle()
        }
      }
    }
    .padding(.horizontal, 16).padding(.vertical, 11)
  }

  private func franjaAviso(texto: String, color: Color, simbolo: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: simbolo).foregroundStyle(color)
      Text(texto).font(.interfaz(12, n.ajustes)).fixedSize(horizontal: false, vertical: true)
      Spacer()
      Button(action: {
        gestor.ultimoError = nil
        gestor.aviso = nil
      }) {
        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(segundo)
      }.buttonStyle(.plain)
    }
    .padding(.horizontal, 14).padding(.vertical, 8)
    .background(color.opacity(0.14))
  }

  private var barraAgregar: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        TextField(tr("Enlace http(s):// o magnet:…"), text: $enlaceNuevo)
          .textFieldStyle(.roundedBorder)
          .onSubmit { enviarEnlaceNuevo() }
        BotonDIN(tr("Añadir"), n.ajustes, color: acento) {
          enviarEnlaceNuevo()
        }
        .disabled(enlaceNuevo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || gestor.cargando)
        BotonDIN(tr("Elegir .torrent…"), n.ajustes) {
          elegirArchivosTorrent()
        }
        .disabled(gestor.cargando)
      }
      HStack(spacing: 8) {
        Text(tr("Carpeta destino:")).font(.interfaz(11.5, n.ajustes)).foregroundStyle(segundo)
        TextField(tr("Carpeta compartida en el NAS (opcional)"), text: $destinoNuevo)
          .textFieldStyle(.roundedBorder)
          .font(.interfaz(12, n.ajustes))
      }
    }
    .padding(.horizontal, 16).padding(.vertical, 10)
    .background(.white.opacity(0.03))
  }

  private var listaTareas: some View {
    Group {
      if gestor.tareas.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: "arrow.down.circle").font(.system(size: 28)).foregroundStyle(segundo)
          Text(tr("No hay descargas en Download Station"))
            .font(.interfaz(13.5, n.ajustes, peso: .medium))
          Text(tr("Pega un enlace HTTP(S) o magnet, o arrastra un archivo .torrent a esta ventana."))
            .font(.interfaz(12, n.ajustes)).foregroundStyle(segundo).multilineTextAlignment(.center)
            .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 8) {
            ForEach(gestor.tareas) { tarea in
              FilaDescargaNAS(
                tarea: tarea,
                gestor: gestor,
                navegador: n,
                acento: acento,
                segundo: segundo,
                tarjeta: tarjeta)
            }
          }
          .padding(14)
        }
      }
    }
  }

  private var panelAcceso: some View {
    VStack(spacing: 14) {
      Spacer()
      Image(systemName: "lock.shield").font(.system(size: 28)).foregroundStyle(acento)
      Text(tr("Conectar a %@", gestor.config.nombreMostrado))
        .font(.interfaz(15, n.ajustes, peso: .semibold))
      if !gestor.config.guardarEnLlavero {
        Text(tr("Sesión efímera: la contraseña no se guarda en el Llavero ni en preferencias."))
          .font(.interfaz(12, n.ajustes)).foregroundStyle(segundo).multilineTextAlignment(.center)
          .frame(maxWidth: 380)
      }
      VStack(alignment: .leading, spacing: 8) {
        if !gestor.tieneContrasenaDisponible {
          SecureField(tr("Contraseña del NAS"), text: $contrasenaTemporal)
            .textFieldStyle(.roundedBorder)
            .frame(width: 280)
            .onSubmit { conectarDesdeAcceso() }
        }
        if gestor.necesitaOTP {
          TextField(tr("Código de verificación (2FA)"), text: $codigoOTP)
            .textFieldStyle(.roundedBorder)
            .frame(width: 280)
            .onSubmit { conectarDesdeAcceso() }
        }
      }
      HStack(spacing: 10) {
        BotonDIN(tr("Conectar"), n.ajustes, color: acento) {
          conectarDesdeAcceso()
        }
        .disabled(
          gestor.cargando
            || (!gestor.tieneContrasenaDisponible && contrasenaTemporal.isEmpty)
            || (gestor.necesitaOTP && codigoOTP.trimmingCharacters(in: .whitespaces).isEmpty))
        BotonDIN(tr("Editar conexión"), n.ajustes) {
          cargarBorrador()
          editandoConfig = true
        }
      }
      Spacer()
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var panelConfiguracion: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 11) {
        Text(tr("Conexión con Synology Download Station"))
          .font(.interfaz(14, n.ajustes, peso: .semibold))
        Text(
          tr("Configura la ruta local y la ruta de Tailscale del mismo NAS para conmutar automáticamente fuera de casa con validación TLS estricta.")
        )
        .font(.interfaz(12, n.ajustes)).foregroundStyle(segundo)
        .fixedSize(horizontal: false, vertical: true)

        filaConfig(tr("Nombre del NAS")) {
          TextField("Synology NAS", text: $nombre).textFieldStyle(.roundedBorder)
        }
        filaConfig(tr("Ruta local")) {
          TextField("https://nas.local:5001", text: $rutaLocal).textFieldStyle(.roundedBorder)
        }
        filaConfig(tr("Ruta Tailscale")) {
          TextField("https://nas.tailnet.ts.net:5001", text: $rutaTailscale)
            .textFieldStyle(.roundedBorder)
        }
        filaConfig(tr("Preferencia de ruta")) {
          SelectorDIN(
            opciones: PreferenciaRutaNAS.allCases.map { ($0, $0.titulo) },
            seleccion: $preferenciaRuta, ajustes: n.ajustes)
        }
        Divider().padding(.vertical, 2)
        filaConfig(tr("Usuario")) {
          TextField(tr("Usuario del NAS"), text: $usuario).textFieldStyle(.roundedBorder)
        }
        filaConfig(tr("Contraseña")) {
          VStack(alignment: .leading, spacing: 5) {
            SecureField(
              gestor.tieneContrasenaDisponible
                ? tr("Dejar vacío para mantener la actual") : tr("Contraseña del NAS"),
              text: $contrasenaConfig
            )
            .textFieldStyle(.roundedBorder)
            Toggle(tr("Guardar contraseña en el Llavero de macOS"), isOn: $guardarEnLlavero)
              .toggleStyle(.checkbox)
            Text(
              guardarEnLlavero
                ? tr("La contraseña se guarda cifrada en el Llavero local, nunca en preferencias ni registros.")
                : tr("Si está desactivado, la contraseña solo se conserva en memoria durante esta sesión.")
            )
            .font(.interfaz(11, n.ajustes)).foregroundStyle(segundo)
            .fixedSize(horizontal: false, vertical: true)
            if gestor.config.guardarEnLlavero && gestor.tieneContrasenaDisponible {
              BotonDIN(tr("Borrar contraseña del Llavero"), n.ajustes) {
                gestor.borrarContrasenaLlavero()
              }
            }
          }
        }
        Divider().padding(.vertical, 2)
        filaConfig(tr("Carpeta destino en el NAS")) {
          TextField("descargas", text: $destinoPorDefecto).textFieldStyle(.roundedBorder)
        }
        filaConfig(tr("Carpeta local montada")) {
          HStack(spacing: 6) {
            TextField("/Volumes/descargas", text: $carpetaLocalBase).textFieldStyle(.roundedBorder)
            BotonDIN(tr("Elegir…"), n.ajustes) { elegirCarpetaLocalBase() }
          }
        }
        HStack {
          Spacer()
          if gestor.config.estaConfigurada {
            BotonDIN(tr("Cancelar"), n.ajustes) { editandoConfig = false }
          }
          BotonDIN(tr("Guardar y conectar"), n.ajustes, color: acento) {
            guardarYConectar()
          }
        }
        .padding(.top, 6)
      }
      .padding(20)
    }
  }

  private func filaConfig<C: View>(_ etiqueta: String, @ViewBuilder contenido: () -> C) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Text(etiqueta + ":")
        .foregroundStyle(.primary.opacity(0.88))
        .multilineTextAlignment(.trailing)
        .frame(width: 175, alignment: .trailing)
        .padding(.top, 3)
      contenido()
    }
  }

  private func cargarBorrador() {
    let c = gestor.config
    nombre = c.nombre
    rutaLocal = c.rutaLocal
    rutaTailscale = c.rutaTailscale
    usuario = c.usuario
    destinoPorDefecto = c.destinoPorDefecto
    carpetaLocalBase = c.carpetaLocalBase
    preferenciaRuta = c.preferenciaRuta
    guardarEnLlavero = c.guardarEnLlavero
    contrasenaConfig = ""
  }

  private func guardarYConectar() {
    let nueva = ConfiguracionSynology(
      nombre: nombre,
      rutaLocal: rutaLocal,
      rutaTailscale: rutaTailscale,
      usuario: usuario,
      destinoPorDefecto: destinoPorDefecto,
      carpetaLocalBase: carpetaLocalBase,
      preferenciaRuta: preferenciaRuta,
      guardarEnLlavero: guardarEnLlavero)
    let clave = contrasenaConfig
    contrasenaConfig = ""
    do {
      try gestor.guardarConfiguracion(nueva, contrasenaNueva: clave.isEmpty ? nil : clave)
      destinoNuevo = nueva.destinoPorDefecto
      editandoConfig = false
      Task {
        let ok = await gestor.conectar(contrasenaTemporal: clave.isEmpty ? nil : clave)
        if ok { await procesarPendientes() }
      }
    } catch {
      // ultimoError ya fue actualizado por guardarConfiguracion.
    }
  }

  private func conectarDesdeAcceso() {
    let clave = contrasenaTemporal
    let otp = codigoOTP
    contrasenaTemporal = ""
    codigoOTP = ""
    Task {
      let ok = await gestor.conectar(
        contrasenaTemporal: clave.isEmpty ? nil : clave,
        otp: otp.isEmpty ? nil : otp)
      if ok { await procesarPendientes() }
    }
  }

  private func enviarEnlaceNuevo() {
    let lineas = enlaceNuevo
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !lineas.isEmpty else { return }
    let destino = destinoNuevo
    enlaceNuevo = ""
    Task {
      for linea in lineas {
        _ = await gestor.agregarEnlace(linea, destino: destino)
      }
    }
  }

  private func elegirArchivosTorrent() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true
    panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
    panel.title = tr("Elegir archivos .torrent")
    panel.prompt = tr("Añadir")
    guard panel.runModal() == .OK else { return }
    let urls = panel.urls
    let destino = destinoNuevo
    Task {
      for u in urls {
        _ = await gestor.agregarArchivoTorrent(u, destino: destino)
      }
    }
  }

  private func elegirCarpetaLocalBase() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.title = tr("Elegir carpeta local montada")
    panel.prompt = tr("Elegir")
    if panel.runModal() == .OK, let u = panel.url {
      carpetaLocalBase = u.path
    }
  }

  private func procesarPendientes() async {
    guard !contenedor.torrentsPendientes.isEmpty else { return }
    let lista = contenedor.torrentsPendientes
    contenedor.torrentsPendientes = []
    let destino = destinoNuevo.isEmpty ? gestor.config.destinoPorDefecto : destinoNuevo
    for u in lista {
      _ = await gestor.agregarArchivoTorrent(u, destino: destino)
    }
  }

  private func manejarSoltar(_ proveedores: [NSItemProvider]) -> Bool {
    guard gestor.conectado, !editandoConfig else { return false }
    var acepto = false
    let destino = destinoNuevo

    let archivos = proveedores.filter {
      $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }
    if !archivos.isEmpty {
      acepto = true
      extraerURLs(archivos) { urls in
        Task { @MainActor in
          for u in urls {
            _ = await gestor.agregarArchivoTorrent(u, destino: destino)
          }
        }
      }
    }

    let otros = proveedores.filter {
      !$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        && ($0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
          || $0.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier))
    }
    for p in otros {
      let tipo =
        p.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        ? UTType.url.identifier : UTType.utf8PlainText.identifier
      acepto = true
      p.loadItem(forTypeIdentifier: tipo, options: nil) { dato, _ in
        let texto: String?
        if let url = dato as? URL {
          texto = url.absoluteString
        } else if let str = dato as? String {
          texto = str
        } else if let data = dato as? Data {
          texto = String(data: data, encoding: .utf8)
        } else {
          texto = nil
        }
        guard let texto else { return }
        let lineas = texto.components(separatedBy: .newlines)
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
        Task { @MainActor in
          for l in lineas {
            _ = await gestor.agregarEnlace(l, destino: destino)
          }
        }
      }
    }
    return acepto
  }
}

private struct FilaDescargaNAS: View {
  let tarea: TareaDescargaNAS
  @ObservedObject var gestor: GestorSynology
  @ObservedObject var navegador: Navegador
  let acento: Color
  let segundo: Color
  let tarjeta: Color

  @State private var editandoSeeding = false

  var carpetaLocal: URL? {
    gestor.carpetaDisponible(para: tarea, volumenesRed: navegador.red)
  }

  var colorEstado: Color {
    switch tarea.estado {
    case .downloading, .seeding: return acento
    case .finished: return Color(0x43d9a5)
    case .error: return Color(0xff7b72)
    default: return segundo
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(tarea.titulo).font(.interfaz(13, navegador.ajustes, peso: .medium)).lineLimit(1)
          .truncationMode(.middle)
        if !tarea.tipo.isEmpty {
          Text(tarea.tipo.uppercased())
            .font(.interfaz(10, navegador.ajustes, peso: .semibold))
            .foregroundStyle(segundo)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
        }
        Spacer()
        Text(tarea.estado.titulo)
          .font(.interfaz(11.5, navegador.ajustes, peso: .medium))
          .foregroundStyle(colorEstado)
      }

      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(.white.opacity(0.12))
          if tarea.progreso > 0 {
            Capsule()
              .fill(colorEstado)
              .frame(width: min(geo.size.width, max(4, geo.size.width * tarea.progreso)))
          }
        }
      }
      .frame(height: 5)

      HStack(spacing: 10) {
        if tarea.tamano > 0 {
          Text("\(legible(tarea.descargado)) / \(legible(tarea.tamano)) (\(Int((tarea.progreso * 100).rounded())) %)")
            .monospacedDigit()
        } else {
          Text("\(Int((tarea.progreso * 100).rounded())) %").monospacedDigit()
        }
        if let down = tarea.velocidadDescargaTexto {
          Text("↓ \(down)").foregroundStyle(.white.opacity(0.9)).monospacedDigit()
        }
        if let up = tarea.velocidadSubidaTexto {
          Text("↑ \(up)").foregroundStyle(segundo).monospacedDigit()
        }
        if let eta = tarea.etaTexto {
          Text(eta).monospacedDigit()
        }
        Spacer()
        if let destino = tarea.destino, !destino.isEmpty {
          Text(destino).lineLimit(1).truncationMode(.middle).foregroundStyle(segundo)
        }
      }
      .font(.interfaz(11, navegador.ajustes))
      .foregroundStyle(segundo)

      if let err = tarea.detalleError, !err.isEmpty {
        Text(err).font(.interfaz(11, navegador.ajustes)).foregroundStyle(Color(0xff7b72))
      }

      HStack(spacing: 8) {
        if tarea.puedePausar {
          BotonDIN(tr("Pausar"), navegador.ajustes, tam: 11) {
            Task { await gestor.pausar(tarea) }
          }
        } else if tarea.puedeReanudar {
          BotonDIN(tr("Reanudar"), navegador.ajustes, tam: 11, color: acento) {
            Task { await gestor.reanudar(tarea) }
          }
        }
        if tarea.esTorrent, gestor.capacidades?.soportaLimitesSeedingPorTarea == true {
          BotonDIN(tr("Seeding…"), navegador.ajustes, tam: 11) {
            editandoSeeding.toggle()
          }
          .popover(isPresented: $editandoSeeding, arrowEdge: .bottom) {
            EditorSeedingTarea(
              tarea: tarea, gestor: gestor, ajustes: navegador.ajustes, grafito: navegador.grafito,
              cerrar: { editandoSeeding = false })
          }
        }
        if let carpeta = carpetaLocal {
          BotonDIN(tr("Abrir carpeta"), navegador.ajustes, tam: 11) {
            navegador.abrirPestana(carpeta)
            Aplicacion.actual?.traerAlFrente(navegador.ventana)
          }
        }
        Spacer()
        BotonDIN(tr("Cancelar"), navegador.ajustes, tam: 11, color: Color(0xff7b72)) {
          Task { await gestor.cancelarSinBorrarArchivos(tarea) }
        }
        .disabled(tarea.estado != .finished)
        .help(tr("Quitar de la cola sin borrar los archivos descargados"))
      }
    }
    .padding(11)
    .background(tarjeta, in: RoundedRectangle(cornerRadius: 9))
    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(opacidadBorde(0.08))))
  }
}

private struct EditorLimitesGlobalesBT: View {
  @ObservedObject var gestor: GestorSynology
  let ajustes: AjustesApp
  let grafito: Bool
  let cerrar: () -> Void

  @State private var descargaKB = "0"
  @State private var subidaKB = "0"
  @State private var guardando = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(tr("Límites globales de BitTorrent"))
        .font(.interfaz(13, ajustes, peso: .semibold))
      Text(tr("Usa 0 para no establecer límite (en KB/s)."))
        .font(.interfaz(11, ajustes)).foregroundStyle(.secondary)
      HStack {
        Text(tr("Máx. descarga (KB/s):")).frame(width: 150, alignment: .trailing)
        TextField("0", text: $descargaKB).textFieldStyle(.roundedBorder).frame(width: 85)
      }
      HStack {
        Text(tr("Máx. subida (KB/s):")).frame(width: 150, alignment: .trailing)
        TextField("0", text: $subidaKB).textFieldStyle(.roundedBorder).frame(width: 85)
      }
      HStack {
        Spacer()
        BotonDIN(tr("Cancelar"), ajustes) { cerrar() }
        BotonDIN(tr("Guardar"), ajustes) {
          guardando = true
          let d = Int(descargaKB.trimmingCharacters(in: .whitespaces)) ?? 0
          let u = Int(subidaKB.trimmingCharacters(in: .whitespaces)) ?? 0
          Task {
            let ok = await gestor.guardarLimitesGlobales(maxDescargaBTKB: d, maxSubidaBTKB: u)
            guardando = false
            if ok { cerrar() }
          }
        }.disabled(guardando)
      }
    }
    .padding(14)
    .frame(width: 280)
    .background(Color(nsColor: Colores(grafito: grafito).fondo))
    .environment(\.colorScheme, .dark)
    .onAppear {
      if let srv = gestor.configServidor {
        descargaKB = String(srv.maxDescargaBTKB)
        subidaKB = String(srv.maxSubidaBTKB)
      }
    }
  }
}

private struct EditorSeedingTarea: View {
  let tarea: TareaDescargaNAS
  @ObservedObject var gestor: GestorSynology
  let ajustes: AjustesApp
  let grafito: Bool
  let cerrar: () -> Void

  @State private var cargando = true
  @State private var ratio = "100"
  @State private var minutos = "-1"
  @State private var subidaKB = ""
  @State private var incluyeSubida = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(tr("Límites de seeding")).font(.interfaz(13, ajustes, peso: .semibold))
      if cargando {
        ProgressView().controlSize(.small).padding(.vertical, 8)
      } else {
        HStack {
          Text(tr("Ratio objetivo (%):")).frame(width: 145, alignment: .trailing)
          TextField("100", text: $ratio).textFieldStyle(.roundedBorder).frame(width: 85)
        }
        HStack {
          Text(tr("Tiempo (min, -1 sin límite):")).frame(width: 145, alignment: .trailing)
          TextField("-1", text: $minutos).textFieldStyle(.roundedBorder).frame(width: 85)
        }
        if incluyeSubida {
          HStack {
            Text(tr("Máx. subida (KB/s):")).frame(width: 145, alignment: .trailing)
            TextField("0", text: $subidaKB).textFieldStyle(.roundedBorder).frame(width: 85)
          }
        }
        HStack {
          Spacer()
          BotonDIN(tr("Cancelar"), ajustes) { cerrar() }
          BotonDIN(tr("Guardar"), ajustes) {
            let r = Int(ratio.trimmingCharacters(in: .whitespaces)) ?? 100
            let m = Int(minutos.trimmingCharacters(in: .whitespaces)) ?? -1
            let u = incluyeSubida ? (Int(subidaKB.trimmingCharacters(in: .whitespaces)) ?? 0) : nil
            Task {
              let ok = await gestor.guardarLimitesSeeding(
                para: tarea,
                limites: LimitesSeedingTarea(ratioPorcentaje: r, tiempoMinutos: m, maxSubidaKB: u))
              if ok { cerrar() }
            }
          }
        }
      }
    }
    .padding(14)
    .frame(width: 280)
    .background(Color(nsColor: Colores(grafito: grafito).fondo))
    .environment(\.colorScheme, .dark)
    .onAppear {
      Task {
        if let actual = await gestor.obtenerLimitesSeeding(para: tarea) {
          ratio = String(actual.ratioPorcentaje)
          minutos = String(actual.tiempoMinutos)
          if let u = actual.maxSubidaKB {
            incluyeSubida = true
            subidaKB = String(u)
          }
        }
        cargando = false
      }
    }
  }
}
