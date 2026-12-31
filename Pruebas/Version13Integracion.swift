// SPDX-License-Identifier: MIT
import AppKit

extension Pruebas {
  static func probarVersion13Integracion() throws {
    let nombreSuite = suite + ".v13i"
    let valores = UserDefaults(suiteName: nombreSuite)!
    defer { valores.removePersistentDomain(forName: nombreSuite) }

    // Una operación cancelada mientras espera su turno en la cola también libera su ventana.
    let dir = raiz.appendingPathComponent("V13Cancelada", isDirectory: true)
    let destino = dir.appendingPathComponent("Destino", isDirectory: true)
    try fm.createDirectory(at: destino, withIntermediateDirectories: true)
    let doc = dir.appendingPathComponent("doc.txt")
    try Data("x".utf8).write(to: doc)
    let n = Navegador(dir, prefs: Preferencias(valores))
    n.entrar()
    esperar(n)
    let cola = ColaOperaciones.compartida
    let paso = DispatchSemaphore(value: 0)
    let tapon = cola.encolar(titulo: "V13I", total: 1) { _ in paso.wait() }
    n.ejecutar(.copiar(destino), [doc])
    func girar(_ s: TimeInterval, hasta: () -> Bool) {
      let limite = Date().addingTimeInterval(s)
      while !hasta() && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    var copia: TareaOperacion?
    girar(2) {
      copia = cola.tareas.first { $0 !== tapon && $0.estado == .enCola }
      return copia != nil
    }
    copia?.cancelar()
    paso.signal()
    girar(3) { !n.transferencia }
    verificar(
      copia != nil && !n.transferencia
        && !fm.fileExists(atPath: destino.appendingPathComponent("doc.txt").path),
      "V13: una operación cancelada antes de empezar libera su ventana y no copia nada · tarea \(String(describing: copia?.estado)), transferencia \(n.transferencia), tapón \(tapon.estado), tareas \(cola.tareas.map { $0.titulo })")
  }
}
