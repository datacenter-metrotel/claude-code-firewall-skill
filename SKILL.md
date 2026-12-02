---
name: firewall-claude-code
description: Configura y mantiene en Ubuntu/Kubuntu un firewall donde solo Claude Code pide autorización para salir a internet (OpenSnitch, popup de 10 s, permitir una vez), el resto de las apps sale libre, todo lo entrante se bloquea (ufw) y la configuración persiste al reiniciar. Incluye el entorno de Claude Code (sandbox bubblewrap, hook rtk, plugins). Usar al instalar o replicar esta política, cuando Claude Code o Discover/apt fallan por red, cuando dejan de aparecer los popups o al pedir "dar permiso a Claude por esta sesión".
---

# Firewall: solo Claude Code pide permiso

## Política objetivo (lo que pidió el usuario)

| Dirección | Comportamiento |
|---|---|
| **Entrante** desde la red | Se deniega toda conexión nueva (ufw). Pasan las respuestas a conexiones propias. Abiertas solo `lo`, `tailscale0`, `vmnet1`, `vmnet8`. |
| **Saliente**, cualquier app salvo Claude | Permitido sin preguntar (OpenSnitch regla `000`). |
| **Saliente**, Claude Code (`/usr/bin/claude`) | Popup de OpenSnitch: **10 s**, con **permitir · una vez** preseleccionado. Si no se responde, se permite esa vez. No se guarda ninguna regla. |
| Claude → API de Anthropic | Siempre permitido (`001`), si no Claude Code deja de funcionar. |
| "Permiso por esta sesión" | Regla `002`, **deshabilitada**. Se habilita a mano en la UI y se deshabilita sola al reiniciar. |
| Persistencia | Todo en disco (`/etc/opensnitchd`, `/etc/ufw`, `~/.config/opensnitch/settings.conf`, base de datos `~/Firewall` tipo archivo). Servicios habilitados al arranque. La UI arranca sola por `/etc/xdg/autostart/opensnitch_ui.desktop`. |

## Contenido del skill

```
SKILL.md
files/rules/000-allow-all-except-claude.json   # allow+precedence; process.path regexp = todo MENOS claude
files/rules/001-claude-anthropic-api.json      # list: process.path==claude AND dest.host ~ anthropic.com|claude.ai
files/rules/002-claude-sesion-permitir-todo.json  # allow claude a todo, enabled:false
files/rules/allow-all-lo.json                  # se instala como "Allow All- lo.json" (iface.out == lo)
files/claude-sesion-reset.conf                 # drop-in systemd: ExecStartPre que pone 002 en enabled:false
files/default-config.json                      # config del daemon de referencia (DefaultAction deny)
scripts/install.sh                             # instalación idempotente con backup
scripts/verify.sh                              # verificación de solo lectura
```

## Instalar en otra máquina

```bash
sudo -E bash scripts/install.sh            # detecta la ruta de claude; o pasarla: ... install.sh /ruta/a/claude
setsid opensnitch-ui >/dev/null 2>&1 &     # como el usuario de escritorio, solo la primera vez
bash scripts/verify.sh
```

`install.sh`:
1. Instala `opensnitch`, `python3-opensnitch-ui` y `ufw`.
2. Hace backup en `/root/opensnitch-backup-<fecha>/`.
3. Regenera la regex de la regla 000 para la ruta real de claude y la verifica.
4. Borra las reglas "Allow All" por interfaz y las reglas genéricas para claude creadas desde popups.
5. Pone `DefaultAction` en deny.
6. Instala el drop-in.
7. Configura el popup.
8. Reinicia el daemon.
9. Configura y habilita ufw.

## Detalles técnicos que importan

