// SPDX-License-Identifier: MIT
import AppKit

enum Nube {
  static func driveID(_ url: URL) -> String? {
    let attr = "com.google.drivefs.item-id#S"
    let sz = getxattr(url.path, attr, nil, 0, 0, XATTR_NOFOLLOW)
    guard sz > 0, sz < 256 else { return nil }
    var buf = [UInt8](repeating: 0, count: sz)
    guard getxattr(url.path, attr, &buf, sz, 0, XATTR_NOFOLLOW) == sz,
      let id = String(bytes: buf, encoding: .utf8),
      !id.isEmpty,
      id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
    else { return nil }
    return id
  }

  static func enlaceDrive(_ url: URL) -> URL? {
    guard let id = driveID(url) else { return nil }
    return URL(string: "https://drive.google.com/open?id=\(id)")
  }

  static func esDeDrive(_ url: URL) -> Bool {
    url.path.contains("/Library/CloudStorage/GoogleDrive-")
  }

  static func esEnNube(_ url: URL) -> Bool {
    esDeDrive(url) || url.path.contains("/Library/Mobile Documents/com~apple~CloudDocs")
  }

  /// Raíz de la cuenta de nube que contiene la ruta: iCloud Drive o una cuenta de CloudStorage.
  static func raiz(de url: URL) -> String? {
    let p = url.path
    if let r = p.range(of: "/Library/Mobile Documents/com~apple~CloudDocs"),
      r.upperBound == p.endIndex || p[r.upperBound] == "/"
    { return String(p[..<r.upperBound]) }
    guard let r = p.range(of: "/Library/CloudStorage/") else { return nil }
    let cuenta = p[r.upperBound...].prefix { $0 != "/" }
    return cuenta.isEmpty ? nil : String(p[..<cuenta.endIndex])
  }

  /// Mover de `origen` a `destino` lo sacaría de su cuenta de nube, aunque el disco sea el mismo.
  static func saleDeLaNube(_ origen: URL, hacia destino: URL) -> Bool {
    guard let r = raiz(de: origen) else { return false }
    return raiz(de: destino) != r
  }

  /// Hasta `restaurarDescargas`, lo que se lea en este hilo no trae nada de la nube: lo que no está en
  /// el Mac falla con EDEADLK. Devuelve la política anterior.
  static func impedirDescargas() -> Int32 {
    let previa = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
    setiopolicy_np(
      IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
      IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    return previa
  }
  static func restaurarDescargas(_ previa: Int32) {
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previa)
  }

  static func descargar(_ urls: [URL], navegador: Navegador) {
    DispatchQueue.global(qos: .userInitiated).async { [weak navegador] in
      var errores = [String]()
      for u in urls {
        do {
          try FileManager.default.startDownloadingUbiquitousItem(at: u)
        } catch {
          errores.append(u.lastPathComponent + " · " + error.localizedDescription)
        }
      }
      DispatchQueue.main.async { [weak navegador] in
        navegador?.cargar()
        if !errores.isEmpty { avisar(Operaciones.textoErrores(errores)) }
      }
    }
  }

  static func quitarDescarga(_ urls: [URL], navegador: Navegador) {
    DispatchQueue.global(qos: .userInitiated).async { [weak navegador] in
      var errores = [String]()
      for u in urls {
        do {
          try FileManager.default.evictUbiquitousItem(at: u)
        } catch {
          errores.append(u.lastPathComponent + " · " + error.localizedDescription)
        }
      }
      DispatchQueue.main.async { [weak navegador] in
        navegador?.cargar()
        if !errores.isEmpty { avisar(Operaciones.textoErrores(errores)) }
      }
    }
  }

  private static func escaparAppleScript(_ s: String) -> String {
    var partes = [String]()
    var actual = ""
    for scalar in s.unicodeScalars {
      switch scalar {
      case "\\": actual.append("\\\\")
      case "\"": actual.append("\\\"")
      case "\r":
        if !actual.isEmpty {
          partes.append("\"\(actual)\"")
          actual = ""
        }
        partes.append("return")
      case "\n":
        if !actual.isEmpty {
          partes.append("\"\(actual)\"")
          actual = ""
        }
        partes.append("linefeed")
      default:
        actual.unicodeScalars.append(scalar)
      }
    }
    if !actual.isEmpty || partes.isEmpty { partes.append("\"\(actual)\"") }
    return "(" + partes.joined(separator: " & ") + ")"
  }

  /// Las carpetas se abren con Finder por su nombre: `open -R` le preguntaría al visor predeterminado,
  /// que con el modo permanente es esta app.
  static func argumentosFinder(_ rutas: [String]) -> [String] {
    var vistas = Set<String>()
    let carpetas = rutas.map { ($0 as NSString).deletingLastPathComponent }
    return ["-a", "Finder"] + carpetas.filter { vistas.insert($0).inserted }
  }

  static func mostrarEnFinder(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    // Finder puede tardar en responder: el plazo vuelve a contar cuando termina.
    Integracion.compartida.ignorarHasta = Date().addingTimeInterval(15)
    if let finder = NSRunningApplication.runningApplications(
      withBundleIdentifier: "com.apple.finder"
    ).first {
      NSApp.yieldActivation(to: finder)
    }
    let rutas = urls.map { $0.path }
    Integracion.colaScripts.async {
      let lista = rutas.map { "POSIX file \(escaparAppleScript($0))" }.joined(separator: ", ")
      let objetivo = rutas.count == 1 ? lista : "{\(lista)}"
      let hecho = Integracion.ejecutarScript(
        """
        tell application "Finder"
          reveal \(objetivo)
          activate
        end tell
        """)
      if hecho == nil {
        // Respaldo si falta permiso de Automatización de Finder.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = argumentosFinder(rutas)
        try? p.run()
      }
      DispatchQueue.main.async {
        Integracion.compartida.ignorarHasta = Date().addingTimeInterval(3)
      }
    }
  }
}
