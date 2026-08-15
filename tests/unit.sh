#!/usr/bin/env bash
# shellcheck disable=SC2034  # injected facts are consumed by the sourced lefthand-mouse functions
# Offline unit tests for matcher selection + rule generation.
# No hardware, no root, no udev — pure logic. Run: bash tests/unit.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
source "$HERE/../lefthand-mouse"        # sourcing does not run main (guarded)
set +e   # the sourced CLI turns on errexit; the driver handles expected failures itself

fails=0
check() { # desc  expected  actual
    if [[ "$2" == "$3" ]]; then printf 'ok   %s\n' "$1"
    else printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"; fails=$((fails+1)); fi
}

# Run pick_matcher with injected facts (vidpid_count stubbed) -> "DEVID|MATCH",
# or the exit code if it dies.
run_pm() { # UVENDOR UMODEL SERIAL IDPATH VENDOR PRODUCT VPCOUNT [PIN_PATH]
    ( set -e
      UVENDOR=$1 UMODEL=$2 SERIAL=$3 IDPATH=$4 VENDOR=$5 PRODUCT=$6 VPCOUNT=$7 NAME="Test Mouse"
      PIN_PATH=${8:-0}
      vidpid_count() { echo "$VPCOUNT"; }
      pick_matcher
      printf '%s|%s' "$DEVID" "$MATCH" )
}
run_bb() { # tier  (with a fixed USB matcher + scancodes)
    ( set -e
      DEVID="046d:c077" MATCH='ENV{ID_VENDOR_ID}=="046d", ENV{ID_MODEL_ID}=="c077"'
      LEFT_SC=0x90001 RIGHT_SC=0x90002
      build_block "$1" )
}

VP='ENV{ID_VENDOR_ID}=="046d", ENV{ID_MODEL_ID}=="c077"'
HEAD='ACTION=="add|change", SUBSYSTEM=="input", KERNEL=="event*", ENV{ID_INPUT_MOUSE}=="1"'

# --- matcher selection -------------------------------------------------------
check "unique USB model -> VID:PID matcher" \
    "046d:c077|$VP" \
    "$(run_pm 046d c077 '' pci-x 046d c077 1)"

check "identical twins -> VID:PID + ID_PATH" \
    "046d:c077@pci-5.2|$VP, ENV{ID_PATH}==\"pci-5.2\"" \
    "$(run_pm 046d c077 '' pci-5.2 046d c077 2)"

check "real serial wins" \
    'serial:DEAD42|ENV{ID_SERIAL_SHORT}=="DEAD42"' \
    "$(run_pm 046d c077 DEAD42 pci-x 046d c077 1)"

check "non-USB (no udev model id) -> ID_PATH only" \
    'path:platform-i8042-serio-2|ENV{ID_PATH}=="platform-i8042-serio-2"' \
    "$(run_pm '' '' '' platform-i8042-serio-2 0002 000a 1)"

# PIN_PATH keeps a serial-less device bound to its USB port even when it is
# currently the only one of its model. Without it, a bare VID:MODEL rule would
# also claim an identical twin plugged in later (both mice would go left-handed).
check "pin keeps a lone twin port-bound" \
    "046d:c077@pci-5.1|$VP, ENV{ID_PATH}==\"pci-5.1\"" \
    "$(run_pm 046d c077 '' pci-5.1 046d c077 1 1)"

check "pin does not override a real serial" \
    'serial:DEAD42|ENV{ID_SERIAL_SHORT}=="DEAD42"' \
    "$(run_pm 046d c077 DEAD42 pci-5.1 046d c077 1 1)"

# device with neither model id nor ID_PATH must be refused (exit 7 = E_BADDEV)
run_pm '' '' '' '' 0002 000a 1 >/dev/null 2>&1; rc=$?
check "no stable identity -> rejected (exit 7)" "7" "$rc"

# injection guard: a bogus vendor must be refused, not embedded
run_pm 'ab"cd' c077 '' pci-x 046d c077 1 >/dev/null 2>&1; rc=$?
check "unsafe vendor -> rejected (exit 7)" "7" "$rc"

# --- rule generation ---------------------------------------------------------
check "T1 block uses RUN{builtin} + swapped KEYBOARD_KEY" \
    "# >>> lefthand-mouse 046d:c077 tier=T1 >>>
$HEAD, $VP, ENV{KEYBOARD_KEY_90001}=\"btn_right\", ENV{KEYBOARD_KEY_90002}=\"btn_left\", RUN{builtin}=\"keyboard\"
# <<< lefthand-mouse 046d:c077 <<<" \
    "$(run_bb T1)"

check "T3 block uses SYSTEMD_WANTS daemon" \
    "# >>> lefthand-mouse 046d:c077 tier=T3 >>>
$HEAD, $VP, TAG+=\"systemd\", ENV{SYSTEMD_WANTS}+=\"lefthand-mouse@\$kernel.service\"
# <<< lefthand-mouse 046d:c077 <<<" \
    "$(run_bb T3)"

