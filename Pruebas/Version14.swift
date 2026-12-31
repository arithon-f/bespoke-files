// SPDX-License-Identifier: MIT
import AppKit
import Darwin

extension Pruebas {
  // Este proceso termina en medio de copyfile, sin ejecutar deinit ni limpiar el registro.
  static func interrumpirCopia() throws {
    try Operaciones.copiarConProgreso(
      origen: raiz.appendingPathComponent("original.bin"),
      destino: raiz.appendingPathComponent("publicado.bin"), permitirClon: false,
      cancelado: { false }, alAvance: { _, _ in _exit(77) })
    exit(1)
  }

  static func probarRecuperacion() throws {
    let base = raiz.appendingPathComponent("Reinicio", isDirectory: true)
    let registroAnterior = TemporalCopia.registro
    TemporalCopia.registro = base.appendingPathComponent("registro-copias", isDirectory: true)
    defer { TemporalCopia.registro = registroAnterior }
    let datos = Data(repeating: 17, count: 4 << 20)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let original = base.appendingPathComponent("original.bin")
    try datos.write(to: original)
    let lote = base.appendingPathComponent(".archivos-tmp-abcdef12-0-Contrato")
    try dxEscribir(lote, "original del usuario")
    let proceso = Process()
    proceso.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    proceso.arguments = ["interrumpir", base.path]
    try proceso.run()
    proceso.waitUntilExit()
    let restos = dxNombres(base).filter { $0.hasPrefix(".archivos-tmp-") }
    verificar(proceso.terminationStatus == 77 && restos.count == 2
      && !dxNombres(base).contains("publicado.bin") && dxNombres(TemporalCopia.registro).count == 1,
      "Interrumpir una copia deja una ficha y ningún parcial con el nombre final")
    TemporalCopia.recuperar()
    let despues = try Data(contentsOf: original)
    verificar(dxNombres(base).filter { $0.hasPrefix(".archivos-tmp-") } == [lote.lastPathComponent]
      && dxTexto(lote) == "original del usuario" && despues == datos && dxNombres(TemporalCopia.registro).isEmpty,
      "El reinicio limpia solo la copia registrada y conserva originales y temporales de renombrado")
    let destino = base.appendingPathComponent("final")
    func simularResto() throws -> URL {
      let espacio = try TemporalCopia(para: destino)
      try dxEscribir(espacio.contenido, "parcial")
      TemporalCopia.recuperar()
      verificar(dxTexto(espacio.contenido) == "parcial", "La limpieza respeta copias vivas")
      return espacio.carpeta
    }
    let resto = try simularResto()
    let reservado = base.appendingPathComponent("reservado", isDirectory: true)
    try fm.moveItem(at: resto, to: reservado)
    try fm.createSymbolicLink(at: resto, withDestinationURL: reservado)
    TemporalCopia.recuperar()
    verificar(dxTexto(reservado.appendingPathComponent("copia")) == "parcial",
      "Una ruta sustituida por enlace jamás se sigue")
    try fm.removeItem(at: resto)
    try dxEscribir(resto.appendingPathComponent("copia"), "otro")
    TemporalCopia.recuperar()
    verificar(dxTexto(resto.appendingPathComponent("copia")) == "otro",
      "Un directorio nuevo en la misma ruta queda intacto")
    try fm.removeItem(at: resto)
    try fm.moveItem(at: reservado, to: resto)
    try dxEscribir(resto.appendingPathComponent("original"), "conservar")
    TemporalCopia.recuperar()
    verificar(dxTexto(resto.appendingPathComponent("original")) == "conservar",
      "Contenido ajeno impide borrar el directorio")
    try fm.removeItem(at: resto.appendingPathComponent("original"))
    TemporalCopia.recuperar()
    let pendiente = try simularResto()
    let contenido = pendiente.appendingPathComponent("copia")
    try fm.removeItem(at: contenido)
    try dxEscribir(contenido.appendingPathComponent("Anexos/uno"), "copia")
    try fm.createSymbolicLink(at: contenido.appendingPathComponent("enlace"), withDestinationURL: lote)
    TemporalCopia.recuperar()
    verificar(!fm.fileExists(atPath: pendiente.path) && dxTexto(lote) == "original del usuario",
      "La limpieza de un árbol parcial conserva el destino de sus enlaces")
    try Operaciones.copiarConProgreso(origen: original, destino: destino, cancelado: { false },
      alAvance: { _, _ in })
    TemporalCopia.recuperar()
    let final = try Data(contentsOf: destino)
    verificar(final == datos && dxNombres(TemporalCopia.registro).isEmpty,
      "La copia publicada sobrevive a la recuperación y no quedan fichas")
  }

