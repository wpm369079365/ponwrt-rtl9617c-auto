#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part1.sh
# Description: RTL9617C OpenWrt DIY script part 1（在 feeds update 之前运行，cwd = openwrt 根目录）
#
# 本仓库（Actions-OpenWrt-RTL9617C）用途：
#   基于 crysister/rtl9617c-immortalwrt 编译固件，当前插件组合：
#     - RTL9617C 全套原生 PON / PE / QoS-v2 / FXS(H.248) / IPTV v2（来自 feeds/rtl9617c）
#     - BeeconMini 自组网 AC 插件 bxplug（istoreos/istore-repo 预编译 aarch64 ipk）
#     - MaoFan 主题 4 包（huladabang/luci-theme-maofan）
#     - 已移除：ddns / homeproxy / KMS / OpenList / OpenClash / frpc / zerotier / gecoosac 等
#

set -o pipefail

# ---------------------------------------------------------
# 上游 taurus 改名兼容层（2026-12-22 crysister d9d93162b7）
#
# 上游把 target/linux/rtl9617c 改名为 target/linux/taurus，
# 目标符号 CONFIG_TARGET_rtl9617c -> CONFIG_TARGET_taurus。
# 本仓库 openwrt-builder.yml 按用户要求保持原样，硬编码了 rtl9617c
# 符号与校验；这里在 feeds update 之前把上游 target 映射回 rtl9617c，
# 使工作流无需改动即可继续用最新上游源码构建。
#   - 仅改目录名与 BOARD 符号，不改 DTS / 驱动 / 设备定义
#   - 同步改 config/Config-kernel.in 中 3 处 TARGET_taurus 条件
#   - 幂等：已是 rtl9617c 时跳过
# ---------------------------------------------------------
if [ -d "target/linux/taurus" ] && [ ! -d "target/linux/rtl9617c" ]; then
  mv target/linux/taurus target/linux/rtl9617c
  sed -i 's/^BOARD:=taurus$/BOARD:=rtl9617c/' target/linux/rtl9617c/Makefile
  sed -i 's/\bTARGET_taurus\b/TARGET_rtl9617c/g' config/Config-kernel.in
  echo "✅ 上游 target/linux/taurus 已兼容映射回 rtl9617c（BOARD 与内核条件同步）"
fi

echo "=========================================="
echo "拉取可选插件 (diy-part1.sh - RTL9617C)"
echo "=========================================="

# 修复 crysister/rtl9617c-immortalwrt 上游 image/Makefile 中的包名拼写错误：
# net/conntrack-tools 只产出 conntrack / conntrackd，没有名为 conntrack-tools 的包，
# 在 PER_DEVICE_ROOTFS=y 下会导致最后 apk 组装 rootfs 报 "conntrack-tools (no such package)"。
IMG_MK="target/linux/rtl9617c/image/Makefile"
if [ -f "$IMG_MK" ] && grep -qw 'conntrack-tools' "$IMG_MK"; then
  sed -i 's/\bconntrack-tools\b/conntrack/g' "$IMG_MK"
  echo "✅ 已修正 $IMG_MK 中的 conntrack-tools -> conntrack"
fi

PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

clone() {  # clone <url> <dir> [branch]
  local url="$1" dir="$2" br="$3"
  [ -d "$dir" ] && { echo "已存在，跳过: $dir"; return 0; }
  echo "--- git clone $url -> $dir ---"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" 2>&1 | tail -3
  else
    git clone --depth 1 "$url" "$dir" 2>&1 | tail -3
  fi
  if [ -d "$dir" ]; then
    echo "✅ 克隆成功: $dir"
    return 0
  fi
  echo "::error::克隆失败: $url"
  return 1
}

# ---------------------------------------------------------
# FTTR feeds（设备：天邑 TYFZA1 / RTL9617C）
#
# 1) fengUi/PonWRT-TYFZA1-FTTR：只保留 tyfza1-fttr-olt（当前默认关闭，
#    留着方便切换）。它与下面两个包都会装 luci-app-fttr.json，不能同时开；
#    其余 4 个目录要么不是独立 OpenWrt 包，要么与新 feed 同名，全部清掉。
# 2) LazuliKao/openwrt-fttr @ feat/tianyi-tyfza1：Rust 后端 + TYFZA1 FPGA 驱动
# 3) crysister/luci-app-rtl9617c-fttr @ package：配套 LuCI 控制中心
# 这两个分支正是 crysister/rtl9617c-packages 里的子模块指向版本。
# ---------------------------------------------------------
FTTR_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr-feed"
if [ ! -d "$FTTR_FEED" ]; then
  if ! clone https://github.com/fengUi/PonWRT-TYFZA1-FTTR.git "$FTTR_FEED" main; then
    echo "::error::FTTR feed 源码拉取失败"
    exit 1
  fi
