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
scripts/apply-device.sh             把 device/ 叠加进 ZWRT 源码树、钉 zmesh.config 默认关闭并自检
scripts/wf-install-deps.sh          安装 apt 编译依赖（失败自动切清华镜像重试）
scripts/wf-configure.sh             写 .config（含 xxmesh、tailscale、简体中文）+ defconfig + 设备/CCACHE/luci/tailscale/xxmesh 硬断言，输出 Config-final.txt
scripts/wf-cache.sh                 缓存键计算 / 源码 mtime 准备 / 过期缓存清理
scripts/wf-build.sh                 编译固件 + 镜像负载断言（含 xxmesh 组件）+ 产物整理到 out/
```

工作流做的事（结构参照 [HG5585F-PonWRT](https://github.com/xcc360/HG5585F-PonWRT)）：清磁盘 → 装依赖 → 浅克隆 ZWRT（可指定 ref）→ 叠加 `device/` → `feeds update/install` → **计算缓存键** → **恢复 4 类缓存**（工具链/host、ccache、dl、target 包与内核构建产物）→ 写 `.config`（含 `CONFIG_DEVEL=y` + `CONFIG_CCACHE=y`）并 `make defconfig` + 自检 →（`test_only` 时到此为止，只上传 `Config-final.txt`）→ `make download` → **单独编 toolchain 并存缓存** → `make -j$(nproc)`（失败自动 `-j1 V=s` 重试）→ 镜像负载断言 → 保存 target/ccache/dl 缓存 → 清理旧缓存 → 产物 artifact / Release。

> 设备选择是 OpenWrt 的**单选 choice**：一次只编一个 `device`（默认 `zte_f7610uv3`；要参考机型就另触发一次并把 `device` 选成 `zte_f7615uv3b`）。早期版本同时写两个 `..._DEVICE_*=y` 会被 `defconfig` 以 `changes choice state` 覆盖成最后一个，结果只出 `f7615uv3b` 固件、没有 F7610UV3 的——工作流现在会自检“选中设备数必须为 1”。

### xxmesh（ZMesh 跨平台 Mesh 主控）

ZWRT 源码树自带 `package/fxfall/zmesh`（与 PT1570-H10 固件里的 `xxxpush/xxmesh` 是同一套 ZMesh 主控），本仓库直接在 `.config` 里选中并入镜像，**不需要从外部导入包**：

- 选中的包：`zmeshd-ir`、`zmeshd`、`zmesh-ctl`、`luci-app-zmesh`（LuCI 菜单「ZMesh」）、`luci-i18n-zmesh-zh-cn`（简体中文）。
- 配置开关：`CONFIG_ZMESH_BUILD_FULL=y`（EasyMesh / TP-Link TPDS / ZTE OEM / ZML2 / ZMesh-Ext / OWRT ubus / AiMesh / xxEasyMesh 全量内置进 `libzmeshd_ir.so`）、`CONFIG_ZMESH_ENABLE_DLOPEN=y`；`ZMESH_ZTE_ROOMPON` 在 `TARGET_zte` 下默认 `y`（面向原厂 ZTE FTTR 从机，`zmesh.roompon.enabled` 默认关）。
- **默认关闭**：`apply-device.sh` 会把源码树里 `zmesh/files/zmesh.config` 的 `option enabled '1'` 钉成 `'0'`，固件首启后 zmeshd 不启动、不接管 Wi-Fi；要组网时在 LuCI「ZMesh」页面手动开启（`uci set zmesh.global.enabled='1'`）。
- 断言：`wf-configure.sh` 校验上述 `CONFIG_*` 都在最终 `.config` 里；`wf-build.sh` 校验 rootfs 里有 `usr/sbin/zmeshd`、`usr/bin/zmesh-ctl`、`usr/lib/libzmeshd_ir.so`、`usr/share/luci/menu.d/luci-app-zmesh.json`、`usr/share/rpcd/ucode/luci.zmesh`、`view/zmesh/overview.js`、`zmesh.zh-cn.lmo`，且 `/etc/config/zmesh` 的 `enabled` 为 `'0'`，缺任一项直接判构建失败。
- 缓存提示：`apply-device.sh` / `wf-configure.sh` 都在 pkg 缓存键里，改完这两个脚本后首次编译会回落到无缓存全量（约 1.5–2 小时）；之后再改别的配置仍可命中增量。

### tailscale 与简体中文语言包

与 PT1570 个性化设置对齐，固件内置 Tailscale VPN 与简体中文语言包：

- **tailscale 三件套**：`tailscale`（packages feed `net/tailscale`，golang1.27 编译，依赖 `ca-bundle` + `kmod-tun`）、`luci-app-tailscale-community`（luci feed 的 LuCI 管理页面「Tailscale」）、`luci-i18n-tailscale-community-zh-cn`（其中文语言包）；另显式选 `kmod-tun`。
- **简体中文**：`CONFIG_LUCI_LANG_zh_Hans=y`（LuCI 语言项选简体中文）+ `luci-i18n-base-zh-cn` + `luci-i18n-firewall-zh-cn`（其余已选 LuCI 应用的中文包由各自依赖默认带入）。
- **断言**：`wf-configure.sh` 校验上面 5 个 `CONFIG_*` 全部进入最终 `.config`（缺一即 `exit 1`，在配置阶段就失败，不浪费编译时间）；`wf-build.sh` 校验 rootfs 有 `usr/sbin/tailscaled`、`usr/sbin/tailscale`、`etc/init.d/tailscale`、`usr/share/luci/menu.d/luci-app-tailscale-community.json`、`usr/share/rpcd/acl.d/luci-app-tailscale-community.json`、`usr/share/rpcd/ucode/tailscale.uc`；中文 lmo 未命中只给 `::warning::`。
- **首次编译提示**：`tailscale` 由 Go 编译，dl 缓存里没有 golang1.27 源码包时会先下载并构建 host go，比平常多几分钟。

### 缓存策略（避免每次全量重编）

| 缓存 | 路径 | Key | 保留 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| 工具链 / host | `zwrt/build_dir/toolchain-*`、`build_dir/host`、`build_dir/hostpkg`、`build_dir/stamp`、`staging_dir/host`、`staging_dir/hostpkg`、`staging_dir/toolchain*` | `f7610uv3-tc-<hash(tools/ + toolchain/ + include/gcc-version.mk + include/kernel-defaults.mk + target/linux/zte/Makefile)>` | 1 | 与机型/配置无关；DTS 或 `.config` 改动不会让它失效。toolchain 单独一步编译后立即保存，后面包编译失败也不丢 |
| ccache | `zwrt/.ccache` | `f7610uv3-ccache-<tc-hash>-<run_id>`，restore 按前缀取最新（兼容旧 `zwrt-ccache-*` 一次） | 1 | OpenWrt `CONFIG_CCACHE=y` 产物（`CCACHE_MAXSIZE=2G` 压缩）；**编译失败也会保存**（restore/save 分离） |
| 源码包 | `zwrt/dl` | `f7610uv3-dl-<ISO 周>`，restore 前缀取上代 | 1 | 命中即跳过重复下载；按 ISO 周滚动，跨周也靠前缀取上代 |
| target 包 / 内核构建产物 | `zwrt/build_dir/target-*`、`zwrt/staging_dir/target-*` | `f7610uv3-pkg-<hash(源码 commit + device + device/ 内容 + apply-device.sh + wf-configure.sh + 各 feed 实际 commit)>` | 1 | **增量编译的关键**：命中则 `make` 直接跳过已编译的包与内核，只补变化部分。任一输入变化（改 DTS、换 ZWRT commit、feed 滚动、改配置脚本）都会换 key，自动回落到冷编译，不会复用旧 DTS 的产物 |

- **mtime 技巧（必须）**：`wf-configure.sh` 一开始会调用 `wf-cache.sh prepare`，把本次新检出的源码/feeds 的 mtime 统一调旧到 `2020-01-01`（`build_dir`/`staging_dir` 除外）；缓存恢复出来的产物保留各自原时序（stamp 晚于产物），`make` 才会判定“已是最新”而跳过重编。不要反过来统一 touch 缓存里的 stamp，否则整条链会重编。
- **缓存命中时**：`compute cache keys` 后的 `Restore ...` 步骤 `cache-hit` 为 `true`，对应的 `Save ...` 步骤会被跳过，不会重复上传同一 key。
- **ccache 生效前提**：`CONFIG_CCACHE` 在 Kconfig 里是 `bool "Use ccache" if DEVEL`，所以 `.config` 必须同时有 `CONFIG_DEVEL=y` 与 `CONFIG_CCACHE=y`，否则 `defconfig` 会静默丢掉 `CCACHE`（工作流自检两者都必须在最终 `.config` 里）。
- **配额与清理**：GitHub 仓库缓存上限 10 GB，最后一步 `wf-cache.sh prune` 用 API 把每类缓存只留最新 1 条（`tc`/`pkg`/`ccache`/`dl` 各 1），并删除旧命名的 `zwrt-*` 条目。
- 首次运行（或改 DTS 后）是冷缓存，仍需全量编译一次（约 1.5–2 小时，toolchain 单独成缓存）；之后只要缓存键不变，重跑 `make` 走增量，通常只需几分钟到十几分钟。`use_build_cache=false` 可强制一次干净全量（验证冷编译是否仍可用）。
- 缓存步骤全部 `continue-on-error: true`，缓存故障不会导致构建失败。

## 如何触发

1. 打开仓库 **Actions** → `Build ZWRT for F7610UV3` → **Run workflow**：
   - `zwrt_ref`：留空即 `master`，可填标签或 commit。
   - `device`：`zte_f7610uv3`（默认，本项目目标）或 `zte_f7615uv3b`（上游参考机型，用于对比/兜底）。
   - `upload_release`：默认 `true`（把产物挂到 `ci-latest` Release）。
   - `test_only`：默认 `false`；设为 `true` 只做 依赖→克隆→feeds→缓存键→配置+断言 并上传 `Config-final.txt`（约 2 分钟），用于快速验证 DTS/config 改动，不编译。
   - `use_build_cache`：默认 `true`；设 `false` 时跳过工具链与 target 构建缓存（保留 dl/ccache），用于干净全量复验。
2. 或者直接 push 修改到 `device/`、`scripts/`、工作流文件也会触发。
3. 完成后在 **Releases → ci-latest**（或本次 run 的 Artifacts → `f7610uv3-zwrt-build-<run>`）下载。
   - 冷缓存全量编译约 1.5–2 小时（ubuntu-24.04 4 核 runner），超时上限 420 分钟；缓存命中后的增量编译通常 < 20 分钟。
   - 同 ref 的多次触发**串行排队**（`cancel-in-progress: false`），不会中途互相取消。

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
