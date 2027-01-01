#!/bin/bash
# CI 缓存键 / 增量编译 mtime 准备 / 过期缓存清理（F7610UV3 单机型，参照 HG5585F-PonWRT）
# 用法：
#   bash scripts/wf-cache.sh key ROOT
#   bash scripts/wf-cache.sh prepare ROOT
#   bash scripts/wf-cache.sh prune
set -e

CMD="${1:-}"; shift || true
ROOT="${1:-.}"; shift || true
BASE="${CACHE_PREFIX:-f7610uv3}"

emit() {
  printf '%s=%s\n' "$1" "$2"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"
  fi
}

case "$CMD" in
  key)
    WS="$(cd "$(dirname "$0")/.." && pwd)"
    read -r TC PKG <<EOF
$(python3 - "$ROOT" "$WS" <<'PY'
import hashlib, os, subprocess, sys

root, ws = sys.argv[1], sys.argv[2]

def dir_hash(base, skip=()):
    h = hashlib.sha256()
    for dp, dns, fns in os.walk(base):
        dns[:] = sorted(d for d in dns if d not in skip)
        for fn in sorted(fns):
            p = os.path.join(dp, fn)
            rel = os.path.relpath(p, base)
            h.update(rel.encode())
            try:
                with open(p, 'rb') as fh:
                    h.update(hashlib.sha256(fh.read()).digest())
            except OSError:
                pass
    return h.hexdigest()

def file_hash(p):
    with open(p, 'rb') as fh:
        return hashlib.sha256(fh.read()).hexdigest()

# 1) 工具链 / host 缓存键：tools/ + toolchain/ 内容 + 版本相关包含文件
#    与具体机型/配置无关，DTS 或 .config 改动不应让工具链缓存失效
tc = hashlib.sha256()
for d in ('tools', 'toolchain'):
    p = os.path.join(root, d)
    if os.path.isdir(p):
        tc.update(d.encode()); tc.update(dir_hash(p).encode())
for rel in ('include/gcc-version.mk', 'include/kernel-defaults.mk',
            'target/linux/zte/Makefile'):
    p = os.path.join(root, rel)
    if os.path.isfile(p):
        tc.update(rel.encode()); tc.update(file_hash(p).encode())

# 2) target 包构建缓存键：上游源码 SHA + 机型 + 设备定义 + feeds 实际 commit
#    + 本仓配置脚本。任何一项变化都会换 key，避免复用「旧 DTS/旧包」的 build_dir
pkg = hashlib.sha256()
pkg.update(('device=' + os.environ.get('DEVICE', '')).encode())
pkg.update(('source=' + os.environ.get('SOURCE_HASH', 'unknown')).encode())
dev = os.path.join(ws, 'device')
if os.path.isdir(dev):
    pkg.update(b'device-dir'); pkg.update(dir_hash(dev).encode())
for rel in ('scripts/apply-device.sh', 'scripts/wf-configure.sh'):
    p = os.path.join(ws, rel)
    if os.path.isfile(p):
        pkg.update(rel.encode()); pkg.update(file_hash(p).encode())
# feed 仓库跟随滚动 HEAD：必须把各 feed 实际 commit 计入 key，否则 feed 更新后
# 旧 target 缓存会被误复用（mtime 已调旧，make 不会察觉变更）
feeds_dir = os.path.join(root, 'feeds')
if os.path.isdir(feeds_dir):
    for name in sorted(os.listdir(feeds_dir)):
        d = os.path.join(feeds_dir, name)
        if os.path.isdir(os.path.join(d, '.git')):
            try:
                rev = subprocess.check_output(['git', '-C', d, 'rev-parse', 'HEAD'],
                                              stderr=subprocess.DEVNULL,
                                              timeout=10).decode().strip()
                pkg.update(('feed:%s=%s' % (name, rev)).encode())
            except Exception:
                pass

print(tc.hexdigest()[:12], pkg.hexdigest()[:12])
PY
)
EOF
    emit KEY "${BASE}-tc-${TC}"
    emit PREFIX "${BASE}-tc-${TC}-"
    emit PKG_KEY "${BASE}-pkg-${PKG}"
    emit PKG_PREFIX "${BASE}-pkg-${PKG}-"
    emit CCACHE_KEY "${BASE}-ccache-${TC}"
    emit CCACHE_PREFIX "${BASE}-ccache-"
    # dl 按 ISO 周滚动：同一周内命中同一 key，跨周退化为取最新一代（restore-keys 前缀）
    emit DL_KEY "${BASE}-dl-$(date -u +%G%V)"
    emit DL_PREFIX "${BASE}-dl-"
    ;;

  prepare)
    # 只把本次新检出源码/feeds 的 mtime 调旧到早于缓存产物；
    # 缓存恢复出来的 build_dir/staging_dir 保留原相对时序（stamp 晚于产物），
    # make 才会判定为增量、直接复用已编译的对象与安装结果。
    # 切勿统一 touch 缓存里的 stamp/staging，否则整条链会被判定需要重编。
    OLD="2020-01-01 00:00:00 UTC"
    find "$ROOT" \
         -path "$ROOT/.git" -prune -o \
         -path "$ROOT/build_dir" -prune -o \
         -path "$ROOT/staging_dir" -prune -o \
         -exec touch -d "$OLD" {} + 2>/dev/null || true
    echo "  OK   cache mtime prepared (sources -> $OLD)"
    ;;

  prune)
    : "${GH_TOKEN:?GH_TOKEN required}"
    : "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY required}"
    BASE="$BASE" python3 - "$GITHUB_REPOSITORY" <<'PY'
