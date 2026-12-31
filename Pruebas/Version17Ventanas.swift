// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

extension Pruebas {
  static func probarVersion17Ventanas() throws {
    let base = raiz.appendingPathComponent("PruebaV17Ventanas", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let suiteV17 = suite + ".v17ventanas"
    let valores = UserDefaults(suiteName: suiteV17)!
    defer { valores.removePersistentDomain(forName: suiteV17) }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let nav = Navegador(base, prefs: Preferencias(valores), portapapeles: pb)
    nav.entrar()
    esperar(nav)
    let avisarAntes = alAvisar, extensionAntes = alPreguntarExtension
    let papelerasAntes = Papelera.raicesFijas
    defer {
      alAvisar = avisarAntes
      alPreguntarExtension = extensionAntes
      Papelera.raicesFijas = papelerasAntes
    }
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    var preguntas = [(String, String)]()
    var respuesta: Bool? = true
    alPreguntarExtension = { preguntas.append(($0, $1)); return respuesta }

    var fallos = 0
    func comprobar(_ ok: Bool, _ texto: String) {
      if !ok { fallos += 1 }
      print((ok ? "OK · " : "FALLÓ · ") + texto)
    }
    func girar(_ segundos: Double, _ listo: () -> Bool = { false }) {
      let fin = Date().addingTimeInterval(segundos)
      while !listo() && Date() < fin { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func carpeta(_ nombre: String) throws -> URL {
      let u = base.appendingPathComponent(nombre, isDirectory: true)
      try fm.createDirectory(at: u, withIntermediateDirectories: true)
      return u
    }
    func archivo(_ dir: URL, _ nombre: String, _ texto: String = "x") throws -> URL {
      let u = dir.appendingPathComponent(nombre)
      try Data(texto.utf8).write(to: u)
      return u
    }
    func modelo(_ urls: [URL], _ n: Navegador? = nil) -> ModeloInfo {
      let m = ModeloInfo(urls, navegador: n ?? nav)
      m.recargar()
      girar(4) { !m.tamanoTexto.isEmpty }
      girar(0.1)
      return m
    }
    func nombres(_ dir: URL) -> [String] {
      ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }
    func modo(_ u: URL) -> String {
      var s = stat()
      stat(u.path, &s)
      return String(s.st_mode & 0o777, radix: 8)
    }
    func bloqueado(_ u: URL) -> Bool {
      (try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable)
        == true
    }
    func ventana(_ u: URL) -> (NSWindow, ModeloInfo)? {
      GestorInfo.compartido.abrir([u], navegador: nav)
      guard let w = GestorInfo.compartido.ventanaAbierta(para: u),
        let m = (w.contentView as? NSHostingView<VistaInfo>)?.rootView.m
      else { return nil }
      girar(4) { !m.tamanoTexto.isEmpty }
      girar(0.3)
      return (w, m)
    }
    func campoNombre(_ v: NSView) -> NSTextField? {
      if let c = v as? NSTextField, c.isEditable { return c }
      for h in v.subviews { if let c = campoNombre(h) { return c } }
      return nil
    }

    // V1. Abrir y cerrar Información no cambia un nombre con espacios al principio o al final.
    let v1 = try carpeta("V1")
    let conEspacio = try archivo(v1, " informe.txt")
    if let (w, _) = ventana(conEspacio) { w.close() }
    girar(0.5)
    comprobar(
      nombres(v1) == [" informe.txt"] && nav.historial.isEmpty,
      "V1 · Abrir y cerrar Información conserva los espacios del nombre · \(nombres(v1))")

    // V2. El primer Escape en el nombre descarta lo escrito; el segundo cierra.
    let v2 = try carpeta("V2")
    let esc = try archivo(v2, "esc.txt")
    if let (w, m) = ventana(esc), let campo = campoNombre(w.contentView!) {
      func escape() {
        let e = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: w.windowNumber, context: nil, characters: "\u{1b}",
          charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        if let r = w.firstResponder, r !== w { r.keyDown(with: e) } else { w.cancelOperation(nil) }
        girar(0.4)
      }
      w.makeFirstResponder(campo)
      let editor = w.firstResponder as? NSTextView
      editor?.selectAll(nil)
      editor?.insertText("nombre a medias", replacementRange: editor!.selectedRange())
      girar(0.2)
      let escrito = m.nombreEditado
      escape()
      let sigue = GestorInfo.compartido.ventanaAbierta(para: esc) != nil
      let repuesto = m.nombreEditado
      let enCampo = campoNombre(w.contentView!)?.stringValue ?? "-"
      escape()
      let cerrada = GestorInfo.compartido.ventanaAbierta(para: esc) == nil
      if !cerrada { w.close() }
      girar(0.4)
      comprobar(
        escrito == "nombre a medias" && sigue && repuesto == "esc.txt" && enCampo == "esc.txt"
          && cerrada && nombres(v2) == ["esc.txt"],
        "V2 · Escape descarta el nombre a medias y solo el segundo cierra · \(escrito) \(sigue) \(repuesto) \(enCampo) \(cerrada) \(nombres(v2))")
    } else { comprobar(false, "V2 · La ventana de Información tiene un campo de nombre") }

    // V3. Los permisos de un enlace no se escriben en su destino.
    let v3 = try carpeta("V3")
    let privado = try archivo(v3, "privado.txt")
    chmod(privado.path, 0o600)
    let enlace = v3.appendingPathComponent("enlace")
    try fm.createSymbolicLink(at: enlace, withDestinationURL: privado)
    let m3 = modelo([enlace])
    m3.definirPrivilegio(nivel: .otros, valor: .sinAcceso)
    girar(0.4)
    m3.restaurarIcono()
    comprobar(
      modo(privado) == "600" && !m3.puedeCambiarPermisos,
      "V3 · Un enlace no ofrece permisos y su destino sigue en 600 · \(modo(privado))")

    // V4. La suma SHA-256 no retiene en memoria lo que ya leyó.
    let grande = v3.appendingPathComponent("grande.bin")
    fm.createFile(atPath: grande.path, contents: nil)
    truncate(grande.path, 400 << 20)
    func huella() -> UInt64 {
      var info = task_vm_info_data_t()
      var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
      let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
        }
      }
      return r == KERN_SUCCESS ? info.phys_footprint : 0
    }
    let antes = huella()
    var maximo = antes
    var vueltas = 0
    let suma = ModeloInfo.calcularSHA256(grande, cancelado: {
      vueltas += 1
      if vueltas % 16 == 0 { maximo = max(maximo, huella()) }
      return false
    })
    comprobar(
      suma?.count == 64 && maximo - antes < 60 << 20,
      "V4 · SHA-256 de 400 MB usa memoria constante · \((maximo - antes) >> 20) MB")
    try fm.removeItem(at: grande)

    // V5. Información lee del disco, no de los valores que la URL trae guardados.
    let v5 = try carpeta("V5")
    let crece = try archivo(v5, "crece.log", "abc")
    _ = try crece.resourceValues(forKeys: [.fileSizeKey])
    let h5 = try FileHandle(forWritingTo: crece)
    try h5.seekToEnd()
    try h5.write(contentsOf: Data(repeating: 65, count: 1000))
    let m5 = modelo([crece])
    let primera = m5.tamanoCorto
    try h5.write(contentsOf: Data(repeating: 65, count: 4000))
    try h5.close()
    m5.recargar()
    girar(0.5)
    comprobar(
      primera == legible(1003) && m5.tamanoCorto == legible(5003),
      "V5 · El tamaño es el del disco al abrir y al volver a pedirlo · \(primera) \(m5.tamanoCorto)")

    // V6. Una ventana abierta no escribe en otro archivo que ocupó la misma ruta.
    let v6 = try carpeta("V6")
    let foto1 = try archivo(v6, "foto1.jpg", "A")
    let foto2 = v6.appendingPathComponent("foto2.jpg")
    let m6 = modelo([foto1])
    try fm.moveItem(at: foto1, to: foto2)
    _ = try archivo(v6, "foto1.jpg", "B")
    let conIcono = NSWorkspace.shared.setIcon(NSImage(named: NSImage.cautionName), forFile: foto1.path)
    let modoB = modo(foto1)
    m6.comentario = "para A"
    m6.guardarComentarioSiCambio()
    let avisoIdentidad = m6.aviso
    m6.definirPrivilegio(nivel: .otros, valor: .sinAcceso)
    m6.definirOcultarExtension(true)
    m6.definirBloqueado(true)
    m6.restaurarIcono()
    m6.nombreEditado = "otra.jpg"
    m6.aplicarNombreSiCambio()
    girar(0.6)
    let ocultaB = try URL(fileURLWithPath: foto1.path).resourceValues(forKeys: [.hasHiddenExtensionKey])
      .hasHiddenExtension
    let iconoB = getxattr(foto1.path, "com.apple.FinderInfo", nil, 0, 0, XATTR_NOFOLLOW) > 0
    comprobar(
      ModeloInfo.leerComentario(foto1).isEmpty && ModeloInfo.leerComentario(foto2).isEmpty
        && modo(foto1) == modoB && ocultaB != true && !bloqueado(foto1) && conIcono && iconoB
        && nombres(v6) == ["foto1.jpg", "foto2.jpg"] && avisoIdentidad != nil,
      "V6 · Ningún cambio cae en el archivo que ocupó la ruta · \(nombres(v6)) \(modo(foto1)) bloqueado \(bloqueado(foto1)) aviso \(avisoIdentidad ?? "-")")
    m6.recargar()
    girar(0.5)
    comprobar(
      m6.comentario.isEmpty && m6.nombreEditado == "foto1.jpg",
      "V6 · Al recargar, lo que se escribió para el otro archivo no pasa a este")
    m6.comentario = "para B"
    m6.guardarComentarioSiCambio()
    comprobar(
      ModeloInfo.leerComentario(foto1) == "para B" && m6.aviso == nil,
      "V6 · Tras recargar, la ventana vuelve a editar el archivo que muestra")
    if bloqueado(foto1) { chflags(foto1.path, 0) }

    // S-1. Otra app guardó reemplazando el archivo: al volver a la ventana se lee de nuevo y se puede editar.
    let s1 = try archivo(try carpeta("S1"), "Contrato.txt", "uno")
    if let (w, m) = ventana(s1) {
      let antes = m.tamanoCorto
      try Data(repeating: 65, count: 90_000).write(to: s1, options: .atomic)
      NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: w)
      girar(3) { m.tamanoCorto != antes }
      m.aviso = nil
      m.definirBloqueado(true)
      girar(1) { bloqueado(s1) }
      let bien = bloqueado(s1)
      chflags(s1.path, 0)
      comprobar(
        bien && m.tamanoCorto != antes && m.aviso == nil,
        "S-1 · Información sigue al documento que otra app guardó · \(antes) → \(m.tamanoCorto), \(m.aviso ?? "-")")
      w.close()
    }

    // V7. Otro control no descarta el comentario ni el nombre que se estaban escribiendo.
    let v7 = try carpeta("V7")
    let c7 = try archivo(v7, "c.txt")
    let m7 = modelo([c7])
    m7.comentario = "comentario largo"
    m7.nombreEditado = "nuevo.txt"
    m7.definirPrivilegio(nivel: .otros, valor: .sinAcceso)
    girar(0.6)
    let nuevo7 = v7.appendingPathComponent("nuevo.txt")
    comprobar(
      nombres(v7) == ["nuevo.txt"] && ModeloInfo.leerComentario(nuevo7) == "comentario largo"
        && m7.comentario == "comentario largo" && modo(nuevo7) == "640",
      "V7 · Cambiar un permiso guarda antes el comentario y el nombre · \(nombres(v7)) \(modo(nuevo7))")
    m7.comentario = "segundo"
    m7.recargar()
    girar(0.4)
    comprobar(m7.comentario == "segundo", "V7 · Recargar no pisa un comentario sin guardar")
    m7.nombreEditado = "bloqueado.txt"
    m7.definirBloqueado(true)
    girar(0.5)
    let bloq7 = v7.appendingPathComponent("bloqueado.txt")
    let quedo = bloqueado(bloq7)
    chflags(bloq7.path, 0)
    comprobar(
      quedo && ModeloInfo.leerComentario(bloq7) == "segundo",
      "V7 · Bloquear guarda antes el nombre y el comentario · \(nombres(v7))")
    if let (_, m) = ventana(bloq7) {
      m.comentario = "al salir"
      m.nombreEditado = "salida.txt"
      GestorInfo.compartido.cerrarTodas()
      let salida = v7.appendingPathComponent("salida.txt")
      comprobar(
        nombres(v7) == ["salida.txt"] && ModeloInfo.leerComentario(salida) == "al salir",
        "V7 · Salir de la app guarda lo pendiente antes de terminar · \(nombres(v7))")
    } else { comprobar(false, "V7 · La ventana de Información se abre") }

    // V8. Renombrar la carpeta que muestran las pestañas las lleva a su nombre nuevo.
    let v8 = try carpeta("V8/Carpeta")
    let sub8 = try carpeta("V8/Carpeta/Sub")
    let vecina = try carpeta("V8/Carpeta vecina")
    _ = try archivo(v8, "z.txt")
    let n8 = Navegador(v8, prefs: Preferencias(valores), portapapeles: pb)
    n8.entrar()
    esperar(n8)
    n8.ir(sub8)
    esperar(n8)
    n8.abrirPestana(vecina)
    esperar(n8)
    n8.abrirPestana(v8)
    esperar(n8)
    let m8 = modelo([v8], n8)
    m8.nombreEditado = "Renombrada"
    m8.aplicarNombreSiCambio()
    girar(1.5)
    let nueva8 = base.appendingPathComponent("V8/Renombrada", isDirectory: true)
    comprobar(
      n8.url.clave == nueva8.clave && n8.error == nil && n8.visibles.count == 2
        && n8.pestanas.map { $0.actual.url.lastPathComponent } == ["Sub", "Carpeta vecina", "Renombrada"]
        && n8.pestanas[0].actual.url.clave == nueva8.appendingPathComponent("Sub").clave
        && n8.pestanas[0].antes.last?.url.clave == nueva8.clave,
      "V8 · Las pestañas siguen a la carpeta renombrada · \(n8.pestanas.map { $0.actual.url.path.suffix(24) }) \(n8.error ?? "")")
    n8.detener()

    // V9. «Cambiar todo…» usa el tipo del documento, no el del enlace o alias.
    let v9 = try carpeta("V9")
    let pdf = try archivo(v9, "doc.pdf")
    let enlacePDF = v9.appendingPathComponent("enlace.pdf")
    try fm.createSymbolicLink(at: enlacePDF, withDestinationURL: pdf)
    let alias = v9.appendingPathComponent("doc alias")
    try URL.writeBookmarkData(
      try pdf.bookmarkData(options: .suitableForBookmarkFile), to: alias)
    let aCarpeta = v9.appendingPathComponent("a carpeta")
    try fm.createSymbolicLink(at: aCarpeta, withDestinationURL: v3)
    let doble = v9.appendingPathComponent("enlace al enlace")
    try fm.createSymbolicLink(at: doble, withDestinationURL: enlacePDF)
    let tipos = [pdf, enlacePDF, doble, alias, aCarpeta].map { modelo([$0]).tipoUT?.identifier ?? "-" }
    comprobar(
      tipos == Array(repeating: "com.adobe.pdf", count: 4) + ["-"],
      "V9 · El tipo que se cambia es el del original · \(tipos)")

    // V10. Ir a la carpeta muestra las recientes sin tocar el disco y descarta después las que no existen.
    let valoresV10 = UserDefaults(suiteName: suiteV17 + ".rutas")!
    defer { valoresV10.removePersistentDomain(forName: suiteV17 + ".rutas") }
    valoresV10.set([v3.path, "/no/existe", v9.path], forKey: RutasRecientes.llave)
    let guardadas = RutasRecientes.leer(valoresV10)
    var vigentes: [String]?
    RutasRecientes.existentes(guardadas) { vigentes = $0 }
    let inmediato = vigentes == nil
    girar(2) { vigentes != nil }
    comprobar(
      guardadas == [v3.path, "/no/existe", v9.path] && inmediato && vigentes == [v3.path, v9.path],
      "V10 · Las rutas recientes se comprueban en segundo plano")

    // V11. Un renombrado que falla mientras la ventana se cierra se avisa.
    let v11 = try carpeta("V11")
    let k1 = try archivo(v11, "k1.txt")
    _ = try archivo(v11, "k2.txt", "otro")
    avisos = []
    if let (w, m) = ventana(k1) {
      m.nombreEditado = "k2.txt"
      w.close()
    }
    girar(1) { !avisos.isEmpty }
    comprobar(
      avisos.count == 1 && nombres(v11) == ["k1.txt", "k2.txt"],
      "V11 · El choque de nombres al cerrar se avisa · \(avisos)")

    // V12. Una carpeta y lo que contiene, elegidos juntos, no se suman dos veces.
    let v12 = try carpeta("V12/D")
    let h12 = v12.appendingPathComponent("h.bin")
    try Data(count: 1000).write(to: h12)
    let suelto = try archivo(base.appendingPathComponent("V12"), "D2.bin", "12345")
    let m12 = modelo([v12, h12, suelto])
    girar(3) { !m12.calculando }
    comprobar(
      m12.tamanoTexto == ModeloInfo.formatoTamano(1005, elementos: nil),
      "V12 · El tamaño total no cuenta dos veces lo que está dentro · \(m12.tamanoTexto)")

    // V13. La vista previa abierta vuelve después de cambiar algo en la ventana.
    let m13 = modelo([suelto])
    m13.previaAbierta = true
    m13.cargarVistaPrevia()
    girar(5) { m13.vistaPrevia != nil }
    let cargada = m13.vistaPrevia != nil
    m13.definirPrivilegio(nivel: .otros, valor: .sinAcceso)
    girar(4) { m13.vistaPrevia == nil }
    girar(5) { m13.vistaPrevia != nil }
    comprobar(cargada && m13.vistaPrevia != nil, "V13 · La vista previa sigue tras cambiar un permiso")

    // V14. Restablecer la barra lateral también vuelve a mostrar las secciones ocultas.
    nav.actualizarAjustes { $0.seccionesOcultas = [.red, .nube]; $0.seccionesCompactas = true }
    nav.lateral.nombrar(FilaLateral(.red, nil), "Otra")
    nav.restablecerLateral()
    comprobar(
      nav.ajustes.seccionesOcultas.isEmpty && AjustesApp.leer(valores).seccionesOcultas.isEmpty
        && nav.lateral.alias.isEmpty && !AjustesApp.leer(valores).seccionesCompactas,
      "V14 · Restablecer la barra lateral muestra todas las secciones")

    // V15. Una ruta que termina en espacio se abre tal cual desde Recientes.
    let v15 = try carpeta("Fin ")
    RutasRecientes.registrar(v15.path, defaults: valores)
    let reciente = RutasRecientes.leer(valores).first ?? ""
    avisos = []
    nav.abrirRutaDirecta(reciente)
    girar(2) { nav.url.clave == v15.clave || !avisos.isEmpty }
    esperar(nav)
    comprobar(
      reciente == v15.path && nav.url.clave == v15.clave && avisos.isEmpty
        && AutocompletarRuta.normalizar("  \(v3.path) \n") == v3.path,
      "V15 · Una carpeta con espacio final se reabre; lo pegado con espacios de más se limpia")

    // V18. Un elemento de la Papelera no se renombra desde Información.
    let falsa = try carpeta("PapeleraFalsa")
    let tirado = try archivo(falsa, "tirado.txt")
    Papelera.raicesFijas = [falsa]
    comprobar(
      !modelo([tirado]).puedeEditarNombre && modelo([suelto]).puedeEditarNombre,
      "V18 · El nombre no se edita en la Papelera")
    Papelera.raicesFijas = papelerasAntes

    // UX-10. Información pregunta antes de cambiar la extensión, una sola vez.
    let u10 = try carpeta("UX10")
    let contrato = try archivo(u10, "Contrato.docx")
    let m10 = modelo([contrato])
    preguntas = []
    respuesta = false
    m10.nombreEditado = "Acuerdo"
    m10.aplicarNombreSiCambio()
    girar(0.5)
    let conservado = nombres(u10)
    respuesta = nil
    m10.nombreEditado = "Acuerdo.pdf"
    m10.aplicarNombreSiCambio()
    girar(0.5)
    let cancelado = nombres(u10)
    let vuelta = m10.nombreEditado
    respuesta = true
    m10.nombreEditado = "Acuerdo.pdf"
    m10.aplicarNombreSiCambio()
    girar(0.5)
    comprobar(
      conservado == ["Acuerdo.docx"] && cancelado == ["Acuerdo.docx"] && vuelta == "Acuerdo.docx"
        && nombres(u10) == ["Acuerdo.pdf"] && preguntas.count == 3,
      "UX-10 · Conservar, cancelar y usar la extensión nueva · \(conservado) \(cancelado) \(nombres(u10)) \(preguntas.count)")

    nav.detener()
    verificar(fallos == 0, "Ventanas 1.6: \(fallos) comprobaciones con error")
  }
}