fi
if [ -d "$FTTR_FEED/fttr" ]; then
  rm -rf "$FTTR_FEED/fttr/luci-app-fttr-src" \
         "$FTTR_FEED/fttr/tyfza1-fttr-ni" \
         "$FTTR_FEED/fttr/luci-app-fttr" \
         "$FTTR_FEED/fttr/openwrt-fttr"
  if ! grep -q 'src-link fttr ' feeds.conf.default; then
    echo "src-link fttr $FTTR_FEED/fttr" >> feeds.conf.default
    echo "✅ 已追加 FTTR feed: $FTTR_FEED/fttr"
  fi
  echo "   FTTR 可用包: $(find "$FTTR_FEED/fttr" -mindepth 1 -maxdepth 1 -type d -printf '%f ' 2>/dev/null)"
else
  echo "::error::$FTTR_FEED/fttr 不存在，FTTR feed 未添加"
  exit 1
fi

FTTR_CORE_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr_core-feed"
# 上游 rtl9617c-packages 已把 openwrt-fttr 子模块分支从 feat/tianyi-tyfza1
# 切到 main（TYFZA1 优化已合入 main 并带安全加固），这里跟随保持一致。
if ! clone https://github.com/LazuliKao/openwrt-fttr.git "$FTTR_CORE_FEED" main; then
  echo "::error::openwrt-fttr (main) 拉取失败"
  exit 1
fi
if [ -f "$FTTR_CORE_FEED/fttr/Makefile" ] && [ -f "$FTTR_CORE_FEED/tyfza1-cane-fpga/Makefile" ]; then
  if ! grep -q 'src-link fttr_core ' feeds.conf.default; then
    echo "src-link fttr_core $FTTR_CORE_FEED" >> feeds.conf.default
    echo "✅ 已追加 FTTR core feed: $FTTR_CORE_FEED"
  fi
else
  echo "::error::openwrt-fttr 缺少 fttr/Makefile 或 tyfza1-cane-fpga/Makefile"
  exit 1
fi

FTTR_LUCI_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr_luci-feed"
if ! clone https://github.com/crysister/luci-app-rtl9617c-fttr.git "$FTTR_LUCI_FEED" package; then
  echo "::error::luci-app-rtl9617c-fttr (package) 拉取失败"
  exit 1
fi
if [ -f "$FTTR_LUCI_FEED/Makefile" ]; then
  if ! grep -q 'src-link fttr_luci ' feeds.conf.default; then
    echo "src-link fttr_luci $FTTR_LUCI_FEED" >> feeds.conf.default
    echo "✅ 已追加 FTTR LuCI feed: $FTTR_LUCI_FEED"
  fi
else
  echo "::error::$FTTR_LUCI_FEED/Makefile 不存在"
  exit 1
fi

# ---------------------------------------------------------
# 插件开关（2026-12-26 精简：仅 BeeconMini 自组网 AC 插件 bxplug）
#   ddns / homeproxy / KMS(vlmcsd) / openlist 全部关闭；
#   honk / openclash / gecoosac / zerotier / filebrowser / pkg-installer /
#   squishybird 也全部关闭。
# ---------------------------------------------------------
ADD_GECOOSAC=false       # 集客 AC（不需要）
ADD_HOMEPROXY=false      # 已移除
ADD_ZEROTIER_LUCI=false  # 不需要
ADD_OPENCLASH=false      # 不需要
ADD_PASSWALL2=false
ADD_MOSDNS=false
ADD_LUCKY=false

echo "✅ 精简变体：仅 BeeconMini(bxplug) + 光猫原生功能 + MaoFan 主题"

USES_IMMORTAL_LUCI=false
if [ -f feeds.conf.default ] && grep -qi 'immortalwrt/luci' feeds.conf.default; then
  USES_IMMORTAL_LUCI=true
  echo "ℹ️ 检测到上游 feeds 使用 immortalwrt/luci（自带 homeproxy / zerotier LuCI）"
fi

