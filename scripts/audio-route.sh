#!/usr/bin/env bash
# Keep the EasyEffects virtual sink as the default output.
#
# EasyEffects is started at login, but WirePlumber can fall back to the raw
# speaker sink before easyeffects_sink appears, and does so again whenever
# EasyEffects restarts or the saved default is restored. This supervisor
# re-applies the default whenever the sink exists and the current default
# differs, and records the choice with wpctl so WirePlumber persists it.
# Stop the user unit to route audio through another output.
#
# SINK, INTERVAL and MAX_TICKS are overridable for tests.
set -u

SINK=${SINK:-easyeffects_sink}
INTERVAL=${INTERVAL:-2}
MAX_TICKS=${MAX_TICKS:-0}

if ! command -v pactl >/dev/null; then
	echo "pactl not found (install pipewire-bin)" >&2
	exit 1
fi

sink_id() {
	pactl list short sinks 2>/dev/null | awk -v s="$SINK" '$2 == s { print $1; exit }'
}

ticks=0
while :; do
	ticks=$((ticks + 1))
	id=$(sink_id)
	if [ -n "$id" ]; then
		current=$(pactl get-default-sink 2>/dev/null)
		if [ "$current" != "$SINK" ]; then
			if pactl set-default-sink "$SINK" >/dev/null 2>&1; then
				echo "default sink ${current:-unknown} -> $SINK"
				# Persist the choice so a WirePlumber restart or a
				# device/profile change does not restore an older default.
				if command -v wpctl >/dev/null; then
					wpctl set-default "$id" >/dev/null 2>&1 || true
				fi
			else
				echo "could not set the default sink to $SINK (current: ${current:-unknown})" >&2
			fi
		fi
	fi
	if [ "$MAX_TICKS" -gt 0 ] && [ "$ticks" -ge "$MAX_TICKS" ]; then
		break
	fi
	sleep "$INTERVAL"
done
