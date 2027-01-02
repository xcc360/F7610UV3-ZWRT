#!/bin/bash
# 编译完整固件、断言镜像负载、把产物整理到 out/
# 用法：bash scripts/wf-build.sh /path/to/zwrt
#
# 日志风格与 PT1570-R10-PonWRT / HG5585F-PonWRT 对齐：
#   默认 make 输出（包级 `make[3] -C <包> compile` 行）直接进 Actions 页面并 tee 到 build.log；
#   只有并行构建失败时才回退 `-j1 V=s` 并把最后 150 行打包进 ::group:: 便于排查。
set -uo pipefail
ROOT="${1:-$PWD}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
DEVICE="${DEVICE:-zte_f7610uv3}"
cd "$ROOT" || exit 1

LOG="$WS/build.log"
mkdir -p "$WS/out"
: > "$LOG"
JOBS="${JOBS:-$(nproc)}"

echo "building firmware with -j$JOBS"
if make -j"$JOBS" 2>&1 | tee -a "$LOG"; then
  echo "PARALLEL_BUILD_OK=True"
else
  echo "::warning::parallel build failed, retrying with -j1 V=s"
  if ! make -j1 V=s 2>&1 | tee -a "$LOG"; then
    echo "::group::BUILD FAILED - last 150 lines"
    tail -n 150 "$LOG"
    echo "::endgroup::"
    echo "::error::固件编译失败（完整日志见 build.log artifact）"
    exit 1
  fi
fi

case "$DEVICE" in
  zte_f7610uv3)  MODEL_STR="zte,f7610uv3" ;;
  zte_f7615uv3b) MODEL_STR="zte,f7615uv3b" ;;
  *)             MODEL_STR="" ;;
esac

BIN="bin/targets/zte/zx279133"
echo "STEP: verify image payload"
echo "=== $BIN ==="
ls -lah "$BIN" 2>&1 || true

ITB=$(ls "$BIN"/zwrt-zte-zx279133-${DEVICE}-initramfs.itb 2>/dev/null | head -1)
SYSUP=$(ls "$BIN"/zwrt-zte-zx279133-${DEVICE}-squashfs-sysupgrade.bin 2>/dev/null | head -1)
[ -s "$ITB" ]   || { echo "::error::未生成 ${DEVICE} initramfs.itb" >&2; exit 1; }
[ -s "$SYSUP" ] || { echo "::warning::未生成 ${DEVICE} squashfs-sysupgrade.bin（仅 initramfs 产物）" >&2; }

# initramfs 体积合理性（带 rootfs 的 FIT 通常 ~20MB）
SZ=$(stat -c%s "$ITB")
[ "$SZ" -ge 8000000 ] || { echo "::error::initramfs.itb 体积异常: $SZ bytes" >&2; exit 1; }
echo "  OK   initramfs.itb = $SZ bytes"

# FIT 设备树里必须带着本机型的 model/compatible：证明 device overlay 的 DTS 真的编进了镜像
if [ -n "$MODEL_STR" ]; then
  grep -a -q "$MODEL_STR" "$ITB" \
    || { echo "::error::initramfs.itb 中找不到 '$MODEL_STR'（设备树未生效？）" >&2; exit 1; }
  echo "  OK   DTB model/compatible 命中: $MODEL_STR"
fi