# ---------------------------------------------------------
# MaoFan 主题 + 家庭网络仪表盘（huladabang/luci-theme-maofan）
# packages/ 下 4 个标准 OpenWrt 包：luci-theme-maofan / luci-app-maofan /
# maofan-data / maofan-stun。Makefile 用 $(TOPDIR)/rules.mk，直接放 package/custom。
# ---------------------------------------------------------
MAOFAN_TMP="${GITHUB_WORKSPACE:-$PWD}/maofan-theme-src"
if clone https://github.com/huladabang/luci-theme-maofan.git "$MAOFAN_TMP" main; then
  for mpkg in luci-theme-maofan luci-app-maofan maofan-data maofan-stun; do
    rm -rf "$PKG_DIR/$mpkg"
    if [ -d "$MAOFAN_TMP/packages/$mpkg" ] && [ -f "$MAOFAN_TMP/packages/$mpkg/Makefile" ]; then
      cp -r "$MAOFAN_TMP/packages/$mpkg" "$PKG_DIR/$mpkg"
      echo "✅ 已注入 MaoFan 包: $mpkg"
    else
      echo "::error::MaoFan 包缺失或结构变化: $mpkg"
      exit 1
    fi
  done
  rm -rf "$MAOFAN_TMP/.git"
else
  echo "::error::MaoFan 主题源码拉取失败"
  exit 1
fi

# ---------------------------------------------------------
# BeeconMini 自组网 AC 插件（bxplug，aarch64_cortex-a53 预编译 ipk）
# 来源：istoreos/istore-repo（linkease/istore-repo 已迁移至此）
#   bin/packages/aarch64_cortex-a53/nas/bxplug_<ver>_aarch64_cortex-a53.ipk
# 该 ipk 自带 LuCI 控制器与页面（controller/beeconmini.lua + view/beeconmini/*），
# 解出 data.tar.gz 打入 rootfs 即可；依赖 libc/uci，界面需 luci-compat +
# luci-lua-runtime（均已在 configs/rtl9617c.config 显式启用）。
# ---------------------------------------------------------
BX_DIR="$PKG_DIR/bxplug"
mkdir -p "$BX_DIR"
BX_API="https://api.github.com/repos/istoreos/istore-repo/contents/bin/packages/aarch64_cortex-a53/nas"
BX_FILE=$(curl -fsSL --retry 3 "$BX_API" 2>/dev/null \
  | grep -oE 'bxplug_[0-9]+\.[0-9]+\.[0-9]+(-[0-9]+)?_aarch64_cortex-a53\.ipk' \
  | sort -V | tail -n 1 || true)
BX_VER=$(printf '%s' "$BX_FILE" | sed -nE 's/^bxplug_([0-9]+\.[0-9]+\.[0-9]+(-[0-9]+)?_aarch64_cortex-a53\.ipk)$/\1/p')
if [ -z "$BX_FILE" ]; then
  BX_VER="2.0.12"
  BX_FILE="bxplug_${BX_VER}_aarch64_cortex-a53.ipk"
  echo "::warning::istore-repo API 未返回 bxplug，回退固定版本 $BX_VER"
fi
BX_URL="https://github.com/istoreos/istore-repo/raw/refs/heads/main/bin/packages/aarch64_cortex-a53/nas/$BX_FILE"
curl -fsSL --retry 3 -o "$BX_DIR/$BX_FILE" "$BX_URL" \
  || { echo "::error::下载 BeeconMini bxplug 失败: $BX_URL"; exit 1; }
# istore-repo 的 ipk 实际是 gzip 压缩的 tar（内含 debian-binary / data.tar.gz / control.tar.gz），
# 不是传统 ar 归档，故同时接受 !<arch> 与 gzip 魔数 1f8b。
BX_MAGIC=$(od -An -tx1 -N2 "$BX_DIR/$BX_FILE" | tr -d ' \n')
BX_AR=$(head -c 8 "$BX_DIR/$BX_FILE" 2>/dev/null | tr -d '\0')
if [ "$BX_MAGIC" != "1f8b" ] && [ "$BX_AR" != '!<arch>' ]; then
  echo "::error::$BX_FILE 不是有效 ipk（magic=$BX_MAGIC，下载内容异常）"
  exit 1
fi
cat << EOF > "$BX_DIR/Makefile"
include \$(TOPDIR)/rules.mk

PKG_NAME:=bxplug
PKG_VERSION:=${BX_VER}
PKG_RELEASE:=1
BX_IPK:=\$(CURDIR)/${BX_FILE}

include \$(INCLUDE_DIR)/package.mk

define Package/bxplug
  SECTION:=net
  CATEGORY:=Network
  TITLE:=BeeconMini AC (self-organizing network)
  DEPENDS:=+uci +luci-compat +luci-lua-runtime
endef

