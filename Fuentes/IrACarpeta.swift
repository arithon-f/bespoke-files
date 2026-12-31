// SPDX-License-Identifier: MIT
import AppKit
import Darwin
import SwiftUI

enum RutasRecientes {
  static let llave = "rutas.recientes.v1"
  static let maximo = 10

  /// Tal como se guardaron, sin tocar el disco: una puede estar en un NAS que no responde.
  static func leer(_ defaults: UserDefaults = .standard) -> [String] {
    defaults.stringArray(forKey: llave) ?? []
  }

  /// Entrega en el hilo principal las que todavía existen.
  static func existentes(_ rutas: [String], alListo: @escaping ([String]) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
      let vigentes = rutas.filter { FileManager.default.fileExists(atPath: $0) }
      DispatchQueue.main.async { alListo(vigentes) }
    }
  }

  static func registrar(_ ruta: String, defaults: UserDefaults = .standard) {
    let limpia = URL(fileURLWithPath: ruta).standardizedFileURL.path
    guard !limpia.isEmpty else { return }
    var lista = (defaults.stringArray(forKey: llave) ?? []).filter { $0 != limpia }
    lista.insert(limpia, at: 0)
    if lista.count > maximo { lista = Array(lista.prefix(maximo)) }
    defaults.set(lista, forKey: llave)
  }
}

enum AutocompletarRuta {
  /// Limpia comillas, barras de escape de Terminal (\ ) y URLs file:// pegadas en el campo.
  static func normalizar(_ texto: String) -> String {
    var s = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    // Un nombre puede terminar en espacio: si la ruta existe tal cual, se respeta.
    if s != texto, FileManager.default.fileExists(atPath: (texto as NSString).expandingTildeInPath) {
      return texto
    }
    if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")),
      s.count >= 2
    {
      s = String(s.dropFirst().dropLast())
    }
    if s.lowercased().hasPrefix("file://"), let u = URL(string: s), u.isFileURL {
      return u.path
    }
    if s.contains("\\ "), !FileManager.default.fileExists(atPath: (s as NSString).expandingTildeInPath) {
      let desescapada = s.replacingOccurrences(of: "\\ ", with: " ")
      if FileManager.default.fileExists(atPath: (desescapada as NSString).expandingTildeInPath) {
        return desescapada
      }
    }
    return s
  }

  static func sugerencias(para texto: String, base: URL, limite: Int = 10) -> [String] {
    let limpio = normalizar(texto)
    guard !limpio.isEmpty, !limpio.lowercased().hasPrefix("smb://") else { return [] }
    let usaTilde = limpio.hasPrefix("~")
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let expandida = (limpio as NSString).expandingTildeInPath
    let absoluta: String
    if expandida.hasPrefix("/") {
      absoluta = expandida
    } else {
      absoluta = base.appendingPathComponent(expandida).standardizedFileURL.path
    }

    let carpeta: String
    let prefijo: String
    if absoluta.hasSuffix("/") {
      carpeta = absoluta
      prefijo = ""
    } else {
      carpeta = (absoluta as NSString).deletingLastPathComponent
      prefijo = (absoluta as NSString).lastPathComponent
    }
    let dirURL = URL(fileURLWithPath: carpeta.isEmpty ? "/" : carpeta, isDirectory: true)
    let mostrarOcultos = prefijo.hasPrefix(".")
    guard
      let hijos = try? FileManager.default.contentsOfDirectory(
        at: dirURL, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
        options: mostrarOcultos ? [] : .skipsHiddenFiles)
    else { return [] }

    let coincidencias: [(url: URL, nombre: String, esDir: Bool)] = hijos.compactMap { u in
      let nombre = u.lastPathComponent
      guard
        prefijo.isEmpty
          || nombre.localizedStandardRange(of: prefijo)?.lowerBound == nombre.startIndex
      else { return nil }
      let rv = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
      let esDir = rv?.isDirectory == true && rv?.isPackage != true
      return (u, nombre, esDir)
    }.sorted { a, b in
      if a.esDir != b.esDir { return a.esDir }
      return a.nombre.localizedStandardCompare(b.nombre) == .orderedAscending
    }

    return coincidencias.prefix(limite).map { item in
      var ruta = item.url.path
      if item.esDir && !ruta.hasSuffix("/") { ruta += "/" }
      if usaTilde && ruta.hasPrefix(home) {
        ruta = "~" + ruta.dropFirst(home.count)
      }
      return ruta
    }
  }

  static func existeRuta(_ texto: String, base: URL) -> Bool {
    let limpio = normalizar(texto)
    guard !limpio.isEmpty, !limpio.lowercased().hasPrefix("smb://") else { return false }
    let expandida = (limpio as NSString).expandingTildeInPath
    let ruta =
      expandida.hasPrefix("/")
      ? expandida : base.appendingPathComponent(expandida).standardizedFileURL.path
    var st = stat()
    return lstat(ruta, &st) == 0
  }
}

