# COPR "Make SRPM" entrypoint: builds a source RPM into $(outdir).
# COPR invokes:  make -f .copr/Makefile srpm outdir=/path
NAME    = lefthand-mouse
VERSION = $(shell sed -n 's/^Version:[[:space:]]*//p' $(NAME).spec)
outdir ?= $(CURDIR)

srpm:
	dnf -y install rpm-build git >/dev/null
	git archive --format=tar.gz --prefix=$(NAME)-$(VERSION)/ -o $(NAME)-$(VERSION).tar.gz HEAD
	rpmbuild -bs $(NAME).spec \
	    --define "_sourcedir $(CURDIR)" \
	    --define "_srcrpmdir $(outdir)"

.PHONY: srpm
