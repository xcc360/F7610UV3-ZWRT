#!/bin/bash
# 编译完整固件、断言镜像负载、把产物整理到 out/
# 用法：bash scripts/wf-build.sh /path/to/zwrt
set -uo pipefail
ROOT="${1:-$PWD}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
DEVICE="${DEVICE:-zte_f7610uv3}"
cd "$ROOT" || exit 1

LOG="$WS/build.log"
mkdir -p "$WS/out"
: > "$LOG"
JOBS="${JOBS:-$(nproc)}"

echo "STEP: build firmware (device=$DEVICE, -j$JOBS)"
if make -j"$JOBS" V=s 2>&1 | tee -a "$LOG" | tail -n 80; then
  echo "PARALLEL_BUILD_OK=True"
else
  echo "::warning::并行构建失败，改用 -j1 V=s 重试并保留完整日志"
  if ! make -j1 V=s 2>&1 | tee -a "$LOG" | tail -n 120; then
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
  if [ -e "$ROOTFS/lib/firmware/mediatek/mt7916_eeprom.bin" ]; then
    echo "  OK   mt7916_eeprom.bin"
  else
    echo "::warning::rootfs 未见 lib/firmware/mediatek/mt7916_eeprom.bin"
  fi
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
