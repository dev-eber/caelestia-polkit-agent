# caelestia-polkit-agent

Диалог аутентификации **polkit** в стиле [Całestia](https://github.com/caelestia-dots) для [Quickshell](https://quickshell.org): отпечаток пальца и пароль в одном компактном окне.

Заменяет штатный `polkit-kde-authentication-agent-1`.

## Возможности

- **Отпечаток** — пульсирующая иконка, заголовок «Приложите палец к сенсору», под ним текст запроса (что именно авторизуем).
- **Пароль** — кнопка «Использовать пароль» во всю ширину морфится в поле ввода; поддержка Enter и стрелки отправки.
- **Ошибка пароля** — поле дёргается, очищается и обводится красным (как на локскрине Całestia).
- **Блокировка аккаунта** — при активном `pam_faillock` показывается «Аккаунт заблокирован до HH:MM — войдите отпечатком», ввод пароля при этом скрыт (отпечаток проверяется до faillock и продолжает работать).
- **Нет сенсора / отпечатков** — проверка через `fprintd-list`, сразу открывается поле пароля.
- **Стиль** — цвета, типографика, радиусы и анимации из токенов Całestia (`Colours.palette.*`, `Tokens.*`).
- **Компактность** — карточка 340 px, центрируется на активном мониторе (KWin).

## Требования

| Компонент | Версия |
|---|---|
| Quickshell | ≥ 0.3 (модуль `Quickshell.Services.Polkit`) |
| Całestia shell | актуальная |
| polkit | — |
| fprintd | для отпечатка |

## Установка

```bash
git clone <repo> ~/.config/caelestia/plugins/polkit-agent
```

Отключить штатный агент:

```bash
~/.config/autostart/polkit-kde-authentication-agent-1.desktop
# добавить: Hidden=true
```

Перезапустить оболочку:

```bash
systemctl --user restart caelestia-shell.service
```

Плагин подхватывается `PluginLoader` Całestia автоматически; отключить можно в настройках
(`Plugins` → `disabledPlugins`).

## PAM

Для отпечатка в polkit-запросах `/etc/pam.d/polkit-1`:

```
#%PAM-1.0
auth        sufficient  pam_fprintd.so max-tries=2 timeout=30
auth        include     system-auth
account     include     system-auth
password    include     system-auth
session     include     system-auth
```

`timeout` — сколько ждать палец до перехода на пароль.

## Ограничения

PAM последовательный: `pam_fprintd` удерживает диалог, поэтому пароль, введённый
раньше, чем PAM его запросит, буферизуется и уходит в момент запроса (после таймаута
отпечатка). Прервать ожидание пальца из пользовательской сессии нельзя: хелпер polkit
работает от root в песочнице (`ProtectHome`, `PrivateTmp`, `/var` только на чтение),
поэтому ни флаг-файл, ни сигнал до него не доходят.

## Структура

```
.
├── main.qml        # сам диалог (Scope + StyledWindow)
├── metadata.json   # манифест плагина Całestia
├── LICENSE
└── README.md
```

## Лицензия

MIT
