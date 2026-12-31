#!/bin/bash
# SPDX-License-Identifier: MIT
# Todos los comandos que afectan preferencias y agentes son dobles locales.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME="$T"
export FORKLIFT="$T/ForkLift.app"
mkdir -p "$T/Library/LaunchAgents" "$FORKLIFT"
touch "$T/Library/LaunchAgents/com.arithon.redirigir-finder.plist" "$T/agente"
echo 'com.binarynights.ForkLift' > "$T/visor"
cat > "$T/defaults" <<'FIN'
#!/bin/bash
case "$1" in
    read) cat "$HOME/visor";;
    write) [[ ! -e "$HOME/write-falla" ]] && echo "$5" > "$HOME/visor";;
    delete) rm "$HOME/visor";;
    *) exit 1;;
esac
FIN
cat > "$T/launchctl" <<'FIN'
#!/bin/bash
case "$1" in
    print) test -e "$HOME/agente";;
    print-disabled)
        echo 'disabled services = {'
        [[ ! -e "$HOME/deshabilitado" ]] || echo '    "com.arithon.redirigir-finder" => disabled'
        echo '}';;
    # bootout-36: lo descarga pero devuelve error; bootout-falla: no lo descarga.
    bootout) [[ ! -e "$HOME/bootout-falla" ]] || exit 5
        rm "$HOME/agente"
        [[ ! -e "$HOME/bootout-36" ]] || exit 36;;
    bootstrap) [[ ! -e "$HOME/deshabilitado" && ! -e "$HOME/bootstrap-falla" ]] && touch "$HOME/agente";;
    disable) touch "$HOME/deshabilitado";;
    enable) rm -f "$HOME/deshabilitado";;
    *) exit 1;;
esac
FIN
chmod +x "$T/defaults" "$T/launchctl"
export PATH="$T:/usr/bin:/bin"
[[ $(command -v defaults) == "$T/defaults" && $(command -v launchctl) == "$T/launchctl" ]]
mkfifo "$T/entrada"
exec 3<>"$T/entrada"
/bin/bash Recursos/sesion.sh --sesion < "$T/entrada" 3>&- > "$T/salida" &
pid=$!
for (( i=0; i<100; i++ )); do
    [[ -s "$T/salida" ]] && break
    sleep 0.02
done
[[ $(cat "$T/salida") == OK && $(cat "$T/visor") == com.arithon.archivos && ! -e "$T/agente" ]]
# Al arrancar sin modo permanente, la app pide reparar: una prueba en curso no se toca. El resultado se
# informa después de cerrar la prueba, para no salir con ella viva y sin sus dobles.
en_curso=intacta
/bin/bash Recursos/sesion.sh --reparar && [[ $(cat "$T/visor") == com.arithon.archivos && ! -e "$T/agente" ]] || en_curso=tocada
exec 3>&-
wait "$pid"
[[ $(cat "$T/visor") == com.binarynights.ForkLift && -e "$T/agente" ]]
echo "OK · Activación y restauración al cerrar la tubería con agente y preferencias simulados"
[[ $en_curso == intacta ]] || { echo "FALLÓ · Reparar al arrancar deshace una prueba que sigue en curso"; exit 1; }

# Cierre forzado durante una prueba: la restauración no alcanza a correr y la app la repara al arrancar.
rm -f "$T/salida"
mkfifo "$T/entrada2"
exec 3<>"$T/entrada2"
/bin/bash Recursos/sesion.sh --sesion < "$T/entrada2" 3>&- > "$T/salida" &
pid=$!
for (( i=0; i<100; i++ )); do
    [[ -s "$T/salida" ]] && break
    sleep 0.02
