// SPDX-License-Identifier: MIT
import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

final class Miniaturas {
  static let compartido = Miniaturas()
  private let cache = NSCache<NSString, NSImage>()
  // Recursivo: QuickLook podría avisar en el mismo hilo que pide o cancela.
  private let candado = NSRecursiveLock()
  private let maxConcurrentes = 6
  private let maxPendientes = 60
  /// Una miniatura pedida y las ventanas que la esperan; sin ninguna, se cancela.
  private final class Pedido {
    let clave: String, url: URL, lado: Int
    var oyentes = [ObjectIdentifier: () -> Void]()
    var solicitud: QLThumbnailGenerator.Request?
    init(_ clave: String, _ url: URL, _ lado: Int) {
      self.clave = clave
      self.url = url
      self.lado = lado
    }
  }
  private var enCurso = [String: Pedido]()
  private var pendientes = [Pedido]()
  private var fallidas = Set<String>()

  init() {
    // Por peso y no por cantidad: tiene que caber todo lo que se dibuja a la vez en todas las ventanas,
    // o cada miniatura nueva expulsaría una visible. Alcanza para 2.048 de 64 puntos.
    cache.totalCostLimit = 128 << 20
  }

  // Solo imágenes reales (sin PDF, videos ni archivos en la nube), usada en modo lista.
  static func esImagen(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    guard !ext.isEmpty, let tipo = UTType(filenameExtension: ext) else { return false }
    if tipo.conforms(to: .pdf) { return false }
    return tipo.conforms(to: .image)
  }

  // Solo fotos y videos: nunca PDFs, Office, texto ni archivos solo en la nube.
  static func esFotoOVideo(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    guard !ext.isEmpty, let tipo = UTType(filenameExtension: ext) else { return false }
    if tipo.conforms(to: .pdf) { return false }
    return tipo.conforms(to: .image) || tipo.conforms(to: .movie) || tipo.conforms(to: .video)
  }

  func imagen(
    para entrada: Entrada, tamano: CGFloat, soloImagenes: Bool = false, dueno: AnyObject? = nil,
    alListo: @escaping () -> Void
  ) -> NSImage? {
    let cumpleTipo = soloImagenes ? Self.esImagen(entrada.url) : Self.esFotoOVideo(entrada.url)
    guard !entrada.carpeta, !entrada.esAlias, !entrada.esEnlace, !entrada.esPaquete,
      entrada.nube != .enNube, cumpleTipo, !entrada.remota
    else { return nil }
    let lado = max(48, min(128, Int((tamano / 16).rounded() * 16)))
    let clave = "\(entrada.clave)|\(Int(entrada.fecha.timeIntervalSince1970))|\(lado)"
    if let guardada = cache.object(forKey: clave as NSString) { return guardada }

    let id = ObjectIdentifier(dueno ?? self)
    candado.lock()
    defer { candado.unlock() }
    if let pedido = enCurso[clave] ?? pendientes.first(where: { $0.clave == clave }) {
      pedido.oyentes[id] = alListo
      return nil
    }
    if fallidas.contains(clave) { return nil }
    let pedido = Pedido(clave, entrada.url, lado)
    pedido.oyentes[id] = alListo
    if enCurso.count < maxConcurrentes {
      lanzar(pedido)
    } else {
      // El tope es por ventana: una con muchas fotos no deja a otra sin las suyas.
      let suyos = pendientes.indices.filter { pendientes[$0].oyentes[id] != nil }
      if suyos.count >= maxPendientes { soltar(pendientes[suyos[0]], id) }
      pendientes.append(pedido)
    }
    return nil
  }

  /// Con el candado tomado, como `soltar` y `seguir`.
  private func lanzar(_ pedido: Pedido) {
    let req = QLThumbnailGenerator.Request(
      fileAt: pedido.url, size: CGSize(width: pedido.lado, height: pedido.lado), scale: 2,
      representationTypes: .thumbnail)
    pedido.solicitud = req
    enCurso[pedido.clave] = pedido
    QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, error in
      guard let self else { return }
      self.candado.lock()
      var avisos = [() -> Void]()
      if let img = rep?.nsImage {
        let peso = rep.map { $0.cgImage.bytesPerRow * $0.cgImage.height } ?? 0
        self.cache.setObject(img, forKey: pedido.clave as NSString, cost: peso)
        avisos = Array(pedido.oyentes.values)
      } else if !pedido.oyentes.isEmpty && !Self.esCancelacion(error) {
        if self.fallidas.count > 1000 { self.fallidas.removeAll() }
        self.fallidas.insert(pedido.clave)
      }
      if self.enCurso[pedido.clave] === pedido { self.enCurso[pedido.clave] = nil }
      self.seguir()
      self.candado.unlock()
      if !avisos.isEmpty { DispatchQueue.main.async { avisos.forEach { $0() } } }
    }
  }
  private func seguir() {
    while enCurso.count < maxConcurrentes, !pendientes.isEmpty { lanzar(pendientes.removeFirst()) }
  }
  private func soltar(_ pedido: Pedido, _ id: ObjectIdentifier) {
    guard pedido.oyentes.removeValue(forKey: id) != nil, pedido.oyentes.isEmpty else { return }
    pendientes.removeAll { $0 === pedido }
    if enCurso[pedido.clave] === pedido { enCurso[pedido.clave] = nil }
    if let req = pedido.solicitud { QLThumbnailGenerator.shared.cancel(req) }
  }

  private static func esCancelacion(_ error: Error?) -> Bool {
    guard let ns = error as NSError? else { return false }
    if ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError { return true }
    if ns.domain == QLThumbnailErrorDomain && ns.code == QLThumbnailError.requestCancelled.rawValue {
      return true
    }
    return false
  }

  /// La ventana ya no muestra lo que pidió; lo que esperan las demás sigue.
  func cancelarPendientes(de dueno: AnyObject) {
    let id = ObjectIdentifier(dueno)
    candado.withLock {
      for pedido in Array(enCurso.values) + pendientes { soltar(pedido, id) }
      seguir()
    }
  }
}
