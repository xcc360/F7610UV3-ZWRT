#!/bin/bash
# 安装 OpenWrt / ZWRT 编译依赖（apt 偶发 5xx 时自动切清华源重试）
set -e

PKGS="ack antlr3 asciidoc autoconf automake autopoint binutils bison build-essential \
  bzip2 ccache clang cmake cpio curl device-tree-compiler diffutils ecj fastjar file flex \
  gawk gcc-multilib gettext git gperf haveged help2man intltool lib32gcc-s1 libc6-dev-i386 \
  libelf-dev libglib2.0-dev libgmp3-dev libltdl-dev libmpc-dev libmpfr-dev libncurses-dev \
  libpython3-dev libreadline-dev libssl-dev libtool libyaml-dev libz-dev lld llvm lrzsz \
  mkisofs msmtp ninja-build p7zip p7zip-full patch pkgconf python3 python3-pip python3-ply \
  python3-docutils python3-pyelftools qemu-utils re2c rsync scons squashfs-tools subversion \
  swig texinfo uglifyjs unzip upx-ucl vim wget xmlto xxd zlib1g-dev zstd"

APT_OPTS="-o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30"

install_once() {
  sudo apt-get update -yqq || return 1
  sudo apt-get install -y --no-install-recommends $APT_OPTS $PKGS
}

if ! install_once; then
  echo "::warning::默认 apt 源失败，切换清华镜像重试"
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources; do
    [ -f "$f" ] || continue
    sudo sed -i \
      -e 's|http://archive.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      -e 's|http://security.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      -e 's|http://us-west-2.ec2.archive.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      -e 's|https://security.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      "$f"
  done
  install_once
fi

for t in gcc g++ make python3 perl awk rsync unzip ccache; do
  command -v "$t" >/dev/null || echo "::warning::缺少常用工具 $t"
done

echo "  OK   编译依赖安装完成"
