# caelestia-polkit-agent

**English** · [Русский](README.ru.md) · [中文](README.zh.md) · [Français](README.fr.md)

A polkit authentication dialog for [Całestia](https://github.com/caelestia-dots) / [Quickshell](https://quickshell.org) —
fingerprint and password in one compact card, styled entirely with the shell's Material You tokens,
typography and animations.

Replaces the stock `polkit-kde-authentication-agent-1`.

<p align="center">
  <img src="docs/screenshots/en/fingerprint.png" width="440" alt="Waiting for fingerprint">
  <img src="docs/screenshots/en/password.png" width="440" alt="Password entry">
</p>

## Features

- **Fingerprint.** Pulsing sensor icon, a “Place your finger on the sensor” title and the request text —
  you see what you are authorising before touching anything.
- **Password.** A full-width “Use password” pill that morphs into the input field; focus is set
  immediately, Enter submits, and an arrow inside the field does the same.
- **Errors.** A wrong password shakes the field, clears it and outlines it in red. PAM messages are
  localised as well.
- **Locked account.** When `pam_faillock` has locked the account, the dialog shows
  “Account locked until HH:MM — use your fingerprint” and hides the password affordances: the password
  would be rejected anyway, while the fingerprint is checked before faillock and still works.
- **No sensor / no enrolled prints.** The plugin probes `fprintd-list` and opens the password field right
  away when fingerprint authentication is unavailable. **fprintd itself is optional:** without it the dialog
  asks for the password only.
- **Localisation.** 52 languages, selected from the system locale; English is the fallback.
- **Compact.** A 340 px card centred on the active monitor (KWin).

## Screenshots

| State | What it shows |
|---|---|
| <img src="docs/screenshots/en/fingerprint.png" width="360"> | Waiting for the fingerprint: title, request text, “Use password”, “Cancel” |
| <img src="docs/screenshots/en/password.png" width="360"> | Password entry: focused field with a placeholder |
| <img src="docs/screenshots/en/error.png" width="360"> | Wrong password: red outline and shake |
| <img src="docs/screenshots/en/locked.png" width="360"> | Locked account: warning, password entry hidden |

## Requirements

| Component | Version |
|---|---|
| Quickshell | ≥ 0.3 (`Quickshell.Services.Polkit` module) |
| Całestia shell | current |
| polkit | — |
| fprintd | optional — fingerprint only |

## Install

```bash
git clone https://github.com/dev-eber/caelestia-polkit-agent.git \
  ~/.config/caelestia/plugins/polkit-agent
```

Disable the stock agent. On Plasma 6 it is a user service, and a re-login starts it again unless
it is masked:

```bash
systemctl --user stop plasma-polkit-agent.service
systemctl --user mask plasma-polkit-agent.service
```

If another agent still owns the polkit subject, the plugin cannot register: it shows a desktop
notification explaining this instead of failing silently.

Restart the shell:

```bash
systemctl --user restart caelestia-shell.service
```

The plugin is picked up by Całestia's `PluginLoader` automatically; it can be disabled in the settings
(`Plugins` → `disabledPlugins`).

## PAM

For fingerprint authentication in polkit requests, `/etc/pam.d/polkit-1`:

```
#%PAM-1.0
auth        sufficient  pam_fprintd.so max-tries=2 timeout=30
auth        include     system-auth
account     include     system-auth
password    include     system-auth
session     include     system-auth
```

> If fprintd is not installed, drop the `pam_fprintd` line — the dialog will use the password only.

`timeout` is how long to wait for a finger before PAM falls back to the password.

## Localisation

The language follows the system locale: `LC_ALL` → `LC_MESSAGES` → `LANG` → `Qt.locale()`, including the
region (`pt_BR`, `zh_CN`, `zh_TW`). Unknown languages fall back to English.

Supported: `en` `ru` `uk` `be` `de` `fr` `es` `it` `pt` `pt_BR` `nl` `pl` `cs` `sk` `hu` `ro` `bg` `el`
`tr` `sv` `da` `nb` `fi` `et` `lv` `lt` `is` `he` `ar` `fa` `hi` `th` `vi` `id` `ms` `zh_CN` `zh_TW`
`ja` `ko` `ca` `gl` `eu` `sr` `hr` `sl` `mk` `sq` `ka` `hy` `az` `kk` `uz`.

Adding a language is a single entry in `i18n.js` (keys: `fpPrompt`, `enterPassword`, `authRequired`,
`usePassword`, `cancel`, `password`, `locked`, `fpTimeout`, `wrongPassword`).

## Limitations

PAM is sequential: `pam_fprintd` holds the conversation, so a password typed before PAM asks for it is
buffered and delivered when it does (after the fingerprint window). Interrupting the fingerprint wait from
the button is impossible: the polkit helper runs as root inside a sandbox (`ProtectHome`, `PrivateTmp`,
read-only `/var`), so neither a flag file nor a signal reaches it.

## Structure

```
caelestia-polkit-agent/
├── main.qml                 # the dialog (Scope + StyledWindow)
├── i18n.js                  # 52 languages, selected by system locale
├── metadata.json            # Całestia plugin manifest
├── CHANGELOG.md             # release history (Keep a Changelog)
├── scripts/release.sh       # bump version, tag, push, publish release + archive
├── .github/workflows/       # CI: tag must match metadata.json version
├── docs/screenshots/<lang>/*.png  # screenshots
├── README.md                # English (default)
├── README.ru.md             # Russian
├── README.zh.md             # Chinese
├── README.fr.md             # French
└── LICENSE                  # MIT
```

## License

MIT
