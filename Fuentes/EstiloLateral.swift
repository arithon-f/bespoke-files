// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// Ícono y color de una fila de la barra lateral. Se usa en Ajustes → Barra lateral y en el
/// menú contextual de la propia barra.
enum EstiloLateral {
  /// Símbolos ofrecidos, agrupados. «aplicaciones» y «drive» son imágenes propias.
  static let grupos: [(String, [String])] = [
    (
      "Carpetas",
      [
        "folder", "folder.fill", "folder.badge.person.crop", "folder.badge.gearshape", "house",
        "house.fill", "desktopcomputer", "arrow.down.circle", "doc.text", "doc.text.fill",
        "aplicaciones", "archivebox", "tray.full", "tray.and.arrow.down", "shippingbox",
        "books.vertical", "book.closed", "newspaper", "clock.arrow.circlepath", "paperplane",
      ]
    ),
    (
      "Trabajo",
      [
        "briefcase", "building.columns", "building.2", "scalemass", "doc.richtext", "signature",
        "list.bullet.clipboard", "checklist", "tablecells", "calendar", "envelope", "person.2",
        "person.crop.circle", "graduationcap", "creditcard", "chart.bar", "banknote", "cart",
        "stethoscope", "cross.case",
      ]
    ),
    (
      "Medios",
      [
        "photo", "camera", "film", "music.note", "headphones", "mic", "waveform", "paintpalette",
        "paintbrush", "pencil", "gamecontroller", "tv", "play.rectangle",
      ]
    ),
    (
      "Equipos y nube",
      [
        "internaldrive", "externaldrive", "opticaldiscdrive", "server.rack", "network", "globe",
        "icloud", "drive", "laptopcomputer", "iphone", "terminal",
        "chevron.left.forwardslash.chevron.right", "hammer", "wrench.and.screwdriver", "gearshape",
        "cpu", "cube", "link", "shield",
      ]
    ),
    (
      "Marcas",
      [
        "star", "star.fill", "heart", "heart.fill", "flag", "flag.fill", "bookmark", "bookmark.fill",
        "tag", "tag.fill", "pin", "pin.fill", "bolt", "flame", "leaf", "lock", "key", "trash",
        "exclamationmark.triangle", "checkmark.seal", "lightbulb", "sparkles",
      ]
    ),
  ]

  static let colores: [Int] = [
    0xffb452, 0xe8d05a, 0x43d9a5, 0x57c8bf, 0x5cbaff, 0x56a7ff, 0x769fff, 0xbb8aff, 0xf07cc0,
    0xff7b72, 0xb2bed1, 0xf1f2f6,
  ]

  static func nombreColor(_ rgb: Int) -> String {
    switch rgb {
    case 0xffb452, 0xffb65b: return tr("Ámbar")
    case 0x56a7ff, 0x50a7ff: return tr("Azul")
    case 0x5cbaff: return tr("Celeste")
    case 0x43d9a5: return tr("Verde")
    case 0x769fff: return tr("Índigo")
    case 0xbb8aff: return tr("Morado")
    case 0xf07cc0: return tr("Rosado")
    case 0xff7b72: return tr("Rojo")
    case 0x57c8bf: return tr("Turquesa")
    case 0xe8d05a: return tr("Amarillo")
    case 0xb2bed1: return tr("Gris")
    case 0xf1f2f6: return tr("Blanco")
    default: return String(format: "#%06X", rgb)
    }
  }

  static func rgb(_ color: Color) -> Int? {
    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
    let canal = { (v: CGFloat) in Int((min(1, max(0, v)) * 255).rounded()) }
    return canal(c.redComponent) << 16 | canal(c.greenComponent) << 8 | canal(c.blueComponent)
  }

  static func existe(_ simbolo: String) -> Bool {
    simbolo == "aplicaciones" || simbolo == "drive"
      || NSImage(systemSymbolName: simbolo, accessibilityDescription: nil) != nil
  }

