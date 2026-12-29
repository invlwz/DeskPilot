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
swiftc macOS/Sources/{Rules,Handoff}.swift Tests/HandoffTest.swift -o build/handoff
build/handoff

swiftc macOS/Sources/PhysicalPolicy.swift Tests/PhysicalTest.swift -o build/physical
build/physical

swiftc macOS/Sources/Plans.swift Tests/PlansTest.swift -o build/plans
build/plans

swiftc macOS/Sources/{Plans,Readiness}.swift Tests/FlowTest.swift -o build/flow
build/flow
