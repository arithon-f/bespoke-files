// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

extension Pruebas {
  static func probarVersion07(_ n: Navegador) throws {
    let dirV7 = raiz.appendingPathComponent("PruebaV7", isDirectory: true)
    try fm.createDirectory(at: dirV7, withIntermediateDirectories: true)
    let suiteV7 = UserDefaults(suiteName: suite + ".v7")!
    defer { suiteV7.removePersistentDomain(forName: suite + ".v7") }
    let prefsV7 = Preferencias(suiteV7)

    // 1. Tipografía DINish disponible para la ventana de Información.
    verificar(
      NSFont(name: "DINish-Regular", size: 12.5) != nil
        && NSFont(name: "DINish-Medium", size: 14) != nil
        && NSFont(name: "DINish-SemiBold", size: 12) != nil,
      "Variantes DINish disponibles para la ventana de Información")

    // 2. Opción de inicio de nuevas ventanas en el disco interno (/).
    verificar(
      InicioVentana.allCases.contains(.discoInterno)
        && InicioVentana.discoInterno.resolver(ultimaRuta: nil).path == "/"
        && InicioVentana.discoInterno.titulo.contains("(/)"),
      "InicioVentana incluye disco interno (/) y resuelve a la raíz")

    let nav = Navegador(dirV7, prefs: prefsV7)
    nav.actualizarAjustes { $0.inicioVentana = .discoInterno }
    verificar(
      AjustesApp.leer(suiteV7).inicioVentana == .discoInterno
        && nav.inicioNuevaVentana.path == "/",
      "Nuevas ventanas respetan la opción disco interno (/) persistida en Ajustes")

    // Captura de Ajustes -> General con disco interno (/) elegido.
    GestorAjustes.compartido.abrir(navegador: nav)
    if let wa = GestorAjustes.compartido.ventanaActual {
      GestorAjustes.compartido.seleccionar(.general, animado: false)
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      let host = wa.contentView!.superview!
      let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: raiz.deletingLastPathComponent().appendingPathComponent("ajustes-general-v7.png"))
    } else { verificar(false, "La ventana de Ajustes existe para capturarla") }
    GestorAjustes.compartido.cerrar()

    // 3. Cálculo de velocidad, ETA y formato en TareaOperacion.
    let tarea = TareaOperacion(titulo: "Copia prueba", total: 1, bytesTotales: 100_000_000)
    tarea.estado = .ejecutando
    tarea.iniciarMedicion(bytesTotales: 100_000_000, instante: 1000.0)
    tarea.registrarProgreso(
      completados: 0, bytesHechos: 25_000_000, elemento: "Respaldo.zip",
      instante: 1000.5, forzarUI: true)
    verificar(
      tarea.bytesPorSegundo >= 45_000_000 && tarea.bytesPorSegundo <= 55_000_000
        && (tarea.segundosRestantes ?? 0) >= 1.3 && (tarea.segundosRestantes ?? 0) <= 1.7
        && tarea.velocidadTexto?.hasSuffix("/s") == true
        && tarea.etaTexto != nil,
      "TareaOperacion calcula velocidad de transferencia y ETA de forma precisa")

    verificar(
      TareaOperacion.formatoETA(0.3) == tr("< 1 s")
        && TareaOperacion.formatoETA(14.2) == tr("%@ s", "15")
        && TareaOperacion.formatoETA(135) == tr("%@ min %@ s", "2", "15")
        && TareaOperacion.formatoETA(3900) == tr("%@ h %@ min", "1", "5"),
      "Formato de tiempo estimado cubre segundos, minutos y horas")

    // 4. Tamaño recursivo de carpeta + copia real con progreso byte a byte (copyfile) y cancelación.
    let carpetaOrigen = dirV7.appendingPathComponent("CarpetaGrande", isDirectory: true)
    let subCarpeta = carpetaOrigen.appendingPathComponent("Sub", isDirectory: true)
    try fm.createDirectory(at: subCarpeta, withIntermediateDirectories: true)
    let archivoGrande = subCarpeta.appendingPathComponent("datos.bin")
    let payload = Data(repeating: 0x5A, count: 6 * 1024 * 1024)
    try payload.write(to: archivoGrande)
    let totalCarpeta = Operaciones.calcularTamanoTotal([carpetaOrigen])
    verificar(
      totalCarpeta == Int64(payload.count),
      "calcularTamanoTotal suma recursivamente el contenido real de carpetas")

