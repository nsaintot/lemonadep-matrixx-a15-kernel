#!/usr/bin/env bash
# =============================================================================
# setup_susfs.sh — Integrate SukiSU-Ultra (KernelSU fork with built-in SusFS)
#
# SukiSU-Ultra ships as a self-contained kernel driver module.
# Integration is done via the project's own setup.sh which:
#   1. Clones the repo into <kernel>/drivers/kernelsu/
#   2. Adds  obj-$(CONFIG_KSU) += kernelsu/  to drivers/Makefile
#   3. Sources drivers/kernelsu/Kconfig       in drivers/Kconfig
#
# We use the `susfs-main` variant → includes built-in SusFS support.
# For our non-GKI 5.4 QGKI kernel we select CONFIG_KSU_MANUAL_HOOK
# (no kprobes required, best performance on non-GKI builds).
#
# Repo: https://github.com/SukiSU-Ultra/SukiSU-Ultra
# =============================================================================
set -euo pipefail

KERNEL_DIR="${KERNEL_DIR:-/kernel}"
SUKISU_SETUP_URL="https://raw.githubusercontent.com/SukiSU-Ultra/SukiSU-Ultra/main/kernel/setup.sh"

# Any git ref (branch, tag, or commit SHA) from the SukiSU-Ultra repo:
#
#   (no arg / "main")   HEAD of main — stable KSU, no SusFS
#   builtin             non-GKI / built-in module convenience branch, no SusFS
#   susfs_features      SusFS built-in (use this for SusFS support)  ← default
#   dev                 development HEAD — unstable
#   <tag>               e.g. "v1.0.0" — specific release
#   <commit SHA>        exact commit
#
# For non-GKI SusFS builds (our case), CONFIG_KSU_MANUAL_HOOK is set in
# build_kernel.sh regardless of which branch is used here.
SUKISU_VARIANT="${SUKISU_VARIANT:-v4.1.2}"

DRIVER_DST="${KERNEL_DIR}/drivers/kernelsu"

echo "[SukiSU] Integrating SukiSU-Ultra (ref: ${SUKISU_VARIANT}) into ${KERNEL_DIR}"

# ── 1. Run SukiSU-Ultra's own setup.sh from inside the kernel tree ───────────
# setup.sh expects to be run with CWD = kernel root
cd "${KERNEL_DIR}"

if [[ -d "${DRIVER_DST}" ]]; then
    echo "[SukiSU] drivers/kernelsu/ already exists — skipping clone"
    echo "         (delete it and re-run to force a fresh setup)"
else
    echo "[SukiSU] Running upstream setup.sh..."
    # The script reads the variant as its first positional argument
    curl -LSs "${SUKISU_SETUP_URL}" | bash -s "${SUKISU_VARIANT}"
fi

# ── 2. Verify the integration points were added ───────────────────────────────
echo ""
echo "[SukiSU] Verifying driver integration..."

DRV_MAKEFILE="${KERNEL_DIR}/drivers/Makefile"
DRV_KCONFIG="${KERNEL_DIR}/drivers/Kconfig"

if ! grep -q "kernelsu" "${DRV_MAKEFILE}"; then
    echo "[SukiSU] WARNING: drivers/Makefile missing kernelsu entry — adding manually"
    echo 'obj-$(CONFIG_KSU) += kernelsu/' >> "${DRV_MAKEFILE}"
fi

if ! grep -q "kernelsu/Kconfig" "${DRV_KCONFIG}"; then
    echo "[SukiSU] WARNING: drivers/Kconfig missing kernelsu source — adding manually"
    # Insert before the last 'endmenu' in drivers/Kconfig
    sed -i '/^endmenu$/i source "drivers/kernelsu/Kconfig"' "${DRV_KCONFIG}"
fi

# ── 3. Report Kconfig options that will be enabled later ──────────────────────
echo ""
echo "[SukiSU] Integration complete."
echo "         The following Kconfig options will be set during defconfig merge:"
echo "           CONFIG_KSU=y               — enable SukiSU-Ultra"
echo "           CONFIG_KSU_MANUAL_HOOK=y   — non-GKI hook (no kprobes needed)"
echo "           CONFIG_KPM=y               — Kernel Patch Manager (optional)"
echo "           (SusFS options are built into the susfs-main variant)"
