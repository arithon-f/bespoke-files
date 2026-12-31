// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UserNotifications

enum EstadoTarea: Equatable {
  case enCola, ejecutando, cancelando, completada, cancelada, fallida
  var activa: Bool { self == .enCola || self == .ejecutando || self == .cancelando }
}

final class TareaOperacion: Identifiable, ObservableObject {
  let id = UUID()
  @Published var titulo: String
  @Published var tituloCompletado: String
  /// Qué pasó, en una frase, cuando el título no basta (cancelada a medias, elementos omitidos).
  @Published var detalle = ""
  /// Todo se omitió: terminó sin hacer nada.
  @Published var sinCambios = false
  @Published var esperaRespuesta = false
  /// Carpeta a la que se copia o se mueve.
  var destino: URL?
  /// Elementos que dejarán su lugar; se atenúan en la lista hasta que la operación termine.
  var salientes = Set<URL>()
  @Published var estado: EstadoTarea = .enCola
  @Published var completados = 0
  @Published var total: Int
  @Published var bytesHechos: Int64 = 0
  @Published var bytesTotales: Int64 {
    didSet {
      candado.lock()
      bytesTotalesProtegidos = max(0, bytesTotales)
      candado.unlock()
    }
  }
  @Published var bytesPorSegundo: Double = 0
  @Published var segundosRestantes: TimeInterval? = nil
  @Published var elementoActual = ""
  @Published var errores = [String]()
  /// Vuelve a pedir solo lo que no llegó. Sirve una vez.
  @Published var reintentar: (() -> Void)?
  /// Solo en el hilo principal.
  var inicio = Date()

  private let candado = NSLock()
  private var _cancelada = false
  private var empezada = false
  private var bytesTotalesProtegidos: Int64
  private var inicioEjecucion: CFAbsoluteTime?
  private var muestras = [(t: CFAbsoluteTime, bytes: Int64)]()
  private var velocidadSuavizada: Double = 0
  private var ultimoRefrescoUI: CFAbsoluteTime = 0
  private var avance: (hechos: Int, bytes: Int64, velocidad: Double, eta: TimeInterval?, elemento: String)?
  private var refrescoProgramado = false

  init(titulo: String, total: Int, bytesTotales: Int64 = 0, tituloCompletado: String? = nil) {
    self.titulo = titulo
    self.tituloCompletado = tituloCompletado ?? titulo
    self.total = max(1, total)
    let seguro = max(0, bytesTotales)
    self.bytesTotales = seguro
    self.bytesTotalesProtegidos = seguro
  }

  var estaCancelada: Bool {
    candado.lock()
    defer { candado.unlock() }
    return _cancelada
  }

  /// Marca el comienzo del trabajo, salvo que ya esté cancelada.
  func empezar() -> Bool {
    candado.lock()
    defer { candado.unlock() }
    empezada = !_cancelada
    return empezada
  }

  func cancelar() {
    candado.lock()
    _cancelada = true
    let sinEmpezar = !empezada
    candado.unlock()
    let aplicar = {
      if self.estado == .enCola || self.estado == .ejecutando {
        // La que no ha empezado queda cancelada de inmediato: al llegar su turno no hará nada.
        self.estado = sinEmpezar ? .cancelada : .cancelando
        self.bytesPorSegundo = 0
        self.segundosRestantes = nil
      }
      ColaOperaciones.compartida.notificar()
      self.redibujarSalientes()
    }
    if Thread.isMainThread { aplicar() } else { DispatchQueue.main.async(execute: aplicar) }
  }

  func redibujarSalientes() {
    guard !salientes.isEmpty else { return }
    Aplicacion.actual?.ventanas.forEach { $0.navegador.panel?.needsDisplay = true }
  }

  /// Resultado definitivo: un refresco del avance que quedó programado ya no lo cambia.
  func terminar(completados hechos: Int, bytes: Int64, errores: [String]) {
    candado.lock()
    avance = nil
    candado.unlock()
    completados = hechos
    bytesHechos = bytes
    self.errores = errores
  }

  var progreso: Double {
    if estado == .completada { return 1 }
    if bytesTotales > 0 { return min(1, max(0, Double(bytesHechos) / Double(bytesTotales))) }
    return min(1, max(0, Double(completados) / Double(max(1, total))))
  }

