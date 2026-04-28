PREFIX ?= /usr/local
DESTDIR ?=

install:
	install -d $(DESTDIR)$(PREFIX)/lib/continuous-perf/bin
	install -d $(DESTDIR)$(PREFIX)/lib/continuous-perf/lib
	install -m755 bin/continuous-perf-daemon.sh $(DESTDIR)$(PREFIX)/lib/continuous-perf/bin/
	install -m755 bin/continuous-perf-export.sh $(DESTDIR)$(PREFIX)/lib/continuous-perf/bin/
	install -m644 lib/continuous-perf-common.sh $(DESTDIR)$(PREFIX)/lib/continuous-perf/lib/
	install -d $(DESTDIR)/etc/systemd/system
	install -m644 systemd/continuous-perf.service $(DESTDIR)/etc/systemd/system/
	@echo "Installed under $(PREFIX)/lib/continuous-perf. Edit /etc/systemd/system/continuous-perf.service ExecStart if PREFIX != /usr/local."

.PHONY: install
