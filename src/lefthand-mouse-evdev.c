/*
 * lefthand-mouse-evdev — privileged evdev helper for the lefthand-mouse tool.
 *
 * Subcommands (all paths are /dev/input/event* nodes):
 *   scan                 list pointer devices + detected L/R button scancodes
 *   detect               grab all mice, wait for a click, print the one clicked
 *   check  <dev>         print STATE=normal|swapped|unsupported
 *   swap   <dev>         remap so physical-left acts as right (and vice-versa)
 *   reset  <dev>         restore default mapping
 *   daemon <dev>         T3 fallback: grab + re-emit a swapped uinput clone
 *   --version
 *
 * The swap/reset/check path uses the kernel keymap (EVIOC[GS]KEYCODE_V2): mouse
 * buttons are keycodes (BTN_LEFT/BTN_RIGHT) keyed by HID scancode. We identify
 * the two scancodes that map to BTN_LEFT/BTN_RIGHT and exchange their keycodes —
 * the same operation the udev "keyboard" builtin performs for tier T1.
 *
 * Needs root (read /dev/input/event*, EVIOC[GS]KEYCODE, EVIOCGRAB, /dev/uinput).
 */

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <linux/input.h>
#include <linux/uinput.h>

/* Fallback only; the Makefile passes -DLHM_VERSION from the VERSION file.
 * 'make check-version' keeps this literal in sync. */
#ifndef LHM_VERSION
#define LHM_VERSION "0.2.0"
#endif

#define BITS_PER_LONG (sizeof(long) * 8)
#define NBITS(x) ((((x) - 1) / BITS_PER_LONG) + 1)
#define test_bit(bit, array) ((array[(bit) / BITS_PER_LONG] >> ((bit) % BITS_PER_LONG)) & 1)

static volatile sig_atomic_t stop = 0;
static void on_signal(int sig) { (void)sig; stop = 1; }

/* ---- keymap primitives -------------------------------------------------- */

static uint32_t sc_le(const struct input_keymap_entry *ke) {
    uint32_t s = 0;
    for (int i = 0; i < ke->len && i < 4; i++) s |= (uint32_t)ke->scancode[i] << (8 * i);
    return s;
}

/* Find the two scancodes that currently map to BTN_LEFT/BTN_RIGHT. By HID
 * convention the smaller scancode is the primary (left) button. Returns the
 * count found (need 2 to be remappable); fills left/right scancode + the
 * keycode currently on the left scancode (to tell normal from swapped). */
static int detect_buttons(int fd, uint32_t *left_sc, uint32_t *right_sc, int *left_kc) {
    uint32_t scs[2]; int kcs[2]; int n = 0;
    for (int i = 0; i < 512 && n < 2; i++) {
        struct input_keymap_entry ke;
        memset(&ke, 0, sizeof ke);
        ke.flags = INPUT_KEYMAP_BY_INDEX;
        ke.index = i;
        if (ioctl(fd, EVIOCGKEYCODE_V2, &ke) < 0) break;   /* EINVAL = end of table */
        if (ke.keycode != BTN_LEFT && ke.keycode != BTN_RIGHT) continue;
        uint32_t sc = sc_le(&ke);
        int dup = 0;
        for (int j = 0; j < n; j++) if (scs[j] == sc) dup = 1;
        if (dup) continue;
        scs[n] = sc; kcs[n] = ke.keycode; n++;
    }
    if (n < 2) return n;
    int li = scs[0] < scs[1] ? 0 : 1, ri = 1 - li;
    *left_sc = scs[li];
    *right_sc = scs[ri];
    *left_kc = kcs[li];
    return 2;
}

static int set_kc(int fd, uint32_t sc, uint16_t kc) {
    struct input_keymap_entry ke;
    memset(&ke, 0, sizeof ke);
    ke.len = 4;
    ke.flags = 0;       /* lookup/set by scancode */
    ke.keycode = kc;
    for (int i = 0; i < 4; i++) ke.scancode[i] = (sc >> (8 * i)) & 0xff;
    return ioctl(fd, EVIOCSKEYCODE_V2, &ke);
}

/* states: 1 normal, 0 swapped, -1 unsupported */
static int swap_state(int fd) {
    uint32_t l, r; int lkc;
    if (detect_buttons(fd, &l, &r, &lkc) < 2) return -1;
    return lkc == BTN_LEFT ? 1 : 0;
}