private final class BuscadorRutas {
  private let cola = DispatchQueue(label: "com.arithon.archivos.rutas", qos: .userInitiated)
  private var retraso: DispatchWorkItem?
  private var generacion = 0

  func buscar(
    texto: String, base: URL, inmediato: Bool = false, alListo: @escaping ([String], Bool) -> Void
  ) {
    retraso?.cancel()
    generacion &+= 1
    let gen = generacion
    let tarea = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.cola.async {
        let res = AutocompletarRuta.sugerencias(para: texto, base: base)
        let existe = AutocompletarRuta.existeRuta(texto, base: base)
        DispatchQueue.main.async {
          guard self.generacion == gen else { return }
          alListo(res, existe)
        }
      }
    }
    retraso = tarea
    if inmediato {
      tarea.perform()
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: tarea)
    }
  }

  func cancelar() {
    retraso?.cancel()
    retraso = nil
    generacion &+= 1
  }
}

final class VentanaIrRuta: NSPanel {
  override func cancelOperation(_ sender: Any?) { close() }
}

final class GestorIrRuta: NSObject, NSWindowDelegate {
  static let compartido = GestorIrRuta()
  private var ventana: NSWindow?

  func abrir(navegador: Navegador) {
    ventana?.close()
    let inicial = navegador.url.path.hasSuffix("/") ? navegador.url.path : navegador.url.path + "/"
    let w = VentanaIrRuta(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 290),
      styleMask: [.titled, .closable, .fullSizeContentView],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.isMovableByWindowBackground = true
    for boton in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      w.standardWindowButton(boton)?.isHidden = true
    }
    w.backgroundColor = Colores(grafito: navegador.grafito).fondo
    w.contentView = NSHostingView(
      rootView: VistaIrRuta(
        inicial: inicial, base: navegador.url, grafito: navegador.grafito, ajustes: navegador.ajustes,
        recientes: RutasRecientes.leer(navegador.prefs.valores).filter { $0 != navegador.url.path },
        cerrar: { [weak w] in w?.close() },
        navegar: { [weak w, weak navegador] texto in
          w?.close()
          navegador?.abrirRutaDirecta(texto)
        }))
    w.delegate = self
    if let origen = navegador.ventana ?? NSApp.keyWindow {
      var x = origen.frame.midX - w.frame.width / 2
      var y = origen.frame.maxY - w.frame.height - 90
      if let visible = (origen.screen ?? NSScreen.main)?.visibleFrame {
        x = max(visible.minX + 8, min(visible.maxX - w.frame.width - 8, x))
        y = max(visible.minY + 8, min(visible.maxY - w.frame.height - 8, y))
      }
      w.setFrameOrigin(NSPoint(x: x, y: y))
    } else {
      w.center()
    }
    ventana = w
    w.makeKeyAndOrderFront(nil)
  }

  func cerrar() {
    ventana?.close()
    ventana = nil
  }

  func windowWillClose(_ notification: Notification) { ventana = nil }
  // Como el ⇧⌘G de Finder: al hacer clic fuera, el panel se cierra.
  func windowDidResignKey(_ notification: Notification) {
    (notification.object as? NSWindow)?.close()
  }
}

struct VistaIrRuta: View {
  let base: URL
  let grafito: Bool
  var ajustes = AjustesApp()
  @State private var recientes: [String]
  let cerrar: () -> Void
  let navegar: (String) -> Void
  @State private var texto: String
  @State private var sugerencias = [String]()
  @State private var indice = 0
  @State private var usoFlechas = false
  /// Texto para el que se calcularon las sugerencias: Retorno no usa las de un texto anterior.
  @State private var consulta = ""
  @State private var consultaExiste = false
  @State private var buscador = BuscadorRutas()
  @FocusState private var enfocado: Bool

  init(
    inicial: String, base: URL, grafito: Bool, ajustes: AjustesApp = AjustesApp(),
    recientes: [String] = [], cerrar: @escaping () -> Void, navegar: @escaping (String) -> Void
  ) {
    self.ajustes = ajustes
    self.base = base
    self.grafito = grafito
    self.cerrar = cerrar
    self.navegar = navegar
    _texto = State(initialValue: inicial)
    _recientes = State(initialValue: recientes)
  }

