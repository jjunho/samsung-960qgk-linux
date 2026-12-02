#!/usr/bin/env bash
# User-level setup: display ICC profiles and EasyEffects routing.
# Run as the desktop user (no root).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

"$ROOT/scripts/install-icc.sh"

# Install EasyEffects 8 output presets and speaker autoload rule for the 960QGK.
if [ -d "$ROOT/easyeffects/output" ]; then
	mkdir -p "$HOME/.local/share/easyeffects/output"
	cp -f "$ROOT/easyeffects/output/"*.json "$HOME/.local/share/easyeffects/output/"
fi
if [ -d "$ROOT/easyeffects/autoload/output" ]; then
	mkdir -p "$HOME/.local/share/easyeffects/autoload/output"
	cp -f "$ROOT/easyeffects/autoload/output/"*.json "$HOME/.local/share/easyeffects/autoload/output/"
fi

# Older versions installed a supervisor that forced easyeffects_sink as the
# default sink. That breaks GNOME volume control (GVC cannot drive the
# port-less virtual sink) and is unnecessary: EasyEffects 8 already moves every
# stream to its virtual sink ("Process all outputs", enabled by default).
if systemctl --user is-enabled samsung-audio-route.service >/dev/null 2>&1; then
	systemctl --user disable --now samsung-audio-route.service >/dev/null 2>&1 || true
fi
rm -f "$HOME/.config/systemd/user/samsung-audio-route.service" "$HOME/.local/bin/samsung-audio-route"
systemctl --user daemon-reload 2>/dev/null || true

# If a previous version left the virtual sink as the default, hand the default
# back to a real output so the desktop volume keys control that device again.
current=$(pactl get-default-sink 2>/dev/null || true)
if [ "$current" = easyeffects_sink ]; then
	hw=$(pactl list short sinks 2>/dev/null | awk '$2 ~ /Speaker/ { print $2; exit }')
	[ -n "$hw" ] || hw=$(pactl list short sinks 2>/dev/null |
		awk '$2 != "easyeffects_sink" { print $2; exit }')
	if [ -n "$hw" ]; then
		pactl set-default-sink "$hw" >/dev/null 2>&1 || true
		# wpctl wants the PipeWire node id, which differs from the
		# PulseAudio index printed by pactl.
		if command -v wpctl >/dev/null; then
			id=$(wpctl status -n 2>/dev/null |
				awk -v name="$hw" '$3 == name { id = $2; sub(/\.$/, "", id); print id; exit }')
			if [ -n "$id" ]; then
				wpctl set-default "$id" >/dev/null 2>&1 || true
			fi
		fi
		echo "default sink restored to $hw"
	fi
fi

echo "user setup done: ICC attached; EasyEffects moves streams to its sink automatically"
