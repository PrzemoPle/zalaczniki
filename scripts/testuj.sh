#!/usr/bin/env bash
# Testy automatyczne (rozpoznawanie, daty, format, ochrona pracy). Kod wyjścia 1 = coś nie przeszło.
set -euo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p build
ZRODLA=(Sources/Core/*.swift Sources/App/AppModel.swift Sources/App/Session.swift)
swiftc -O -swift-version 5 -parse-as-library -runtime-compatibility-version none -suppress-warnings \
  -target "$(uname -m)-apple-macos12.3" "${ZRODLA[@]}" tests/Testy.swift -o build/testy
./build/testy
