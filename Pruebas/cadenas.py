# SPDX-License-Identifier: MIT
"""Cadenas: cada clave que usa el código existe en los dos idiomas, con los mismos %@ y en orden."""
import glob
import re
import sys

LINEA = re.compile(r'"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";')
LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
# Llamadas cuya clave no está escrita en el propio tr(…): de dónde salen sus claves.
INDIRECTAS = {
    "rawValue": ("Fuentes/Carpeta.swift", r'case \w+ = "([^"]+)"'),
    "grupo.0": ("Fuentes/EstiloLateral.swift", r'\(\n\s+"([^"]+)",\n\s+\['),
}
fallas = []


def marcas(texto):
    return len(re.findall(r"%(?:\d+\$)?@", texto))


def leer(idioma):
    tabla = {}
    ruta = f"Recursos/{idioma}.lproj/Localizable.strings"
    for i, linea in enumerate(open(ruta, encoding="utf8"), 1):
        if not linea.strip() or linea.strip() == "// SPDX-License-Identifier: MIT":
            continue
        m = LINEA.fullmatch(linea.strip())
        if not m:
            fallas.append(f"{ruta}:{i} no se entiende: {linea.strip()}")
            continue
        if m[1] in tabla:
            fallas.append(f"{ruta}:{i} repite «{m[1]}»")
        tabla[m[1]] = m[2]
        if marcas(m[1]) != marcas(m[2]):
            fallas.append(f"{ruta}:{i} no tiene los mismos %@ que su clave «{m[1]}»")
    claves = list(tabla)
    for a, b in zip(claves, claves[1:]):
        if a > b:
            fallas.append(f"{ruta}: «{b}» debe ir antes de «{a}»")
    return tabla


def argumentos(codigo, i):
    """Separa los argumentos de una llamada; `i` apunta justo después de su paréntesis."""
    partes, nivel, inicio = [], 0, i
    while i < len(codigo):
        c = codigo[i]
        if c == '"':
            i = LITERAL.match(codigo, i).end()
            continue
        if c in "([{":
            nivel += 1
        elif c in ")]}":
            if nivel == 0:
                break
            nivel -= 1
        elif c == "," and nivel == 0:
            partes.append(codigo[inicio:i])
            inicio = i + 1
        i += 1
    ultima = codigo[inicio:i]
    return partes + [ultima] if ultima.strip() else partes


es, en = leer("es"), leer("en")
for k in sorted(set(es) ^ set(en)):
    fallas.append(f"«{k}» falta en {'en' if k in es else 'es'}.lproj")
usadas = set()
literales = set()
for ruta in sorted(glob.glob("Fuentes/*.swift")):
    codigo = open(ruta, encoding="utf8").read()
    literales.update(LITERAL.findall(codigo))
    for m in re.finditer(r"(?<![\w.])tr\(", codigo):
        if codigo[: m.start()].endswith("func "):
            continue
        donde = f"{ruta}:{codigo.count(chr(10), 0, m.start()) + 1}"
        clave, *resto = argumentos(codigo, m.end())
        # Una clave condicional («n == 1 ? … : …») aporta sus dos literales.
        claves = LITERAL.findall(clave.split("?", 1)[-1] if not clave.strip().startswith('"') else clave)
        if not claves:
            fuente = INDIRECTAS.get(clave.strip())
            claves = re.findall(fuente[1], open(fuente[0], encoding="utf8").read()) if fuente else []
        if not claves:
            fallas.append(f"{donde} usa una clave que esta prueba no sabe seguir: {clave.strip()}")
        for k in claves:
            usadas.add(k)
            if k not in es or k not in en:
                fallas.append(f"{donde} usa «{k}», que no está en los dos idiomas")
            if marcas(k) != len(resto):
                fallas.append(f"{donde} pasa {len(resto)} valores a «{k}»")

for f in fallas:
    print("FALLÓ · Cadenas: " + f)
for k in es:
    if k not in literales | usadas:
        print(f"Aviso · Cadena sin uso: «{k}»")
if fallas:
    sys.exit(1)
print(f"OK · Las {len(usadas)} claves que usa el código están en los dos idiomas, con sus %@ y en orden")
