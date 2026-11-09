#!/usr/bin/env bash
# Route audio through EasyEffects once its virtual sink exists.
#
# EasyEffects is started at login, but WirePlumber can fall back to the raw
# speaker sink before easyeffects_sink appears. This waits for it, points the
# default sink at it, and re-applies whenever it comes back.
set -u

SINK=easyeffects_sink

set_default() {
	pactl set-default-sink "$SINK" 2>/dev/null || true
}

for _ in $(seq 1 60); do
	if pactl list short sinks 2>/dev/null | awk '{print $2}' | grep -qx "$SINK"; then
		set_default
		echo "default sink -> $SINK"
		exit 0
	fi
	sleep 1
done

echo "$SINK did not appear; is EasyEffects running in service mode?" >&2
exit 1
