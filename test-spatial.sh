#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash build.sh
build_root="$HOME/Library/Developer/Projects/Still"
mkdir -p .test-build
still_sources=(
 Sources/Still/SceneConfiguration.swift
 Sources/Still/LegacyDiagnostics.swift
 Sources/Still/SpatialAudioEngine.swift
 Sources/Still/AudioModel.swift
)
for suite in ProductBaseline SpatialConfiguration SpatialRendering SpatialMedia SpatialSmoke; do
 swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$build_root/Cache/clang" -I Sources/NoiseDSP/include \
  "${still_sources[@]}" "Tests/$suite.swift" \
  "$build_root/Build/Intermediates.noindex/release/NoiseDSP.build/NoiseDSP.cpp.o" \
  -lc++ -o ".test-build/$suite"
 ".test-build/$suite"
done
swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$build_root/Cache/clang" -I Sources/NoiseDSP/include \
 "${still_sources[@]}" Sources/Still/SceneArtwork.swift Sources/Still/ContentView.swift Tests/ProductUI.swift \
 "$build_root/Build/Intermediates.noindex/release/NoiseDSP.build/NoiseDSP.cpp.o" \
 -lc++ -o .test-build/ProductUI
.test-build/ProductUI .test-build/product-ui
