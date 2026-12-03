#!/usr/bin/env bash
set -eu

validator=${1:?pass the absolute path to the compiled validator}
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
unset GITHUB_STEP_SUMMARY
mkdir -p manifests/acme examples

device() {
  printf '{"schemaVersion":1,"id":"acme.%s","name":"%s","category":"Test","pins":[],"buses":[],"codeSource":{"kind":"git","url":"%s","tag":"%s","product":"%s","isPrivate":true}}' "$1" "$1" "$2" "$3" "$4"
}
pass() {
  "$validator" > result || { cat result; exit 1; }
  echo "PASS: $1"
}
fail() {
  if "$validator" > result; then echo "Unexpected success: $1"; exit 1; fi
  grep -Fq "$2" result || { cat result; exit 1; }
  echo "PASS: $1"
}

url=https://example.org/acme/TestDevices.git
file=manifests/acme/TestDevices.json
button=$(device button "$url" v1 Button)
led=$(device led "$url" v1 LED)
printf '[%s,%s]' "$button" "$led" > "$file"
pass 'private multi-product release'
cp "$file" examples/unvalidated.json
touch README.md
pass 'documentation change'
printf '[%s]' "$(device led "$url" v2 LED)" > manifests/acme/v2.json
pass 'same device in another version'
mv manifests/acme/v2.json manifests/acme/renamed.json
pass 'renamed file'
rm manifests/acme/renamed.json
cp "$file" manifests/acme/duplicate.json
fail 'duplicate release' 'release already declared'
rm manifests/acme/duplicate.json
printf '[%s]' "$(device led https://example.org/other.git v2 LED)" > manifests/acme/conflict.json
fail 'device shared between packages' 'belongs to another package'
rm manifests/acme/conflict.json
mv "$file" manifests/acme.json
fail 'wrong folder' 'expected manifests/<vendor>'
mv manifests/acme.json "$file"
mkdir manifests/other
mv "$file" manifests/other/test.json
fail 'wrong vendor' 'expected a device in vendor other'
mv manifests/other/test.json "$file"
printf '[%s,%s]' "$button" "$button" > "$file"
fail 'duplicate device' 'duplicate device acme.button'
printf '[%s,%s]' "$button" "$(device led "$url" v2 LED)" > "$file"
fail 'mixed releases' 'same repository and tag'
printf '[%s]' "$(device led "$url" v1 '')" > "$file"
fail 'empty product reference' 'codeSource.product'
printf '[{}]' > "$file"
fail 'missing mandatory fields' '.name:'
grep -Fq '.category:' result
printf '{' > "$file"
fail 'invalid JSON' "$file:"
printf '%s' "$led" > "$file"
fail 'legacy device file submitted to central catalog' 'nonempty array'
rm "$file"
pass 'deletion of last release'
grep -Fq '0 manifest(s)' result
ln -s "$scratch/examples" manifests/external
fail 'symlinked vendor folder' 'symbolic links'
