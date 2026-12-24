#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part2.sh
# Description: RTL9617C OpenWrt DIY script part 2（在 .config 加载之后运行，cwd = openwrt 根目录）
#
#   1) 时区 Asia/Shanghai (CST-8)
#   2) 校验 files/ 已正确合并（MaoFan uci-defaults / IPTV 列表），并校验 IPTV 列表内容
#   3) QoS 插件显示名去 V2 后缀（智能硬件流控 v2 -> 智能硬件流控）
#   4) rust bootstrap LLVM CI 404 修复
#
# 本仓库原则：**除下面这几项，其余全部保持 ponwrt 上游默认**。
#   - 不改默认 LAN 地址（上游 192.168.1.1）
#   - 不改主机名（上游 OpenWrt）
#   - 不改主题（由 files/etc/uci-defaults/99-maofan-default 首次开机切到 MaoFan）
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
# 2. 校验 files/ 已正确合并进源码树（workflow 的 cp -a 合并）
#    ⚠ 2026-12-24 踩坑：之前用 `mv files openwrt/files`，但上游源码树已有
#      files/（含 www/），结果被塞成 openwrt/files/files/...，
#      MaoFan uci-defaults 与 IPTV 列表全都没进固件（主题仍是 bootstrap）。
#    这里硬校验，避免再次静默丢失。
# ---------------------------------------------------------
for f in files/etc/uci-defaults/99-maofan-default files/www/iptv.m3u8; do
  if [ ! -f "$f" ]; then
    echo "::error::$f 不存在 —— files/ 未正确合并（检查 workflow 的 files 合并步骤）"
    exit 1
  fi
done
if ! grep -q 'mediaurlbase' files/etc/uci-defaults/99-maofan-default; then
  echo "::error::99-maofan-default 内容异常（缺少 mediaurlbase 设置）"
  exit 1
fi
echo "✅ files/ 已合并: $(find files -type f | sort | tr '\n' ' ')"

# IPTV 列表校验：首行必须是 #EXTM3U
IPTV="files/www/iptv.m3u8"
if [ "$(head -n 1 "$IPTV")" = "#EXTM3U" ]; then
  echo "✅ IPTV 列表已带入: /www/iptv.m3u8 ($(grep -c '^#EXTINF' "$IPTV") 个频道, $(wc -c < "$IPTV") 字节)"
else
  echo "::error::$IPTV 首行不是 #EXTM3U，文件可能损坏"
  exit 1
fi

# ---------------------------------------------------------
# 3. QoS v2 显示名去 "v2" 后缀（2026-12-22 用户要求）
#    插件包名/目录仍是 luci-app-rtl9617c-qos-v2（不能改，否则依赖断），
#    只把界面上看到的中文串 "智能硬件流控 v2" 改成 "智能硬件流控"。
#    LuCI 的菜单/页面标题走 i18n：menu.d/*.json 里是英文 msgid
#    "Smart Hardware SQM v2"，运行时按 msgid 查 po -> msgstr 得到中文。
#    所以只改 msgstr 中文串，不动 msgid，i18n 仍能命中。
#    改 zh_Hans 的 .po 即可，编译 luci-i18n-...-zh-cn 时会重新生成 .lmo。
# ---------------------------------------------------------
QOS_PO="$(find feeds -path '*luci-app-rtl9617c-qos-v2*' -name 'rtl9617c-qos-v2.po' -path '*zh_Hans*' 2>/dev/null | head -n1)"
if [ -n "$QOS_PO" ]; then
  # 只替换 msgstr（中文行），避免碰到 msgid 英文行导致翻译失配
  sed -i 's/msgstr "智能硬件流控 v2"/msgstr "智能硬件流控"/' "$QOS_PO"
  # 页面内其它带 v2 的中文串一并去掉后缀（长句里的 "智能硬件流控 v2"）
  sed -i 's/智能硬件流控 v2/智能硬件流控/g' "$QOS_PO"
  echo "✅ QoS 显示名已去 V2 后缀: $QOS_PO"
else
  echo "::warning::未找到 qos-v2 的 zh_Hans 语言包，界面名称保持默认（智能硬件流控 v2）"
fi

# ---------------------------------------------------------
# 4. 修复 pinned packages feed 里 rust 包 bootstrap 下载 LLVM 404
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
