pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Services.Polkit
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services

// Polkit authentication agent in the Caelestia style.
//
// Compact dialog with two states:
//   * waiting for the sensor -> pulsing fingerprint, one wide "Использовать пароль"
//     pill that morphs into the password field, destructive "Отмена" below it
//   * PAM asks for the password -> the same pill already shows the field
//
// PAM cannot switch modules mid-conversation, so a password typed before PAM asks is
// buffered and submitted the moment pam_unix prompts (pam_fprintd times out first).
Scope {
    id: root

    // ---- i18n ----
    // Strings live in a plain dictionary so the plugin stays self-contained: the shell's
    // Qt translator singleton is bound by shell.qml and overriding it would fight that binding.
    readonly property string lang: {
        const pref = `${GlobalConfig?.general?.language ?? "system"}`.toLowerCase();
        const sys = `${Quickshell.env("LC_ALL") || Quickshell.env("LC_MESSAGES") || Quickshell.env("LANG") || Qt.locale().name || "en"}`.toLowerCase();
        const code = (pref !== "system" && pref.length >= 2 ? pref : sys).slice(0, 2);
        return root.strings[code] !== undefined ? code : "en";
    }

    readonly property var strings: ({
        ru: {
            fpPrompt: "Приложите палец к сенсору",
            enterPassword: "Введите пароль",
            authRequired: "Требуется аутентификация",
            usePassword: "Использовать пароль",
            cancel: "Отмена",
            password: "Пароль",
            locked: "Аккаунт заблокирован до %1 — войдите отпечатком",
            fpTimeout: "Время ожидания пальца истекло",
            wrongPassword: "Неверный пароль"
        },
        uk: {
            fpPrompt: "Прикладіть палець до сенсора",
            enterPassword: "Введіть пароль",
            authRequired: "Потрібна автентифікація",
            usePassword: "Використати пароль",
            cancel: "Скасувати",
            password: "Пароль",
            locked: "Акаунт заблоковано до %1 — увійдіть відбитком",
            fpTimeout: "Час очікування пальця минув",
            wrongPassword: "Невірний пароль"
        },
        en: {
            fpPrompt: "Place your finger on the sensor",
            enterPassword: "Enter password",
            authRequired: "Authentication required",
            usePassword: "Use password",
            cancel: "Cancel",
            password: "Password",
            locked: "Account locked until %1 — use your fingerprint",
            fpTimeout: "Fingerprint wait timed out",
            wrongPassword: "Wrong password"
        }
    })

    function t(key) {
        const dict = root.strings[root.lang] ?? root.strings.en;
        let out = dict[key] ?? root.strings.en[key] ?? key;
        for (let i = 1; i < arguments.length; i++)
            out = out.replace("%" + i, arguments[i]);
        return out;
    }


    readonly property var flow: agent.flow
    readonly property bool active: agent.isActive
    readonly property bool pamWantsResponse: root.active && (root.flow?.isResponseRequired ?? false)
    readonly property string pamText: `${root.flow?.supplementaryMessage ?? ""} ${root.flow?.message ?? ""}`

    property bool passwordMode: false
    property string pendingPassword: ""

    // sensor + enrolled prints; probed while no authentication is running
    property bool authError: false
    property bool accountLocked: false
    property string lockUntil: ""
    property bool fingerprintAvailable: true
    property bool probeKnown: false

    readonly property bool showField: root.passwordMode
    readonly property bool waitingFinger: !root.showField && /finger|fingerprint|палец/i.test(root.pamText)

    function refreshLock(): void {
        faillockProbe.running = true;
    }

    onActiveChanged: {
        if (root.active) {
            root.refreshLock();
            // no sensor, or a sensor without enrolled prints -> password straight away
            root.passwordMode = !root.fingerprintAvailable;
        } else {
            root.passwordMode = false;
            root.pendingPassword = "";
            probeTimer.restart();
        }
    }

    Component.onCompleted: probe.running = true

    Timer {
        id: lockPoll
        interval: 30000
        repeat: true
        running: root.active
        onTriggered: root.refreshLock()
    }

    Process {
        id: faillockProbe

        command: ["bash", "-c", "faillock --user \"$USER\" 2>/dev/null"]

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").split("\n").filter(l => /\sV\s*$/.test(l));
                if (lines.length === 0) {
                    root.accountLocked = false;
                    root.lockUntil = "";
                    return;
                }
                const stamp = lines[lines.length - 1].slice(0, 19);
                const t = new Date(stamp.replace(" ", "T")).getTime() + 600000;
                root.accountLocked = Date.now() < t;
                if (root.accountLocked)
                    root.passwordMode = false;
                const d = new Date(t);
                root.lockUntil = `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
            }
        }
    }

    Timer {
        id: probeTimer
        interval: 1200
        onTriggered: probe.running = true
    }

    Process {
        id: probe

        command: ["bash", "-c", "fprintd-list \"$USER\" 2>&1 || true"]

        stdout: StdioCollector {
            onStreamFinished: {
                const t = text || "";
                const m = /found (\d+) devices/.exec(t);
                const devices = m ? parseInt(m[1], 10) : 0;
                const prints = /^\s+- #\d+:/m.test(t);
                root.fingerprintAvailable = devices > 0 && prints;
                root.probeKnown = true;
            }
        }
    }

    function onAuthError(): void {
        if (!root.showField)
            return;
        root.authError = true;
        input.text = "";
        shakeAnim.restart();
        errorClear.restart();
    }

    function pamText2(text: string): string {
        if (!text)
            return "";
        const m = text.trim();
        if (/^password:\s*$/i.test(m))
            return "";
        if (/verification timed out/i.test(m))
            return root.t("fpTimeout");
        if (/place your finger/i.test(m))
            return root.t("fpPrompt");
        if (/authentication failure|incorrect password/i.test(m))
            return root.t("wrongPassword");
        if (/authentication is required/i.test(m))
            return root.t("authRequired");
        return text;
    }

    function submitPassword(): void {
        if (!root.flow || input.text.length === 0)
            return;
        if (root.pamWantsResponse) {
            root.flow.submit(input.text);
        } else {
            root.pendingPassword = input.text;
            root.passwordMode = true;
        }
        input.text = "";
    }

    Connections {
        target: root.flow

        function onIsResponseRequiredChanged() {
            if (root.pamWantsResponse && root.pendingPassword.length > 0) {
                root.flow.submit(root.pendingPassword);
                root.pendingPassword = "";
            }
            if (root.pamWantsResponse)
                input.forceActiveFocus();
        }

        function onSupplementaryIsErrorChanged() {
            if (root.flow?.supplementaryIsError)
                root.onAuthError();
        }

        function onFailedChanged() {
            if (root.flow?.failed)
                root.onAuthError();
        }
    }

    Timer {
        id: errorClear
        interval: 1600
        onTriggered: root.authError = false
    }

    SequentialAnimation {
        id: shakeAnim

        NumberAnimation { target: shakeTranslate; property: "x"; to: -7; duration: 60 }
        NumberAnimation { target: shakeTranslate; property: "x"; to: 7; duration: 70 }
        NumberAnimation { target: shakeTranslate; property: "x"; to: -5; duration: 70 }
        NumberAnimation { target: shakeTranslate; property: "x"; to: 5; duration: 70 }
        NumberAnimation { target: shakeTranslate; property: "x"; to: 0; duration: 60 }
    }

    PolkitAgent {
        id: agent
    }

    StyledWindow {
        id: win

        screen: {
            const name = Kwin.activeOutputName;
            return Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        }
        name: "polkit-agent"
        WlrLayershell.namespace: "polkit"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: root.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        visible: root.active
        color: "transparent"

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        Rectangle {
            anchors.fill: parent
            color: Colours.palette.m3scrim
            opacity: 0.55
        }

        Rectangle {
            id: card

            anchors.centerIn: parent
            width: Math.min(340, win.width - 48)
            implicitHeight: content.implicitHeight + 18 * 2
            radius: Tokens.rounding.extraLarge
            color: Colours.palette.m3surfaceContainerHigh
            border.width: 1
            border.color: Colours.palette.m3outlineVariant

            ColumnLayout {
                id: content

                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                // compact pulsing fingerprint
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: root.waitingFinger ? 84 : 0
                    visible: root.waitingFinger

                    Rectangle {
                        anchors.centerIn: parent
                        width: 60
                        height: 60
                        radius: width / 2
                        color: "transparent"
                        border.width: 1.5
                        border.color: Colours.palette.m3primary
                        opacity: 0

                        SequentialAnimation on scale {
                            running: root.waitingFinger
                            loops: Animation.Infinite
                            NumberAnimation { from: 0.85; to: 1.5; duration: 1700; easing.type: Easing.OutCubic }
                        }
                        SequentialAnimation on opacity {
                            running: root.waitingFinger
                            loops: Animation.Infinite
                            NumberAnimation { from: 0.5; to: 0; duration: 1700; easing.type: Easing.OutCubic }
                        }
                    }

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: "fingerprint"
                        color: Colours.palette.m3primary
                        fontStyle: Tokens.font.icon.large

                        SequentialAnimation on scale {
                            running: root.waitingFinger
                            loops: Animation.Infinite
                            NumberAnimation { from: 1; to: 1.08; duration: 850; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 1.08; to: 1; duration: 850; easing.type: Easing.InOutSine }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: {
                        if (root.passwordMode)
                            return root.pamText2(root.flow?.inputPrompt) || root.t("enterPassword");
                        if (root.pamWantsResponse)
                            return root.t("enterPassword");
                        if (root.waitingFinger)
                            return root.t("fpPrompt");
                        return root.t("authRequired");
                    }
                    color: Colours.palette.m3onSurface
                    font: Tokens.font.title.small
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: text.length > 0
                    text: {
                        return root.flow?.message || "";
                    }
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: root.accountLocked
                    text: root.t("locked", root.lockUntil)
                    color: Colours.palette.m3error
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: !!root.flow?.supplementaryMessage && !root.waitingFinger && !/finger|fingerprint|палец/i.test(root.flow?.supplementaryMessage ?? "")
                    text: root.pamText2(root.flow?.supplementaryMessage)
                    color: root.flow?.supplementaryIsError ? Colours.palette.m3error : Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                // ---- the pill: "Использовать пароль" -> password field ----
                Rectangle {
                    id: pill

                    visible: !root.accountLocked
                    Layout.fillWidth: true
                    implicitHeight: 44
                    radius: root.showField ? Tokens.rounding.medium : Tokens.rounding.large
                    color: root.showField ? Colours.palette.m3surfaceContainerHighest : (pillHover.hovered ? Colours.palette.m3surfaceContainerHighest : Colours.palette.m3surfaceContainer)
                    border.width: root.authError ? 2 : (root.showField ? (input.activeFocus ? 2 : 1) : 0)
                    border.color: root.authError ? Colours.palette.m3error : (input.activeFocus ? Colours.palette.m3primary : Colours.palette.m3outlineVariant)

                    transform: Translate {
                        id: shakeTranslate
                    }

                    Behavior on color {
                        ColorAnimation { duration: Tokens.anim.durations.small }
                    }
                    Behavior on radius {
                        NumberAnimation { duration: Tokens.anim.durations.small }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !root.showField
                        text: root.t("usePassword")
                        color: Colours.palette.m3onSurface
                        font: Tokens.font.label.large
                    }

                    TextInput {
                        id: input

                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 40
                        verticalAlignment: TextInput.AlignVCenter
                        visible: root.showField
                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        color: Colours.palette.m3onSurface
                        selectionColor: Colours.palette.m3primary
                        selectedTextColor: Colours.palette.m3onPrimary
                        font: Tokens.font.body.medium
                        focus: root.showField
                        onAccepted: root.submitPassword()
                        onVisibleChanged: if (visible) forceActiveFocus()
                    }

                    Text {
                        anchors.fill: input
                        verticalAlignment: Text.AlignVCenter
                        visible: root.showField && input.text.length === 0
                        text: root.t("password")
                        color: Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.body.medium
                    }

                    // submit affordance inside the field
                    MaterialIcon {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.showField && input.text.length > 0
                        text: "arrow_forward"
                        color: Colours.palette.m3primary
                        fontStyle: Tokens.font.icon.small

                        TapHandler {
                            onTapped: root.submitPassword()
                        }
                    }

                    HoverHandler {
                        id: pillHover
                        enabled: !root.showField
                    }

                    TapHandler {
                        enabled: !root.showField
                        onTapped: {
                            root.passwordMode = true;
                            input.forceActiveFocus();
                        }
                    }
                }

                // ---- destructive cancel, full width under the pill ----
                ButtonBase {
                    Layout.fillWidth: true
                    fillWidth: true
                    implicitWidth: 200
                    implicitHeight: cancelLabel.implicitHeight + 12 * 2
                    inactiveColour: Qt.darker(Colours.palette.m3error, 2.4)
                    inactiveOnColour: Colours.palette.m3onError
                    activeColour: Colours.palette.m3error
                    activeOnColour: Colours.palette.m3onError
                    onClicked: root.flow?.cancelAuthenticationRequest()

                    Text {
                        id: cancelLabel

                        anchors.centerIn: parent
                        text: root.t("cancel")
                        color: Colours.palette.m3onSurface
                        font: Tokens.font.label.large
                    }
                }
            }
        }

        Item {
            anchors.fill: parent
            Keys.onEscapePressed: root.flow?.cancelAuthenticationRequest()
            Keys.onReturnPressed: if (root.showField) root.submitPassword()
        }
    }
}
