# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- `doctor --fix --click`: identical serial-less twins cannot be told apart from their
  properties, so `doctor` refuses to guess between them. `--click` resolves it by
  hand — every mouse is grabbed and the one you click becomes the repair target.
  Clicking a device that is not a candidate is an error.
- `enable --pin-port`: bind the rule to the device's current USB port even when it is
  the only one of its model connected.

### Fixed
- A repair no longer silently widens a port-bound rule. `doctor --fix` re-derived the
  matcher at the device's new location, so if the twin happened to be unplugged at
  that moment the rule "upgraded" to a bare `VID:MODEL` match — which then claimed the
  twin as well once it came back, making **both** mice left-handed. Port-bound rules
  now stay port-bound; `--upgrade` opts into the wider rule deliberately.
- `enable` now warns when it generates a `VID:MODEL` rule for a device that reports no
  serial, since such a rule will also match an identical twin plugged in later. The
  same footgun existed on a first `enable`, silently.

## [0.2.0] — 2026-08-15

### Added
- `reapply` command: re-trigger udev for every configured device that is currently
  connected, so a rule that isn't live takes effect without a replug (handy after
  resume/reconnect, or to confirm everything is active).
- `doctor` command: diagnose configured-but-inactive rules and, with `--fix`, repair
  the one case that is mechanically repairable — a serial-less mouse matched by USB
  port that has been moved to a *different* port. Re-running the matcher at the new
  location also upgrades it when the twin is gone: a lone `046d:c077` becomes a
  port-independent `VID:MODEL` rule. Refuses to guess when more than one same-model
  device could be meant.
- `enable --label NAME`: an optional human name recorded in the rule block and shown
  by `status`/`doctor`, so two identical mice are distinguishable in output without
  reading USB bus paths.
- `make check-version`: the new `VERSION` file is the single source of truth, and this
  target (run in CI) fails if the CLI, the C helper, the man page, or any of the three
  packaging files drifts from it.

### Changed
- `list`, `status`, and `doctor` (without `--fix`), plus `enable --dry-run`, no longer
  require root: opening `/dev/input/event*` is enough, which members of the `input`
  group can already do. The commands that write `/etc/udev/rules.d` or drive
  systemd still require root.
- `status` now prints its data on **stdout** instead of stderr, so `status | grep
  ACTIVE` works. Diagnostics and warnings still go to stderr.
- `enable` now warns up front when a device reports no serial and can only be
  pinned to its USB port (the serial-less identical-twin case), so the port
  dependency is known at enable time rather than discovered after a port move.
- `status` now reports, per configured device, whether its swap is **ACTIVE** or
  **INACTIVE** and *why* — most importantly flagging a port-bound rule whose device
  is no longer connected (the silent failure mode when a serial-less mouse is moved
  to a different USB port).
- `enable` now prunes stale rules: when re-enabling a serial-less device that moved
  to a new USB port, the dead rule for the old port (same VID:PID, device absent) is
  removed, so per-port rules no longer accumulate. A still-connected same-model twin
  is preserved.

### Fixed
- Tier escalation could leave a device double-swapped and report success. The
  keymap was reset once *before* the escalation loop, so a tier that half-applied
  (swapped the keymap but missed the 2s verification window) stacked with the next
  tier — T2's keymap swap plus T3's daemon swap cancel out, while T3 verification
  (unit active + clone present) still passed. The device is now torn down before
  **every** attempt.
- The rules file is written atomically. It was staged in `/tmp` and copied into place
  with `install`, which truncates and rewrites; udev could observe a partial file. It
  is now staged in the destination directory under a non-`.rules` name (invisible to
  udevd's rules-directory watch) and renamed into place.

### Testing
- Unit tests for the escalation ladder (asserting the device is reset before every
  attempt) and the rollback path (asserting `E_VERIFY` and a byte-for-byte restored
  rules file), plus label/`block_tier`/`strip_blocks` bookkeeping and the `doctor`
  migration predicate. 31 offline assertions, still no hardware or root required.
- Generated rule blocks are checked against `udevadm verify` for every tier and
  matcher shape. This is the only part of the rule pipeline that can be exercised
  synthetically: a `uinput` device carries no `ID_PATH`, `ID_VENDOR_ID` or
  `ID_SERIAL_SHORT` (it lives under `/devices/virtual`) and exposes no settable
  keymap, so it can be neither the target of a generated rule nor a T1/T2 subject.

## [0.1.0] — 2026-06-20

Initial release.

### Added
- Per-device left/right button swap that works identically on X11 and Wayland by
  remapping in the kernel input core (below the display server).
- `lefthand-mouse` CLI: `list`, `enable`, `disable`, `status`, with selectors
  `--click`/`--vidpid`/`--serial`/`--path`/`--name`, plus `--dry-run` and `--tier`.
- Automatic escalation ladder:
  - **T1** udev `keyboard` builtin keymap swap (`RUN{builtin}="keyboard"`),
  - **T2** systemd one-shot `EVIOCSKEYCODE` swap,
  - **T3** `uinput` grab+swap daemon for non-keymap-remappable devices.
- Auto-detection of button scancodes via `EVIOCGKEYCODE_V2`; the result also
  decides whether a device needs the T3 fallback.
- Matcher auto-pick (serial → unique VID:PID → VID:PID + USB port) so the common
  single-mouse case is portable across machines, while identical twins are
  disambiguated by port.
- Transactional `enable` (validate with `udevadm verify`, verify the live swap,
  roll back on failure), input sanitization for generated rules, and idempotent
  per-device blocks.
- `lefthand-mouse-evdev` helper: `scan`/`detect`/`check`/`swap`/`reset`/`daemon`.
- systemd units, man page, packaging (RPM/COPR, AUR, deb), and CI (build,
  shellcheck, offline matcher/rule unit tests, uinput swap smoke test).

### Notes
- The T1 rule must use `RUN{builtin}="keyboard"`, **not** `IMPORT{builtin}` (the
  latter does not apply the keymap); `udevadm test` skips builtin execution, so
  verification uses a real `udevadm trigger`.