  var velocidadTexto: String? {
    bytesPorSegundo >= 1 ? Self.formatoVelocidad(bytesPorSegundo) : nil
  }

  var etaTexto: String? {
    guard let s = segundosRestantes, s.isFinite, s >= 0 else { return nil }
    return tr("%@ restantes", Self.formatoETA(s))
  }

  func iniciarMedicion(bytesTotales nuevoTotal: Int64? = nil, instante: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
    candado.lock()
    inicioEjecucion = instante
    muestras = [(instante, 0)]
    velocidadSuavizada = 0
    ultimoRefrescoUI = 0
    if let nuevoTotal { bytesTotalesProtegidos = max(0, nuevoTotal) }
    candado.unlock()
    if let nuevoTotal {
      let seguro = max(0, nuevoTotal)
      let aplicar = {
        self.bytesTotales = seguro
        ColaOperaciones.compartida.notificar()
      }
      if Thread.isMainThread { aplicar() } else { DispatchQueue.main.async(execute: aplicar) }
    }
  }

  func registrarProgreso(
    completados hechos: Int,
    bytesHechos bytes: Int64,
    bytesTotales nuevoTotal: Int64? = nil,
    elemento nombre: String,
    instante: CFAbsoluteTime = CFAbsoluteTimeGetCurrent(),
    forzarUI: Bool = false
  ) {
    candado.lock()
    if inicioEjecucion == nil {
      inicioEjecucion = instante
      muestras = [(instante, 0)]
    }
    if let nuevoTotal { bytesTotalesProtegidos = max(0, nuevoTotal) }
    let totalActual = bytesTotalesProtegidos
    if muestras.isEmpty || instante - muestras.last!.t >= 0.08 || (totalActual > 0 && bytes >= totalActual) {
      muestras.append((instante, bytes))
    }
    let corte = instante - 3.0
    while muestras.count > 2 && muestras[1].t < corte {
      muestras.removeFirst()
    }
    var vel = velocidadSuavizada
    if let primero = muestras.first, let ultimo = muestras.last {
      let dt = ultimo.t - primero.t
      let delta = ultimo.bytes - primero.bytes
      if dt >= 0.05, delta > 0 {
        let inst = Double(delta) / dt
        vel = vel > 0 ? (0.35 * inst + 0.65 * vel) : inst
      } else if let ini = inicioEjecucion, instante - ini >= 0.05, bytes > 0 {
        vel = Double(bytes) / (instante - ini)
      }
    }
    velocidadSuavizada = vel
    let eta: TimeInterval? =
      (vel >= 1 && totalActual > 0) ? Double(max(Int64(0), totalActual - bytes)) / vel : nil

    avance = (hechos, bytes, vel, eta, nombre.isEmpty ? (avance?.elemento ?? "") : nombre)
    // Se publica por tiempo, no por archivo; lo que cae entre medio se publica al vencer el plazo.
    let ahora = forzarUI || instante - ultimoRefrescoUI >= Self.pausaRefresco
    let programar = !ahora && !refrescoProgramado
    if ahora { ultimoRefrescoUI = instante }
    if programar { refrescoProgramado = true }
    candado.unlock()

    if ahora {
      if Thread.isMainThread { publicarAvance() } else { DispatchQueue.main.async { self.publicarAvance() } }
    } else if programar {
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.pausaRefresco) {
        self.candado.lock()
        self.refrescoProgramado = false
        self.ultimoRefrescoUI = CFAbsoluteTimeGetCurrent()
        self.candado.unlock()
        self.publicarAvance()
      }
    }
  }

  private static let pausaRefresco: TimeInterval = 0.12

  private func publicarAvance() {
    candado.lock()
    let a = avance
    let total = bytesTotalesProtegidos
    candado.unlock()
    guard let a else { return }
    completados = a.hechos
    bytesHechos = a.bytes
    if bytesTotales != total { bytesTotales = total }
    if !a.elemento.isEmpty { elementoActual = a.elemento }
    if estado == .enCola || estado == .ejecutando {
      bytesPorSegundo = a.velocidad
      segundosRestantes = a.eta
    }
    ColaOperaciones.compartida.notificar()
  }

  static func formatoVelocidad(_ bytesPorSegundo: Double) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false
    f.zeroPadsFractionDigits = false
    let valor = max(Int64(1), Int64(bytesPorSegundo.rounded()))
    return f.string(fromByteCount: valor) + "/s"
  }

  static func formatoETA(_ segundos: TimeInterval) -> String {
    let s = max(0, segundos)
    if s < 1 { return tr("< 1 s") }
    if s < 60 { return tr("%@ s", String(Int(ceil(s)))) }
    let total = Int(s.rounded())
    if total < 3600 {
      let m = total / 60
      let r = total % 60
      return r == 0 ? tr("%@ min", String(m)) : tr("%@ min %@ s", String(m), String(r))
    }
    let h = total / 3600
    let m = (total % 3600) / 60
    return m == 0 ? tr("%@ h", String(h)) : tr("%@ h %@ min", String(h), String(m))
  }
}