define Package/bxplug/description
  BeeconMini AC controller (prebuilt aarch64_cortex-a53 ipk, includes LuCI UI).
endef

define Build/Compile
endef

define Package/bxplug/install
	\$(INSTALL_DIR) \$(1)
	tar -xzOf \$(BX_IPK) ./data.tar.gz | tar -C \$(1) -xzf -
endef

\$(eval \$(call BuildPackage,bxplug))
EOF
echo "✅ 已注入 BeeconMini bxplug 包: $BX_FILE"

# ---------------------------------------------------------
# homeproxy（immortalwrt/homeproxy：UI + 守护进程，依赖 +sing-box）
# Makefile 原生使用 include $(TOPDIR)/feeds/luci/luci.mk，可直接放 package/custom
# ---------------------------------------------------------
if [ "$ADD_HOMEPROXY" = "true" ]; then
  if [ "$USES_IMMORTAL_LUCI" = "true" ]; then
    echo "⏭️ 跳过 clone homeproxy（immortalwrt/luci feed 已自带，避免重名包冲突）"
  else
    if ! clone https://github.com/immortalwrt/homeproxy "$PKG_DIR/luci-app-homeproxy" master; then
      echo "::error::luci-app-homeproxy 拉取失败，后续 defconfig 会静默剔除该包"
      exit 1
    fi
    if [ ! -f "$PKG_DIR/luci-app-homeproxy/Makefile" ]; then
      echo "::error::$PKG_DIR/luci-app-homeproxy/Makefile 不存在，包无法被索引"
      exit 1
    fi
    rm -rf "$PKG_DIR/luci-app-homeproxy/.git"
    echo "✅ 已就绪: luci-app-homeproxy"
  fi
fi

# ---------------------------------------------------------
# luci-app-zerotier（官方 OpenWrt luci 无此包，从 immortalwrt/luci 稀疏拉取）
# ⚠ 必须将 Makefile 里的 `include ../../luci.mk` 改为 `include $(TOPDIR)/feeds/luci/luci.mk`
# ---------------------------------------------------------
if [ "$ADD_ZEROTIER_LUCI" = "true" ]; then
  if [ "$USES_IMMORTAL_LUCI" = "true" ]; then
    echo "⏭️ 跳过 clone luci-app-zerotier（immortalwrt/luci feed 已自带，避免重名包冲突）"
  else
    ZT_TMP="$(mktemp -d)/immortal-luci"
    echo "--- sparse clone immortalwrt/luci applications/luci-app-zerotier ---"
    if git clone --depth 1 --filter=blob:none --sparse -b master https://github.com/immortalwrt/luci "$ZT_TMP" 2>&1 | tail -3 \
       && git -C "$ZT_TMP" sparse-checkout set applications/luci-app-zerotier \
       && [ -f "$ZT_TMP/applications/luci-app-zerotier/Makefile" ]; then
      rm -rf "$PKG_DIR/luci-app-zerotier"
      cp -r "$ZT_TMP/applications/luci-app-zerotier" "$PKG_DIR/luci-app-zerotier"
      sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|' "$PKG_DIR/luci-app-zerotier/Makefile"
      if grep -q '\.\./\.\./luci\.mk' "$PKG_DIR/luci-app-zerotier/Makefile"; then
        echo "::error::luci-app-zerotier Makefile 里的 ../../luci.mk 替换失败"
        exit 1
      fi
      echo "✅ 已就绪: luci-app-zerotier（luci.mk 路径已修正）"
    else
      echo "::error::luci-app-zerotier 拉取失败"
      rm -rf "$ZT_TMP"
      exit 1
    fi
    rm -rf "$ZT_TMP"
  fi
fi

# ---------------------------------------------------------
# passwall2
# ---------------------------------------------------------
if [ "$ADD_PASSWALL2" = "true" ]; then
  clone https://github.com/Openwrt-Passwall/openwrt-passwall2 "$PKG_DIR/openwrt-passwall2" main
  clone https://github.com/xiaorouji/openwrt-passwall-packages "$PKG_DIR/openwrt-passwall-packages" main
fi

# ---------------------------------------------------------
# openclash
# ---------------------------------------------------------
if [ "$ADD_OPENCLASH" = "true" ]; then
  echo "::warning::OpenClash 会触发 Ruby/Rust 编译，耗时极长"
  clone https://github.com/vernesong/OpenClash "$PKG_DIR/OpenClash" master
  mv "$PKG_DIR/OpenClash/luci-app-openclash" "$PKG_DIR/luci-app-openclash" 2>/dev/null
  rm -rf "$PKG_DIR/OpenClash"
