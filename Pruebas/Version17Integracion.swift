// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  private static func girar(_ segundos: TimeInterval, hasta: () -> Bool = { false }) {
    let limite = Date().addingTimeInterval(segundos)
    while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  }

  static func probarVersion17Integracion() throws {
    let base = raiz.appendingPathComponent("V17Integracion", isDirectory: true)
    let (uno, dos, tres) = (
      base.appendingPathComponent("uno", isDirectory: true),
      base.appendingPathComponent("dos", isDirectory: true),
      base.appendingPathComponent("tres", isDirectory: true)
    )
    for d in [uno, dos, tres] {
      try fm.createDirectory(at: d, withIntermediateDirectories: true)
      for f in ["x.txt", "y.txt", "z.txt"] {
        try Data("x".utf8).write(to: d.appendingPathComponent(f))
      }
    }
    func nombres(_ urls: Set<URL>) -> [String] { urls.map { $0.lastPathComponent }.sorted() }
    func carpetas(_ app: Aplicacion) -> [[String]] {
      app.ventanas.map { $0.navegador.pestanas.map { $0.actual.url.lastPathComponent } }
    }

    // 1. Mostrar archivos de una carpeta que ya está abierta en otra ventana trae esa ventana (IG-8).
    let app1 = Aplicacion()
    app1.lista = true
    let nav1 = app1.abrirVentana(uno)
    let nav2 = app1.abrirVentana(dos)
    esperar(nav1)
    esperar(nav2)
    app1.mostrar([uno.appendingPathComponent("x.txt"), uno.appendingPathComponent("z.txt")])
    esperar(nav1)
    verificar(
      carpetas(app1) == [["uno"], ["dos"]] && nombres(nav1.seleccion) == ["x.txt", "z.txt"],
      "Mostrar archivos de una carpeta abierta en otra ventana usa esa ventana y los selecciona \(carpetas(app1))")
    nav2.abrirPestana(uno)
    esperar(nav2)
    nav1.seleccion = []
    app1.mostrar([uno.appendingPathComponent("y.txt")])
    esperar(nav2)
    verificar(
      nombres(nav2.seleccion) == ["y.txt"] && nav1.seleccion.isEmpty,
      "Si la ventana activa ya tiene la carpeta, se usa la activa")
    for (_, w) in app1.ventanas { w.close() }

    // 2. Al arrancar con algo que abrir o mostrar, la sesión guardada se restaura y no se pierde (IG-7).
    let nombreSuite = suite + ".v17i"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let ajustesPrevios = AjustesApp.leer()
    defer { ajustesPrevios.guardar() }
    var ajustes = ajustesPrevios
    ajustes.restaurarSesion = true
    ajustes.guardar()
    let sesion = [
      SesionVentana(
        x: 80, y: 80, ancho: 900, alto: 600, pestanas: [uno.path, dos.path], indice: 0)
    ]
    func arrancar(_ preparar: (Aplicacion) -> Void) throws -> Aplicacion {
      valores.set(try JSONEncoder().encode(sesion), forKey: Aplicacion.llaveSesion)
      let app = Aplicacion()
      Aplicacion.actual = app
      app.sesionDefaults = valores
      preparar(app)
      app.lista = true
      app.abrirAlIniciar()
      girar(3) { app.ventanas.first?.navegador.pestanas.count == 3 }
      if let n = app.ventanas.first?.navegador { esperar(n) }
      return app
    }
    func guardada() -> [[String]] {
      valores.data(forKey: Aplicacion.llaveSesion)
        .flatMap { try? JSONDecoder().decode([SesionVentana].self, from: $0) }?
        .map { $0.pestanas.map { ($0 as NSString).lastPathComponent } } ?? []
    }
    defer { Aplicacion.actual = nil }
    let app2 = try arrancar { $0.application(NSApp, open: [tres]) }
    let recibida = (carpetas(app2), guardada())
    app2.guardarSesion()
    verificar(
      recibida.0 == [["uno", "dos", "tres"]] && guardada() == [["uno", "dos", "tres"]],
      "Abrir la app con una carpeta restaura la sesión y suma la carpeta \(recibida)")
    for (_, w) in app2.ventanas { w.close() }
    let app3 = try arrancar {
      $0.mostrar([tres.appendingPathComponent("x.txt"), tres.appendingPathComponent("y.txt")])
    }
    verificar(
      carpetas(app3) == [["uno", "dos", "tres"]]
        && nombres(app3.ventanas[0].navegador.seleccion) == ["x.txt", "y.txt"],
      "«Mostrar en Finder» antes de terminar el arranque espera a la sesión y no abre otra ventana \(carpetas(app3))")
    for (_, w) in app3.ventanas { w.close() }

    // 3. El visor cambió con el modo permanente activo (IG-2) y restauraciones que fallan (IG-3).
    // Todo con dobles: ni el visor ni los agentes de verdad se leen o cambian.
    let integracion = Integracion.compartida
    let previos = (
      Integracion.leerVisor, Integracion.ejecutarSesion, Integracion.preguntarVisorCambiado,
      Integracion.forklift
    )
    defer {
      Integracion.leerVisor = previos.0
      Integracion.ejecutarSesion = previos.1
      Integracion.preguntarVisorCambiado = previos.2
      Integracion.forklift = previos.3
      alAvisar = nil
    }
    let llave = "integracion.permanente.v1"
    var avisos = 0
    var pasos = [String]()
    func arranque(_ respuesta: Bool?, sesionOK: Bool) -> (pasos: [String], avisos: Int, guardado: Bool) {
      UserDefaults.standard.set(true, forKey: llave)
      (avisos, pasos) = (0, [])
      Integracion.leerVisor = { "com.binarynights.ForkLift" }
      Integracion.ejecutarSesion = { pasos.append($0); return sesionOK }
      Integracion.preguntarVisorCambiado = { _ in pasos.append("pregunta"); return respuesta }
      integracion.activarSiPermanente()
      return (pasos, avisos, UserDefaults.standard.bool(forKey: llave))
    }
    alAvisar = { _ in avisos += 1 }
    defer { UserDefaults.standard.removeObject(forKey: llave) }
    let restaura = arranque(false, sesionOK: true)
    verificar(
      restaura == (["pregunta", "--restaurar"], 0, false) && !integracion.modoPermanente,
      "Si otro programa cambió el visor, se pregunta y se puede restaurar el anterior")
    let despues = arranque(nil, sesionOK: true)
    verificar(
      despues == (["pregunta"], 0, true) && !integracion.modoPermanente,
      "Sin respuesta no se toca nada y se vuelve a preguntar en el próximo arranque")
    let falla = arranque(true, sesionOK: false)
    verificar(
      falla == (["pregunta", "--reactivar"], 1, true) && !integracion.modoPermanente
        && !integracion.activa,
      "Si no se puede volver a activar, avisa y no queda observando a Finder")
    let aMedias = arranque(false, sesionOK: false)
    verificar(
      aMedias == (["pregunta", "--restaurar"], 1, false) && !integracion.modoPermanente,
      "Una restauración que falla con el visor ya cambiado avisa y apaga el modo permanente")
    Integracion.forklift = { nil }
    let sinForkLift = Integracion.tituloVolver
    Integracion.forklift = { URL(fileURLWithPath: "/Applications/ForkLift.app") }
    verificar(
      sinForkLift == tr("Volver a Finder") && Integracion.tituloVolver == tr("Volver a ForkLift"),
      "El menú dice a qué visor se vuelve según si ForkLift sigue instalado")

    // 4. Dentro de la Papelera, ⌘⌫ dice y hace «Sacar de la Papelera» (UX-13).
    let papelera = base.appendingPathComponent("papelera", isDirectory: true)
    try fm.createDirectory(at: papelera, withIntermediateDirectories: true)
    let (conocido, ajeno) = (
      papelera.appendingPathComponent("conocido.txt"), papelera.appendingPathComponent("ajeno.txt")
    )
    for u in [conocido, ajeno] { try Data("x".utf8).write(to: u) }
    Papelera.raicesFijas = [papelera]
    defer { Papelera.raicesFijas = nil }
    let prefsI = Preferencias(valores)
    Papelera.registrar(
      origen: uno.appendingPathComponent("conocido.txt"), enPapelera: conocido, defaults: valores)
    let n = Navegador(papelera, prefs: prefsI)
    n.entrar()
    esperar(n)
    func delMenu() -> Accion? {
      let archivo = n.menuPrincipal().items.first { $0.title == tr("Archivo") }?.submenu
      let borrar = archivo?.items.filter {
        $0.keyEquivalent == "\u{8}" && $0.keyEquivalentModifierMask == .command
      }
      let item = borrar?.first as? Accion
      if let item { _ = item.validateMenuItem(item) }
      return borrar?.count == 1 ? item : nil
    }
    n.seleccion = [ajeno]
    let sinOrigen = n.puedeUsarPapelera
    n.seleccion = [conocido]
    let contextual = n.contextual().items.map { $0.title }
    verificar(
      !sinOrigen && n.puedeUsarPapelera && delMenu()?.title == tr("Sacar de la Papelera")
        && contextual.contains(tr("Sacar de la Papelera"))
        && !contextual.contains(tr("Mover a la Papelera")),
      "En la Papelera, ⌘⌫ y el menú contextual ofrecen sacar lo que tiene ubicación conocida")
    n.usarPapelera()
    girar(3) { !fm.fileExists(atPath: conocido.path) }
    esperar(n)
    verificar(
      fm.fileExists(atPath: uno.appendingPathComponent("conocido.txt").path)
        && !fm.fileExists(atPath: conocido.path) && fm.fileExists(atPath: ajeno.path),
      "⌘⌫ en la Papelera devuelve el archivo a su carpeta y no elimina nada")
    n.ir(uno)
    esperar(n)
    n.seleccion = [uno.appendingPathComponent("x.txt")]
    verificar(
      n.puedeUsarPapelera && delMenu()?.title == tr("Mover a la Papelera"),
      "Fuera de la Papelera, ⌘⌫ sigue siendo «Mover a la Papelera»")

    // 5. Los recuentos del menú contextual separan los miles como la barra de estado (TP-07).
    let muchos = (0..<1234).map { uno.appendingPathComponent("f\($0).txt") }
    let titulos = n.menuSeleccion(muchos, carpeta: nil).items.map { $0.title }
    let mil = Idioma.numero(1234)
    verificar(
      mil != "1234" && titulos.contains(tr("Renombrar %@ elementos…", mil))
        && titulos.contains(tr("Comprimir %@ elementos", mil)),
      "El menú contextual agrupa los miles")
    n.detener()
  }
}
