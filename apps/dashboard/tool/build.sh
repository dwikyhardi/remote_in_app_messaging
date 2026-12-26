#!/usr/bin/env bash
# Builds the dashboard into apps/dashboard/dist:
#   bin/iam_dashboard   the server program
#   lib/                SQLite, loaded by the server
#   web/                the web page, with compressed copies next to the files;
#                       web/preview/ is the phone preview, in Flutter
#
# Usage: tool/build.sh [server|web]     without an argument: both
# The web page needs Flutter (see .fvmrc) and Node (see web/package.json).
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

# Also finds the Flutter folder, with FVM or without.
check_flutter_version() {
  local wanted actual about
  wanted=$(sed -n 's/.*"flutter": *"\([^"]*\)".*/\1/p' ../../.fvmrc)
  about=$(flutter --version --machine)
  actual=$(sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p' <<<"$about")
  if [ "$wanted" != "$actual" ]; then
    echo "This project needs Flutter $wanted (see .fvmrc), found '$actual'." >&2
    exit 1
  fi
  flutter_root=$(sed -n 's/.*"flutterRoot": *"\([^"]*\)".*/\1/p' <<<"$about")
}

check_node_version() {
  local wanted actual
  wanted=$(sed -n 's/.*"node": *">=\([0-9]*\).*/\1/p' web/package.json)
  actual=$(node --version 2>/dev/null | sed -n 's/^v\([0-9]*\).*/\1/p') || true
  if [ -z "$actual" ] || [ "$actual" -lt "$wanted" ]; then
    echo "The web page needs Node $wanted or newer (see web/package.json)," \
      "found '${actual:-no Node}'. Get it from https://nodejs.org." >&2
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
  echo "==> Web page"
  check_node_version
  check_flutter_version
  local kernel=$flutter_root/bin/cache/flutter_web_sdk/kernel
  [ -d "$kernel" ] || flutter precache --web
  (
    cd flutter
    flutter pub get --enforce-lockfile
    # The checks of the server, as JavaScript for the page. They use Flutter's
    # web libraries, so only the dart of this Flutter can compile them.
    "$flutter_root/bin/dart" compile js -O2 --no-source-maps \
      --platform-binaries="$kernel" -o ../web/public/rules.js lib/rules.dart
    rm -f ../web/public/rules.js.deps
    flutter build web --release --wasm --no-web-resources-cdn --no-pub \
      --base-href /preview/
  )
  rm -rf web/public/preview
  cp -R flutter/build/web web/public/preview
  (
    cd web
    npm ci
    npm run check
    npm run build
  )
  rm -rf "$dist/web"
  mkdir -p "$dist"
  cp -R web/dist "$dist/web"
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
  local preview=$dist/web/preview
  if ! grep -Eq 'enableWimp["'\'']?: *(true|!0)|preferWebParagraph["'\'']?: *(true|!0)' \
    "$preview/index.html" "$preview/flutter_bootstrap.js"; then
    rm -rf "$preview"/canvaskit/wimp.* "$preview/canvaskit/webparagraph"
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

size() {
  awk -v bytes="$1" 'BEGIN {
    if (bytes < 1000000) printf "%d kB", bytes / 1000
    else printf "%.1f MB", bytes / 1000000
  }'
}

# What the page needs before people can type, and apart from it what the phone
# preview needs to show its first message.
first_load_files() {
  local web=$dist/web
  if [ "$1" = page ]; then
    # Parts loaded later, such as the preview panel, are not named here.
    printf '%s\n' "$web/index.html" "$web/rules.js"
    grep -o '/assets/[^"]*' "$web/index.html" | sed "s|^|$web|"
    return
  fi
  web=$web/preview
  printf '%s\n' "$web/index.html" "$web/flutter_bootstrap.js" \
    "$web/main.dart.mjs" "$web/main.dart.wasm" \
    "$web/canvaskit/skwasm.js" "$web/canvaskit/skwasm.wasm" \
    "$web/assets/FontManifest.json"
  find "$web/assets" -type f \
    \( -name '*.ttf' -o -name '*.otf' -o -name '*.woff2' \)
}

print_sizes() {
  echo "==> Sizes"
  printf '%-30s%s\n' "dist, everything:" "$(size "$(find "$dist" -type f | total_bytes)")"
  [ -d "$dist/web" ] || return 0
  local part kind
  for part in page preview; do
    for kind in raw gzip brotli; do
      [ $kind != brotli ] || command -v brotli >/dev/null || continue
      printf '%-30s%s\n' "$part, first load, $kind:" "$(size "$(first_load_files $part |
        total_bytes "$(sed 's/raw//; s/gzip/.gz/; s/brotli/.br/' <<<$kind)")")"
    done
  done
}

[ "$part" = web ] || build_server
[ "$part" = server ] || build_web
print_sizes
