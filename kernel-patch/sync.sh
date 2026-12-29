#!/usr/bin/env bash
#==========================================================================
# Sync kernel patches and kernel configs from the upstream ophub/kernel repo.
# Nothing from upstream is stored in this repository: it is fetched fresh on
# every build, so upstream changes are picked up automatically.
#
# Usage:  bash kernel-patch/sync.sh [beta|stable]
#
# Inputs (this repository, only your own files):
#   kernel-patch/<tag>/**          your custom patches (*.patch), e.g. oaf-*.patch
#   kernel-config-custom/**        optional override of upstream kernel configs
#
# Outputs (generated at build time, git ignored):
#   kernel-patch-merged/<tag>/     handed to the `kernel_patch` input
#   kernel-config/                 handed to the `kernel_config` input
#
# Merge rule:
#   1. every patch of upstream kernel-patch/<tag>/ is copied (all kernel
#      series at once: common-kernel-patches, linux-5.15.y, linux-6.1.y, ...)
#   2. your own patches are copied on top; if a file name already exists
#      upstream, the upstream one is kept and a warning is printed
#==========================================================================
set -euo pipefail

TAG="${1:-beta}"
SYNC_KERNEL_CONFIG="${SYNC_KERNEL_CONFIG:-true}"

UPSTREAM_OWNER="${UPSTREAM_OWNER:-ophub}"
UPSTREAM_REPO="${UPSTREAM_REPO:-kernel}"
UPSTREAM_BRANCH="${UPSTREAM_BRANCH:-main}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

TMP_BASE="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
UPSTREAM_DIR="${TMP_BASE}/upstream-${UPSTREAM_REPO}"
CUSTOM_PATCH_DIR="${ROOT}/kernel-patch/${TAG}"
MERGED_PATCH_DIR="${ROOT}/kernel-patch-merged/${TAG}"

#--------------------------------------------------------------------------
# 1. Fetch upstream (sparse: only kernel-patch and kernel-config)
#--------------------------------------------------------------------------
echo "::group::Fetch kernel patches/configs from https://github.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO} (${UPSTREAM_BRANCH})"
rm -rf "${UPSTREAM_DIR}"
for i in 1 2 3 4 5; do
  if git clone -q --depth 1 --filter=blob:none --sparse \
      --branch "${UPSTREAM_BRANCH}" \
      "https://github.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO}.git" "${UPSTREAM_DIR}"; then
    break
  fi
  echo "clone failed (${i}/5), retry in 15s ..."
  rm -rf "${UPSTREAM_DIR}"
  sleep 15
done
[[ -d "${UPSTREAM_DIR}/.git" ]] || { echo "::error::failed to clone upstream kernel repo"; exit 1; }
git -C "${UPSTREAM_DIR}" sparse-checkout set kernel-patch kernel-config >/dev/null
echo "upstream commit: $(git -C "${UPSTREAM_DIR}" rev-parse --short HEAD)"
echo "::endgroup::"

#--------------------------------------------------------------------------
# 2. Kernel patches: upstream first, then your own
#--------------------------------------------------------------------------
rm -rf "${MERGED_PATCH_DIR}"
mkdir -p "${MERGED_PATCH_DIR}"

if [[ -d "${UPSTREAM_DIR}/kernel-patch/${TAG}" ]]; then
  rsync -a --exclude 'deprecated-patches' --exclude 'README.md' \
    "${UPSTREAM_DIR}/kernel-patch/${TAG}/" "${MERGED_PATCH_DIR}/"
else
  echo "WARNING: upstream has no kernel-patch/${TAG}, only local patches will be used."
fi

if [[ -d "${CUSTOM_PATCH_DIR}" ]]; then
  while IFS= read -r -d '' f; do
    rel="${f#${CUSTOM_PATCH_DIR}/}"
    if [[ -e "${MERGED_PATCH_DIR}/${rel}" ]]; then
      echo "WARNING: [ ${rel} ] also exists upstream, the upstream one is used and yours is skipped."
      continue
    fi
    mkdir -p "$(dirname "${MERGED_PATCH_DIR}/${rel}")"
    cp -a "${f}" "${MERGED_PATCH_DIR}/${rel}"
  done < <(find "${CUSTOM_PATCH_DIR}" -type f -name '*.patch' -print0)
else
  echo "INFO: no local patches in kernel-patch/${TAG}."
fi

echo "::group::Kernel patch list ( kernel-patch-merged/${TAG} )"
( cd "${MERGED_PATCH_DIR}" && find . -mindepth 2 -name '*.patch' | sort | sed 's/^/  /' )
echo "::endgroup::"

#--------------------------------------------------------------------------
# 3. Kernel .config templates: upstream, then optional local overrides
#--------------------------------------------------------------------------
if [[ "${SYNC_KERNEL_CONFIG}" =~ ^(true|yes|1)$ ]]; then
  if [[ -d "${UPSTREAM_DIR}/kernel-config" ]]; then
    mkdir -p "${ROOT}/kernel-config"
    rsync -a --delete "${UPSTREAM_DIR}/kernel-config/" "${ROOT}/kernel-config/"
    if [[ -d "${ROOT}/kernel-config-custom" ]]; then
      rsync -a "${ROOT}/kernel-config-custom/" "${ROOT}/kernel-config/"
    fi
    echo "::group::Kernel config list ( kernel-config )"
    find "${ROOT}/kernel-config" -name 'config-*' | sed "s#^${ROOT}/#  #" | sort
    echo "::endgroup::"
  else
    echo "WARNING: upstream has no kernel-config, the action default template will be used."
  fi
fi
