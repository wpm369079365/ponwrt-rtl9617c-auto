# TYFZA1 固件自动构建（壳仓库）

CI 每次拉取 [`crysister/rtl9617c-immortalwrt`](https://github.com/crysister/rtl9617c-immortalwrt) 最新源码（完整 ImmortalWrt 树，Linux 6.18），现场注入定制插件后编译、发 Release。

## 机型变体

| profile | 网口 | 说明 |
|---|---|---|
| `tianyi_tyfza1_4ge`（默认） | 4× 内部千兆 PHY | **无外置 RTL8221B 2.5G 口**；DTS 里的 `port@6 2500base-x` 是内部 FTTR 串联口 `fttr0`，不是面板网口 |
| `tianyi_tyfza1_4ge_asic` | 同上 | FTTR 侧为 ASIC（非 FPGA）版本 |

手动触发时可在 `profile` 下拉框切换。定时构建固定用默认 4GE。

旧上游 `LeoooChen/PonWRT-TYFZA1` 只有 2.5G 变体（phy4 外置 HSGMII RTL8221B），无 2.5G 口的机器不适用。新上游的根分区为 `ubi_device`（约 245MiB），`fit`/`factory`/`rootfs_data` 同处 UBI，标准 `sysupgrade.itb`，不受旧生态 32MiB rootfs 上限约束。

## 两个插件变体

| 变体 | 插件 | 说明 |
|---|---|---|
| `openclash` | openclash + kms(vlmcsd) + ddns + openlist | 保留 RTL9617C 原生 PON/WiFi 硬件卸载 |
| `honk` | honk 框架 + kms + ddns + openlist | **直连流量走硬件 flow offload**，代理流走 CPU；关闭 honk 完全恢复原厂 |

## honk 变体的关键设计

1. **核心不预编译**：固件只含 honk 框架、LuCI 面板与 `honk-install`。首次使用在路由器执行 `honk-install` 下载 full 核心（含 eBPF + 内嵌 UI），之后可随时自行更新。这样避免把 30MiB 级二进制塞进镜像，也绕开编译期下载静态二进制的失败点。
2. **UI 配对修复**：`config.dae` 的 `ui` 设为 `embedded`，否则 9527 面板打不开。
3. **直连走加速的门控**：`honk-ppe-gate.sh` 三态（enable/disable/sync）：
   - honk 运行时，只放行 `mark & 0xc8000000 == 0x40000000`（honk 打的直连标记）的 established 流进硬件 flowtable；
   - 关闭 honk 时刷回原厂规则，所有 established TCP/UDP 直接进硬件，**不残留任何 honk mark 判断**；
   - firewall 重载时自动 `sync`，防止状态错位。
4. **依赖精简**：本地 `package/honk` 已去掉 `v2ray-geoip` / `v2ray-geosite` 依赖（默认全直连配置不依赖 geodata）。

## 插件来源

新上游 `feeds.conf.default` 自带固定 SHA 的 `immortalwrt/packages` + `immortalwrt/luci`（含 openclash / openlist / vlmcsd），以及 `crysister/rtl9617c-packages` + `rtl9617c-toys`。`ddns` 来自 packages feed。honk / luci-app-honk 由本仓库 `scripts/inject-honk.sh` 注入。

## 构建触发

- 手动：`workflow_dispatch`，可指定上游 ref 与机型 profile
- 定时：每天北京时间 03:30 检查
- push：改本仓库 main 触发

## 参考的构建模板

- `crysister/Actions-OpenWrt-AN758X` → `.github/workflows/build-ponwrt.yml`：同作者生产级 CI（feeds、defconfig、产物收集、release）
- `crysister/AutoBuildImmortalWrt`：通用 ImmortalWrt 云端构建模板
- `rothdren-lion/gwrt-immortalwrt` → `gwrt-mk-tyfza1-config.sh`：同为 RTL9617C/TYFZA1 的配置生成脚本，设备符号 `CONFIG_TARGET_DEVICE_rtl9617c_generic_DEVICE_*` 即由此确认

## 已知风险

- honk 的 eBPF 分流与 RTL9617C 硬件 flow offload 的协作需真机验证；若分流失效，兜底方案是让无线来源的流不走硬件 flowtable。
- 4GE 与 4GE ASIC 的 DTS 不同（FPGA 版带 `cane-fttr-fpga` 节点）。刷机前请备份原厂 PON/校准数据，并确认自己硬件版本。