static int apply_swap(const char *dev, int swap) {
    int fd = open(dev, O_RDONLY);
    if (fd < 0) { fprintf(stderr, "open %s: %s\n", dev, strerror(errno)); return 1; }
    uint32_t l, r; int lkc;
    if (detect_buttons(fd, &l, &r, &lkc) < 2) {
        fprintf(stderr, "%s: primary buttons are not keymap-remappable\n", dev);
        close(fd); return 3;
    }
    int rc = 0;
    if (set_kc(fd, l, swap ? BTN_RIGHT : BTN_LEFT) < 0 ||
        set_kc(fd, r, swap ? BTN_LEFT : BTN_RIGHT) < 0) {
        fprintf(stderr, "%s: EVIOCSKEYCODE: %s\n", dev, strerror(errno));
        rc = 1;
    }
    close(fd);
    return rc;
}

/* ---- device identification --------------------------------------------- */

static int is_mouse(int fd) {
    unsigned long evbit[NBITS(EV_MAX)] = {0};
    unsigned long keybit[NBITS(KEY_MAX)] = {0};
    if (ioctl(fd, EVIOCGBIT(0, sizeof(evbit)), evbit) < 0) return 0;
    if (!test_bit(EV_REL, evbit) || !test_bit(EV_KEY, evbit)) return 0;
    if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keybit)), keybit) < 0) return 0;
    return test_bit(BTN_LEFT, keybit);
}

/* Our own T3 daemon clones are named "Lefthand <name>". Skip them when
 * enumerating so `scan`/`detect` never list or select an artifact we created. */
static int is_our_clone(int fd) {
    char name[256] = "";
    ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name);
    return strncmp(name, "Lefthand ", 9) == 0;
}

static int cmd_scan(void) {
    int first = 1;
    for (int i = 0; i < 256; i++) {
        char path[32];
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK);
        if (fd < 0) continue;
        if (is_mouse(fd) && !is_our_clone(fd)) {
            char name[256] = "";
            struct input_id id = {0};
            ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name);
            ioctl(fd, EVIOCGID, &id);
            uint32_t l = 0, r = 0; int lkc = 0;
            int n = detect_buttons(fd, &l, &r, &lkc);
            if (!first) printf("\n");
            first = 0;
            printf("NODE=%s\n", path);
            printf("NAME=%s\n", name);
            printf("VENDOR=%04x\n", id.vendor);
            printf("PRODUCT=%04x\n", id.product);
            if (n >= 2) {
                printf("LEFT_SC=0x%x\n", l);
                printf("RIGHT_SC=0x%x\n", r);
                printf("REMAPPABLE=yes\n");
                printf("STATE=%s\n", lkc == BTN_LEFT ? "normal" : "swapped");
            } else {
                printf("REMAPPABLE=no\n");
                printf("STATE=unsupported\n");
            }
        }
        close(fd);
    }
    return 0;
}

/* ---- detect (click to pick) -------------------------------------------- */

static int cmd_detect(void) {
    struct pollfd pfds[64];
    char nodes[64][32];
    int n = 0;
    for (int i = 0; i < 256 && n < 64; i++) {
        char path[32];
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK);
        if (fd < 0) continue;
        if (is_mouse(fd) && !is_our_clone(fd)) {
            ioctl(fd, EVIOCGRAB, 1);            /* swallow the selecting click */
            pfds[n].fd = fd;
            pfds[n].events = POLLIN;
            snprintf(nodes[n], sizeof(nodes[n]), "%s", path);
            n++;
        } else {
            close(fd);
        }
    }
    if (n == 0) { fprintf(stderr, "No mice found (need root?)\n"); return 1; }
    fprintf(stderr, "Click a button on the mouse to use as the left-hand mouse...\n");

    int winner = -1;
    while (winner < 0 && !stop) {
        int r = poll(pfds, n, -1);
        if (r < 0) { if (errno == EINTR) continue; break; }
        for (int i = 0; i < n; i++) {
            if (!(pfds[i].revents & POLLIN)) continue;
            struct input_event ev;
            while (read(pfds[i].fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
                if (ev.type == EV_KEY && ev.value == 1 &&
                    (ev.code == BTN_LEFT || ev.code == BTN_RIGHT || ev.code == BTN_MIDDLE))
                    winner = i;
            }
        }
    }
    if (winner >= 0) printf("NODE=%s\n", nodes[winner]);
    for (int i = 0; i < n; i++) { ioctl(pfds[i].fd, EVIOCGRAB, 0); close(pfds[i].fd); }
    return winner >= 0 ? 0 : 1;
}

/* ---- daemon (T3 fallback): grab + swapped uinput clone ------------------ */

