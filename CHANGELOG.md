# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project
adheres to [Semantic Versioning](https://semver.org/).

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