    let destinoCopia = dirV7.appendingPathComponent("datos-copia.bin")
    var bytesReportados: Int64 = 0
    var ticks = 0
    try Operaciones.copiarConProgreso(
      origen: archivoGrande, destino: destinoCopia, permitirClon: false,
      cancelado: { false }
    ) { delta, _ in
      bytesReportados += delta
      ticks += 1
    }
    verificar(
      bytesReportados == Int64(payload.count) && ticks >= 1
        && (try? Data(contentsOf: destinoCopia)) == payload,
      "copiarConProgreso copia íntegro y reporta bytes reales mediante copyfile")

    let destinoCancelado = dirV7.appendingPathComponent("datos-cancelado.bin")
    var cancelarYa = false
    _ = try? Operaciones.copiarConProgreso(
      origen: archivoGrande, destino: destinoCancelado, permitirClon: false,
      cancelado: { cancelarYa }
    ) { _, _ in
      cancelarYa = true
    }
    verificar(
      cancelarYa && !fm.fileExists(atPath: destinoCancelado.path),
      "Cancelar copiarConProgreso elimina el archivo parcial sin dejar residuos")

    // Cancelación a mitad de una carpeta de cuatro archivos: tras el primer aviso no se empieza otro
    // y la carpeta de destino no queda a medias.
    let carpetaVarios = dirV7.appendingPathComponent("CarpetaVarios", isDirectory: true)
    try fm.createDirectory(at: carpetaVarios, withIntermediateDirectories: true)
    for i in 1...4 { try payload.write(to: carpetaVarios.appendingPathComponent("parte\(i).bin")) }
    let destinoVarios = dirV7.appendingPathComponent("CarpetaVarios-copia", isDirectory: true)
    var cancelarVarios = false
    var avisosTrasCancelar = 0
    var bytesVarios: Int64 = 0
    _ = try? Operaciones.copiarConProgreso(
      origen: carpetaVarios, destino: destinoVarios, permitirClon: false,
      cancelado: { cancelarVarios }
    ) { delta, _ in
      if cancelarVarios { avisosTrasCancelar += 1 }
      bytesVarios += delta
      cancelarVarios = true
    }
    verificar(
      cancelarVarios && avisosTrasCancelar == 0 && bytesVarios <= Int64(payload.count)
        && !fm.fileExists(atPath: destinoVarios.path),
      "La cancelación ocurre a mitad de una carpeta: no se empieza otro archivo y no queda copia parcial")

    // 5. Capturas visuales de la burbuja de velocidad en la barra y el popover de operaciones.
    let cola = ColaOperaciones.compartida
    let previas = cola.tareas
    let tVisual = TareaOperacion(
      titulo: tr("Copiando a «%@»", "Servidor SMB"), total: 4, bytesTotales: 1_240_000_000)
    tVisual.estado = .ejecutando
    tVisual.completados = 1
    tVisual.bytesHechos = 412_000_000
    tVisual.bytesPorSegundo = 84_200_000
    tVisual.segundosRestantes = 9.8
    tVisual.elementoActual = "Expediente_2026_Completo.zip"
    let tLista = TareaOperacion(
      titulo: tr("Copiando %@ elementos a «%@»", "3", "Respaldo"), total: 3, bytesTotales: 48_500_000)
    tLista.estado = .completada
    tLista.completados = 3
    tLista.bytesHechos = 48_500_000
    tLista.bytesPorSegundo = 112_000_000
    cola.tareas = [tVisual, tLista]
    cola.notificar()

    let wVis = crearVentana(nav, guardar: false)
    wVis.setContentSize(NSSize(width: 980, height: 600))
    nav.discos = [
      Ubicacion(
        url: URL(fileURLWithPath: "/"), nombre: "Macintosh HD", simbolo: "internaldrive",
        color: 0xb2bed1, libre: 171_790_000_000, total: 1_000_000_000_000)
    ]
    nav.ir(a)
    esperar(nav)
    nav.grafito = false
    nav.modo(false)
    try guardar(wVis, "cola-burbuja-tinta")
    nav.grafito = true
    nav.modo(true)
    try guardar(wVis, "cola-burbuja-grafito")
    nav.grafito = false

