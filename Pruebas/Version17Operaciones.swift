// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion17Operaciones() throws {
    // Comprobaciones compartidas: sacar algo de la nube copia, y cambiar la extensión se pregunta.
    let casa = URL(fileURLWithPath: "/Users/x")
    let drive = casa.appendingPathComponent("Library/CloudStorage/GoogleDrive-a@b.cl/My Drive/Causa.docx")
    let otro = casa.appendingPathComponent("Library/CloudStorage/GoogleDrive-c@d.cl/My Drive")
    let icloud = casa.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Causa.docx")
    let local = casa.appendingPathComponent("Desktop")
    verificar(
      Nube.saleDeLaNube(drive, hacia: local) && Nube.saleDeLaNube(icloud, hacia: local)
        && Nube.saleDeLaNube(drive, hacia: otro)
        && !Nube.saleDeLaNube(drive, hacia: drive.deletingLastPathComponent())
        && !Nube.saleDeLaNube(local, hacia: otro),
      "Sale de la nube solo lo que deja su cuenta")
    let falsa = raiz.appendingPathComponent("v17-nube/Library/CloudStorage/GoogleDrive-a/Doc.txt")
    try fm.createDirectory(at: falsa.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: falsa)
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let n = Navegador(raiz, prefs: prefs, portapapeles: pb)
    verificar(
      n.copiaAlSoltar([falsa], en: raiz, opcion: false, comando: false)
        && !n.copiaAlSoltar([falsa], en: raiz, opcion: false, comando: true)
        && !n.copiaAlSoltar([falsa], en: falsa.deletingLastPathComponent(), opcion: false, comando: false),
      "Arrastrar fuera de la nube copia y ⌘ mueve")
    defer { alPreguntarExtension = nil }
    var preguntas = 0
    alPreguntarExtension = { _, _ in preguntas += 1; return false }
    let conservada = confirmarExtension(de: falsa, a: "Nuevo.pdf")
    let sin = confirmarExtension(de: falsa, a: "Nuevo")
    let igual = confirmarExtension(de: falsa, a: "Otro.TXT")
    verificar(
      conservada == "Nuevo.txt" && sin == "Nuevo.txt" && igual == "Otro.TXT" && preguntas == 2,
      "Cambiar la extensión pregunta y permite conservarla")
    // Sin panel (o si la fila no se puede editar) el nombre se escribe en un diálogo, que también pregunta.
    defer { alPedir = nil }
    alPedir = { _ in "Nuevo.pdf" }
    n.ir(falsa.deletingLastPathComponent())
    esperar(n)
    n.seleccion = [falsa]
    n.renombrar()
    esperar(n)
    verificar(
      preguntas == 3
        && dxNombres(falsa.deletingLastPathComponent()) == ["Nuevo.txt"],
      "Renombrar desde el diálogo también pregunta por la extensión")
    try probarCola17()
  }

  static func probarCola17() throws {
    let nombreSuite = suite + ".v17o"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }
    let base = raiz.appendingPathComponent("v17-operaciones", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let cola = ColaOperaciones.compartida
    var fallos = 0
    func comprobar(_ ok: Bool, _ texto: String) {
      if !ok { fallos += 1 }
      print((ok ? "OK · " : "FALLÓ · ") + texto)
      fflush(stdout)
    }
    func girar(_ s: TimeInterval, hasta: () -> Bool = { false }) {
      let limite = Date().addingTimeInterval(s)
      while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func carpeta(_ nombre: String) throws -> URL {
      let u = base.appendingPathComponent(nombre, isDirectory: true)
      try fm.createDirectory(at: u, withIntermediateDirectories: true)
      return u
    }
    var portapapeles = [NSPasteboard]()
    defer { portapapeles.forEach { $0.releaseGlobally() } }
    func abrir(_ u: URL) -> Navegador {
      let pb = NSPasteboard.withUniqueName()
      portapapeles.append(pb)
      let n = Navegador(u, prefs: Preferencias(valores), portapapeles: pb)
      n.entrar()
      esperar(n)
      return n
    }
    /// Ocupa la cola hasta que se llame a lo que devuelve.
    func taponar() -> () -> Void {
      let paso = DispatchSemaphore(value: 0)
      let t = cola.encolar(titulo: "V17 tapón", total: 1) { _ in paso.wait() }
      girar(2) { t.estado == .ejecutando }
      return { paso.signal() }
    }
    func libre(_ n: Navegador) { girar(8) { !n.transferencia && !n.esperando } }
    var avisos = [String]()
    alAvisar = { avisos.append($0) }
    defer { alAvisar = nil; alPreguntarConflicto = nil }

    // UX-05 / INT-2. Lo que termina no cambia la selección ni la búsqueda elegidas entretanto.
    let sel = try carpeta("seleccion")
    let fuera = try carpeta("fuera")
    for i in 1...4 { try dxEscribir(sel.appendingPathComponent("Doc \(i).txt"), "\(i)") }
    let llega = fuera.appendingPathComponent("Llega.txt")
    try dxEscribir(llega, "x")
    let n1 = abrir(sel)
    func fila(_ nombre: String) -> URL? { n1.visibles.first { $0.nombre == nombre }?.url }
    var soltar = taponar()
    n1.seleccion = [fila("Doc 1.txt")!]
    n1.ejecutar(.copiar(sel), [llega])
    girar(0.2)
    n1.seleccion = [fila("Doc 3.txt")!]
    soltar()
    libre(n1)
    comprobar(
      n1.seleccion.map(\.lastPathComponent) == ["Doc 3.txt"] && fila("Llega.txt") != nil,
      "Una copia que termina respeta la selección hecha entretanto · \(n1.seleccion.map(\.lastPathComponent))")
    let llega2 = fuera.appendingPathComponent("Llega 2.txt")
    try dxEscribir(llega2, "x")
    n1.ejecutar(.copiar(sel), [llega2])
    libre(n1)
    comprobar(
      n1.seleccion.map(\.lastPathComponent) == ["Llega 2.txt"],
      "Si nadie tocó la selección, lo copiado queda seleccionado · \(n1.seleccion.map(\.lastPathComponent))")
    soltar = taponar()
    let llega3 = fuera.appendingPathComponent("Llega 3.txt")
    try dxEscribir(llega3, "x")
    n1.ejecutar(.copiar(sel), [llega3])
    n1.alcanceBusqueda = .aqui
    n1.consulta = "Doc"
    soltar()
    libre(n1)
    comprobar(n1.consulta == "Doc", "Una copia que termina no borra la búsqueda escrita entretanto")
    n1.seleccion = [fila("Doc 4.txt")!]
    n1.ejecutar(.renombrar("Doc 4b.txt"), Array(n1.seleccion))
    libre(n1)
    comprobar(
      n1.consulta == "Doc" && n1.seleccion.map(\.lastPathComponent) == ["Doc 4b.txt"],
      "Renombrar un resultado mantiene la búsqueda y la selección · «\(n1.consulta)» \(n1.seleccion.map(\.lastPathComponent))")
    n1.detener()

    // UX-11. Lo omitido no se cuenta como copiado.
    let de = try carpeta("omitir-de"), a = try carpeta("omitir-a")
    let tres = (1...3).map { de.appendingPathComponent("f\($0).txt") }
    for u in tres {
      try dxEscribir(u, "nuevo")
      try dxEscribir(a.appendingPathComponent(u.lastPathComponent), "viejo")
    }
    let n2 = abrir(de)
    alPreguntarConflicto = { _, _, _ in (.omitir, true) }
    n2.ejecutar(.copiar(a), tres)
    libre(n2)
    girar(0.2)
    var t = cola.tareas[0]
    comprobar(
      t.completados == 0 && !t.tituloCompletado.contains("3")
        && dxTexto(a.appendingPathComponent("f1.txt")) == "viejo",
      "Omitir todo no dice que se copió · \(t.tituloCompletado)")
    alPreguntarConflicto = { o, _, _ in (o.lastPathComponent == "f1.txt" ? .reemplazar : .omitir, false) }
    n2.ejecutar(.copiar(a), tres)
    libre(n2)
    girar(0.2)
    t = cola.tareas[0]
    comprobar(
      t.completados == 1 && !t.tituloCompletado.contains("3")
        && dxTexto(a.appendingPathComponent("f1.txt")) == "nuevo"
        && dxTexto(a.appendingPathComponent("f2.txt")) == "viejo",
      "Con omitidos, el título cuenta solo lo copiado · \(t.tituloCompletado)")

    // M7. «Conservar ambos» y después «Cancelar»: no se copia nada y la ventana queda libre.
    var preguntas = 0
    alPreguntarConflicto = { _, _, _ in preguntas += 1; return preguntas == 1 ? (.conservar, false) : (nil, false) }
    let antesM7 = try fm.contentsOfDirectory(atPath: a.path).sorted()
    n2.ejecutar(.copiar(a), tres)
    libre(n2)
    comprobar(
      preguntas == 2 && !n2.transferencia
        && (try? fm.contentsOfDirectory(atPath: a.path).sorted()) == antesM7
        && dxTexto(a.appendingPathComponent("f2.txt")) == "viejo",
      "Cancelar en el segundo conflicto no copia nada y libera la ventana (M7)")
    preguntas = 0
    alPreguntarConflicto = { _, _, _ in preguntas += 1; return (.conservar, true) }
    n2.ejecutar(.copiar(a), tres)
    libre(n2)
    comprobar(
      preguntas == 1 && dxTexto(a.appendingPathComponent("f3.txt")) == "viejo"
        && dxTexto(a.appendingPathComponent("f3" + tr(" copia") + ".txt")) == "nuevo",
      "«Conservar ambos» para todos deja las dos versiones (M7)")

    // UX-03. Se pregunta al pegar, no al llegar el turno; al empezar solo se repite lo que cambió.
    let b = try carpeta("huella")
    for u in tres.prefix(2) { try dxEscribir(b.appendingPathComponent(u.lastPathComponent), "viejo") }
    var preguntados = [String]()
    alPreguntarConflicto = { o, _, _ in preguntados.append(o.lastPathComponent); return (.reemplazar, false) }
    soltar = taponar()
    n2.ejecutar(.copiar(b), tres)
    girar(1.5) { preguntados.count == 2 }
    comprobar(preguntados == ["f1.txt", "f2.txt"], "Los conflictos se preguntan mientras la operación espera · \(preguntados)")
    // f2 cambia después de responder y f3 aparece: se vuelven a preguntar; f1 sigue igual y no.
    try dxEscribir(b.appendingPathComponent("f2.txt"), "otra versión")
    try dxEscribir(b.appendingPathComponent("f3.txt"), "llegó después")
    let pendientes = preguntados.count
    alPreguntarConflicto = { o, _, _ in preguntados.append(o.lastPathComponent); return (.omitir, false) }
    soltar()
    libre(n2)
    comprobar(
      Array(preguntados.dropFirst(pendientes)) == ["f2.txt", "f3.txt"]
        && dxTexto(b.appendingPathComponent("f1.txt")) == "nuevo"
        && dxTexto(b.appendingPathComponent("f2.txt")) == "otra versión"
        && dxTexto(b.appendingPathComponent("f3.txt")) == "llegó después",
      "Al llegar el turno solo se pregunta por lo nuevo o lo que cambió · \(preguntados)")
    alPreguntarConflicto = nil
    n2.detener()

    // UX-14. ⌘Z dos veces seguidas deshace dos operaciones.
    let z = try carpeta("deshacer"), zs = try carpeta("deshacer/Sub")
    let zf = ["1.txt", "2.txt"].map { z.appendingPathComponent($0) }
    for u in zf { try dxEscribir(u, "z") }
    let n3 = abrir(z)
    for u in zf { n3.ejecutar(.mover(zs), [u]); libre(n3) }
    soltar = taponar()
    n3.deshacer()
    n3.deshacer()
    soltar()
    libre(n3)
    comprobar(
      zf.allSatisfy { fm.fileExists(atPath: $0.path) } && n3.historial.isEmpty,
      "Dos ⌘Z seguidos deshacen dos operaciones")
    soltar = taponar()
    n3.rehacer()
    n3.rehacer()
    soltar()
    libre(n3)
    comprobar(
      zf.allSatisfy { !fm.fileExists(atPath: $0.path) } && n3.historial.count == 2,
      "Dos ⇧⌘Z seguidos rehacen dos operaciones")
    // El último traslado no se puede deshacer: el ⌘Z siguiente, ya pedido, no se salta ese paso.
    try dxEscribir(z.appendingPathComponent("2.txt"), "ocupa el lugar")
    avisos = []
    soltar = taponar()
    n3.deshacer()
    n3.deshacer()
    soltar()
    libre(n3)
    comprobar(
      n3.historial.count == 2 && fm.fileExists(atPath: zs.appendingPathComponent("1.txt").path) && avisos.count == 1,
      "Si un ⌘Z falla y queda pendiente, el siguiente ya pedido no deshace algo anterior · \(n3.historial.count) \(avisos)")
    n3.detener()

    // E14. El avance se publica por tiempo, no por archivo, y el último valor siempre llega.
    girar(0.3)
    let versiones = cola.version
    let muchos = cola.encolar(titulo: "V17 muchos", total: 5000) { t in
      for i in 1...5000 {
        t.registrarProgreso(completados: i, bytesHechos: Int64(i), elemento: "a\(i)")
        if i % 50 == 0 { usleep(2000) }
      }
    }
    girar(10) { muchos.estado == .completada }
    girar(0.4)
    comprobar(
      cola.version - versiones < 60 && muchos.completados == 5000,
      "Copiar miles de archivos publica el avance pocas veces · \(cola.version - versiones) avisos, \(muchos.completados)")

    // UX-03. Con una pregunta abierta: las demás ventanas siguen, nada se adelanta y cancelar funciona.
    let q = try carpeta("pregunta"), qd = try carpeta("pregunta-destino"), otra = try carpeta("otra")
    let qf = q.appendingPathComponent("acta.txt"), qg = q.appendingPathComponent("libre.txt")
    let enDestino = qd.appendingPathComponent("acta.txt")
    try dxEscribir(qf, "nueva")
    try dxEscribir(qg, "libre")
    try dxEscribir(enDestino, "anterior")
    var abiertas = [PreguntaConflicto]()
    alPresentarConflicto = { abiertas.append($0) }
    defer { alPresentarConflicto = nil }
    let n4 = abrir(q), n5 = abrir(otra)
    n5.ejecutar(.mover(q), [])
    libre(n5)
    let propio = otra.appendingPathComponent("propio.txt")
    try dxEscribir(propio, "p")
    n5.ejecutar(.mover(q), [propio])
    libre(n5)
    n4.ejecutar(.copiar(qd), [qf])
    girar(2) { !abiertas.isEmpty }
    n5.ejecutar(.copiar(otra), [qg])
    n5.deshacer()
    n5.ejecutar(.crear(otra, "Nueva"), [])
    girar(2) { fm.fileExists(atPath: otra.appendingPathComponent("Nueva").path) }
    n5.cargar()
    girar(2) { !n5.esperando }
    girar(0.3)
    comprobar(
      abiertas.count == 1 && !abiertas[0].terminada && n5.visibles.contains { $0.nombre == "Nueva" }
        && !fm.fileExists(atPath: otra.appendingPathComponent("libre.txt").path)
        && !fm.fileExists(atPath: propio.path) && dxTexto(enDestino) == "anterior",
      "Con una pregunta abierta otra ventana sigue y lo pedido después espera su turno")
    // El existente cambia mientras el cuadro está abierto: la respuesta no vale para la versión nueva.
    try dxEscribir(enDestino, "editada mientras se preguntaba")
    abiertas[0].responder([.reemplazar])
    girar(2) { abiertas.count == 2 }
    let intacta = dxTexto(enDestino)
    abiertas.last?.responder([.conservar])
    libre(n4)
    libre(n5)
    comprobar(
      intacta == "editada mientras se preguntaba" && dxTexto(enDestino) == intacta
        && dxTexto(qd.appendingPathComponent("acta" + tr(" copia") + ".txt")) == "nueva",
      "Si el existente cambia con la pregunta abierta, se vuelve a preguntar antes de reemplazarlo")
    comprobar(
      dxTexto(otra.appendingPathComponent("libre.txt")) == "libre" && dxTexto(propio) == "p",
      "Al responder corren en orden la copia y el ⌘Z que esperaban")

    // Cancelar desde la cola con la pregunta abierta, antes y durante su turno.
    for enTurno in [false, true] {
      abiertas = []
      soltar = enTurno ? {} : taponar()
      let previo = try fm.contentsOfDirectory(atPath: qd.path).sorted()
      n4.ejecutar(.copiar(qd), [qf, qg])
      girar(2) { !abiertas.isEmpty }
      cola.tareas[0].cancelar()
      girar(1) { !n4.transferencia && !cola.tareas[0].estado.activa && abiertas[0].terminada }
      comprobar(
        abiertas.first?.terminada == true && !n4.transferencia && cola.tareas[0].estado == .cancelada
          && (try? fm.contentsOfDirectory(atPath: qd.path).sorted()) == previo,
        "Cancelar con la pregunta abierta la cierra y libera la ventana (en su turno: \(enTurno))")
      soltar()
    }
    n5.ejecutar(.copiar(qd), [qg])
    libre(n5)
    comprobar(fm.fileExists(atPath: qd.appendingPathComponent("libre.txt").path), "Después de cancelar, la cola sigue")

    // Cerrar la ventana con la pregunta abierta, primero sin cuadro y después con la hoja de verdad.
    abiertas = []
    n4.ejecutar(.copiar(qd), [qf])
    girar(2) { !abiertas.isEmpty }
    n4.detener()
    girar(0.3)
    abiertas.first?.responder([.reemplazar])
    girar(3) { !n4.transferencia }
    comprobar(
      !n4.transferencia && dxTexto(enDestino) == "nueva",
      "Cerrar la ventana no abandona la operación que espera respuesta")
    abiertas = []
    alPresentarConflicto = nil
    // Fuera de toda pantalla y sin barra de título, para que nada se vea ni se recoloque.
    let oculta = NSWindow(
      contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 400), styleMask: [.borderless],
      backing: .buffered, defer: false)
    oculta.isReleasedWhenClosed = false
    oculta.orderFront(nil)
    let n6 = abrir(q)
    n6.ventana = oculta
    try dxEscribir(enDestino, "anterior")
    n6.ejecutar(.copiar(qd), [qf])
    girar(2) { oculta.attachedSheet != nil }
    let hoja = oculta.attachedSheet
    func botones(_ v: NSView?) -> [NSButton] {
      (v?.subviews ?? []).flatMap { ($0 as? NSButton).map { [$0] } ?? botones($0) }
    }
    comprobar(
      hoja?.preventsApplicationTerminationWhenModal == false && NSApp.modalWindow == nil
        && botones(hoja?.contentView).contains { $0.title == tr("Reemplazar") },
      "La pregunta es una hoja de su ventana y no un cuadro que detenga toda la app")
    botones(hoja?.contentView).first { $0.title == tr("Reemplazar") }?.performClick(nil)
    libre(n6)
    comprobar(
      dxTexto(enDestino) == "nueva" && oculta.attachedSheet == nil, "El botón de la hoja responde y la cierra")
    try dxEscribir(enDestino, "anterior")
    n6.ejecutar(.copiar(qd), [qf])
    girar(2) { oculta.attachedSheet != nil }
    alPresentarConflicto = { abiertas.append($0) }
    n6.detener()
    oculta.close()
    girar(2) { !abiertas.isEmpty }
    let viva = abiertas.first?.terminada == false
    abiertas.first?.responder([.omitir])
    girar(3) { !n6.transferencia }
    comprobar(
      viva && !n6.transferencia && dxTexto(enDestino) == "anterior",
      "Si la ventana se cierra con la hoja puesta, la pregunta se vuelve a abrir y no cuenta como respuesta")

    // M1 / TP-02. Un archivo y una carpeta con el mismo nombre no se reemplazan.
    abiertas = []
    let m = try carpeta("mixto"), md = try carpeta("mixto-destino")
    let notas = m.appendingPathComponent("Notas"), importante = md.appendingPathComponent("Notas/importante.txt")
    try dxEscribir(notas, "archivo")
    try dxEscribir(importante, "no borrar")
    let n7 = abrir(m)
    for op in [Operacion.copiar(md), .mover(md)] {
      abiertas = []
      n7.ejecutar(op, [notas])
      girar(2) { !abiertas.isEmpty }
      let titulos = abiertas[0].alerta().buttons.map(\.title)
      abiertas[0].responder([.conservar])
      libre(n7)
      comprobar(
        titulos == [tr("Conservar ambos"), tr("Omitir"), tr("Cancelar")] && dxTexto(importante) == "no borrar",
        "Un archivo no ofrece reemplazar la carpeta del mismo nombre (M1) · \(titulos)")
    }
    comprobar(
      ((try? fm.contentsOfDirectory(atPath: md.path)) ?? []).count == 3 && !fm.fileExists(atPath: notas.path),
      "Copiar y mover dejan la carpeta y dos archivos con otro nombre (M1)")
    n7.detener()
    alPresentarConflicto = nil
    let normal = PreguntaConflicto([
      Conflicto(origen: qf, existente: enDestino, clases: (.archivo, .archivo))
    ]).alerta()
    let porTitulo = Dictionary(uniqueKeysWithValues: normal.buttons.map { ($0.title, $0.keyEquivalent) })
    comprobar(
      porTitulo[tr("Conservar ambos")] == "\r" && porTitulo[tr("Reemplazar")] == ""
        && porTitulo[tr("Cancelar")] == "\u{1b}"
        && normal.informativeText.contains(tr("Reemplazar no se puede deshacer.")),
      "Return conserva ambos y el texto dice que reemplazar no se puede deshacer · \(porTitulo)")
    let salida = Aplicacion.alertaSalida()
    comprobar(
      salida.buttons.map(\.title) == [tr("No salir"), tr("Detener y salir")]
        && salida.buttons.map(\.keyEquivalent) == ["\r", ""] && salida.buttons[1].hasDestructiveAction,
      "Return en el cuadro de salida no detiene las operaciones (UX-19)")

    // UX-15. Una copia cancelada a medias dice cuánto llegó.
    let g = try carpeta("a-medias"), gd = try carpeta("a-medias-destino")
    let gf = (0..<400).map { g.appendingPathComponent(String(format: "%03d.bin", $0)) }
    for u in gf { try Data(repeating: 7, count: 60_000).write(to: u) }
    let n8 = abrir(g)
    soltar = taponar()
    n8.ejecutar(.copiar(gd), gf)
    girar(0.1)
    let cancelable = cola.tareas[0]
    DispatchQueue.global().async {
      while !Operaciones.existeEnDisco(gd.appendingPathComponent("020.bin")) { usleep(200) }
      cancelable.cancelar()
    }
    soltar()
    libre(n8)
    girar(0.2)
    t = cola.tareas[0]
    let llegaron = try fm.contentsOfDirectory(atPath: gd.path).count
    comprobar(
      // El motor no cuenta el elemento que terminaba de copiarse justo al cancelar.
      t.estado == .cancelada && (0...1).contains(llegaron - t.completados) && llegaron < 400
        && t.detalle == tr("Se copiaron %@ de %@.", Idioma.numero(t.completados), "400"),
      "Una copia cancelada dice cuántos elementos llegaron · \(t.detalle) · en disco \(llegaron)")
    n8.detener()

    // Pegar en la misma carpeta lo cortado cancela el corte y no deja una fila en la cola (E8).
    let n9 = abrir(q)
    n9.seleccion = Set(n9.visibles.map(\.url).filter { $0.lastPathComponent == "acta.txt" })
    n9.copiar(true)
    let ultima = cola.tareas.first
    n9.pegar()
    libre(n9)
    girar(0.1)
    comprobar(
      n9.cortados.isEmpty && fm.fileExists(atPath: qf.path) && cola.tareas.first === ultima,
      "Pegar lo cortado en su propia carpeta solo cancela el corte")
    n9.detener()

    // UX-12. Lo que espera para moverse se atenúa hasta que la operación termina o se cancela.
    soltar = taponar()
    n5.ejecutar(.mover(qd), [propio])
    girar(1) { cola.salientes == [propio] }
    let atenuado = cola.salientes == [propio]
    cola.tareas[0].cancelar()
    comprobar(
      atenuado && cola.salientes.isEmpty && cola.tareas[0].estado == .cancelada && fm.fileExists(atPath: propio.path),
      "Lo que espera para moverse se atenúa y al cancelar vuelve a la normalidad")
    soltar()
    libre(n5)

    // INT-10. El editor del nombre se abre aunque la carpeta tarde más de un segundo en mostrar lo creado.
    let lenta = try carpeta("lenta")
    let n10 = abrir(lenta)
    let w10 = crearVentana(n10, guardar: false)
    let tarde = lenta.appendingPathComponent("Carpeta sin título", isDirectory: true)
    n10.iniciarRenombreCuandoCargue(tarde)
    girar(1.3)
    let antes10 = n10.panel?.editorRenombre != nil
    try fm.createDirectory(at: tarde, withIntermediateDirectories: false)
    girar(3) { n10.panel?.editorRenombre != nil }
    comprobar(
      !antes10 && n10.panel?.editorRenombre?.stringValue == "Carpeta sin título",
      "El nombre de una carpeta nueva se edita al terminar la lectura, aunque tarde")
    n10.panel?.cancelarRenombre()
    n10.detener()
    w10.close()
    n5.detener()

    verificar(fallos == 0, "Operaciones y cola de la 1.6 (\(fallos) fallos)")
  }
}
