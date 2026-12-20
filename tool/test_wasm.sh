#!/usr/bin/env bash
set -e

# Flutter invokes this script again as Chrome. Flutter 3.41.6 disables
# the GPU, which prevents Wasm startup in headless Chrome 159.
if [[ -n ${ADMIN_WASM_CHROME:-} ]]; then
  if [[ $(type -P "$ADMIN_WASM_CHROME") -ef "$0" ]]; then
    echo "CHROME_EXECUTABLE must point to Chrome, not this script." >&2
    exit 1
  fi
  args=()
  for arg in "$@"; do
    if [[ $arg != --disable-gpu ]]; then
      args+=("$arg")
    fi
  done
  exec "$ADMIN_WASM_CHROME" "${args[@]}"
fi

if [[ $OSTYPE == darwin* ]]; then
  default_chrome='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
else
  default_chrome=google-chrome
fi
export ADMIN_WASM_CHROME="${CHROME_EXECUTABLE:-$default_chrome}"
export CHROME_EXECUTABLE="$(CDPATH= cd -- "$(dirname "$0")" && pwd)/${0##*/}"

if [[ $# == 0 ]]; then
  set -- test/presentation/providers/search_query_handling_test.dart \
    test/data/services/search_engine_test.dart
fi
exec flutter test --platform chrome --wasm "$@"
