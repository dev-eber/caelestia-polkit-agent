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
import "i18n.js" as I18n

// Polkit authentication agent in the Caelestia style.
//
// Compact dialog with two states:
//   * waiting for the sensor -> pulsing fingerprint, one wide "Use password"
//     pill that morphs into the password field, destructive "Cancel" below it
//   * PAM asks for the password -> the same pill already shows the field
//
// PAM cannot switch modules mid-conversation, so the password path is offered up front:
// the typed text stays in the field and is submitted once PAM asks for it.
Scope {
    id: root

    // ---- i18n ----
    // Translations live in i18n.js; the language follows the system locale and falls back to English.
    readonly property string lang: I18n.detect(`${Quickshell.env("LC_ALL") || Quickshell.env("LC_MESSAGES") || Quickshell.env("LANG") || Qt.locale().name || "en"}`)

    function t(key) {
        const args = [root.lang, key];
        for (let i = 1; i < arguments.length; i++)
            args.push(arguments[i]);
        return I18n.t.apply(null, args);
    }

    readonly property var flow: agent.flow
    readonly property bool active: agent.isActive
    readonly property bool pamWantsResponse: root.active && (root.flow?.isResponseRequired ?? false)
    readonly property string pamText: `${root.flow?.supplementaryMessage ?? ""} ${root.flow?.message ?? ""}`

    // The user explicitly asked for the password path.
    property bool passwordRequested: false

    property bool authError: false
    property bool accountLocked: false
    property string lockUntil: ""

    // A sensor with enrolled prints AND a polkit PAM stack that consults pam_fprintd;
    // probed while no authentication is running.
    property bool fingerprintAvailable: true
    property bool probeKnown: false

    // Probed and unavailable: no sensor, or a sensor without enrolled prints.
    readonly property bool noFingerprintPath: root.probeKnown && !root.fingerprintAvailable

    // The password field is derived, never stored, so it cannot go stale between dialogs.
    readonly property bool showField: (root.noFingerprintPath || !root.accountLocked)
        && (root.passwordRequested || root.pamWantsResponse || root.noFingerprintPath)
    readonly property bool waitingFinger: root.probeKnown && root.fingerprintAvailable
        && !root.showField && /finger|fingerprint|палец/i.test(root.pamText)

    // PAM asked for a response at least once: keep the header from dropping back to the
    // generic title between PAM turns.
    property bool prompted: false
    property bool probeLogged: false
    property bool warnedUnregistered: false

    function refreshLock(): void {
        faillockProbe.running = true;
    }

    onActiveChanged: {
        if (root.active) {
            root.authError = false;
            root.prompted = false;
            root.refreshLock();
        } else {
            root.passwordRequested = false;
            root.authError = false;
            root.prompted = false;
            probeTimer.restart();
        }
    }

    Component.onCompleted: probe.running = true

    // A stock Plasma session already owns the polkit subject; registration then fails
    // silently and the plugin just looks installed. Say so once.
    function warnUnregistered(): void {
        if (root.warnedUnregistered)
            return;
        root.warnedUnregistered = true;
        Notifs.addShellNotification({
            appName: "Polkit Agent",
            summary: root.t("agentTitle"),
            body: root.t("agentBody"),
            materialIcon: "warning",
            resident: false
        });
    }

    Connections {
        target: agent

        function onIsRegisteredChanged() {
            if (agent.isRegistered)
                root.warnedUnregistered = false;
            else
                root.warnUnregistered();
        }
    }

    Timer {
        interval: 2500
        running: true
        onTriggered: {
            if (!agent.isRegistered)
                root.warnUnregistered();
        }
    }

    Timer {
        id: lockPoll
        interval: 30000
        repeat: true
        running: root.active
        onTriggered: root.refreshLock()
    }

    Process {
        id: faillockProbe

        command: ["bash", "-c", "faillock --user \"$USER\" 2>/dev/null; echo '---conf---'; grep -E '^[[:space:]]*(deny|unlock_time)[[:space:]]*=' /etc/security/faillock.conf 2>/dev/null"]

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text || "";
                const conf = raw.split("---conf---")[1] || "";
                const deny = Number((/deny\s*=\s*(\d+)/.exec(conf) || [])[1] ?? 3);
                const unlock = Number((/unlock_time\s*=\s*(\d+)/.exec(conf) || [])[1] ?? 600);
                const lines = (raw.split("---conf---")[0] || "").split("\n").filter(l => /\sV\s*$/.test(l));

                if (lines.length < deny) {
                    root.accountLocked = false;
                    root.lockUntil = "";
                    return;
                }
                // faillock does not print sorted, so take the newest entry explicitly.
                const last = Math.max(...lines.map(l => new Date(l.slice(0, 19).replace(" ", "T")).getTime()));
                if (unlock === 0) {
                    // pam_faillock keeps such an account locked until an admin resets it.
                    root.accountLocked = true;
                    root.lockUntil = "";
                    return;
                }
                const t = last + unlock * 1000;
                root.accountLocked = Date.now() < t;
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

        // fprintd is optional, and the fingerprint path only exists when the polkit PAM
        // stack actually consults pam_fprintd; the raw output is logged once for diagnosis.
        command: ["bash", "-c", "if command -v fprintd-list >/dev/null 2>&1; then echo fprintd=yes; fprintd-list \"$USER\" 2>&1 || true; else echo fprintd=no; fi; echo '---pam---'; grep -q pam_fprintd /etc/pam.d/polkit-1 2>/dev/null && echo pam=yes || echo pam=no"]

        stdout: StdioCollector {
            onStreamFinished: {
                const t = text || "";
                const pam = /pam=yes/.test(t);
                const installed = /fprintd=yes/.test(t);
                const m = /found (\d+) devices/.exec(t);
                const devices = m ? parseInt(m[1], 10) : null;
                const prints = /^\s+- #\d+:/m.test(t);
                // A probe that ran while PAM held the device ("already claimed",
                // PermissionDenied) proves nothing; keep the previous answer instead of
                // caching "no fingerprint" and losing the path for the next dialog.
                const inconclusive = devices === null
                    || (!prints && /already claimed|PermissionDenied|not claim|Failed to claim|No such/i.test(t));

                if (!pam || !installed || devices === 0)
                    root.fingerprintAvailable = false;
                else if (!inconclusive)
                    root.fingerprintAvailable = devices !== null && prints;
                root.probeKnown = true;
                if (!root.probeLogged) {
                    root.probeLogged = true;
                    console.log("polkit-agent: fingerprint probe:", JSON.stringify(t.trim()));
                }
            }
        }
    }

    function onAuthError(): void {
        root.authError = true;
        // polkitd sends no supplementary text for a bad password here; the title reads
        // authError for the same 1.6 s the border stays red.
        if (root.showField) {
            input.text = "";
            shakeAnim.restart();
        }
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
            input.text = "";
        } else {
            // PAM still waits for the fingerprint: keep the text visible in the field
            // and let the user submit it once PAM asks, instead of holding a copy.
            root.passwordRequested = true;
        }
    }

    Connections {
        target: root.flow

        function onIsResponseRequiredChanged() {
            if (root.pamWantsResponse) {
                root.prompted = true;
                if (root.showField)
                    input.forceActiveFocus();
            }
        }

        // pam_faillock tells the remaining lock time itself; trust it over our own estimate.
        function onSupplementaryMessageChanged() {
            const msg = root.flow?.supplementaryMessage ?? "";
            const m = /(\d+)\s+minutes?\s+left\s+to\s+unlock/i.exec(msg);
            if (m) {
                const d = new Date(Date.now() + Number(m[1]) * 60000);
                root.lockUntil = `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
                root.accountLocked = true;
            }
        }

        function onSupplementaryIsErrorChanged() {
            if (root.flow?.supplementaryIsError)
                root.onAuthError();
        }

        // Quickshell sets failed once per dialog, so every retry needs its own signal.
        function onAuthenticationFailed() {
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
                        if (root.authError && !root.accountLocked)
                            return root.t("wrongPassword");
                        if (root.waitingFinger)
                            return root.t("fpPrompt");
                        if (root.showField || root.pamWantsResponse || root.prompted)
                            return root.t("enterPassword");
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
                    text: root.lockUntil.length > 0
                        ? (root.noFingerprintPath ? root.t("lockedNoFingerprint", root.lockUntil) : root.t("locked", root.lockUntil))
                        : root.t("lockedPermanent")
                    color: Colours.palette.m3error
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: !!root.flow?.supplementaryMessage && !root.waitingFinger
                        && !/finger|fingerprint|палец/i.test(root.flow?.supplementaryMessage ?? "")
                        && !/minutes? left to unlock/i.test(root.flow?.supplementaryMessage ?? "")
                    text: root.pamText2(root.flow?.supplementaryMessage)
                    color: root.flow?.supplementaryIsError ? Colours.palette.m3error : Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                // ---- the pill: "Use password" -> password field ----
                Rectangle {
                    id: pill

                    visible: root.showField || !root.accountLocked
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
                        echoMode: root.flow?.responseVisible ? TextInput.Normal : TextInput.Password
                        passwordCharacter: "•"
                        color: Colours.palette.m3onSurface
                        selectionColor: Colours.palette.m3primary
                        selectedTextColor: Colours.palette.m3onPrimary
                        font: Tokens.font.body.medium
                        focus: root.showField
                        onAccepted: root.submitPassword()
                        onVisibleChanged: if (visible) forceActiveFocus()
                        Keys.onTabPressed: event => {
                            cancelButton.forceActiveFocus();
                            event.accepted = true;
                        }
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
                            root.passwordRequested = true;
                            input.forceActiveFocus();
                        }
                    }
                }

                // ---- destructive cancel, full width under the pill ----
                ButtonBase {
                    id: cancelButton

                    Layout.fillWidth: true
                    fillWidth: true
                    implicitWidth: 200
                    implicitHeight: cancelLabel.implicitHeight + 12 * 2
                    inactiveColour: Qt.darker(Colours.palette.m3errorContainer, 1.6)
                    inactiveOnColour: Colours.palette.m3onErrorContainer
                    activeColour: Colours.palette.m3error
                    activeOnColour: Colours.palette.m3onError
                    onClicked: root.flow?.cancelAuthenticationRequest()

                    Text {
                        id: cancelLabel

                        anchors.centerIn: parent
                        text: root.t("cancel")
                        color: cancelButton.pressed ? Colours.palette.m3onError : Colours.palette.m3onErrorContainer
                        font: Tokens.font.label.large
                    }
                }
            }
        }

        Shortcut {
            sequence: "Escape"
            onActivated: root.flow?.cancelAuthenticationRequest()
        }
    }
}
