#!/usr/bin/env bash
# =============================================================================
# build.sh — Top-level orchestrator
#
# Builds the Docker image (if needed) and runs the kernel build inside it.
# After the build, optionally repacks boot.img with the new kernel.
#
# Usage:
#   ./build.sh [options]
#
# Options:
#   --susfs              Enable SukiSU-Ultra (KernelSU fork with built-in SusFS, non-GKI)
#   --no-wireguard       Skip WireGuard integration
#   --boot    <file>     Original boot.img to repack after build
#   --vendor-boot <file> Original vendor_boot.img (optional, for DTB updates)
#   --jobs    <n>        Parallel jobs (default: all cores)
#   --no-docker          Run build_kernel.sh directly (if you have the toolchain)
#   --rebuild-image      Force rebuild the Docker image
#   -h / --help          Show this help
#
# Example (build only):
#   ./build.sh --susfs
#
# Example (build + repack):
#   ./build.sh --boot /path/to/boot.img --vendor-boot /path/to/vendor_boot.img
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KERNEL_DIR="${SCRIPT_DIR}/android_kernel_oneplus_sm8350"
OUT_DIR="${SCRIPT_DIR}/out"
SCRIPTS_DIR="${SCRIPT_DIR}/scripts"

ENABLE_SUSFS=0
ENABLE_WIREGUARD=1
BOOT_IMG=""
VENDOR_BOOT_IMG=""
JOBS="$(nproc)"
USE_DOCKER=1
REBUILD_IMAGE=0
DOCKER_IMAGE="android-kernel-builder:lahaina-5.4"

# ── Parse arguments ───────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
    case "$1" in
        --susfs)          ENABLE_SUSFS=1;                      shift ;;
        --no-wireguard)   ENABLE_WIREGUARD=0;                  shift ;;
        --boot)           BOOT_IMG="$(realpath "$2")";         shift 2 ;;
        --vendor-boot)    VENDOR_BOOT_IMG="$(realpath "$2")";  shift 2 ;;
        --jobs)           JOBS="$2";                           shift 2 ;;
        --no-docker)      USE_DOCKER=0;                        shift ;;
        --rebuild-image)  REBUILD_IMAGE=1;                     shift ;;
        -h|--help)
            sed -n '/^# Usage:/,/^# ====/p' "$0" | head -n -1 | sed 's/^# \{0,3\}//'
            exit 0
            ;;
        *) echo "Unknown option: $1  (use --help for usage)"; exit 1 ;;
    esac
done

# ── Re-clone missing repos ────────────────────────────────────────────────────
declare -A REPOS=(
    ["android_kernel_oneplus_sm8350"]="https://github.com/Matrixx-Devices/android_kernel_oneplus_sm8350.git"
    ["device_oneplus_lemonadep"]="https://github.com/Matrixx-Devices/device_oneplus_lemonadep.git"
    ["device_oneplus_sm8350-common"]="https://github.com/Matrixx-Devices/device_oneplus_sm8350-common.git"
)
REPO_BRANCH="15.0"

for repo_dir in "${!REPOS[@]}"; do
    repo_path="${SCRIPT_DIR}/${repo_dir}"
    if [[ ! -d "${repo_path}" ]]; then
        echo ">>> Repo missing: ${repo_dir} — cloning from ${REPOS[$repo_dir]}..."
        git clone --branch "${REPO_BRANCH}" --depth=1 --single-branch "${REPOS[$repo_dir]}" "${repo_path}"
    fi
done

# ── Validate kernel source ────────────────────────────────────────────────────
if [[ ! -d "${KERNEL_DIR}" ]]; then
    echo "ERROR: Kernel source not found at ${KERNEL_DIR}"
    echo "       Expected: android_kernel_oneplus_sm8350/"
    exit 1
fi

mkdir -p "${OUT_DIR}"

echo "============================================================"
echo " OnePlus SM8350 (Lahaina) kernel build"
echo "  WireGuard : $([ "${ENABLE_WIREGUARD}" = 1 ] && echo enabled || echo disabled)"
echo "  SukiSU    : $([ "${ENABLE_SUSFS}" = 1 ] && echo enabled "(KSU + SusFS, manual-hook)" || echo disabled)"
echo "  Jobs      : ${JOBS}"
echo "  Docker    : $([ "${USE_DOCKER}" = 1 ] && echo yes || echo no)"
echo "============================================================"
echo ""

