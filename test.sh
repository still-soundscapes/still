#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .test-build
cxx=(clang++ -std=c++17 -O3 -pthread -I Sources/NoiseDSP/include)
"${cxx[@]}" -c Sources/NoiseDSP/NoiseDSP.cpp -o .test-build/NoiseDSP.o
"${cxx[@]}" Tests/dsp_tests.cpp .test-build/NoiseDSP.o -o .test-build/dsp_tests
.test-build/dsp_tests
