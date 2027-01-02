#!/usr/bin/env bash
# 把 device/ 下的 F7610UV3 设备定义（.dts + .mk）叠加进 ZWRT 源码树。
# 用法: bash scripts/apply-device.sh [zwrt 目录，默认 zwrt]
set -euo pipefail

ZWRT_DIR="${1:-zwrt}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DTS_DIR="$ZWRT_DIR/target/linux/zte/files/arch/arm64/boot/dts/zte"
MK_DIR="$ZWRT_DIR/target/linux/zte/image/boards/community"

[ -d "$ZWRT_DIR" ] || { echo "错误: 找不到 ZWRT 目录 $ZWRT_DIR" >&2; exit 2; }
[ -d "$DTS_DIR" ] || { echo "错误: 找不到 $DTS_DIR（ZWRT 源码结构不符）" >&2; exit 2; }
[ -d "$MK_DIR" ]  || { echo "错误: 找不到 $MK_DIR（ZWRT 源码结构不符）" >&2; exit 2; }
[ -f "$DTS_DIR/zx279133-xgpon-onu.dtsi" ] || { echo "错误: 缺少 zx279133-xgpon-onu.dtsi，与预期 ZWRT 版本不符" >&2; exit 2; }

install -m 0644 -v "$ROOT/device/zx279133-zte-f7610uv3.dts" "$DTS_DIR/"
install -m 0644 -v "$ROOT/device/zte_f7610uv3.mk"       "$MK_DIR/"

# 静态自检：枚举器（wildcard）会捡到新 .dts / 新 .mk；确保引用闭合
grep -q 'DEVICE_DTS := zx279133-zte-f7610uv3' "$MK_DIR/zte_f7610uv3.mk"
grep -q 'compatible = "zte,f7610uv3"' "$DTS_DIR/zx279133-zte-f7610uv3.dts"
grep -q 'TARGET_DEVICES += zte_f7610uv3' "$MK_DIR/zte_f7610uv3.mk"

# xxmesh（ZWRT 源码树自带的 package/fxfall/zmesh）：
# 与 PT1570-H10 固件里 xxxpush/xxmesh 的默认一致，把随镜像打包的
# /etc/config/zmesh 默认 enabled 从 '1' 钉成 '0'，首启不接管预置 Wi-Fi / SSID；
# 需要组网时在 LuCI → ZMesh 里手动启用。
ZM_CFG="$ZWRT_DIR/package/fxfall/zmesh/zmesh/files/zmesh.config"
[ -f "$ZM_CFG" ] || { echo "错误: 找不到 $ZM_CFG（ZWRT 源码结构不符，缺 package/fxfall/zmesh）" >&2; exit 2; }
sed -i -E "s/^([[:space:]]*option[[:space:]]+enabled[[:space:]]+)'1'/\1'0'/" "$ZM_CFG"
grep -qE "^[[:space:]]*option[[:space:]]+enabled[[:space:]]+'0'" "$ZM_CFG" \
  || { echo "错误: $ZM_CFG 默认 enabled 未能设为 '0'" >&2; exit 2; }
echo "xxmesh: zmesh.config 默认 enabled='0'（首启不接管 Wi-Fi）"

echo "== 设备叠加完成 =="
ls -l "$DTS_DIR/zx279133-zte-f7610uv3.dts" "$MK_DIR/zte_f7610uv3.mk"
