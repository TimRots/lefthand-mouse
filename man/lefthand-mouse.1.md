% LEFTHAND-MOUSE(1) lefthand-mouse 0.2.0 | User Commands

# NAME

lefthand-mouse - make one mouse left-handed (swap buttons), per device, on X11 and Wayland

# SYNOPSIS

**lefthand-mouse** **list**

**lefthand-mouse** **enable** [*SELECTOR*] [**--tier** *T1*|*T2*|*T3*] [**--label** *NAME*] [**--pin-port**] [**--dry-run**]

**lefthand-mouse** **disable** [*SELECTOR* | **--all**]

**lefthand-mouse** **reapply**

**lefthand-mouse** **doctor** [**--fix** [**--click**] [**--upgrade**]]

**lefthand-mouse** **status**

**lefthand-mouse** **--version**

# DESCRIPTION

**lefthand-mouse** swaps the left and right buttons of a single chosen pointing
device by remapping them in the Linux input core, below the display server. The
effect is identical on X11 and every Wayland compositor, applies at the login
screen, and survives replug and reboot. Only the selected device is changed.

It manages a udev drop-in at */etc/udev/rules.d/71-lefthand-mouse.rules* and, when
required, systemd units. It chooses the lightest working mechanism automatically
(an escalation ladder T1→T2→T3) and verifies that the swap took effect.

**list**, **status**, **doctor** (without **--fix**) and **enable --dry-run** only
read */dev/input/event\**, so they run without root for users in the *input* group.
The commands that change configuration — **enable**, **disable**, **reapply** and
**doctor --fix** — write */etc/udev/rules.d* and drive udev and systemd, and
therefore require root.

# COMMANDS

**list**
: List pointer devices with their name, VID:PID, serial, USB path, whether their
  buttons are keymap-remappable, the current swap state, and a recommended
  selector.

**enable** [*SELECTOR*]
: Make the selected device left-handed. With no selector, **--click** is used.

**disable** [*SELECTOR* | **--all**]
: Restore the selected device (or every configured device) to normal. The live
  keymap is reset immediately; no replug needed.

**reapply**
: Re-trigger udev for every configured device that is currently connected, making
  any rule that isn't live take effect without a replug. Useful after resume or a
  reconnect, or to confirm that all configured devices are active.

**doctor** [**--fix** [**--click**] [**--upgrade**]]
: Report which configured devices are present and which are not. For a device that
  is missing because a serial-less mouse was moved to another USB port, identify the
  same-model device now at a different port and, with **--fix**, re-point the rule at
  it, carrying over the tier and label. Without **--fix** it only reports.

  Identical serial-less twins cannot be told apart from their properties, so when
  more than one same-model device could be meant **doctor** refuses to guess. Add
  **--click** to resolve it by hand: every mouse is grabbed and the one you click
  becomes the target (clicking a device that is not a candidate is an error).

  A repair of a port-bound rule stays port-bound. Were it allowed to re-derive the
  matcher freely it could "upgrade" to a bare *VID:MODEL* match whenever the twin
  happened to be unplugged — and that rule would then claim the twin too, making
  both mice left-handed. Pass **--upgrade** to opt into that deliberately.

**status**
: Show each configured device with its tier and whether its swap is currently
  **ACTIVE** or **INACTIVE** (with the reason — e.g. the device is not connected,
  typically because a serial-less mouse was moved to a different USB port), the live
  state of all pointers, and a warning if the GNOME global *Left-handed* setting
  (which conflicts) is enabled.

# SELECTORS

**--click**
: Click a button on the mouse to choose it (default).

**--vidpid** *VVVV:PPPP*
: Select by USB vendor:product. Errors if more than one such device is connected.

**--serial** *S*
: Select by the device's reported serial.

**--path** *IDPATH*
: Select by udev *ID_PATH* (USB port). Use this to pick between identical mice.

**--name** *NAME*
: Select by device name.

# OPTIONS

**--tier** *T1*|*T2*|*T3*
: Force a mechanism instead of auto-selecting. T1 = udev keyboard builtin
  (keymap), T2 = systemd one-shot keymap swap, T3 = uinput grab+swap daemon.

**--label** *NAME*
: Record a human name for the device (letters, digits, `.`, `_`, `-`; up to 32
  characters). **status** and **doctor** show it instead of a bare USB bus path,
  which matters when two identical mice are configured.

**--pin-port**
: Bind the rule to the device's current USB port even when it is the only one of
  its model connected. Without this, a device that reports no serial gets a bare
  *VID:MODEL* matcher, which is portable across machines but will also match an
  identical twin plugged in later — making both mice left-handed. **enable** warns
  whenever it generates such a rule.

**--dry-run**
: Print the matcher and the generated udev rule; write nothing.

# EXIT STATUS

0 success; 2 usage error; 3 no such device; 4 ambiguous selector; 5 not root;
6 all tiers failed to verify; 7 unsafe device value refused.

# FILES

*/etc/udev/rules.d/71-lefthand-mouse.rules*
: Managed drop-in, one delimited block per configured device. Do not edit by hand.

*/usr/lib/systemd/system/lefthand-mouse@.service*, *lefthand-mouse-oneshot@.service*
: Tier T3 (daemon) and T2 (one-shot) units.

# EXAMPLES

Pick a mouse by clicking it:

    sudo lefthand-mouse enable --click

Swap a uniquely-present model, portably across machines:

    sudo lefthand-mouse enable --vidpid 046d:c077

Pick one of two identical mice by USB port (see **list**):

    sudo lefthand-mouse enable --path pci-0000:00:14.0-usb-0:5.2:1.0

Name the mice so **status** is readable when two are identical:

    sudo lefthand-mouse enable --path pci-0000:00:14.0-usb-0:5.2:1.0 --label left-desk

A serial-less mouse matched by USB port stops swapping if moved to another port;
**status** flags it as INACTIVE. Ask **doctor** what happened, then let it repair
the rule in place (keeping the tier and label):

    lefthand-mouse doctor
    sudo lefthand-mouse doctor --fix

Re-enabling on the new port does the same thing and also prunes the old port's
now-dead rule:

    sudo lefthand-mouse enable --click

Undo everything:

    sudo lefthand-mouse disable --all

# SEE ALSO

**udev**(7), **systemd.device**(5), **libinput**(1)

# AUTHORS

Tim Rots <tim.rots@protonmail.ch>.
