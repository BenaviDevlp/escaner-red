#!/usr/bin/env bash
set -Eeuo pipefail

PROGRAM=${0##*/}
TEMP_DIR=""
umask 077

cleanup() {
    local status=$?
    if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
        rm -rf -- "$TEMP_DIR"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

usage() {
    cat <<'EOF'
Uso:
  escaner-red.sh --cidr RED [opciones]

Opciones:
  --cidr RED              Alcance IPv4 CIDR autorizado (obligatorio).
  --mode nmap|arp|both    Motor de escaneo (predeterminado: nmap).
  --interface INTERFAZ    Interfaz; obligatoria para arp, opcional para nmap.
  --output ARCHIVO        Guarda el reporte TSV (el directorio debe existir).
  --execute               Ejecuta; sin esta opción solo muestra el plan.
  --authorized            Confirma que existe autorización para todo el alcance.
  --allow-large-scope     Permite prefijos menores que /16.
  -h, --help              Muestra esta ayuda.

La ejecución requiere --execute y --authorized. El programa nunca usa sudo ni
instala dependencias. arp-scan puede requerir privilegios o capacidades que el
administrador debe configurar por separado.
EOF
}

error() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
require_value() { [[ $# -ge 2 && -n ${2:-} ]] || error "Falta el valor de $1"; }
command_exists() { command -v "$1" >/dev/null 2>&1; }

validate_cidr() {
    local cidr=$1 ip prefix octet
    [[ $cidr =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([0-9]|[12][0-9]|3[0-2])$ ]] || return 1
    ip=${cidr%/*}
    prefix=${cidr#*/}
    IFS=. read -r -a octets <<< "$ip"
    for octet in "${octets[@]}"; do
        ((10#$octet <= 255)) || return 1
    done
    CIDR_PREFIX=$((10#$prefix))
}

print_command() {
    printf '  '
    printf '%q ' "$@"
    printf '\n'
}

CIDR=""
CIDR_PREFIX=32
MODE=nmap
INTERFACE=""
OUTPUT=""
EXECUTE=false
AUTHORIZED=false
ALLOW_LARGE=false

while (($#)); do
    case $1 in
        --cidr) require_value "$@"; CIDR=$2; shift 2 ;;
        --mode) require_value "$@"; MODE=$2; shift 2 ;;
        --interface) require_value "$@"; INTERFACE=$2; shift 2 ;;
        --output) require_value "$@"; OUTPUT=$2; shift 2 ;;
        --execute) EXECUTE=true; shift ;;
        --authorized) AUTHORIZED=true; shift ;;
        --allow-large-scope) ALLOW_LARGE=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) error "Opción desconocida: $1" ;;
    esac
done

[[ -n $CIDR ]] || error "Debe indicar --cidr. Consulte --help."
validate_cidr "$CIDR" || error "CIDR IPv4 no válido: $CIDR"
[[ $MODE == nmap || $MODE == arp || $MODE == both ]] || error "Modo no válido: $MODE"
if [[ -n $INTERFACE ]]; then
    [[ $INTERFACE =~ ^[[:alnum:]_.:-]+$ ]] || error "Nombre de interfaz no válido"
fi
if [[ $MODE == arp || $MODE == both ]]; then
    [[ -n $INTERFACE ]] || error "--interface es obligatoria para el modo $MODE"
fi
if ((CIDR_PREFIX < 16)) && [[ $ALLOW_LARGE != true ]]; then
    error "El alcance $CIDR supera /16; use --allow-large-scope solo tras revisarlo"
fi
if [[ -n $OUTPUT ]]; then
    [[ -d $(dirname -- "$OUTPUT") ]] || error "No existe el directorio de salida"
    [[ ! -e $OUTPUT && ! -L $OUTPUT ]] \
        || error "La salida ya existe o es un enlace simbólico; elija otra ruta"
fi

nmap_command=(nmap -sn -n)
[[ -n $INTERFACE ]] && nmap_command+=(-e "$INTERFACE")
nmap_command+=("$CIDR")
arp_command=(arp-scan --interface="$INTERFACE" "$CIDR")

if [[ $EXECUTE != true ]]; then
    printf 'MODO SIMULACIÓN: no se ejecutará ningún escaneo.\n'
    printf 'Alcance declarado: %s\nModo: %s\n' "$CIDR" "$MODE"
    [[ $MODE == arp ]] || print_command "${nmap_command[@]}"
    [[ $MODE == nmap ]] || print_command "${arp_command[@]}"
    printf 'Para ejecutar: añada --execute --authorized.\n'
    exit 0
fi

[[ $AUTHORIZED == true ]] || error "--execute requiere --authorized"
for dependency in mktemp awk sort head tail cat rm; do
    command_exists "$dependency" || error "Dependencia ausente: $dependency"
done
if [[ $MODE == nmap || $MODE == both ]]; then
    command_exists nmap || error "Dependencia ausente: nmap"
fi
if [[ $MODE == arp || $MODE == both ]]; then
    command_exists arp-scan || error "Dependencia ausente: arp-scan"
fi
if [[ -n $INTERFACE ]]; then
    command_exists ip || error "Dependencia ausente para validar la interfaz: ip (iproute2)"
    ip link show dev "$INTERFACE" >/dev/null 2>&1 || error "La interfaz no existe: $INTERFACE"
fi

TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/escaner-red.XXXXXXXX") || error "No se pudo crear el temporal"
REPORT="$TEMP_DIR/reporte.tsv"
printf 'fuente\tip\tmac\n' > "$REPORT"

if [[ $MODE == nmap || $MODE == both ]]; then
    NMAP_RAW="$TEMP_DIR/nmap.grep"
    nmap_run=(nmap -sn -n)
    [[ -n $INTERFACE ]] && nmap_run+=(-e "$INTERFACE")
    nmap_run+=(-oG "$NMAP_RAW" "$CIDR")
    "${nmap_run[@]}" >/dev/null
    awk '/^Host: / && /Status: Up/ { print "nmap\t" $2 "\t-" }' "$NMAP_RAW" >> "$REPORT"
fi

if [[ $MODE == arp || $MODE == both ]]; then
    ARP_RAW="$TEMP_DIR/arp.txt"
    arp-scan --interface="$INTERFACE" "$CIDR" > "$ARP_RAW"
    awk '
        function ipv4(value, p, i) {
            if (split(value, p, ".") != 4) return 0
            for (i = 1; i <= 4; i++) if (p[i] !~ /^[0-9]+$/ || p[i] > 255) return 0
            return 1
        }
        ipv4($1) && $2 ~ /^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$/ {
            print "arp-scan\t" $1 "\t" tolower($2)
        }
    ' "$ARP_RAW" >> "$REPORT"
fi

SORTED="$TEMP_DIR/reporte-ordenado.tsv"
{
    head -n 1 "$REPORT"
    tail -n +2 "$REPORT" | LC_ALL=C sort -t $'\t' -k2,2 -k1,1 -u
} > "$SORTED"

cat -- "$SORTED"
if [[ -n $OUTPUT ]]; then
    if ! (set -o noclobber; cat -- "$SORTED" > "$OUTPUT") 2>/dev/null; then
        error "No se pudo crear la salida de forma exclusiva; la ruta puede existir o ser insegura"
    fi
    printf 'Reporte guardado en: %s\n' "$OUTPUT" >&2
fi
