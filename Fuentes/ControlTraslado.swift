// SPDX-License-Identifier: MIT
import Darwin
import Foundation

/// Identifica ambos extremos de un traslado entre volúmenes. El nombre por sí solo no
/// acredita que un original siga siendo el que se leyó o que la copia siga disponible.
final class ControlTraslado {
  struct Nodo: Equatable {
    let dispositivo: dev_t
    let numero: ino_t
    let tipo: mode_t
    let bytes: off_t
    let segundos: Int
    let nanos: Int

    init(_ url: URL) throws {
      var st = stat()
      guard lstat(url.path, &st) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
      dispositivo = st.st_dev
      numero = st.st_ino
      tipo = st.st_mode & S_IFMT
      // Las carpetas cambian al quitar cada hijo. rmdir conservará lo que llegue después.
      bytes = tipo == S_IFDIR ? 0 : st.st_size
      segundos = tipo == S_IFDIR ? 0 : st.st_mtimespec.tv_sec
      // Al microsegundo: un servidor puede redondear las fechas a 100 ns al releerlas.
      nanos = tipo == S_IFDIR ? 0 : st.st_mtimespec.tv_nsec / 1000 * 1000
    }
  }

  private var pares = [String: (original: Nodo, copia: Nodo)]()
  func registrar(_ origen: URL, antes: Nodo, copia: URL) throws {
    let despues = try Nodo(origen)
    let duplicado = try Nodo(copia)
    guard despues == antes, antes.tipo == duplicado.tipo, antes.bytes == duplicado.bytes else {
      throw Fallo(tr("El elemento cambió durante el traslado. Se conservó el original."))
    }
    pares[origen.path] = (antes, duplicado)
  }

  func verificar(_ origen: URL, copia: URL) throws -> mode_t {
    guard let par = pares[origen.path],
      try Nodo(origen) == par.original, try Nodo(copia) == par.copia
    else {
      throw Fallo(tr("El elemento cambió durante el traslado. Se conservó el original."))
    }
    return par.original.tipo
  }

  // copyfile conserva la modificación, pero no siempre la creación al cruzar volúmenes.
  // Cambiar solo este atributo donde el sistema de archivos lo permita, sin seguir enlaces.
  static func conservarCreacion(_ origen: URL, en destino: URL) {
    var st = stat()
    guard lstat(origen.path, &st) == 0, st.st_birthtimespec.tv_sec > 0 else { return }
    var atributos = attrlist()
    atributos.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    atributos.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
    var fecha = st.st_birthtimespec
    _ = setattrlist(
      destino.path, &atributos, &fecha, MemoryLayout<timespec>.size, UInt32(FSOPT_NOFOLLOW))
  }
}
