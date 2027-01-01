#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash build.sh
build_root="$HOME/Library/Developer/Projects/Still"
mkdir -p .test-build
clang++ -std=c++17 -O3 -pthread -I Sources/NoiseDSP/include -c Sources/NoiseDSP/NoiseDSP.cpp -o .test-build/NoiseDSP.o
still_sources=(
 Sources/Still/SceneConfiguration.swift
 Sources/Still/PlaybackScheduler.swift
 Sources/Still/NowPlayingCoordinator.swift
 Sources/Still/SpatialAudioEngine.swift
 Sources/Still/AudioModel.swift
)
for suite in ProductBaseline FireLoudness SpatialConfiguration SpatialMedia SpatialSmoke; do
 swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$build_root/Cache/clang" -I Sources/NoiseDSP/include \
  "${still_sources[@]}" "Tests/$suite.swift" \
  .test-build/NoiseDSP.o \
  -lc++ -o ".test-build/$suite"
 ".test-build/$suite"
done
swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$build_root/Cache/clang" -I Sources/NoiseDSP/include \
 "${still_sources[@]}" Sources/Still/SceneArtwork.swift Sources/Still/ContentView.swift Tests/ProductUI.swift \
 .test-build/NoiseDSP.o \
 -lc++ -o .test-build/ProductUI
.test-build/ProductUI .test-build/product-ui