  /// Catálogo completo de SF Symbols disponibles en macOS, leído una sola vez desde CoreGlyphs.
  private static let catalogo: [(nombre: String, palabras: [String])] = {
    let base = "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources"
    let sufijosLocales: Set<String> = [
      "rtl", "ar", "hi", "he", "zh", "ja", "ko", "th", "el", "km", "my", "bn", "gu", "kn", "ml",
      "mr", "or", "pa", "si", "ta", "te",
    ]
    var nombres = Set<String>()
    if let data = try? Data(contentsOf: URL(fileURLWithPath: base + "/name_availability.plist")),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let mapa = plist["symbols"] as? [String: Any]
    {
      for k in mapa.keys {
        let partes = k.split(separator: ".")
        if partes.contains(where: { sufijosLocales.contains(String($0)) }) { continue }
        nombres.insert(k)
      }
    }
    for (_, lista) in grupos {
      for s in lista { nombres.insert(s) }
    }
    var palabrasPorSimbolo = [String: [String]]()
    if let data = try? Data(contentsOf: URL(fileURLWithPath: base + "/symbol_search.plist")),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String]]
    {
      palabrasPorSimbolo = plist
    }
    return nombres.sorted().map { s in
      (s, (palabrasPorSimbolo[s] ?? []).map { $0.lowercased() })
    }
  }()

  /// Busca SF Symbols por nombre o palabras clave del catálogo oficial, devolviendo alternativas reales.
  static func buscar(_ consulta: String, limite: Int = 120) -> [String] {
    let terminos = consulta.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," })
      .map(String.init)
    guard !terminos.isEmpty else { return [] }
    let exacto = consulta.trimmingCharacters(in: .whitespaces).lowercased()
    var exactos = [String]()
    var prefijos = [String]()
    var nombres = [String]()
    var palabras = [String]()
    for item in catalogo {
      let n = item.nombre
      let coincideNombre = terminos.allSatisfy { n.contains($0) }
      if coincideNombre {
        if n == exacto {
          exactos.append(n)
        } else if n.hasPrefix(exacto) {
          prefijos.append(n)
        } else {
          nombres.append(n)
        }
      } else if !item.palabras.isEmpty,
        terminos.allSatisfy({ t in n.contains(t) || item.palabras.contains(where: { $0.contains(t) }) })
      {
        palabras.append(n)
      }
    }
    var salida = [String]()
    salida.reserveCapacity(min(limite, exactos.count + prefijos.count + nombres.count + palabras.count))
    for candidato in exactos + prefijos + nombres + palabras {
      if existe(candidato) {
        salida.append(candidato)
        if salida.count >= limite { break }
      }
    }
    return salida
  }
}

/// Dibuja un símbolo de la barra lateral con su color.
struct SimboloLateral: View {
  let simbolo: String
  let color: Int
  var lado: CGFloat = 16

  var body: some View {
    Group {
      if simbolo == "drive" {
        Image(nsImage: drive).resizable().scaledToFit()
          .overlay(alignment: .bottomTrailing) {
            Circle().fill(Color(color)).frame(width: lado / 2, height: lado / 2)
              .overlay(Circle().stroke(.white, lineWidth: 0.8))
              .offset(x: 2, y: 1)
          }
      } else if simbolo == "aplicaciones", let img = iconoAplicaciones {
        Image(nsImage: img).resizable().renderingMode(.template).scaledToFit()
          .foregroundStyle(Color(color))
      } else {
        Image(systemName: simbolo == "aplicaciones" ? "a.square" : simbolo)
          .resizable().scaledToFit().foregroundStyle(Color(color))
      }
    }.frame(width: lado, height: lado)
  }
}

struct EditorEstiloLateral: View {
  @ObservedObject var n: Navegador
  let seccion: Seccion
  let ubicacion: Ubicacion
  var ancho: CGFloat = 300
  @State private var busqueda = ""
  @State private var resultados = [String]()
  @State private var resaltado: String?

  private var fila: FilaLateral { FilaLateral(seccion, ubicacion) }
  private var acento: Color {
    Color(nsColor: Colores(grafito: n.grafito, acentoPersonalizado: n.ajustes.colorAcento).acento)
  }
  private var segundo: Color { Color(nsColor: Colores(grafito: n.grafito).secundario) }
  private var simboloActual: String { n.lateral.simbolo(seccion, ubicacion) }
  private var colorActual: Int { n.lateral.color(seccion, ubicacion) }

  private func buscarSimbolos(_ texto: String) {
    let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !limpio.isEmpty else {
      resultados = []
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let encontrados = EstiloLateral.buscar(limpio)
      DispatchQueue.main.async {
        if busqueda.trimmingCharacters(in: .whitespacesAndNewlines) == limpio {
          resultados = encontrados
        }
      }
    }
  }

