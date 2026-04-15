#!/usr/bin/env bash
# =============================================================================
# build_kernel.sh — Inner build script (runs INSIDE the Docker container)
#
# Environment variables (set by the outer build.sh or Docker -e flags):
#   KERNEL_DIR   path to kernel source      (default: /kernel)
#   OUT_DIR      build output dir           (default: /out)
#   ENABLE_SUSFS 1 to apply SusFS patches   (default: 0)
#   JOBS         parallel jobs              (default: nproc)
# =============================================================================
set -euo pipefail

# Raise the open-file limit — kernel builds open thousands of files in parallel.
# macOS default (256) and Docker-on-Mac default are both far too low.
ulimit -n 1048576 2>/dev/null || ulimit -n "$(ulimit -Hn)" 2>/dev/null || true

KERNEL_DIR="${KERNEL_DIR:-/kernel}"
OUT_DIR="${OUT_DIR:-/out}"
ENABLE_SUSFS="${ENABLE_SUSFS:-0}"
JOBS="${JOBS:-$(nproc)}"
DEFCONFIG="vendor/lahaina-qgki_defconfig"

# LLVM toolchain flags (mirrors build.config.common LLVM=1)
TOOL_ARGS=(
    ARCH=arm64
    CROSS_COMPILE=aarch64-linux-gnu-
    CLANG_TRIPLE=aarch64-linux-gnu-
    CC=clang
    LD=ld.lld
    AR=llvm-ar
    NM=llvm-nm
    OBJCOPY=llvm-objcopy
    OBJDUMP=llvm-objdump
    STRIP=llvm-strip
    HOSTCC=clang
    HOSTCXX=clang++
    HOSTAR=llvm-ar
    HOSTLD=ld.lld
)

MAKE="make -j${JOBS} O=${OUT_DIR} ${TOOL_ARGS[*]}"

# ─────────────────────────────────────────────────────────────────────────────
echo "============================================================"
echo " Kernel build configuration"
echo "  KERNEL_DIR   = ${KERNEL_DIR}"
echo "  OUT_DIR      = ${OUT_DIR}"
echo "  ENABLE_SUSFS = ${ENABLE_SUSFS}"
echo "  JOBS         = ${JOBS}"
echo "  Clang        = $(clang --version | head -1)"
echo "============================================================"

mkdir -p "${OUT_DIR}"
cd "${KERNEL_DIR}"

# ── Step 1: WireGuard integration ────────────────────────────────────────────
ENABLE_WIREGUARD="${ENABLE_WIREGUARD:-1}"
echo ""
if [[ "${ENABLE_WIREGUARD}" == "1" ]]; then
    echo ">>> [1/5] Setting up WireGuard..."
    KERNEL_DIR="${KERNEL_DIR}" bash /scripts/setup_wireguard.sh
else
    echo ">>> [1/5] WireGuard disabled — skipping"
fi

# ── Step 2: SukiSU-Ultra integration (KSU + built-in SusFS, optional) ─────────
if [[ "${ENABLE_SUSFS}" == "1" ]]; then
    echo ""
    echo ">>> [2/5] Integrating SukiSU-Ultra (KSU + SusFS)..."
    KERNEL_DIR="${KERNEL_DIR}" bash /scripts/setup_susfs.sh
else
    echo ""
    echo ">>> [2/5] SukiSU-Ultra disabled — skipping"
fi

# ── Step 3: Generate .config from defconfig ───────────────────────────────────
echo ""
echo ">>> [3/5] Generating .config from ${DEFCONFIG}..."
${MAKE} "${DEFCONFIG}"

# ── Step 4: Enable WireGuard (and optionally SusFS) in .config ───────────────
echo ""
echo ">>> [4/5] Patching .config..."

CONFIG="${OUT_DIR}/.config"
KCONFIG_SCRIPT="${KERNEL_DIR}/scripts/config"

# WireGuard
if [[ "${ENABLE_WIREGUARD}" == "1" ]]; then
    "${KCONFIG_SCRIPT}" --file "${CONFIG}" \
        -e CONFIG_WIREGUARD \
        -d CONFIG_WIREGUARD_DEBUG
    "${KCONFIG_SCRIPT}" --file "${CONFIG}" \
        -e CONFIG_NET_UDP_TUNNEL \
        -e CONFIG_DST_CACHE \
        -e CONFIG_CRYPTO
fi

