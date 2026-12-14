# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project
adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- The `pam_faillock` countdown is recognised in every system language, so a translated PAM no longer
  repeats the lock line under the card and the lock clock uses its hint.
- The first fingerprint probe of a session no longer leaves the optimistic “fingerprint available”
  default when fprintd reports a claimed device or a permission error.

### Changed

- The `sudo -A` prompt and the sudo/su fingerprint prompt use the polkit card: the same layout,
  “Use password” pill, focus handling, Cancel/Esc, and shake-on-failure when sudo re-prompts after a
  wrong password.
- The plugin stops and masks the stock Plasma polkit agent (`plasma-polkit-agent.service`) itself
  before registering, instead of asking the user to do it after the registration fails.

## [1.1.1] — 2026-12-13

### Fixed

- The fingerprint card no longer stays on screen after the lock screen. The plugin follows logind's
  `LockedHint`: it hides the card and ignores fprintd while the session is locked, and clears any
  card left behind when the session unlocks.

[1.1.1]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.1.1

## [1.1.0] — 2026-12-13

### Added

- `sudo -A` prompts are shown by the same card. `askpass.py` forwards the prompt to the running
  shell over a private socket in `XDG_RUNTIME_DIR`, returns the typed password to sudo, and falls
  back to kdialog or zenity when the shell or the plugin is not available, so privilege escalation
  keeps working during a shell restart.
- The card handles one prompt at a time, rejects a concurrent request, closes itself after two
  minutes, and drops the prompt when the helper disappears. Esc and Cancel reject the request.
- While a PAM stack outside polkit waits for a fingerprint (sudo, su, any app using fprintd), the
  same pulsing fingerprint card appears. It closes on a match, a mismatch or after 30 s and never
  takes keyboard focus; the password card stays the fallback when the fingerprint times out.
- The fingerprint card names the waiting sudo command and offers Cancel, which interrupts the
  pending sudo request before the command starts.

[1.1.0]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.1.0

## [1.0.4] — 2026-12-12

### Fixed

- The fingerprint probe no longer loses the fingerprint path when it happens to run while PAM
  holds the device: an inconclusive answer (“already claimed”, `PermissionDenied`, no output)
  keeps the previous result instead of caching “no fingerprint”.
- The header no longer claims the password is buffered, and the dead faillock timeout constant is gone.
- The Cancel label follows the pressed fill, so it stays readable while pressed.
- Focus is not pushed into a hidden password field when PAM asks for a response.

[1.0.4]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.0.4

## [1.0.3] — 2026-12-12

### Fixed

- The lock notice no longer stacks PAM's own “(N minutes left to unlock)” line underneath ours.
- `lockedNoFingerprint`, `lockedPermanent`, `agentTitle` and `agentBody` are translated in all 52
  languages instead of falling back to English.
- The lock clock uses the newest faillock entry rather than the last printed line, and `unlock_time = 0`
  (locked until an administrator resets it) is reported as a lock instead of as unlocked.
- A lockout rejection is titled with the lock notice, not with “Wrong password”.
- The “agent is not registered” warning can fire again when registration fails later.

[1.0.3]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.0.3

## [1.0.2] — 2026-12-12

### Fixed

- A failed registration is no longer silent: the plugin raises a notification when another polkit
  agent owns the session, and the READMEs explain that `plasma-polkit-agent.service` must be stopped
  and masked, not just disabled in autostart.
- Every wrong password shakes the field and flashes the red border again; the handler moved from
  `failedChanged` (fires once per dialog) to `authenticationFailed`.
- The header shows “Wrong password” for the same 1.6 s and no longer flickers back to the generic
  title between PAM turns.
- The locked notice stops suggesting a fingerprint when there is no fingerprint path, and the password
  field stays reachable when the PAM stack has no `pam_fprintd`.
- The fingerprint path is offered only when `/etc/pam.d/polkit-1` actually consults `pam_fprintd`.
- A lockout is claimed only once the valid faillock entries reach `deny`; `unlock_time` is read from
  `faillock.conf`, and the remaining time from faillock's own message wins.
- `echoMode` follows `responseVisible`, so prompts that expect visible input are not masked.
- Cancel uses the error container colours (readable label) and is reachable with Tab; the probe logs
  its raw output once.

[1.0.2]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.0.2

## [1.0.1] — 2026-12-12

### Fixed

- The password field is derived from the flow instead of a stored flag, so a dialog opened before
  the fingerprint probe finishes can no longer show a prompt that cannot succeed.
- The password field stays available when there is no fingerprint path, even while the account is
  locked (previously such a machine only offered Cancel).
- The password on screen is sent at submit time; the invisible buffered copy is gone.
- Escape cancels the request through a `Shortcut`; the never-focused `Item` with `Keys` handlers was
  removed.
- The error state resets when a new dialog opens, and the faillock timeout has a name.

[1.0.1]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.0.1

## [1.0.0] — 2026-12-12

### Added

- Polkit authentication dialog for Całestia / Quickshell in the shell's Material You style.
- Fingerprint prompt with a pulsing sensor icon and the authorisation target.
- “Use password” pill that morphs into the password field; Enter and the in-field arrow submit.
- Wrong-password feedback: the field shakes, clears and gets a red outline.
- `pam_faillock` notice (“Account locked until HH:MM — use your fingerprint”); the password path is
  hidden while the account is locked.
- Password-only mode when fprintd is missing or has no enrolled fingerprints.
- 52 UI languages selected from the system locale, with English as the fallback.
- Documentation in English (default), Russian, Chinese and French, each with its own screenshots.
- `scripts/release.sh` — bumps `metadata.json`, commits, tags, pushes and creates the GitHub release.

[1.0.0]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.0.0
