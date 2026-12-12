# caelestia-polkit-agent

Диалог аутентификации **polkit** для [Całestia](https://github.com/caelestia-dots) / [Quickshell](https://quickshell.org) —
отпечаток пальца и пароль в одном компактном окне, целиком в стиле оболочки (Material You токены,
типографика и анимации Całestia).

Заменяет штатный `polkit-kde-authentication-agent-1`.

<p align="center">
  <img src="docs/screenshots/fingerprint.png" width="440" alt="Ожидание отпечатка">
  <img src="docs/screenshots/password.png" width="440" alt="Ввод пароля">
</p>

---

## Возможности

**Отпечаток.** Пульсирующая иконка сенсора, заголовок «Приложите палец к сенсору» и текст запроса —
видно, что именно авторизуем, ещё до касания.

**Пароль.** Кнопка «Использовать пароль» на всю ширину морфится в поле ввода; фокус ставится сразу,
Enter отправляет, стрелка в поле тоже.

**Ошибка.** Неверный пароль — поле дёргается, очищается и обводится красной рамкой.
Поддерживаются сообщения PAM (в том числе локализованные).

**Блокировка аккаунта.** Если `pam_faillock` временно заблокировал пользователя, диалог показывает
«Аккаунт заблокирован до HH:MM — войдите отпечатком», а кнопка пароля и поле скрываются: пароль всё
равно будет отклонён, а отпечаток проверяется до faillock и продолжает работать.

**Нет сенсора / отпечатков.** Плагин проверяет `fprintd-list` и сразу открывает поле пароля, если
отпечаток недоступен.

**Компактность.** Карточка 340 px, центрируется на активном мониторе (KWin).

**Локализация.** Строки берутся из словаря в `main.qml` и выбираются по языку Całestia
(`GlobalConfig.general.language`), а при `system` — по `LC_ALL`/`LANG`. Сейчас есть **ru**, **uk** и
**en**; для остальных локалей используется английский.


## Скриншоты

| Состояние | Что показано |
|---|---|
| <img src="docs/screenshots/fingerprint.png" width="360"> | Ожидание отпечатка: заголовок, текст запроса, «Использовать пароль», «Отмена» |
| <img src="docs/screenshots/password.png" width="360"> | Ввод пароля: поле с фокусом и подсказкой |
| <img src="docs/screenshots/error.png" width="360"> | Неверный пароль: красная рамка и тряска |
| <img src="docs/screenshots/locked.png" width="360"> | Аккаунт заблокирован: предупреждение, ввод пароля скрыт |

## Требования

| Компонент | Версия |
|---|---|
| Quickshell | ≥ 0.3 (модуль `Quickshell.Services.Polkit`) |
| Całestia shell | актуальная |
| polkit | — |
| fprintd | для отпечатка |

## Установка

```bash
git clone https://github.com/dev-eber/caelestia-polkit-agent.git \
  ~/.config/caelestia/plugins/polkit-agent
```

Отключите штатный агент:

```bash
# ~/.config/autostart/polkit-kde-authentication-agent-1.desktop
Hidden=true
```

Перезапустите оболочку:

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

`timeout` — сколько секунд ждать палец, прежде чем PAM перейдёт на пароль.

## Ограничения

PAM последовательный: `pam_fprintd` удерживает диалог, поэтому пароль, введённый раньше, чем PAM его
запросит, буферизуется и уходит в момент запроса (после окна отпечатка). Прервать ожидание пальца по
кнопке нельзя: хелпер polkit работает от root в песочнице (`ProtectHome`, `PrivateTmp`, `/var` только
на чтение), поэтому ни флаг-файл, ни сигнал до него не доходят.

## Структура

```
caelestia-polkit-agent/
├── main.qml                 # диалог (Scope + StyledWindow)
├── metadata.json            # манифест плагина Całestia
├── docs/screenshots/*.png   # скриншоты
├── LICENSE
└── README.md
```

---

## English

A minimal polkit authentication agent for Całestia/Quickshell with fingerprint and password support.
Compact 340 px card, Material You tokens, pulsing fingerprint prompt, pill button that morphs into the
password field, shake + red outline on a wrong password, and a faillock notice that hides the password
path while the account is locked. Requires Quickshell ≥ 0.3; drop it into
`~/.config/caelestia/plugins/polkit-agent`, disable `polkit-kde-authentication-agent-1`, restart the
shell. Strings are localised (ru/uk/en) with English as the fallback; the language follows
Całestia's language setting or the system locale.

## Лицензия / License

MIT