# 负载软校验：rootfs 目录（构建树内）里应有关键运行时组件
ROOTFS=$(ls -d build_dir/target-*/root-zte* 2>/dev/null | head -1)
if [ -n "$ROOTFS" ] && [ -d "$ROOTFS" ]; then
  echo "  rootfs: $ROOTFS"
  if [ -x "$ROOTFS/usr/sbin/zte-wlan-caldata" ]; then
    echo "  OK   zte-wlan-caldata"
  else
    echo "::warning::rootfs 未见 usr/sbin/zte-wlan-caldata"
  fi
  # mt7916_eeprom.bin 不进镜像：由 zte-wlan-caldata 开机时从设备 wlan MTD 分区提取到 /tmp/zte-wlan 再软链；
  # 这里改为断言“提取器 + 两个触发点（preinit / firmware hotplug）”都在 rootfs 里。
  for f in lib/preinit/86_zte_wlan_caldata etc/hotplug.d/firmware/11-mt7916-caldata; do
    if [ -e "$ROOTFS/$f" ]; then
      echo "  OK   $f"
    else
      echo "::warning::rootfs 未见 $f（mt7916_eeprom.bin 提取链路缺失？）"
    fi
  done

  # xxmesh（ZWRT 自带 package/fxfall/zmesh）：zmeshd + zmeshd-ir + zmesh-ctl + luci-app-zmesh + 简中
  zm_err=0
  for f in usr/sbin/zmeshd usr/sbin/zmesh-upgrade usr/bin/zmesh-ctl \
           usr/lib/libzmeshd_ir.so \
           usr/share/luci/menu.d/luci-app-zmesh.json \
           usr/share/rpcd/ucode/luci.zmesh \
           usr/share/rpcd/acl.d/luci-app-zmesh.json \
           www/luci-static/resources/view/zmesh/overview.js \
           usr/lib/lua/luci/i18n/zmesh.zh-cn.lmo; do
    if [ -e "$ROOTFS/$f" ]; then
      echo "  OK   xxmesh: $f"
    else
      echo "::error::rootfs 缺 xxmesh 组件: $f" >&2
      zm_err=1
    fi
  done
  if grep -qE "^[[:space:]]*option[[:space:]]+enabled[[:space:]]+'0'" "$ROOTFS/etc/config/zmesh" 2>/dev/null; then
    echo "  OK   xxmesh: /etc/config/zmesh 默认 option enabled '0'（首启不接管 Wi-Fi）"
  else
    echo "::error::/etc/config/zmesh 缺失或 enabled 不是默认 '0'（首启会直接接管 Wi-Fi）" >&2
    zm_err=1
  fi
  [ "$zm_err" = 0 ] || exit 1

  # tailscale 三件套：tailscaled/tailscale + LuCI 界面 + 中文语言包
  ts_err=0
  for f in usr/sbin/tailscaled usr/sbin/tailscale etc/init.d/tailscale \
           usr/share/luci/menu.d/luci-app-tailscale-community.json \
           usr/share/rpcd/acl.d/luci-app-tailscale-community.json \
           usr/share/rpcd/ucode/tailscale.uc; do
    if [ -e "$ROOTFS/$f" ]; then
      echo "  OK   tailscale: $f"
    else
      echo "::error::rootfs 缺 tailscale 组件: $f" >&2
      ts_err=1
    fi
  done
  if ls "$ROOTFS"/usr/lib/lua/luci/i18n/*.zh-cn.lmo 2>/dev/null | grep -qiE 'community|tailscale'; then
    echo "  OK   tailscale: 中文语言包 lmo"
  else
    echo "::warning::rootfs 未见 tailscale 中文语言包 lmo（检查 luci-i18n-tailscale-community-zh-cn）"
  fi
  [ "$ts_err" = 0 ] || exit 1
else
  echo "  (rootfs 目录不可用，跳过负载软校验)"
fi

echo "STEP: collect artifacts -> $WS/out"
find "$BIN" -maxdepth 1 -type f \
  \( -name "*.itb" -o -name "*sysupgrade*" -o -name "sha256sums" \
     -o -name "*.buildinfo" -o -name "*.manifest" \) \
  -exec cp -v {} "$WS/out/" \;
cp -v "$ROOT/.config" "$WS/out/build.config" 2>/dev/null || true
( cd "$WS/out" && sha256sum * > SHA256SUMS.txt 2>/dev/null || true )

echo "===== out/ ====="
ls -l "$WS/out"
du -sh "$WS/out" 2>/dev/null || true
echo "===== SHA256SUMS.txt ====="
cat "$WS/out/SHA256SUMS.txt" 2>/dev/null || true
echo "===== ccache (在线) ====="
du -sh "${CCACHE_DIR:-$ROOT/.ccache}" 2>/dev/null || true