/// Notificación de macOS al terminar una operación larga con la app en segundo plano.
enum AvisoFin {
  static var minimo: TimeInterval = 10
  static var enPrimerPlano: () -> Bool = { NSApp.isActive }
  /// Costura para las pruebas: recibe el título y el texto en vez de mostrarlos.
  static var alMostrar: ((String, String) -> Void)?

  static func terminada(_ tarea: TareaOperacion, en segundos: TimeInterval) {
    guard segundos >= minimo, !enPrimerPlano(), tarea.estado != .cancelada else { return }
    let n = tarea.errores.count
    let titulo = n == 0 ? tarea.tituloCompletado : tarea.titulo
    let texto =
      n == 0
      ? (tarea.detalle.isEmpty && tarea.bytesHechos > 0 ? legible(tarea.bytesHechos) : tarea.detalle)
      : n == 1 ? tr("Terminó con un error.") : tr("Terminó con %@ errores.", Idioma.numero(n))
    if let alMostrar { return alMostrar(titulo, texto) }
    // Fuera de un paquete de aplicación no existe el centro de notificaciones.
    guard Bundle.main.bundleIdentifier != nil else { return }
    let centro = UNUserNotificationCenter.current()
    centro.requestAuthorization(options: [.alert]) { permitido, _ in
      guard permitido else { return }
      let c = UNMutableNotificationContent()
      c.title = titulo
      c.body = texto
      centro.add(UNNotificationRequest(identifier: tarea.id.uuidString, content: c, trigger: nil))
    }
  }
}

final class ColaOperaciones: ObservableObject {
  static let compartida = ColaOperaciones()
  @Published var tareas = [TareaOperacion]()
  @Published var version = 0
  private let ejecutor = DispatchQueue(label: "com.arithon.archivos.cola", qos: .userInitiated)

  var activas: [TareaOperacion] { tareas.filter { $0.estado.activa } }
  var hayActivas: Bool { !activas.isEmpty }
  var tieneErrores: Bool { tareas.contains { $0.estado == .fallida || !$0.errores.isEmpty } }

  var progresoGlobal: Double {
    let enCurso = activas
    guard !enCurso.isEmpty else { return 0 }
    let suma = enCurso.reduce(0.0) { $0 + $1.progreso }
    return suma / Double(enCurso.count)
  }

  var velocidadGlobal: Double {
    activas.reduce(0.0) { $0 + $1.bytesPorSegundo }
  }

  var velocidadGlobalTexto: String? {
    velocidadGlobal >= 1 ? TareaOperacion.formatoVelocidad(velocidadGlobal) : nil
  }

  var etaGlobalTexto: String? {
    activas.compactMap { $0.etaTexto }.first
  }

  func notificar() {
    if Thread.isMainThread {
      version += 1
    } else {
      DispatchQueue.main.async { self.version += 1 }
    }
  }

