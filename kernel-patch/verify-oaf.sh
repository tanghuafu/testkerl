#!/usr/bin/env bash
#==========================================================================
# 编译内核前的一次性自检：确认「这次选的源码 + 版本」一定能打上 OAF 补丁。
#
#   为什么要它：上游 ophub/amlogic-s9xxx-armbian 的 armbian_compile_kernel.sh 里，
#   补丁目录是按「源码目录名-分支名」定位的（第 307-309 / 1532 行）：
#       kernel_source = owner/repo       → 目录名 repo-branch（默认分支 main）
#       kernel_source = owner            → 目录名 linux-<主版线>.y
#   补丁打不上时脚本只 echo 一句 WARNING 就继续编，所以会出现
#   「内核编出来了、但里面没有 OAF」的情况，日志里还看不出问题。
#
#   本脚本做三件事，任一不满足就 exit 1（让 workflow 在 30 秒内红掉，而不是编一小时才发现）：
#     1) 源码主版线 与 kernel_version 必须一致。
#        armbian_compile_kernel.sh 的版本号是拼出来的：主版线取自 kernel_version，
#        小版本号取自源码仓库的 Makefile。所以「6.1.y 源码 + 6.12.y」会打出
#        名为 6.12.174、内容却是 6.1.174 的坏包。
#     2) 该次编译会使用的补丁目录必须存在。
#     3) 该目录里必须有 oaf 补丁（REQUIRE_OAF=0 可跳过这一条）。
#
#   用法:
#     bash kernel-patch/verify-oaf.sh <kernel_source> <kernel_version> [补丁根目录]
#   例:
#     bash kernel-patch/verify-oaf.sh ophub/linux-6.1.y-rockchip 6.1.y
#     bash kernel-patch/verify-oaf.sh ophub 6.18.y kernel-patch-merged/beta
#==========================================================================
set -uo pipefail

SRC="${1:?用法: verify-oaf.sh <kernel_source> <kernel_version> [patch_root]}"
VER="${2:?用法: verify-oaf.sh <kernel_source> <kernel_version> [patch_root]}"
PATCH_ROOT="${3:-kernel-patch-merged/beta}"
REQUIRE_OAF="${REQUIRE_OAF:-1}"

log()  { echo "[oaf-check] $*"; }
die()  { echo "::error::$*"; exit 1; }
warn() { echo "::warning::$*"; }

# ---------------------------------------------------------------- 1. 拆源码参数
SRC="${SRC//https:\/\/github.com\//}"
OWNER="${SRC%@*}"
BRANCH=""
[[ "${SRC}" == *"@"* ]] && BRANCH="${SRC##*@}"
OWNER="${OWNER%%/*}"
REPO=""
[[ "${OWNER}" != "${SRC%@*}" || "${SRC%@*}" == *"/"* ]] && REPO="$(echo "${SRC%@*}" | awk -F'/' '{print $2}')"
[[ -n "${BRANCH}" ]] || BRANCH="main"

# kernel_version 归一化为主版线，如 6.12.y / 6.12 → 6.12
SERIES="${VER%.y}"
SERIES="${SERIES%.x}"        # 6.12.y / 6.12 / 6.12.x 都归到 6.12

log "源码: owner=[${OWNER}] repo=[${REPO:-（仅 owner 形式）}] branch=[${BRANCH}]"
log "kernel_version: [${VER}] → 主版线 [${SERIES}]"

# ---------------------------------------------------------------- 2. 主版线一致性
if [[ -n "${REPO}" && "${REPO}" =~ linux-([0-9]+\.[0-9]+)\.y ]]; then
    SRC_SERIES="${BASH_REMATCH[1]}"
    if [[ "${SRC_SERIES}" != "${SERIES}" ]]; then
        die "源码与版本不匹配：kernel_source=[${OWNER}/${REPO}] 是 ${SRC_SERIES}.y 的源码，但 kernel_version=[${VER}]。
  armbian_compile_kernel.sh 会拿「${SERIES}」当主版线、拿源码 Makefile 里的小版本号拼出
  ${SERIES}.<源码小版本>，产物名与真实内核不一致（例如 6.1 源码 + 6.12.y → 打出 6.12.174 却装着 6.1.174 的内核）。
  正确配对：源码 ${SRC_SERIES}.y ↔ kernel_version ${SRC_SERIES}.y
  可用的同类源码：${OWNER}/linux-${SERIES}.y-rockchip（若存在），或 unifreq/linux-${SERIES}.y-rockchip。"
    fi
    log "✔ 源码主版线与 kernel_version 一致（${SERIES}.y）"
else
    log "（源码名里没有 linux-<X>.y，跳过主版线一致性检查，按 kernel_version 走）"
fi

# ---------------------------------------------------------------- 3. 定位补丁目录
if [[ -n "${REPO}" ]]; then
    PATCH_DIR="${PATCH_ROOT}/${REPO}-${BRANCH}"
else
    PATCH_DIR="${PATCH_ROOT}/linux-${SERIES}.y"
fi
log "本次编译会使用的补丁目录: [${PATCH_DIR}]"

if [[ ! -d "${PATCH_DIR}" ]]; then
    die "补丁目录不存在: [${PATCH_DIR}]（按上游规则由 kernel_source 决定，不会自动回退）。
  当前 ${PATCH_ROOT} 下现有目录：
$(ls -1 "${PATCH_ROOT}" 2>/dev/null | sed 's/^/    /')
  改法：kernel_source 换成能对上已有目录的那一个，或按目录名新建补丁目录。"
fi

# ---------------------------------------------------------------- 4. oaf 补丁必须存在
if [[ "${REQUIRE_OAF}" =~ ^(1|true|yes)$ ]]; then
    mapfile -t oaf < <(find "${PATCH_DIR}" -maxdepth 1 -type f -iname '*oaf*.patch' | sort)
    if [[ "${#oaf[@]}" -eq 0 ]]; then
        die "补丁目录 [${PATCH_DIR}] 里没有 oaf 补丁，这次编出来的内核不会有 OAF。
  该目录现有文件：
$(ls -1 "${PATCH_DIR}" 2>/dev/null | sed 's/^/    /')
  改法：把对应系列的 oaf 补丁放进 kernel-patch/beta/${PATCH_DIR##*/}/，例如
       kernel-patch/beta/${PATCH_DIR##*/}/oaf-7.0.2-${SERIES}.y.patch
  或把 kernel_source / kernel_version 换到已有 oaf 补丁的系列
  （现有 oaf 系列：$(cd "${PATCH_ROOT}" && ls -d *oaf* 2>/dev/null | xargs -r -n1 basename | tr '\n' ' '； find . -iname '*oaf*.patch' | sed 's|./|  |' | head -10)）。"
    fi
    log "✔ 会打上 oaf 补丁: $(for f in "${oaf[@]}"; do basename "${f}"; done | tr '\n' ' ')"
else
    warn "REQUIRE_OAF=0，不检查 oaf 补丁"
fi

log "自检通过：这次编译会使用 [${PATCH_DIR}] 且包含 oaf 补丁"
