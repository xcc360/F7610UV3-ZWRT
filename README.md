# F7610UV3-ZWRT

> 中国联通 **ZTE ZXHN F7610UV3**（ZX279133，联通版，`vid=16`）的 **ZWRT 云编译仓库**。
> 通过 GitHub Actions 把 [fxfall/ZWRT](https://github.com/fxfall/ZWRT) 在云端编译成可直接引导的 `initramfs.itb` 与 `squashfs-sysupgrade.bin`，并在此仓库保存 F7610UV3 自己的设备定义（DTS + profile）。

## 这个仓库产出什么

- `zwrt-zte-zx279133-zte_f7610uv3-initramfs.itb` —— **内存版（initramfs）FIT 镜像**，给免拆引导（TFTP / 读 A 槽 `kernel1`）使用，不写闪存也能起系统。
- `zwrt-zte-zx279133-zte_f7610uv3-squashfs-sysupgrade.bin` —— 持久化 sysupgrade 包（刷入 `linux,ubi` 区）。
- 触发时可把 `device` 选成 `zte_f7615uv3b` 单独编上游参考机型的同名产物（与 F7610UV3 最接近，硬件最同源，用于对比/兜底）。
- 每次构建的完整 `build.log`、`.config` 与 `SHA256SUMS.txt` 作为 Actions artifacts 保留 30 天；构建成功会上传到 Release **`ci-latest`**（push 与手动触发均会覆盖上传），可直接单文件下载。

## 仓库结构

```
.github/workflows/build.yml   云端编译工作流（手动触发 / push 触发）
device/zx279133-zte-f7610uv3.dts   F7610UV3 设备树（衍生自上游 f7615uv3b）
device/zte_f7610uv3.mk              F7610UV3 设备 profile（OpenWrt image Makefile）
scripts/apply-device.sh             把 device/ 叠加进 ZWRT 源码树并自检
```

工作流做的事：清磁盘 → 装编译依赖 → 浅克隆 ZWRT（可指定 ref）→ 叠加 `device/` → `feeds update/install` → 写 `.config`（含 `CONFIG_DEVEL=y` + `CONFIG_CCACHE=y`）并 `make defconfig` → 自检设备/缓存/包 → 恢复 dl 缓存 → `make download` → 保存 dl 缓存 → 恢复 ccache → `make -j$(nproc)` → 保存 ccache → 清理旧缓存 → 收集产物 → 上传 artifact / Release。

> 设备选择是 OpenWrt 的**单选 choice**：一次只编一个 `device`（默认 `zte_f7610uv3`；要参考机型就另触发一次并把 `device` 选成 `zte_f7615uv3b`）。早期版本同时写两个 `..._DEVICE_*=y` 会被 `defconfig` 以 `changes choice state` 覆盖成最后一个，结果只出 `f7615uv3b` 固件、没有 F7610UV3 的——工作流现在会自检“选中设备数必须为 1”。

### 缓存策略（避免每次全量重编）

| 缓存 | 路径 | Key | 说明 |
| :--- | :--- | :--- | :--- |
| 源码包 | `zwrt/dl` | `zwrt-dl-<ref>-<hash(.config)>` | 命中即跳过重复下载；按 `.config` 哈希区分，失败也保存，保留最新 2 条 |
| 编译缓存 | `zwrt/.ccache` | `zwrt-ccache-<ref>-<run_id>`，restore 按前缀取最新 | OpenWrt `CONFIG_CCACHE=y` 产物；**编译失败也会保存**（restore/save 分离），限制 2 GB（压缩） |

- **ccache 生效前提**：`CONFIG_CCACHE` 在 Kconfig 里是 `bool "Use ccache" if DEVEL`，所以 `.config` 必须同时有 `CONFIG_DEVEL=y` 与 `CONFIG_CCACHE=y`，否则 `defconfig` 会静默丢掉 `CCACHE`（工作流自检两者都必须在最终 `.config` 里）。
- GitHub 仓库缓存上限 10 GB，工作流最后一步会删除旧的 `zwrt-ccache-*` / `zwrt-dl-*` 条目（ccache 只留最新 1 条、dl 留 2 条），并打印当前缓存清单。
- 首次运行是冷缓存，仍需全量编译一次（1–3 小时）；之后同一 `zwrt_ref` 的重新构建会复用 ccache（命中率可在 run 的 `ccache stats` 步骤查看），通常明显缩短；升级 ZWRT 版本后缓存仍可用（按目标文件内容匹配，仅重新编译变化的部分）。
- 缓存步骤全部 `continue-on-error: true`，缓存故障不会导致构建失败。

## 如何触发

1. 打开仓库 **Actions** → `Build ZWRT for F7610UV3` → **Run workflow**：
   - `zwrt_ref`：留空即 `master`，可填标签或 commit。
   - `device`：`zte_f7610uv3`（默认，本项目目标）或 `zte_f7615uv3b`（上游参考机型，用于对比/兜底）。
   - `upload_release`：默认 `true`（把产物挂到 `ci-latest` Release）。
2. 或者直接 push 修改到 `device/`、`scripts/`、工作流文件也会触发。
3. 完成后在 **Releases → ci-latest**（或本次 run 的 Artifacts → `f7610uv3-zwrt-build-<run>`）下载。
   - 单次完整源码编译通常需要 1–3 小时（ubuntu-24.04 4 核 runner），超时上限设为 355 分钟。

## 产物怎么用（免拆路线，配套本地文档）

本地配套资料（不在此仓库）：`E:\路由器刷机\ONT\F7610UV3\`
- `01_原厂固件备份\`：原厂 256 MiB 整片 + 全分区备份（恢复用）。
- `02_免拆方案\免拆刷机方案_F7610UV3_ZWRT.md`：完整方案（含 U-Boot env 块机制、扇区布局、风险）。
- Stage 0（已实测通过）：只改 U-Boot env，不改分区，用 TFTP 探针验证 U-Boot 能执行新 `bootcmd` 且失败可回落原厂。

**Stage 1b（下一步，TFTP 内存版）**：本仓库的 `*-initramfs.itb` 就是这一步要读的文件。
- PC（有线口 `192.168.11.2/24`）起 TFTP 服务放 `immortalwrt-zte-zx279133-zte_f7610uv3-initramfs.itb`；
- 光猫 U-Boot env 写 `env_stage1b_tftp引导initramfs`（bootcmd：`setenv ipaddr 192.168.11.1; setenv serverip 192.168.11.2; tftpboot 0x88000000 initramfs.itb && bootm 0x88000000#config-1; zxboot`）；
- TFTP 失败/超时会自动回落 `zxboot` 原厂系统（Stage 0 已实测）。
- 进内存系统后再决定是否走 Stage 1（写 A 槽 `kernel1`）/ Stage 2（切 nand-ubi 持久化）。

## F7610UV3 与 zte_f7615uv3b 的关系（已核实 / 未核实）

已核实（来自本机原厂 dump）：

| 项目 | F7610UV3 | F7615UV3b（ZWRT 上游） |
| :--- | :--- | :--- |
| SoC | ZX279133，双核 A53，`patch=9ff70000` | ZX279133 |
| 内存 | 512 MiB，`mem=512M swiotlb=128` | 512 MiB（同样的高位保留区） |
| 闪存 | 256 MiB SPI-NAND，128 KiB 擦除块 | 同 |
| 原厂分区 | u-boot 3M / others 2M / param 2M / wlan 2M / usercfg 8M / preplugin 6M / kernel1 48M@0x1700000 / kernel2 48M@0x4700000 / framework 16M / framework1 16M / plugin_data 104M / 尾 1M | 逐偏移一致 |
| ZWRT 目标布局 | kernel 16M@0x1700000 + ubi 216M@0x2700000 + bbt 1M@0xff00000 | 同 |
| PON | GN28L96（bob 文件在参数区） | GN28L96/97 自适应 |
| Wi-Fi | MT7916（PCIe `14c3:7906` + `14c3:790a`） | 同 |
| 2.5G PHY | 模块列表含 `rlt8226b`、`zx279051` | RTL8221B/8226B 或 ZX279051 |

未核实 / 沿用上游、可能需要后续微调：
- `vid`：本机 `vid=16`（上游 f7615uv3b 为 `vid=63`）→ 设备树里 `board_info_id` 改为 `0x10`；
- 前面板 LED / 按键 / USB 口 GPIO、S45BSP 的 PON 驱动能力 pad 配置（`0x10e2006c = 0x228a2890`）、激光 TX power-down（gpio2.2）——均从 f7615uv3b 继承，**尚未在 F7610UV3 实机验证**；
- 光口为 GPON BOSA（GN28L96）时，上游自适应 BOSA 流程是否完整可用需实机确认（只影响光口，不影响系统启动/网口）。

`device/zx279133-zte-f7610uv3.dts` 头部注释里逐项标注了"已核实/继承未验证"，改设备树时请以实机为准。

## 说明与边界

- 本仓库只做 **云编译**，不存放任何原厂固件或厂商二进制；设备树与 profile 基于 GPL-2.0 的 ZWRT 修改，许可证同样为 **GPL-2.0-only**（见 `LICENSE`）。
- 刷机有风险：改 U-Boot env / 写闪存前请务必备好原厂整片备份并读懂配套方案文档；本项目不对任何变砖负责。
- ZWRT 是第三方开源项目，与本仓库无隶属关系；上游更新可能改变构建行为，若编译失败请先看 `build.log`（artifact 中保留）与 `zwrt_ref` 是否合适。

## 致谢

- [fxfall/ZWRT](https://github.com/fxfall/ZWRT)：`zx279133` target、`zx279133-xgpon-onu.dtsi` 与 `zte_f7615uv3b` 设备定义是本仓库设备树/编译工作的直接基础。
- ImmortalWrt / OpenWrt 上游构建体系。