  @discardableResult func encolar(
    titulo: String, total: Int, bytesTotales: Int64 = 0, tituloCompletado: String? = nil,
    trabajo: @escaping (TareaOperacion) -> Void
  ) -> TareaOperacion {
    let tarea = TareaOperacion(
      titulo: titulo, total: total, bytesTotales: bytesTotales, tituloCompletado: tituloCompletado)
    DispatchQueue.main.async {
      self.tareas.insert(tarea, at: 0)
      while self.tareas.count > 16,
        let idx = self.tareas.lastIndex(where: { !$0.estado.activa })
      {
        self.tareas.remove(at: idx)
      }
      self.version += 1
    }
    ejecutor.async {
      if !tarea.empezar() {
        DispatchQueue.main.async {
          tarea.estado = .cancelada
          tarea.bytesPorSegundo = 0
          tarea.segundosRestantes = nil
          self.version += 1
        }
        // El trabajo se llama igual, ya cancelado, para que quien lo encoló libere lo que reservó.
        trabajo(tarea)
        return
      }
      tarea.iniciarMedicion()
      DispatchQueue.main.async {
        tarea.inicio = Date()
        if tarea.estado == .enCola { tarea.estado = .ejecutando }
        self.version += 1
      }
      trabajo(tarea)
      DispatchQueue.main.async {
        tarea.segundosRestantes = nil
        if tarea.estaCancelada {
          tarea.estado = .cancelada
          tarea.bytesPorSegundo = 0
        } else if !tarea.errores.isEmpty && tarea.completados == 0 {
          tarea.estado = .fallida
          tarea.bytesPorSegundo = 0
        } else {
          tarea.estado = .completada
        }
        self.version += 1
        tarea.redibujarSalientes()
        AvisoFin.terminada(tarea, en: Date().timeIntervalSince(tarea.inicio))
      }
    }
    return tarea
  }

  /// Cancela una operación que no tenía nada que hacer y no deja su fila en la lista.
  func descartar(_ tarea: TareaOperacion) {
    tarea.cancelar()
    tareas.removeAll { $0 === tarea }
    version += 1
  }

  /// Elementos que alguna operación pendiente va a sacar de su carpeta.
  var salientes: Set<URL> { activas.reduce(into: []) { $0.formUnion($1.salientes) } }

  /// Quita de la lista una operación terminada; las que están en curso se cancelan, no se quitan.
  func quitar(_ tarea: TareaOperacion) {
    guard !tarea.estado.activa else { return }
    tareas.removeAll { $0 === tarea }
    version += 1
  }

  func limpiarTerminadas() {
    tareas.removeAll { !$0.estado.activa }
    version += 1
  }
}

struct FormaBurbuja: Shape {
  var radio: CGFloat = 6
  var puntaAncho: CGFloat = 5
  var puntaAlto: CGFloat = 8

