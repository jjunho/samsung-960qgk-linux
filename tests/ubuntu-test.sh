#!/usr/bin/env bash
# Only the disposable container receives the installers. No host mounts or vendor data.
set -euo pipefail

if [ "${1:-}" != --container ]; then
	cd "$(dirname "$0")/.."
	tar cf - install.sh uninstall.sh verify.sh scripts gui po systemd polkit sysctl udev easyeffects tests |
		timeout 480s docker run --rm -i -w /project ubuntu:26.04 bash -ec \
		'tar xf -; exec ./tests/ubuntu-test.sh --container'
	exit 0
fi

[[ -f /.dockerenv && $PWD == /project && $EUID == 0 && ! -e /usr/local/bin/samsung-mode ]]
export DEBIAN_FRONTEND=noninteractive
timeout 90s apt-get update -qq
timeout 300s apt-get install -y --no-install-recommends python3 python3-gi gir1.2-gtk-4.0 \
	gir1.2-adw-1 pkexec polkitd power-profiles-daemon systemd kmod desktop-file-utils \
	gettext xvfb xauth dbus-x11 >/tmp/packages.log || { tail -30 /tmp/packages.log; exit 1; }

for f in po/*.po; do
	msgfmt --check -o /dev/null "$f"
done

# Docker has no booted systemd or physical laptop. Record unit operations by UID.
export SYSFS_ROOT=/tmp/sysfs
mkdir -p "$SYSFS_ROOT"/{class/dmi/id,firmware/acpi} /tmp/stubs
cat >/tmp/stubs/systemctl <<'EOF'
#!/bin/bash
echo "$*" >>"/tmp/systemctl-$UID"
case "$*" in
  'is-active samsung-thermal-guard') echo active ;;
  'is-enabled samsung-thermal-guard') echo enabled ;;
  'is-active --quiet thermal-profile.service'|'is-enabled --quiet thermal-profile.service')
    test -e /etc/systemd/system/thermal-profile.service ;;
  'is-active --quiet thermal-cap.service'|'is-enabled --quiet thermal-cap.service')
    test -e /etc/systemd/system/thermal-cap.service ;;
  '--user is-enabled samsung-audio-route.service') exit 1 ;;
  '--user is-active --quiet samsung-power-profiles.service') test ! -e /tmp/monitor-stopped ;;
esac
EOF
chmod +x /tmp/stubs/systemctl
export PATH="/tmp/stubs:$PATH"
user() { runuser -u ubuntu -- "$@"; }
home=/home/ubuntu
board=$SYSFS_ROOT/class/dmi/id/board_name
echo other >"$board"
if ./install.sh; then echo 'unsupported model accepted' >&2; exit 1; fi
test ! -e /usr/local/libexec/samsung-960qgk-set
echo NT960QGK-KC71G >"$board"
echo balanced >"$SYSFS_ROOT/firmware/acpi/platform_profile"
for rail in intel-rapl:0 intel-rapl-mmio:0; do
	mkdir -p "$SYSFS_ROOT/class/powercap/$rail"
	echo 28000000 >"$SYSFS_ROOT/class/powercap/$rail/constraint_0_power_limit_uw"
done
echo 25000000 >"$SYSFS_ROOT/class/powercap/intel-rapl:0/constraint_1_power_limit_uw"
echo 64000000 >"$SYSFS_ROOT/class/powercap/intel-rapl-mmio:0/constraint_1_power_limit_uw"
mkdir -p "$SYSFS_ROOT/devices/system/cpu/intel_pstate" "$SYSFS_ROOT/bus/pci/devices/0000:01:00.0/power"
echo 80 >"$SYSFS_ROOT/devices/system/cpu/intel_pstate/max_perf_pct"
echo 0x010802 >"$SYSFS_ROOT/bus/pci/devices/0000:01:00.0/class"
echo on >"$SYSFS_ROOT/bus/pci/devices/0000:01:00.0/power/control"
# Seed conflicting legacy thermal services and a shadowing user samsung-mode.
mkdir -p /etc/systemd/system /usr/local/sbin /var/lib/thermal-profile /run/samsung-thermal-guard
touch /etc/systemd/system/thermal-profile.service /etc/systemd/system/thermal-cap.service \
	/usr/local/sbin/thermal-profile.sh
echo 64000000 >/var/lib/thermal-profile/orig_pl2_uw
echo '10000000 10000000' >/run/samsung-thermal-guard/state
user install -Dm755 scripts/samsung-mode "$home/.local/bin/samsung-mode"
if user ./scripts/install-user.sh; then echo 'missing helper not detected' >&2; exit 1; fi
./install.sh
for unit in thermal-profile.service thermal-cap.service; do
	grep -Fx "disable --now $unit" /tmp/systemctl-0
	test ! -e "/etc/systemd/system/$unit"
done
test ! -e /usr/local/sbin/thermal-profile.sh
test ! -e /var/lib/thermal-profile
test ! -e /run/samsung-thermal-guard/state
[ "$(cat "$SYSFS_ROOT/class/powercap/intel-rapl:0/constraint_1_power_limit_uw")" = 64000000 ]
[ "$(cat "$SYSFS_ROOT/devices/system/cpu/intel_pstate/max_perf_pct")" = 100 ]
[ "$(cat "$SYSFS_ROOT/bus/pci/devices/0000:01:00.0/power/control")" = auto ]
if ./scripts/install-user.sh; then echo 'desktop installer accepted root' >&2; exit 1; fi
user ./scripts/install-user.sh
test ! -e "$home/.local/bin/samsung-mode"
config=$home/.config/samsung-960qgk
user sed -i 's/idle_timeout_s = 60/idle_timeout_s = 90/' "$config/kbd-backlight.conf"
user python3 -B -c 'import sys, json; sys.path.insert(0, sys.argv[1]); import galaxy_profiles as p; p.CONFIG.write_text(json.dumps(p.DEFAULTS))' "$home/.local/bin"
sha256sum "$config"/* > /tmp/settings.sha256
./install.sh
user ./scripts/install-user.sh
sha256sum -c /tmp/settings.sha256
user ./verify.sh
touch /etc/systemd/system/thermal-profile.service
if user ./verify.sh >/dev/null 2>&1; then echo 'legacy thermal service not detected' >&2; exit 1; fi
rm /etc/systemd/system/thermal-profile.service
user install -Dm755 scripts/samsung-mode "$home/.local/bin/samsung-mode"
if user env PATH="$home/.local/bin:$PATH" ./verify.sh >/dev/null 2>&1; then
	echo 'shadowing samsung-mode not detected' >&2; exit 1
fi
rm "$home/.local/bin/samsung-mode"
touch /tmp/monitor-stopped
if user ./verify.sh >/dev/null 2>&1; then echo 'inactive service not detected' >&2; exit 1; fi
rm /tmp/monitor-stopped

desktop=$home/.local/share/applications/samsung-960qgk-settings.desktop
desktop-file-validate "$desktop"
grep -Fx "Exec=$home/.local/bin/samsung-960qgk-settings" "$desktop"
grep -Fx 'Categories=Settings;HardwareSettings;' "$desktop"
grep -Fx 'StartupWMClass=org.jjunho.Samsung960qgkSettings' "$desktop"
for unit in samsung-kbd-backlight samsung-power-profiles; do
	cmp "systemd/$unit.service" "$home/.config/systemd/user/$unit.service"
	grep -E "^--user enable .*$unit.service" /tmp/systemctl-1000
	grep -E "^--user restart .*$unit.service" /tmp/systemctl-1000
done
grep -Fx 'restart samsung-thermal-guard.service' /tmp/systemctl-0
cmp scripts/samsung-thermal-guard.sh /usr/local/sbin/samsung-thermal-guard.sh
cmp systemd/samsung-thermal-guard.service /etc/systemd/system/samsung-thermal-guard.service
cmp scripts/samsung-mode /usr/local/bin/samsung-mode
cmp gui/galaxy_i18n.py "$home/.local/bin/galaxy_i18n.py"
cmp gui/galaxy_profiles.py "$home/.local/bin/galaxy_profiles.py"
test -s "$home/.local/share/locale/pt/LC_MESSAGES/samsung-960qgk-settings.mo"
test -s "$home/.local/share/locale/ko/LC_MESSAGES/samsung-960qgk-settings.mo"
cmp scripts/samsung-kbd-backlight "$home/.local/bin/samsung-kbd-backlight"
cmp gui/samsung-960qgk-set /usr/local/libexec/samsung-960qgk-set
cmp gui/samsung-960qgk-settings "$home/.local/bin/samsung-960qgk-settings"
cmp polkit/50-samsung-960qgk-settings.rules /etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules
cmp sysctl/90-samsung-960qgk-power.conf /etc/sysctl.d/90-samsung-960qgk-power.conf
cmp udev/80-samsung-960qgk-power.rules /etc/udev/rules.d/80-samsung-960qgk-power.rules

echo 'GTK window, CPU and battery tests on Ubuntu 26.04'
user env RUN_GTK_TESTS=1 GTK_A11Y=none GSETTINGS_BACKEND=memory G_DEBUG=fatal-criticals \
	timeout 30s xvfb-run -a dbus-run-session -- python3 -B tests/test_cpu.py -v

SUDO_USER=ubuntu ./uninstall.sh
for unit in samsung-kbd-backlight samsung-power-profiles; do
	grep -Fx -- "--user disable --now $unit.service" /tmp/systemctl-1000
	test ! -e "$home/.config/systemd/user/$unit.service"
done
grep -Fx 'disable --now samsung-thermal-guard.service' /tmp/systemctl-0
for file in /usr/local/{bin/samsung-mode,sbin/samsung-thermal-guard.sh,libexec/samsung-960qgk-set} \
	/etc/systemd/system/samsung-thermal-guard.service /etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules \
	/etc/sysctl.d/90-samsung-960qgk-power.conf /etc/udev/rules.d/80-samsung-960qgk-power.rules \
	"$home"/.local/bin/{samsung-960qgk-settings,galaxy_i18n.py,galaxy_profiles.py,samsung-kbd-backlight} \
	"$home/.local/share/locale/pt/LC_MESSAGES/samsung-960qgk-settings.mo" \
	"$home/.local/share/locale/ko/LC_MESSAGES/samsung-960qgk-settings.mo" \
	"$home/.local/share/icons/hicolor/scalable/apps/samsung-960qgk-settings.svg" "$desktop"; do
	if [ -e "$file" ]; then echo "not removed: $file" >&2; exit 1; fi
done
[ "$(cat "$SYSFS_ROOT/bus/pci/devices/0000:01:00.0/power/control")" = on ]
sha256sum -c /tmp/settings.sha256
if user ./verify.sh >/dev/null 2>&1; then echo 'missing installation not detected' >&2; exit 1; fi
echo 'Ubuntu install, reinstall, GTK and uninstall checks passed'
