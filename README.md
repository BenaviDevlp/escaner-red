# Escáner de red seguro

CLI Bash para descubrir hosts activos dentro de un **alcance IPv4 CIDR expresamente autorizado**. Es una reconstrucción segura del prototipo original: no usa `sudo`, no instala paquetes, crea temporales privados con `mktemp` y siempre los elimina mediante `trap`.

## Seguridad primero

- El modo predeterminado es simulación: muestra el comando, pero no escanea.
- Una ejecución real exige simultáneamente `--execute` y `--authorized`.
- El alcance siempre debe indicarse con `--cidr`; no se infiere una red para escanearla silenciosamente.
- Los alcances mayores que `/16` se bloquean salvo confirmación adicional con `--allow-large-scope`.
- `arp-scan` nunca se eleva automáticamente. Si requiere permisos, configúrelos externamente según la política del sistema.
- Use la herramienta únicamente en redes propias o cuando tenga permiso verificable del titular.

## Requisitos

Linux, Bash 4.2+, `coreutils`, `awk` y `sort`. Según el motor:

- `nmap` para `--mode nmap` (predeterminado).
- `arp-scan` e `iproute2` para `--mode arp`; este modo también exige `--interface`.

El script informa las dependencias ausentes y no propone ejecutar instalaciones privilegiadas.

## Uso

```bash
chmod +x escaner-red.sh
./escaner-red.sh --help

# Solo muestra el plan; no genera tráfico
./escaner-red.sh --cidr 192.0.2.0/24 --interface eth0 --mode both

# Ejecución real únicamente sobre un alcance autorizado
./escaner-red.sh --cidr 192.0.2.0/24 --mode nmap \
  --authorized --execute --output ./hosts.tsv
```

El resultado es TSV con columnas `fuente`, `ip` y `mac`. Nmap no aporta MAC en todos los contextos y usa `-` en ese caso. `--output` exige una ruta nueva: no sobrescribe archivos ni sigue enlaces simbólicos.

## Pruebas

```bash
bash tests/static.sh
```

Las pruebas incluidas solo validan sintaxis, ayuda y barreras de seguridad; no ejecutan escaneos.

## Limitaciones

Un host puede filtrar sondas y no aparecer. Un resultado positivo tampoco demuestra identidad o propiedad. `arp-scan` funciona en el segmento de capa 2 y puede necesitar capacidades configuradas por un administrador.

## English summary

Safe Bash CLI for host discovery on an explicitly authorized IPv4 CIDR. It defaults to dry-run, requires both authorization and execution flags, never invokes `sudo`, uses private temporary files with cleanup traps, validates scope and dependencies, and emits a TSV report. Included tests never scan a network.

## Licencia

MIT. Consulte [LICENSE](LICENSE).
