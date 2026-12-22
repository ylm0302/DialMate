<div align="center">

# DialMate · 来电伴侣

**一站式 iOS 16 越狱电话增强 · 状态栏定制 · 电池/温控 · 桌面与锁屏工具箱**

*An all-in-one iOS 16 jailbreak enhancement tweak for Phone, Status Bar, Battery, Thermal Control, and SpringBoard.*

![Platform](https://img.shields.io/badge/iOS-16.0%2B-blue?logo=apple)
![Arch](https://img.shields.io/badge/Arch-arm64%20%7C%20arm64e-lightgrey)
![Schemes](https://img.shields.io/badge/Jailbreak-RootHide%20%7C%20Rootless%20%7C%20Rootful-success)
![Version](https://img.shields.io/badge/Version-5.6.31-orange)
![License](https://img.shields.io/badge/License-MIT-green)
[![GitHub Stars](https://img.shields.io/github/stars/ylm0302/DialMate?style=social)](https://github.com/ylm0302/DialMate)

> **⭐ 觉得好用的话，请先在右上角点个 Star 支持作者持续维护与更新！感谢每一位支持开源的朋友。**

<br/>

<img src="assets/screenshot-settings.jpg" alt="DialMate 来电伴侣真机截图（设置主页、双行状态栏时间与实时网速）" width="320"/>

</div>

---

## ✨ 为什么选择 DialMate？

很多人为了实现 **T9 拨号匹配、离线归属地、通话录音、骚扰拦截、状态栏网速/时间、电池详情、彻底关 Wi-Fi/蓝牙、低电量自定义锁屏时间、禁用粘贴提示、通知不亮屏** 等常用功能，往往需要同时安装 8~10 个插件。

**DialMate（来电伴侣）** 将这些高频刚需整合为一套模块化、低开销、按进程按需注入的 Theos 工程：
- 🧩 **精细进程隔离**：主插件仅注入 `MobilePhone` / `SpringBoard` / `InCallService`；温控与设置页增强单独拆分至 `AxsDialMateThermal.dylib`；后台守护增强（`profiled` / `druid`）单独拆分至轻量 `AxsDialMateDaemons.dylib`（不引入 UIKit/Contacts/CallKit 等重框架）。
- 🎛️ **全开关独立可控**：总开关关闭时保持 100% 原生行为，配置采用单源原子写盘（避免 `cfprefsd` 双写覆写导致配置丢失）并实时热重载，支持备份 / 恢复 / 重置（固定路径 `/var/mobile/Documents/DialMate/Backup/DialMate_Backup.plist`）。
- 🛡️ **稳定与安全保护**：所有私有类与 selector 均做运行时存在性与方法签名校验，硬编码放行紧急呼叫与去电，温控模块带电池温度有效性及 `thermalState` 安全回退。
- 🚀 **三环境支持**：支持 **RootHide**、**Rootless**、**Rootful**（`arm64` / `arm64e`）。

---

## 📦 功能总览

“屏蔽越狱检测”已集成工商银行、邮储银行专用修复，分别提供独立开关。使用时需要开启来电伴侣总开关、本页总开关和对应银行的修复开关，同时必须允许对应银行应用注入。更改后完全退出银行应用并重新打开。RootHide 安装脚本会配置工行、邮储的注入开关；卸载主包会恢复安装前的值。新主包替代先前的工行独立修复包，无需另装插件。

专用模块仅处理已适配的越狱检测入口，关闭开关时调用原方法。当前已在 RootHide 设备验收工行 `3.1.60`、邮储 `12.0.1`：主包模块实际命中检测入口，用户确认两家银行提示消失且两个设置开关可见。银行应用更新后需重新验证适配；登录、转账等业务功能未执行。

| 模块 | 核心功能 |
| --- | --- |
| **📞 拨号与通话** | 拨号盘内实时 T9 拼音/简拼/号码匹配（完整匹配优先）；2~6 位智能搜索；可选按键静音与触感；挂断后自动返回桌面；锁屏来电原生「拒绝 / 接听」双按钮 |
| **📍 离线归属地** | 内置离线号段库，支持拨号盘、全屏通话与来电小窗口（Banner）、最近通话列表显示城市/运营商及管家标记；最近通话左侧来电/拨出/未接图标垂直居中对齐，支持三类 `#RRGGBB` 配色自定义与实时预览 |
| **🎙️ 通话录音** | 独立后台守护服务 `AxsDialMateAudioService`（LaunchDaemon）+ LAME MP3 编码；支持全屏通话替换 FaceTime 按钮、来电小窗口名称旁集成录音按钮（单击启停不展开全屏）及可拖拽录音状态浮标（非通话期自动回收窗口） |
| **📳 接通/挂断振动** | 基于 CallKit 状态监测去重，低/中/高三档 Taptic Engine 短振（拨出/来电 × 接通/挂断 4 项独立开关），设置页即时试振 |
| **🚫 号码骚扰拦截** | 直接扫描本地 `/var/mobile/Documents/DialMate/GuardDB/` 下的 `.db` / `.sqlite` / `.sqlite3` 数据库（支持 Apple CallDirectory 及常见第三方结构），7 大分类独立开关、黑白名单、`*` 通配、未知/境外/非联系人拦截、可选拦截通知与独立拦截记录分页 |
| **📊 状态栏增强** | 自定义时间格式（双行 `\n`、农历、时辰、时段、星期、内联电流/温度、分段富文本样式）；实时网速浮层；实时电流/功率/温度浮层（统一/独立坐标滑条）；CPU 频率浮层；自定义运营商与网络标识；自动适配前后台黑白状态栏配色，息屏自动暂停采样 |
| **🔋 电池与省电** | 电池图标手势唤出详情卡片（桌面编辑态自动透传触摸不遮挡右上角「完成」按钮，展示健康度、循环次数、容量、预计充满时间、充电功率/温度、内存/存储/运行时间）；充电电池柔和呼吸显示（自适应百分比/经典电池图层，30fps 限帧低功耗优化）与自定义颜色；锁屏自动低电量（解锁自动还原）；**允许低电量修改锁屏时间**（解除 30 秒限制）；去除低电量弹窗 |
| **🌡️ 性能与温控** | 低温条件下按需放宽 `thermalmonitord` CPU 等级、功率上限与背光软限制（读数异常或高温自动交回系统）；隐藏电池页历史「温度异常曾暂停充电」提示；隐藏非正品/未知部件提醒与设置角标（保留电池容量与维修建议） |
| **🖥️ 桌面、锁屏与系统控制** | 隐藏底部横条 / 翻页小点 / 图标名称 / 更新与测试小点；Dock 与文件夹背景透明；禁用下拉搜索 / 桌面资源库；隐藏锁屏控制中心横条 / 手电筒 / 相机图标；**通知不亮屏**；**零唤醒动画**；**桌面与系统动画加速**（仅 SpringBoard，`0.5x~5.0x` 小数滑条、可选减弱回弹与常规 UIKit 过渡加速，免注销实时生效）；游戏底部手势二次上滑保护；多任务下拉一键清理后台；桌面空白处双击锁屏 / 长按电源菜单（含刷新图标缓存 `uicache`）；控制中心彻底关闭 Wi-Fi / 蓝牙；**禁用粘贴弹窗与顶部提示** |
| **🛡️ 屏蔽越狱检测** | 独立模块 `AxsDialMateJBHide.dylib`，集成工商银行、邮储银行专用修复与独立开关，配合 `AxsDialMateBankJBHideCtl` 自动管理 RootHide 注入配置 |

---

## 🏗️ 工程结构

```text
DialMate/
├── Hooks/
│   ├── AxsDialMateMain.xm                 # 拨号盘 T9 匹配、最近通话样式与拦截分页
│   ├── AxsDialMateCallLocation.xm         # InCallService 通话归属地与双按钮
│   ├── AxsDialMatePhoneRecordTab.xm       # 电话 App 录音入口集成
│   ├── AxsDialMateStatusBar.xm            # 状态栏时间/网速/电池/CPU/锁屏自动低电量
│   ├── AxsDialMateSpringBoard.xm          # 桌面/锁屏外观、低电量弹窗、通知不亮屏、零唤醒动画
│   ├── AxsDialMateAnimation.xm            # 仅 SpringBoard 动画加速（流体弹簧参数/阻尼/UIKit 过渡系数）
│   ├── AxsDialMateSystemOps.xm            # 粘贴弹窗/横幅、彻底关 Wi-Fi/蓝牙、手势保护、低电量锁屏策略
│   ├── AxsDialMateThermal.m               # thermalmonitord 与电池页温控策略
│   ├── AxsDialMateUnknownPart.m           # Preferences 未知部件提示与角标过滤
│   ├── AxsDialMateLowPowerAutoLockPrefs.m # Preferences 解除低电量自动锁定选项禁用
│   ├── AxsDialMateDaemons.m               # profiled / druid 轻量守护进程模块
│   ├── AxsDialMateJBHide.m                # 屏蔽越狱检测模块入口
│   └── AxsDialMateBankJBHide.m            # 工商银行 / 邮储银行专用越狱检测修复
├── Sources/                               # 归属地库、拦截引擎、电池采集、网速、时间格式化、录音存储等
├── AxsDialMatePrefs/                      # PreferenceLoader 设置面板（多分类子页 + 自定义滑条 + 备份恢复）
├── AxsDialMateAudioService/               # 通话录音后台服务（MP3 编码与 uicache 守护执行）
├── AxsDialMateBankJBHideCtl/              # RootHide 银行应用注入配置辅助工具
├── Headers/                               # 私有运行时声明
├── Vendor/                                # libmp3lame 静态库与头文件
├── layout/                                # LaunchDaemon、离线号段库与 DEBIAN 脚本
├── AxsDialMate*.plist                     # 各 dylib 注入过滤配置
├── Makefile / AxsDialMateBuild.mk         # Theos 构建配置
└── build.sh                               # 一键构建脚本（rootful / rootless / roothide / all）
```

---

## 🛠️ 环境要求与编译

- macOS + Xcode 命令行工具
- [Theos](https://theos.dev/)（SDK `16.5`，最低部署 `iOS 16.0`）
- `ldid`、`dpkg-deb`

```bash
git clone https://github.com/ylm0302/DialMate.git
cd DialMate

export THEOS=/opt/theos

# 构建 RootHide 包（默认也可改为 rootless / rootful / all）
./build.sh roothide
```

生成的 `.deb` 安装包位于 `packages/` 目录。

---

## 📲 安装与注意事项

> 如果本插件对你有帮助，下载前别忘了先到 [GitHub 仓库](https://github.com/ylm0302/DialMate) 点一颗 **Star ⭐** 支持一下！

1. 将 `packages/com.nelson.dialmate_*.deb` 通过 Sileo / Zebra 或 `dpkg -i` 安装到越狱设备。
2. 安装后执行 `sbreload`（Respring）；安装脚本会自动通过 `launchctl kickstart -k` 重启 `thermalmonitord`、`profiled` 与 `druid`。
3. 打开「设置 → 来电伴侣」，开启「启用插件」总开关及所需子模块。

> **RootHide 用户特别提示**：
> 「允许低电量修改锁屏时间」与「禁用粘贴顶部横幅」依赖轻量模块 `AxsDialMateDaemons.dylib` 注入 `profiled` 和 `druid`。如果设备启用了 RootHide 系统进程注入白名单（如 `cn.zqbb.inject.system.plist`），请在 RootHide 注入管理中为 `profiled` 与 `druid` 开启注入后重启对应进程或注销桌面。

---

## ❓ 常见问题（FAQ）

<details>
<summary><b>1. 为什么安装了「禁用粘贴提示」后部分 App 仍然弹窗？</b></summary>

iOS 16 存在两种粘贴提示：
- **居中「允许粘贴」系统弹窗**：由 `SpringBoard` 的 `SBUserNotificationAlert`（`_alertSource == "pasted"`）触发；
- **顶部「从 xxx 粘贴」横幅**：由 `druid` 的 `DRPasteAnnouncer`（iOS 17+ `DRRemotePasteAnnouncer`）触发。

DialMate 同时拦截了这两条链路。请确认总开关和「禁用粘贴弹窗与顶部提示」均已开启，且 RootHide 环境已允许注入 `druid`。
</details>

<details>
<summary><b>2. 如何在不开启系统「来电阻止与身份识别」的情况下使用骚扰拦截？</b></summary>

将 `.db` / `.sqlite` / `.sqlite3` 号码库放入 `/var/mobile/Documents/DialMate/GuardDB/`，或在设置页「号码拦截」中点击「复制系统 CallDirectory.db 到目录」，DialMate 会直接本地检索并在响铃阶段拦截。
</details>

<details>
<summary><b>3. 为什么「禁用桌面资源库」切换后没有立刻生效？</b></summary>

该开关影响 SpringBoard 初始化桌面页面结构，切换后请手动注销桌面（Respring）。
</details>

---

## 🙏 致谢与许可

- 本项目主代码采用 **[MIT License](LICENSE)** 开源。
- 通知不亮屏（`SBNCScreenController`）与零唤醒动画（`SBScreenWakeAnimationController`）参考了 [mszhangopopop/sst](https://github.com/mszhangopopop/sst)。
- 低电量修改锁屏时间方案参考了 [brendonjkding/NoLowPowerMode30SecAutoLock](https://github.com/brendonjkding/NoLowPowerMode30SecAutoLock)。
- 粘贴确认弹窗与顶部提示拦截思路参考了 [0xkuj/NoPasteAlerts16](https://github.com/0xkuj/NoPasteAlerts16) 与 [brendonjkding/NoPastedFrom](https://github.com/brendonjkding/NoPastedFrom)。
- 音频 MP3 编码依赖 `Vendor/libmp3lame.a`（[LAME](https://lame.sourceforge.io/)，遵循 LGPL 协议）。
- 内置离线归属地数据文件 `layout/Library/Application Support/DialMate/phonedata` 保留原始数据署名，仅供学习与研究使用，如有版权问题请提交 Issue 联系移除。

---

## ⚠️ 免责声明

本项目仅供 iOS 越狱技术学习、个人设备定制与研究交流使用。请勿将通话录音等功能用于任何违反当地法律法规的场景。使用本插件产生的一切后果由使用者自行承担。

如果这个项目帮到了你，欢迎点个 **Star ⭐** 支持！
