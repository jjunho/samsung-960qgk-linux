#!/usr/bin/env bash
# Keep the EasyEffects virtual sink as the default output.
#
# EasyEffects is started at login, but WirePlumber can fall back to the raw
# speaker sink before easyeffects_sink appears, and does so again whenever
# EasyEffects restarts. This supervisor polls for the sink and applies the
# default when it appears or comes back; a sink chosen explicitly while
# easyeffects_sink exists is left alone.
set -u

SINK=${SINK:-easyeffects_sink}
INTERVAL=${INTERVAL:-2}

sink_present() {
	pactl list short sinks 2>/dev/null | awk '{print $2}' | grep -qx "$SINK"
}

present=0
while :; do
	if sink_present; then
		if [ "$present" -eq 0 ]; then
			if pactl set-default-sink "$SINK" >/dev/null 2>&1; then
				echo "default sink -> $SINK"
				present=1
			fi
		fi
	else
		present=0
	fi
	sleep "$INTERVAL"
done
