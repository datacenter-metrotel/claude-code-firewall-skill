# claude-code-firewall-skill

Skill para agentes (Claude Code) que configura en Ubuntu/Kubuntu un firewall donde **solo Claude Code pide autorización** para salir a internet:

- **Saliente:** todas las apps salen libres, salvo Claude Code. Para Claude aparece un popup de OpenSnitch de 10 s con "permitir · una vez" preseleccionado. La API de Anthropic está siempre permitida.
- **Entrante:** ufw bloquea todo lo que viene de la red.
- **Permiso por sesión:** una regla opcional, deshabilitada por defecto, deja salir a Claude a cualquier destino hasta el próximo reinicio.
- **Persistencia:** toda la configuración queda en disco y se mantiene al reiniciar.

## Uso

```bash
sudo -E bash scripts/install.sh      # instala y configura (hace backup antes)
bash scripts/verify.sh               # verifica sin cambiar nada
```

La documentación completa está en [`SKILL.md`](SKILL.md): la política, los detalles técnicos de OpenSnitch, problemas frecuentes, cómo revertir y el entorno de Claude Code (sandbox, hook rtk, plugins).

Probado con OpenSnitch 1.6.9 y ufw 0.36 en Ubuntu, con Claude Code instalado por apt en `/usr/bin/claude`.
