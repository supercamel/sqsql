#!/usr/bin/env bash
# Build a separate SQGI executable with GCC profiles from the two local libraries.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
sql=$(cd "$here/../.." && pwd)
sqgi=$(cd "${SQGI_SOURCE:-$sql/../sqgi}" && pwd)
squeeze=$(cd "${SQUEEZE_SOURCE:-$sql/../squeeze}" && pwd)
if (( $# > 1 )); then
    echo "Usage: $0 [empty-build-directory]" >&2
    exit 2
fi
if (( $# )); then
    mkdir -p -- "$1"
    out=$(cd "$1" && pwd)
    if [[ -n $(ls -A "$out") ]]; then
        echo "Choose an empty directory to avoid mixing GCC profiles from different builds." >&2
        exit 2
    fi
else
    mkdir -p "$sql/build"
    out=$(mktemp -d "$sql/build/sqgi-profile.XXXXXXXX")
fi

build() {
    cmake -S "$sqgi" -B "$out" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="${SQGI_PREFIX:-/usr/local}" -DSQGI_BUILD_PACKAGER_GUI=OFF \
        -DSQGI_ENABLE_KERNELS=OFF -DSQGI_ENABLE_LTO=ON \
        -DSQGI_THREADED_DISPATCH=OFF -DSQ_ENABLE_JIT=ON -DSQGI_PGO_MODE="$1"
    cmake --build "$out" --target sqgi-bin --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-4}"
}

exercise() (
    cd "$sqgi"
    export SQGI_JIT="$1"
    "$out/sqgi" "$here/messages.nut" "$squeeze" "$sql" 3000
    "$out/sqgi" test/test_async_stack_balance.nut
    if [[ -f test/test_inline_async.nut ]]; then
        "$out/sqgi" test/test_inline_async.nut
    fi
    "$out/sqgi" test/test_async_reentrancy.nut
    "$out/sqgi" "$here/streams.nut"
)

build GENERATE
exercise 0
exercise 1
build USE
exercise 0
exercise 1
printf 'Profiled SQGI executable at %s/sqgi\n' "$out"
