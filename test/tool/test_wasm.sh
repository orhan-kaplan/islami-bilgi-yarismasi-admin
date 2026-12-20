#!/usr/bin/env bash
set -euo pipefail

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export WASM_TEST_DIR="$scratch"
export CHROME_EXECUTABLE="$scratch/Fake Chrome"
export PATH="$scratch:$PATH"

cat > "$scratch/flutter" <<'FLUTTER'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$@" > "$WASM_TEST_DIR/flutter.args"
"$CHROME_EXECUTABLE" --headless --disable-gpu '--user-data-dir=/tmp/a b' \
  --disable-gpu-compositing 'http://localhost/?flag=--disable-gpu'
exit 37
FLUTTER
cat > "$CHROME_EXECUTABLE" <<'CHROME'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$WASM_TEST_DIR/chrome.args"
CHROME
chmod +x "$scratch/flutter" "$CHROME_EXECUTABLE"

status=0
CDPATH=. tool/test_wasm.sh --no-pub --name 'query with spaces' || status=$?
if [[ $status != 37 ]]; then
  echo "Expected Flutter exit status 37, got $status" >&2
  exit 1
fi

diff -u - "$scratch/flutter.args" <<'EXPECTED'
test
--platform
chrome
--wasm
--no-pub
--name
query with spaces
EXPECTED
diff -u - "$scratch/chrome.args" <<'EXPECTED'
--headless
--user-data-dir=/tmp/a b
--disable-gpu-compositing
http://localhost/?flag=--disable-gpu
EXPECTED