  var colores: Colores { Colores(grafito: grafito, acentoPersonalizado: ajustes.colorAcento) }
  var acento: Color { Color(nsColor: colores.acento) }
  var segundo: Color { Color(nsColor: colores.secundario) }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "folder").foregroundStyle(acento)
        TextField(tr("Ir a la carpeta…"), text: $texto)
          .textFieldStyle(.plain)
          .font(.archivo(14, ajustes))
          .focused($enfocado)
          .onSubmit {
            let lista =
              texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recientes.isEmpty
              ? recientes : sugerencias
            if lista.indices.contains(indice)
              && (usoFlechas || texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || (consulta == texto && !consultaExiste))
            {
              navegar(lista[indice])
            } else {
              navegar(texto)
            }
          }
          .onKeyPress(.tab) {
            let lista =
              texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recientes.isEmpty
              ? recientes : sugerencias
            guard lista.indices.contains(indice) else { return .ignored }
            texto = lista[indice]
            usoFlechas = false
            actualizar(inmediato: true)
            return .handled
          }
          .onKeyPress(.downArrow) {
            let lista =
              texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recientes.isEmpty
              ? recientes : sugerencias
            if !lista.isEmpty {
              indice = (indice + 1) % lista.count
              usoFlechas = true
            }
            return .handled
          }
          .onKeyPress(.upArrow) {
            let lista =
              texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recientes.isEmpty
              ? recientes : sugerencias
            if !lista.isEmpty {
              indice = (indice - 1 + lista.count) % lista.count
              usoFlechas = true
            }
            return .handled
          }
          .onKeyPress(.escape) {
            cerrar()
            return .handled
          }
      }
      .padding(.horizontal, 14).padding(.vertical, 12)
      .background(.white.opacity(0.06))

      Divider()
      let mostrandoRecientes =
        texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recientes.isEmpty
      let lista = mostrandoRecientes ? recientes : sugerencias
      if lista.isEmpty {
        HStack {
          Text(tr("Escribe una ruta local o smb://servidor/recurso"))
            .font(.archivo(12, ajustes)).foregroundStyle(segundo)
          Spacer()
        }.padding(14)
        Spacer()
      } else {
        ScrollViewReader { lector in
          ScrollView {
            VStack(alignment: .leading, spacing: 2) {
              if mostrandoRecientes {
                Text(tr("Recientes")).font(.archivo(11, ajustes, peso: .semibold))
                  .foregroundStyle(segundo).padding(.horizontal, 10).padding(.top, 2)
                  .padding(.bottom, 3)
              }
              ForEach(Array(lista.enumerated()), id: \.element) { i, s in
                Button(action: { navegar(s) }) {
                  HStack(spacing: 8) {
                    Image(systemName: mostrandoRecientes ? "clock" : (s.hasSuffix("/") ? "folder" : "doc"))
                      .font(.system(size: 12))
                      .foregroundStyle(i == indice ? .white : segundo)
                    Text(s).font(.archivo(12.5, ajustes)).lineLimit(1).truncationMode(.head)
                    Spacer()
                  }
                  .padding(.horizontal, 10).padding(.vertical, 6)
                  .background(
                    i == indice ? acento.opacity(0.28) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain)
              }
            }.padding(8)
          }
          .onChange(of: indice) { _, nuevo in
            if lista.indices.contains(nuevo) {
              lector.scrollTo(lista[nuevo])
            }
          }
        }
      }
    }
    .frame(width: 520, height: 290)
    .background(Color(nsColor: colores.fondo))
    .ignoresSafeArea()
    .foregroundStyle(Color(0xf1f2f6))
    .tint(acento)
    .environment(\.colorScheme, .dark)
    .onAppear {
      enfocado = true
      RutasRecientes.existentes(recientes) { vigentes in
        let elegida = usoFlechas && recientes.indices.contains(indice) ? recientes[indice] : nil
        recientes = vigentes
        if texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          indice = elegida.flatMap { vigentes.firstIndex(of: $0) } ?? 0
        }
      }
      actualizar(inmediato: true)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
        let ventana = NSApp.keyWindow ?? NSApp.windows.first { $0 is VentanaIrRuta }
        if let editor = ventana?.firstResponder as? NSTextView {
          editor.selectAll(nil)
          // Lo que importa de la ruta es el final: se deja a la vista sin perder la selección.
          editor.scrollRangeToVisible(NSRange(location: (editor.string as NSString).length, length: 0))
        } else {
          NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
      }
    }
    .onDisappear { buscador.cancelar() }
    .onChange(of: texto) { _, _ in
      usoFlechas = false
      actualizar()
    }
  }

  private func actualizar(inmediato: Bool = false) {
    let pedido = texto
    buscador.buscar(texto: pedido, base: base, inmediato: inmediato) { nuevas, existe in
      consulta = pedido
      consultaExiste = existe
      sugerencias = nuevas
      indice = 0
    }
  }
}