  var body: some View {
    let buscando = !busqueda.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        SimboloLateral(simbolo: simboloActual, color: colorActual, lado: 18)
        Text(n.lateral.nombre(seccion, ubicacion)).font(.interfaz(13, n.ajustes, peso: .semibold))
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 4)
        if let hover = resaltado {
          Text(hover).font(.interfaz(10.5, n.ajustes)).foregroundStyle(segundo)
            .lineLimit(1).truncationMode(.middle)
        }
      }
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(segundo)
        TextField(tr("Buscar símbolo SF…"), text: $busqueda)
          .textFieldStyle(.plain).font(.interfaz(12, n.ajustes))
          .onSubmit {
            let limpio = busqueda.trimmingCharacters(in: .whitespaces)
            if EstiloLateral.existe(limpio) {
              n.lateral.definirSimbolo(fila, limpio)
            } else if let primero = resultados.first {
              n.lateral.definirSimbolo(fila, primero)
            }
          }
        if buscando {
          Button(action: { busqueda = "" }) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(segundo)
          }.buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 8).padding(.vertical, 5)
      .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.08)))
      .onChange(of: busqueda) { _, nuevo in buscarSimbolos(nuevo) }

      ScrollView {
        VStack(alignment: .leading, spacing: 8) {
          if buscando {
            if resultados.isEmpty {
              Text(tr("Sin símbolos que coincidan"))
                .font(.interfaz(12, n.ajustes)).foregroundStyle(segundo)
                .frame(maxWidth: .infinity, alignment: .center).padding(.top, 28)
            } else {
              Text(
                tr(
                  resultados.count == 1 ? "%@ alternativa" : "%@ alternativas",
                  Idioma.numero(resultados.count))
              )
                .font(.interfaz(11, n.ajustes, peso: .medium)).foregroundStyle(segundo)
              LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(24), spacing: 4), count: 10),
                alignment: .leading, spacing: 4
              ) {
                ForEach(resultados, id: \.self) { sym in boton(sym) }
              }
            }
          } else {
            ForEach(EstiloLateral.grupos, id: \.0) { grupo in
              Text(tr(grupo.0)).font(.interfaz(11, n.ajustes, peso: .medium)).foregroundStyle(segundo)
              LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(24), spacing: 4), count: 10),
                alignment: .leading, spacing: 4
              ) {
                ForEach(grupo.1.filter(EstiloLateral.existe), id: \.self) { sym in boton(sym) }
              }
            }
          }
        }
      }.frame(height: 196)
      Divider()
      HStack(spacing: 6.5) {
        ForEach(EstiloLateral.colores, id: \.self) { rgb in
          MuestraColor(rgb: rgb, elegida: colorActual == rgb) { n.lateral.definirColor(fila, rgb) }
        }
      }
      ColorPicker(
        selection: Binding(
          get: { Color(colorActual) },
          set: { nuevo in
            if let rgb = EstiloLateral.rgb(nuevo), rgb != colorActual {
              n.lateral.definirColor(fila, rgb)
            }
          }), supportsOpacity: false
      ) {
        Text(tr("Color personalizado")).font(.interfaz(12, n.ajustes))
      }.fixedSize()
      BotonDIN(tr("Restaurar ícono y color"), n.ajustes) { n.lateral.restaurarEstilo(fila) }
    }
    .frame(width: ancho, alignment: .leading)
    .tint(acento)
  }

  private func boton(_ sym: String) -> some View {
    let actual = simboloActual == sym
    return Button(action: { n.lateral.definirSimbolo(fila, sym) }) {
      SimboloLateral(simbolo: sym, color: actual ? colorActual : 0xd8dde6, lado: 14)
        .frame(width: 24, height: 24)
        .background(
          actual ? acento.opacity(0.28) : .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5)
        )
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(actual ? acento : .clear, lineWidth: 1))
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .onHover { dentro in
        if dentro { resaltado = sym } else if resaltado == sym { resaltado = nil }
      }
      .help(sym).accessibilityLabel(sym)
  }
}

struct MuestraColor: View {
  let rgb: Int
  let elegida: Bool
  let accion: () -> Void

  var body: some View {
    Button(action: accion) {
      Circle().fill(Color(rgb)).frame(width: 16, height: 16)
        .overlay {
          if elegida {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
              .foregroundStyle(.black)
          }
        }
    }.buttonStyle(.plain).help(EstiloLateral.nombreColor(rgb))
      .accessibilityLabel(EstiloLateral.nombreColor(rgb))
      .accessibilityAddTraits(elegida ? .isSelected : [])
  }
}
