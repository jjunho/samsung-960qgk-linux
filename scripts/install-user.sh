#!/usr/bin/env bash
# User-level setup: display ICC profiles and the EasyEffects audio route.
# Run as the desktop user (no root).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

"$ROOT/scripts/install-icc.sh"

install -Dm755 "$ROOT/scripts/audio-route.sh" "$HOME/.local/bin/samsung-audio-route"
install -Dm644 "$ROOT/systemd/samsung-audio-route.service" "$HOME/.config/systemd/user/samsung-audio-route.service"

systemctl --user daemon-reload
systemctl --user enable samsung-audio-route.service
systemctl --user restart samsung-audio-route.service || true

echo "user setup done: ICC attached, audio route unit enabled"
