#!/bin/bash
# 生成单机型 .config、执行 defconfig，并做 设备/缓存/包 硬断言；输出 Config-final.txt
# 用法：bash scripts/wf-configure.sh /path/to/zwrt
set -euo pipefail

ROOT="${1:-$PWD}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
DEVICE="${DEVICE:-zte_f7610uv3}"
cd "$ROOT"

# 缓存恢复后把新检出源码的 mtime 调旧（build_dir/staging_dir 保持原时序），
# 这样缓存里的工具链/包产物才会被 make 判定为「已是最新」而直接复用
bash "$WS/scripts/wf-cache.sh" prepare "$ROOT"

case "$DEVICE" in
  zte_f7610uv3|zte_f7615uv3b) ;;
  *) echo "::error::不支持的设备: $DEVICE"; exit 2 ;;
esac
echo "STEP: defconfig (device=$DEVICE)"

# 注意顺序：feeds 必须先 update/install 到源码树，再 make defconfig，
# 否则 defconfig 扫描时看不到 luci 等 feed 包，default-settings 依赖的
# luci / luci-i18n-base-zh-cn 不会被选中，package/install 阶段才报 "no such package"。
{
  echo "CONFIG_TARGET_zte=y"
  echo "CONFIG_TARGET_zte_zx279133=y"
  # DEVICE 是单选 choice：一次只写一个设备，写两个只保留最后一个
  echo "CONFIG_TARGET_zte_zx279133_DEVICE_${DEVICE}=y"
  # CCACHE 在 Kconfig 里依赖 DEVEL：缺 DEVEL 时 CONFIG_CCACHE 会被 defconfig 静默丢掉
  echo "CONFIG_DEVEL=y"
  echo "CONFIG_CCACHE=y"
  # default-settings-30 / default-settings-chn-30 在 package/install 硬依赖这两个包
  echo "CONFIG_PACKAGE_luci=y"
  echo "CONFIG_PACKAGE_luci-i18n-base-zh-cn=y"
  # 简体中文语言包（与 PT1570 个性化设置一致）：LuCI 语言项选 zh_Hans + firewall 中文包
  echo "CONFIG_LUCI_LANG_zh_Hans=y"
  echo "CONFIG_PACKAGE_luci-i18n-firewall-zh-cn=y"
  # tailscale 三件套（与 PT1570 个性化设置一致）：
  # tailscale（packages feed，golang 编译，依赖 ca-bundle + kmod-tun）
  # + luci-app-tailscale-community（luci feed 的 LuCI 管理界面）
  # + luci-i18n-tailscale-community-zh-cn（其中文语言包）
  echo "CONFIG_PACKAGE_tailscale=y"
  echo "CONFIG_PACKAGE_luci-app-tailscale-community=y"
  echo "CONFIG_PACKAGE_luci-i18n-tailscale-community-zh-cn=y"
  echo "CONFIG_PACKAGE_kmod-tun=y"
  # xxmesh（跨平台 Mesh 主控）：ZWRT 源码树自带 package/fxfall/zmesh，
  # 与 PT1570-H10 固件里 xxxpush/xxmesh 是同一套 ZMesh 主控。
  # 选 zmeshd + zmeshd-ir + zmesh-ctl + LuCI 界面 + 简体中文语言包；
  # 默认 enabled '0' 由 apply-device.sh 钉在 zmesh.config 里（首启不接管预置 Wi-Fi）。
  echo "CONFIG_PACKAGE_zmeshd-ir=y"
  echo "CONFIG_PACKAGE_zmeshd=y"
  echo "CONFIG_PACKAGE_zmesh-ctl=y"
  echo "CONFIG_PACKAGE_luci-app-zmesh=y"
  echo "CONFIG_PACKAGE_luci-i18n-zmesh-zh-cn=y"
  echo "CONFIG_ZMESH_BUILD_FULL=y"
  echo "CONFIG_ZMESH_ENABLE_DLOPEN=y"
} > .config
make defconfig

echo "STEP: assert single device profile"
if ! grep -q "^CONFIG_TARGET_zte_zx279133_DEVICE_${DEVICE}=y" .config; then
  echo "::error::目标设备 ${DEVICE} 未被 defconfig 选中"
  grep -E "^CONFIG_TARGET_PROFILE|^CONFIG_TARGET_.*_DEVICE_.*=y" .config || true
  exit 1
fi
n="$(grep -c '^CONFIG_TARGET_zte_zx279133_DEVICE_.*=y' .config || true)"
if [ "$n" != "1" ]; then
  echo "::error::选中了 $n 个设备（DEVICE 是单选 choice，只能 1 个）"
  grep '^CONFIG_TARGET_zte_zx279133_DEVICE_.*=y' .config || true
  exit 1
fi
grep -E "^CONFIG_TARGET_(BOARD|SUBTARGET|PROFILE)|^CONFIG_TARGET_zte_zx279133_DEVICE_${DEVICE}=y" .config
echo "  OK   single profile: $DEVICE"

echo "STEP: assert DEVEL + CCACHE"
for s in CONFIG_DEVEL CONFIG_CCACHE; do
  if ! grep -q "^${s}=y" .config; then
    echo "::error::${s}=y 未进入最终配置（CCACHE 依赖 DEVEL=y），ccache 不会生效"
    exit 1
  fi
done
echo "  OK   CONFIG_DEVEL=y CONFIG_CCACHE=y"

echo "STEP: assert luci packages"
for p in luci luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn; do
  if ! grep -q "^CONFIG_PACKAGE_${p}=y" .config; then
    echo "::error::CONFIG_PACKAGE_${p}=y 未生成，检查 feeds 是否安装成功"
    exit 1
  fi
done
echo "  OK   luci + luci-i18n-base-zh-cn + luci-i18n-firewall-zh-cn"

echo "STEP: assert tailscale + zh_Hans"
for s in CONFIG_LUCI_LANG_zh_Hans \
         CONFIG_PACKAGE_tailscale \
         CONFIG_PACKAGE_luci-app-tailscale-community \
         CONFIG_PACKAGE_luci-i18n-tailscale-community-zh-cn \
         CONFIG_PACKAGE_kmod-tun; do
  if ! grep -q "^${s}=y" .config; then
    echo "::error::${s}=y 未进入最终配置（tailscale 三件套 / 简体中文语言包）"
    exit 1
  fi
done
echo "  OK   zh_Hans + tailscale + luci-app-tailscale-community + zh-cn + kmod-tun"

echo "STEP: assert xxmesh packages"
for p in zmeshd-ir zmeshd zmesh-ctl luci-app-zmesh luci-i18n-zmesh-zh-cn; do
  if ! grep -q "^CONFIG_PACKAGE_${p}=y" .config; then
    echo "::error::CONFIG_PACKAGE_${p}=y 未生成（检查 ZWRT 源码树 package/fxfall/zmesh 与 luci 语言包）"
    exit 1
  fi
done
for s in CONFIG_ZMESH_BUILD_FULL CONFIG_ZMESH_ENABLE_DLOPEN; do
  if ! grep -q "^${s}=y" .config; then
    echo "::error::${s}=y 未进入最终配置（zmeshd-ir 未选中或被裁剪，xxmesh 协议不完整）"
    exit 1
  fi
done
echo "  OK   xxmesh: zmeshd-ir + zmeshd + zmesh-ctl + luci-app-zmesh + zh-cn (FULL + DLOPEN)"

cp .config "$WS/Config-final.txt"
echo "  OK   Config-final.txt 已生成"
echo "configured OK: device=${DEVICE}, DEVEL+CCACHE=y, luci+zh_Hans OK, tailscale OK, xxmesh OK"