  func path(in rect: CGRect) -> Path {
    let left = rect.minX + puntaAncho
    let midY = rect.midY
    let r = min(radio, max(0, rect.height / 2), max(0, (rect.width - puntaAncho) / 2))
    let mediaPunta = min(puntaAlto / 2, max(0, (rect.height - 2 * r) / 2))
    var p = Path()
    p.move(to: CGPoint(x: left + r, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
    p.addArc(
      center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
      startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
    p.addArc(
      center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
      startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
    p.addLine(to: CGPoint(x: left + r, y: rect.maxY))
    p.addArc(
      center: CGPoint(x: left + r, y: rect.maxY - r), radius: r,
      startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
    p.addLine(to: CGPoint(x: left, y: midY + mediaPunta))
    p.addLine(to: CGPoint(x: rect.minX, y: midY))
    p.addLine(to: CGPoint(x: left, y: midY - mediaPunta))
    p.addLine(to: CGPoint(x: left, y: rect.minY + r))
    p.addArc(
      center: CGPoint(x: left + r, y: rect.minY + r), radius: r,
      startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
    p.closeSubpath()
    return p
  }
}

struct BurbujaVelocidad: View {
  let velocidad: String
  let eta: String?
  let acento: Color
  let grafito: Bool
  let ajustes: AjustesApp
  let alPulsar: () -> Void

  var body: some View {
    Button(action: alPulsar) {
      HStack(spacing: 5) {
        Circle().fill(acento).frame(width: 5, height: 5)
        Text(velocidad)
          .font(.archivo(11, ajustes).monospacedDigit())
          .foregroundStyle(Color(0xf1f2f6))
          .fixedSize()
      }
      .padding(.leading, 12)
      .padding(.trailing, 8)
      .frame(height: 23)
      .background(FormaBurbuja().fill(Color(grafito ? 0x2c2c2e : 0x212a3a)))
      .overlay(FormaBurbuja().stroke(acento.opacity(0.6), lineWidth: 1))
      .fixedSize()
    }
    .buttonStyle(.plain)
    .help(eta.map { "\(velocidad) · \($0)" } ?? velocidad)
    .accessibilityLabel(velocidad)
  }
}

struct BotonCola: View {
  @ObservedObject var cola = ColaOperaciones.compartida
  let acento: Color
  let segundo: Color
  var grafito: Bool = false
  var ajustes: AjustesApp = AjustesApp()
  @State private var mostrar = false

  var body: some View {
    if !cola.tareas.isEmpty {
      HStack(spacing: 2) {
        Button(action: { mostrar.toggle() }) {
          ZStack {
            if cola.hayActivas {
              Circle().stroke(.white.opacity(0.18), lineWidth: 2).frame(width: 17, height: 17)
              Circle()
                .trim(from: 0, to: max(0.08, cola.progresoGlobal))
                .stroke(acento, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 17, height: 17)
              Image(systemName: "arrow.down").font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.white)
            } else if cola.tieneErrores {
              Image(systemName: "exclamationmark.circle").font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color(0xff7b72))
            } else {
              Image(systemName: "checkmark.circle").font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color(0x43d9a5))
            }
          }
          .frame(width: 26, height: 25)
          .contentShape(Rectangle())
        }
        .help(
          cola.velocidadGlobalTexto.map { vel in
            cola.etaGlobalTexto.map { "\(tr("Operaciones")) · \(vel) · \($0)" }
              ?? "\(tr("Operaciones")) · \(vel)"
          } ?? tr("Operaciones")
        )
        .accessibilityLabel(tr("Operaciones"))
        .popover(isPresented: $mostrar, arrowEdge: .bottom) {
          PopoverCola(
            cola: cola, acento: acento, segundo: segundo, grafito: grafito, ajustes: ajustes)
        }

        if !mostrar, cola.hayActivas, let vel = cola.velocidadGlobalTexto {
          BurbujaVelocidad(
            velocidad: vel, eta: cola.etaGlobalTexto, acento: acento,
            grafito: grafito, ajustes: ajustes
          ) { mostrar = true }
          .transition(.opacity)
        }
      }
      // Al vaciarse la lista desaparece el botón: el popover no debe reabrirse solo con la próxima operación.
      .onDisappear { mostrar = false }
    }
  }
}

struct PopoverCola: View {
  @ObservedObject var cola: ColaOperaciones
  let acento: Color
  let segundo: Color
  var grafito: Bool = false
  var ajustes: AjustesApp = AjustesApp()

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(tr("Operaciones")).font(.archivo(13, ajustes).weight(.semibold))
        Spacer()
        if cola.tareas.contains(where: { !$0.estado.activa }) {
          Button(tr("Limpiar")) { cola.limpiarTerminadas() }
            .buttonStyle(.borderless).font(.archivo(11.5, ajustes)).foregroundStyle(acento)
        }
      }.padding(.horizontal, 14).padding(.vertical, 10)
      Divider()
      if cola.tareas.isEmpty {
        Text(tr("Sin operaciones en curso")).font(.archivo(12, ajustes)).foregroundStyle(segundo)
          .padding(20)
      } else {
        ScrollView {
          VStack(spacing: 10) {
            ForEach(cola.tareas) { tarea in
              FilaTarea(
                tarea: tarea, acento: acento, segundo: segundo, ajustes: ajustes,
                quitar: { cola.quitar(tarea) })
            }
          }.padding(12)
        }.frame(maxHeight: 280)
      }
    }
    .frame(width: 336)
    .background(Color(grafito ? 0x222224 : 0x1b212c))
    .foregroundStyle(Color(0xf1f2f6))
    .environment(\.colorScheme, .dark)
  }
}

struct FilaTarea: View {
  @ObservedObject var tarea: TareaOperacion
  let acento: Color
  let segundo: Color
  var ajustes: AjustesApp = AjustesApp()
  var quitar: (() -> Void)?

