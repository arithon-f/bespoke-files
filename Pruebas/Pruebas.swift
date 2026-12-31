// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

@main struct Pruebas {
  static let fm = FileManager.default
  static let raiz = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
  static let a = raiz.appendingPathComponent("Proyectos/Documentos", isDirectory: true)
  static let b = raiz.appendingPathComponent("Escritorio/Documentos", isDirectory: true)
  static let suite = "com.arithon.prueba." + raiz.lastPathComponent
  static func verificar(_ ok: Bool, _ texto: String) {
    if !ok {
      print("FALLÓ · " + texto)
      exit(1)
    }
    print("OK · " + texto)
  }
  static func esperar(_ n: Navegador) {
    let limite = Date().addingTimeInterval(6)
    repeat {
      RunLoop.main.run(until: Date().addingTimeInterval(0.035))
    } while (n.esperando || n.transferencia) && Date() < limite
    if n.esperando || n.transferencia || n.error != nil {
      print(n.error ?? "Tiempo agotado")
      exit(1)
    }
  }
  static func guardar(_ w: NSWindow, _ nombre: String) throws {
    let host = w.contentView!.superview!
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    host.layoutSubtreeIfNeeded()
    luces(w)
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(
      to: raiz.deletingLastPathComponent().appendingPathComponent(nombre + ".png"))
  }
  static func datos() throws {
    for u in [a, b] {
      try fm.createDirectory(at: u, withIntermediateDirectories: true)
      for nombre in [
        "Contratos", "Expedientes", "Informes", "Modelos", "Presupuestos", "Respaldo", "Trámites",
      ] {
        try fm.createDirectory(
          at: u.appendingPathComponent(nombre), withIntermediateDirectories: false)
      }
      for (i, nombre) in [
        "Anexo 10.docx", "Anexo 2.docx", "Balance anual.xlsx", "Calendario.ics",
        "Carta de presentación.pdf", "Cuentas de noviembre.xlsx", "Diagrama.png",
        "Escritura pública.docx", "Instrucciones.txt", "Notas.md", "Plan de trabajo.pptx",
        "Registro de acuerdos.docx", "Resumen.pdf", "Sesion.zip", ".oculto",
      ].enumerated() {
        let f = u.appendingPathComponent(nombre)
        try Data(repeating: 48, count: 1024 * 17 * (i + 1)).write(to: f)
        try fm.setAttributes(
          [.modificationDate: Date().addingTimeInterval(-Double(i * 11000 + 120))],
          ofItemAtPath: f.path)
      }
    }
  }
  static func main() throws {
    let modo = CommandLine.arguments[1]
    TemporalCopia.registro = raiz.appendingPathComponent("registro-copias", isDirectory: true)
    if modo == "interrumpir", CommandLine.arguments.count > 3 {
      let args = Array(CommandLine.arguments.dropFirst(3))
      if ["cruzar", "renombrar"].contains(args[0]) { interrumpirLote(args) }
      interrumpirReemplazo(args)
    }
    if modo == "interrumpir" { try interrumpirCopia(); return }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    if modo == "grupos" {
      grupos.forEach { print($0.nombre) }
      return
    }
    if modo == "preparar" {
      try datos()
      let n = Navegador(a, prefs: prefs)
      n.entrar()
      esperar(n)
      verificar(
        n.vista == Presentacion() && n.visibles.count == 21, "Lista por defecto y ocultos excluidos"
      )
      verificar(n.visibles[7].nombre == "Anexo 2.docx", "Orden natural con carpetas arriba")
      n.modo(true)
      n.ordenar(.fecha)
      verificar(
        n.visibles[7].nombre == "Anexo 10.docx" && !n.vista.ascendente, "Modificación descendente")
      n.ir(b)
      esperar(n)
      verificar(n.vista == Presentacion(), "Carpetas homónimas independientes")
      n.ordenar(.fecha)
      n.ordenar(.fecha)
      verificar(
        n.vista.ascendente && n.visibles[7].nombre == "Sesion.zip", "Modificación ascendente")
      n.atras()
      esperar(n)
      verificar(n.vista.iconos && !n.vista.ascendente, "Atrás recupera la vista")
      n.adelante()
      esperar(n)
      verificar(!n.vista.iconos && n.vista.ascendente, "Adelante recupera el orden")
      n.detener()
      prepararBarra(n)
      prefs.valores.synchronize()
      return
    }
    guard let grupo = grupos.first(where: { $0.nombre == modo }) else {
      print("Grupo desconocido: " + modo)
      exit(2)
    }
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    try grupo.probar()
    print("Fin · " + modo)
  }
  static let prefs = Preferencias(UserDefaults(suiteName: suite)!)
  // Cada grupo corre en su propio proceso y carpeta, a la vez que los demás (pruebas.sh): un fallo en
  // uno no oculta los otros. Solo «interfaz» depende de lo que deja «preparar».
  static let grupos: [(nombre: String, probar: () throws -> Void)] = [
    ("motor", {
      try probarMotorBasico()
      try probarMotor14()
      try probarVersion13Motor()
      try probarReintentosLimpieza()
      try probarRecuperacion()
    }),
    ("motor17", { try probarVersion17Motor() }),
    ("reemplazo", { try probarReemplazo17() }),
    ("perdido-apfs", { try probarVolumenPerdido17("perdido", ["nuevo", "colocado"]) }),
    ("perdido-exfat", { try probarVolumenPerdido17("perdidofat", ["nuevo", "fuera", "colocado"]) }),
    ("datos17", { try probarVersion17Datos() }),
    ("destructivas", {
      try probarDestructivas()
      try probarVersion17Papelera()
    }),
    ("acciones", {
      try probarAcciones()
      try probarVersion11()
      try probarVersion12()
      try probarVersion13Integracion()
      try probarVersion13Revision()
      try probarVersion17Acciones()
      try probarVersion17Integracion()
    }),
    ("version16", { try probarVersion16() }),
    ("lista", {
      try probarVersion13Lista()
      try probarDespliegues()
      try probarBarra14()
      try probarVersion17Panel()
    }),
    ("ventanas", {
      try probarVersion13Estabilidad()
      try probarVersion13Ventanas()
      try probarVersion17Ventanas()
    }),
    ("operaciones", { try probarVersion17Operaciones() }),
    ("lectura", { try probarVersion17Lectura() }),
    ("version18", {
      try probarBusqueda18()
      try probarAvisoFin18()
      try probarReintento18()
      try probarConflictos18()
      try probarDaisyDisk18()
    }),
    ("synology", { try probarSynology() }),
    ("interfaz", { try probarInterfaz() }),
  ]
  static func probarInterfaz() throws {
    let n = Navegador(b, prefs: prefs)
    comprobarBarra(n)
    n.entrar()
    esperar(n)
    verificar(
      n.vista == Presentacion(iconos: false, columna: .fecha, ascendente: true),
      "Lista y fecha ascendente después de reiniciar")
    n.abrirPestana(a)
    esperar(n)
    verificar(
      n.vista == Presentacion(iconos: true, columna: .fecha, ascendente: false),
      "Íconos y fecha descendente después de reiniciar")
    n.abrirPestana(b)
    n.abrirPestana(a)
    n.elegir(0)
    esperar(n)
    verificar(
      n.pestanas.count == 2 && n.url == b && !n.vista.iconos
        && n.visibles.first?.url.deletingLastPathComponent().clave == b.clave,
      "Reutilización y navegación rápida")
    n.cerrar(1)
    n.ir(a)
    esperar(n)
    n.consulta = "anexo"
    verificar(n.visibles.count == 2, "Filtro por nombre")
    n.consulta = ""
    n.grafito = false
    let w = crearVentana(n, guardar: false)
    w.setContentSize(NSSize(width: 1030, height: 650))
    n.favoritos = Array(n.favoritos.prefix(5))
    n.nube = [
      Ubicacion(url: raiz, nombre: "iCloud Drive", simbolo: "icloud", color: 0x5cbaff),
      Ubicacion(url: b, nombre: "Drive personal", simbolo: "drive", color: 0x4ab5ff),
      Ubicacion(
        url: raiz.appendingPathComponent("nube"), nombre: "Drive oficina", simbolo: "drive",
        color: 0xffbf60),
    ]
    n.discos = [
      Ubicacion(
        url: URL(fileURLWithPath: "/"), nombre: "Macintosh HD", simbolo: "internaldrive",
        color: 0xb2bed1, libre: 213_000_000_000, total: 1_000_000_000_000)
    ]
    n.red = [
      Ubicacion(
        url: URL(fileURLWithPath: "/Volumes/Archivo"), nombre: "Archivo", simbolo: "server.rack",
        color: 0x57c8bf, libre: 820_000_000_000, total: 4_000_000_000_000)
    ]
    n.seleccion = [n.visibles[2].url]
    verificar(!n.muestraPestanas, "Barra de pestañas oculta con una sola pestaña")
    try guardar(w, "una-pestana")
    n.abrirPestana(a.deletingLastPathComponent())
    n.abrirPestana(b.deletingLastPathComponent())
    n.elegir(0)
    esperar(n)
    n.seleccion = [n.visibles[2].url]
    try guardar(w, "iconos")
    verificar(n.panel?.paso == 114 && (n.panel?.cols ?? 0) > 1, "Cuadrícula nativa")
    verificar(w.minSize == NSSize(width: 760, height: 480), "La ventana conserva el mínimo tras dibujarse · \(w.minSize)")
    let seleccionInicial = n.seleccion
    w.setContentSize(NSSize(width: 760, height: 480))
    n.seleccion = Set(n.visibles.map(\.url))
    try guardar(w, "iconos-compacta")
    verificar(w.frame.width == 760, "La barra de orden admite el ancho mínimo")
    n.seleccion = seleccionInicial
    w.setContentSize(NSSize(width: 1030, height: 650))
    n.modo(false)
    n.ordenar(.nombre)
    try guardar(w, "lista")
    n.actualizarAjustes { $0.seccionesCompactas = true }
    try guardar(w, "lista-lateral-compacta")
    n.actualizarAjustes { $0.seccionesCompactas = false }
    verificar(n.panel?.paso == 24 && n.panel?.cols == 1, "Filas de 24 puntos")
    n.grafito = true
    w.setContentSize(NSSize(width: 760, height: 480))
    try guardar(w, "grafito")
    try probarMenu(n)
    try probarVersion03(n)
    try probarVersion04(n)
    try probarVersion05(n)
    try probarVersion06(n)
    try probarVersion07(n)
    try probarVersion10(n)
    n.detener()
  }
  static func probarMotorBasico() throws {
    let orig = a.appendingPathComponent("Anexo 2.docx")
    let otro = b.appendingPathComponent("Anexo 2.docx")
    try Data("otro".utf8).write(to: otro)
    let copia = Operaciones.ejecutar(.copiar(b), sobre: [orig])
    let previo = try Data(contentsOf: otro)
    verificar(!copia.errores.isEmpty && previo == Data("otro".utf8), "Nunca sobrescribe al copiar")
    let ambos = Operaciones.ejecutar(.copiar(b), sobre: [orig], conservar: true)
    verificar(ambos.destinos.first?.lastPathComponent == "Anexo 2 copia.docx", "Conservar ambos")
    let carpeta = Operaciones.ejecutar(.crear(raiz, "Destino"), sobre: []).destinos[0]
    let mov = Operaciones.ejecutar(.mover(carpeta), sobre: [orig])
    verificar(mov.errores.isEmpty && !fm.fileExists(atPath: orig.path), "Traslado")
    let ren = Operaciones.ejecutar(.renombrar("Nuevo.docx"), sobre: mov.destinos)
    verificar(
      ren.errores.isEmpty && ren.destinos.first?.lastPathComponent == "Nuevo.docx", "Renombrar")
    let undo = Operaciones.ejecutar(.deshacer(mov.cambios + ren.cambios), sobre: [])
    verificar(
      undo.errores.isEmpty && fm.fileExists(atPath: orig.path),
      "Deshacer traslado y cambio de nombre")
    verificar(
      !Operaciones.ejecutar(.mover(b), sobre: [orig]).errores.isEmpty
        && fm.fileExists(atPath: orig.path), "Colisión al mover conserva el origen")
    let antesRecursiva = try fm.subpathsOfDirectory(atPath: a.path).sorted()
    let recursiva = Operaciones.ejecutar(.copiar(a), sobre: [a])
    let despuesRecursiva = try fm.subpathsOfDirectory(atPath: a.path).sorted()
    verificar(
      !recursiva.errores.isEmpty && recursiva.destinos.isEmpty && despuesRecursiva == antesRecursiva,
      "Impide la copia recursiva sin crear nada")
    verificar(
      !Operaciones.ejecutar(.crear(a, "../prueba"), sobre: []).errores.isEmpty,
      "Validación de nombres")
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let gestor = Navegador(a, prefs: prefs, portapapeles: pb)
    gestor.entrar()
    esperar(gestor)
    gestor.seleccion = [orig]
    gestor.copiar(true)
    verificar(
      fm.fileExists(atPath: orig.path) && !gestor.cortados.isEmpty && leerURLs(pb).count == 1,
      "Cortar sin mover todavía")
    gestor.ir(carpeta)
    esperar(gestor)
    gestor.pegar()
    esperar(gestor)
    verificar(
      !fm.fileExists(atPath: orig.path) && gestor.cortados.isEmpty && gestor.visibles.count == 1,
      "Pegar mueve el archivo y limpia el corte")
    gestor.deshacer()
    esperar(gestor)
    verificar(fm.fileExists(atPath: orig.path), "Deshacer después de pegar")
    gestor.detener()
    let lista = NSAppleEventDescriptor.list()
    lista.insert(NSAppleEventDescriptor(fileURL: orig), at: 1)
    lista.insert(NSAppleEventDescriptor(fileURL: otro), at: 2)
    verificar(
      Aplicacion.destinos(lista).map { $0.clave } == [orig.clave, otro.clave],
      "Recepción de varias rutas por Apple Event")
    if CommandLine.arguments.contains("--unidades") {
      let nube = Ubicacion.nube()
      let (local, red) = Ubicacion.volumenes()
      print(
        "Detección local de ubicaciones · iCloud \(nube.filter{$0.simbolo=="icloud"}.count), Drive \(nube.filter{$0.simbolo=="drive"}.count), discos \(local.count), red \(red.count)"
      )
      for u in nube + red {
        let ok = (try? fm.contentsOfDirectory(at: u.url, includingPropertiesForKeys: nil)) != nil
        print("\(u.simbolo) · lectura de raíz \(ok ? "correcta":"no disponible")")
      }
    }
  }
}
