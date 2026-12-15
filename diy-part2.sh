#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part2.sh
# Description: RTL9617C OpenWrt DIY script part 2（在 .config 加载之后运行，cwd = openwrt 根目录）
#
#   1) 时区 Asia/Shanghai (CST-8)
#   2) 校验 files/www/iptv.m3u8 是否被带入（只校验，不生成）
#
# 本仓库原则：**除下面这两项，其余全部保持 ponwrt 上游默认**。
#   - 不改默认 LAN 地址（上游 192.168.1.1）
#   - 不改主机名（上游 OpenWrt）
#   - 不改主题（ponwrt 用 ImmortalWrt 的 luci feeds，默认已是 argon）
#   - 不加固件版本后缀（保持上游 DISTRIB_DESCRIPTION 原样）
#
# 想改其中任何一项时，在对应位置显式加回改写逻辑即可。

set -euo pipefail

echo "=========================================="
echo "默认值定制：时区 (diy-part2.sh)"
echo "=========================================="

# ---------------------------------------------------------
# 1. 修改 config_generate 的默认值（首次开机生成的 /etc/config/system）
#   只动时区，LAN / 主机名等保持上游。
# ---------------------------------------------------------
CFG="package/base-files/files/bin/config_generate"

if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

# ---------------------------------------------------------
# 2. 校验 IPTV 列表已随 files/ 带入
#    workflow 在上一步已执行 `mv files openwrt/files`，OpenWrt 构建系统会把
#    files/ 的内容原样覆盖进 rootfs。这里只做存在性与内容校验，出问题早报错。
#    → 最终固件里的路径：/www/iptv.m3u8
#    → 访问地址：http://192.168.1.1/iptv.m3u8
# ---------------------------------------------------------
IPTV="files/www/iptv.m3u8"

if [ -f "$IPTV" ]; then
  if head -n 1 "$IPTV" | grep -q '^#EXTM3U'; then
    echo "✅ IPTV 列表已带入: /www/iptv.m3u8 ($(grep -c '^#EXTINF' "$IPTV") 个频道, $(wc -c < "$IPTV") 字节)"
  else
    echo "::error::$IPTV 首行不是 #EXTM3U，文件可能损坏"
    exit 1
  fi
else
  echo "::warning::files/www/iptv.m3u8 不存在，固件将不含 IPTV 列表"
fi

# ---------------------------------------------------------
# 3. 修复 pinned packages feed 里 rust 包 bootstrap 下载 LLVM 404
#    rtl9617c-pon-control（Rust OMCI）依赖 OpenWrt 的 rust 工具链。
#    packages feed 锁定在 7a34fbb，其中 lang/rust/Makefile 写死
#      HOST_CONFIGURE_ARGS += --set=llvm.download-ci-llvm=true
#    rust 1.96.1 会从 ci-artifacts.rust-lang.org 拉对应 commit 的预编译
#    LLVM（rust-dev-1.96.1-x86_64-unknown-linux-gnu.tar.xz），该产物已被
#    清理（实测 HTTP 404），bootstrap 直接失败 → 整个 make 挂掉。
#    上游 packages 主线已改为 false（从源码构建 LLVM，不依赖会过期的 CI 产物）。
#    diy-part2.sh 在 Install feeds 之后运行，Makefile 已就位，这里直接改开关。
# ---------------------------------------------------------
RUST_MK="feeds/packages/lang/rust/Makefile"
if [ -f "$RUST_MK" ] && grep -q 'llvm.download-ci-llvm=true' "$RUST_MK"; then
  sed -i 's/llvm\.download-ci-llvm=true/llvm.download-ci-llvm=false/' "$RUST_MK"
  echo "✅ rust: download-ci-llvm true -> false（改为源码构建 LLVM，规避 CI 404）"
elif [ -f "$RUST_MK" ]; then
  echo "ℹ️ $RUST_MK 已是 download-ci-llvm=false 或不含该开关，跳过"
else
  echo "::warning::未找到 $RUST_MK，无法应用 rust bootstrap 修复"
fi

echo "=========================================="
echo "diy-part2.sh 完成"
echo "=========================================="
