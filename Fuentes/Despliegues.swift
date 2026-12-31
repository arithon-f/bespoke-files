// SPDX-License-Identifier: MIT
import AppKit

extension Entrada {
  var desplegable: Bool { carpeta && !esAlias && !esEnlace && !esPaquete }
}

/// Junta los avisos de cambios de una carpeta en una sola relectura. Con cambios que no paran se relee cada
/// cierto rato en vez de esperar a que terminen, más espaciado cuanto más tarda la carpeta en leerse.
final class Relectura {
  private var tarea: DispatchWorkItem?
  private(set) var libreDesde = Date.distantPast
  func pedir(_ releer: @escaping () -> Void) {
    guard tarea == nil else { return }
    let t = DispatchWorkItem { [weak self] in
      self?.tarea = nil
      releer()
    }
    tarea = t
    DispatchQueue.main.asyncAfter(
      deadline: .now() + max(0.18, libreDesde.timeIntervalSinceNow), execute: t)
  }
  func leida(en segundos: TimeInterval) { libreDesde = Date().addingTimeInterval(min(3, segundos * 2)) }
  func cancelar() {
    tarea?.cancel()
    tarea = nil
  }
}

/// Solo se leen los directorios abiertos por el usuario. La lista raíz, las búsquedas y la
/// cuadrícula conservan sus propias entradas. Cada lectura entrega datos a su rama original.
final class Despliegues {
  private final class Rama {
    var hijos = [Entrada]()
    var leyendo = false
    var repetir = false
    var vigilancia: DispatchSourceFileSystemObject?
    let relectura = Relectura()
    deinit {
      vigilancia?.cancel()
      relectura.cancelar()
    }
  }
  private var ramas = [URL: Rama]()
  private var restaurar = Set<URL>()
  private var niveles = [Int]()
  private var cola = nuevaCola()
  private static func nuevaCola() -> OperationQueue {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 4
    q.qualityOfService = .userInitiated
    return q
  }
  var abiertas: Set<URL> { Set(ramas.keys).union(restaurar) }
  var cargando: Bool { ramas.values.contains { $0.leyendo } }
  func pendiente(_ u: URL) -> Bool {
    ramas.contains { $0.value.leyendo && u.path.hasPrefix($0.key.path + "/") }
  }
  func abierta(_ u: URL) -> Bool { ramas[u] != nil }
  func leyendo(_ u: URL) -> Bool { ramas[u]?.leyendo == true }
  func ocultarNiveles() { niveles.removeAll(keepingCapacity: true) }
  func nivel(_ i: Int) -> Int { niveles.indices.contains(i) ? niveles[i] : 0 }

  func reiniciar(_ anteriores: Set<URL> = []) {
    cola.cancelAllOperations()
    // Una lectura detenida en un servidor que no responde no ocupa los cupos de la carpeta siguiente.
    if cola.operationCount > 0 { cola = Self.nuevaCola() }
    ramas.removeAll()
    niveles.removeAll()
    restaurar = anteriores
  }

  func alternar(_ e: Entrada, en n: Navegador) {
    guard n.permiteDesplegar, e.desplegable, !n.detenido else { return }
    let u = e.url
    if ramas.removeValue(forKey: u) != nil {
      let prefijo = u.path + "/"
      restaurar = restaurar.filter { !$0.path.hasPrefix(prefijo) }
      if n.seleccion.contains(where: { $0.path.hasPrefix(prefijo) }) {
        n.seleccion.insert(u)
      }
    } else {
      ramas[u] = Rama()
      leer(u, en: n, solicitado: true)
    }
    n.filtrar()
  }

  func ordenar(_ vista: Presentacion) {
    for rama in ramas.values { rama.hijos = vista.ordenar(rama.hijos) }
  }

  func refrescar(en n: Navegador, silenciosa: Bool = false) {
    for url in ramas.keys { leer(url, en: n, silenciosa: silenciosa) }
  }

