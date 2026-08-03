#!/usr/bin/env bash
###
# Build snapcast on Linux (x86, ARM, Raspberry Pi)
#
# Examples:
#   ./build.sh --deps          install the dependencies, then build server and client
#   ./build.sh                 build server and client
#   ./build.sh --client        build the client only (e.g. on a Raspberry Pi)
#   ./build.sh --client --install
###

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${SCRIPT_DIR}/build"

BUILD_CLIENT=ON
BUILD_SERVER=ON
WITH_PULSE=OFF
WITH_PIPEWIRE=OFF
BUILD_TYPE=Release
INSTALL_DEPS=0
DO_CLEAN=0
DO_INSTALL=0
JOBS=""

usage()
{
    cat <<EOF
Usage: $(basename "$0") [options]

  --deps        install the build dependencies (apt) before building
  --client      build the client only (no snapserver)
  --server      build the server only (no snapclient)
  --pulse       build the client with PulseAudio support
  --pipewire    build the client with PipeWire support
  --debug       build with debug symbols and without optimization
  --clean       delete the build directory before building
  --install     install the binaries to the system (needs root)
  -j, --jobs N  number of parallel compile jobs (default: auto)
  -h, --help    show this help

The binaries are written to "${SCRIPT_DIR}/bin".
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --deps) INSTALL_DEPS=1 ;;
        --client) BUILD_SERVER=OFF ;;
        --server) BUILD_CLIENT=OFF ;;
        --pulse) WITH_PULSE=ON ;;
        --pipewire) WITH_PIPEWIRE=ON ;;
        --debug) BUILD_TYPE=Debug ;;
        --clean) DO_CLEAN=1 ;;
        --install) DO_INSTALL=1 ;;
        -j|--jobs) JOBS="${2:-}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
    shift
done

SUDO=""
if [[ $EUID -ne 0 ]]; then
    SUDO="sudo"
fi

# One compiler instance needs roughly 800 MB, limit the parallel jobs on
# low memory devices (e.g. Raspberry Pi Zero) to avoid the OOM killer
if [[ -z "${JOBS}" ]]; then
    cpus=$(nproc)
    mem_mb=$(awk '/MemTotal/ {print int($2 / 1024)}' /proc/meminfo)
    swap_mb=$(awk '/SwapTotal/ {print int($2 / 1024)}' /proc/meminfo)
    jobs_by_mem=$(( (mem_mb + swap_mb) / 800 ))
    [[ ${jobs_by_mem} -lt 1 ]] && jobs_by_mem=1
    JOBS=$(( cpus < jobs_by_mem ? cpus : jobs_by_mem ))
    if [[ ${JOBS} -lt ${cpus} ]]; then
        echo "Note: limiting to ${JOBS} parallel jobs (${cpus} CPUs, ${mem_mb} MB RAM, ${swap_mb} MB swap)"
        echo "      add swap or pass '-j ${cpus}' to use all CPUs"
    fi
fi

if [[ ${INSTALL_DEPS} -eq 1 ]]; then
    if ! command -v apt-get > /dev/null; then
        echo "Error: '--deps' needs apt (Debian, Ubuntu, Raspberry Pi OS, ...)." >&2
        echo "Please install the equivalent packages of your distribution manually, see doc/build.md" >&2
        exit 1
    fi
    packages=(build-essential cmake git libboost-dev libasound2-dev libflac-dev libogg-dev
              libvorbis-dev libopus-dev libsoxr-dev libssl-dev libavahi-client-dev libexpat1-dev)
    [[ ${WITH_PULSE} == ON ]] && packages+=(libpulse-dev)
    [[ ${WITH_PIPEWIRE} == ON ]] && packages+=(libpipewire-0.3-dev)
    echo "==> Installing dependencies"
    ${SUDO} apt-get update
    ${SUDO} apt-get install -y "${packages[@]}"
fi

if [[ ${DO_CLEAN} -eq 1 ]]; then
    echo "==> Removing ${BUILD_DIR}"
    rm -rf "${BUILD_DIR}"
fi

echo "==> Configuring (client: ${BUILD_CLIENT}, server: ${BUILD_SERVER}, pulse: ${WITH_PULSE}, pipewire: ${WITH_PIPEWIRE})"
cmake -S "${SCRIPT_DIR}" -B "${BUILD_DIR}" \
    -DCMAKE_BUILD_TYPE=${BUILD_TYPE} \
    -DBUILD_CLIENT=${BUILD_CLIENT} \
    -DBUILD_SERVER=${BUILD_SERVER} \
    -DBUILD_WITH_PULSE=${WITH_PULSE} \
    -DBUILD_WITH_PIPEWIRE=${WITH_PIPEWIRE}

echo "==> Building with ${JOBS} job(s)"
cmake --build "${BUILD_DIR}" -j "${JOBS}"

if [[ ${DO_INSTALL} -eq 1 ]]; then
    echo "==> Installing"
    ${SUDO} cmake --install "${BUILD_DIR}"
fi

echo
echo "==> Done"
for binary in snapserver snapclient; do
    if [[ -x "${SCRIPT_DIR}/bin/${binary}" ]]; then
        echo "    ${SCRIPT_DIR}/bin/${binary} ($("${SCRIPT_DIR}/bin/${binary}" --version | head -1))"
    fi
done