static int clone_caps(int src, int ui) {
    unsigned long evbit[NBITS(EV_MAX)] = {0};
    if (ioctl(src, EVIOCGBIT(0, sizeof(evbit)), evbit) < 0) return -1;
    static const int types[] = { EV_KEY, EV_REL, EV_ABS, EV_MSC };
    static const int ui_set[] = { UI_SET_KEYBIT, UI_SET_RELBIT, UI_SET_ABSBIT, UI_SET_MSCBIT };
    const int maxcode[] = { KEY_MAX, REL_MAX, ABS_MAX, MSC_MAX };
    ioctl(ui, UI_SET_EVBIT, EV_SYN);
    for (int t = 0; t < 4; t++) {
        if (!test_bit(types[t], evbit)) continue;
        ioctl(ui, UI_SET_EVBIT, types[t]);
        unsigned long codebits[NBITS(KEY_MAX)] = {0};
        if (ioctl(src, EVIOCGBIT(types[t], (maxcode[t] / 8) + 1), codebits) < 0) continue;
        for (int c = 0; c <= maxcode[t]; c++)
            if (test_bit(c, codebits)) ioctl(ui, ui_set[t], c);
    }
    return 0;
}

static int cmd_daemon(const char *dev) {
    int src = open(dev, O_RDONLY);
    if (src < 0) { fprintf(stderr, "open %s: %s\n", dev, strerror(errno)); return 1; }
    struct input_id id = {0};
    ioctl(src, EVIOCGID, &id);
    char name[256] = "Mouse";
    ioctl(src, EVIOCGNAME(sizeof(name) - 1), name);

    int ui = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (ui < 0) { fprintf(stderr, "open /dev/uinput: %s\n", strerror(errno)); close(src); return 1; }
    if (clone_caps(src, ui) < 0) { fprintf(stderr, "read caps failed\n"); close(ui); close(src); return 1; }

    struct uinput_setup us = {0};
    us.id = id;
    snprintf(us.name, sizeof(us.name), "Lefthand %s", name);
    if (ioctl(ui, UI_DEV_SETUP, &us) < 0 || ioctl(ui, UI_DEV_CREATE) < 0) {
        fprintf(stderr, "uinput create: %s\n", strerror(errno));
        close(ui); close(src); return 1;
    }
    if (ioctl(src, EVIOCGRAB, 1) < 0) {
        fprintf(stderr, "EVIOCGRAB %s: %s\n", dev, strerror(errno));
        ioctl(ui, UI_DEV_DESTROY); close(ui); close(src); return 1;
    }
    fprintf(stderr, "lefthand-mouse: daemon swapping L/R on \"%s\" (%s)\n", name, dev);

    struct input_event evs[64];
    int rc = 0;
    while (!stop) {
        ssize_t nb = read(src, evs, sizeof(evs));
        if (nb < 0) {
            if (errno == EINTR) continue;
            if (errno == ENODEV) { fprintf(stderr, "device unplugged\n"); break; }
            fprintf(stderr, "read: %s\n", strerror(errno)); rc = 1; break;
        }
        int count = nb / (int)sizeof(struct input_event);
        for (int i = 0; i < count; i++) {
            struct input_event e = evs[i];
            if (e.type == EV_KEY) {
                if (e.code == BTN_LEFT)       e.code = BTN_RIGHT;
                else if (e.code == BTN_RIGHT) e.code = BTN_LEFT;
            }
            if (write(ui, &e, sizeof(e)) != (ssize_t)sizeof(e)) { rc = 1; stop = 1; break; }
        }
    }
    ioctl(src, EVIOCGRAB, 0);
    ioctl(ui, UI_DEV_DESTROY);
    close(ui); close(src);
    return rc;
}

/* ---- main --------------------------------------------------------------- */

static int cmd_check(const char *dev) {
    int fd = open(dev, O_RDONLY);
    if (fd < 0) { fprintf(stderr, "open %s: %s\n", dev, strerror(errno)); return 1; }
    int s = swap_state(fd);
    close(fd);
    printf("STATE=%s\n", s == 1 ? "normal" : s == 0 ? "swapped" : "unsupported");
    return 0;
}

int main(int argc, char **argv) {
    struct sigaction sa = {0};
    sa.sa_handler = on_signal;
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);

    if (argc >= 2 && (!strcmp(argv[1], "--version") || !strcmp(argv[1], "-V"))) {
        printf("lefthand-mouse-evdev %s\n", LHM_VERSION);
        return 0;
    }
    if (argc == 2 && !strcmp(argv[1], "scan"))   return cmd_scan();
    if (argc == 2 && !strcmp(argv[1], "detect")) return cmd_detect();
    if (argc == 3 && !strcmp(argv[1], "check"))  return cmd_check(argv[2]);
    if (argc == 3 && !strcmp(argv[1], "swap"))   return apply_swap(argv[2], 1);
    if (argc == 3 && !strcmp(argv[1], "reset"))  return apply_swap(argv[2], 0);
    if (argc == 3 && !strcmp(argv[1], "daemon")) return cmd_daemon(argv[2]);

    fprintf(stderr,
        "lefthand-mouse-evdev %s\n"
        "usage: %s {scan | detect | check DEV | swap DEV | reset DEV | daemon DEV | --version}\n",
        LHM_VERSION, argv[0]);
    return 2;
}
