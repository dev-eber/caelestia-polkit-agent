# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project
adheres to [Semantic Versioning](https://semver.org/).

## [1.0.0] — 2026-12-15

### Added

- Polkit authentication dialog for Całestia / Quickshell in the shell's Material You style: a
  fingerprint prompt that shows the request, a “Use password” pill that morphs into the field,
  wrong-password feedback (shake, clear, red outline), and a `pam_faillock` notice with the
  remaining lock time.
- Password-only mode when fprintd is missing or has no enrolled prints; the fingerprint path is
  offered only when `/etc/pam.d/polkit-1` consults `pam_fprintd`.
- 52 UI languages selected from the system locale, with English as fallback; documentation in
  English, Russian, Chinese and French with per-language screenshots.
- `sudo -A` support: `askpass.py` forwards sudo's prompt to the shell over a private socket in
  `XDG_RUNTIME_DIR` and returns the password to sudo, falling back to kdialog or zenity. The
  password prompt, the sudo/su fingerprint prompt and the polkit prompt use one card with the same
  layout, “Use password” pill, focus handling, Cancel/Esc, the waiting sudo command as the request
  text, and the wrong-password shake (detected when the same sudo process re-prompts).
- The plugin stops and masks the stock Plasma agent (`plasma-polkit-agent.service`) itself before
  registering, so enabling it is enough; a notification remains as the fallback when another agent
  still owns the subject.
- `scripts/release.sh` — bumps `metadata.json`, commits, tags, pushes and publishes the GitHub
  release.

### Fixed

- The `pam_faillock` countdown is recognised in every system language (including full-width
  punctuation), so a translated PAM no longer repeats the lock line and the lock clock uses its hint.
- The first fingerprint probe no longer keeps the optimistic “fingerprint available” default when
  fprintd reports a claimed device or a permission error; an inconclusive probe after a known result
  keeps that result.
- The password field stays available when there is no fingerprint path (no sensor, no enrolled
  prints, or no `pam_fprintd` in `/etc/pam.d/polkit-1`), including while the account is locked, and
  the lock notice no longer suggests a fingerprint in that case.
- The lock clock uses the newest faillock entry, respects `unlock_time = 0`, and claims a lock only
  when the valid entries reach `deny`.
- Every wrong password shakes and flashes the red outline again, the header shows “Wrong password”
  for the same 1.6 s, and a lockout is titled with the lock notice.
- `echoMode` follows `responseVisible`; Cancel uses the error container colours and is reachable
  with Tab; Escape cancels through a `Shortcut`.
- The fingerprint card follows logind's `LockedHint` and no longer stays on the lock screen.
- The password is sent from the field at submit time; the invisible buffered copy is gone, and typed
  text stays visible until PAM asks for it.

[1.0.0]: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/v1.0.0
