# Publishing

How to publish `lefthand-mouse`. These steps need **your** accounts (Fedora/COPR,
AUR, GitHub) and can't be automated unattended.

## 0. Cut a release

```sh
# bump VERSION in: Makefile, lefthand-mouse (VERSION=), man/*.1.md, the .spec, PKGBUILD
git tag -a v0.1.0 -m "lefthand-mouse 0.1.0"
git push origin v0.1.0
```
Create a GitHub Release for the tag; attach the source tarball
(`git archive --format=tar.gz --prefix=lefthand-mouse-0.1.0/ v0.1.0 > lefthand-mouse-0.1.0.tar.gz`).
The AUR/RPM sources point at this tarball.

## 1. Fedora COPR (`dnf install`)

COPR builds an SRPM from the spec. Two options:

**A. Point COPR at the Git repo (uses `.copr/Makefile`):**
1. Create a project at <https://copr.fedorainfracloud.org/> (e.g. `lefthand-mouse`).
2. Add a package → *Make SRPM* method → set the Git URL. COPR runs
   `make -f .copr/Makefile srpm` and builds for the chosen Fedora targets.

**B. Build the SRPM locally and upload:**
```sh
sudo dnf install rpm-build rpmlint copr-cli
rpmbuild -bs --define "_sourcedir $PWD" lefthand-mouse.spec
rpmlint lefthand-mouse.spec
copr-cli build lefthand-mouse ~/rpmbuild/SRPMS/lefthand-mouse-0.1.0-1.*.src.rpm
```
Users then: `sudo dnf copr enable timrots/lefthand-mouse && sudo dnf install lefthand-mouse`.

## 2. Arch AUR

```sh
git clone ssh://aur@aur.archlinux.org/lefthand-mouse.git aur-lefthand-mouse
cp packaging/aur/PKGBUILD aur-lefthand-mouse/
cd aur-lefthand-mouse
updpkgsums                       # refresh source checksums
makepkg --printsrcinfo > .SRCINFO
git add PKGBUILD .SRCINFO && git commit -m "lefthand-mouse 0.1.0" && git push
```

## 3. Debian/Ubuntu `.deb`

Build in a Debian/Ubuntu environment (or the CI `deb` job):
```sh
sudo apt install build-essential debhelper
dpkg-buildpackage -us -uc -b
```
The artifacts land in the parent directory. Host them in a PPA/apt repo as desired.

## 4. CI

`.github/workflows/ci.yml` runs on every push: build, shellcheck, dry-run golden
tests, and a `uinput` smoke test, plus optional RPM/deb container builds. Keep it
green before tagging.