fi

# ---------------------------------------------------------
# mosdns
# ---------------------------------------------------------
if [ "$ADD_MOSDNS" = "true" ]; then
  MD_TMP="$(mktemp -d)/mosdns"
  if clone https://github.com/sbwml/luci-app-mosdns "$MD_TMP" v5 \
     && [ -f "$MD_TMP/luci-app-mosdns/Makefile" ]; then
    rm -rf "$PKG_DIR/luci-app-mosdns" "$PKG_DIR/geo2txt"
    cp -r "$MD_TMP/luci-app-mosdns" "$PKG_DIR/"
    if [ -f "$MD_TMP/geo2txt/Makefile" ]; then
      cp -r "$MD_TMP/geo2txt" "$PKG_DIR/"
      echo "✅ 已拷贝: geo2txt（luci-app-mosdns 依赖）"
    fi
    echo "✅ 已拷贝: luci-app-mosdns（本体用 feeds）"
  else
    echo "::error::luci-app-mosdns 拉取失败或结构变化"
  fi
  rm -rf "$MD_TMP"
fi

# --- lucky ---
if [ "$ADD_LUCKY" = "true" ]; then
  clone https://github.com/sirpdboy/luci-app-lucky "$PKG_DIR/luci-app-lucky" main
fi

# ---------------------------------------------------------
# gecoosac（集客 AC 控制器，laipeng668 的 JS 增强版）
# ---------------------------------------------------------
if [ "$ADD_GECOOSAC" = "true" ]; then
  GECO_TMP="$(mktemp -d)/gecoosac"
  if clone https://github.com/laipeng668/luci-app-gecoosac "$GECO_TMP" main \
     && [ -f "$GECO_TMP/gecoosac/Makefile" ] \
     && [ -f "$GECO_TMP/luci-app-gecoosac/Makefile" ] \
     && [ -f "$GECO_TMP/LICENSE" ]; then
    rm -rf "$PKG_DIR/gecoosac" "$PKG_DIR/luci-app-gecoosac"
    cp -r "$GECO_TMP/gecoosac" "$PKG_DIR/"
    cp -r "$GECO_TMP/luci-app-gecoosac" "$PKG_DIR/"

    cp -f "$GECO_TMP/LICENSE" "$PKG_DIR/gecoosac/LICENSE"
    sed -i 's|\.\./LICENSE|$(CURDIR)/LICENSE|' "$PKG_DIR/gecoosac/Makefile"
    if grep -q '\.\./LICENSE' "$PKG_DIR/gecoosac/Makefile"; then
      echo "::error::gecoosac Makefile 里的 ../LICENSE 没替换成功，上游结构可能变了"
      exit 1
    fi

    echo "   gecoosac 版本: $(grep -m1 '^PKG_VERSION' "$PKG_DIR/gecoosac/Makefile" 2>/dev/null)"
  else
    echo "::error::gecoosac 拉取失败或仓库结构变化（需要 gecoosac/ 与 luci-app-gecoosac/ 两个子目录）"
    exit 1
  fi
  rm -rf "$GECO_TMP"
fi

# ---------------------------------------------------------
# 校验：默认开启的插件必须拉到，否则 defconfig 会静默剔除
# ---------------------------------------------------------
if [ ! -f "$BX_DIR/Makefile" ]; then
  echo "::error::bxplug Makefile 未生成，config 里的 CONFIG_PACKAGE_bxplug=y 会被 defconfig 剔除"
  exit 1
fi

if [ "$ADD_GECOOSAC" = "true" ]; then
  for d in gecoosac luci-app-gecoosac; do
    if [ ! -f "$PKG_DIR/$d/Makefile" ]; then
      echo "::error::$d 未拉到，config 里的 =y 会被 defconfig 剔除"
      exit 1
    fi
  done
fi

if [ "$USES_IMMORTAL_LUCI" != "true" ]; then
  if [ "$ADD_HOMEPROXY" = "true" ] && [ ! -f "$PKG_DIR/luci-app-homeproxy/Makefile" ]; then
    echo "::error::luci-app-homeproxy 未拉到"
    exit 1
  fi
  if [ "$ADD_ZEROTIER_LUCI" = "true" ] && [ ! -f "$PKG_DIR/luci-app-zerotier/Makefile" ]; then
    echo "::error::luci-app-zerotier 未拉到"
    exit 1
  fi
fi

echo "=========================================="
echo "diy-part1.sh 完成"
echo "=========================================="
