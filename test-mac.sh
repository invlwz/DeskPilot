#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc macOS/Sources/Rules.swift Tests/RulesTest.swift -o build/rules
build/rules
swiftc macOS/Sources/{Rules,Oink}.swift Tests/OinkTest.swift -o build/oink
build/oink
swiftc macOS/Sources/Placement.swift Tests/Geometry.swift -o build/geometry
build/geometry
