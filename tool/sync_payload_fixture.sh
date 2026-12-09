#!/usr/bin/env bash
# Copies the payload fixture that the server's golden test renders into this repo, then runs the Dart
# payload tests against it. Usage: tool/sync_payload_fixture.sh <path to a getlicensed/signalpost checkout>
set -euo pipefail
if [ $# -ne 1 ]; then
  echo "usage: $0 <path to a getlicensed/signalpost checkout>" >&2
  exit 2
fi
src="$1/internal/provider/testdata/provider_payloads.json"
if [ ! -f "$src" ]; then
  echo "$src not found; is $1 a signalpost checkout?" >&2
  exit 2
fi
cd "$(dirname "$0")/.."
dest=test/fixtures/provider_payloads.json
if cmp -s "$src" "$dest"; then
  echo "$dest already matches $src"
else
  cp "$src" "$dest"
  echo "copied $src to $dest"
fi
flutter test test/payload_test.dart
