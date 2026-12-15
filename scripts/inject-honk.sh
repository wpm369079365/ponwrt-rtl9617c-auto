#!/usr/bin/env bash
# 向 TYFZA1 的 OpenWrt 源码树注入 honk 包（核心不预编译，用户自行 honk-install）
#
# 用法: inject-honk.sh <openwrt-tree> <repo-root>
#   openwrt-tree : TYFZA1 的 sources/openwrt 目录
#   repo-root    : 本壳仓库根目录（提供 package/honk 源文件）
#
# 做三件事：
#   1. 把 honk 包（init/config/install/Makefile/honk-install）复制到源码树 package/honk
#      —— honk-core 二进制不进固件，用户在路由器上执行 honk-install 自行下载更新
#   2. 使用本仓库的轻量 luci-app-honk（跳转 full 内置面板）
#   3. 修正 config.dae 的 ui 为 embedded（full 变体必须配对，否则 Web 面板打不开）
set -euo pipefail

TREE="${1:?usage: inject-honk.sh <openwrt-tree> <repo-root>}"
ROOT="${2:?usage: inject-honk.sh <openwrt-tree> <repo-root>}"

echo "[inject-honk] 源码树: $TREE"
echo "[inject-honk] 模式: 核心不预编译，用户自行 honk-install 更新"

# --- 1. 复制 honk 包源文件 -------------------------------------------------
PKG="$TREE/package/honk"
mkdir -p "$PKG/files"
cp -f "$ROOT/package/honk/Makefile"             "$PKG/Makefile"
cp -f "$ROOT/package/honk/files/honk.init"      "$PKG/files/honk.init"
cp -f "$ROOT/package/honk/files/honk.config"    "$PKG/files/honk.config"
cp -f "$ROOT/package/honk/files/honk.uci-defaults" "$PKG/files/honk.uci-defaults"
cp -f "$ROOT/package/honk/files/config.dae"     "$PKG/files/config.dae"
cp -f "$ROOT/package/honk/files/honk-install"   "$PKG/files/honk-install"

# TYFZA1 feed 没有 luci-app-honk，使用本仓库的轻量版（跳转 full 内置面板）
rm -rf "$TREE/package/luci-app-honk"
cp -a "$ROOT/package/luci-app-honk" "$TREE/package/luci-app-honk"

# --- 2. config.dae ui -> embedded ----------------------------------------
if grep -qE "ui:[[:space:]]*'/etc/honk/data/doona-lite'" "$PKG/files/config.dae"; then
	sed -i "s|ui:[[:space:]]*'/etc/honk/data/doona-lite'|ui: 'embedded'|" "$PKG/files/config.dae"
	echo "[inject-honk] config.dae ui -> embedded"
fi

# --- 3. 去掉 TYFZA1 feed 里不存在的 v2ray geodata 依赖 -------------------
# full 核心内置 UI，默认配置也是全部直连，不依赖 geoip/geosite.dat。
python3 - "$PKG/Makefile" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
s = s.replace(' +v2ray-geoip +v2ray-geosite', '', 1)
s = s.replace('\t$(LN) ../v2ray/geoip.dat $(1)/usr/share/honk/geoip.dat\n', '', 1)
s = s.replace('\t$(LN) ../v2ray/geosite.dat $(1)/usr/share/honk/geosite.dat\n', '', 1)
open(p, 'w', encoding='utf-8').write(s)
PY
echo "[inject-honk] 已移除 v2ray-geoip/geosite 依赖（核心由用户 honk-install 安装）"

echo "[inject-honk] 完成（honk-core 未预编译，需在路由器运行 honk-install）"
