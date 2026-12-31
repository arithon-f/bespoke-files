#!/bin/bash
# SPDX-License-Identifier: MIT
# Una tubería mantiene activa la prueba. Si Bespoke Files sale, incluso de forma inesperada, llega EOF.
set -eu
dominio="gui/$(id -u)"
agente=com.arithon.redirigir-finder
original="$HOME/Library/LaunchAgents/$agente.plist"
# Proceso de la prueba en curso; con él, --reparar distingue una prueba viva de un cierre forzado.
marca="$HOME/Library/Caches/com.arithon.archivos/prueba-finder.pid"
# La app pasa aquí dónde encontró ForkLift, o una ruta vacía si ya no está instalado.
forklift="${FORKLIFT-/Applications/ForkLift.app}"

cargar_agente() {
    [[ -f "$original" ]] || return 0
    if launchctl print "$dominio/$agente" >/dev/null 2>&1; then
        return 0
    fi
    local i
    for (( i=0; i<5; i++ )); do
        if launchctl bootstrap "$dominio" "$original" >/dev/null 2>&1; then
            return 0
        fi
        if launchctl print "$dominio/$agente" >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.2
    done
    launchctl bootstrap "$dominio" "$original"
}

# launchctl puede devolver un error aunque el agente termine descargado: manda lo que quede cargado.
descargar_agente() {
    local i
    for (( i=0; i<10; i++ )); do
        launchctl print "$dominio/$agente" >/dev/null 2>&1 || return 0
        if launchctl bootout "$dominio/$agente" >/dev/null 2>&1; then return 0; fi
        sleep 0.2
    done
    return 1
}

# Puede seguir cargado aunque esté deshabilitado para el próximo inicio de sesión.
agente_habilitado() {
    local estado
    estado="$(launchctl print-disabled "$dominio")" || exit 2
    ! printf '%s\n' "$estado" | grep -Eq '"com\.arithon\.redirigir-finder"[[:space:]]*=>[[:space:]]*(disabled|true)'
}

if [[ "${1:-}" == --permanente || "${1:-}" == --reactivar ]]; then
    previo="$(defaults read -g NSFileViewer 2>/dev/null || true)"
    estaba=0
    if launchctl print "$dominio/$agente" >/dev/null 2>&1; then estaba=1; fi
    deshabilitado=0
    if [[ "$previo" != com.arithon.archivos ]]; then
        [[ $estaba -eq 0 || -f "$original" ]] || exit 2
        agente_habilitado || deshabilitado=1
        [[ $estaba -eq 0 || $deshabilitado -eq 0 ]] || exit 2
    fi
    # La primera activación sólo puede revertirse si partimos de ForkLift con su agente activo.
    # --reactivar se usa tras la confirmación expresa de recuperar un modo ya guardado.
    if [[ "$1" == --permanente && "$previo" != com.arithon.archivos ]]; then
        [[ "$previo" == com.binarynights.ForkLift && -d "$forklift" && -f "$original" && $estaba -eq 1 ]] || exit 2
    fi
    # bootout solo dura esta sesión: sin disable, el agente vuelve a cargarse al iniciar sesión.
    if launchctl disable "$dominio/$agente" && descargar_agente \
        && defaults write -g NSFileViewer -string com.arithon.archivos; then
        exit 0
    fi
    # Un paso falló: el agente vuelve a quedar como estaba, salvo que el visor ya fuera Bespoke Files.
    if [[ "$previo" != com.arithon.archivos && $deshabilitado -eq 0 ]]; then
        launchctl enable "$dominio/$agente" || true
        if [[ $estaba -eq 1 ]]; then cargar_agente || true; fi
    fi
    exit 1
fi

# Al arrancar sin modo permanente: si el visor sigue apuntando a Bespoke Files y no hay una prueba viva,
# lo dejó así un cierre forzado durante una prueba, y se restaura como con --restaurar.
if [[ "${1:-}" == --reparar ]]; then
    [[ -f "$marca" ]] || exit 0
    if ps -p "$(cat "$marca")" -o command= 2>/dev/null | grep -q "sesion.sh --sesion"; then
        exit 0
    fi
    actual="$(defaults read -g NSFileViewer 2>/dev/null || true)"
    if [[ "$actual" == com.binarynights.ForkLift && -d "$forklift" ]]; then
        # La escritura pudo completarse y fallar sólo la carga del agente.
        agente_habilitado || exit 1
        cargar_agente
        rm -f "$marca"
        exit 0
    fi
    [[ "$actual" == com.arithon.archivos ]] || exit 0
    set -- --restaurar
fi

if [[ "${1:-}" == --restaurar ]]; then
    if [[ -d "$forklift" ]]; then
        defaults write -g NSFileViewer -string com.binarynights.ForkLift
        launchctl enable "$dominio/$agente"
        cargar_agente
    else
        # Sin ForkLift, el agente cerraría las ventanas de Finder sin poder abrir nada en su lugar.
        defaults delete -g NSFileViewer >/dev/null 2>&1 || true
        launchctl disable "$dominio/$agente"
        descargar_agente
    fi
    rm -f "$marca"
    exit 0
fi

previo="$(defaults read -g NSFileViewer 2>/dev/null || true)"
[[ "$previo" == com.binarynights.ForkLift && -f "$original" && -d "$forklift" ]] || exit 2
launchctl print "$dominio/$agente" >/dev/null
agente_habilitado || exit 2
if [[ "${1:-}" == --comprobar ]]; then exit 0; fi
[[ "${1:-}" == --sesion ]] || exit 2
restaurar() {
    trap - EXIT INT TERM HUP
    if [[ "$(defaults read -g NSFileViewer 2>/dev/null || true)" == com.arithon.archivos ]]; then
        defaults write -g NSFileViewer -string "$previo"
    fi
    cargar_agente
    rm -f "$marca"
}
trap restaurar EXIT
trap 'exit 0' INT TERM HUP
mkdir -p "${marca%/*}"
echo $$ > "$marca"
descargar_agente
defaults write -g NSFileViewer -string com.arithon.archivos
echo "OK"
read -r _ || true
