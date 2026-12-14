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
// The sudo askpass helper and the sudo/su fingerprint prompt use the same card and
// the same states, so every authentication prompt looks and behaves identically.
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

    // pam_faillock's countdown is localised and wrapped in parentheses
    // ("(5 minutes left to unlock)", "(осталось 5 мин. до разблокировки)",
    // "（5 分钟后解锁）"). Match that shape instead of the English words, so the
    // duplicate line is suppressed in every system language. The first number in
    // the line is the number of minutes left.
    function isLockCountdown(message) {
        return /^[（(][^（）()]*\d[^（）()]*[）)]$/.test((message ?? "").trim());
    }

    // Our PolkitAgent is created only after the stock Plasma agent has been
    // stopped (see stockAgentOff); Quickshell registers an agent once, at creation.
    readonly property var agent: agentLoader.item
    readonly property var flow: root.agent ? root.agent.flow : null
    readonly property bool active: root.agent ? root.agent.isActive : false
    readonly property bool pamWantsResponse: root.active && (root.flow?.isResponseRequired ?? false)
    readonly property string pamText: `${root.flow?.supplementaryMessage ?? ""} ${root.flow?.message ?? ""}`
    // The line under the title: the request text for a polkit action, the command
    // sudo is waiting for (fingerprint or password) or sudo's own prompt.
    readonly property string promptBody: root.fingerRequest.length > 0 ? root.fingerRequest
        : root.sudoActive ? root.askpassPrompt
        : (root.flow?.message ?? "")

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
    // After the answer is handed to sudo the card stays up while sudo checks it.
    property bool askpassWaiting: false
    // The sudo process behind the current prompt; a second prompt from the same
    // process is sudo retrying the password.
    property int askpassPid: 0
    property int lastAskpassPid: 0

    // A PAM stack outside polkit (sudo, su, any app using fprintd) is waiting for a
    // finger. fprintd reports the verification on the system bus; the polkit card
    // mirrors that state so both prompts look and behave the same.
    property bool externalFinger: false
    property bool fingerWatchEnabled: false
    // The lock screen runs its own PAM/fprintd conversation; the card must not
    // surface for it, nor outlive the unlock.
    property bool sessionLocked: false
    // The sudo process the fingerprint is checking, and its command line: the card
    // shows what is being authorised and Cancel can abort it.
    property int fingerSudoPid: 0
    property string fingerRequest: ""

    // One card serves polkit, the sudo askpass helper and the sudo/su fingerprint
    // prompt, so all three have the same layout, states and keyboard behaviour.
    readonly property bool sudoActive: root.askpassActive || root.askpassWaiting || root.externalFinger
    readonly property bool modal: root.active || root.sudoActive

    readonly property string askpassPath: {
        const runtime = Quickshell.env("XDG_RUNTIME_DIR");
        return runtime ? `${runtime}/caelestia-polkit-agent-askpass.sock` : "";
    }

    // The password field is derived, never stored, so it cannot go stale between dialogs.
    readonly property bool showField: root.askpassActive || root.askpassWaiting
        || (root.externalFinger && root.passwordRequested)
        || (!root.sudoActive && (root.noFingerprintPath || !root.accountLocked)
            && (root.passwordRequested || root.pamWantsResponse || root.noFingerprintPath))
    readonly property bool waitingFinger: !root.showField && (root.externalFinger
        || (!root.sudoActive && root.probeKnown && root.fingerprintAvailable
            && /finger|fingerprint|палец/i.test(root.pamText)))

    // PAM asked for a response at least once: keep the header from dropping back to the
    // generic title between PAM turns.
    property bool prompted: false
    property bool probeLogged: false
    property bool warnedUnregistered: false
    property bool agentReady: false

    function refreshLock(): void {
        faillockProbe.running = true;
    }

    onActiveChanged: {
        if (root.active) {
            input.text = "";
            root.authError = false;
            root.prompted = false;
            root.clearExternalFinger();
            root.refreshLock();
        } else {
            input.text = "";
            root.passwordRequested = false;
            root.authError = false;
            root.accountLocked = false;
            root.lockUntil = "";
            root.prompted = false;
            probeTimer.restart();
        }
    }

    onSudoActiveChanged: {
        if (!root.sudoActive) {
            root.fingerSudoPid = 0;
            root.fingerRequest = "";
            return;
        }
        // A new sudo prompt starts clean, exactly like a new polkit dialog. A
        // transition inside the same sudo conversation (fingerprint -> password)
        // keeps sudoActive true, so a password typed ahead stays in the field.
        root.fingerSudoPid = 0;
        root.fingerRequest = "";
        root.askpassPrompt = "";
        root.passwordRequested = false;
        root.authError = false;
        root.prompted = false;
        input.text = "";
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
        target: root.agent

        function onIsRegisteredChanged() {
            if (root.agent?.isRegistered)
                root.warnedUnregistered = false;
            else
                root.warnUnregistered();
        }
    }

    Timer {
        id: registerCheck
        interval: 2500
        onTriggered: {
            if (root.agent && !root.agent.isRegistered)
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
                // Keep the previous answer only when there is one; the first probe of the
                // session must not leave the optimistic default true on a claimed or
                // permission-denied device.
                else if (!inconclusive || !root.probeKnown)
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
        let pid = 0;
        try {
            const payload = JSON.parse(line);
            prompt = String(payload?.prompt ?? "");
            pid = Number(payload?.pid ?? 0) || 0;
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
        // A second prompt from the same sudo process means the password was wrong.
        // Show the same failure state as a rejected polkit password.
        const retry = root.lastAskpassPid > 0 && pid === root.lastAskpassPid;
        askpassVerdict.stop();
        root.askpassWaiting = false;
        root.askpassSocket = socket;
        root.askpassPrompt = prompt.trim();
        root.askpassPid = pid;
        root.clearExternalFinger();
        root.passwordRequested = false;
        if (retry)
            root.onAuthError();
        else
            root.authError = false;
        askpassTimeout.restart();
        // Name the command line in the prompt, like polkit shows the action.
        sudoProbe.running = true;
        Qt.callLater(() => input.forceActiveFocus());
        console.log("polkit-agent: askpass request");
    }

    function finishAskpass(payload: var): void {
        const socket = root.askpassSocket;
        if (!socket)
            return;
        root.askpassSocket = null;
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
        root.lastAskpassPid = root.askpassPid;
        root.askpassWaiting = true;
        root.finishAskpass({ password: input.text });
        askpassVerdict.restart();
    }

    function cancelAskpass(): void {
        askpassVerdict.stop();
        root.askpassWaiting = false;
        root.lastAskpassPid = 0;
        root.finishAskpass({ cancelled: true });
        root.askpassPrompt = "";
    }

    // The helper died before answering, so there is nothing left to reply to.
    function dropAskpass(): void {
        askpassVerdict.stop();
        root.askpassWaiting = false;
        root.askpassSocket = null;
        root.askpassPrompt = "";
        root.askpassPid = 0;
        input.text = "";
        askpassTimeout.stop();
    }

    // fprintd emits these on the system bus while pam_fprintd waits for a finger.
    // The modal card draws its own fingerprint state, so it takes precedence.
    function observeFprint(line: string): void {
        if (root.active || root.askpassActive || root.askpassWaiting || root.sessionLocked)
            return;
        if (/VerifyFingerSelected|finger-needed': <true>/.test(line)) {
            root.externalFinger = true;
            fingerTimeout.restart();
            // Refresh the pending command: the sudo process is already waiting when
            // fprintd starts verifying.
            sudoProbe.running = true;
            return;
        }
        // A mismatch keeps the fingerprint state: PAM may retry the sensor or fall
        // through to the password prompt, and the card must not blink in between.
        if (/VerifyStatus \('verify-match'/.test(line)) {
            root.clearExternalFinger();
            root.passwordRequested = false;
            input.text = "";
            return;
        }
        if (/VerifyStatus \('(?:verify-disconnected|verify-unknown-error)'/.test(line)) {
            root.clearExternalFinger();
        }
    }

    function clearExternalFinger(): void {
        root.externalFinger = false;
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
        root.fingerSudoPid = 0;
        root.fingerRequest = "";
        root.passwordRequested = false;
        input.text = "";
        if (pid > 0) {
            sudoCancel.command = ["kill", "-INT", String(pid)];
            sudoCancel.running = true;
        }
    }

    // Cancel has the same meaning in every state: reject the pending request.
    function cancelCurrent(): void {
        if (root.sudoActive) {
            const finger = root.externalFinger;
            if (root.askpassActive || root.askpassWaiting)
                root.cancelAskpass();
            if (finger)
                root.cancelExternalAuth();
            return;
        }
        root.flow?.cancelAuthenticationRequest();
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
            if (!root.isLockCountdown(msg))
                return;
            const m = /\d+/.exec(msg);
            if (m) {
                const d = new Date(Date.now() + Number(m[0]) * 60000);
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

    // sudo checks the answer in its own process; keep the card up while it does, so
    // a wrong password shakes the same card instead of blinking a new dialog in.
    Timer {
        id: askpassVerdict
        interval: 2000
        onTriggered: {
            root.askpassWaiting = false;
            root.askpassPrompt = "";
        }
    }

    // The indicator never stays on screen after fprintd stops reporting.
    Timer {
        id: fingerTimeout
        interval: 30000
        // The user already asked for the password field: keep the card until PAM
        // either asks for the password or the request is cancelled.
        onTriggered: if (!root.passwordRequested) root.clearExternalFinger()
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
                    console.log("polkit-agent: gdbus not found, fingerprint card for non-polkit prompts disabled");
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

        command: ["bash", "-c", "pid=$(pgrep -U \"$(id -u)\" -x sudo | tail -n 1); [ -n \"$pid\" ] && printf '%s %s\\n' \"$pid\" \"$(ps -ww -o args= -p \"$pid\")\""] // caelestia-audit: allow-privilege (reads the running sudo command line, never elevates)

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

    Component {
        id: polkitAgentComponent

        PolkitAgent {}
    }

    Loader {
        id: agentLoader

        active: root.agentReady
        sourceComponent: polkitAgentComponent
        onLoaded: registerCheck.restart()
    }

    // The stock Plasma agent already owns the polkit subject, and polkitd refuses a
    // second agent. Quickshell registers an agent once, at creation, so enabling the
    // plugin stops (and masks for future logins) the stock service before our agent
    // is created. Failure is harmless: the registration warning still explains it.
    Process {
        id: stockAgentOff

        running: true
        command: ["bash", "-c", "if systemctl --user list-unit-files plasma-polkit-agent.service 2>/dev/null | grep -q plasma-polkit-agent; then systemctl --user stop plasma-polkit-agent.service 2>/dev/null; systemctl --user mask plasma-polkit-agent.service 2>/dev/null; fi"]
        onExited: root.agentReady = true
    }

    // Never let a stuck systemctl keep the agent from ever being created.
    Timer {
        interval: 5000
        running: true
        onTriggered: root.agentReady = true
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
                        if (root.authError && !root.accountLocked)
                            return root.t("wrongPassword");
                        if (root.waitingFinger)
                            return root.t("fpPrompt");
                        if (root.askpassActive || root.askpassWaiting || root.showField
                                || root.pamWantsResponse || root.prompted)
                            return root.t("enterPassword");
                        return root.t("authRequired");
                    }
                    color: Colours.palette.m3onSurface
                    font: Tokens.font.title.small
                    wrapMode: Text.Wrap
                }

                // The request being authorised: the polkit action, the sudo prompt or
                // the command sudo is waiting for a finger for.
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: root.promptBody.length > 0
                    text: root.promptBody
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    visible: !root.sudoActive && root.accountLocked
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
                    visible: !root.sudoActive && !!root.flow?.supplementaryMessage && !root.waitingFinger
                        && !/finger|fingerprint|палец/i.test(root.flow?.supplementaryMessage ?? "")
                        && !root.isLockCountdown(root.flow?.supplementaryMessage ?? "")
                    text: root.pamText2(root.flow?.supplementaryMessage)
                    color: root.flow?.supplementaryIsError ? Colours.palette.m3error : Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                    wrapMode: Text.Wrap
                }

                // ---- the pill: "Use password" -> password field ----
                Rectangle {
                    id: pill

                    visible: root.showField || root.sudoActive || !root.accountLocked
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
                        echoMode: !root.sudoActive && root.flow?.responseVisible ? TextInput.Normal : TextInput.Password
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
                    onClicked: root.cancelCurrent()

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
            onActivated: root.cancelCurrent()
        }
    }

}
