#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash build.sh
build_root="$HOME/Library/Developer/Projects/Still"
mkdir -p .test-build
clang++ -std=c++17 -O3 -pthread -I Sources/NoiseDSP/include -c Sources/NoiseDSP/NoiseDSP.cpp -o .test-build/NoiseDSP.o
swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$build_root/Cache/clang" -I Sources/NoiseDSP/include \
 Sources/Still/SceneConfiguration.swift Sources/Still/PlaybackScheduler.swift \
 Sources/Still/NowPlayingCoordinator.swift \
 Sources/Still/SpatialAudioEngine.swift Sources/Still/AudioModel.swift Tests/SpatialMedia.swift \
 .test-build/NoiseDSP.o \
 -lc++ -o .test-build/spatial-media
.test-build/spatial-media