# --- devid <-> live device matching (drives status / stale-rule pruning) -----
# devid_matches_facts id serial uvendor umodel idpath  -> exit 0 on match
m() { devid_matches_facts "$@" && echo yes || echo no; }

check "serial devid matches same serial"        yes "$(m serial:DEAD42 DEAD42 046d c077 pci-x)"
check "serial devid rejects different serial"   no  "$(m serial:DEAD42 BEEF99 046d c077 pci-x)"
check "unique VID:MODEL matches by model id"    yes "$(m 046d:c077 '' 046d c077 pci-x)"
check "unique VID:MODEL rejects other model"    no  "$(m 046d:c077 '' 046d c52b pci-x)"
check "twin VID:MODEL@path matches same port"   yes "$(m 046d:c077@pci-2.2 '' 046d c077 pci-2.2)"
check "twin VID:MODEL@path rejects moved port"  no  "$(m 046d:c077@pci-5.2 '' 046d c077 pci-2.2)"
check "path-only devid matches same path"       yes "$(m path:platform-i8042 '' '' '' platform-i8042)"
check "path-only devid rejects other path"      no  "$(m path:platform-i8042 '' '' '' platform-other)"

# --- doctor: is this live device a moved twin of a port-bound rule? ----------
# same_family_moved id uvendor umodel idpath  -> exit 0 when it is the same model
# at a *different* port (the only case doctor can repair).
f() { same_family_moved "$@" && echo yes || echo no; }

check "moved twin: same model, new port"        yes "$(f 046d:c077@pci-5.2 046d c077 pci-5.1)"
check "moved twin: same model, same port"       no  "$(f 046d:c077@pci-5.2 046d c077 pci-5.2)"
check "moved twin: different model"             no  "$(f 046d:c077@pci-5.2 046d c52b pci-5.1)"
check "moved twin: no udev model id"            no  "$(f 046d:c077@pci-5.2 '' '' pci-5.1)"
check "moved twin: rule not port-bound"         no  "$(f 046d:c077 046d c077 pci-5.1)"
check "moved twin: serial rule never migrates"  no  "$(f serial:DEAD42 046d c077 pci-5.1)"

# --- the family-matcher footgun must be announced ----------------------------
# A serial-less device matched by bare VID:MODEL also claims an identical twin
# plugged in later. warn_family_serialless fires only in exactly that case.
w() { ( SERIAL=$1 DEVID=$2 NAME="Test Mouse"; warn_family_serialless 2>&1 ) | head -1; }

check "warn: serial-less + family matcher"  "note: 'Test Mouse' reports no serial, so this rule matches ANY 046d:c077 device." \
                                            "$(w '' 046d:c077)"
check "no warn: device has a serial"        ""  "$(w DEAD42 046d:c077)"
check "no warn: rule is port-bound"         ""  "$(w '' '046d:c077@pci-5.1')"
check "no warn: rule is path-only"          ""  "$(w '' 'path:platform-i8042')"

# --- labels + block bookkeeping ---------------------------------------------
TMPRULES=$(mktemp); trap 'rm -f "$TMPRULES"' EXIT
RULES_FILE="$TMPRULES"
cat > "$TMPRULES" <<'EOF'
# Managed by lefthand-mouse — do not edit by hand. schema=1
# >>> lefthand-mouse 046d:c077@pci-5.2 tier=T1 label=desk-mouse >>>
RULE_ONE
# <<< lefthand-mouse 046d:c077@pci-5.2 <<<
# >>> lefthand-mouse serial:DEAD42 tier=T3 >>>
RULE_TWO
# <<< lefthand-mouse serial:DEAD42 <<<
EOF

check "block_tier reads tier past a label"  "T1"          "$(block_tier '046d:c077@pci-5.2')"
check "block_label reads the label"         "desk-mouse"  "$(block_label '046d:c077@pci-5.2')"
check "block_label empty when absent"       ""            "$(block_label 'serial:DEAD42')"
check "configured_ids lists both blocks"    "046d:c077@pci-5.2
serial:DEAD42"                                            "$(configured_ids)"
check "devid_display uses the label"        "desk-mouse (046d:c077@pci-5.2)" \
                                                          "$(devid_display '046d:c077@pci-5.2')"
check "devid_display falls back to devid"   "serial:DEAD42" "$(devid_display 'serial:DEAD42')"

check "strip_blocks removes several blocks" \
    "# Managed by lefthand-mouse — do not edit by hand. schema=1" \
    "$(strip_blocks '046d:c077@pci-5.2' 'serial:DEAD42' < "$TMPRULES")"

# a labelled block round-trips through build_block
check "build_block emits the label" \
    '# >>> lefthand-mouse 046d:c077 tier=T1 label=desk-mouse >>>' \
    "$( ( set -e
          DEVID="046d:c077" MATCH='X' LEFT_SC=0x90001 RIGHT_SC=0x90002 LABEL=desk-mouse
          build_block T1 | head -1 ) )"