- **OpenSnitch 1.6.x no tiene acción "ask" en reglas.** El popup aparece solo cuando **ninguna** regla matchea. Por eso la regla global "permitir todo" tiene que *excluir* a claude.
- **Go regexp no tiene lookahead negativo.** La regla 000 usa el complemento exacto de la ruta: `^(?:.{0,N-1}|.{N+1,}|.{0}[^c0].{N-1}|.{1}[^c1].{N-2}|...)$`. Para `/usr/bin/claude` (N=15):
  `^(?:.{0,14}|.{16,}|.{0}[^/].{14}|.{1}[^u].{13}|.{2}[^s].{12}|.{3}[^r].{11}|.{4}[^/].{10}|.{5}[^b].{9}|.{6}[^i].{8}|.{7}[^n].{7}|.{8}[^/].{6}|.{9}[^c].{5}|.{10}[^l].{4}|.{11}[^a].{3}|.{12}[^u].{2}|.{13}[^d].{1}|.{14}[^e].{0})$`
  Si claude cambia de ruta (instalación npm o nativa en `~/.local/share/claude/versions/...`), hay que regenerarla con `install.sh`.
- **`precedence: true`** en 000, 001 y 002: si matchea, se aplica sin seguir evaluando.
- **Índices en `~/.config/opensnitch/settings.conf` (`[global]`):**
  - `default_action`: 0=deny, 1=allow, 2=reject.
  - `default_duration`: 0=once, 1=30s, 2=5m, 3=15m, 4=30m, 5=1h, 6=until restart, 7=always.
  - `default_timeout`: segundos.
  - Para editarlo, **cerrar antes la UI**, porque si no pisa el archivo.
- **`DefaultAction` del daemon** (`/etc/opensnitchd/default-config.json`) solo se usa cuando la UI no está conectada. Está en `deny`, y como el resto de las apps las cubre la 000, solo afecta a claude.
- **El daemon no siempre detecta el *borrado* de un archivo de regla.** Después de `rm` o `mv` en `/etc/opensnitchd/rules/`, ejecutar `sudo systemctl restart opensnitch`. Las altas sí las detecta en caliente: el log muestra "Ruleset changed due to ...".
- **Reglas creadas desde el popup con "desde este ejecutable" + "siempre"** (`allow-always-simple-usr-bin-claude.json` o `deny-always-...`) anulan todos los popups de claude. Ya pasó dos veces: una por un clic y otra por un timeout cuando el valor por defecto era "deny · always". Si "no aparece el popup", buscarlas primero.
- **Para probar el popup:** pedirle a Claude que ejecute `curl https://example.org` **dentro de su sandbox**. Los comandos sandboxeados salen por el proxy del propio proceso `/usr/bin/claude`, así que pasan por OpenSnitch como claude. Los comandos que Claude corre **fuera** del sandbox (`dangerouslyDisableSandbox`) son procesos aparte (`/usr/bin/curl`, `git`…) y la regla 000 los deja pasar sin preguntar. Es una limitación conocida: OpenSnitch 1.6.9 no filtra por proceso padre.
- **Un 502 de `CONNECT tunnel failed`** en un comando sandboxeado de Claude puede significar que el popup se denegó o que el proxy se cansó de esperar la respuesta.
- **Matar la UI:** usar `pkill -f '^/usr/bin/python3 /usr/bin/opensnitch-ui'`. Con `pkill -f opensnitch-ui` a secas, el comando se mata a sí mismo (exit 144) si su texto contiene esa cadena.
- **Historial de conexiones:** está en `~/Firewall` (SQLite), tabla `connections` (columnas `time`, `action`, `rule`, `process`, `dst_host`, `dst_ip`, `dst_port`). Sirve para saber qué regla decidió cada conexión.
  ```bash
  python3 -I -c 'import sqlite3;c=sqlite3.connect("file:'$HOME'/Firewall?mode=ro",uri=True)
  [print(r) for r in c.execute("select time,action,rule,process,dst_host,dst_port from connections where process like \"%claude%\" order by time desc limit 10")]'
  ```

## Troubleshooting

| Síntoma | Causa / acción |
|---|---|
| No aparece el popup para claude | Regla genérica para claude creada desde un popup (ver arriba), o la 002 habilitada. Borrar o deshabilitar y reiniciar opensnitch. |
| Claude Code no conecta para nada | Falta la 001, o la UI no corre y la conexión no es a Anthropic. Revisar con `verify.sh`. |
| Discover o `apt update` fallan solo con `ppa.launchpadcontent.net` | **No es el firewall.** Diagnosticado el 2026-11-30: el SYN sale por enp7s0 y no vuelve SYN-ACK (`sudo tcpdump -ni enp7s0 host 185.125.189.186`). Falla igual con ufw apagado y con OpenSnitch detenido. El "Network is unreachable" es IPv6 (la red no tiene IPv6 global) y es normal. Causa: problema de ruta del proveedor de internet hacia los servidores de Canonical o caídas intermitentes de Launchpad. Desactivar IPv6 no cambia nada. |
| KDE Connect no ve el celular | ufw bloquea lo entrante. Para abrirlo solo a la LAN: `sudo ufw allow in on enp7s0 from <TU_RED_LOCAL>/24 to any port 1714:1764 proto tcp` y lo mismo con `proto udp`. |
| Bloqueos entrantes en el log | `sudo dmesg \| grep UFW` (logging low). Los de mDNS (5353) desde el router son ruido. |

