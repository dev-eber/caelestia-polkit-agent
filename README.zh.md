# caelestia-polkit-agent

[English](README.md) · [Русский](README.ru.md) · **中文** · [Français](README.fr.md)

适用于 [Całestia](https://github.com/caelestia-dots) / [Quickshell](https://quickshell.org) 的 **polkit** 认证对话框——
指纹与密码集成在一张紧凑的卡片中，完全采用桌面外壳的 Material You 令牌、排版与动画风格。

用于替代系统自带的 `polkit-kde-authentication-agent-1`。

<p align="center">
  <img src="docs/screenshots/zh/fingerprint.png" width="440" alt="等待指纹">
  <img src="docs/screenshots/zh/password.png" width="440" alt="输入密码">
</p>

## 功能

- **指纹。** 脉冲的传感器图标，“请将手指放在传感器上”标题以及请求文本——在触碰之前就能看到正在授权什么。
- **密码。** 全宽的“使用密码”按钮会变形为输入框；自动获得焦点，Enter 提交，输入框内的箭头同样可以提交。
- **错误提示。** 密码错误时输入框抖动、清空并显示红色边框；PAM 的消息也会被翻译。
- **账户锁定。** 当 `pam_faillock` 暂时锁定用户时，对话框显示“账户已锁定至 HH:MM — 请使用指纹登录”，
  并在存在指纹方式时隐藏密码输入：此时密码必然被拒绝，而指纹在 faillock 之前校验，仍然有效。
  若没有指纹方式（没有传感器、未录入指纹，或 `/etc/pam.d/polkit-1` 中没有 `pam_fprintd`），
  输入框保持可用，因为这是唯一的登录方式。
- **无传感器 / 无指纹。** 插件会检查 `fprintd-list`，若指纹不可用则直接显示密码输入框。
  **fprintd 为可选组件：** 未安装时对话框只要求输入密码。
- **Sudo。** 同一张卡片通过 `askpass.py` 响应 `sudo -A` 的密码请求（见下文）。
- **多语言。** 52 种语言，根据系统区域设置自动选择；英语为后备。
- **紧凑。** 340 px 卡片，居中显示在当前活动的显示器上（KWin）。

## 截图

| 状态 | 说明 |
|---|---|
| <img src="docs/screenshots/zh/fingerprint.png" width="360"> | 等待指纹：标题、请求文本、“使用密码”、“取消” |
| <img src="docs/screenshots/zh/password.png" width="360"> | 输入密码：带占位符的聚焦输入框 |
| <img src="docs/screenshots/zh/error.png" width="360"> | 密码错误：红色边框并抖动 |
| <img src="docs/screenshots/zh/locked.png" width="360"> | 账户已锁定：显示警告；仅在存在指纹方式时隐藏输入框 |

## 依赖

| 组件 | 版本 |
|---|---|
| Quickshell | ≥ 0.3（`Quickshell.Services.Polkit` 模块） |
| Całestia shell | 最新版 |
| polkit | — |
| fprintd | 可选 — 仅用于指纹 |
| glib2（`gdbus`） | 可选 — sudo 的指纹卡片 |

## 安装

```bash
git clone https://github.com/dev-eber/caelestia-polkit-agent.git \
  ~/.config/caelestia/plugins/polkit-agent
```

插件会自行接管 polkit 主体：启动时停止自带的 Plasma 代理并屏蔽 `plasma-polkit-agent.service`，
这样重新登录后它不会再启动。若之后移除插件，请恢复自带代理：

```bash
systemctl --user unmask plasma-polkit-agent.service
systemctl --user start plasma-polkit-agent.service
```

如果 polkit 主体仍被其他代理占用，插件无法注册：它会弹出桌面通知说明原因，而不是静默失败。

重启外壳：

```bash
systemctl --user restart caelestia-shell.service
```

插件会被 Całestia 的 `PluginLoader` 自动加载；也可在设置中禁用（`Plugins` → `disabledPlugins`）。

## PAM

要在 polkit 请求中使用指纹，请编辑 `/etc/pam.d/polkit-1`：

```
#%PAM-1.0
auth        sufficient  pam_fprintd.so max-tries=2 timeout=30
auth        include     system-auth
account     include     system-auth
password    include     system-auth
session     include     system-auth
```

> 如果未安装 fprintd，请删除 `pam_fprintd` 行——对话框将只使用密码。

`timeout` 是等待手指多久后回退到密码。

## Sudo（askpass）

`sudo -A` 的密码由同一张卡片询问。将 `SUDO_ASKPASS` 指向 `askpass.py`：

```bash
SUDO_ASKPASS=~/.config/caelestia/plugins/polkit-agent/askpass.py sudo -A apt upgrade
```

该助手通过 `XDG_RUNTIME_DIR` 中的私有套接字请求正在运行的 shell，并把密码打印回 sudo。如果 shell
或插件未运行，则回退到 kdialog 或 zenity，因此在 shell 重启期间或登录前 sudo 仍可使用。同一时间只
显示一个请求；按 Esc 或「取消」会拒绝它（sudo 会像密码错误一样失败）。

`sudo` 的指纹由 PAM 校验：如果 `/etc/pam.d/sudo` 使用 `pam_fprintd`（启用指纹的系统的默认配置），
sudo 会先等待手指，之后才询问密码。插件监听系统总线上的 fprintd 校验，并显示与 polkit 相同的卡片：
脉冲指纹、“使用密码”按钮会变为输入框，取消按钮也在同一位置。卡片会显示正在等待确认的 sudo 命令，
并保持相同的键盘焦点；密码错误时会在同一卡片中重新提示——输入框抖动并清空，与 polkit 拒绝密码时
一致。取消（或 Esc）会在命令启动前中断待处理的 sudo 请求。指纹状态在匹配或 30 秒后关闭；当 PAM
的指纹步骤放弃后由密码输入接管。
会话锁定时卡片会隐藏，因此解锁后不会残留在屏幕上。

## 多语言

语言跟随系统区域设置：`LC_ALL` → `LC_MESSAGES` → `LANG` → `Qt.locale()`，并区分地区
（`pt_BR`、`zh_CN`、`zh_TW`）。未知语言回退到英语。

已支持：`en` `ru` `uk` `be` `de` `fr` `es` `it` `pt` `pt_BR` `nl` `pl` `cs` `sk` `hu` `ro` `bg` `el`
`tr` `sv` `da` `nb` `fi` `et` `lv` `lt` `is` `he` `ar` `fa` `hi` `th` `vi` `id` `ms` `zh_CN` `zh_TW`
`ja` `ko` `ca` `gl` `eu` `sr` `hr` `sl` `mk` `sq` `ka` `hy` `az` `kk` `uz`。

新增语言只需在 `i18n.js` 中添加一条记录（键：`fpPrompt`、`enterPassword`、`authRequired`、
`usePassword`、`cancel`、`password`、`locked`、`fpTimeout`、`wrongPassword`）。

## 局限性

PAM 是顺序执行的：`pam_fprintd` 会占用会话，因此在 PAM 请求密码之前输入的密码会留在输入框中，并在请求时提交
（即在指纹等待窗口之后）。无法通过按钮中断指纹等待：polkit 助手以 root 身份运行在沙箱中
（`ProtectHome`、`PrivateTmp`、只读的 `/var`），标记文件或信号都无法送达。

## 项目结构

```
caelestia-polkit-agent/
├── main.qml                 # 对话框（Scope + StyledWindow）
├── askpass.py               # 将 `sudo -A` 请求转给对话框的助手
├── FingerprintPulse.qml     # 两张卡片共用的脉冲指纹
├── i18n.js                  # 52 种语言，按系统区域设置选择
├── metadata.json            # Całestia 插件清单
├── docs/screenshots/<lang>/*.png  # 截图
├── README.md                # 英语（默认）
├── README.ru.md             # 俄语
├── README.zh.md             # 中文
├── README.fr.md             # 法语
└── LICENSE                  # MIT
```

## 许可证

MIT
