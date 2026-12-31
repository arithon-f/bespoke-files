// SPDX-License-Identifier: MIT
import AppKit
import Darwin

// Motor 1.3: lo que quedó de la sección 2 de Revision-1.1.md. Cada bloque ejecuta la operación real
// sobre archivos de la carpeta temporal o de imágenes montadas dentro de ella.
extension Pruebas {
  static func probarVersion13Motor() throws {
    let base = raiz.appendingPathComponent("PruebaV13Motor", isDirectory: true)
    let vol = raiz.appendingPathComponent("V13Volumen", isDirectory: true)
    let volRaiz = raiz.appendingPathComponent(dxPrefijo + "Raiz", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let nombreSuite = suite + ".destructivas"
    let defaults = UserDefaults(suiteName: nombreSuite)!
    defer {
      defaults.removePersistentDomain(forName: nombreSuite)
      dxDesmontar(vol)
      dxDesmontar(volRaiz)
    }
    func montar(_ punto: URL, _ imagen: String, _ tam: String) -> Bool {
      let dmg = raiz.appendingPathComponent(imagen)
      try? fm.createDirectory(at: punto, withIntermediateDirectories: true)
      return dxHdiutil([
        "create", "-quiet", "-size", tam, "-fs", "APFS", "-volname", "BFV13", "-layout", "GPTSPUD",
        dmg.path,
      ]) == 0
        && dxHdiutil([
          "attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", punto.path, dmg.path,
        ]) == 0
        && !Operaciones.mismoVolumen(base, punto)
    }
    func ej(
      _ op: Operacion, _ urls: [URL], _ pol: PoliticaConflicto = .omitir,
      cancelado: @escaping () -> Bool = { false },
      alAvanzar: @escaping (Int, Int64, String) -> Void = { _, _, _ in }
    ) -> Resultado {
      Operaciones.ejecutar(
        op, sobre: urls, politica: pol, defaults: defaults, cancelado: cancelado,
        alAvanzar: alAvanzar)
    }
    func permisos(_ u: URL, _ modo: Int) {
      try? fm.setAttributes([.posixPermissions: modo], ofItemAtPath: u.path)
    }
    verificar(montar(vol, "v13motor.dmg", "128m"), "V13-motor: segundo volumen montado")

    // 2. Reemplazar deja las etiquetas y fechas del archivo que reemplaza.
    let creacionNuevo = Date(timeIntervalSince1970: 1_600_000_000)
    let creacionViejo = Date(timeIntervalSince1970: 1_000_000_000)
    for (nombre, carpeta, mover) in [
      ("al copiar", base.appendingPathComponent("R2 copia", isDirectory: true), false),
      ("al mover en el mismo volumen", base.appendingPathComponent("R2 mover", isDirectory: true), true),
      ("al mover entre volúmenes", vol.appendingPathComponent("R2", isDirectory: true), true),
    ] {
      let o = base.appendingPathComponent("R2 origen " + nombre).appendingPathComponent("Acta.txt")
      let d = carpeta.appendingPathComponent("Acta.txt")
      try dxEscribir(o, "nuevo")
      try dxEscribir(d, "viejo")
      try fm.setAttributes([.creationDate: creacionNuevo], ofItemAtPath: o.path)
      try fm.setAttributes([.creationDate: creacionViejo], ofItemAtPath: d.path)
      try (d as NSURL).setResourceValue(["Rojo"], forKey: .tagNamesKey)
      let r = ej(mover ? .mover(carpeta) : .copiar(carpeta), [o], .reemplazar)
      let rv = try URL(fileURLWithPath: d.path).resourceValues(forKeys: [.tagNamesKey, .creationDateKey])
      verificar(
        r.errores.isEmpty && dxTexto(d) == "nuevo" && (rv.tagNames ?? []).isEmpty
          && rv.creationDate.map { abs($0.timeIntervalSince(creacionNuevo)) < 1 } == true,
        "V13-2: Reemplazar \(nombre) deja las etiquetas y la fecha de creación del archivo nuevo · "
          + "etiquetas \(rv.tagNames ?? []), creación \(String(describing: rv.creationDate)), errores \(r.errores)")
    }

    // 4. Raíces de volumen: no se mueven, no van a la Papelera ni se eliminan; copiarlas sí se puede.
    verificar(montar(volRaiz, "v13raiz.dmg", "16m"), "V13-4: volumen de prueba montado")
    try dxEscribir(volRaiz.appendingPathComponent("dentro.txt"), "dentro")
    let d4 = base.appendingPathComponent("D4", isDirectory: true)
    try fm.createDirectory(at: d4.appendingPathComponent("Vacía"), withIntermediateDirectories: true)
    let rCopia4 = ej(.copiar(d4), [volRaiz])
    verificar(
      rCopia4.errores.isEmpty && dxTexto(d4.appendingPathComponent(volRaiz.lastPathComponent + "/dentro.txt")) == "dentro",
      "V13-4: Copiar un volumen a una carpeta sigue permitido · \(rCopia4.errores)")
    let mensaje4 = tr(
      "«%@» es un volumen, así que no se puede mover, enviar a la Papelera ni eliminar. Si quieres quitarlo, expúlsalo.",
      volRaiz.lastPathComponent)
    for (nombre, op) in [
      ("Mover", Operacion.mover(d4.appendingPathComponent("Vacía", isDirectory: true))),
      ("Enviar a la Papelera", .papelera),
      ("Eliminar", .eliminarPermanente),
    ] {
      let r = ej(op, [volRaiz])
      for c in r.cambios { dxAnotarPapelera(c.destino) }
      verificar(
        r.errores.count == 1 && r.errores[0].contains(mensaje4) && r.sinPapelera.isEmpty
          && r.cambios.isEmpty && r.completados.isEmpty
          && dxTexto(volRaiz.appendingPathComponent("dentro.txt")) == "dentro",
        "V13-4: \(nombre) la raíz de un volumen se rechaza con un mensaje claro y sin tocarla · "
          + "errores \(r.errores), sinPapelera \(r.sinPapelera.count)")
    }
    dxDesmontar(volRaiz)

    // 8. Menores.
    // Rehacer comprueba la identidad del elemento antes de moverlo.
    let d8 = base.appendingPathComponent("D8", isDirectory: true)
    let o8 = d8.appendingPathComponent("Origen/Escrito.txt")
    let destino8 = d8.appendingPathComponent("Destino", isDirectory: true)
    try dxEscribir(o8, "original")
    try fm.createDirectory(at: destino8, withIntermediateDirectories: false)
    let m8 = ej(.mover(destino8), [o8])
    let u8 = ej(.deshacer(m8.cambios), [])
    try fm.removeItem(at: o8)
    try dxEscribir(o8, "otro con el mismo nombre")
    let h8 = ej(.rehacer(u8.cambios), [])
    verificar(
      m8.errores.isEmpty && u8.errores.isEmpty && !h8.errores.isEmpty
        && dxTexto(o8) == "otro con el mismo nombre" && dxArbol(destino8).isEmpty,
      "V13-8: Rehacer no mueve un elemento distinto del que se deshizo · errores \(h8.errores)")
    // Un renombre que termina durante un deshacer no hace que se saque la entrada equivocada.
    var hist8 = [[Traslado]]()
    var reh8 = [[Traslado]]()
    let lista = d8.appendingPathComponent("Lista", isDirectory: true)
    let a8 = lista.appendingPathComponent("a.txt")
    let b8 = lista.appendingPathComponent("b.txt")
    try dxEscribir(a8, "a")
    try dxEscribir(b8, "b")
    let mv8 = ej(.mover(destino8), [a8])
    Operaciones.anotarHistorial(.mover(destino8), mv8, historial: &hist8, rehacer: &reh8)
    let entrada8 = hist8.last ?? []
    let ren8 = ej(.renombrar("c.txt"), [b8])
    Operaciones.anotarHistorial(.renombrar("c.txt"), ren8, historial: &hist8, rehacer: &reh8)
    let und8 = ej(.deshacer(entrada8), [])
    Operaciones.anotarHistorial(.deshacer(entrada8), und8, historial: &hist8, rehacer: &reh8)
    verificar(
      und8.errores.isEmpty && dxTexto(a8) == "a" && hist8.count == 1
        && hist8[0].first?.destino.lastPathComponent == "c.txt" && reh8.count == 1,
      "V13-8: Un renombre que termina durante un deshacer conserva su entrada y sale la deshecha · "
        + "historial \(hist8.map { $0.map { $0.destino.lastPathComponent } })")
    // Un renombrado masivo que falla y no se puede revertir entero: nada queda oculto y lo que conservó
    // el nombre nuevo cuenta como renombrado, así que se puede deshacer.
    let lote = d8.appendingPathComponent("Lote", isDirectory: true)
    let la = lote.appendingPathComponent("a.txt")
    let lb = lote.appendingPathComponent("b.txt")
    try dxEscribir(la, "a")
    try dxEscribir(lb, "b")
    let rLote = Operaciones.ejecutar(
      .renombrarLote([(la, "a2.txt"), (lb, "b2.txt")]), sobre: [], politica: .omitir,
      alAvanzar: { hechos, _, _ in
        // Tras el primer cambio, ocupa el nombre final del segundo y el original del primero:
        // el segundo falla y el primero no puede volver a llamarse «a.txt».
        guard hechos == 1 else { return }
        try? Data("ocupante".utf8).write(to: lote.appendingPathComponent("b2.txt"))
        try? Data("ocupa el original".utf8).write(to: la)
      })
    verificar(
      rLote.errores.count == 1 && dxTexto(lote.appendingPathComponent("a2.txt")) == "a" && dxTexto(lb) == "b"
        && dxTexto(la) == "ocupa el original" && dxNombres(lote) == ["a.txt", "a2.txt", "b.txt", "b2.txt"]
        && rLote.completados == [la] && rLote.cambios.count == 1,
      "V13-8: Un renombrado masivo que no se puede revertir entero no deja nada oculto y lo que cambió se puede deshacer · "
        + "\(dxNombres(lote)), errores \(rLote.errores)")
    // Un nombre que queda vacío antes de la extensión no se acepta.
    let vacio = d8.appendingPathComponent("Vacío", isDirectory: true)
    let informe = vacio.appendingPathComponent("Informe.pdf")
    let anexo = vacio.appendingPathComponent("Anexo Informe.pdf")
    try dxEscribir(informe, "informe")
    try dxEscribir(anexo, "anexo")
    let plan = PlanRenombreMasivo(modo: .reemplazar, buscar: "Informe", reemplazo: "")
    let pares = plan.calcular(para: [informe, anexo])
    let rVacio = Operaciones.ejecutar(.renombrarLote(pares), sobre: [], politica: .omitir)
    verificar(
      pares.contains { $0.1 == ".pdf" } && !rVacio.errores.isEmpty
        && dxNombres(vacio) == ["Informe.pdf", "Anexo Informe.pdf"],
      "V13-8: El renombrado masivo no acepta un nombre vacío antes de la extensión · "
        + "nombres \(dxNombres(vacio)), errores \(rVacio.errores)")

    // 3. Historial: lo que crea algo nuevo se deshace como una creación; Reemplazar y Combinar
    // dejan fuera de alcance el historial anterior.
    let d3 = vol.appendingPathComponent("H3", isDirectory: true)
    try fm.createDirectory(at: d3, withIntermediateDirectories: false)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 12, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let foto = d3.appendingPathComponent("Foto.png")
    try rep.representation(using: .png, properties: [:])!.write(to: foto)
    let acta = d3.appendingPathComponent("Acta.txt")
    try dxEscribir(acta, "acta")
    var hist3 = [[Traslado]]()
    var reh3 = [[Traslado]]()
    let previa = ej(.renombrar("Acta 1.txt"), [acta])
    Operaciones.anotarHistorial(.renombrar("Acta 1.txt"), previa, historial: &hist3, rehacer: &reh3)
    let acta1 = d3.appendingPathComponent("Acta 1.txt")
    for (nombre, accion, urls) in [
      ("comprimir", AccionArchivo.comprimir, [acta1]), ("crear PDF", .pdf, [foto]),
      ("convertir", .jpeg, [foto]), ("girar", .girar, [foto]),
    ] {
      let antes = dxNombres(d3)
      let r = ej(.accion(accion), urls)
      Operaciones.anotarHistorial(.accion(accion), r, historial: &hist3, rehacer: &reh3)
      let creado = r.destinos.first.map { dxNombres(d3).contains($0.lastPathComponent) } == true
      let entrada = hist3.last ?? []
      let u = ej(.deshacer(entrada), [])
      Operaciones.anotarHistorial(.deshacer(entrada), u, historial: &hist3, rehacer: &reh3)
      verificar(
        r.errores.isEmpty && creado && u.errores.isEmpty && dxNombres(d3) == antes,
        "V13-3: ⌘Z tras \(nombre) deshace lo creado y no la operación anterior · "
          + "antes \(antes.sorted()), ahora \(dxNombres(d3).sorted()), errores \(r.errores + u.errores)")
    }
    Papelera.simularSinPapelera = true
    let rz = ej(.accion(.comprimir), [acta1])
    Operaciones.anotarHistorial(.accion(.comprimir), rz, historial: &hist3, rehacer: &reh3)
    let uz = ej(.deshacer(hist3.last ?? []), [])
    Papelera.simularSinPapelera = false
    verificar(
      rz.destinos.count == 1 && !uz.errores.isEmpty && rz.destinos.allSatisfy(Operaciones.existeEnDisco),
      "V13-3: Sin Papelera, deshacer una compresión falla y no borra el ZIP, igual que otra creación")
    let o3 = base.appendingPathComponent("H3 origen", isDirectory: true)
    let dest3 = base.appendingPathComponent("H3 destino", isDirectory: true)
    try dxEscribir(dest3.appendingPathComponent("Informe.txt"), "viejo")
    try dxEscribir(dest3.appendingPathComponent("Causa/de antes.txt"), "de antes")
    try dxEscribir(dest3.appendingPathComponent("Carta.txt"), "vieja")
    try dxEscribir(o3.appendingPathComponent("Informe.txt"), "nuevo")
    try dxEscribir(o3.appendingPathComponent("Causa/nuevo.txt"), "nuevo")
    try dxEscribir(o3.appendingPathComponent("Carta.txt"), "nueva")
    for (nombre, op, item) in [
      ("Reemplazar al copiar", Operacion.copiar(dest3), "Informe.txt"),
      ("Combinar al mover", .mover(dest3), "Causa"), ("Reemplazar al mover", .mover(dest3), "Carta.txt"),
    ] {
      let otro = d3.appendingPathComponent("Otro \(nombre).txt")
      try dxEscribir(otro, "otro")
      let ren = ej(.renombrar("Otro renombrado \(nombre).txt"), [otro])
      Operaciones.anotarHistorial(.renombrar(""), ren, historial: &hist3, rehacer: &reh3)
      reh3.append(ren.cambios)
      let r = ej(op, [o3.appendingPathComponent(item)], .reemplazar)
      Operaciones.anotarHistorial(op, r, historial: &hist3, rehacer: &reh3)
      verificar(
        ren.errores.isEmpty && r.errores.isEmpty && hist3.isEmpty && reh3.isEmpty,
        "V13-3: Tras \(nombre), ⌘Z no alcanza la operación anterior · "
          + "historial \(hist3.count), rehacer \(reh3.count), errores \(r.errores)")
    }

    // 5. Deshacer con fallos parciales: lo revertido pasa a Rehacer y queda solo lo que falta.
    let d5 = base.appendingPathComponent("D5", isDirectory: true)
    let s1 = d5.appendingPathComponent("s1.txt")
    let s2 = d5.appendingPathComponent("s2.txt")
    try dxEscribir(s1, "uno")
    try dxEscribir(s2, "dos")
    var hist5 = [[Traslado]]()
    var reh5 = [[Traslado]]()
    let g5 = ej(.carpetaConSeleccion(d5, "Grupo"), [s1, s2])
    Operaciones.anotarHistorial(.carpetaConSeleccion(d5, "Grupo"), g5, historial: &hist5, rehacer: &reh5)
    try dxEscribir(s1, "bloqueo")
    let e51 = hist5.last ?? []
    let u51 = ej(.deshacer(e51), [])
    Operaciones.anotarHistorial(.deshacer(e51), u51, historial: &hist5, rehacer: &reh5)
    verificar(
      g5.errores.isEmpty && !u51.errores.isEmpty && dxTexto(s2) == "dos"
        && hist5.count == 1 && hist5[0].count == 2 && reh5.count == 1 && reh5[0].count == 1,
      "V13-5: Un deshacer que se detiene pasa lo revertido a Rehacer y deja en el historial solo lo que falta · "
        + "historial \(hist5.map { $0.count }), rehacer \(reh5.map { $0.count })")
    try fm.removeItem(at: s1)
    let e52 = hist5.last ?? []
    let u52 = ej(.deshacer(e52), [])
    Operaciones.anotarHistorial(.deshacer(e52), u52, historial: &hist5, rehacer: &reh5)
    verificar(
      u52.errores.isEmpty && dxTexto(s1) == "uno" && dxTexto(s2) == "dos"
        && !Operaciones.existeEnDisco(d5.appendingPathComponent("Grupo")) && hist5.isEmpty
        && reh5.count == 2,
      "V13-5: Un segundo ⌘Z completa el deshacer cuando el obstáculo desaparece · errores \(u52.errores)")
    for _ in 0..<2 {
      let e = reh5.last ?? []
      let h = ej(.rehacer(e), [])
      Operaciones.anotarHistorial(.rehacer(e), h, historial: &hist5, rehacer: &reh5)
    }
    verificar(
      dxTexto(d5.appendingPathComponent("Grupo/s1.txt")) == "uno"
        && dxTexto(d5.appendingPathComponent("Grupo/s2.txt")) == "dos" && reh5.isEmpty
        && hist5.count == 2,
      "V13-5: Rehacer los dos tramos vuelve a dejar la carpeta con la selección")

    // 6. Errores que pasaban como éxito.
    // Al mover entre volúmenes, el original que no se puede borrar se informa (copia y original quedan).
    for (nombre, pol, item, esCarpeta) in [
      ("Mover", PoliticaConflicto.omitir, "Poder.txt", false),
      ("Reemplazar al mover", .reemplazar, "Acta.txt", false),
      ("Combinar al mover", .reemplazar, "Causa", true),
    ] {
      let padre = base.appendingPathComponent("D6 \(nombre)", isDirectory: true)
      let destino = vol.appendingPathComponent("D6 \(nombre)", isDirectory: true)
      let o = padre.appendingPathComponent(item, isDirectory: esCarpeta)
      let d = destino.appendingPathComponent(item, isDirectory: esCarpeta)
      let hoja = esCarpeta ? "nuevo.txt" : ""
      try dxEscribir(esCarpeta ? o.appendingPathComponent(hoja) : o, "nuevo")
      try fm.createDirectory(at: destino, withIntermediateDirectories: true)
      if pol == .reemplazar {
        try dxEscribir(esCarpeta ? d.appendingPathComponent("viejo.txt") : d, "viejo")
      }
      let bloqueada = esCarpeta ? o : padre
      permisos(bloqueada, 0o555)
      let r = ej(.mover(destino), [o], pol)
      permisos(bloqueada, 0o755)
      let leer = { (u: URL) in dxTexto(esCarpeta ? u.appendingPathComponent(hoja) : u) }
      let aviso = tr(
        "Se copió «%@», pero el original no se pudo borrar por completo; lo que no se borró sigue en su lugar.", esCarpeta ? hoja : item)
      verificar(
        r.errores.count == 1 && r.errores[0].contains(aviso) && leer(o) == "nuevo"
          && leer(d) == "nuevo" && !r.completados.contains(o),
        "V13-6: \(nombre) entre volúmenes informa que el original no se pudo borrar · errores \(r.errores)")
    }
    // Una mezcla entre volúmenes sigue con los demás archivos aunque un original no se pueda borrar.
    let o6c = base.appendingPathComponent("D6 dos/Causa", isDirectory: true)
    let dest6c = vol.appendingPathComponent("D6 dos", isDirectory: true)
    let d6c = dest6c.appendingPathComponent("Causa", isDirectory: true)
    for n in ["a", "b"] {
      try dxEscribir(o6c.appendingPathComponent(n + ".txt"), "nuevo " + n)
      try dxEscribir(d6c.appendingPathComponent(n + ".txt"), "viejo " + n)
    }
    permisos(o6c, 0o555)
    let r6c = ej(.mover(dest6c), [o6c], .reemplazar)
    permisos(o6c, 0o755)
    verificar(
      dxTexto(d6c.appendingPathComponent("a.txt")) == "nuevo a"
        && dxTexto(d6c.appendingPathComponent("b.txt")) == "nuevo b"
        && dxTexto(o6c.appendingPathComponent("a.txt")) == "nuevo a" && r6c.errores.count == 2
        && !r6c.completados.contains(o6c),
      "V13-6: Una mezcla entre volúmenes sigue con los demás archivos aunque un original no se pueda borrar · "
        + "errores \(r6c.errores)")
    // Con más errores de los que se muestran, el mensaje dice el total.
    let d6 = base.appendingPathComponent("D6 muchos", isDirectory: true)
    let d6dest = base.appendingPathComponent("D6 muchos destino", isDirectory: true)
    var muchos = [URL]()
    for i in 1...8 {
      let u = d6.appendingPathComponent("Escrito \(i).txt")
      try dxEscribir(u, "nuevo")
      try dxEscribir(d6dest.appendingPathComponent("Escrito \(i).txt"), "viejo")
      muchos.append(u)
    }
    let r6 = ej(.copiar(d6dest), muchos)
    let texto6 = Operaciones.textoErrores(r6.errores)
    verificar(
      r6.errores.count == 8 && texto6.contains(tr("Hubo %@ errores en total; aquí se muestran los primeros %@.", "8", "5")),
      "V13-6: Con más errores de los que se muestran, el mensaje dice cuántos fueron · \(texto6)")
    // Un origen que una mezcla deja a medias no cuenta como completado.
    let d6m = base.appendingPathComponent("D6 mezcla", isDirectory: true)
    let o6m = d6m.appendingPathComponent("A/Carpeta", isDirectory: true)
    try dxEscribir(o6m.appendingPathComponent("X/x.txt"), "dentro")
    try dxEscribir(o6m.appendingPathComponent("ok.txt"), "ok")
    try dxEscribir(d6m.appendingPathComponent("B/Carpeta/X"), "archivo")
    let r6m = ej(.mover(d6m.appendingPathComponent("B", isDirectory: true)), [o6m], .reemplazar)
    verificar(
      r6m.errores.count == 1 && Operaciones.existeEnDisco(o6m) && !r6m.completados.contains(o6m),
      "V13-6: Un origen que la mezcla dejó a medias no cuenta como completado · completados \(r6m.completados.count)")

    // 7. Tras copiar entre volúmenes se borra del origen solo lo que se copió.
    let grande = Data(repeating: 0x47, count: 8 << 20)
    for (nombre, pol, item, previo) in [
      ("Mover", PoliticaConflicto.omitir, "Expediente", nil as String?),
      ("Combinar al mover", .reemplazar, "Causa", "carpeta"),
      ("Reemplazar al mover", .reemplazar, "Lote.rtfd", "archivo"),
    ] {
      let padre = base.appendingPathComponent("D7 \(nombre)", isDirectory: true)
      let destino = vol.appendingPathComponent("D7 \(nombre)", isDirectory: true)
      let o = padre.appendingPathComponent(item, isDirectory: true)
      // En la mezcla, la subcarpeta «Sub» es la que se copia y luego se borra del origen.
      let carpetaCopiada = previo == "carpeta" ? o.appendingPathComponent("Sub", isDirectory: true) : o
      try fm.createDirectory(at: carpetaCopiada, withIntermediateDirectories: true)
      try grande.write(to: carpetaCopiada.appendingPathComponent("grande.bin"))
      try dxEscribir(carpetaCopiada.appendingPathComponent("chico.txt"), "chico")
      try fm.createDirectory(at: destino, withIntermediateDirectories: true)
      if previo == "carpeta" { try dxEscribir(destino.appendingPathComponent("Causa/otro.txt"), "otro") }
      if previo == "archivo" { try dxEscribir(destino.appendingPathComponent("Lote.rtfd"), "archivo") }
      let tardio = carpetaCopiada.appendingPathComponent("tardío.txt")
      var llego = false
      let r = ej(
        .mover(destino), [o], pol,
        alAvanzar: { _, bytes, _ in
          guard !llego, bytes > 0 else { return }
          llego = (try? Data("tardío".utf8).write(to: tardio)) != nil
        })
      let copiada =
        previo == "carpeta" ? destino.appendingPathComponent("Causa/Sub") : destino.appendingPathComponent(item)
      // Lo que llegó no es un fallo al borrar: solo el traslado simple lo informa, con lo que pasó.
      let esperados =
        previo == nil
        ? [item + " · " + tr("Se copió «%@», pero en el original quedaron elementos que llegaron durante la copia.", item)]
        : []
      verificar(
        llego && dxTexto(tardio) == "tardío" && dxTexto(copiada.appendingPathComponent("chico.txt")) == "chico"
          && r.errores == esperados
          && dxBytes(copiada.appendingPathComponent("grande.bin")) == Int64(grande.count)
          && !r.completados.contains(o),
        "V13-7: \(nombre) entre volúmenes no borra lo que llegó al origen durante la copia · "
          + "llegó \(llego), sigue \(dxTexto(tardio) ?? "no"), errores \(r.errores)")
    }

    // 1. Copias interrumpidas: nunca queda un parcial con el nombre real ni se pisa lo que aparezca.
    let d1 = base.appendingPathComponent("D1", isDirectory: true)
    let archivo1 = d1.appendingPathComponent("Audiencia.mov")
    let carpeta1 = d1.appendingPathComponent("Expediente", isDirectory: true)
    try fm.createDirectory(at: carpeta1, withIntermediateDirectories: true)
    try Data(repeating: 0x41, count: 32 << 20).write(to: archivo1)
    try dxEscribir(carpeta1.appendingPathComponent("a.txt"), "a")
    try Data(repeating: 0x42, count: 32 << 20).write(to: carpeta1.appendingPathComponent("b.bin"))
    for (nombre, item) in [("archivo", archivo1), ("carpeta", carpeta1)] {
      // La limpieza tampoco puede hacerse, como con la red cortada: la carpeta de destino deja de aceptar cambios.
      let destino = vol.appendingPathComponent("D1 \(nombre)", isDirectory: true)
      try fm.createDirectory(at: destino, withIntermediateDirectories: false)
      var cortar = false
      let r = ej(
        .copiar(destino), [item], cancelado: { cortar },
        alAvanzar: { _, bytes, _ in
          guard !cortar, bytes > 0 else { return }
          permisos(destino, 0o555)
          cortar = true
        })
      permisos(destino, 0o755)
      verificar(
        cortar && r.cambios.isEmpty
          && !Operaciones.existeEnDisco(destino.appendingPathComponent(item.lastPathComponent)),
        "V13-1: Una copia (\(nombre)) interrumpida sin poder limpiar no deja nada con el nombre real · "
          + "destino \(dxNombres(destino).sorted())")
    }
    for (nombre, item) in [("archivo", archivo1), ("carpeta", carpeta1)] {
      let destino = vol.appendingPathComponent("D1 ocupado \(nombre)", isDirectory: true)
      try fm.createDirectory(at: destino, withIntermediateDirectories: false)
      let real = destino.appendingPathComponent(item.lastPathComponent)
      var ocupado = false
      let r = ej(
        .copiar(destino), [item],
        alAvanzar: { _, bytes, _ in
          guard !ocupado, bytes > 0 else { return }
          let fd = open(real.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
          if fd >= 0 {
            _ = write(fd, "ocupante", 8)
            close(fd)
            ocupado = true
          }
        })
      verificar(
        ocupado && dxTexto(real) == "ocupante" && !r.errores.isEmpty && r.cambios.isEmpty
          && dxNombres(destino) == [item.lastPathComponent],
        "V13-1: Terminar una copia (\(nombre)) no pisa lo que apareció con su nombre mientras tanto · "
          + "ocupado \(ocupado), destino \(dxNombres(destino).sorted()), errores \(r.errores)")
    }
    dxDesmontar(vol)
  }
}
