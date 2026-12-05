#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash build.sh
build_root="$HOME/Library/Developer/Projects/Still"
mkdir -p .test-build
swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$build_root/Cache/clang" -I Sources/NoiseDSP/include \
 Sources/Still/SceneConfiguration.swift Sources/Still/LegacyDiagnostics.swift \
 Sources/Still/SpatialAudioEngine.swift Sources/Still/AudioModel.swift Tests/SpatialMedia.swift \
 "$build_root/Build/Intermediates.noindex/release/NoiseDSP.build/NoiseDSP.cpp.o" \
 -lc++ -o .test-build/spatial-media
.test-build/spatial-media
