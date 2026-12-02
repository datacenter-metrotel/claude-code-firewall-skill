#!/usr/bin/env bash
# Instala la política "solo Claude Code pide permiso" con OpenSnitch + ufw.
# Uso: sudo -E bash install.sh [ruta_ejecutable_claude]
#   - Correr como el usuario de escritorio con sudo (necesita $HOME y $SUDO_USER del usuario).
#   - Idempotente: hace backup en /root/opensnitch-backup-<fecha>/ antes de tocar nada.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CLAUDE_BIN="${1:-$(readlink -f "$(command -v claude || echo /usr/bin/claude)")}"
DESK_USER="${SUDO_USER:-$USER}"
DESK_HOME="$(getent passwd "$DESK_USER" | cut -d: -f6)"
RULES=/etc/opensnitchd/rules
BK=/root/opensnitch-backup-$(date +%F-%H%M%S)

[[ $EUID -eq 0 ]] || { echo "Correr con sudo"; exit 1; }
[[ -x "$CLAUDE_BIN" ]] || { echo "No encuentro el ejecutable de Claude: $CLAUDE_BIN"; exit 1; }
echo ">> Claude Code: $CLAUDE_BIN  | usuario escritorio: $DESK_USER"

# 0) Paquetes
apt-get install -y opensnitch python3-opensnitch-ui ufw >/dev/null

# 1) Backup
mkdir -p "$BK"
cp -a "$RULES" /etc/opensnitchd/default-config.json "$BK/" 2>/dev/null || true
cp -a "$DESK_HOME/.config/opensnitch/settings.conf" "$BK/ui-settings.conf" 2>/dev/null || true
echo ">> Backup en $BK"

# 2) Regla 000: permitir todo salvo el ejecutable de Claude.
#    Go regexp no tiene lookahead negativo, así que se genera el complemento exacto de la ruta.
n=${#CLAUDE_BIN}; alts=".{0,$((n-1))}|.{$((n+1)),}"
for ((i=0;i<n;i++)); do
  c="${CLAUDE_BIN:i:1}"; [[ "$c" == "]" || "$c" == "\\" || "$c" == "^" || "$c" == "-" ]] && c="\\$c"
  alts="$alts|.{$i}[^$c].{$((n-1-i))}"
done
RE="^(?:$alts)\$"
python3 -I - "$RE" "$CLAUDE_BIN" <<'PY'
import re,sys
r=re.compile(sys.argv[1]); p=sys.argv[2]
assert not r.fullmatch(p), "la regex matchea a claude"
for x in ["/usr/bin/curl","/usr/lib/firefox/firefox",p+"x",p[:-1]]: assert r.fullmatch(x), x
print(">> regex verificada")
PY

NOW=$(date --iso-8601=seconds)
# Borrar reglas viejas "Allow All" por interfaz y reglas genéricas creadas por popups para claude
rm -f "$RULES"/Allow\ All\ -*.json "$RULES"/Allow\ All-*.json \
      "$RULES"/allow-always-simple-*claude*.json "$RULES"/deny-always-simple-*claude*.json

python3 -I - "$SKILL_DIR/files/rules" "$RULES" "$RE" "$CLAUDE_BIN" "$NOW" <<'PY'
import json,sys,os
src,dst,regex,claude,now=sys.argv[1:]
for f in sorted(os.listdir(src)):
    d=json.load(open(os.path.join(src,f)))
    d["created"]=d["updated"]=now
    op=d["operator"]
    if d["name"]=="000-allow-all-except-claude": op["data"]=regex
    elif op["operand"]=="process.path": op["data"]=claude
    elif op["type"]=="list":
        for o in op["list"]:
            if o["operand"]=="process.path": o["data"]=claude
    out=os.path.join(dst, "Allow All- lo.json" if f=="allow-all-lo.json" else f)
    with open(out,"w") as fh: json.dump(d,fh,indent=2)
    os.chmod(out,0o600)
    print(">> regla", out)
PY

# 3) Daemon: acción por defecto deny (solo afecta a claude, el resto lo cubre la regla 000)
sed -i 's/"DefaultAction": *"allow"/"DefaultAction": "deny"/' /etc/opensnitchd/default-config.json

# 4) Regla 002 se auto-deshabilita al arrancar
install -d /etc/systemd/system/opensnitch.service.d
install -m 644 "$SKILL_DIR/files/claude-sesion-reset.conf" /etc/systemd/system/opensnitch.service.d/
systemctl daemon-reload
systemctl enable opensnitch >/dev/null 2>&1

# 5) Popup de la UI: allow (1) · once (0) · 10 s   — cerrar la UI antes, si no pisa el archivo
pkill -f '^/usr/bin/python3 /usr/bin/opensnitch-ui' || true; sleep 2
UI="$DESK_HOME/.config/opensnitch/settings.conf"
if [[ -f "$UI" ]]; then
  sed -i 's/^default_action=.*/default_action=1/; s/^default_duration=.*/default_duration=0/; s/^default_timeout=.*/default_timeout=10/' "$UI"
else
  install -d -o "$DESK_USER" "$(dirname "$UI")"
  printf '[global]\ndefault_action=1\ndefault_duration=0\ndefault_timeout=10\n\n[database]\ntype=1\nfile=%s/Firewall\n' "$DESK_HOME" > "$UI"
  chown "$DESK_USER": "$UI"
fi
systemctl restart opensnitch

# 6) ufw: denegar todo lo entrante, permitir lo saliente; interfaces locales/virtuales abiertas si existen
ufw --force reset >/dev/null
ufw default deny incoming; ufw default allow outgoing; ufw default deny routed
for i in lo tailscale0 vmnet1 vmnet8; do ip link show "$i" >/dev/null 2>&1 && ufw allow in on "$i"; done
ufw logging low; ufw --force enable; systemctl enable ufw >/dev/null 2>&1

echo ">> Listo. Iniciá la UI como usuario: setsid opensnitch-ui &   (arranca sola en el próximo login)"
echo ">> Verificar: bash $SKILL_DIR/scripts/verify.sh"
