#!/usr/bin/env bash
# Exercise the EasyEffects sink supervisor against stubbed pactl/wpctl tools.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
ROUTE="$ROOT/scripts/audio-route.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/bin" "$tmp/state"

cat >"$tmp/bin/pactl" <<'EOF'
#!/usr/bin/env bash
state=${STUB_STATE:?STUB_STATE is not set}
case "$1" in
list)
	[ -f "$state/present" ] && echo "42 easyeffects_sink PipeWire float32le 2ch 48000Hz RUNNING"
	;;
get-default-sink)
	cat "$state/default"
	;;
set-default-sink)
	printf '%s\n' "$2" >"$state/default"
	;;
*)
	exit 1
	;;
esac
EOF

cat >"$tmp/bin/wpctl" <<'EOF'
#!/usr/bin/env bash
state=${STUB_STATE:?STUB_STATE is not set}
[ "$1" = set-default ] && printf '%s\n' "$2" >>"$state/wpctl.log"
EOF

chmod +x "$tmp/bin/pactl" "$tmp/bin/wpctl"

run_route() {
	local max=${1:-1} interval=${2:-0.1}
	PATH="$tmp/bin:$PATH" STUB_STATE="$tmp/state" SINK=easyeffects_sink \
		MAX_TICKS="$max" INTERVAL="$interval" "$ROUTE"
}

count_applied() { grep -c '^42$' "$tmp/state/wpctl.log" 2>/dev/null || true; }

printf 'alsa_output.fake\n' >"$tmp/state/default"
touch "$tmp/state/present"
: >"$tmp/state/wpctl.log"

run_route >/dev/null
[ "$(cat "$tmp/state/default")" = easyeffects_sink ] || {
	echo "FAIL: default sink was not set to easyeffects_sink" >&2
	exit 1
}
[ "$(count_applied)" -ge 1 ] || {
	echo "FAIL: the choice was not persisted through wpctl" >&2
	exit 1
}

# The saved default comes back while the sink stays present: the supervisor
# must re-assert instead of latching on its first success.
printf 'alsa_output.fake\n' >"$tmp/state/default"
: >"$tmp/state/wpctl.log"
(
	for _ in $(seq 1 400); do
		[ "$(count_applied)" -ge 1 ] && break
		sleep 0.01
	done
	printf 'alsa_output.fake\n' >"$tmp/state/default"
) &
writer=$!
run_route 20 0.2 >/dev/null
wait "$writer"
[ "$(cat "$tmp/state/default")" = easyeffects_sink ] || {
	echo "FAIL: a reverted default sink was not corrected" >&2
	exit 1
}
[ "$(count_applied)" -ge 2 ] || {
	echo "FAIL: the supervisor did not re-apply after the revert" >&2
	exit 1
}

# No EasyEffects sink: leave the current default alone.
rm -f "$tmp/state/present"
printf 'alsa_output.fake\n' >"$tmp/state/default"
: >"$tmp/state/wpctl.log"
run_route >/dev/null
[ "$(cat "$tmp/state/default")" = alsa_output.fake ] || {
	echo "FAIL: default sink changed while easyeffects_sink was absent" >&2
	exit 1
}

echo "audio-route: all checks passed"
