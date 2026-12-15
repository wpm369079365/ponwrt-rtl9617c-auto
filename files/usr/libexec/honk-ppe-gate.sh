#!/bin/sh
# Honk (eBPF) 与 RTL9617C FE 硬件 flow offload 共存精确门控脚本
#
# 三态：
#   enable  - honk 正常运行时：只让打了直连标记(0x40000000)的流进硬件 flowtable，
#             代理流/未标记流一律 return 回 CPU 交给 honk，避免绕过分流
#   disable - honk 关闭时：恢复原厂行为，所有 established TCP/UDP 直接进硬件，
#             不残留任何 honk mark 判断（关键：关闭 honk 必须完全回归正常）
#   sync    - 按 pidof honk-core 自动对齐，供 firewall reload 时调用
#
# TYFZA1 用官方原版 firewall4（没有 AN7581 那种预置 offload_ft 链的补丁），
# 因此本脚本在运行时自行建链并接管 forward 链的 flow offload 规则，
# 不依赖特定 firewall4 模板结构。
MODE="${1:-sync}"
FLAG_FILE="/var/run/honk-ppe-gate"

if [ "$MODE" = "sync" ]; then
	if pidof honk-core >/dev/null 2>&1; then
		MODE="enable"
	else
		MODE="disable"
	fi
fi

if [ "$MODE" = "enable" ]; then
	touch "$FLAG_FILE"
else
	rm -f "$FLAG_FILE"
fi

# 幂等建立 offload_ft 链并让 forward 链 jump 到它。
# 若已接管（forward 链里有 jump offload_ft）则跳过。
ensure_chain() {
	nft list chain inet fw4 offload_ft >/dev/null 2>&1 || {
		nft add chain inet fw4 offload_ft 2>/dev/null || return 1
	}
	if nft list chain inet fw4 forward 2>/dev/null | grep -q 'jump offload_ft'; then
		return 0
	fi
	# 找到原厂 flow offload 规则并删除（用 handle，避免误删其他规则）
	handle=$(nft -a list chain inet fw4 forward 2>/dev/null \
		| grep -E 'flow (add|offload) @ft' \
		| sed -E 's/.*# handle ([0-9]+).*/\1/' | head -n 1)
	[ -n "$handle" ] && nft delete rule inet fw4 forward handle "$handle" 2>/dev/null
	# 在 forward 链首插入 jump（优先于后续规则）
	nft insert rule inet fw4 forward position 0 jump offload_ft 2>/dev/null
}

ensure_chain || exit 0

if [ "$MODE" = "enable" ]; then
	nft -f - <<'NFT'
flush chain inet fw4 offload_ft
add rule inet fw4 offload_ft meta l4proto != { tcp, udp } return
add rule inet fw4 offload_ft ct state != established return
add rule inet fw4 offload_ft meta l4proto { tcp, udp } th dport { 53, 853 } return
add rule inet fw4 offload_ft meta l4proto { tcp, udp } th sport { 53, 853 } return
add rule inet fw4 offload_ft meta mark & 0xc8000000 != 0x40000000 return
add rule inet fw4 offload_ft counter comment "honk-offload-hits"
add rule inet fw4 offload_ft flow add @ft comment "honk-gate"
NFT
else
	nft -f - <<'NFT'
flush chain inet fw4 offload_ft
add rule inet fw4 offload_ft meta l4proto != { tcp, udp } return
add rule inet fw4 offload_ft ct state != established return
add rule inet fw4 offload_ft meta l4proto { tcp, udp } th dport { 53, 853 } return
add rule inet fw4 offload_ft meta l4proto { tcp, udp } th sport { 53, 853 } return
add rule inet fw4 offload_ft counter comment "default-offload-hits"
add rule inet fw4 offload_ft flow add @ft comment "default-gate"
NFT
fi
