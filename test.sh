#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .test-build .test-build/clang-cache
cxx=(clang++ -std=c++17 -O3 -pthread -I Sources/NoiseDSP/include)
"${cxx[@]}" -c Sources/NoiseDSP/NoiseDSP.cpp -o .test-build/NoiseDSP.o
"${cxx[@]}" Tests/dsp_tests.cpp .test-build/NoiseDSP.o -o .test-build/dsp_tests
.test-build/dsp_tests
if [ "$(uname -s)" = "Darwin" ] && command -v swiftc >/dev/null 2>&1; then
 swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path .test-build/clang-cache -I Sources/NoiseDSP/include \
  Sources/Still/SceneConfiguration.swift \
  Sources/Still/PlaybackScheduler.swift \
  Sources/Still/NowPlayingCoordinator.swift \
  Sources/Still/SpatialAudioEngine.swift \
  Sources/Still/AudioModel.swift \
  Tests/AudioLifecycle.swift \
  .test-build/NoiseDSP.o \
  -lc++ -o .test-build/AudioLifecycle
 .test-build/AudioLifecycle
fi
python3 -m unittest discover -s Tests -p "test_*.py"
