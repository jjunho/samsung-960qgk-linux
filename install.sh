#!/usr/bin/env bash
# Install the system-level parts: thermal governor service and samsung-mode CLI.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "run as root: sudo $0" >&2
	exit 1
fi

ROOT=$(cd "$(dirname "$0")" && pwd)

SYSFS=${SYSFS_ROOT:-/sys}
# The ceilings and sysfs paths are specific to this model. Refuse to install
# the governor on anything else unless the caller insists.
BOARD=$(cat "$SYSFS/class/dmi/id/board_name" 2>/dev/null || true)
case "$BOARD" in
NT960QGK*) ;;
*)
	if [ "${FORCE:-0}" != 1 ]; then
		echo "this project targets the Samsung NT960QGK (found '${BOARD:-unknown}')" >&2
		echo "set FORCE=1 to install anyway" >&2
		exit 1
	fi
	echo "warning: installing on '${BOARD:-unknown}' because FORCE=1" >&2
	;;
esac

for command in systemctl python3 pkexec powerprofilesctl; do
	if ! command -v "$command" >/dev/null; then
		echo "missing $command; install the prerequisites in README.md first" >&2
		exit 1
	fi
done

# Earlier prototypes installed thermal-profile.service and thermal-cap.service.
# They overwrite PL1, PL2 and max_perf_pct at boot or every 30 s, fighting both
# samsung-thermal-guard (tricking its EC-yield heuristic) and the Galaxy Book
# CPU controls. Remove them and restore the controls they altered.
legacy_thermal=0
legacy_pl2=""
if [ -r /var/lib/thermal-profile/orig_pl2_uw ]; then
	legacy_pl2=$(cat /var/lib/thermal-profile/orig_pl2_uw 2>/dev/null || true)
fi
for unit in thermal-profile.service thermal-cap.service; do
	if [ -e "/etc/systemd/system/$unit" ] ||
		systemctl is-active --quiet "$unit" 2>/dev/null ||
		systemctl is-enabled --quiet "$unit" 2>/dev/null; then
		systemctl disable --now "$unit" >/dev/null 2>&1 || true
		rm -f "/etc/systemd/system/$unit"
		legacy_thermal=1
	fi
done
if [ -e /usr/local/sbin/thermal-profile.sh ] || [ -d /var/lib/thermal-profile ]; then
	rm -rf /usr/local/sbin/thermal-profile.sh /var/lib/thermal-profile
	legacy_thermal=1
fi
if [ "$legacy_thermal" -eq 1 ]; then
	case "$legacy_pl2" in
	'' | *[!0-9]*)
		legacy_pl2=$(cat "$SYSFS/class/powercap/intel-rapl-mmio:0/constraint_1_power_limit_uw" 2>/dev/null || true)
		;;
	esac
	msr_pl2="$SYSFS/class/powercap/intel-rapl:0/constraint_1_power_limit_uw"
	case "$legacy_pl2" in
	'' | *[!0-9]*) ;;
	*)
		if [ -w "$msr_pl2" ]; then
			printf '%s\n' "$legacy_pl2" >"$msr_pl2" 2>/dev/null || true
		fi
		;;
	esac
	max_perf="$SYSFS/devices/system/cpu/intel_pstate/max_perf_pct"
	if [ -w "$max_perf" ]; then
		printf '100\n' >"$max_perf" 2>/dev/null || true
	fi
	rm -f /run/samsung-thermal-guard/state
	echo "removed conflicting legacy thermal services and restored power limits"
fi

install -Dm755 "$ROOT/scripts/samsung-thermal-guard.sh" /usr/local/sbin/samsung-thermal-guard.sh
install -Dm755 "$ROOT/scripts/samsung-mode" /usr/local/bin/samsung-mode
install -Dm644 "$ROOT/systemd/samsung-thermal-guard.service" /etc/systemd/system/samsung-thermal-guard.service
install -Dm755 "$ROOT/gui/samsung-960qgk-set" /usr/local/libexec/samsung-960qgk-set
install -Dm644 "$ROOT/polkit/50-samsung-960qgk-settings.rules" \
	/etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules
install -Dm644 "$ROOT/sysctl/90-samsung-960qgk-power.conf" \
	/etc/sysctl.d/90-samsung-960qgk-power.conf
install -Dm644 "$ROOT/udev/80-samsung-960qgk-power.rules" \
	/etc/udev/rules.d/80-samsung-960qgk-power.rules

# Apply idle-wakeup sysctl and NVMe PCIe runtime PM live when writable
# (containers may mount /proc/sys read-only).
if [ "$SYSFS" = /sys ]; then
	[ -w /proc/sys/kernel/nmi_watchdog ] && printf '0\n' >/proc/sys/kernel/nmi_watchdog 2>/dev/null || true
	[ -w /proc/sys/vm/dirty_writeback_centisecs ] && printf '1500\n' >/proc/sys/vm/dirty_writeback_centisecs 2>/dev/null || true
	command -v udevadm >/dev/null && udevadm control --reload >/dev/null 2>&1 || true
fi
for pci_dev in "$SYSFS"/bus/pci/devices/*; do
	[ -r "$pci_dev/class" ] || continue
	if [ "$(cat "$pci_dev/class" 2>/dev/null)" = 0x010802 ] && [ -w "$pci_dev/power/control" ]; then
		printf 'auto\n' >"$pci_dev/power/control" 2>/dev/null || true
	fi
done

systemctl daemon-reload
systemctl enable samsung-thermal-guard.service
systemctl restart samsung-thermal-guard.service

echo "installed:"
echo "  /usr/local/sbin/samsung-thermal-guard.sh"
echo "  /usr/local/bin/samsung-mode"
echo "  /usr/local/libexec/samsung-960qgk-set"
echo "  /etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules"
echo "  /etc/sysctl.d/90-samsung-960qgk-power.conf"
echo "  /etc/udev/rules.d/80-samsung-960qgk-power.rules"
echo "  /etc/systemd/system/samsung-thermal-guard.service (enabled)"
echo
echo "run the desktop setup as your user, without sudo:"
echo "  $ROOT/scripts/install-user.sh"