  private var tituloMostrado: String {
    (tarea.estado == .completada && tarea.errores.isEmpty) ? tarea.tituloCompletado : tarea.titulo
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Text(tituloMostrado).font(.archivo(12.5, ajustes).weight(.medium)).lineLimit(1)
        Spacer()
        if tarea.estado == .cancelando {
          Text(tr("Cancelando…")).font(.archivo(11, ajustes)).foregroundStyle(segundo)
        } else if tarea.estado.activa {
          Button(action: { tarea.cancelar() }) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(segundo)
          }
          .buttonStyle(.plain)
          .help(tr("Cancelar"))
          .accessibilityLabel(tr("Cancelar"))
        } else if tarea.sinCambios {
          Image(systemName: "minus.circle").font(.system(size: 12.5)).foregroundStyle(segundo)
        } else if tarea.estado == .completada && tarea.errores.isEmpty {
          Image(systemName: "checkmark.circle.fill").font(.system(size: 12.5))
            .foregroundStyle(Color(0x43d9a5))
        } else if tarea.estado == .cancelada {
          Text(tr("Cancelada")).font(.archivo(11, ajustes)).foregroundStyle(segundo)
        } else {
          Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12.5))
            .foregroundStyle(Color(0xff7b72))
        }
        if !tarea.estado.activa, let quitar {
          Button(action: quitar) {
            Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold))
              .foregroundStyle(segundo).frame(width: 18, height: 18)
              .background(.white.opacity(0.08), in: Circle())
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .help(tr("Quitar de la lista"))
          .accessibilityLabel(tr("Quitar de la lista"))
        }
      }
      if tarea.estado.activa {
        GeometryReader { geo in
          ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.14))
            if tarea.progreso > 0 {
              Capsule()
                .fill(acento)
                .frame(width: min(geo.size.width, max(5, geo.size.width * tarea.progreso)))
            }
          }
        }
        .frame(height: 5)
        HStack {
          Text(
            tarea.estado == .cancelando
              ? tr("Cancelando…")
              : tarea.esperaRespuesta
              ? tr("Esperando tu respuesta")
              : tarea.estado == .enCola
              ? tr("En espera")
              : (tarea.elementoActual.isEmpty ? tr("Preparando…") : tarea.elementoActual)
          )
          .lineLimit(1).truncationMode(.middle)
          Spacer()
          if tarea.bytesTotales > 0 {
            Text("\(legible(tarea.bytesHechos)) / \(legible(tarea.bytesTotales))")
              .monospacedDigit()
          } else {
            Text("\(Idioma.numero(tarea.completados)) / \(Idioma.numero(tarea.total))").monospacedDigit()
          }
        }.font(.archivo(11, ajustes)).foregroundStyle(segundo)
        if tarea.estado != .cancelando,
          tarea.velocidadTexto != nil || tarea.etaTexto != nil || tarea.bytesTotales > 0
        {
          HStack(spacing: 6) {
            if let vel = tarea.velocidadTexto {
              Text(vel).foregroundStyle(Color(0xf1f2f6).opacity(0.9)).monospacedDigit()
            } else {
              Text(tr("Calculando velocidad…")).foregroundStyle(segundo)
            }
            Spacer()
            if let eta = tarea.etaTexto {
              Text(eta).foregroundStyle(segundo).monospacedDigit()
            } else if tarea.bytesTotales > 0 {
              Text(tr("Calculando tiempo…")).foregroundStyle(segundo)
            }
          }.font(.archivo(11, ajustes))
        }
      } else if let err = tarea.errores.first {
        Text(tarea.errores.count > 1 ? tarea.errores.prefix(3).joined(separator: "\n") : err)
          .font(.archivo(11, ajustes)).foregroundStyle(Color(0xff7b72)).lineLimit(6)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .help(tarea.errores.joined(separator: "\n"))
        if let reintentar = tarea.reintentar {
          Button(tr("Reintentar lo que falló"), action: reintentar)
            .buttonStyle(.plain).font(.archivo(11, ajustes)).foregroundStyle(acento)
        }
      } else if tarea.estado == .completada {
        if tarea.bytesHechos > 0 {
          HStack {
            Text(legible(tarea.bytesHechos)).monospacedDigit()
            Spacer()
            if let vel = tarea.velocidadTexto {
              Text(vel).monospacedDigit()
            }
          }.font(.archivo(11, ajustes)).foregroundStyle(segundo)
        } else {
          let n = tarea.completados
          if n > 0 {
            Text(tr(n == 1 ? "%@ elemento" : "%@ elementos", Idioma.numero(n)))
              .font(.archivo(11, ajustes)).foregroundStyle(segundo).monospacedDigit()
          }
        }
      }
      if !tarea.estado.activa, !tarea.detalle.isEmpty {
        HStack {
          Text(tarea.detalle)
          Spacer()
          if tarea.estado == .cancelada, let destino = tarea.destino {
            Button(tr("Abrir el destino")) { Aplicacion.actual?.activo?.abrirPestana(destino) }
              .buttonStyle(.plain).foregroundStyle(acento)
          }
        }.font(.archivo(11, ajustes)).foregroundStyle(segundo)
      }
    }
    .padding(10)
    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
  }
}
