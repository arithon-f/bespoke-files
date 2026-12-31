// SPDX-License-Identifier: MIT
import Darwin
import Foundation

extension Pruebas {
  // Un temporal que no se pudo quitar al fallar una copia se reintenta solo, sin esperar al
  // inicio siguiente ni a que se vuelva a montar el volumen.
  static func probarReintentosLimpieza() throws {
    let base = raiz.appendingPathComponent("Reintentos", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let registroAnterior = TemporalCopia.registro
    TemporalCopia.registro = base.appendingPathComponent("registro", isDirectory: true)
    defer { TemporalCopia.registro = registroAnterior }
    var espacio: TemporalCopia? = try TemporalCopia(para: base.appendingPathComponent("final.bin"))
    let carpeta = espacio!.carpeta
    let contenido = espacio!.contenido
    try dxEscribir(contenido, "parcial")
    _ = lchflags(contenido.path, UInt32(UF_IMMUTABLE))
    espacio = nil
    let quedo = Operaciones.existeEnDisco(carpeta) && dxNombres(TemporalCopia.registro).count == 1
    _ = lchflags(contenido.path, 0)
    let inicio = Date()
    // La ficha se quita justo después de la carpeta.
    while Operaciones.existeEnDisco(carpeta) || !dxNombres(TemporalCopia.registro).isEmpty,
      Date().timeIntervalSince(inicio) < 6
    {
      Thread.sleep(forTimeInterval: 0.1)
    }
    verificar(
      quedo && !Operaciones.existeEnDisco(carpeta) && dxNombres(TemporalCopia.registro).isEmpty
        && dxNombres(base) == ["registro"],
      "Un temporal que no se pudo quitar se retira solo al liberarse · quedó \(quedo), restos \(dxNombres(base).sorted())")
  }
}