import json, os, sys, urllib.request

repo = sys.argv[1]
tok = os.environ['GH_TOKEN']
base = os.environ.get('BASE', 'f7610uv3')
api = 'https://api.github.com'
# 每类缓存保留代数：仓库缓存配额 10GB，控制总量避免被 GitHub 自动淘汰
keep = {base + '-tc-': 1, base + '-pkg-': 1,
        base + '-ccache-': 1, base + '-dl-': 1,
        # 旧版命名（zwrt-*）不再使用，全部清掉
        'zwrt-ccache-': 0, 'zwrt-dl-': 0}
caches = []
page = 1
while True:
    req = urllib.request.Request(
        f'{api}/repos/{repo}/actions/caches?per_page=100&page={page}',
        headers={'Authorization': 'Bearer ' + tok,
                 'Accept': 'application/vnd.github+json',
                 'User-Agent': 'workbuddy-cache-prune'})
    with urllib.request.urlopen(req, timeout=60) as r:
        d = json.load(r)
    batch = d.get('actions_caches', [])
    caches.extend(batch)
    if len(batch) < 100:
        break
    page += 1
total_before = sum(c['size_in_bytes'] for c in caches)
for pfx, limit in keep.items():
    group = sorted((c for c in caches if c['key'].startswith(pfx)),
                   key=lambda c: c['created_at'], reverse=True)
    for c in group[limit:]:
        req = urllib.request.Request(
            f'{api}/repos/{repo}/actions/caches/{c["id"]}', method='DELETE',
            headers={'Authorization': 'Bearer ' + tok,
                     'Accept': 'application/vnd.github+json',
                     'User-Agent': 'workbuddy-cache-prune'})
        try:
            with urllib.request.urlopen(req, timeout=60):
                print(f'pruned {c["key"]} ({round(c["size_in_bytes"]/1024**3, 2)} GiB)')
        except Exception as e:
            print(f'::warning::failed to prune {c["key"]}: {e}')
print(f'cache total before prune: {round(total_before/1024**3, 2)} GiB')
PY
    ;;

  *)
    echo "Usage: wf-cache.sh {key|prepare|prune} [ROOT]" >&2
    exit 1
    ;;
esac