# an unsafe label must be refused, not embedded (exit 7 = E_BADDEV)
( set -e
  DEVID="046d:c077" MATCH='X' LEFT_SC=0x90001 RIGHT_SC=0x90002 LABEL='bad"label'
  build_block T1 ) >/dev/null 2>&1; rc=$?
check "unsafe label -> rejected (exit 7)" "7" "$rc"

# --- escalation must reset the device before EVERY attempt -------------------
# Regression: a tier that half-applied (keymap swapped, verification missed the
# window) used to stack with the next tier — T2's keymap swap plus T3's daemon
# swap cancel out while T3 still verifies "active". teardown_dev must therefore
# run at the top of each iteration, not once before the loop.
esc_log=$( ( set -e
    RULES_FILE="$TMPRULES"
    DEVID="046d:c077" MATCH='X' LEFT_SC=0x90001 RIGHT_SC=0x90002 LABEL="" REMAPPABLE=yes
    teardown_dev() { echo "reset"; }
    build_block()  { echo "build $1"; }
    write_rules()  { cat >/dev/null; }
    trigger_dev()  { :; }
    read_rules()   { :; }
    strip_blocks() { cat >/dev/null; }
    verify_tier()  { [[ "$1" == T3 ]]; }        # T1 and T2 fail, T3 succeeds
    note()         { :; }
    apply_tiers T1 /dev/input/event9
    echo "applied=$APPLIED_TIER" ) 2>/dev/null )

check "escalation resets before each tier" \
    "reset
reset
reset
applied=T3" \
    "$esc_log"

# --- a failed enable must restore the previous rules file byte-for-byte -------
# Uses the real read_rules/strip_blocks/build_block; only the udev-touching parts
# (write_rules, trigger, verify, teardown) are stubbed.
ROLLBACK=$(mktemp); trap 'rm -f "$TMPRULES" "$ROLLBACK"' EXIT
ORIGINAL='# Managed by lefthand-mouse — do not edit by hand. schema=1
# >>> lefthand-mouse serial:PRIOR1 tier=T1 >>>
PRE-EXISTING RULE
# <<< lefthand-mouse serial:PRIOR1 <<<'
printf '%s\n' "$ORIGINAL" > "$ROLLBACK"

rb_rc=$( ( set -e
    RULES_FILE="$ROLLBACK"
    DEVID="046d:c077" MATCH='X' LEFT_SC=0x90001 RIGHT_SC=0x90002 LABEL="" REMAPPABLE=yes
    teardown_dev()  { :; }
    write_rules()   { cat > "$RULES_FILE"; }      # real file I/O, no udev
    trigger_dev()   { :; }
    verify_tier()   { false; }                    # every tier fails
    note()          { :; }
    udevadm()       { :; }
    apply_tiers T1 /dev/input/event9 ) >/dev/null 2>&1; echo $? )

check "failed enable exits E_VERIFY (6)"        "6"          "$rb_rc"
check "failed enable restores the rules file"   "$ORIGINAL"  "$(cat "$ROLLBACK")"

# --- generated rules must be valid udev syntax -------------------------------
# 'udevadm verify' parses a rules file the way udevd does, so this catches
# malformed output from build_block without any hardware, device or root. It is
# the only part of the rule pipeline that CAN be checked synthetically: a uinput
# device carries no ID_PATH/ID_VENDOR_ID/ID_SERIAL_SHORT at all (it lives under
# /devices/virtual), so pick_matcher rightly refuses it and no synthetic device
# can ever be the target of a generated rule.
if udevadm verify --help >/dev/null 2>&1; then
    SYNTAX=$(mktemp); trap 'rm -f "$TMPRULES" "$ROLLBACK" "$SYNTAX"' EXIT
    for tier in T1 T2 T3; do
        for matcher in 'ENV{ID_SERIAL_SHORT}=="DEAD42"' \
                       'ENV{ID_VENDOR_ID}=="046d", ENV{ID_MODEL_ID}=="c077"' \
                       'ENV{ID_VENDOR_ID}=="046d", ENV{ID_MODEL_ID}=="c077", ENV{ID_PATH}=="pci-0000:00:14.0-usb-0:5.2:1.0"' \
                       'ENV{ID_PATH}=="platform-i8042-serio-1"'; do
            ( set -e
              DEVID="t" MATCH="$matcher" LEFT_SC=0x90001 RIGHT_SC=0x90002 LABEL=desk-mouse
              build_block "$tier" )
        done
    done > "$SYNTAX"
    udevadm verify "$SYNTAX" >/dev/null 2>&1; rc=$?
    check "generated rules pass 'udevadm verify'" "0" "$rc"
else
    printf 'skip udevadm verify (systemd < 254)\n'
fi

echo
if [[ $fails -eq 0 ]]; then echo "all unit tests passed"; else echo "$fails unit test(s) failed"; exit 1; fi