done
kill -9 "$pid"
wait "$pid" 2>/dev/null || true
exec 3>&-
[[ $(cat "$T/visor") == com.arithon.archivos && ! -e "$T/agente" ]]
/bin/bash Recursos/sesion.sh --reparar && [[ $(cat "$T/visor") == com.binarynights.ForkLift && -e "$T/agente" ]] || { echo "FALLÓ · Tras un cierre forzado en modo de prueba, reparar no restaura el visor ni el agente"; exit 1; }
/bin/bash Recursos/sesion.sh --reparar && [[ $(cat "$T/visor") == com.binarynights.ForkLift && -e "$T/agente" ]] || { echo "FALLÓ · Reparar con el visor ya restaurado cambia algo"; exit 1; }
echo "OK · Al arrancar se repara el visor que dejó un cierre forzado en modo de prueba, sin tocar una prueba en curso"

# Un error al cerrar la prueba debe dejar la marca para volver a intentar la restauración.
mkfifo "$T/entrada3"
exec 3<>"$T/entrada3"
/bin/bash Recursos/sesion.sh --sesion < "$T/entrada3" 3>&- > "$T/salida3" &
pid=$!
for (( i=0; i<100; i++ )); do
    [[ -s "$T/salida3" ]] && break
    sleep 0.02
done
touch "$T/write-falla"
exec 3>&-
if wait "$pid"; then echo "FALLÓ · No se informó el fallo al restaurar"; exit 1; fi
rm "$T/write-falla"
/bin/bash Recursos/sesion.sh --reparar
[[ $(cat "$T/visor") == com.binarynights.ForkLift && -e "$T/agente" ]] || { echo "FALLÓ · Reparación tras fallo de escritura"; exit 1; }
echo "OK · El próximo inicio reintenta restaurar el visor si la escritura falló"

# Modo permanente: el agente no debe volver a cargarse en el próximo inicio de sesión.
/bin/bash Recursos/sesion.sh --permanente
[[ $(cat "$T/visor") == com.arithon.archivos && ! -e "$T/agente" && -e "$T/deshabilitado" ]] || { echo "FALLÓ · El modo permanente deja el agente habilitado para el próximo inicio de sesión"; exit 1; }
/bin/bash Recursos/sesion.sh --restaurar
[[ $(cat "$T/visor") == com.binarynights.ForkLift && -e "$T/agente" && ! -e "$T/deshabilitado" ]] || { echo "FALLÓ · Restaurar no vuelve a habilitar y cargar el agente"; exit 1; }
echo "OK · El modo permanente deshabilita el agente y restaurar lo habilita y lo carga"

