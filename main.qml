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

    // ---- sudo askpass ----
    // `sudo -A` runs a helper which asks this shell over a private Unix socket, so the
    // same card that handles polkit also asks for a sudo password. The helper lives
    // next to this file; see askpass.py.
    property var askpassSocket: null
    property string askpassPrompt: ""
    readonly property bool askpassActive: root.askpassSocket !== null
    readonly property bool modal: root.active || root.askpassActive

    // A PAM stack outside polkit (sudo, su, any app using fprintd) is waiting for a
    // finger. fprintd reports the verification on the system bus; this window mirrors
    // the polkit fingerprint state so every prompt looks the same.
    property bool externalFinger: false
    property bool fingerWatchEnabled: false
    // The lock screen runs its own PAM/fprintd conversation; the card must not
    // surface for it, nor outlive the unlock.
    property bool sessionLocked: false
    // The sudo process the fingerprint is checking, and its command line: the
    // standalone card shows what is being authorised and can abort it.
    property int fingerSudoPid: 0
    property string fingerRequest: ""

    readonly property string askpassPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR");
        return runtime ? `${runtime}/caelestia-polkit-agent-askpass.sock` : "";
    }

    // The password field is derived, never stored, so it cannot go stale between dialogs.
    readonly property bool showField: root.askpassActive || ((root.noFingerprintPath || !root.accountLocked)
        && (root.passwordRequested || root.pamWantsResponse || root.noFingerprintPath))
    readonly property bool waitingFinger: !root.askpassActive && root.probeKnown && root.fingerprintAvailable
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
            root.clearExternalFinger();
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
        if (root.askpassActive) {
            root.answerAskpass();
            return;
        }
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

    // ---- askpass ----------------------------------------------------------
    // The helper sends one JSON line: {"prompt": "..."}. The password goes back in
    // another JSON line, so quotes and non-ASCII passwords survive the exchange.
    function acceptAskpassRequest(socket, line: string): void {
        let prompt = "";
        try {
            const payload = JSON.parse(line);
            prompt = String(payload?.prompt ?? "");
        } catch (e) {
            socket.connected = false;
            return;
        }
        // sudo asks one question at a time; a second request is refused instead of
        // replacing the prompt the user is already answering.
        if (root.askpassActive) {
            socket.connected = false;
            return;
        }
        root.askpassSocket = socket;
        root.askpassPrompt = prompt.trim();
        root.authError = false;
        root.clearExternalFinger();
        input.text = "";
        askpassTimeout.restart();
        Qt.callLater(() => input.forceActiveFocus());
        console.log("polkit-agent: askpass request");
    }

    function finishAskpass(payload: var): void {
        const socket = root.askpassSocket;
        if (!socket)
            return;
        root.askpassSocket = null;
        root.askpassPrompt = "";
        input.text = "";
        askpassTimeout.stop();
        if (payload !== null && socket.connected) {
            socket.write(JSON.stringify(payload) + "\n");
            socket.flush();
        }
        socket.connected = false;
    }

    function answerAskpass(): void {
        if (input.text.length === 0)
            return;
        root.finishAskpass({ password: input.text });
    }

    function cancelAskpass(): void {
        root.finishAskpass({ cancelled: true });
    }

    // The helper died before answering, so there is nothing left to reply to.
    function dropAskpass(): void {
        root.askpassSocket = null;
        root.askpassPrompt = "";
        input.text = "";
        askpassTimeout.stop();
    }

    // fprintd emits these on the system bus while pam_fprintd waits for a finger.
    // The modal card draws its own fingerprint state, so it takes precedence.
    function observeFprint(line: string): void {
        if (root.modal || root.sessionLocked)
            return;
        if (/VerifyFingerSelected|finger-needed': <true>/.test(line)) {
            root.externalFinger = true;
            fingerTimeout.restart();
            // Refresh the pending command: the sudo process is already waiting when
            // fprintd starts verifying.
            sudoProbe.running = true;
            return;
        }
        if (/VerifyStatus \('(?:verify-match|verify-no-match|verify-disconnected|verify-unknown-error)'/.test(line)) {
            root.clearExternalFinger();
        }
    }

    function clearExternalFinger(): void {
        root.externalFinger = false;
        root.fingerSudoPid = 0;
        root.fingerRequest = "";
        fingerTimeout.stop();
    }

    function applyLocked(locked: bool): void {
        if (locked === root.sessionLocked)
            return;
        root.sessionLocked = locked;
        // Unlocking must not leave a card that was shown while the locker was up.
        root.clearExternalFinger();
    }

    // logind exposes the session lock as the LockedHint property; kscreenlocker
    // sets it for both lock and unlock.
    function observeLock(line: string): void {
        const match = /'LockedHint': <(true|false)>/.exec(line);
        if (match)
            root.applyLocked(match[1] === "true");
    }

    // Cancel means "abort the sudo request": the command has not run yet, so
    // interrupting sudo is the same as Ctrl+C at its password prompt.
    function cancelExternalAuth(): void {
        const pid = root.fingerSudoPid;
        root.clearExternalFinger();
        if (pid > 0) {
            sudoCancel.command = ["kill", "-INT", String(pid)];
            sudoCancel.running = true;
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

    Timer {
        id: askpassTimeout
        interval: 120000
        onTriggered: root.cancelAskpass()
    }

    // The indicator never stays on screen after fprintd stops reporting.
    Timer {
        id: fingerTimeout
        interval: 30000
        onTriggered: root.clearExternalFinger()
    }

    Process {
        id: gdbusProbe

        command: ["bash", "-c", "command -v gdbus >/dev/null 2>&1 && echo yes || echo no"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                const yes = /yes/.test(text);
                root.fingerWatchEnabled = yes;
                if (!yes)
                    console.log("polkit-agent: gdbus not found, fingerprint window disabled");
            }
        }
    }

    // gdbus subscribes to fprintd's signals without monitor privileges; split lines
    // are cheap and the process is restarted if the bus connection drops.
    Process {
        id: fprintWatch

        command: ["gdbus", "monitor", "--system", "--dest", "net.reactivated.Fprint"]
        running: root.fingerWatchEnabled

        stdout: SplitParser {
            onRead: line => root.observeFprint(line)
        }

        onExited: fprintRestart.restart()
    }

    Timer {
        id: fprintRestart
        interval: 5000
        onTriggered: if (root.fingerWatchEnabled) fprintWatch.running = true
    }

    Process {
        id: lockProbe

        command: ["bash", "-c", "loginctl show-session \"$XDG_SESSION_ID\" -p LockedHint 2>/dev/null"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                root.applyLocked(/LockedHint=yes/.test(text || ""));
            }
        }
    }

    Process {
        id: lockWatch

        command: ["gdbus", "monitor", "--system", "--dest", "org.freedesktop.login1"]
        running: root.fingerWatchEnabled

        stdout: SplitParser {
            onRead: line => root.observeLock(line)
        }

        onExited: lockRestart.restart()
    }

    Timer {
        id: lockRestart
        interval: 5000
        onTriggered: if (root.fingerWatchEnabled) lockWatch.running = true
    }

    // The newest sudo process of this user is the one PAM is asking about; `-ww`
    // keeps long commands from being cut off in the card. pgrep matches on the
    // real UID because the setuid sudo process runs with effective UID 0.
    Process {
        id: sudoProbe

        command: ["bash", "-c", "pid=$(pgrep -U \"$(id -u)\" -x sudo | tail -n 1); [ -n \"$pid\" ] && printf '%s %s\\n' \"$pid\" \"$(ps -ww -o args= -p \"$pid\")\""]

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                const match = /^(\d+)\s+(.*)$/.exec(raw);
                if (!match) {
                    root.fingerSudoPid = 0;
                    root.fingerRequest = "";
                    return;
                }
                root.fingerSudoPid = Number(match[1]);
                root.fingerRequest = match[2];
            }
        }
    }

    Process {
        id: sudoCancel

        command: ["kill", "-INT", "0"]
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

    // sudo -A helper endpoint. Every connection carries one prompt; askpass.py is the
    // only client and the socket lives in the private runtime directory.
    SocketServer {
        id: askpassServer

        active: root.askpassPath.length > 0
        path: root.askpassPath

        handler: Socket {
            id: askpassConnection

            parser: SplitParser {
                onRead: line => root.acceptAskpassRequest(askpassConnection, line)
            }

            onConnectedChanged: {
                if (!connected && root.askpassSocket === askpassConnection)
                    root.dropAskpass();
            }
        }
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
        WlrLayershell.keyboardFocus: root.modal ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        visible: root.modal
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
                FingerprintPulse {
                    Layout.fillWidth: true
                    Layout.preferredHeight: root.waitingFinger ? 84 : 0
                    visible: root.waitingFinger
                    active: root.waitingFinger
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: {
                        if (root.askpassActive)
                            return root.t("enterPassword");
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

                // The prompt sudo itself would have printed in the terminal.
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: root.askpassActive && root.askpassPrompt.length > 0
                    text: root.askpassPrompt
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: !root.askpassActive && text.length > 0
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
                    visible: !root.askpassActive && root.accountLocked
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
                    visible: !root.askpassActive && !!root.flow?.supplementaryMessage && !root.waitingFinger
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
                    onClicked: root.askpassActive ? root.cancelAskpass() : root.flow?.cancelAuthenticationRequest()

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
            onActivated: {
                if (root.askpassActive)
                    root.cancelAskpass();
                else
                    root.flow?.cancelAuthenticationRequest();
            }
        }
    }

    // Standalone fingerprint card for PAM stacks outside polkit (sudo, su, any app
    // using fprintd): the verification is real, but there is no polkit conversation
    // to describe it. The card mirrors the polkit fingerprint state; the password
    // fallback still appears in the modal card set up above.
    StyledWindow {
        id: fingerWindow

        screen: {
            const name = Kwin.activeOutputName;
            return Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        }
        name: "polkit-agent-fingerprint"
        WlrLayershell.namespace: "polkit"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        visible: root.externalFinger && !root.modal
        color: "transparent"

        implicitWidth: 320
        implicitHeight: fingerLayout.implicitHeight + 18 * 2

        Rectangle {
            anchors.fill: parent
            radius: Tokens.rounding.extraLarge
            color: Colours.palette.m3surfaceContainerHigh
            border.width: 1
            border.color: Colours.palette.m3outlineVariant

            ColumnLayout {
                id: fingerLayout

                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                FingerprintPulse {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 84
                    active: root.externalFinger
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: root.t("fpPrompt")
                    color: Colours.palette.m3onSurface
                    font: Tokens.font.title.small
                    wrapMode: Text.Wrap
                }

                // What sudo is about to run; without it the prompt is a yes/no
                // question with no subject.
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: root.fingerRequest.length > 0
                    text: root.fingerRequest
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }

                ButtonBase {
                    id: fingerCancel

                    Layout.fillWidth: true
                    fillWidth: true
                    visible: root.fingerSudoPid > 0
                    implicitWidth: 200
                    implicitHeight: fingerCancelLabel.implicitHeight + 12 * 2
                    inactiveColour: Qt.darker(Colours.palette.m3errorContainer, 1.6)
                    inactiveOnColour: Colours.palette.m3onErrorContainer
                    activeColour: Colours.palette.m3error
                    activeOnColour: Colours.palette.m3onError
                    onClicked: root.cancelExternalAuth()

                    Text {
                        id: fingerCancelLabel

                        anchors.centerIn: parent
                        text: root.t("cancel")
                        color: fingerCancel.pressed ? Colours.palette.m3onError : Colours.palette.m3onErrorContainer
                        font: Tokens.font.label.large
                    }
                }
            }
        }
    }
}