# SukiSU-Ultra (KSU + built-in SusFS via susfs-main variant)
if [[ "${ENABLE_SUSFS}" == "1" ]]; then
    # Core KSU — required
    "${KCONFIG_SCRIPT}" --file "${CONFIG}" \
        -e CONFIG_KSU

    # Non-GKI manual hook: no kprobes dependency, best for 5.4 QGKI kernels.
    # This uses function pointer patching instead of kprobes.
    "${KCONFIG_SCRIPT}" --file "${CONFIG}" \
        -e CONFIG_KSU_MANUAL_HOOK

    # KPM — Kernel Patch Manager (64-bit, requires KALLSYMS which is already set)
    "${KCONFIG_SCRIPT}" --file "${CONFIG}" \
        -e CONFIG_KPM 2>/dev/null || \
        echo "[WARN] CONFIG_KPM not available — skipping (non-critical)"

    # Disable debug in production builds
    "${KCONFIG_SCRIPT}" --file "${CONFIG}" \
        -d CONFIG_KSU_DEBUG 2>/dev/null || true

    # SusFS feature flags — present in the susfs-main variant's Kconfig.
    # These are best-effort: if the variant doesn't expose them as separate
    # options they'll just be silently ignored.
    for opt in \
        CONFIG_KSU_SUSFS \
        CONFIG_KSU_SUSFS_SUS_PATH \
        CONFIG_KSU_SUSFS_SUS_MOUNT \
        CONFIG_KSU_SUSFS_SUS_KSTAT \
        CONFIG_KSU_SUSFS_SUS_OVERLAYFS \
        CONFIG_KSU_SUSFS_TRY_UMOUNT \
        CONFIG_KSU_SUSFS_SPOOF_UNAME \
        CONFIG_KSU_SUSFS_ENABLE_LOG
    do
        "${KCONFIG_SCRIPT}" --file "${CONFIG}" -e "${opt}" 2>/dev/null || true
    done
fi

# Disable configs whose source files were stripped by the OEM.
# CONFIG_NETFILTER_XT_TARGET_DSCP + CONFIG_NETFILTER_XT_MATCH_DSCP are
# enabled in lahaina-qgki_defconfig but xt_DSCP.c / xt_dscp.c are absent
# from net/netfilter/ → "No rule to make target xt_DSCP.o" at build time.
"${KCONFIG_SCRIPT}" --file "${CONFIG}" \
    -d CONFIG_NETFILTER_XT_TARGET_DSCP \
    -d CONFIG_NETFILTER_XT_MATCH_DSCP

# Resolve any new dependencies introduced above
${MAKE} olddefconfig
echo ">>> .config finalized"

# ── Step 5: Build ─────────────────────────────────────────────────────────────
echo ""
echo ">>> [5/5] Building kernel (${JOBS} jobs)..."
echo "    This will take a while..."

# Build Image.gz (compressed kernel), DTBs, and modules
${MAKE} Image.gz dtbs modules 2>&1 | tee "${OUT_DIR}/build.log"

# ── Collect outputs ───────────────────────────────────────────────────────────
echo ""
echo ">>> Collecting build artifacts..."

ARTIFACTS_DIR="${OUT_DIR}/artifacts"
mkdir -p "${ARTIFACTS_DIR}"

# Kernel images
cp -v "${OUT_DIR}/arch/arm64/boot/Image"    "${ARTIFACTS_DIR}/" 2>/dev/null || true
cp -v "${OUT_DIR}/arch/arm64/boot/Image.gz" "${ARTIFACTS_DIR}/"

# DTBs — lahaina builds under arch/arm64/boot/dts/vendor/oplus/*/
# (not /qcom/ — use find to collect from all subdirs)
DTB_SRC_ROOT="${OUT_DIR}/arch/arm64/boot/dts/vendor"
if [[ -d "${DTB_SRC_ROOT}" ]]; then
    mkdir -p "${ARTIFACTS_DIR}/dtbs"
    find "${DTB_SRC_ROOT}" -name "*.dtb"  -exec cp -v {} "${ARTIFACTS_DIR}/dtbs/" \;
    find "${DTB_SRC_ROOT}" -name "*.dtbo" -exec cp -v {} "${ARTIFACTS_DIR}/dtbs/" \;
fi

# Modules
if [[ -f "${OUT_DIR}/Module.symvers" ]]; then
    cp -v "${OUT_DIR}/Module.symvers" "${ARTIFACTS_DIR}/"
fi
find "${OUT_DIR}" -name "*.ko" -exec cp -v {} "${ARTIFACTS_DIR}/" \; 2>/dev/null || true

# wireguard.ko specifically
WG_KO=$(find "${OUT_DIR}" -name "wireguard.ko" 2>/dev/null | head -1)
if [[ -n "${WG_KO}" ]]; then
    echo ">>> WireGuard module built: ${WG_KO}"
    cp -v "${WG_KO}" "${ARTIFACTS_DIR}/wireguard.ko"
fi

echo ""
echo "============================================================"
echo " Build complete!"
echo " Artifacts in: ${ARTIFACTS_DIR}"
ls -lh "${ARTIFACTS_DIR}/"
echo "============================================================"
echo ""
echo "Next step: run scripts/repack_boot.sh to repack boot.img"
