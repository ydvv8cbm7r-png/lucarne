#!/bin/bash
# Tests de la logique : place de l'encoche, annonces reçues, fichiers.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc -swift-version 5 Sources/Logic.swift Sources/Visual.swift Sources/Release.swift Sources/Life.swift Tests/main.swift -o build/tests
build/tests
