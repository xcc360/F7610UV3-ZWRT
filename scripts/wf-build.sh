#!/bin/bash
# 编译完整固件、断言镜像负载、把产物整理到 out/
# 用法：bash scripts/wf-build.sh /path/to/zwrt
#
# 实时进度：完整 V=s 输出仍然写 $WS/build.log（artifact 可下载，失败排查用）；
# GitHub Actions 页面里实时转发「进度事件」（包完成 time: / 打补丁 Applying /
# 内核编译 CC、AR、LD / 报错）+ 每 30s 一次心跳（已跑时长、日志规模、
# 已完成步骤数、当前所在目录、最近完成的包），避免把几十 MB 的 V=s 全量
# 刷进页面，又能随时看到编到哪了。
set -uo pipefail
ROOT="${1:-$PWD}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
DEVICE="${DEVICE:-zte_f7610uv3}"
cd "$ROOT" || exit 1

LOG="$WS/build.log"
mkdir -p "$WS/out"
: > "$LOG"
JOBS="${JOBS:-$(nproc)}"

# 关键进度行过滤（完整日志在 build.log 里，这里只挑出有信息量的）
FILTER='^time: |^Applying |^make\[[0-9]+\]: Entering directory .*/zwrt/(package|target|toolchain)/|^  (CC|AR|LD|AS|OBJCOPY|MODPOST|HOSTCC)|error:|Error [0-9]|^make.*\*\*\* '

# build_once <make 参数> <是否从头跟随日志:1/0>
#   返回 make 的退出码
build_once() {
  local mflags="$1" from_start="${2:-1}"
  local t0 mpid fpid rc
  t0=$(date +%s)

  make $mflags V=s >> "$LOG" 2>&1 &
  mpid=$!

  # 1) 实时转发关键进度行：tail 跟随 build.log，make 退出后 tail --pid 自动结束
  (
    if [ "$from_start" = "1" ]; then
      tail -n +1 -F "$LOG" --pid="$mpid" 2>/dev/null
    else
      tail -n 0 -F "$LOG" --pid="$mpid" 2>/dev/null
    fi \
      | grep --line-buffered -aE "$FILTER" \
      | sed -u -E "s#^make\[[0-9]+\]: Entering directory '.*/zwrt/#>> 开始 #; s#'\$##; s#^time: #<< 完成 #; s|#[0-9.]+#[0-9.]+#([0-9.]+)\$| (real \1s)|"
  ) &
  fpid=$!

  # 2) 心跳：每 30s 一行进度摘要
  while kill -0 "$mpid" 2>/dev/null; do
    sleep 30
    kill -0 "$mpid" 2>/dev/null || break
    local el lines kb done_n last cur
    el=$(( $(date +%s) - t0 ))
    lines=$(wc -l < "$LOG" 2>/dev/null || echo 0)
    kb=$(( $(stat -c%s "$LOG" 2>/dev/null || echo 0) / 1024 ))
    done_n=$(grep -a -c '^time: ' "$LOG" 2>/dev/null || true)
    last=$(grep -a '^time: ' "$LOG" 2>/dev/null | tail -n 1 | sed -E 's/^time: //; s/#.*//')
    cur=$(grep -a 'Entering directory' "$LOG" 2>/dev/null | tail -n 1 | sed -E "s#.*/zwrt/##; s#'\$##")
    echo "[build +$((el/60))m$((el%60))s] 日志 ${lines:-0} 行 / ${kb} KiB | 已完成步骤 ${done_n:-0} | 当前 ${cur:-?} | 最近完成 ${last:-?}"
  done

  wait "$mpid"
  rc=$?
  wait "$fpid" 2>/dev/null || true
  echo "[build_once] make $mflags 退出码=$rc 用时=$(( $(date +%s) - t0 ))s"
  return $rc
}

echo "STEP: build firmware (device=$DEVICE, -j$JOBS)"
if build_once "-j$JOBS" 1; then
  echo "PARALLEL_BUILD_OK=True"
else
  echo "::warning::并行构建失败，改用 -j1 V=s 重试并保留完整日志"
  if ! build_once "-j1" 0; then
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
