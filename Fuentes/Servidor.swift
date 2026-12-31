// SPDX-License-Identifier: MIT
import AppKit
import ApplicationServices
import NetFS

/// Volumen de una carpeta que no está en el disco de inicio. Se reconoce por su servidor o su UUID, no por
/// la ruta: puede volver a montarse en otra, y en la misma puede aparecer otro volumen.
struct Montaje: Codable, Equatable {
  var ruta: String
  /// Dirección para volver a montar un recurso de red.
  var recurso: URL?
  var uuid: String?

  func mismo(_ otro: Montaje) -> Bool {
    if let a = recurso, let b = otro.recurso {
      // El mismo servidor puede figurar por nombre, por .local o por IP según quién lo montó.
      return a.path.lowercased() == b.path.lowercased()
        && (a.host?.lowercased() == b.host?.lowercased() || ruta == otro.ruta)
    }
    if let uuid, let otroID = otro.uuid { return uuid == otroID }
    return ruta == otro.ruta
  }

  /// Puntos de montaje que conoce el sistema, sin consultar a los volúmenes: un servidor que no responde
  /// no la detiene.
  static func tabla() -> [(ruta: String, local: Bool)] {
    let n = getfsstat(nil, 0, MNT_NOWAIT)
    guard n > 0 else { return [] }
    var fs = Array(repeating: statfs(), count: Int(n) + 8)
    let leidos = getfsstat(&fs, Int32(fs.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
    return fs.prefix(Int(max(0, leidos))).map { f in
      let ruta = withUnsafeBytes(of: f.f_mntonname) {
        String(cString: $0.bindMemory(to: CChar.self).baseAddress!)
      }
      return (ruta.precomposedStringWithCanonicalMapping, f.f_flags & UInt32(MNT_LOCAL) != 0)
    }
  }
  static func punto(de u: URL) -> String {
    let r = u.clave.lowercased()
    return tabla().map(\.ruta).filter { $0 == "/" || r == $0.lowercased() || r.hasPrefix($0.lowercased() + "/") }
      .max { $0.count < $1.count } ?? "/"
  }
  /// Una ruta de /Volumes sin ningún volumen montado: a lo más es una carpeta del disco de inicio.
  static func ausente(_ u: URL) -> Bool {
    guard let raiz = raizEnVolumes(u), punto(de: u) == "/" else { return false }
    var st = stat()
    return lstat(raiz, &st) != 0 || st.st_mode & S_IFMT != S_IFLNK
  }
  static func raizEnVolumes(_ u: URL) -> String? {
    let partes = u.clave.split(separator: "/")
    guard partes.count >= 2, partes[0] == "Volumes" else { return nil }
    return "/Volumes/" + partes[1]
  }
  /// Consulta al volumen: solo fuera del hilo principal. nil en el disco de inicio.
  static func leer(en u: URL) -> Montaje? {
    let p = punto(de: u)
    guard p != "/" else { return nil }
    let v = try? URL(fileURLWithPath: p, isDirectory: true)
      .resourceValues(forKeys: [.volumeURLForRemountingKey, .volumeUUIDStringKey])
    return Montaje(ruta: p, recurso: v?.volumeURLForRemounting, uuid: v?.volumeUUIDString)
  }
  /// Dónde está montado ahora este mismo volumen.
  func rutaActual() -> String? {
    Self.tabla().map(\.ruta).first {
      $0 != "/" && !$0.hasPrefix("/System/") && !$0.hasPrefix("/private/")
        && Self.leer(en: URL(fileURLWithPath: $0, isDirectory: true)).map(mismo) == true
    }
  }
}

enum Servidor {
  /// Qué pasó al montar un recurso y qué hacer, a partir del código de NetFS.
  static func mensaje(_ estado: Int32, _ destino: URL) -> String {
    let servidor = destino.host ?? destino.absoluteString
    switch estado {
    case EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ENETDOWN, ETIMEDOUT, ECONNREFUSED:
      return tr(
        "«%@» no responde. Revisa que el servidor esté encendido y que este Mac esté conectado a su red.",
        servidor)
    case ENOENT, ENODEV, Int32(ENETFSNOSHARESAVAIL):
      return tr(
        "«%@» no tiene un recurso compartido llamado «%@». Revisa el nombre y vuelve a intentarlo.",
        servidor, destino.lastPathComponent)
    case EAUTH, EACCES, EPERM, Int32(ENETFSPWDNEEDSCHANGE), Int32(ENETFSPWDPOLICY),
      Int32(ENETFSACCOUNTRESTRICTED):
      return tr(
        "«%@» no aceptó el usuario o la contraseña, o tu cuenta no tiene acceso a este recurso.", servidor)
    default:
      return tr("No se pudo conectar con «%@» (error %@).", servidor, String(estado))
    }
  }
  static func atributo(_ e:AXUIElement,_ nombre:String)->CFTypeRef?{
    var valor:CFTypeRef?
    guard AXUIElementCopyAttributeValue(e,nombre as CFString,&valor) == .success else{return nil}
    return valor
  }
  static func hijos(_ e:AXUIElement)->[AXUIElement]{
    atributo(e,kAXChildrenAttribute) as? [AXUIElement] ?? []
  }

  // Buscar el comando de Finder, sin enviar pulsaciones globales. ⇧⌘K abriría Red.
  static func comando(_ finder:NSRunningApplication)->AXUIElement?{
    guard AXIsProcessTrusted(),finder.bundleIdentifier=="com.apple.finder" else{return nil}
    let app=AXUIElementCreateApplication(finder.processIdentifier)
    AXUIElementSetMessagingTimeout(app,1)
    guard let barra=atributo(app,kAXMenuBarAttribute),CFGetTypeID(barra)==AXUIElementGetTypeID() else{return nil}
    let menus=hijos(barra as! AXUIElement)
    for grupo in menus where ["Go","Ir"].contains(atributo(grupo,kAXTitleAttribute) as? String ?? ""){
      for menu in hijos(grupo){
        for item in hijos(menu){
          let titulo=(atributo(item,kAXTitleAttribute) as? String ?? "").lowercased()
          let tecla=atributo(item,kAXMenuItemCmdCharAttribute) as? String
          let mod=atributo(item,kAXMenuItemCmdModifiersAttribute) as? NSNumber
          if (titulo.hasPrefix("connect to server") || titulo.hasPrefix("conectarse al servidor") || titulo.hasPrefix("conectar al servidor") || titulo.hasPrefix("conectar con el servidor") || titulo.hasPrefix("conectarse a un servidor")) || (tecla?.uppercased()=="K" && mod?.intValue==0) {
            return item
          }
        }
      }
    }
    return nil
  }
  static func abrir()->Bool{
    guard let finder=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first,
      let item=comando(finder), (atributo(item,kAXEnabledAttribute) as? Bool)==true else{return false}
    NSApp.yieldActivation(to: finder)
    finder.activate(options:[])
    return AXUIElementPerformAction(item,kAXPressAction as CFString) == .success
  }
}

extension Navegador {
  func conectar(){
    // Dejar que termine el seguimiento del menú antes de cambiar la aplicación activa.
    DispatchQueue.main.async { [weak self] in
      guard let self, !Servidor.abrir() else{return}
      NSApp.activate(ignoringOtherApps:true)
      let permiso = !AXIsProcessTrusted()
      let alerta = NSAlert()
      alerta.messageText=tr("Conectar al servidor")
      alerta.informativeText=permiso ? tr("Para usar la ventana de Finder, permite el acceso de Bespoke Files en Accesibilidad. También puedes conectarte directamente por SMB.") : tr("No se pudo abrir la ventana de Finder. Puedes conectarte directamente por SMB.")
      let campo=NSTextField(string:"smb://")
      campo.frame=NSRect(x:0,y:0,width:360,height:26)
      alerta.accessoryView=campo
      alerta.window.initialFirstResponder=campo
      alerta.addButton(withTitle:tr("Conectar"))
      alerta.addButton(withTitle:tr("Cancelar"))
      if permiso {alerta.addButton(withTitle:tr("Abrir Accesibilidad…"))}
      let respuesta=alerta.runModal()
      if respuesta == .alertFirstButtonReturn {self.montar(campo.stringValue)}
      if respuesta == .alertThirdButtonReturn, permiso, let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"){
        NSWorkspace.shared.open(url)
      }
    }
  }
}