## Revertir

```bash
B=$(sudo ls -d /root/opensnitch-backup-* | tail -1)
sudo cp -a $B/rules/. /etc/opensnitchd/rules/ && sudo cp $B/default-config.json /etc/opensnitchd/
sudo rm /etc/systemd/system/opensnitch.service.d/claude-sesion-reset.conf && sudo systemctl daemon-reload
sudo systemctl restart opensnitch; sudo ufw disable
```
Ojo: al restaurar, quedan las reglas nuevas 000, 001 y 002. Borrarlas a mano si se quiere volver exactamente al estado anterior.

## Entorno de Claude Code en esta máquina (para replicar)

- **Instalación:** paquete apt `claude-code` → `/usr/bin/claude`. El repo está limitado a `arch=amd64` en `/etc/apt/sources.list.d/claude-code.list`.
- **Sandbox** (`~/.claude/settings.json`):
  ```json
  "sandbox": { "enabled": true, "autoAllowBashIfSandboxed": true }
  ```
  En Ubuntu requiere deshabilitar el perfil AppArmor `bwrap-userns-restrict`. Si no, aparece el error `apply-seccomp: write /proc/self/setgroups`. **Lo tiene que hacer el usuario**: el clasificador de auto mode no deja que el agente desactive AppArmor.
  ```bash
  sudo ln -s /etc/apparmor.d/bwrap-userns-restrict /etc/apparmor.d/disable/
  sudo apparmor_parser -R /etc/apparmor.d/bwrap-userns-restrict
  ```
  Comandos que necesitan salir del sandbox: `sudo`, `apt`, `systemctl`, y lectura de `/etc/opensnitchd`.
- **Hook rtk** (github.com/rtk-ai/rtk, binario en `~/.local/bin`). Reescribe los comandos Bash a `rtk <cmd>` para condensar la salida:
  ```json
  "hooks": { "PreToolUse": [ { "matcher": "Bash", "hooks": [ { "type": "command", "command": "~/.local/bin/rtk hook claude" } ] } ] },
  "env": { "PATH": "~/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" }
  ```
  Usar rutas absolutas reales en lugar de `~`. Efecto secundario: en auto mode, el hook cambia el comando después de que lo revisa el clasificador, y aparece el error "a hook changed this call's input". Hay que reenviar el comando tal como lo devolvió el hook.
- **Plugins y marketplaces:**
  - Marketplace `claude-plugins-official` (github `anthropics/claude-plugins-official`).
  - Plugins o skills sincronizados desde claude.ai en las sesiones: `desktop-commander` (MCP local; falla seguido al conectar, se reintenta solo cada 15 min), `slack-by-salesforce`, `cowork-plugin-management`, `cc-plugin-easel` (herramienta `chart`), `cc-plugin-agents-md` (builtin).
  - Conectores MCP de claude.ai: Gmail, Google Calendar, Google Drive, Microsoft 365, Slack, Zoom, ZoomInfo, Claude Docs y claude-artifacts. Son de cuenta, no se instalan localmente.
  - `claude plugin list` muestra "No plugins installed" porque los sincronizados no figuran ahí.
- **Monitoreo relacionado:**
  - auditd: regla `/etc/audit/rules.d/agente.rules` registra execve de auid=1000 con key `agente` (`sudo ausearch -k agente -i`).
  - ClamAV: freshclam, daemon y ClamTk, con menú de Dolphin en `~/.local/share/kio/servicemenus/clamav-scan.desktop`.
- **sudo sin contraseña** para el usuario: usar `sudo -n`.