    let popWin = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 336, height: 220),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    popWin.appearance = NSAppearance(named: .darkAqua)
    popWin.backgroundColor = NSColor(rgb: 0x1b212c)
    popWin.contentView = NSHostingView(
      rootView: PopoverCola(
        cola: cola, acento: Color(nsColor: Colores(grafito: false).acento),
        segundo: Color(nsColor: Colores(grafito: false).secundario), grafito: false))
    popWin.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    let pHost = popWin.contentView!
    let pRep = pHost.bitmapImageRepForCachingDisplay(in: pHost.bounds)!
    pHost.cacheDisplay(in: pHost.bounds, to: pRep)
    try pRep.representation(using: .png, properties: [:])!.write(
      to: raiz.deletingLastPathComponent().appendingPathComponent("cola-popover.png"))
    popWin.close()
    wVis.close()
    nav.detener()
    cola.tareas = previas
    cola.notificar()

    // 6. Lógica de decisión de redirección de ventanas de Finder (sin depender de kAXDocumentAttribute).
    let nfd = "Trámites".decomposedStringWithCanonicalMapping
    let nfc = "Trámites".precomposedStringWithCanonicalMapping
    let listaFinder = [
      VentanaFinder(id: 101, nombre: "demo", ruta: "/Users/demo/"),
      VentanaFinder(id: 205, nombre: nfd, ruta: "/Users/demo/Trámites/"),
      VentanaFinder(id: 310, nombre: nfd, ruta: "/Users/demo/Otros/Trámites/"),
      VentanaFinder(id: 400, nombre: "Recientes", ruta: ""),
    ]
    verificar(
      Integracion.elegirVentanaFinder(ventanas: listaFinder, titulo: nfc, desdeFinder: false)
        == .redirigir(id: 310, url: URL(fileURLWithPath: "/Users/demo/Otros/Trámites/", isDirectory: true)),
      "Integración elige la ventana de Finder más reciente con normalización Unicode NFC/NFD")
    verificar(
      Integracion.elegirVentanaFinder(ventanas: listaFinder, titulo: "Recientes", desdeFinder: false)
        == .dejarEnFinder,
      "Integración conserva en Finder las vistas virtuales sin ruta de carpeta")
    verificar(
      Integracion.elegirVentanaFinder(ventanas: listaFinder, titulo: "demo", desdeFinder: true)
        == .dejarEnFinder,
      "Integración respeta nuevas ventanas abiertas desde Finder cuando ya había otra")
    verificar(
      Integracion.elegirVentanaFinder(
        ventanas: [VentanaFinder(id: 101, nombre: "demo", ruta: "/Users/demo/")],
        titulo: "demo", desdeFinder: true)
        == .redirigir(id: 101, url: URL(fileURLWithPath: "/Users/demo/", isDirectory: true)),
      "Integración redirige si Finder solo tiene la ventana recién abierta (ej. doble clic en Escritorio)")
    verificar(
      Integracion.elegirVentanaFinder(ventanas: listaFinder, titulo: "", desdeFinder: false)
        == .reintentar
        && Integracion.elegirVentanaFinder(ventanas: listaFinder, titulo: "Inexistente", desdeFinder: false)
          == .reintentar,
      "Integración reintenta si Finder aún no publica el título o la ventana en AppleScript")

    // 7. Detección de volúmenes sin Papelera (como recursos SMB) y respaldo hacia borrado permanente.
    verificar(
      Papelera.soportaPapelera(dirV7)
        && Papelera.esErrorSinPapelera(
          NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError))
        && Papelera.esErrorSinPapelera(
          NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTSUP)))
        && !Papelera.esErrorSinPapelera(
          NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)),
      "Papelera distingue volúmenes con papelera y errores de volumen sin papelera")
    if CommandLine.arguments.contains("--unidades") {
      let (_, remotos) = Ubicacion.volumenes()
      if let smb = remotos.first {
        verificar(
          !Papelera.soportaPapelera(smb.url),
          "Volumen SMB real se detecta sin Papelera para ofrecer borrado permanente")
      }
    }

    // 8. Cadenas localizadas v0.7 consistentes en inglés y español.
    let enDict =
      NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/en.lproj/Localizable.strings"))
      as? [String: String] ?? [:]
    let esDict =
      NSDictionary(contentsOf: URL(fileURLWithPath: "Recursos/es.lproj/Localizable.strings"))
      as? [String: String] ?? [:]
    verificar(
      Set(enDict.keys) == Set(esDict.keys)
        && enDict["Disco interno (/)"] == "Internal Disk (/)"
        && enDict["%@ restantes"] == "%@ remaining"
        && enDict["Calculando tiempo…"] == "Estimating time…"
        && enDict["Calculando velocidad…"] == "Calculating speed…"
        && enDict["¿Eliminar «%@» permanentemente? Este volumen no tiene Papelera y la acción no se puede deshacer."] != nil
        && enDict["¿Eliminar %@ elementos permanentemente? Este volumen no tiene Papelera y la acción no se puede deshacer."] != nil,
      "Cadenas v0.7 completas y consistentes en inglés y español")
  }
}
