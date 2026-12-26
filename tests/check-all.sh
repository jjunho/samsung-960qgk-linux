#!/usr/bin/env bash
# Run the full local test suite (syntax, lint, unit/shell tests, and optionally
# the disposable Ubuntu 26.04 Docker integration test with --docker).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

run_docker=0
for arg in "$@"; do
	case "$arg" in
	--docker) run_docker=1 ;;
	-h | --help)
		echo "usage: $0 [--docker]"
		exit 0
		;;
	*)
		echo "unknown argument: $arg" >&2
		exit 2
		;;
	esac
done

echo "== shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
	shellcheck -S warning install.sh uninstall.sh verify.sh \
		scripts/*.sh scripts/samsung-mode tests/*.sh \
		acpi/install.sh acpi/scripts/*.sh
	echo "shellcheck: ok"
else
	echo "shellcheck: skipped (not installed)"
fi

echo "== po syntax"
if command -v msgfmt >/dev/null 2>&1; then
	for f in po/*.po; do
		msgfmt --check -o /dev/null "$f"
	done
	echo "msgfmt: ok"
else
	echo "msgfmt: skipped (not installed; verified by --docker)"
fi

echo "== python syntax"
python3 -m py_compile scripts/extract-dtt.py scripts/samsung-kbd-backlight \
	gui/samsung-960qgk-set gui/samsung-960qgk-settings \
	gui/galaxy_i18n.py gui/galaxy_profiles.py \
	acpi/scripts/patch_fst.py
echo "py_compile: ok"

echo "== shell tests"
./tests/thermal-guard-test.sh
./tests/gui-set-test.sh
./tests/kbd-backlight-test.sh

echo "== python unit tests"
python3 -B -m unittest discover -s tests -v

if [ "$run_docker" -eq 1 ]; then
	echo "== Ubuntu 26.04 Docker integration test"
	./tests/ubuntu-test.sh
fi

echo "all checks passed"