# ─────────────────────────────────────────────────────────────────────────────
if [[ "${USE_DOCKER}" == "1" ]]; then

    # ── Build Docker image ────────────────────────────────────────────────────
    IMAGE_EXISTS=$(docker images -q "${DOCKER_IMAGE}" 2>/dev/null || true)
    if [[ -z "${IMAGE_EXISTS}" ]] || [[ "${REBUILD_IMAGE}" == "1" ]]; then
        echo ">>> Building Docker image: ${DOCKER_IMAGE}"
        docker build -t "${DOCKER_IMAGE}" "${SCRIPT_DIR}"
    else
        echo ">>> Docker image already exists: ${DOCKER_IMAGE}"
        echo "    (use --rebuild-image to force rebuild)"
    fi

    # ── Run kernel build inside Docker ────────────────────────────────────────
    echo ""
    echo ">>> Starting Docker build container..."
    docker run --rm \
        --ulimit nofile=1048576:1048576 \
        -v "${KERNEL_DIR}:/kernel" \
        -v "${OUT_DIR}:/out" \
        -v "${SCRIPTS_DIR}:/scripts" \
        -e KERNEL_DIR=/kernel \
        -e OUT_DIR=/out \
        -e ENABLE_SUSFS="${ENABLE_SUSFS}" \
        -e ENABLE_WIREGUARD="${ENABLE_WIREGUARD}" \
        -e JOBS="${JOBS}" \
        "${DOCKER_IMAGE}" \
        bash /scripts/build_kernel.sh

else
    # ── Local build (no Docker) ───────────────────────────────────────────────
    echo ">>> Running local build (no Docker)"
    echo "    Make sure clang-12, lld-12, llvm-12, and aarch64-linux-gnu-gcc are in PATH"

    KERNEL_DIR="${KERNEL_DIR}" \
    OUT_DIR="${OUT_DIR}" \
    ENABLE_SUSFS="${ENABLE_SUSFS}" \
    ENABLE_WIREGUARD="${ENABLE_WIREGUARD}" \
    JOBS="${JOBS}" \
        bash "${SCRIPTS_DIR}/build_kernel.sh"
fi

# ─────────────────────────────────────────────────────────────────────────────
# Repack boot images if requested
# ─────────────────────────────────────────────────────────────────────────────
ARTIFACTS="${OUT_DIR}/artifacts"
KERNEL_IMG="${ARTIFACTS}/Image.gz"

if [[ ! -f "${KERNEL_IMG}" ]]; then
    echo ""
    echo "WARNING: Build output Image.gz not found at ${KERNEL_IMG}"
    echo "         Check ${OUT_DIR}/build.log for errors"
    exit 1
fi

echo ""
echo ">>> Build artifacts:"
ls -lh "${ARTIFACTS}/"

if [[ -n "${BOOT_IMG}" ]]; then
    echo ""
    echo ">>> Repacking boot images..."

    REPACK_ARGS=(
        --boot   "${BOOT_IMG}"
        --kernel "${KERNEL_IMG}"
        --out    "${OUT_DIR}/repacked"
    )
    [[ -n "${VENDOR_BOOT_IMG}" ]] && REPACK_ARGS+=(--vendor-boot "${VENDOR_BOOT_IMG}")
    [[ -d "${ARTIFACTS}/dtbs" ]] && REPACK_ARGS+=(--dtb-dir "${ARTIFACTS}/dtbs")

    # Run repack inside Docker if that's where magiskboot is
    if [[ "${USE_DOCKER}" == "1" ]]; then
        mkdir -p "${OUT_DIR}/repacked"
        docker run --rm \
            --ulimit nofile=1048576:1048576 \
            -v "${OUT_DIR}:/out" \
            -v "$(dirname "${BOOT_IMG}"):/images:ro" \
            -v "${SCRIPTS_DIR}:/scripts" \
            "${DOCKER_IMAGE}" \
            bash /scripts/repack_boot.sh \
                --boot   "/images/$(basename "${BOOT_IMG}")" \
                --kernel "/out/artifacts/Image.gz" \
                --out    "/out/repacked" \
                $([ -n "${VENDOR_BOOT_IMG}" ] && echo "--vendor-boot /images/$(basename "${VENDOR_BOOT_IMG}")") \
                $([ -d "${ARTIFACTS}/dtbs" ] && echo "--dtb-dir /out/artifacts/dtbs")
    else
        bash "${SCRIPTS_DIR}/repack_boot.sh" "${REPACK_ARGS[@]}"
    fi
fi

echo ""
echo "============================================================"
echo " All done!"
echo ""
echo " Kernel image : ${KERNEL_IMG}"
if [[ -f "${OUT_DIR}/repacked/boot.img" ]]; then
    echo " New boot.img : ${OUT_DIR}/repacked/boot.img"
fi
if [[ -f "${OUT_DIR}/repacked/vendor_boot.img" ]]; then
    echo " New vendor   : ${OUT_DIR}/repacked/vendor_boot.img"
fi
echo "============================================================"
