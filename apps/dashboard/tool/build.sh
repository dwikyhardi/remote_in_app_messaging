#!/usr/bin/env bash
# Builds the dashboard into apps/dashboard/dist:
#   bin/iam_dashboard   the server program
#   lib/                SQLite, loaded by the server
#   web/                the web app, with compressed copies next to the files
#
# Usage: tool/build.sh [server|web]     without an argument: both
set -euo pipefail

cd "$(dirname "$0")/.."
dashboard=$PWD
dist=$dashboard/dist
part=${1:-all}

case "$part" in
  all | server | web) ;;
  *)
    echo "Usage: tool/build.sh [server|web]" >&2
    exit 2
    ;;
esac

if command -v fvm >/dev/null; then
  dart() { fvm dart "$@"; }
  flutter() { fvm flutter "$@"; }
fi

check_flutter_version() {
  local wanted actual
  wanted=$(sed -n 's/.*"flutter": *"\([^"]*\)".*/\1/p' ../../.fvmrc)
  actual=$(flutter --version --machine |
    sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p')
  if [ "$wanted" != "$actual" ]; then
    echo "This project needs Flutter $wanted (see .fvmrc), found '$actual'." >&2
    exit 1
  fi
}

build_server() {
  echo "==> Server"
  (
    cd server
    dart pub get --enforce-lockfile
    rm -rf build/dist
    dart build cli --output build/dist
  )
  rm -rf "${dist:?}/bin" "${dist:?}/lib"
  mkdir -p "$dist"
  cp -R server/build/dist/bundle/bin server/build/dist/bundle/lib "$dist/"
}

build_web() {
  echo "==> Web app"
  check_flutter_version
  (
    cd app
    flutter pub get --enforce-lockfile
    flutter build web --release --wasm --no-web-resources-cdn --no-pub
  )
  rm -rf "$dist/web"
  mkdir -p "$dist"
  cp -R app/build/web "$dist/web"
  remove_unused_files
  echo "==> Compressing"
  # A compressed copy that saves less than a tenth is not worth keeping.
  find "$dist/web" -type f -print0 | xargs -0 -n 1 -P 4 bash -c '
    set -e
    size=$(wc -c <"$1")
    keep_if_smaller() {
      [ "$(wc -c <"$1")" -lt $((size * 9 / 10)) ] || rm "$1"
    }
    gzip -9 -n -c "$1" >"$1.gz"
    keep_if_smaller "$1.gz"
    if command -v brotli >/dev/null; then
      brotli -q 11 -c "$1" >"$1.br"
      keep_if_smaller "$1.br"
    fi
  ' compress
}

remove_unused_files() {
  # Only debuggers and the Flutter tool read these.
  find "$dist/web" -type f \
    \( -name '*.symbols' -o -name '*.map' -o -name .last_build_id \) \
    -exec rm {} +
  # The Flutter loader asks for these two engines only when the app turns them
  # on. canvaskit/ and skwasm_heavy stay: Firefox, Safari and older browsers
  # use them.
  if ! grep -Eq 'enableWimp["'\'']?: *(true|!0)|preferWebParagraph["'\'']?: *(true|!0)' \
    "$dist/web/index.html" "$dist/web/flutter_bootstrap.js"; then
    rm -rf "$dist"/web/canvaskit/wimp.* "$dist/web/canvaskit/webparagraph"
  fi
}

# Bytes of the files given on standard input, one path per line. With an
# argument such as .gz, the compressed copy counts when there is one.
total_bytes() {
  local sum=0 file
  while IFS= read -r file; do
    [ ! -f "$file${1:-}" ] || file=$file${1:-}
    sum=$((sum + $(wc -c <"$file")))
  done
  echo "$sum"
}

megabytes() {
  awk -v bytes="$1" 'BEGIN { printf "%.1f MB", bytes / 1000000 }'
}

first_load_files() {
  local web=$dist/web
  printf '%s\n' "$web/index.html" "$web/flutter_bootstrap.js" \
    "$web/main.dart.mjs" "$web/main.dart.wasm" \
    "$web/canvaskit/skwasm.js" "$web/canvaskit/skwasm.wasm" \
    "$web/assets/FontManifest.json"
  find "$web/assets" -type f \
    \( -name '*.ttf' -o -name '*.otf' -o -name '*.woff2' \)
}

print_sizes() {
  echo "==> Sizes"
  echo "dist, everything:       $(megabytes "$(find "$dist" -type f | total_bytes)")"
  [ -d "$dist/web" ] || return 0
  echo "first load, raw:        $(megabytes "$(first_load_files | total_bytes)")"
  echo "first load, gzip:       $(megabytes "$(first_load_files | total_bytes .gz)")"
  if [ -f "$dist/web/main.dart.wasm.br" ]; then
    echo "first load, brotli:     $(megabytes "$(first_load_files | total_bytes .br)")"
  fi
}

[ "$part" = web ] || build_server
[ "$part" = server ] || build_web
print_sizes
