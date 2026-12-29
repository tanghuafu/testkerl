# kernel — 只放自己的补丁，上游补丁构建时直连拉取

基于 [ophub/kernel](https://github.com/ophub/kernel) 的云编译流程，但**仓库里不存任何上游补丁/配置副本**：
每次构建先 `kernel-patch/sync.sh` 从 `ophub/kernel@main` 现场稀疏克隆 `kernel-patch/` 和 `kernel-config/`，
再把本仓库自己的补丁盖上去，然后交给 `ophub/amlogic-s9xxx-armbian` 编译内核。

好处：上游改补丁、加新内核版本，你这边不用 Sync fork，也不用改代码，构建自动跟上。

## 目录

```
.github/workflows/
  compile-mainline-beta-kernel.yml       主线 beta 内核，kernel_version 可选 all（矩阵并行）
  compile-mainline-stable-kernel-oaf.yml 主线 stable 内核 + 自己的补丁（默认带 oaf）
  compile-rockchip-rk35xx-kernel.yml     rk3528/rk3566/rk3568 专用内核
  compile-rockchip-rk3588-kernel.yml     rk3588 专用内核
  compile-oaf-module.yml                 只编 oaf.ko（从已发布内核的 header 编译，1~2 分钟/版本）
  delete-older-releases-workflows.yml    清 Release / Actions 历史
kernel-patch/
  sync.sh                                构建时同步上游补丁与 config
  beta/                                  ★ 只放你自己的补丁（现在就是 5 个 oaf-*.patch）
    common-kernel-patches/                （可选）全内核通用的自有补丁
    linux-6.6.y/                          与内核源码仓库同名：只对 6.6.y 生效
    linux-6.12.y/
    linux-6.18.y/
    linux-6.1.y-rockchip-main/            对 ophub/linux-6.1.y-rockchip@main 生效
    linux-6.12.y-rockchip-main/
kernel-config-custom/                    （可选）想改上游 .config 时放这里，覆盖上游同名文件
```

补丁目录名规则（官方脚本就是这样匹配的，不能随便起名）：

| kernel_source 参数 | 生效的补丁目录 |
| --- | --- |
| `ophub` / `unifreq`（主系列） | `linux-<x.y>.y`，如 `linux-6.6.y` |
| `ophub/linux-6.6.y-rockchip@main` | `linux-6.6.y-rockchip-main` |
| 全部内核共用 | `common-kernel-patches` |

## 同步脚本做了什么

```
kernel-patch/sync.sh beta
  ├─ git clone --depth 1 --filter=blob:none --sparse ophub/kernel   # 只取 kernel-patch、kernel-config
  ├─ kernel-patch-merged/beta/  ← 上游全部内核目录的补丁（common、5.15、6.1、6.6… 一次全拉）
  │                              + 本仓库 kernel-patch/beta/ 里你自己的补丁
  └─ kernel-config/             ← 上游 kernel-config（--delete 全量覆盖），再叠加 kernel-config-custom/
```

- 上游同名补丁**永远以上游为准**，你自己的补丁只在上游没有该文件名时才生效（重名会打 WARNING 并跳过）。
  这样就算以后误把上游补丁拷回仓库，也不会用到过期版本。
- `deprecated-patches` 自动排除（官方脚本本来也会跳过）。
- `kernel-patch-merged/` 和 `kernel-config/` 是构建产物，已写进 `.gitignore`，不要提交。

## 上传到新仓库

```bash
cd new-kernel-repo
git init -b main
git add -A
git commit -m "kernel build: patches and configs synced from ophub/kernel upstream"
git remote add origin git@github.com:<你的账号>/<仓库名>.git
git push -u origin main
```

推上去之后：

1. 仓库 Settings → Actions → General，确认 Workflow permissions 是 **Read and write**（上传 Release 需要）。
2. Actions 页面手动跑 `Compile mainline stable kernel oaf`，`kernel_patch` 保持默认 `kernel-patch-merged/beta`，
   `kernel_version` 先选 `6.6.y` 快速验证；确认无误后再选 `all` 一次性打完全部内核。
3. 日志里 `Sync kernel patches from upstream ophub/kernel` 这一步会打印上游 commit、完整的补丁清单和 config 清单，
   可以直接核对。
4. Release 会自动创建 `kernel_stable` / `kernel_beta` / `kernel_rk3588` / `kernel_rk35xx` / `oaf_module` 这几个 tag。

## 加自己的补丁

把 `xxx.patch`（`patch -p1` 格式，即 diff 里是 `a/... b/...`）放进对应目录即可，文件名随意，建议带序号前缀（如 `401-xxx.patch`）。
官方脚本按目录里 `*.patch` 的字典序遍历，打不上只警告不中断，日志里搜 `Applying kernel patch file` 可确认命中情况。

## 注意

- `kernel_config` 默认指向 `kernel-config/release/stable`（rk 系列是 `.../rk35xx`、`.../rk3588`），
  这个目录由 sync.sh 现场生成；构建结束后不要指望它在本地存在。
- 想改 config：把改好的 `config-6.6` 之类放到 `kernel-config-custom/release/stable/` 下，构建时叠加在上游之上。
- rk3588 工作流的 `kernel_source`/`kernel_version` 默认已对齐成 `6.12.y`；跑 6.1.y 时把两个输入都改成 6.1 那一组。
