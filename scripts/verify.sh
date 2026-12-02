#!/usr/bin/env bash
# Verificación de solo lectura. Uso: bash verify.sh   (usa sudo -n donde hace falta)
CLAUDE_BIN="${1:-$(readlink -f "$(command -v claude || echo /usr/bin/claude)")}"
ok(){ echo "  OK   $*"; }; bad(){ echo "  FALLA $*"; }

echo "== Servicios"
for s in opensnitch ufw; do
  [[ $(systemctl is-active $s) == active ]] && ok "$s activo" || bad "$s no activo"
  [[ $(systemctl is-enabled $s) == enabled ]] && ok "$s habilitado al arranque" || bad "$s no habilitado"
done
pgrep -f '^/usr/bin/python3 /usr/bin/opensnitch-ui' >/dev/null && ok "UI opensnitch corriendo" || bad "UI opensnitch no corre (setsid opensnitch-ui &)"

echo "== Reglas OpenSnitch"
R=$(sudo -n ls /etc/opensnitchd/rules/); echo "$R" | sed 's/^/     /'
for r in 000-allow-all-except-claude 001-claude-anthropic-api 002-claude-sesion-permitir-todo; do
  echo "$R" | grep -q "^$r.json$" && ok "$r" || bad "falta $r"
done
echo "$R" | grep -qiE '(allow|deny)-always-simple-.*claude' && bad "hay regla genérica para claude creada desde popup (anula los popups): borrarla y reiniciar opensnitch"
sudo -n grep -q '"enabled": false' /etc/opensnitchd/rules/002-claude-sesion-permitir-todo.json && ok "002 deshabilitada" || echo "  AVISO 002 habilitada (Claude sale sin preguntar hasta reiniciar)"
sudo -n grep -q '"DefaultAction": "deny"' /etc/opensnitchd/default-config.json && ok "DefaultAction deny" || bad "DefaultAction no es deny"

echo "== Popup UI"
grep -E '^default_(action|duration|timeout)=' ~/.config/opensnitch/settings.conf | sed 's/^/     /'
grep -q '^default_action=1' ~/.config/opensnitch/settings.conf && grep -q '^default_duration=0' ~/.config/opensnitch/settings.conf && grep -q '^default_timeout=10' ~/.config/opensnitch/settings.conf && ok "allow · once · 10s" || bad "valores de popup distintos"

echo "== ufw"
sudo -n ufw status verbose | head -4 | sed 's/^/     /'

echo "== Salida de otra app (debe ser 200 sin popup)"
curl -sS -m 10 -o /dev/null -w "     curl example.com -> %{http_code}\n" https://example.com || bad "curl falló"
echo "Prueba del popup: pedirle a Claude Code que haga 'curl https://example.org' DENTRO de su sandbox."
