// SPDX-License-Identifier: MIT
import Foundation

/// Calcula de forma asíncrona el tamaño real de paquetes (.app, .rtfd) y, cuando el usuario
/// activa «Calcular todos los tamaños», también de carpetas locales. Nunca recorre unidades
/// remotas ni cuentas de nube, ni dispara descargas.
final class CalculadorTamanos {
  static let compartido = CalculadorTamanos()
  /// Un tamaño es provisional: los cambios en subcarpetas no tocan la fecha de la carpeta, así que al
  /// volver a entrar se mide de nuevo si tiene más de este tiempo, y con ⌘R siempre.
  static let vigencia: TimeInterval = 120
  private struct Medida {
    var bytes: Int64?
    var fecha: Date
    var medida: Date
  }
  /// Medición pedida por una o varias ventanas; se abandona cuando ninguna la espera.
  private final class Pedido {
    var oyentes = [ObjectIdentifier: () -> Void]()
    weak var operacion: Operation?
  }
  private struct Dueno {
    var epoca = 0
    var desde = Date.distantPast
  }
  private let candado = NSLock()
  private var medidas = [String: Medida]()
  private var enCurso = [String: Pedido]()
  private var duenos = [ObjectIdentifier: Dueno]()
  private let colaPedidos = DispatchQueue(label: "com.arithon.archivos.tamanos.pedidos", qos: .utility)
  private let cola: OperationQueue = {
    let q = OperationQueue()
    q.name = "com.arithon.archivos.tamanos"
    q.maxConcurrentOperationCount = 2
    q.qualityOfService = .utility
    return q
  }()

  static func elegible(_ e: Entrada) -> Bool {
    guard e.carpeta || e.esPaquete else { return false }
    guard !e.remota, !e.esEnlace, !e.esAlias, e.nube != .enNube, e.url.path != "/" else { return false }
    return e.esPaquete || Nube.raiz(de: e.url) == nil
  }

  func tamanoEnCache(_ e: Entrada) -> Int64? { candado.withLock { medidas[e.clave]?.bytes } }

  /// Último tamaño conocido; si falta o ya no es vigente lo mide y avisa solo si cambió.
  @discardableResult
  func tamano(para e: Entrada, dueno: AnyObject? = nil, alListo: @escaping () -> Void) -> Int64? {
    guard Self.elegible(e) else { return nil }
    return candado.withLock { pedir(e, ObjectIdentifier(dueno ?? self), .high, alListo) }
  }

  /// Mide todo lo que falte de una lista, sin ocupar el hilo que lo pide.
  func medir(
    _ entradas: [Entrada], carpetas: Bool, dueno: AnyObject, alListo: @escaping () -> Void
  ) {
    let id = ObjectIdentifier(dueno)
    let epoca = candado.withLock { duenos[id]?.epoca ?? 0 }
    colaPedidos.async {
      for e in entradas where (e.esPaquete || (carpetas && e.carpeta)) && Self.elegible(e) {
        let sigue = self.candado.withLock { () -> Bool in
          guard self.duenos[id]?.epoca ?? 0 == epoca else { return false }
          _ = self.pedir(e, id, .normal, alListo)
          return true
        }
        if !sigue { return }
      }
    }
  }

  /// Con el candado tomado.
  private func pedir(
    _ e: Entrada, _ id: ObjectIdentifier, _ prioridad: Operation.QueuePriority,
    _ alListo: @escaping () -> Void
  ) -> Int64? {
    let k = e.clave
    let previa = medidas[k]
    if let previa, previa.fecha == e.fecha, previa.medida >= duenos[id]?.desde ?? .distantPast {
      return previa.bytes
    }
    if let pedido = enCurso[k] {
      pedido.oyentes[id] = alListo
      if prioridad == .high { pedido.operacion?.queuePriority = .high }
      return previa?.bytes
    }
    let pedido = Pedido()
    pedido.oyentes[id] = alListo
    let url = e.url, fecha = e.fecha
    let operacion = BlockOperation { [weak self] in
      guard let self else { return }
      let abandonado = { self.candado.withLock { pedido.oyentes.isEmpty } }
      guard !abandonado() else { return }
      let inicio = Date()
      let total = Operaciones.esRaizDeVolumen(url) ? nil : Self.calcularSincrono(url, cancelado: abandonado)
      let avisos = self.candado.withLock { () -> [() -> Void] in
        guard !pedido.oyentes.isEmpty else { return [] }
        self.enCurso[k] = nil
        let anterior = self.medidas[k]?.bytes
        self.medidas[k] = Medida(bytes: total, fecha: fecha, medida: inicio)
        self.recortar()
        return anterior == total ? [] : Array(pedido.oyentes.values)
      }
      if !avisos.isEmpty { DispatchQueue.main.async { avisos.forEach { $0() } } }
    }
    operacion.queuePriority = prioridad
    pedido.operacion = operacion
    enCurso[k] = pedido
    cola.addOperation(operacion)
    return previa?.bytes
  }
  private func recortar() {
    guard medidas.count > 60_000 else { return }
    let mitad = medidas.values.map(\.medida).sorted()[30_000]
    medidas = medidas.filter { $0.value.medida > mitad }
  }

  static func calcularSincrono(_ raiz: URL, cancelado: () -> Bool = { false }) -> Int64? {
    let previa = Nube.impedirDescargas()
    defer { Nube.restaurarDescargas(previa) }
    let claves: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
    // Una carpeta que solo está en la nube no se lista: sin ella el total no es real y no se muestra.
    var parcial = false
    guard
      let en = FileManager.default.enumerator(
        at: raiz, includingPropertiesForKeys: Array(claves), options: [],
        errorHandler: { _, e in
          if Navegador.errorPOSIX(e) == EDEADLK { parcial = true }
          return !parcial
        })
    else { return nil }
    var total: Int64 = 0
    var pasos = 0
    for case let u as URL in en {
      pasos += 1
      if pasos % 128 == 0 && cancelado() { return nil }
      let v = try? u.resourceValues(forKeys: claves)
      if v?.isDirectory != true && v?.isSymbolicLink != true {
        total += Int64(v?.fileSize ?? 0)
      }
    }
    return cancelado() || parcial ? nil : total
  }

  /// La ventana entra a otra carpeta: deja de esperar lo pendiente y da por provisional lo antiguo.
  func cancelarPendientes(de dueno: AnyObject) {
    olvidar(dueno, desde: Date().addingTimeInterval(-Self.vigencia))
  }
  /// ⌘R: todo lo que muestre esta ventana se vuelve a medir.
  func renovar(de dueno: AnyObject) { olvidar(dueno, desde: Date()) }
  private func olvidar(_ dueno: AnyObject, desde: Date) {
    let id = ObjectIdentifier(dueno)
    candado.withLock {
      duenos[id, default: Dueno()].epoca += 1
      duenos[id]?.desde = desde
      for (k, pedido) in enCurso where pedido.oyentes.removeValue(forKey: id) != nil {
        if pedido.oyentes.isEmpty { enCurso[k] = nil }
      }
    }
  }

  func limpiar() {
    candado.withLock {
      enCurso.values.forEach { $0.oyentes = [:] }
      enCurso = [:]
      medidas = [:]
    }
  }
}
