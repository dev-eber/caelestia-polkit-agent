# caelestia-polkit-agent

[English](README.md) · **Русский** · [中文](README.zh.md) · [Français](README.fr.md)

Диалог аутентификации **polkit** для [Całestia](https://github.com/caelestia-dots) / [Quickshell](https://quickshell.org) —
отпечаток пальца и пароль в одном компактном окне, целиком в стиле оболочки (Material You токены,
типографика и анимации).

Заменяет штатный `polkit-kde-authentication-agent-1`.

<p align="center">
  <img src="docs/screenshots/ru/fingerprint.png" width="440" alt="Ожидание отпечатка">
  <img src="docs/screenshots/ru/password.png" width="440" alt="Ввод пароля">
</p>

## Возможности

- **Отпечаток.** Пульсирующая иконка сенсора, заголовок «Приложите палец к сенсору» и текст запроса —
  видно, что именно авторизуем, ещё до касания.
- **Пароль.** Кнопка «Использовать пароль» на всю ширину морфится в поле ввода; фокус ставится сразу,
  Enter отправляет, стрелка в поле тоже.
- **Ошибка.** Неверный пароль — поле дёргается, очищается и обводится красной рамкой. Сообщения PAM
  тоже локализуются.
- **Блокировка аккаунта.** Если `pam_faillock` временно заблокировал пользователя, диалог показывает
  «Аккаунт заблокирован до HH:MM — войдите отпечатком», а кнопка пароля и поле скрываются, пока есть
  путь по отпечатку: пароль всё равно будет отклонён, а отпечаток проверяется до faillock и продолжает
  работать. Без пути по отпечатку (нет сенсора, нет отпечатков или в `/etc/pam.d/polkit-1` нет
  `pam_fprintd`) поле остаётся доступным, потому что это единственный способ войти.
- **Нет сенсора / отпечатков.** Плагин проверяет `fprintd-list` и сразу открывает поле пароля, если
  отпечаток недоступен. **fprintd не обязателен:** без него диалог запрашивает только пароль.
- **Sudo.** Та же карточка отвечает на запросы `sudo -A` через `askpass.py` (см. ниже).
- **Локализация.** 52 языка, выбор по системной локали; английский — fallback.
- **Компактность.** Карточка 340 px, центрируется на активном мониторе (KWin).

## Скриншоты

| Состояние | Что показано |
|---|---|
| <img src="docs/screenshots/ru/fingerprint.png" width="360"> | Ожидание отпечатка: заголовок, текст запроса, «Использовать пароль», «Отмена» |
| <img src="docs/screenshots/ru/password.png" width="360"> | Ввод пароля: поле с фокусом и подсказкой |
| <img src="docs/screenshots/ru/error.png" width="360"> | Неверный пароль: красная рамка и тряска |
| <img src="docs/screenshots/ru/locked.png" width="360"> | Аккаунт заблокирован: предупреждение; поле скрывается только при наличии отпечатка |

## Требования

| Компонент | Версия |
|---|---|
| Quickshell | ≥ 0.3 (модуль `Quickshell.Services.Polkit`) |
| Całestia shell | актуальная |
| polkit | — |
| fprintd | опционально — только для отпечатка |
| glib2 (`gdbus`) | опционально — карточка отпечатка для sudo |

## Установка

```bash
git clone https://github.com/dev-eber/caelestia-polkit-agent.git \
  ~/.config/caelestia/plugins/polkit-agent
```

Плагин сам забирает субъект polkit: при запуске он останавливает штатный агент Plasma и маскирует
`plasma-polkit-agent.service`, чтобы после перелогина тот не вернулся. Если вы удалите плагин,
верните штатный агент:

```bash
systemctl --user unmask plasma-polkit-agent.service
systemctl --user start plasma-polkit-agent.service
```

Если субъектом polkit всё ещё владеет другой агент, плагин не сможет зарегистрироваться: вместо
тихого отказа он покажет уведомление с объяснением.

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

> Если fprintd не установлен, уберите строку с `pam_fprintd` — диалог будет использовать только пароль.

`timeout` — сколько секунд ждать палец, прежде чем PAM перейдёт на пароль.

## Sudo (askpass)

Пароль для `sudo -A` запрашивается той же карточкой. Укажите `SUDO_ASKPASS` на `askpass.py`:

```bash
SUDO_ASKPASS=~/.config/caelestia/plugins/polkit-agent/askpass.py sudo -A apt upgrade
```

Хелпер обращается к запущенной оболочке через приватный сокет в `XDG_RUNTIME_DIR` и возвращает пароль
sudo на stdout. Если оболочка или плагин не запущены, используется kdialog или zenity — sudo продолжает
работать во время перезапуска оболочки и до входа в сессию. Одновременно показывается один запрос;
Esc или «Отмена» отклоняют его (sudo завершается, как при неверном пароле).

Отпечаток для `sudo` проверяет PAM: если в `/etc/pam.d/sudo` есть `pam_fprintd` (обычная настройка на
системе с датчиком), sudo сначала ждёт палец и только потом просит пароль. Плагин слушает проверку
fprintd в системной шине и показывает ту же карточку, что и polkit: пульсирующий отпечаток, кнопку
«Использовать пароль», которая морфится в поле, и «Отмену» на том же месте. В карточке видно команду
sudo, которая ждёт подтверждения; фокус клавиатуры тот же, а неверный пароль переспрашивается в той же
карточке — поле дёргается и очищается, как при отклонённом пароле polkit. «Отмена» (или Esc) прерывает
ожидающий запрос sudo до запуска команды. Состояние отпечатка закрывается при совпадении или через
30 с; ввод пароля подхватывает, когда шаг PAM с отпечатком сдаётся.
Пока сессия заблокирована, карточка скрыта, поэтому после разблокировки она не остаётся на экране.

## Локализация

Язык определяется системной локалью: `LC_ALL` → `LC_MESSAGES` → `LANG` → `Qt.locale()`, с учётом региона
(`pt_BR`, `zh_CN`, `zh_TW`). Если языка нет — английский.

Поддерживаются 52 языка:

| | | | |
|---|---|---|---|
| `en` English | `ru` Русский | `uk` Українська | `be` Беларуская |
| `de` Deutsch | `fr` Français | `es` Español | `it` Italiano |
| `pt` Português | `pt_BR` Português (BR) | `nl` Nederlands | `pl` Polski |
| `cs` Čeština | `sk` Slovenčina | `hu` Magyar | `ro` Română |
| `bg` Български | `el` Ελληνικά | `tr` Türkçe | `sv` Svenska |
| `da` Dansk | `nb` Norsk bokmål | `fi` Suomi | `et` Eesti |
| `lv` Latviešu | `lt` Lietuvių | `is` Íslenska | `he` עברית |
| `ar` العربية | `fa` فارسی | `hi` हिन्दी | `th` ไทย |
| `vi` Tiếng Việt | `id` Bahasa Indonesia | `ms` Bahasa Melayu | `zh_CN` 简体中文 |
| `zh_TW` 繁體中文 | `ja` 日本語 | `ko` 한국어 | `ca` Català |
| `gl` Galego | `eu` Euskara | `sr` Srpski | `hr` Hrvatski |
| `sl` Slovenščina | `mk` Македонски | `sq` Shqip | `ka` ქართული |
| `hy` Հայերեն | `az` Azərbaycanca | `kk` Қазақша | `uz` Oʻzbekcha |

Добавить язык — одна запись в `i18n.js` (ключи: `fpPrompt`, `enterPassword`, `authRequired`,
`usePassword`, `cancel`, `password`, `locked`, `fpTimeout`, `wrongPassword`).

## Ограничения

PAM последовательный: `pam_fprintd` удерживает диалог, поэтому пароль, введённый раньше, чем PAM его
запросит, остаётся в поле и уходит в момент запроса (после окна отпечатка). Прервать ожидание пальца по
кнопке нельзя: хелпер polkit работает от root в песочнице (`ProtectHome`, `PrivateTmp`, `/var` только
на чтение), поэтому ни флаг-файл, ни сигнал до него не доходят.

## Структура

```
caelestia-polkit-agent/
├── main.qml                 # диалог (Scope + StyledWindow)
├── askpass.py               # хелпер, направляющий запросы `sudo -A` в диалог
├── FingerprintPulse.qml     # пульсирующий отпечаток, общий для обеих карточек
├── i18n.js                  # 52 языка, выбор по системной локали
├── metadata.json            # манифест плагина Całestia
├── docs/screenshots/<lang>/*.png  # скриншоты
├── README.md                # английский (по умолчанию)
├── README.ru.md             # русский
├── README.zh.md             # китайский
├── README.fr.md             # французский
└── LICENSE                  # MIT
```

## Лицензия

MIT
