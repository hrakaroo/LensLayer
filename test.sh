#!/bin/bash
set -eu
cd "$(dirname "$0")"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
xcrun swiftc -module-cache-path "$temp/modules" -O App/Countdown.swift App/Feeds.swift App/Workflow.swift App/WireLayout.swift App/Background.swift App/Renderer.swift App/FileOutput.swift App/Studio.swift Shared/FrameChannel.swift Tests/BackgroundTests.swift Tests/VideoTests.swift Tests/main.swift -o "$temp/check"
python3 Tests/loopback.py "$temp/check" "$@"
