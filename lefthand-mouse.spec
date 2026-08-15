Name:           lefthand-mouse
Version:        0.2.0
Release:        1%{?dist}
Summary:        Make one mouse left-handed (swap buttons), per device, on X11 and Wayland

License:        MIT
URL:            https://github.com/TimRots/lefthand-mouse
Source0:        %{url}/archive/v%{version}/%{name}-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  pandoc
BuildRequires:  systemd-rpm-macros
# Runtime: the udev "keyboard" builtin (tier T1) and systemctl.
Requires:       systemd-udev
Requires:       systemd

%description
lefthand-mouse swaps the left/right buttons of a single chosen pointing
device by remapping them in the Linux input core, below the display server.
The effect is identical on X11 and every Wayland compositor, applies at the
login screen, and survives replug and reboot, while leaving all other
pointers untouched. It picks the lightest working mechanism automatically
(a udev keyboard-builtin keymap swap, a systemd one-shot, or a uinput
grab+swap daemon) and verifies the result.

%prep
%autosetup

%build
%set_build_flags
%make_build VERSION=%{version} PREFIX=%{_prefix}
make man

%install
%make_install PREFIX=%{_prefix} UNITDIR=%{_unitdir} MANDIR=%{_mandir}/man1 DOCDIR=%{_docdir}/%{name}

%check
%{buildroot}%{_bindir}/lefthand-mouse-evdev --version
%{buildroot}%{_bindir}/lefthand-mouse --version

%files
%license LICENSE
%doc CHANGELOG.md
%{_bindir}/lefthand-mouse
%{_bindir}/lefthand-mouse-evdev
%{_unitdir}/lefthand-mouse@.service
%{_unitdir}/lefthand-mouse-oneshot@.service
%{_mandir}/man1/lefthand-mouse.1*
%{_mandir}/man1/lefthand-mouse-evdev.1*
%{_docdir}/%{name}/README.md
%{_docdir}/%{name}/71-lefthand-mouse.rules.example

%post
%systemd_post lefthand-mouse@.service lefthand-mouse-oneshot@.service

%preun
%systemd_preun lefthand-mouse@.service lefthand-mouse-oneshot@.service
# On full removal, restore every configured mouse and drop the runtime drop-in.
if [ $1 -eq 0 ]; then
    %{_bindir}/lefthand-mouse disable --all >/dev/null 2>&1 || :
fi

%postun
%systemd_postun lefthand-mouse@.service lefthand-mouse-oneshot@.service

%changelog
* Sat Aug 15 2026 Tim Rots <tim.rots@protonmail.ch> - 0.2.0-1
- Add 'doctor' (repairs a serial-less mouse moved to another USB port), 'reapply',
  and device labels; 'list'/'status'/'doctor' no longer require root for members of
  the 'input' group.
- Fix a double-swap when tier escalation followed a half-applied tier, and write
  the udev rules file atomically.

* Sat Jun 20 2026 Tim Rots <tim.rots@protonmail.ch> - 0.1.0-1
- Initial package.