# Pasos que fallan a medias y ForkLift desinstalado. Cada caso parte del estado dado y compara el final:
# código de salida, visor, agente cargado o no, y habilitado o no para el próximo inicio de sesión.
fallidas=0
caso() {
    local texto=$1 inicio=$2 falla=$3 argumento=$4 esperado=$5 codigo=0 final
    rm -f "$T/agente" "$T/deshabilitado" "$T/visor" "$T"/*-falla "$T/bootout-36"
    read -r visor agente habilitado <<< "$inicio"
    [[ $visor == Finder ]] || echo "$visor" > "$T/visor"
    [[ $agente == descargado ]] || touch "$T/agente"
    [[ $habilitado == habilitado ]] || touch "$T/deshabilitado"
    [[ -z $falla ]] || touch "$T/$falla"
    /bin/bash Recursos/sesion.sh "$argumento" > /dev/null 2>&1 < /dev/null || codigo=1
    final="$codigo $(cat "$T/visor" 2>/dev/null || echo Finder)"
    final+=" $([[ -e "$T/agente" ]] && echo cargado || echo descargado)"
    final+=" $([[ -e "$T/deshabilitado" ]] && echo deshabilitado || echo habilitado)"
    if [[ $final == "$esperado" ]]; then
        echo "OK · $texto"
    else
        echo "FALLÓ · $texto: quedó «${final}» y debía quedar «${esperado}»"
        fallidas=1
    fi
}
FL=com.binarynights.ForkLift
BF=com.arithon.archivos
caso "No se reemplaza Finder en una instalación nueva" \
    "Finder descargado habilitado" "" --permanente "1 Finder descargado habilitado"
caso "Un visor de terceros se conserva aunque haya un agente cargado" \
    "org.example.visor cargado habilitado" "" --permanente "1 org.example.visor cargado habilitado"
caso "No se habilita un agente que estaba desactivado" \
    "$FL descargado deshabilitado" "" --permanente "1 $FL descargado deshabilitado"
caso "Sin prueba interrumpida no se cambia un visor configurado por otra vía" \
    "$BF descargado habilitado" "" --reparar "0 $BF descargado habilitado"
caso "Reactivar el modo ya confirmado admite el agente descargado" \
    "$FL descargado deshabilitado" "" --reactivar "0 $BF descargado deshabilitado"
caso "Un agente aún cargado pero deshabilitado no se modifica" \
    "$FL cargado deshabilitado" "" --permanente "1 $FL cargado deshabilitado"
caso "Reactivar revierte la descarga si falla el cambio de visor" \
    "$FL cargado habilitado" write-falla --reactivar "1 $FL cargado habilitado"
caso "Reactivar conserva la deshabilitación previa si falla el cambio de visor" \
    "$FL descargado deshabilitado" write-falla --reactivar "1 $FL descargado deshabilitado"
caso "La prueba temporal tampoco descarga un agente deshabilitado" \
    "$FL cargado deshabilitado" "" --sesion "1 $FL cargado deshabilitado"
plist="$T/Library/LaunchAgents/com.arithon.redirigir-finder.plist"
rm "$plist"
caso "No se descarga un agente que no se puede volver a cargar" \
    "$FL cargado habilitado" write-falla --reactivar "1 $FL cargado habilitado"
touch "$plist"
echo 99999999 > "$T/Library/Caches/com.arithon.archivos/prueba-finder.pid"
caso "La reparación termina de cargar el agente si el visor ya se restauró" \
    "$FL descargado habilitado" "" --reparar "0 $FL cargado habilitado"
caso "Activar tolera que launchctl informe un error si el agente quedó descargado" \
    "$FL cargado habilitado" bootout-36 --permanente "0 $BF descargado deshabilitado"
caso "Activar no cambia nada si el agente no se puede descargar" \
    "$FL cargado habilitado" bootout-falla --permanente "1 $FL cargado habilitado"
caso "Activar devuelve el agente si no se puede cambiar el visor" \
    "$FL cargado habilitado" write-falla --permanente "1 $FL cargado habilitado"
caso "Un fallo al repetir la activación no vuelve a habilitar el agente" \
    "$BF cargado deshabilitado" bootout-falla --permanente "1 $BF cargado deshabilitado"
caso "La prueba temporal devuelve todo si el agente no se puede descargar" \
    "$FL cargado habilitado" bootout-falla --sesion "1 $FL cargado habilitado"
caso "La prueba temporal tolera que launchctl informe un error y al cerrar restaura" \
    "$FL cargado habilitado" bootout-36 --sesion "0 $FL cargado habilitado"
caso "Restaurar avisa si el agente no se puede cargar, con el visor ya en ForkLift" \
    "$BF descargado deshabilitado" bootstrap-falla --restaurar "1 $FL descargado habilitado"
rm -r "$FORKLIFT"
caso "Sin ForkLift, restaurar deja Finder y el agente deshabilitado" \
    "$BF descargado deshabilitado" "" --restaurar "0 Finder descargado deshabilitado"
echo 99999999 > "$T/Library/Caches/com.arithon.archivos/prueba-finder.pid"
caso "Sin ForkLift, reparar tras un cierre forzado tampoco deja el agente para el próximo inicio de sesión" \
    "$BF descargado habilitado" "" --reparar "0 Finder descargado deshabilitado"
caso "Sin ForkLift, restaurar descarga el agente si seguía cargado" \
    "$BF cargado habilitado" "" --restaurar "0 Finder descargado deshabilitado"
exit $fallidas