  func filas(_ originales: [Entrada], en n: Navegador) -> [Entrada] {
    ocultarNiveles()
    guard n.permiteDesplegar, !ramas.isEmpty || !restaurar.isEmpty else { return originales }
    var resultado = [Entrada]()
    var vigentes = Set<URL>()
    func agregar(_ entradas: [Entrada], _ nivel: Int) {
      for e in entradas {
        resultado.append(e)
        niveles.append(nivel)
        guard e.desplegable else { continue }
        if restaurar.remove(e.url) != nil {
          ramas[e.url] = Rama()
          leer(e.url, en: n)
        }
        if let rama = ramas[e.url] {
          vigentes.insert(e.url)
          agregar(rama.hijos, nivel + 1)
        }
      }
    }
    agregar(originales, 0)
    ramas = ramas.filter { vigentes.contains($0.key) }
    if !n.esperando, !ramas.values.contains(where: { $0.leyendo }) { restaurar.removeAll() }
    return resultado
  }

  private func leer(
    _ u: URL, en n: Navegador, solicitado: Bool = false, silenciosa: Bool = false
  ) {
    guard let rama = ramas[u] else { return }
    if rama.leyendo { rama.repetir = true; return }
    rama.leyendo = true
    let ocultos = n.ocultos
    let orden = n.vista
    let previos = silenciosa ? rama.hijos : nil
    cola.addOperation { [weak n, weak rama] in
      guard rama != nil else { return }
      let inicio = Date()
      let fd = open(u.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
      let fallo = errno
      // Vigilar antes de leer: lo que cambie mientras tanto deja pedida otra lectura.
      let fuente = fd < 0 ? nil : DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
      fuente?.setCancelHandler { close(fd) }
      fuente?.setEventHandler { [weak n, weak rama] in
        rama?.relectura.pedir { [weak n, weak rama] in
          guard let n, let rama, n.despliegues.ramas[u] === rama else { return }
          n.despliegues.leer(u, en: n)
        }
      }
      fuente?.resume()
      let previa = silenciosa ? Nube.impedirDescargas() : nil
      let resultado = Result { () -> [Entrada] in
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(fallo)) }
        return orden.ordenar(try Entrada.leer(resuelta: u, ocultos: ocultos))
      }
      if let previa { Nube.restaurarDescargas(previa) }
      let igual = previos != nil && (try? resultado.get()) == previos
      DispatchQueue.main.async { [weak n, weak rama] in
        guard let n, !n.detenido, let rama, n.despliegues.ramas[u] === rama else {
          fuente?.cancel()
          return
        }
        rama.leyendo = false
        rama.relectura.leida(en: Date().timeIntervalSince(inicio))
        switch resultado {
        case .success(let hijos):
          rama.vigilancia?.cancel()
          rama.vigilancia = fuente
          if n.ocultos == ocultos {
            if !igual { rama.hijos = n.vista == orden ? hijos : n.vista.ordenar(hijos) }
          } else { rama.repetir = true }
        case .failure(let error):
          fuente?.cancel()
          n.despliegues.ramas[u] = nil
          if solicitado && n.permiteDesplegar { avisar(error.localizedDescription) }
        }
        if rama.repetir {
          rama.repetir = false
          n.despliegues.leer(u, en: n)
        }
        if !igual { n.filtrar() }
      }
    }
  }
}

extension Navegador {
  var permiteDesplegar: Bool {
    !vista.iconos && consulta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !Papelera.esPapelera(url)
  }

  /// Un padre ya incluye a sus descendientes al copiar, mover, comprimir o borrar el lote.
  var seleccionSinDescendientes: [URL] {
    guard permiteDesplegar, seleccion.count > 1, !despliegues.abiertas.isEmpty else {
      return seleccionOrdenada
    }
    var limite: Int?
    var resultado = [URL]()
    for (i, e) in visibles.enumerated() {
      if let nivel = limite, despliegues.nivel(i) > nivel { continue }
      limite = nil
      if seleccion.contains(e.url) {
        resultado.append(e.url)
        if e.desplegable { limite = despliegues.nivel(i) }
      }
    }
    return resultado
  }
}