  static func probarDespliegues() throws {
    let dir = raiz.appendingPathComponent("Carpetas", isDirectory: true)
    let uno = dir.appendingPathComponent("Contratos", isDirectory: true)
    let dos = uno.appendingPathComponent("Anexos", isDirectory: true)
    try dxEscribir(dos.appendingPathComponent("Plano.pdf"), "plano")
    for nombre in ["Acta 10.txt", "Acta 2.txt", ".oculto"] {
      try dxEscribir(uno.appendingPathComponent(nombre), nombre)
    }
    try fm.createSymbolicLink(at: dir.appendingPathComponent("Enlace"), withDestinationURL: uno)
    let preferencias = UserDefaults(suiteName: suite + ".ramas")!
    let n = Navegador(dir, prefs: Preferencias(preferencias))
    let w = crearVentana(n, guardar: false)
    defer { n.detener(); w.close() }
    func asentar(_ listo: () -> Bool = { true }) {
      let fin = Date().addingTimeInterval(5)
      repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
      while (n.esperando || n.despliegues.cargando || !listo()) && Date() < fin
      w.contentView?.layoutSubtreeIfNeeded()
    }
    n.entrar()
    asentar()
    let panel = n.panel!
    func tecla(_ codigo: UInt16) {
      panel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: codigo)!)
      asentar()
    }
    func nombres() -> [String] { n.visibles.map(\.nombre) }
    verificar(nombres() == ["Contratos", "Enlace"] && !n.visibles[1].desplegable, "No se expanden enlaces")
    let punto = NSPoint(x: 14, y: panel.caja(0).midY)
    panel.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: panel.convert(punto, to: nil),
      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    asentar()
    verificar(nombres() == ["Contratos", "Anexos", "Acta 2.txt", "Acta 10.txt", "Enlace"]
      && n.seleccion.isEmpty, "El triángulo conserva selección, orden natural y ocultos")
    panel.seleccionar(0, [])
    tecla(124)
    tecla(124)
    tecla(124)
    verificar(n.seleccion.first?.lastPathComponent == "Plano.pdf"
      && panel.elementosAccesibles()[2].accessibilityDisclosureLevel() == 2
      && panel.elementosAccesibles()[1].isAccessibilityDisclosed(),
      "Flecha derecha entra por niveles y Accesibilidad refleja el despliegue")
    try guardar(w, "despliegue-13")
    tecla(123)
    verificar(n.seleccion == [dos], "Flecha izquierda sube a la carpeta contenedora")
    n.ordenar(.nombre, ascendente: false)
    verificar(nombres().suffix(2) == ["Acta 10.txt", "Acta 2.txt"], "Cada nivel ordena por separado")
    n.seleccion = Set(n.visibles.map(\.url))
    verificar(n.seleccionSinDescendientes.map(\.lastPathComponent) == ["Enlace", "Contratos"],
      "Seleccionar padre e hijos no duplica el trabajo")
    n.copiar(true)
    verificar(n.cortados.count == 2, "Cortar una rama excluye sus descendientes")
    n.cancelarCorte()
    n.modo(true)
    verificar(n.visibles.count == 2, "La cuadrícula solo muestra hijos directos")
    n.modo(false)
    n.consulta = "Acta"
    verificar(!n.permiteDesplegar && !nombres().contains("Plano.pdf"), "La búsqueda queda plana")
    n.consulta = ""
    n.ordenar(.nombre, ascendente: true)
    try dxEscribir(dos.appendingPathComponent("Nuevo.txt"), "nuevo")
    asentar { nombres().contains("Nuevo.txt") }
    verificar(nombres().contains("Nuevo.txt"), "El vigía actualiza un subdirectorio sin recarga manual")
    let nuevo = n.visibles.first { $0.nombre == "Nuevo.txt" }!.url
    n.seleccion = [nuevo]
    n.ir(uno)
    asentar()
    n.atras()
    asentar()
    verificar(n.seleccion == [nuevo] && nombres().contains("Nuevo.txt"),
      "Atrás restaura los niveles y la selección")
    panel.elementosAccesibles()[0].setAccessibilityDisclosed(false)
    verificar(n.seleccion == [uno] && n.visibles.count == 2 && n.despliegues.abiertas.isEmpty,
      "Contraer desde Accesibilidad recoge selección y vigías")
    n.despliegues.alternar(n.visibles[0], en: n)
    n.despliegues.alternar(n.visibles[0], en: n)
    asentar()
    verificar(n.visibles.count == 2, "Una lectura tardía no revive la rama cerrada")

    n.favoritos = [
      Ubicacion(url: dir, nombre: "Raíz", simbolo: "house", color: 0),
      Ubicacion(url: uno, nombre: "Contratos", simbolo: "folder", color: 0),
    ]
    asentar()
    tecla(48)
    verificar(n.focoLateral == FilaLateral(.favoritos, n.favoritos[0]).clave
      && w.firstResponder === n.receptorLateral, "Tab enfoca la ubicación actual")
    func lateral(_ codigo: UInt16) {
      w.firstResponder?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: codigo)!)
      asentar()
    }
    lateral(125)
    verificar(n.focoLateral == FilaLateral(.favoritos, n.favoritos[1]).clave && n.url == dir,
      "Recorrer la barra lateral con flechas no abre carpetas al pasar")
    lateral(53)
    verificar(n.focoLateral == nil && w.firstResponder === panel && n.url == dir,
      "Escape devuelve el foco a los archivos sin navegar")
    tecla(48)
    lateral(125)
    lateral(36)
    verificar(n.url == uno && n.focoLateral == nil && w.firstResponder === panel,
      "Retorno abre el destino y devuelve el foco a la lista")
  }
}
