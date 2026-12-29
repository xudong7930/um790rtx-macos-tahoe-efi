# 铭凡 UM790 Pro 黑苹果 —— EFI 备份与重装指南

> 备份时间：2026-12-19 21:29（系统当前处于可正常启动状态）
> 补充：2026-12-26 加入 **780M 限频方案**（解决"风扇常转 / 机器发烫"），见第 10 节与 [`docs/GPU限频与温度监控.md`](docs/GPU限频与温度监控.md)
> 补充：2026-12-26 完成 **AppleVTD 与 Wi-Fi 6（HE/ax）实验**，并移除 boot-arg `-nohe`，见第 11 节
> 补充：2026-12-26 完成 **Wi-Fi 提速实测**（5GHz 改信道 36 + 160MHz，867 → 1170 Mbps），见 11.5
> 补充：2026-12-26 评估 **VCN 硬件解码**，因需关系统卷密封 + 整套 GPU 栈替换，**决定不做**，结论与卡点见第 12 节
> 补充：2026-12-26 移植上游 **PR #74（NVMTLDriver 用户态）+ PR #76（PhxBringup 页表/预算）**，均已安装生效，全程不碰 AuxKC，见第 13 节
> 补充：2026-12-26 定位「开机卡一分钟」真因是 **RTC 读错 + NTP 时钟回跳 5h19m**（与驱动无关），修法见 13.4
> 补充：2026-12-26 移植上游 **PR #85（异步 scanout+VBL 节流）+ #89（BAR0 双缓冲 flip）+ #83（硬件光标）**，并补上 #85 异步路径里缺失的 flip 接入，三项计数均已 1:1 对齐，见第 14 节
> 注意：`PhxAccel`（显示驱动）**实际从 `/Library/Extensions` 加载**，换 `EFI/OC/Kexts` 无效——见 14.2
> 补充：2026-12-26 移植上游 **PR #81（GC 11.0.1 时钟门控 + 空闲降频，跳过 CPPC）+ #88（微秒级 fence 等待）**，`#70` 无需、`#71` 评估后不做，见第 15 节
> 警告：**换 GPU kext 后重启前必须确认上一次 `phxboot` 已跑完**（`tail -3 /var/log/phxboot.log` 出现 `done`），否则会触发它的自杀开关，之后每次开机都跳过全部 arming，桌面变成"画面正常但极卡"的软渲染——见 15.5
> 硬盘：ZHITAI PC005 256GB = macOS / BIWIN NA80H1M40 1TB = Windows 10

---

## 1. 备份清单

| 文件 | 大小 | 说明 |
|---|---|---|
| `OC-EFI-macOS26.7.3-20261226.zip` | 43M | **引导用的完整 EFI**（OC + 27 kext + ACPI + 驱动），解压后直接是 `EFI/` 目录 |
| `OC配置详单.txt` | 6 KB | config.plist 全部关键值的人肉可读版本（kext 顺序/开关/版本、quirks、SMBIOS、boot-args） |
| `SHA256.txt` | — | zip 校验值 |
| `docs/` `scripts/` | — | 780M 限频与温度监控（详见第 10 节） |

zip 的 SHA256：
```
b65390b23c879fc20ef845017c09946e20c8be34ba4c78a1706a26b729eb80a5
```

> **2026-12-26 版本变化**（相对 2026-12-19）：
> - 新增 `PhxEC.kext`（只读 CPU 温度，`com.phx.PhxEC`，Kernel→Add 第 24 条 ON）
> - `PhxBringup.kext` 保持 `Enabled=true`（曾经因 GPU bring-up 崩溃临时关闭过，已恢复）
> - `phxboot.sh` 已打限频补丁（见 `scripts/gpu/phxboot-quiet-gpu.patch`）
> - 已剔除全部 `config.plist.bak.*`（含原机三码）、`EFI/Microsoft`（25 MB Windows 引导残留）、`.DS_Store` 等

---

## 2. 硬件与系统基线

| 项 | 值 |
|---|---|
| CPU | AMD Ryzen 9 7940HS（8C16T） |
| 核显 | Radeon 780M（Metal 3，VRAM 8 GB，4K 3840×2160） |
| 内存 | 48 GB |
| SMBIOS | **MacPro7,1**（Custom） |
| 序列号 | `REPLACE_WITH_YOUR_SERIAL`（必须自己生成） |
| MLB | `REPLACE_WITH_YOUR_MLB`（必须自己生成） |
| SystemUUID | `00000000-0000-0000-0000-000000000000` |
| ROM | `00 00 00 00 00 00` |
| 无线网卡 | Intel AX210（Wi-Fi `en2`，蓝牙 8087:0032） |
| macOS | 26.7.3 / 25G342，内核 25.6.0 |
| SIP | 已关闭（boot-args 带 `amfi=0x80`） |
| FileVault | 关闭 |

> ⚠️ **发布前已把三码（序列号 / MLB / UUID / ROM）全部清空，你拿到手必须自己生成一套**，否则：
> - 序列号非法 → macOS 可能拒绝进入系统或频繁要求重新激活
> - 多台机器共用同一套三码 → iCloud / iMessage / FaceTime 互相踢下线，甚至有封号风险
>
> 生成方法（在任意一台 Mac 上）：
> 1. 下载 [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS)
> 2. 运行 `python3 GenSMBIOS.command` → 选 `3. Generate SMBIOS`
> 3. 机型填 **`MacPro7,1`**，它会给出 Serial / MLB / SystemUUID / MAC
> 4. 把 4 个值填进 `config.plist` 的 `PlatformInfo → Generic`：
>    - `SystemSerialNumber` ← Serial
>    - `MLB` ← Board Serial
>    - `SystemUUID` ← SmUUID
>    - `ROM` ← MAC 转成的 6 字节（用 ProperTree 直接粘 12 位十六进制即可）
> 5. `plutil -lint config.plist` 校验后替换进 ESP

---

## 3. 重装后的恢复步骤

### 3.1 挂载新系统的 ESP

```bash
diskutil list                      # 找到 macOS 盘那个 209.7 MB 的 EFI 分区
sudo diskutil mount disk0s1        # 挂载到 /Volumes/EFI
```

### 3.2 把备份的 EFI 放进去

```bash
cd /Volumes/EFI
cp -R /path/to/解压后的/EFI .      # 覆盖前先确认里面是不是空的新 ESP
ls EFI/OC/config.plist             # 存在即成功
```

目录结构必须是：
```
EFI/
├── APPLE/            # 固件更新相关，可留可删
├── Boot/
│   └── BOOTx64.efi   # 兜底启动器
└── OC/
    ├── ACPI/         # 8 个 SSDT
    ├── Drivers/      # 5 个 efi
    ├── Kexts/        # 24 个 kext（含 2 个空壳）
    ├── Resources/    # OpenCanopy 主题图标
    ├── Tools/
    └── config.plist
```

### 3.3 BIOS 关键设置（AMD 平台，缺一项就可能起不来）

- **Secure Boot：关闭**
- **CSM / Legacy Boot：关闭**（纯 UEFI）
- **Above 4G Decoding：开启**
- **Re-Size BAR Support：开启**（config 里 `ResizeGpuBars = -1` 表示不干预）
- **Fast Boot：关闭**
- **IOMMU：保持开启**（config 用 `DisableIoMapper = true` 处理）
- **XHCI Hand-off：开启**
- **SVM（虚拟化）：可开可关**，与 macOS 无关
- 启动顺序里 **OpenCore 必须排在 Windows Boot Manager 前面**

### 3.4 恢复 Windows 的独立引导（Windows 盘重装后需要重做一次）

Windows 盘（BIWIN 1TB）上已有独立 ESP（`disk1p3`，200 MB）。如果重装了 Windows 把它弄没了，用管理员 PowerShell：

```powershell
# 1. 从 C: 尾部收缩 300MB 并新建 ESP
$p = Get-Partition -DriveLetter C
Resize-Partition -DriveLetter C -Size ($p.Size - 300MB)
$new = New-Partition -DiskNumber $p.DiskNumber -UseMaximumSize -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
Format-Volume -Partition $new -FileSystem FAT32 -NewFileSystemLabel "EFI" -Confirm:$false

# 2. 用 mountvol 挂载（不要用 assign letter，实测会绑错盘）
$guid = (Get-Partition -DiskNumber $p.DiskNumber -PartitionNumber $new.PartitionNumber).AccessPaths[0]
mountvol T: $guid

# 3. 写引导文件
bcdboot C:\Windows /s T: /f UEFI
bcdedit /store T:\EFI\Microsoft\Boot\BCD /set {bootmgr} device partition=T:
```

> 踩过的坑：`diskpart assign letter=S` 表面上成功，实际 S: 还指着 macOS 盘的 ESP，结果 bcdboot 把 Windows 引导写进了**错误的盘**。用 `mountvol` 按卷 GUID 挂载才可靠。

### 3.5 把 OpenCore 设为固件第一启动项

现在的 BootOrder 是 `Boot0002(OpenCore) → Boot0000(Windows Boot Manager) → Boot0001(UEFI Shell)`。

- 如果 BIOS 里还能看到 "OpenCore" 条目，直接在 BIOS 的 Boot 页调到第一位
- 如果丢了，进 Windows 执行：

```powershell
bcdedit /enum firmware                                   # 找到 OpenCore 的 identifier
bcdedit /set {fwbootmgr} displayorder {那串GUID} /addfirst
```

已知 GUID：OpenCore = `{65eb73be-fb5d-11f1-8a22-806e6f6e6963}`，EFI Shell = `{65eb73bd-fb5d-11f1-8a22-806e6f6e6963}`

---

## 4. 引导行为（Misc → Boot / Debug / Security）

| 键 | 值 | 含义 |
|---|---|---|
| `ShowPicker` | true | 开机显示系统选择菜单 |
| `Timeout` | 5 | 菜单等 5 秒后自动进默认项 |
| `PickerMode` | External | 用 OpenCanopy 图形菜单 |
| `PickerAttributes` | 17 | 菜单样式 |
| `HideAuxiliary` | false | 显示 Recovery / ResetNVRAM 等辅助项 |
| `ScanPolicy` | 0 | 扫描所有设备（0.3 秒左右的代价，换来 U 盘也能启动） |
| `SecureBootModel` | Disabled | 不用 Apple 安全启动 |
| `Vault` | Optional | 不做 config 签名校验（改配置不用重签） |
| `ApplePanic` | true | panic 时保存报告 |
| `DisableWatchDog` | true | 关看门狗 |
| `Debug → Target` | 35 | 开日志（**改成 0 可省一点启动时间，但看不到引导层报错**） |
| `Debug → DisplayLevel` | 2147483650 | 只显示错误 |

OC 里已经把 macOS 盘旧 ESP 上的 `Microsoft\Boot\bootmgfw.efi` 改名成 `.bak`，这样菜单里不会出现两个 Windows 入口。**不要再改回来**，否则 Windows 会从 macOS 盘引导，破坏"两盘独立"的结构。

---

## 5. boot-args（NVRAM → Add → 7C436110-...）

```
keepsyms=1 -amfipassbeta -ibtcompatbeta revpatch=sbvmm,cpuname ipc_control_port_options=0 phxkick=0 wujiexhci=1 amfi=0x80 amfi_get_out_of_my_way=0x1 phxdebug=1 -btleadv -btleadvnodupfilter -itlawdlamsdurx -itlawdlamsdutx
```

> **2026-12-26 变更**：已删除 `-nohe`。这个参数一直在压制 802.11ax（HE），删掉后附近网络的 HE 能力被正确识别（见第 11.2 节）。

逐项作用：

| 参数 | 作用 |
|---|---|
| `keepsyms=1` | panic 时保留符号，便于看栈 |
| `-amfipassbeta` | AMFIPass 允许关 AMFI |
| `-ibtcompatbeta` | 蓝牙兼容模式（Intel BT 用） |
| `revpatch=sbvmm,cpuname` | RestrictEvents：显示正确 CPU 名、绕过机型限制 |
| `ipc_control_port_options=0` | AMD 平台必需 |
| `-nohe` | ~~关闭 hibernation 相关~~ **已于 2026-12-26 移除**：它实际压制的是 802.11ax/HE，删掉后 Wi-Fi 6 能力才被识别（见 11.2） |
| `phxkick=0` / `wujiexhci=1` | USB 控制器补丁参数（XHCI kick 关闭 / 无界 XHCI 开启） |
| `amfi=0x80` / `amfi_get_out_of_my_way=0x1` | 关 AMFI（允许未签名 kext） |
| `phxdebug=1` | ⚠️ **Phx\* 诊断 kext 的日志开关，每开一次机往 ESP 写约 3 MB LOGS**，排错结束建议删掉 |
| `-btleadv -btleadvnodupfilter` | BTLEAdvFixup：AirDrop/BLE 广播修复 |
| `-itlawdlamsdurx` / `-itlawdlamsdutx` | ForbiddenItlwm：AWDL 空口并发收发 |

---

## 6. kext 加载顺序（顺序错了蓝牙 / Wi-Fi 直接不工作）

| # | kext | 状态 | 版本 | 作用 |
|---|---|---|---|---|
| 0 | Lilu | ON | 1.7.3 | 一切补丁的底座 |
| 1 | IntelBluetoothFirmware | ON | 2.5.0 | Intel 蓝牙固件上传 |
| 2 | BlueToolFixup | ON (≥21.0.0) | 2.7.3 | 修复 macOS 12+ 蓝牙栈 |
| 3 | BTLEAdvFixup | ON (25.0.0–25.99.99) | 0.9.13 | BLE 广播 / AirDrop |
| 4 | ForbiddenItlwm | ON (25.0.0–25.99.99) | 0.7.0 | AX210 Wi-Fi + AWDL（AirDrop 关键） |
| 5 | PhxXhciKick | ON | 1.0.0 | USB XHCI 补丁 |
| 6 | WujieXhciIntx | ON | 1.0.0 | USB 中断修复 |
| 7 | PhxBringup | ON | 1.0.0 | 平台初始化补丁 |
| 8 | PhxAccel | **off** | 0.1 | 关闭（780M 已原生加速，开了会冲突） |
| 9 | AMFIPass | ON (≥20.0.0) | 1.4.1 | 允许关 AMFI |
| 10 | AppleALC | ON | 1.9.9 | 板载声卡 |
| 11 | AppleMCEReporterDisabler | ON | 1.2 | 关闭 MCE 报错 |
| 12 | BrightnessKeys | ON | 1.0.4 | 亮度键（台式机可关） |
| 13 | IntelBTPatcher | **off** | 2.5.0 | ⚠️ **绝对不要开**，见第 7 节 |
| 14 | NVMeFix | ON (≥18.0.0) | 1.1.4 | NVMe 电源管理 |
| 15 | RTL812xLucy | ON | 1.1.3 | 2.5G 有线网卡 |
| 16 | RestrictEvents | ON | 1.1.7 | CPU 名 / 机型限制绕过 |
| 17 | VirtualSMC | ON | 1.3.9 | SMC 模拟 |
| 18 | SMCBatteryManager | ON | 1.3.9 | 电池（台式机冗余） |
| 19 | SMCLightSensor | ON | 1.3.9 | 环境光（台式机冗余） |
| 20 | USBToolBox | ON | 1.2.0 | USB 映射底座 |
| 21 | UTBDefault | ON | 1.0 | USB 端口映射表 |
| 22 | PhxCPPC | ON (25.0.0–25.99.99) | 1.0.2 | CPPC 电源管理 |
| 23 | IOAudioHDA | ON | 1.0.8 | HDA 音频 |

**Kexts 目录里还有两个空壳**：`NootedRed.kext`、`ForgedInvariant.kext` —— 只有空的 `Contents/MacOS`，没有二进制，**不参与加载**，留着无影响，删掉也行。

### ACPI（8 个 SSDT）

`SSDT-ALS0`（环境光占位）、`SSDT-EC`（嵌入式控制器）、`SSDT-PLUG-ALT`（CPU 电源管理）、`SSDT-PNLF`（背光）、`SSDT-USB-Reset`（USB 复位）、`SSDT-USBX`（USB 供电参数）、`SSDT-XOSI`（系统判断）、`SSDT-ALIBFix`（ALIB 修复）

### Drivers（5 个）

`OpenRuntime.efi`（必需）、`apfs_aligned.efi`、`HfsPlus.efi`、`OpenCanopy.efi`（图形菜单）、`ResetNvramEntry.efi`（菜单里的清 NVRAM 项）

### 内存 / 内核 Quirks（已调好的，别乱动）

`Booter`：AllowRelocationBlock、AvoidRuntimeDefrag、DevirtualiseMmio、DisableVariableWrite、EnableSafeModeSlide、FixupAppleEfiImages、ProvideCustomSlide、RebuildAppleMemoryMap、SetupVirtualMap、SyncRuntimePermissions = true，ResizeAppleGpuBars = -1

`Kernel`：CustomSMBIOSGuid、DisableIoMapper、DisableLinkeditJettison、LapicKernelPanic、PanicNoKextDump、ProvideCurrentCpuInfo = true，SetApfsTrimTimeout = -1（不干预 TRIM，系统已开 TRIM）

`UEFI`：RequestBootVarRouting、ReleaseUsbOwnership、EnableVectorAcceleration = true，ResizeGpuBars = -1

---

## 7. 三条红线（都是这台机器实测踩出来的）

### ① 绝不启用 `IntelBTPatcher.kext`
2026-12-19 实测：一启用，开机进度条走到 **2/3 就自动重启**，无限循环。它是内核层给 `bluetoothd` 打二进制补丁的，在 AMD + macOS 26 上直接 panic。要用蓝牙只能换别的路线，不能开它。

### ② `phxdebug=1` 会让 ESP 每次开机涨 3 MB
Phx\* 那几个 kext 会把 `phxcap/phxdiag/phxload/phxkm/phxsnapshot` 写到 `EFI/LOGS/`。一天几十次开机就是几百 MB，还会占满 ESP。排错完了就把这个参数删掉。

### ③ ESP 上的垃圾在 Windows 里删不掉
Windows 删除 ESP 里的东西会进 `$Recycle.Bin`，然后 `Remove-Item` / `rd /s /q` / `attrib -r` / `Clear-RecycleBin` 全都 Access denied。必须在 macOS 侧：

```bash
sudo rm -rf "/Volumes/EFI/\$Recycle.Bin"
```

---

## 8. 已知遗留问题（不影响开机）

1. **蓝牙控制器不注册**：USB 里能看到 `8087:0032`，`IntelBluetoothFirmware` 也绑上了，但 `IOBluetoothHostController` 从不生成，`bluetoothd` 崩溃后被 corpse 回收 → `system_profiler SPBluetoothDataType` 为空。26 上暂无可靠方案。
2. **AirDrop 速度**：走 AWDL 点对点，**不依赖路由器**；但连着 Wi-Fi 时 AWDL 被 Infra 抢占（只共享 6 信道），要跑满得先断 Wi-Fi。路由器 5G 现为 36 / 160MHz（2026-12-26 改，见 11.5），只是让固件放开这个信道。
3. **睡眠完全关闭**：`sleep 0`、`hibernatemode 0`、`displaysleep 0`、`powernap 0` 全为 0。**截至 2026-12-26 从未真实触发过睡眠，属未验证状态**，不是「已知坏」而是「没试过」。想验证：`sudo pmset sleepnow`，能正常唤醒再考虑 `sudo pmset -a sleep 10`。注意 nullarc 上游 PR #71 修的是 `WindowServer MachineState=6` 的 display sleep/wake 死锁，本机版本尚未包含。
4. **登录密码 / 自动登录不在这份备份里**：密码是系统层的事，重装后要重设；自动登录靠 `/etc/kcpassword` + `com.apple.loginwindow autoLoginUser`，也是系统文件，EFI 里没有。

---

## 9. 日常操作备忘

```bash
# 挂载 / 卸载 ESP
sudo diskutil mount disk0s1
sudo diskutil unmount /Volumes/EFI

# 改 config 前一定先备份（这台机器已经靠它救回来一次）
cd /Volumes/EFI/EFI/OC
cp config.plist config.plist.bak.$(date +%Y%m%d-%H%M%S)
plutil -lint config.plist     # 改完必须校验

# 单盘启动验证（拔盘测试）：两块盘各自单独存在都要能进系统
```

发布版已移除：所有 `config.plist.bak.*` 调试备份（含原机三码）、`EFI/Microsoft`（25 MB Windows 引导残留，与本 EFI 无关）、`.DS_Store`。

自己动手改配置前，仍然建议先备份：
```bash
cp config.plist config.plist.bak.$(date +%Y%m%d-%H%M%S)
```

---

## 10. GPU 功耗与温度（780M 限频，解决风扇常转）

### 10.1 问题与结论

改之前：开机就 62–65 °C，风扇常转，怎么压 CPU 峰值、降分辨率都没用。

**根因：780M 在 macOS 下空闲也跑满 2800 MHz（最大 boost）。** nullarc 的驱动没做 SMU 侧的 DPM 调频，SMU 保持固件默认（soft max = hard max = 2800）。

**解决：发一条 SMU 消息 `SetSoftMaxGfxClk (0x1B)` 把上限压到 1100 MHz。**

| 指标 | 修改前 | 修改后 |
|---|---|---|
| GFX 频率 | 2800 MHz | 1100 MHz |
| CPU 温度（空闲） | 62–65 °C | **42 °C** |
| 体感 | 风扇常转 | 桌面/窗口流畅，风扇基本无声 |

> 完整原理、踩坑记录、SMU 消息表、排障表：[`docs/GPU限频与温度监控.md`](docs/GPU限频与温度监控.md)

### 10.2 仓库里新增了什么

| 路径 | 内容 |
|---|---|
| `docs/GPU限频与温度监控.md` | 完整技术文档（根因、三个误判、消息表、实测数据、风险） |
| `scripts/gpu/92-SMU只读诊断.command` | 只读诊断：读 GFX/FCLK 频率、SMU 版本 |
| `scripts/gpu/93-允许GFXOFF并测温.command` | 试 `AllowGfxOff`（实测无效，留作记录） |
| `scripts/gpu/94-GPU安静1100.command` | **限频 1100 MHz（日常用）** |
| `scripts/gpu/95-GPU恢复全速.command` | 恢复 2800 MHz（游戏/剪视频时临时用） |
| `scripts/gpu/phxboot-quiet-gpu.patch` | 给 `phxboot.sh` 打的自动限频补丁 |
| `scripts/phxec/` | 读 CPU 温度的自研只读 kext 源码（`PhxEC.cpp` / `Info.plist` / `build.sh`） |

### 10.3 三步上手

```bash
# 1) 确认 SMU 通、当前是满频（双击 92，看 [2] 是否 0xAF0=2800）
#    前提：nullarc 的 PhxBringup 已加载

# 2) 限频（双击 94，或手动）
sudo /Users/Shared/gpu/phxctl/phxctl smu 0x1B 0x44C      # 0x44C = 1100 MHz
# 20–30 秒后 ioreg -rc PhxEC -d1 里的 phx-cpu-temp 应落到 42 左右

# 3) 开机自动生效（打补丁，只做一次）
sudo cp /Users/Shared/gpu/phxboot.sh /Users/Shared/gpu/phxboot.sh.bak.$(date +%Y%m%d-%H%M%S)
sudo patch -p0 /Users/Shared/gpu/phxboot.sh < scripts/gpu/phxboot-quiet-gpu.patch
bash -n /Users/Shared/gpu/phxboot.sh
```

重启后确认：`grep "soft-max" /var/log/phxboot.log` 应出现 `GFX soft-max set to 1100 MHz`。

### 10.4 三条必须知道的

1. **`kr 0xe00002c1` 不是"SMU 死了"，是"没权限"** —— 必须 `sudo`。这个误判曾导致误以为要自己移植 SMU 驱动。
2. **`AllowGfxOff` 无效** —— 消息返回 OK 但频率不动，真正掉电在 RLC/IMU 固件里，外部触发不了。别再试。
3. **视频播放仍会发热** —— VCN 硬解未初始化（nullarc B-10），全靠 CPU 软解；风扇转速这台机器也不向 OS 暴露，Windows 侧同样读不到。

### 10.5 温度读数（PhxEC kext）

`phx-cpu-temp` = EC `0x09`，是 macOS 下真实 CPU 温度：

| 状态 | 值 |
|---|---|
| 空闲（限频后） | 42 °C |
| 空闲（限频前） | 62–65 °C |
| 16 线程满载 | 78 °C |
| GPU 关闭（软合成） | 46 °C |

EC `0x08` 是 Windows 侧专用槽，**macOS 下恒 0**，别读它。

风扇曲线（EC `0x13–0x27`，静态）：温度 `16/18/21/28/32/33/51 °C` ↔ 占空比 `45/54/66/76/88/93/100%`。**51 °C 即满转**，这就是改之前风扇必转的原因。

---

## 11. AppleVTD 与 Wi-Fi 6（HE/ax）实验（2026-12-26）

### 11.1 `DisableIoMapper` 改成 `false`（开 AppleVTD）：无效，已回滚

参照同硬件配置（机械革命无界14 Pro，7840HS + 780M，`DisableIoMapper=false`）做了对照实验。

**结果：能正常开机，无 panic，但 AppleVTD 根本没被创建。**

三条证据：

```bash
ioreg -rc AppleVTD                       # 空输出（0 个实例）
ioreg -l | grep -o "AppleVTD"            # 只在 IOKitDiagnostics 类名表里出现，且 "AppleVTD"=0
log show --last 15m --predicate 'eventMessage CONTAINS[c] "vtd"'
#   (IOPCIFamily) [addMemoryRange()] AppleVTD is not yet installed as gSystem
```

根因：**`DMAR` 是 Intel 的 IOMMU 描述表，`IVRS` 是 AMD 的**。本机 ACPI 里两张表一张都没有，`AppleACPIPlatform` 在 probe 阶段拿不到描述就整个跳过，连对象都不创建。

结论：`DisableIoMapper` 在 AMD 平台上是**空转开关**，`true` / `false` 对这台机器完全等效。已回滚为 `true`，SHA256 与备份逐字节一致。

> 顺带确认：USB4 控制器 `pci1022,1668` / `1669`（NHI0/NHI1）依然是零驱动绑定，`AppleThunderbolt` 一个节点都不加载。开 VTD 也救不了。

### 11.2 移除 boot-arg `-nohe`：以为打开了 Wi-Fi 6（后经 11.5 更正，实际未生效）

这个参数一直被当成「关 hibernation」，实际压的是 **802.11ax（HE）**。

改前 / 改后的 `system_profiler SPAirPortDataType | grep "PHY Mode"`：

| | 报 `ax` 的条目数 | 明细 |
|---|---|---|
| 改前 | 1 | `802.11a/n/ac/ax` ×1 |
| 改后 | **4** | `802.11b/g/n/ac/ax` ×2（2.4G）、`802.11a/n/ac/ax` ×2（5G） |

但当前连接仍是 ac：

```
PHY Mode: 802.11ac
Channel: 149 (5GHz, 80MHz)
Transmit Rate: 867 Mbps      ← ac 2×2 80MHz MCS9 的理论上限
MCS Index: 9
```

> **2026-12-26 下午更正**：上面「瓶颈在路由器、当前 AP 是 Wi-Fi 5」的判断是错的。路由器实际是 **Xiaomi 路由器 BE5000（Wi-Fi 7 / 11ax）**，Mac 也确实连在它上面；`wifimode=11ax`、`ax=1` 在路由器接口里查得到。ax 拿不到的真正原因是**驱动只声明到 ac**，与路由器无关。正确做法与实测见 11.5。

| 模式 | 带宽 | 理论速率 |
|---|---|---|
| ac 2×2（现在） | 80MHz | 867 Mbps（已跑满） |
| ax 2×2 | 80MHz | 1201 Mbps |
| ax 2×2 | 160MHz | 2402 Mbps |

要吃 ax 收益必须换 Wi-Fi 6 路由器。**注意带宽比协议版本更值钱**：连一个 `ax 20MHz` 的 AP 只有 143 Mbps，比现在 867 还慢。

> 更正：路由器早就是 Wi-Fi 7 了，换路由器这条路不存在；能动的只有带宽。ac 160MHz 2×2 = 1733 Mbps，比 ac 80MHz 的 867 翻倍——这条不用 ax 也能吃，见 11.5。

> `Supported PHY Modes: 802.11 a/b/g/n/ac` 这行不跟着变，是 ForbiddenItlwm 0.7.0 的静态声明没更新，属显示问题，以各网络的 `PHY Mode` 为准。

### 11.3 磁盘编号会变（务必注意）

同一天内两次挂载 ESP，盘号对调了：

```
第一次：disk0 = Windows(1TB)   disk1 = macOS(256GB)   → EFI = disk1s1
重启后：disk0 = macOS(256GB)   disk1 = Windows(1TB)   → EFI = disk0s1
```

**永远不要写死 `disk0s1` 这类编号**，每次用 `diskutil list` 现查，或按「209.7 MB + 里面有 `EFI/OC`」识别。

### 11.4 Windows 侧 EFI 一键恢复包

位置：`/Users/mac/Documents/UM790-EFI恢复/`，同时复制到 EFI 分区的 `EFI恢复工具/`（Windows 挂载 ESP 后可直接运行）。

| 文件 | 作用 |
|---|---|
| `恢复EFI配置.bat` | 双击即请求管理员权限 |
| `restore-efi.ps1` | 按 GPT 类型 GUID `c12a7328-f81f-11d2-ba4b-00a0c93ec93b` 扫描所有 ESP，找含 `EFI\OC\config.plist` 的那个，把 `config.plist.bak.vtd-*` 写回；当前坏配置先另存为 `config.plist.broken-时间戳`；最后做 plist 文件头校验 |
| `手动恢复说明.txt` | 脚本失效时的兜底（磁盘管理图形操作 / diskpart assign letter） |
| `config.plist.orig-vtd-20261226-130818` | 原始备份（**含三码，勿外传**） |

设计要点：**不依赖盘号**（正是为了应对 11.3），识别靠 GUID 类型 + 内容特征。

### 11.5 Wi-Fi 提速实测：5GHz 换到信道 36 + 160MHz（2026-12-26）

**一句话结论**：这台机器在 macOS 下 Wi-Fi 的天花板是 **802.11ac 160MHz**——实测 1170 Mbps，理论上限 1733 Mbps（MCS9）。**ax 拿不到，是驱动不支持，不是路由器不行。**

#### 连接对象先确认

| 项 | 值 |
|---|---|
| 路由器 | Xiaomi 路由器 BE5000（Wi-Fi 7），MiWiFi 1.0.87 |
| 路由器 MAC / SN | `04:67:61:83:07:54` / `55617/A4QQ23595` |
| 工作模式 | 有线中继（AP），管理地址 `http://192.168.1.9/` |
| SSID | 5G `PDCN_5G`、2.4G `PDCN` |
| Mac 网卡 MAC | `BA:F9:31:3D:3D:B4`（`en2`） |

确认方式：路由器 `/api/misystem/status` 的在线终端列表里能直接看到上面这个 Mac MAC。

**两个容易误判的信号，都不能当证据**：

- 管理页「终端设备 0 台」是**快照，会过期**，刷新后才有；
- `IO80211BSSID` 读到 `<000000000000>`（全 0）是第三方驱动**不上报 BSSID** 的正常行为。

依据这两条反推「没连上」，会得到完全错误的结论（本次就踩过）。

#### 为什么 160MHz 必须换信道

| 5GHz 信道 | 可用带宽 |
|---|---|
| 36 / 40 / 44 / 48 / 52 / 56 / 60 / 64 | 20 / 40 / 80 / **160** MHz |
| 149 / 153 / 157 / 161 | 20 / 40 / 80 MHz |

国内 5GHz 只有 36–64 这连续 8 个 20MHz 子信道能拼出 160MHz；149–165 只有 5 个信道，**物理上凑不出 160**。

路由器 UI 的「频段带宽」下拉是**随信道联动**的：停在 149 时根本看不到 160 选项。所以顺序必须是**先改信道，再选带宽**。

操作路径：`Wi-Fi设置 → 5GHz → 无线信道 36 → 频段带宽 160/80/40/20MHz → 保存 → 确认重启 Wi-Fi`。

> 选 36 而不是 52–64：36–48 属 UNII-1，不涉及 DFS 雷达检测，起得快；160MHz 仍会覆盖到 52–64 的 DFS 段，若环境里有雷达信号可能被要求切换，属固有限制。

#### 实测对比

| 项 | 改前 | 改后 |
|---|---|---|
| 信道 | 149（与光猫同频） | **36** |
| 带宽 | 80MHz | **160MHz** |
| PHY Mode | 802.11ac | 802.11ac（不变） |
| 速率 | 867 Mbps | **1170 Mbps（+35%）** |
| MCS | 9 | 6 |

改完 Wi-Fi 会重启，Mac 可能先掉到 2.4GHz（`802.11n` / ch9 / 65Mbps）。用下面这条切回 5G：

```bash
networksetup -setairportnetwork en2 PDCN_5G <密码>
```

切回后立刻就是 `Channel: 36 (5GHz, 160MHz)`、`Transmit Rate: 1170`，连采三次稳定。

#### 为什么还是 ac

```bash
system_profiler SPAirPortDataType | grep -A3 "Card Type"
#   Card Type: Wi-Fi (0x8086, 0x1674)        ← Intel AX210
#   Firmware Version: itlwm: 2.4.1_forbidden fw: 68.01d30b0c.0
#   Supported PHY Modes: 802.11 a/b/g/n/ac   ← 驱动只声明到 ac，没有 ax
```

路由器侧 `wifimode=11ax`、`ax=1`，扫描到的 beacon 也报 `802.11a/n/ac/ax`，但**驱动不声明 HE，协商阶段就不会用 ax**。

⚠️ **扫描列表里出现 ax ≠ 本机能用 ax**。11.2 里「ax 条目从 1 个变 4 个」观察到的正是**邻居 AP 的 beacon 声明**，不是本机驱动能力——这是当时最关键的误读。

macOS 上目前没有 AX210 的 HE 驱动（itlwm / AirportItlwm 都没有实现 AX210 的 11ax）。这条与 VCN 硬解、USB4 隧道同属**缺驱动，无解**，不要在参数层面继续折腾。

#### 还能不能再往上

ac 160MHz 2×2 理论上限 **1733 Mbps（MCS9）**。现在 MCS 6，说明信噪比只够 MCS6（160MHz 带宽越宽，噪声累积越多，对 SNR 要求比 80MHz 更高）。

可试：把机器搬到离路由器更近、无遮挡的位置重连，再看 MCS 是否升到 8–9。

#### 顺带建议

光猫 `192.168.1.1` 自己也开着 5GHz（原在 ch149）。改成 ch36 后不再撞频，但仍会抢空口、让设备连错 AP，建议进光猫后台把无线关掉。

#### 排查用命令

```bash
# 当前链路（PHY / 信道 / 带宽 / 速率）
system_profiler SPAirPortDataType | awk '/Current Network Information:/{f=1} f&&/Other Local/{exit} f'

# 路由器侧（同源，需先在浏览器登录拿 stok）
#   /api/misystem/status          → 在线终端列表
#   /api/xqnetwork/wifi_detail_all → wifimode / ax / channel / channelInfo.bandList / available_channels
```

## 12. VCN 硬件解码（H.264 / HEVC）：评估后放弃（2026-12-26）

### 12.1 结论

**未安装。** 触发条件不是「能不能编译」，而是这条路的**前置成本远超收益**：要关系统卷密封、砸掉当前 AMFIPass 方案、整套 GPU 栈替换。

上游 `nullarc` issue #46 的技术方案本身是成立的（QiRanChenk `vcn` 分支 + AgnoyZ 的 `v0.14.0` release 已在 780M + Tahoe 上验证 H.264 / HEVC 8bit、Main10 P010、AV1 8–10bit），但那份 release 把工程假设写死成了另一台机器。

### 12.2 卡点链条（按撞上的顺序）

| # | 现象 | 原因 |
|---|---|---|
| 1 | `kmutil create` 报 `Missing Developer Kit ... matching 25G342` | 系统没有匹配构建号的 KDK（macOS 13+ 重建内核集合的硬前提） |
| 2 | 装好 KDK 后报 `Unable to resolve dependencies: 'AppleCentauriManager' → 'AppleEmbeddedPCIE' not found` | `AppleEmbeddedPCIE.kext` 是 **codeless kext**（只有 Info.plist，无 `Contents/MacOS/` 二进制），`kmutil` 在 x86_64 全量解析时认不出来 |
| 3 | 想临时移走这两个 kext 绕开 | `/System/Library/Extensions` 是**密封快照**，`mv` 直接失败：`cp: unable to copy extended attributes ... Operation not permitted`。csr-active-config 全关也不够，必须先 `csrutil authenticated-root disable` |
| 4 | `setup --apply` 两次失败并自动回滚 | 因为第 1 步，`kmutil` 走了 `--allow-missing-kdk` 降级路径，产出的候选 AuxKC 丢了 preserved kext `com.phx.PhxEC`，`validate_candidate_auxkc` 判 dropped → 回滚 |

关键位置：`tools/nullarc_ctl/mutate_ops.py`，`validate_candidate_auxkc`（约 802–822 行）与 `_make_kmutil_create_argv`（约 400–433 行，第 423 行硬编码 `--allow-missing-kdk`）。

### 12.3 为什么最终没做：`setup` 是整套栈替换

`setup --no-auxkc --dry-run` 打出来的 config.plist 差异（只读，未写入）：

| 项目 | 现在 | NullArc v0.14.0 要改成 |
|---|---|---|
| `AMFIPass.kext` | Enabled | **Enabled=false** |
| `csr-active-config` | `0xF7F0000`（全关） | `0x803`（部分开启） |
| boot-args | 含 `-amfipassbeta` `amfi=0x80` `amfi_get_out_of_my_way=0x1` `phxdebug=1` | 全删，换 `phx780m=1 phx_uma_vram=2` |
| EFI kext | — | 新增 `SMCPhxSensor.kext` |
| PhxBringup | build 34（v0.4.0-alpha） | build 36（`2B1E2E5B`） |

这套包面向 **ThinkBook 16 G6+ AHP**（带 `PhxCPPC 1.0.4`、`SSDT-DYTC-50W.aml` 笔记本功耗模式）。搬到 UM790 上，等于把「限频 1100MHz + PhxEC 读温 + AMFIPass 加载三方 kext」这一整套已验证稳定的配置推倒重来，失败形态包括开不了机和进系统无加速两种。

### 12.4 若将来重开，起点在这

1. `sudo csrutil authenticated-root disable` → 重启（关系统卷密封，之后才能改 `/System/Library/Extensions`）
2. 移走 `AppleEmbeddedPCIE.kext` 与 `AppleCentauriManager.kext`（二者均未加载，`kextstat` 无记录，移除不影响运行）
3. 验证 `kmutil create -n aux -a x86_64 -p <kext> -A /tmp/t.kc` 能产物
4. 再跑 `./nullarc-ctl setup --apply --release-dir . --efi /Volumes/EFI`
5. 决定是否接受 12.3 表中的那一整套改动

### 12.5 顺带留下：KDK 已装好

这次唯一落地的东西。`/Library/Developer/KDKs/KDK_26.7.3_25G342.kdk`（1.1GB dmg，SHA 校验通过后 `installer` 装）。

以后任何「往 AuxKC 加 kext」的动作都不再缺 KDK 这一环——但 12.2 第 2 条的 codeless kext 依赖问题仍然拦在那里。

### 12.6 恢复资产（针对本类故障）

`恢复AuxKC说明.txt` 已放进 ESP 的 `EFI恢复工具/`，含三类故障判断与 Recovery 内操作命令。同时新增：

- `auxkc-backup/AuxiliaryKernelExtensions.kc.good`（1.1MB，SHA256 `0a759b17b12040642241ffc2eca0798cc22a5b319e4ae07d3d636799f821f553`）
- 本地副本 `/Users/mac/Documents/UM790-EFI恢复/auxkc-20261226-141226/`

**故障分流**：开不了机 → Windows 跑 `restore-full-efi.bat`；能开机但无加速 → AuxKC 坏了，Windows 侧无法修复（APFS），必须进 Recovery 拷回 `.good` 副本。

---

## 13. GPU 栈增强：PR #74 + PR #76（2026-12-26，已生效）

### 13.1 结论

VCN 路线关死后（第 12 节），改做上游 nullarc 的两个「不碰 AuxKC」的补丁，**两个都已安装并重启验证**：

| PR | 改的文件 | 产物形态 | 是否需要 AuxKC | 状态 |
|---|---|---|---|---|
| #74 | `src/nmplugin/{NVMTLObjects.m, nvmtl_vk.c, nvmtl_vk.h}` | 用户态 `/Library/GPUBundles/NVMTLDriver.bundle` 二进制 | 否 | ✅ 已装，日志确认生效 |
| #76 | `src/phxbringup/PhxBringup.cpp` | OpenCore 注入的 `PhxBringup.kext` | 否 | ✅ 已装，自报预算翻倍 |

采用 **v0.4.0-alpha 基线 + 手工移植**（两个 PR 的 base 都是 main，在 v0.4.0 上 `git apply --check` 直接冲突，改动只搬 PR 里的那几处，不引入 main 上其它未验证代码）。基线 `PHX_KEXT_BUILD = 34`，与机器上原来跑的 `phx-build = 34` 一致。

### 13.2 PR #74：集显 VRAM headroom 归零 + 关 res2 抖动

**改了什么**（6 处）

1. `nvmtl_vk.c`：新增 `nvmtl_vk_is_integrated()`，`nvmtl_vk_headroom()` 对集显返回 0（小显存卡按 card/8 或 card/4）
2. `nvmtl_vk.c` initialize 里记录 `g_integrated = (deviceType == INTEGRATED_GPU)`
3. `nvmtl_vk_vram_wall0()` 对集显短路返回 0
4. `nvmtl_vk_alloc_image_mem()` 在 res2_evict 前加 `OUT_OF_DEVICE_MEMORY` 时的 reclaim 重试
5. `nvmtl_vk.h` 导出 `nvmtl_vk_is_integrated`
6. `NVMTLObjects.m` 的 `nvmtl_res2_on()`：无环境变量时集显默认 **OFF**

**编译**

```bash
# Vulkan-Headers 是编译依赖
git clone --depth 1 https://github.com/KhronosGroup/Vulkan-Headers.git
cd src/nmplugin && ./build.sh        # 产物 NVMTLDriver.new（x86_64）
```

**安装**

```bash
# 1) 同目录内联备份
sudo cp .../Contents/MacOS/NVMTLDriver .../Contents/MacOS/NVMTLDriver.pre-pr74
# 2) 覆盖 + adhoc 重签
sudo cp NVMTLDriver.new .../Contents/MacOS/NVMTLDriver
sudo codesign --force --deep --sign - /Library/GPUBundles/NVMTLDriver.bundle
sudo codesign --verify --deep --strict /Library/GPUBundles/NVMTLDriver.bundle
```

`/Library/GPUBundles` 走 firmlink 到 Data 卷，**不受系统卷密封限制**，root 可写（bundle 虽带 `restricted` 标志，实测不影响）。

**验证**：重启后各进程日志应打印

```
NVMTL: residency (res2): LRU page-off/page-on OFF (NVMTL_NO_RES2=unset, integrated UMA default OFF)
```

**实测收益**：查本机日志，res2 换页 / VRAM 拒收 / 纹理清除记录**全为 0** —— 当前使用场景没真踩到 #74 要治的坑，主观上基本无感。属于「防患」而非「治病」。

**回滚**：把 `.pre-pr74` 拷回 `NVMTLDriver` 再 `codesign --force --deep --sign -` 后重启。

### 13.3 PR #76：页表 8 倍扩容 + hi/GTT 预算翻倍

**改了什么**

- `kHiTotal` 1536 → **3072 MiB**，`kGttCap` 512 → **1024 MiB**
- `kPtChunks` 64 → **512**；`VmCtx::chunk[]` / `chunkPhys[]` 由内嵌数组改为 `IOMallocZero` 动态指针（避免每 context 常驻 64KB）
- 新增 `lastChunk` 缓存、`stop()` 里 `IOFree`、`ptTable()` / `ptTablePhys()` / `vmidFree()` 的 NULL 保护

**收益**：单客户端 GPU VA 上限从 2 GiB 提到 **16 GiB**（512 chunks × 16 表/chunk × 2 MiB）。作者复现场景：2880×1800 HiDPI 下切 4K HDR Aerial 壁纸，2 分钟烧完 1024 张页表 → `mPte()` 返回 NULL → `kMap` 报 `kIOReturnNoMemory` → 分配全线失败。**故障形态是「某 App 突然渲染失败，重启就好」**。

**编译（关键坑）**

- ⚠️ `tools/build_kext.py` 编的是另一个 kext（`RDNA3Driver`，class `RDNA3Driver`），**不是 PhxBringup**，别用它
- 用 `src/phxbringup/build.sh <MacKernelSDK>`，需要 `reference/MacKernelSDK/{Headers,Library/x86_64}`
- MacKernelSDK 从 `https://codeload.github.com/acidanthera/MacKernelSDK/tar.gz/refs/heads/master` 取，仓库里带 `Headers` 和 `Library`
- 编完核对身份：`org.drip.PhxBringup` + `IOAccelPhxNativeClient` + 68 个 `PhxBringup` 类符号（与旧二进制逐项对齐）

**安装**：只替换 `EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup`，Info.plist 一字未动（新旧 diff 完全一致）。ESP 挂载需要提权：

```bash
osascript -e 'do shell script "diskutil mount disk0s1" with administrator privileges'
# 直接 diskutil mount 不加提权会报 "failed to mount"
```

**验证（决定性证据）**：写个 Vulkan 探针 `vkEnumeratePhysicalDevices` 直接问驱动，它会自报：

```
radv-darwin: native kext: ABI 1.12, build 34, VMID 8, max 64 IBs/submit,
GB_ADDR_CONFIG 0x00000242, VRAM 256 MiB visible + 3072 MiB hi, GTT cap 1024 MiB
```

装之前是 `1536 MiB hi, GTT cap 512 MiB`。旁证：`ioreg -rc IOAccelerator` 的 `gartSizeBytes = 17179869184`（16 GiB，旧配置 2 GiB）。

**回滚**：把 `EFI/OC/Kexts/PhxBringup.kext` 目录整个换回备份即可（不涉及 AuxKC，最坏情况只是没有 GPU 加速，不会变砖）。

### 13.4 开机卡一分钟的真因：RTC 读错 + NTP 时钟回跳

装完 #74 后用户反馈「刚开机桌面卡一下，过一会好了」。排查结论：**与驱动无关**。

- 证据一：用 `--start 14:22 --end 14:25` 查日志，却返回 **19:42:12** 的内核启动记录（`pmap_startup()`、`vm_page_bootstrap`）
- 证据二：内核在「19:42」完成启动，`kern.boottime` 却是 14:22:39 —— **时钟被 NTP 拉回来跳了 5h19m**
- 证据三：内存完全干净（压缩器 0 页、Pageouts 0），无 panic、无 hang 报告、`recoveryCount = 0` —— 排除了「headroom=0 抢内存」

**机制**：时钟往回跳 → launchd 绝对时间定时器、CVDisplayLink 基准、TLS 会话有效期同时失效重排 → 各服务抢 TMReset → 桌面顿挫一分钟。

**多半是双系统 RTC 冲突**（Windows 把 RTC 当本地时间写，macOS 当 UTC 读）。在 Windows 管理员 CMD 里：

```bat
reg add "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /t REG_DWORD /d 1 /f
w32tm /resync
```

之后重启回 macOS 立刻 `date` 核对；若仍错则是 RTC 电池/BIOS 层面。当前实测 `sntp time.apple.com` 偏差 +0.077s，联网后自愈，只是开机头一分钟受影响。

### 13.5 附：豆包 macOS 版花屏与 `vkCreateImage -> -1000158000`

现象：打开豆包后偶发花屏，四个 Doubao Browser 进程合计吃约 60% CPU（疑似 GPU 路径反复失败后退回软件绘制）。

**与 #74 无关**：该错误码在装 #74 **之前**（11:52 那次启动，原版驱动）就大量出现，日志里有 `[logged 32768 times now]` 节流标记；豆包在 13:26、14:03 也各留了一份 crash 报告，都在 14:22 装 #74 之前。

属豆包 Electron 在 780M + NVMTL 上的兼容问题，建议先关豆包的硬件加速开关观察。

### 13.6 本节新增的恢复资产

| 资产 | 位置 | SHA256 |
|---|---|---|
| 原版 NVMTLDriver 二进制 | 同目录 `NVMTLDriver.pre-pr74`；ESP `EFI恢复工具/gpudriver-backup/NVMTLDriver.orig` | `805cc00b…f8fe966` |
| 原版 PhxBringup.kext | `/Users/mac/Documents/UM790-EFI恢复/phxbringup-backup-20261226-144324/`；ESP `EFI恢复工具/phxbringup-backup/PhxBringup.kext` | `bb1389d7…4de820` |
| 新 PhxBringup 二进制 | `nullarc-build/nullarc/src/phxbringup/build/PhxBringup.kext` | `221a317a…d797d9` |
| 新 NVMTLDriver 二进制 | `/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver` | `e3d3c623…7b4867d` |
| 源码树（v0.4.0-alpha + 手工改动） | `/Users/mac/Documents/um790-黑苹果/nullarc-build/{nullarc,Vulkan-Headers,MacKernelSDK-master}` | — |

---

## 14. GPU 栈增强第二批：PR #85 + #89 + #83（2026-12-26，已生效）

### 14.1 结论

| PR | 内容 | 状态 | 验证点 |
|---|---|---|---|
| **#85** | 异步 scanout 拷贝 + VBL 节流（`nvrm-accel.cpp`，+238/−8） | 生效 | `debug.nvaccel_iop_async_copy=1`，`iop_async_copies` 与 `iop_ok` 同数增长；`iop_vsync_waits` 增长而 `iop_vsync_late=0` |
| **#89** | BAR0 双缓冲 flip（192 MiB 后备缓冲 @ `+0xc000000`） | 生效（**补了异步路径的接入**，见 14.4） | `debug.phxfb_db_flips` 与 `iop_ok` **1:1:1**；日志 `doublebuf: DCN 3.1.4 BAR0 back scanout ready at +0xc000000 (MC 0x8000000000 / 0x800c000000, 31 MiB)` |
| **#83** | 硬件光标（DCN 3.1.4 CURSOR0，`BAR0+0xff00000`） | 生效（**只搬光标，跳过虚拟 VRAM 池**） | `debug.phxfb_hwcursor=1`、`cursor_sets`/`cursor_moves` 增长；日志 `cursor: DCN 3.1.4 hardware cursor ready (BAR0+0xff00000, MC 0x800ff00000, 2x256 KiB)` |

重启后健康：`iop_fail=0`、`iop_blank=0`、`recoveryCount=0`、无 panic；31 MiB 帧拷贝均值约 **1.76 ms**（max 12.4 ms），全在异步线程里做。

### 14.2 关键坑：`PhxAccel` 真正加载的不是 EFI 里那份

前一轮（第 13 节）把 `PhxBringup` 换进 ESP 就生效，于是顺手把 `PhxAccel` 也换进 `EFI/OC/Kexts/`——**完全没效果**：新加的 `debug.phxfb_*` sysctl 一个都不存在，`kextstat` 里 `com.luuumi.PhxAccel` 还挂在老地址。

证据链：

- `kextstat` 地址区间分出两种注入方式：`PhxBringup` 在 `0xffffff8005…`（OpenCore 注入进 boot KC），`PhxAccel` 在 `0xffffff7f96dbc000`（AuxKC / L/E 区间）。
- `strings /Library/KernelCollections/AuxiliaryKernelExtensions.kc` 里能直接看到 `<string>/Library/Extensions/PhxAccel.kext</string>`。
- 换掉 `/Library/Extensions/PhxAccel.kext/Contents/MacOS/PhxAccel` 后重启，`debug.phxfb_hwcursor` 等键立刻出现 —— 单向确认。

**结论：更新显示驱动只需替换 `/Library/Extensions/PhxAccel.kext/Contents/MacOS/PhxAccel`（保持原 `Info.plist` 不动），`codesign --force --sign -`，重启。** 重启时系统自己会重建 `AuxiliaryKernelExtensions.kc`（实测 mtime/hash 自己变了），**不需要手工 `kmutil create`**。

顺带记录两条死路（别重复踩）：

- 手工重建 AuxKC 全量会卡在 `'com.apple.driver.AppleCentauriManager' names a dependency on 'com.apple.driver.AppleEmbeddedPCIE', which was not found`（KDK 里有这个 kext 目录也照样报），必须加 `-x -b <id>` 才能在 `-B BootKernelExtensions.kc` 下出产物；但既然系统会自动重建，这条路没必要走。
- `EFI/OC/Kexts/PhxAccel.kext` 现在放的是 15:02 那版二进制，**不参与加载**，仅当离线备份。

### 14.3 移植清单（源码 `nullarc-build/nullarc`，基线 v0.4.0-alpha）

- `src/phxaccel/accel/nvrm-accel.cpp`：#85 用 `git apply` 干净落地；#89 手工改 `performTransaction()`（`phxGetBackScanout` 优先、失败回退 `askFramebufferForScanout`、sfence 后 `phxFlipScanout`）。
- `src/phxaccel/accel/phxfb.cpp`：#89 的 `gDoubleBuf`/`gDbFlips` sysctl、alias 字段、`flipScanoutBuf/flipHome/ensureBackAliasMap`、`callPlatformFunction` 两个 case、`displayPower` 断电 flip、`stop()` 先 flip/cursorFree 再放 `fMmio`；#83 的整套 CURSOR0 寄存器 enum、`cursorInit/cursorFree/cursorDisableLocked`、`getAttribute/setCursorImage/setCursorState`、start/stop 挂钩。
- **刻意跳过** #83 夹带的「虚拟 VRAM 池」（`kVirtVramBase`/`fVirtRange`/`PhxVramToken`/`vramAlloc` 返回 `kva = nullptr` 的分支）：与光标无关，且会改变分配语义。
- **补了 v0.4.0 缺的两个依赖**：`nvIopSSEBegin/nvIopSSEEnd`（#85 的 `nvAccelIopBlitRows()` 要调，本基线原先把 xmm0–xmm9 的存取内联在 `nvIopRowSSE()` 里）；以及 `stop()` 里 `fMmio` 的释放顺序。

### 14.4 为什么 `db_flips` 一开始是 0：`#89` 是死代码

现象：`doublebuf ... ready` 日志打了，`debug.phxfb_db_flips` 却恒为 0，`iop_ok` 照样涨。

原因：`#85` 的异步路径 `nvAccelIopCopySurfaceNow()` 自己调 `askFramebufferForScanout()`，**把帧直接写进正在扫描的前缓冲，从不经过 #89 的 flip 分支**。而默认 `debug.nvaccel_iop_async_copy=1`，同步路径（唯一带 flip 的那条）几乎不被走到——上游两个 PR 各自成立，合起来却互相抵消。

修法（本地改动，PR 之外）：给异步路径同样加 `phxGetBackScanout` → 写入后备缓冲 → `sfence` → `phxFlipScanout(cookie)` 的流程，并保留 `-phxnodoublebuf` 与 `debug.phxfb_doublebuf=0` 两个后门。改完 `db_flips : iop_ok : iop_async_copies = 1 : 1 : 1`。

顺带把 `ensureBackAliasMap()` 的每个失败分支都加了日志（开关关闭 / 无 alias 视图 / BAR 放不下 / MC 基址读 0 / 映射失败），以后一眼能看出为什么退回单缓冲。

### 14.5 运行时开关（都需 root，或写进 boot-arg）

```bash
sudo sysctl -w debug.phxfb_doublebuf=0    # 关双缓冲，退回单缓冲拷贝（等价 boot-arg -phxnodoublebuf）
sudo sysctl -w debug.phxfb_hwcursor=0     # 关硬件光标，退回软件光标（等价 -phxnohwcursor）
sudo sysctl -w debug.nvaccel_iop_async_copy=0   # 关异步拷贝，走同步 flip 路径
sysctl debug.phxfb_db_flips debug.phxfb_cursor_sets debug.nvaccel_iop_ok debug.nvaccel_iop_vsync_waits
```

### 14.6 回滚

| 想退到哪 | 怎么做 |
|---|---|
| 只退双缓冲 | boot-arg `-phxnodoublebuf`，或 `sudo sysctl -w debug.phxfb_doublebuf=0` |
| 只退硬件光标 | boot-arg `-phxnohwcursor`，或 `sudo sysctl -w debug.phxfb_hwcursor=0` |
| 整层退回 #74/#76 时代的显示驱动 | 把 `phxaccel-Le-backup-20261226-150939/PhxAccel.kext/Contents/MacOS/PhxAccel`（原版 `cbc8fed6…f61bcd`）覆盖回 `/Library/Extensions/PhxAccel.kext/Contents/MacOS/`，`codesign --force --sign -`，重启 |
| 起不来桌面 | 进 Windows（disk1）从 ESP `EFI恢复工具/auxkc-backup/` 取 `PhxAccel.L-E-orig`，或用 `full-EFI-20261226-134610.tar.gz` 整包还原 |

### 14.7 本节新增的恢复资产

| 资产 | 位置 | SHA256 |
|---|---|---|
| 原版 PhxAccel（L/E，Dec 19） | `/Users/mac/Documents/UM790-EFI恢复/phxaccel-Le-backup-20261226-150939/`；ESP `EFI恢复工具/auxkc-backup/PhxAccel.L-E-orig` | `cbc8fed6…f61bcd` |
| 原版 AuxKC | `/Users/mac/Documents/UM790-EFI恢复/auxkc-20261226-151015/AuxiliaryKernelExtensions.kc.old`；ESP `EFI恢复工具/auxkc-backup/…dbtest-old` | `281d4c5a…0912ff` |
| 新 PhxAccel（#85+#89+#83，含异步 flip） | `/Library/Extensions/PhxAccel.kext/Contents/MacOS/PhxAccel`（364,912 B，ad-hoc 签名后 `4a9f4f6d…ab0f43`） | 构建产物 `c7df1830…3eb9953` |
| 构建脚本 | `nullarc/src/phxaccel/build.sh`（`sh build.sh "$PWD/reference/MacKernelSDK"`） | — |

---

## 15. GPU 栈第三批：PR #81（GC 时钟门控 + 空闲降频）+ #88（微秒级 fence 等待）（2026-12-26，已生效）

同一批评估了四个上游 PR，最终**装两个、跳一个、无需一个**：

| PR | 内容 | 处置 | 原因 |
|---|---|---|---|
| #81 | PhxBringup: GC 11.0.1 CG/CGPG 门控 + 空闲 GFXCLK 降频 + AMD CPPC boost | **部分移植**（跳过 CPPC 段） | EFI 里已有专用 `PhxCPPC.kext` 在写 CPPC MSR，两处争写会互相打架 |
| #88 | PhxBringup: 微秒级 fence 等待（spin → 睡到 deadline） | **全量移植** | 替换原来 50 µs `IODelay` / 1 ms `IOSleep` 阶梯轮询 |
| #70 | PhxBringup: `joinPMtree` | **无需移植** | v0.4.0-alpha 基线里本来就是 `provider->joinPMtree(this)` |
| #71 | phxfb: 显示睡眠/唤醒 `MachineState=6` 死锁修复 | **不移植** | 本机 `displaysleep=0` 从不睡屏，收益无法验证；而它要删掉 `kIOFBNotifyDidPowerOn/WillPowerOff` 与 `familyDidWake()`，一旦以后开显示睡眠就没有唤醒通路了 |

### 15.1 #81 实装范围

只取"时钟/电源门控 + 空闲降频"，寄存器与序列照 Linux `gfx_v11_0.c` 的 IP_VERSION(11,0,1)：

- `kRegRlcCgttMgcgOverride`(0xa000+0x4c48) 清 `0x33e`、`kRegRlcCgcgCglsCtrl`(0x4c49)=`0x363f`、`kRegCpRbWptrPollCntl`(0x1260+0x0f62)=`0x00900100`、`kRegCpIntCntl`(0x1de9)/`kRegCpIntCntlRing0`(0x1e0a) 置 idle 位、`kRegSdma0RlcCgcgCtrl`(0x1260+0x005c) 置 FG CG、`kRegRlcPgCntl`(0xa000+0x4c43) 置 CGPG、`kRegRlcPgDelay3`(0x4c78)=`0x1388`；全程包在 RLC safe mode 里（写 3 → 轮询落 sAFE_MODE 位 → 写完写 1）。
- **不做 GFXOFF**：PhxBringup 的 VMID flush / program 访问会直接读 GC 寄存器，一进 GFXOFF 就挂。
- 触发点：`adoptQueue()` 里 `qi == 1`（gfx 队列）成功入队后调一次 `enableGfxClockGating()`。
- 空闲降频：`hangTick()`（500 ms）里跑 `gfxClockCheck()`；队列全空且距最后一次提交超过 `debug.phx_gfx_idle_ms` 就 `SetSoftMaxGfxClk(800)` + `SetHardMinFclkByFreq(0)`；`gpuSubmit()` 末尾把 `gfxClockIdle` 交换回 0 并 `thread_call_enter(gfxBoostCall)` 恢复。

### 15.2 ⚠️ 与 phxboot 的 1100 MHz 上限冲突（必读）

`/Users/Shared/gpu/phxboot.sh` 每次开机收尾都会 `GFX soft-max set to 1100 MHz`（第 10 节的控温手段）。上游 #81 的 boost 写的是 `SetSoftMaxGfxClk(0xFFFF)`＝**无上限**，会把 1100 顶上天的限频悄悄拆掉。

本机改成三档，互不越权：

| sysctl | 默认 | 含义 |
|---|---|---|
| `debug.phx_gfx_active_mhz` | **1100** | 提交时恢复的 SoftMax（与 phxboot 一致；设 0 才回到 0xFFFF） |
| `debug.phx_gfx_idle_mhz` | 800 | 空闲时降到的 SoftMax（设 0 关掉降频） |
| `debug.phx_gfx_idle_ms` | 500 | 空闲判定阈值 |
| `debug.phx_gfx_cg` | 1 | 是否做门控 |
| `debug.phx_fclk_active_mhz` | 1600 | 忙时 HardMin FCLK（0 = SMU 自调） |
| `debug.phx_wait_spin_us` / `_step_us` | 150 / 200 | #88 的 spin 时长与睡眠步长（>4 ms 后步长自动提到 500 µs） |

boot-arg 后门（门控出问题时不必重编译）：`-phxnogfxcg`（关 CG）、`-phxnoidleclk`（不碰时钟上限）。

### 15.3 移植要点（基线是 `v0.4.0-alpha`，上游 diff 直接 apply 会失败）

- `#88` 的 `isStopped()` 在本基线**不存在**（没有 `stopped` 原子量），实现里改用 `hangStop` 判断。
- `#81` 的 `smuMessage` / `PHX_PPSMC_SetSoftMaxGfxClk` / `SetHardMinFclkByFreq` / `SetSoftMaxFclkByFreq` 基线已有，直接复用。
- `#81` 的 thread_call 生命周期：`start()` 里 allocate，`stop()` 里把 `hangStop = true` 提到两个 `thread_call_cancel_wait` 之前，先 cancel/free `hangCall` 再 free `gfxBoostCall`。
- 新 sysctl 的注册/反注册都挂在 `newUserClient()` 那段 `gSysctlUp` 块上，`stop()` 里对应增加反注册，否则 kext unload 会留下悬空 oid。

### 15.4 本机实测（2026-12-26 17:24 开机，phxboot 全流程正常）

```
debug.phx_gfx_gating: 1          # 门控已下发
debug.phx_gfx_gating_calls: 1    # gfx 队列入队时跑了一次
debug.phx_gfx_idle_down: 3       # 空闲降频 3 次
debug.phx_gfx_boost_up: 3        # 提交时抬回 3 次
debug.phx_gfx_smu_resp: 1        # SMU 每次都回 ok
debug.nvaccel_iop_ok: 3401   debug.phxfb_db_flips: 3401   debug.nvaccel_iop_fail: 0
debug.nvaccel_iop_copy_us: 1353   max 12172   vsync_waits: 3520   vsync_late: 0
phx-cpu-temp: 41 °C（此前同负载 47 °C）
```

`iop_ok : db_flips` 仍是 1:1，说明上批的 BAR0 双缓冲 flip 没被这批改坏。

### 15.5 ⚠️ 大坑：phxboot 的"自杀开关"，重启时机不对会让桌面退回软渲染

`phxboot.sh` 有三个自锁文件，踩了会**连续几次开机什么都不做**，表现不是黑屏而是"**画面正常但极卡**"（WindowServer 用 CPU 合成，占 150–190% CPU）：

| 路径 | 作用 |
|---|---|
| `/var/db/phxboot.pending` | 开机时 touch，脚本跑完才删；**下次开机看到它就判定"上次没跑完"** |
| `/Users/Shared/gpu/phxboot-off` | 自杀开关；上一条成立时被 `touch`，之后每次开机只打印 `kill switch present: nothing to do` |
| `/Users/Shared/gpu/phxboot-m2` | 允许 PhxAMDFB 接管面板的标记，被删就退回固件帧缓冲 |

本次事故链：15:56:48 开机脚本还在跑（它要监控 WindowServer 90 s），**15:58 我们就重启去部署新 kext** → 15:58:32 那次开机判定"未完成"，写 off 开关 + `nvram -d phxfb-boot` → 15:59、16:24 两次开机全部跳过，`full.sh kiqsched`、`mesboot claim`、`debug.nvaccel_iop*`、`debug.nvaccel_vsync/sse`、allow 列表全都没执行，于是 `debug.nvaccel_*` sysctl 整个不存在、`debug.phxfb_db_flips` 恒 0。

**换 GPU 栈后要重启时，先确认上一次 phxboot 真的跑完了**：

```bash
tail -3 /var/log/phxboot.log     # 出现 "done HH:MM:SS" 才算完
ls -l /var/db/phxboot.pending    # 不该存在
```

已经踩了就这样救（root）：

```bash
rm -f /Users/Shared/gpu/phxboot-off /var/db/phxboot.pending
touch /Users/Shared/gpu/phxboot-m2
# 然后正常重启，phxboot 会重新走完整流程并把 nvram phxfb-boot 重新武装
```

判据：`sysctl debug.nvaccel_iop_ok` 存在且随 `debug.phxfb_db_flips` 同步增长 ＝ 这次开机 arm 成功。

### 15.6 回滚

| 方式 | 操作 |
|---|---|
| 只关新功能（最轻） | `sysctl -w debug.phx_gfx_cg=0 debug.phx_gfx_idle_mhz=0`（下次重启前有效；持久化就加 boot-arg `-phxnogfxcg -phxnoidleclk`） |
| 回到 #81/#88 之前 | 把 `/Users/mac/Documents/UM790-EFI恢复/phxbringup-backup-20261226-155757/PhxBringup.kext`（`bc3f94…`，含 #81/#88、无诊断计数器）或 `phxbringup-backup-20261226-154357`（`221a317a…`，仅 #76）拷回 ESP `EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup` |
| PhxAccel 一并回退 | 见 14.6 |

当前生效的 PhxBringup：`f397a061e7cf13e9624ffc7f9e691522bf9312586a07d629f07f74072a3be986`（79,680 B，含 #76+#81+#88+诊断计数器+1100 上限修正）。

---

## 16. 玻璃/透明效果与 `vkCreateImage(buffer texture) -> -1000158000` 根因（2026-12-26）

### 16.1 玻璃/透明：之前是被设置关掉的，现已保留开启

`defaults read com.apple.universalaccess reduceTransparency` 原本是 **1**（降低透明度，推测是早前为减 GPU 合成压力设的），所有材质退化成不透明灰板：窗口灰底、菜单栏实心黑、Dock 无玻璃。

改成 `0` 并 `killall Dock` 后（持久化，重启保持）：

- Dock / 输入法候选窗有真实玻璃：壁纸透过来并被压平（模糊在工作）
- Finder 深色侧栏看起来仍很实，是 Tahoe 深色材质本身不透明，不是驱动缺陷
- 另有 `reduceMotion=1`（减弱动态效果），窗口缩放动画与玻璃液体变形动效仍是关的

代价：WindowServer 每帧多做模糊合成，4K 下 GPU 压力更大，也更频繁地走 16.2 那条 buffer-texture 路径。

截图留档：`/Users/mac/Documents/um790-黑苹果/玻璃效果检查-20261226/`

### 16.2 `vkCreateImage(buffer texture) -> -1000158000` 是什么

`-1000158000` = **`VK_ERROR_INVALID_DRM_FORMAT_MODIFIER_PLANE_LAYOUT_EXT`**（`vulkan_core.h:174`）。

链路：豆包 / QQ / Chromium 系用 Metal 后端画界面 → `NVMTLDriver.bundle` 把 Metal 纹理翻译成 Vulkan → RADV/780M。

出问题的具体位置是 `nullarc/src/nmplugin/nvmtl_vk.c` 的 `nvmtl_vk_image_create_buffer_alias_lifetime_body()`（约 7524–7612 行），即"**把一块 buffer 当成纹理别名**"的路径：

1. 应用给一张 256×256、`VkFormat 44`（`B8G8R8A8_UNORM`）、`bytesPerRow=1024`、可采样+可渲染的纹理，内存挂在一块已有 buffer 上。
2. NVMTL 建 `VkImage` 时用 `VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT` + `VkImageDrmFormatModifierExplicitCreateInfoEXT`，把应用的 `rowPitch=1024`、`offset=0` 原样作为 plane layout 传下去（7570 行）。
3. RADV 判定该 plane layout 在这个 modifier 下非法 → 返回 `-1000158000`。
4. 纹理没建出来 → 该 surface 既不能采样也不能当渲染目标 → 应用降级/重建，表现就是豆包窗口色块、错层、残影。

频次：2026-12-26 实测近 10 分钟 **527 次**，多发生在滚动、悬停、下拉、改窗口大小时；开透明后会更密集（模糊需要额外临时纹理）。

### 16.3 修法（A 方案，待实施）

失败即降级，不动 modifier 语义：捕获 `VK_ERROR_INVALID_DRM_FORMAT_MODIFIER_PLANE_LAYOUT_EXT`，去掉 modifier 链用 `VK_IMAGE_TILING_LINEAR` 重建，再用 `vkGetImageSubresourceLayout` 核对驱动给的 `rowPitch`/`offset` 与应用的 `bytesPerRow` 一致才接受（与现有的 `!g_linmod` 分支同一判据）；不一致则销毁并照原样失败，不制造静默错图。

只改用户态 `NVMTLDriver`，不重启系统，重启豆包即可验证。

### 16.4 部署与验证（2026-12-26 17:40 起）

已把 A 方案编进用户态 `NVMTLDriver` 并替换 `/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver`（旧版本备份在 `UM790-EFI恢复/NVMTLDriver.pre-drmext-<时间戳>`，同时保留 `NVMTLDriver.pre-pr74`）：

| 项 | 值 |
| --- | --- |
| 部署后二进制 sha256 前 16 位 | `e7d491880a782574` |
| 大小 | 1,575,504 B（与 #74 版同尺寸，仅代码段内容不同） |
| 部署后二进制里的新日志串 | `rebuilt as plain LINEAR` 存在（`strings` 命中 1 次） |
| 需重启什么 | 只是用户态驱动，**重启 App 即可**，不用重启系统/AuxKC |

验证要点：

1. 老进程（部署前就启动的豆包、Safari 等）仍然映射旧 dylib，**必须重启 App** 才会走新路径。
2. 新进程里初始化会打印 `vk: VK_EXT_image_drm_format_modifier present - a buffer texture's row pitch is the app's own bytesPerRow (explicit DRM linear layout)`，可据此确认新库已加载。
3. 部署后 17:41–18:10 窗口内 `vkCreateImage(buffer texture) -> -1000158000` **没有新增**（这段时间新起的 Safari、ControlCenter 都走通了 256×256 pitch 1024 的 buffer texture 路径），日志里也没出现降级行——说明这批新进程本来就没触发坏路径。
4. 最终的针对性复现仍要落在豆包：由 191 次/窗口的失败源自己重开一次，才能看到 `buffer texture: … rebuilt as plain LINEAR` 或 `LINEAR tried pitch …`（后者代表驱动给的 pitch 与应用 `bytesPerRow` 不一致，会照原样失败，属预期保护）。

排查注意事项（踩过的坑）：`log show --last Nm` 与 `--start/--end` 在本机对 `CONTAINS` 谓词的过滤并不可靠，会把窗口外的老条目一起带出来；判断"有没有新增"一定要看每行自带的时间戳，不能只看 `wc -l` 的计数。

### 16.5 真正的失败形态：行距不是 256 的倍数（2026-12-26 18:31 定案）

重启豆包复现后，失败样本跟 256×256/1024 那个假设**不是同一类**：

| 样本 | 行距 | 是否能被别名 |
| --- | --- | --- |
| 300×150 VkFormat 44 | 1216 B | 否（1216 % 256 = 192） |
| 2000×200 VkFormat 44 | 8000 B | 否（8000 % 256 = 64） |
| 256×256 / 3840×480 | 1024 / 15360 B | 能（都是 256 的倍数，本来就走 modifier 成功） |

结论：RADV 只对 **256 B 对齐**的行距提供线性别名（无论走不走 modifier），所以 A 方案（降级 plain LINEAR）对这些行距**注定拿不到同 pitch**，`vkGetImageSubresourceLayout` 的校验会正确地拒绝——不是校验错，是这条路本身不存在。

**最终改法（已生效）**：在 `nvmtl_vk_image_create_buffer_alias_lifetime_body()` 里加一道前置判断，`g_linmod && row_pitch % 256` 直接快速返回 -1，让调用方既有的兜底接管——`NVMTLObjects.m` / `NVMTLDevice.m` 里本来就有"私有图 + 每次使用时由 GPU 在 IOSurface 的导入页之间拷贝"的通道（日志 `item 7: surface … -> a private image, copied in and out by the GPU over the surface's imported pages`）。这样不再先付一次注定失败的 `vkCreateImage`，纹理也不会变成 nil。

**18:31 重启豆包后的实测（窗口 18:31:31–18:34:18）**：

| 指标 | 结果 |
| --- | --- |
| `vkCreateImage(buffer texture) -> -1000158000` | **0 次**（改前同一窗口 8 次、更早 527 次/10 分钟） |
| 256 对齐快速拒绝 | 11 次（每次一行日志，不再调用 RADV） |
| 私有图兜底接管 | 23 次（`surface … 300x150 … a private image`） |
| 部署后驱动 sha256 前缀 | `601e9101`（含 `not a multiple of 256 B` 新串） |

代价：这些非 256 对齐的小 tile（Chromium canvas 的 300×150、2000×200）从零拷贝别名变成 GPU 双拷，属可接受的正确性优先；想再追回零拷贝，只能改 RADV 的线性行距约束，不在用户态可做范围内。

**远程重启豆包的办法**（本次验证用的）：脚本 `/Users/mac/Documents/um790-黑苹果/vkfix/verify2.sh`，用 `launchctl bootstrap gui/$(id -u) <plist>` 托管执行，这样豆包退出不会连带杀掉脚本；跑完记得 `launchctl bootout` 并删掉 `~/Library/LaunchAgents/` 里的 plist，否则每次登录都会重启豆包。另外提权在无人应答时用 `echo <密码> | sudo -S` 比 `osascript … with administrator privileges` 可靠（后者会弹 SecurityAgent 框，远程没人点就卡住）。

## 17. 第三批上游移植：#69 + #68 + #90（2026-12-26 19:0x）

| PR | 内容 | 落地方式 | 状态 |
| --- | --- | --- | --- |
| #69 | phxboot 先等 `debug.nvaccelfb` 出现再 arm 帧缓冲，避免"NMXAccel 起了但 sysctl 还没发布"就判定启动失败 | 仓库 `tools/phxctl/phxboot.sh` + 安装位置 `/Users/Shared/gpu/phxboot.sh`（两处 hunk 因本地已有改动，手工等价替换） | 已生效（下次开机生效） |
| #68 | AIR 里 `air.static_init` 的函数常量预特化 + ipsccp/sccp/adce，专治 CoreAnimation `ogl_metal_uber` 那类 694 KB IR（原每次 miss 6–7.7 s、吐 685 KB SPIR-V） | `NVMTLLibraryLoad.m` +543 行（`Makefile` 的测试挂钩因本机 Makefile 结构不同跳过，测试脚本已落盘） | 已编译部署，未触发 |
| #90 | 描述符写入走位掩码 + 密集栈数组 + `max_tex` 快照，address table 只填实际绑定的纹理槽 | `nvmtl_vk.c`（干净应用，无冲突） | 已生效 |

部署与验证：

- 新驱动 sha256 前缀 `641aa0978ed31703`，1,558,080 B；旧版（`601e9101`）备份在 `UM790-EFI恢复/NVMTLDriver.pre-68-90-20261226-190326`。
- 19:03 重启豆包后（新 pid 6625）实测窗口 19:03:40–19:11：

| 指标 | 结果 |
| --- | --- |
| `vkCreateImage(buffer texture) -> -1000158000` | 0 |
| 非 256 对齐快速拒绝 → 私有图兜底 | 8 → 8（1:1，说明每个都接住了） |
| `debug.nvaccel_iop_fail` | 0 |
| `debug.phxfb_db_flips` = `debug.nvaccel_iop_ok` | 220,007 = 220,007 |
| `debug.phxfb_hwcursor` / `debug.phx_gfx_gating` | 1 / 1 |
| 崩溃/异常 | 无 |

**#68 为什么这次没看到效果**：它只对"含 `air.static_init` 的 AIR 模块"生效，本机命中者就是 CoreAnimation 那个 uber shader；而翻译结果有磁盘缓存，缓存命中时根本不走编译，所以日志里 `fc dce` 只有我自己 grep 的那两行。要真正量它，需要在**清掉 shader 缓存后重启 WindowServer**（等价于注销重登）跑一次冷编译——远程环境下会断会话，留到下次本人在机器前做。

## 18. #68 冷编译实测 + 第四批移植：#66 + #75（2026-12-26 23:2x）

### 18.1 清 shader 缓存跑冷编译的正确姿势

翻译结果的磁盘缓存有两处，**清的时候必须两边一起清**，否则 root 侧（WindowServer 用）命中缓存照样不编译：

```bash
mv ~/Library/Caches/nvmtl           ~/Library/Caches/nvmtl.bak-$(date +%Y%m%d-%H%M%S)
sudo mv /var/root/Library/Caches/nvmtl /var/root/Library/Caches/nvmtl.bak-$(date +%Y%m%d-%H%M%S)
```

本次清掉的是用户侧 131 MB / 3790 文件 + root 侧 101 MB。清完重启即等价于"冷编译开机"，不需要注销重登——重启本来就会起新的 WindowServer。副作用是首次登录到桌面明显变慢、各 App 首次启动都要重编 shader，属预期。

### 18.2 #68 实测结果（23:27:42 开机，缓存为空）

WindowServer 在 23:27:56.067–23:28:01.208（**5.1 s**）内编译了 8 个 uber shader 变体，每个都被预特化 + DCE 裁掉：

```
fc dce: pruned 694193 -> 100653 B (84 loads folded, 75 dead fns)
fc dce: pruned 694193 -> 102841 B (84 loads folded, 74 dead fns)
┄ 共 8 个变体，体积 694 KB -> 100–110 KB
```

即 694 KB IR → 约 100 KB，折叠 84 个全局 load、灭掉 73–75 个死函数，8 个变体平均 0.6 s/个。`iconservicesagent` 的小 shader 顺带裁掉（65,717 → 18,871 B）。**结论：#68 有效，且只在冷编译路径体现，暖缓存下看不出差别。**

### 18.3 #69 的验证结论（与原预期不同，重要）

| 项 | 本次开机 |
| --- | --- |
| 开机 → `armed and released` | 23:27:42 → 23:27:53，11 s |
| arm → 脚本 `done` | 23:27:53 → 23:29:27（约 94 s 的 settle 等待） |
| `nvram -p \| grep phxfb-boot` | `1` |
| `phxboot.log` 收尾 | `WindowServer pid 197, frames on the panel 2873` → `PhxAMDFB armed for the next boot` → `done 23:29:27` |

历史每次 arm 也都在 6–11 s 区间（15:18:56→15:19:02、17:24:24→17:24:31 等），**`done` 后段那 ~90 s 是脚本主动等 panel 出帧再写 nvram 的固定等待，不是 arm 慢**。所以 #69 的价值是"不抢跑、等 `debug.nvaccelfb` 真就绪再 arm"，不带来开机提速，别再按"缩短 107 s"去期待它。

同窗口运行时计数：`nvaccel_iop_ok` = `phxfb_db_flips` = 5126、`iop_fail` = 0、`-1000158000` = 0、256B 不对齐快速拒绝与私有图兜底 26:26、`phx_gfx_active_mhz` = 1100。

### 18.4 第四批：#66 + #75 移植要点

| PR | 内容 | 落地情况 |
| --- | --- | --- |
| #66 | (a) 同一 command buffer 内对 buffer-copy 纹理的 `nvmtlSurfaceIn` 去重（`_bufInSeen[16]`）；(b) SPIR-V 里 `op==71 / wc==4 / w[i+2]==34` 的 heap 边界修正；(c) 描述符 copy 集合走 `NVMTL_COPY_HAS` 位掩码；(d) 线性别名行距按厂商粒度判断（AMD 256 B，其它 32 B）；(e) `vmMap` 支持只读 PTE，host 导入 BO 在 `kIODirectionInOut` 失败时回落 `kIODirectionOut` + 清 `0x40` 位 | (a)(b)(c)(d) 已应用；(e) 基线本机代码已含，diff 里那段是干净重复。`Makefile` 测试挂钩与 `tests/test_native_vm.py` 因本机结构不同跳过 |
| #75 | 多平面 IOSurface 导入 + `nvmtl_vk_cmd_image_host_upload`（命令缓冲内直接做 host→image 上传，不再每次同步 bilateral 拷贝） | 已应用；`nvmtl_vk.h` 声明 hunk 冲突（本地已有 `nvmtl_vk_is_integrated`），手工补插一行 |

冲突处理：`patch -F3` 后剩 3 个 reject——`Makefile`、`nvmtl_vk.c` 的 2964/3078 两处（都是 #90 已重写过的描述符快照区，语义重复，丢弃）、`tests/test_native_vm.py`（本机无此文件）。手工补的是 `nvmtl_vk.h` 的一行 extern 声明。

部署：

- 新驱动 sha256 前缀 `759bbd2e27b075ce`（签名后 1,634,240 B，含 #68/#90/#66/#75），旧版（`bb679bb3`）备份在 `UM790-EFI恢复/NVMTLDriver.pre-66-75-20261226-233221`。
- 新 `PhxBringup` sha256 前缀 `c8086b5257aa5461`（79,696 B，含只读 PTE 映射路径），旧版（`f4da960e`）备份在 `UM790-EFI恢复/phxbringup-backup-20261226-233221`。
- ESP 挂在 `disk0s1`（`sudo diskutil mount disk0s1`），kext 路径 `/Volumes/EFI/EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup`，拷完要 `chmod 755`。

### 18.5 回滚

```bash
# 用户态驱动
sudo cp /Users/mac/Documents/UM790-EFI恢复/NVMTLDriver.pre-66-75-20261226-233221 \
        /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
sudo codesign --force --sign - /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
# 内核侧
sudo diskutil mount disk0s1
sudo cp /Users/mac/Documents/UM790-EFI恢复/phxbringup-backup-20261226-233221/PhxBringup \
        /Volumes/EFI/EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup
sudo chmod 755 /Volumes/EFI/EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup
```

### 18.6 第四批重启验证（23:36:05 开机）

| 项 | 结果 |
| --- | --- |
| arm / done | 23:36:19 释放，`done 23:37:50`，`phxfb-boot 1` |
| `PhxBringup` 加载 | `org.drip.PhxBringup (1.0.0)`、`com.luuumi.PhxAccel (0.1)` 均在 `kmutil showloaded` |
| 新驱动 | `759bbd2e27b075ce` 生效 |
| `nvaccel_iop_ok` = `db_flips` | 1446 = 1446（`iop_fail` 0） |
| `vsync_waits` / `vsync_late` | 1424 / **0** |
| `iop_copy_us` 累计 | 1371 µs / 1446 帧（**<1 µs/帧**，显示路径已无主机拷贝） |
| `-1000158000` | 0 |
| 非 256 对齐快速拒绝 → 私有图兜底 | 23 → 23（1:1，`300x150 row 1216`、`2000x200 row 8000` 都走兜底） |
| #75 多平面导入 | 已走通：`newTextureWithDescriptor:iosurface:… plane:0 (3840x480 fmt 80)` |
| 崩溃 / 渲染报错 | 无（`lazy air` 解码 0 failed） |

结论：#66+#75 无回归，#75 的多平面 IOSurface 导入与命令缓冲内 host 上传路径实际被 Doubao / WindowServer 命中。`copy_us` 已低到 <1 µs/帧，说明"非 256 行距走双拷"的开销在本机不是瓶颈——后续不必再为这条路径优化。

## 19. "4K30 限制"其实已经不存在：面板是 4K60，问题在刷新率上报（2026-12-26 23:40 – 12-27 00:10）

### 19.1 先纠正旧结论：不是 4K30，是 4K60

早期结论（第 10 节前后）"macOS 侧因 PhxFB 驱动限制为 3840x2160@30Hz，Windows 侧可 4K60" **已经不成立**。实测证据：

| 证据 | 数值 | 说明 |
| --- | --- | --- |
| `ioreg` PhxFB 属性 | `PhxFBHTotal = 4000`、`PhxFBVTotal = 2222` | OTG0 真实时序 |
| 反算像素时钟 | 4000 × 2222 × 60 = **533.28 MHz** | 标准 4K60 CVT-RB，必须 HDMI 2.0 才能跑 |
| `PhxFBRefreshMilliHz` | `60000` | `measureRefresh()` 从 OTG 帧计数器实测 |
| `debug.phxfb_vbl_n` 增速 | **60/s**（5 s 300 tick） | VBL 定时器锁在 60 |
| `debug.phxfb_db_flips` 增速 | 56–58/s | 屏幕实际翻页率 |

结论：**固件开机时已经把 HDMI 2.0 的 4K60 CVT-RB 点亮了**，`PhxFB` 是 passthrough，不参与模式设置，只是把固件点的时序读出来上报。旧结论应该改成"4K60 扫描 + 系统不知道自己是 60Hz"。

### 19.2 真正的问题：系统侧刷新率是 0

修前实测：

```
CGDisplayCopyDisplayMode → refresh: 0.0 Hz
可选模式列表：只有一个 3840x2160 @0.0
CVDisplayLink 回调 → 53.0 fps
```

根因在 `src/phxaccel/accel/phxfb.cpp` 的 `getTimingInfoForDisplayMode()`：它原来直接 `appleTimingID = kIOTimingIDInvalid` 就返回，**一份 detailed timing 都不给**。CoreGraphics 算不出刷新率就报 0，CVDisplayLink 便没有可靠的时间基准，回调落在 53fps 一带。

### 19.3 修法：用实测 OTG 时序合成 detailed timing

```cpp
const uint32_t ht = fHTotal > fWidth ? fHTotal : 4000;
const uint32_t vt = fVTotal > fHeight ? fVTotal : 2222;
const uint32_t mhz = fRefreshMilliHz ? fRefreshMilliHz : 60000;
dt->pixelClock = ((uint64_t)ht * vt * mhz) / 1000;   // 533 280 000 Hz
dt->horizontalActive = fWidth;  dt->horizontalBlanking = ht - fWidth;
dt->verticalActive = fHeight;   dt->verticalBlanking = vt - fHeight;
dt->numLinks = 1; dt->bitsPerColorComponent = 8;
info->flags = kIODetailedTimingValid;
```

数值全部来自开机实测（`fHTotal/fVTotal/fRefreshMilliHz`），不是写死常量；换面板或换时序会自动跟着变。**只改上报，不碰扫描路径**。

### 19.4 重启后的实测结果（2026-12-27 00:01 开机）

| 指标 | 改前 | 改后 |
| --- | --- | --- |
| `CVDisplayLink` 回调 | 53.0 fps | **58.7 / 58.7 / 58.8 fps**（连测三次） |
| `NSScreen.maximumFramesPerSecond` | 60 | **60** |
| `CGDisplayMode.refreshRate` | 0.0 | **仍是 0.0** |
| `debug.phxfb_vbl_n` | 60/s | 60/s |
| 面板时序 | 4000×2222 | 4000×2222 |

### 19.5 `CGDisplayMode.refreshRate` 为什么还是 0（重要，别重复踩）

查 WindowServer 自己持久化的显示记录 `~/Library/Preferences/ByHost/com.apple.windowserver.*.plist`，Mode 字典里**根本没有 refresh 字段**——WindowServer 从 IOFramebuffer 取模式信息时压根不读刷新率，我们填的 `IODisplayModeInformation.refreshRate = 60<<16` 和新的 detailed timing 都被丢掉。

判断：这与 `getAttributeForConnection(kConnectionFlags)` 返回 `kIOConnectionBuiltIn` 有关——WindowServer 对"内置面板"这一类走的是"刷新率未知/可变"分支，因此固定回 0（Apple 自家笔记本屏在现代 macOS 上这个 API 也常返回 0）。这也解释了为什么 `NSScreen.maximumFramesPerSecond` 是 60 而老 API 是 0。

**后果面**：现代 App（走 `NSScreen` / `CVDisplayLink`）拿到的都是 60，已经正常；只有少数用 `CGDisplayModeGetRefreshRate` 兜底的老代码可能仍按 30 走。

### 19.6 未做的实验（评估过，暂不动）

把连接类型从 `kIOConnectionBuiltIn` 改成外部（`kConnectionFlags` 返回 0、`getAppleSense` 的 `displayType` 换 DP/HDMI 类），WindowServer 会走外部显示器分支，`CGDisplayMode.refreshRate` 大概率能变 60。

代价与风险（这就是没做的原因）：

- 要改 kext + 重建 AuxKC + 重启
- **亮度控制可能失效**：现在走 `AppleBacklightDisplay` + DCN PWRSEQ PWM，标成外部后这条链路可能不再被接管
- 色彩配置、Night Shift、多显示器检测行为都可能变
- 收益只覆盖"老 API 兜底 30"那少数场景

### 19.7 本轮资产

| 项 | 位置 / 值 |
| --- | --- |
| 新 `PhxAccel` | `/Library/Extensions/PhxAccel.kext`，sha256 前缀 `0a0784b1565ab3f9`（签名校验通过） |
| 旧 `PhxAccel` 备份 | `UM790-EFI恢复/gpu-stack-20261226-233954/PhxAccel.pre-timing-235019`（`baf1d6d9`） |
| 整栈备份 | `UM790-EFI恢复/gpu-stack-20261226-233954/gpu-stack.tgz`（49 MB）+ `efi-oc.tgz`（33 KB，OC 的 `PhxBringup.kext` + `config.plist`） |
| 源码提交 | `0019e6a`（phxfb detailed timing） |
| 回滚 | `bash ~/Documents/um790-黑苹果/vkfix/rollback-timing.sh` 然后重启 |
| 测量脚本 | `vkfix/mode.swift`（CG 模式/刷新）、`vkfix/vsync.swift`（CVDisplayLink）、`vkfix/screen.swift`（NSScreen maxFPS） |

**踩坑记录**：`disk0s1` 这种盘号会随开机变化（本轮重启后 macOS 的 EFI 从 `disk0s1` 变成了 `disk1s1`，`disk0s1` 变成 Windows 的 MSR 分区），脚本里挂 EFI 必须按 `diskutil list | grep "EFI EFI"` 动态取，别写死。

### 19.8 如果目标是 4K120（雷鸟鹏7 面板支持）

不是这一层能碰的：`PhxFB` 是 passthrough，完全不写 OTG/DCN 模式设置。要 4K120 得自己实现 DCN 3.1.4 的模式设置 + HDMI 2.1 FRL 链路训练，工程量是几千行量级，和现在这套架构不是一个层次。

## 20. DP/HDMI 音频：Apple 的 HDA 控制器已经 attach，VoodooHDA 抢不到设备（2026-12-27 02:00 – 10:50）

### 20.1 结论先行

1. **软件栈本来就是通的**：`HDAU@0,1`（`pci1002,1640`）挂着苹果自带的 `IOAudioHDAController`，并建出 `IOAudioHDAEngine`（描述 `HDMI`，2 声道 48 kHz，`IOAudioHDAEngine:hdmi-1640-0,1-0`）；CoreAudio 里那个 "HDMI" 设备在播放时 `IOAudioEngineState=1`。
2. **VoodooHDA 这条路在本机无效**：kext 能加载，但拿不到设备——`1002:1640` 已被苹果的 `IOAudioHDAController` 先认领，IOKit 一个设备只给一个驱动。
3. **"被当成内置屏"不是瓶颈**：系统既然已经为这个口建出了音频引擎，说明内置/外接分类没有挡住音频路径。缺的是"端点里没内容（ELD 空）+ 显示侧 AFMT 没被真正编程"。

### 20.2 本轮之前已经排除的（复用，别重做）

| 项 | 状态 |
| --- | --- |
| `HDEF@0,6` `layout-id 07` + `AppleALC 1.9.9` | 在位，内置声卡正常 |
| `hda-gfx=onboard-1` 两侧配对 | `HDAU` 与核显都有该属性，`ioreg` 可见 |
| 默认输出设备被错挂到 `Headphones` | 已用 `/tmp/setaudio.swift` 切到 HDMI（设备 id 80） |
| DIG/AFMT/DTO 寄存器只读探针 | DIG3 是唯一 enabled 链路；DTO0/DTO1 PHASE 全 0 = 音频包闸门关闭 |
| `=4` 级写入（DTO + AFMT3 + SAMPLE_SEND，不碰 Azalia） | 全部落盘有回读，闸门已打开，**仍然无声** |
| `=3` / `=1`（Azalia 端点扫描 / `AUDIO_ENABLED`） | **从未真正执行过**（当时用了 `timeout`，macOS 无此命令，整条没跑）；历史上一次端点全扫卡死过整机 |

### 20.3 VoodooHDA 3.6.8 实验（做了，失败，已回滚）

参考 `luuumi-dev/nullarc` [#27](https://github.com/luuumi-dev/nullarc/issues/27) 里 QiRanChenk 的报告：他把核显 HD-audio 功能 `1002:1640` 交给 VoodooHDA 3.6.8 驱动，`Info.plist` 只匹配 `IOPCIMatch = 0x16401002`，并说 "AppleGFXHDA would not attach"。

做法：

```bash
# 1. 取 VoodooHDA 368，删掉 IONameMatch=HDAS 的 personality，只留 IOPCIMatch
/usr/libexec/PlistBuddy -c "Delete :IOKitPersonalities:VoodooHDA" Info.plist
/usr/libexec/PlistBuddy -c "Set :IOKitPersonalities:VoodooHDA-HDMI:IOPCIMatch 0x16401002" Info.plist
# 2. 放 /Library/Extensions/VoodooHDA.kext，chown root:wheel + ad-hoc codesign
# 3. 重建 AuxKC（5 个成员），并同步 StashedExtensions 与 kcgen 的 cdHash
sudo kmutil create -n aux -a x86_64 -B <Preboot>/boot/System/Library/KernelCollections/BootKernelExtensions.kc -z -x \
  -p /Library/Extensions/PhxAccel.kext -p /Library/Extensions/VoodooHDA.kext \
  -p /Library/Extensions/HighPointRR.kext -p /Library/Extensions/HighPointIOP.kext \
  -p /Library/Apple/System/Library/Extensions/AppleMobileDevice.kext \
  -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc
```

结果（2026-12-27 10:43 开机）：

| 检查 | 结果 |
| --- | --- |
| AuxKC 成员 | `kmutil inspect` 里确实有 `org.voodoo.driver.VoodooHDA 3.6.8` |
| 开机自动加载 | **没有**（`kextstat` 无 voodoo） |
| 手动 `kmutil load -p` | 成功，`kextstat` 出现 `org.voodoo.driver.VoodooHDA (3.6.8) E25BA5AD…` |
| 是否拿到 `1002:1640` | **没有**：`ioreg -rn HDAU` 底下仍是 `IOAudioHDAController → IOAudioHDAEngine` |
| 有没有 `VoodooHDADevice` 实例 | 没有 |
| 音频设备列表 | 与装之前完全一样 |

原因：`1002:1640` 早已被苹果的 `IOAudioHDAController`（`IOAudioFamily` 里的通用 HDA 控制器）接管，IOKit 不会让第二个驱动抢同一设备。手动加载只能在"设备已归属"之后发生，所以只能空转。

**要让 VoodooHDA 上位，必须先把苹果的 HDA 控制器从 `HDAU` 上摘掉**（改匹配/打内核补丁/属性注入），属于另一类高风险改动，收益不确定，不做。

### 20.4 为什么 QiRanChenk 的报告在本机不成立

他写的是 "AppleGFXHDA would not attach" —— 本机 `HDAU` 上 attach 的不是 `AppleGFXHDA`，而是 `IOAudioHDAController`，而且引擎已经建好。两台机器（本机 `8845HS`/`26.7.3`，他那台 `8745HS`/`26.7.2`，GPU 都是 `1002:1900`、DCN 3.1.4）在这点上表现不同，很可能是他换掉了 DMUB 固件、由自己的 daemon 点第二头之后整条栈的时序差异导致。

**教训**：他那个仓库里音频段他自己没写"实测"两个字（其它功能他都写"实测/没有实测过"），只有单人单机自证；照抄前要先做这种"设备归属"级别的低成本确认。

### 20.5 唯一还剩的路（不建议现在做）

补 `hdmimode.py` 里的 `audio_endpoint()`：按 EDID 的 CTA 块写 HDMI 口的音频端点（音箱分配、LPCM 通道/采样率/位深、显示器名字），走 `AZF0ENDPOINT1` 的 index/data 对 `0x384c`/`0x384d`，最后 `verb 0x54` 开 hot-plug 端点。

风险点就在 `0x384c/0x384d` 的间接访问——**正是上次把整机搞进重启循环的区域**（一次端点全扫卡死）。要做也必须单条写入 + 逐条回读，绝不全扫。

替代方案：USB 声卡或蓝牙音响，走系统原生路径，零风险。

### 20.6 本轮资产与回滚

| 项 | 位置 / 值 |
| --- | --- |
| VoodooHDA（已改匹配，未安装） | `/Users/Shared/gpu/kexts/VoodooHDA-hdmi.kext`（CDHash `7583dac465447ce48e13acd42d70c765c2498826`） |
| AuxKC 备份（装 VoodooHDA 之前） | `/Users/Shared/gpu/backup/aux.kc.before-vhda-1041.kc`（1179648 字节） |
| 当前 AuxKC | 已还原为上面那份；kcgen 里 VoodooHDA 条目已删；`/Library/Extensions` 无 VoodooHDA |
| PhxAccel | `7887ff729ae3c79359c1fe3c22606d06`（音频前那版），CDHash `409ab9e6…`，与 AuxKC 配套 |
| 音频日志守护（已停用） | plist 移到 `/Users/Shared/gpu/local.phxaudio.plist.disabled` |

### 20.7 崩溃与恢复记录（重要）

- 02:10 与 10:37 两次都是「`PhxAMDFB` 接管面板后几十秒硬死」，没有 panic，只有 `shutdown_stall`。下次开机脚本看到 `phxboot.pending` 还在，会自动写 `phxboot-off`、撤掉武装、退回固件帧缓冲——**代价是毛玻璃/透明效果全没**（没有 Metal，不是系统设置问题），必须手动清 kill switch 才能恢复加速。
- 恢复加速三步（macOS 侧即可，不用去 Windows）：

```bash
sudo rm -f /Users/Shared/gpu/phxboot-off
sudo touch /Users/Shared/gpu/phxboot-m2
sudo nvram phxfb-boot=1
# 重启
```

- 从 Windows 侧救急（连桌面都进不去时）：挂 `S:`（macOS 的 ESP），给 `boot-args` 前面加 `-phxfboff`，`plutil -lint` 后卸载，重启即回固件帧缓冲。

### 20.8 换了 kext 二进制必须同时更新三处（本次踩到第二次）

`/Library/Extensions` 里的二进制不会自动进内核。系统用 `/var/db/KernelExtensionManagement/AuxKC/CurrentAuxKC/` 下的**暂存副本 + `com.apple.kcgen.instructions.plist` 里的 cdHash** 生成 AuxKC，换二进制必须三处一致：暂存副本、cdHash、以及 `/Library/KernelCollections/AuxiliaryKernelExtensions.kc` 本身（用 `kmutil create -n aux …` 重建，不能用 `--update-all`，SSV 只读）。运行时 `kmutil load` 对非 AuxKC 成员一律 `not approved to load`。

## 21. 分辨率档位：8 秒自动回退（2026-12-27 10:50 – 11:15）

### 21.1 事故本身

上一版给 `PhxAMDFB` 放开了 5 档模式（3840x2160 / 3200x1800 / 2560x1440 / 1920x1080 / 1600x900，`nominal` 用 `fWidth/fHeight × num/den` 算）。用户点了 2560x1440 后**黑屏只剩鼠标**，并且 WindowServer 把这个模式写进 `~/Library/Preferences/ByHost/com.apple.windowserver.<UUID>.plist`（`Mode.IODisplayModeID = 3`），于是每次开机重现。

救急（在 Windows 侧）：给 `S:\EFI\OC\config.plist` 的 boot-args 前加 `-phxfboff`，重启即回固件帧缓冲。同时 `nvram -d boot-args` 清掉 NVRAM 里的旧串，避免 OC 的 `Add` 被残留值盖住。

**根因**：这个帧缓冲是 passthrough，从不重设 OTG。`nominal ≠ pixel` 的档位能选中，但管道仍按 4K 扫描，合成器换成 2560x1440 的 surface 后就什么都不剩。

### 21.2 机制：驱动上报状态 + 用户态看门狗

驱动侧（`src/phxaccel/accel/phxfb.cpp`）新增两个**只读** sysctl：

| sysctl | 含义 |
| --- | --- |
| `debug.phxfb_mode` | 当前模式号：`-1` = 没有 `PhxAMDFB`（`-phxfboff`），`1` = 原生，`2..5` = 缩放档 |
| `debug.phxfb_luma` | 扫描输出 surface 的平均亮度（0–255，抽 8192 个像素，走 carve-out 的系统内存视图 `aliasMap`，不需要截屏权限），`≈0` = 面板上什么都没有 |

用户态 `/Users/Shared/gpu/phxmoded`（源码 `tools/phxmoded/phxmoded.swift`，`swiftc -O` 编译，LaunchAgent `local.phxmoded`，`RunAtLoad` + `KeepAlive`）每 0.4 s 读一次 `debug.phxfb_mode`：

1. 是 `1` → 记住当前 `CGDisplayMode` 对象（内存里）+ 指纹写 `~/Library/Application Support/phxmoded/lastgood.json`，清 trial；
2. 变成 `2..5` → 写 `trial.json`（存上一档）→ **8 秒倒计时** → 连采 3 次 luma（间隔 0.5 s，取最大值）：`>4` 判定可用、`≤4` 判定黑屏 → `CGConfigureDisplayWithDisplayMode(…, .permanently)` 切回上一档并清 trial；
3. 开机时若见到 `trial.json`（上次在试用期里死掉）→ 先恢复，再做别的。

判据**只看 `debug.phxfb_mode`，不看宽/像素比**：这台机器的正常状态是「1920x1080 looks-like on 3840x2160」的 HiDPI，用宽高比判会被误判成缩放档（第一版就踩了，日志里 11:09:59 那次假 trial）。

### 21.3 实测（本机，4 档全试）

```
switching to 2560x1440 pixel 2560x1440
 4s: mode=3 luma=0
14s: mode=1 luma=174        <- 守护已回退
phxmoded.log: trial: mode 3, 1920x1080@3840x2160 -> 2560x1440@2560x1440, 8 s
              luma: best 0 over 3 samples = empty surface
              trial: mode 3 renders nothing, restoring 1920x1080@3840x2160
              apply: 1920x1080@3840x2160 -> ok
```

3200x1800 / 1920x1080 / 1600x900 同样 `luma 0`，同样被拉回。**结论：4 个缩放档在这套 passthrough 栈下都渲染不出来**，8 秒回退是它们唯一的安全网；真要能用的多档，必须在 kext 里真正重设 OTG（PPLL + eDP 链路），那是另一件事。

想要彻底不看见这些档位：boot-args 加 `-phxfbnomodes`，只报原生一档。

### 21.4 装新 kext 时同步过的三处（本次一次到位）

| 位置 | 值 |
| --- | --- |
| `/Library/Extensions/PhxAccel.kext` | md5 `282daa45d674506c4f67b5d3d58025a2`，CDHash `6065deea3fa2b0bf9557d8f27a699f39d0c1c31b` |
| `/var/db/KernelExtensionManagement/AuxKC/CurrentAuxKC/StashedExtensions/0A9BB9F2-…/PhxAccel.kext` | 同一 md5 |
| `…/CurrentAuxKC/com.apple.kcgen.instructions.plist` → `kextsToBuild:com.luuumi.PhxAccel:cdHash` | `6065deea…` |

`AuxiliaryKernelExtensions.kc` 2883584 字节，成员：`com.luuumi.PhxAccel 0.1` / `HighPointRR` / `HighPointIOP` / `AppleMobileDevice`。

### 21.5 回滚

```bash
# 只退模式表，保留加速与新 sysctl
#   boot-args 加 -phxfbnomodes
# 退到 8 秒守护之前那一版（单档、无 sysctl）
sudo cp /Users/mac/Documents/UM790-EFI恢复/PhxAccel.premodes-1227-1050 /Library/Extensions/PhxAccel.kext/Contents/MacOS/PhxAccel
# 然后重建 AuxKC（见 20.8 的命令），重启
```

守护本身的开关：`launchctl bootout gui/$(id -u)/local.phxmoded`（或删 `~/Library/LaunchAgents/local.phxmoded.plist`）。

### 21.6 现场健康读数（11:15）

`db_flips 8535 == iop_ok 8535`、`iop_fail 0`、`mode 1`、`luma 231`、`reduceTransparency 0`（毛玻璃在）。

---

## 22. 显示熄屏 / 唤醒：BLON 门控 + 新帧亮屏（2026-12-29，已生效）

### 22.1 结论先行

- macOS 的**显示睡眠**（`pmset displaysleepnow`、空闲熄屏）走的是 `PhxAMDFB::setPowerState(ordinal)`，**不是** `kIOPowerAttribute`。上一次改动后实测：`pmset -g log` 记了 `Display is turned off/on`，但 `bl_off` 计数仍 0、`PhxTrace` 里没有 `powr` —— 边沿在 `setPowerState`。
- 之前为什么“熄屏什么都不做”：`-phxfbext` 让连接报成外接，`start()` 里就**不创建背光 handler**（`fBacklight` 为空），而旧 `displayPower()` 第一行是 `if (!fBacklight || ...) return;` —— 直接返回。屏幕能黑是固件电路自己黑的，驱动层没参与，所以醒来是旧画面/闪一下。
- 这不是 S3。S3 在本平台没有（同类机型 ACPI 只暴露 `S4 S5`）；要做整机低功耗睡眠只能走 S0i3 整套栈（`PhxS0ix` + `PhxCPPC` + 定制 `SSDT-DEEPIDLE`，强绑定 EC），不在本次范围。

### 22.2 实现（`src/phxaccel/accel/phxfb.cpp`）

| 位置 | 做法 |
| --- | --- |
| `backlightWrite()` | 管 `PANEL_BLON`（PWRSEQ0 `0x34c0+0x2f14` bit0）：亮度 0 → 清 bit0 并**回读刷新**（posted write 落到链路）；亮度 >0 → 仅在 `PWRSEQ bit4` 且 `OTG0_OTG_CONTROL(0x5001) bit0` 都成立时才拉起，链路没起来绝不清醒点亮 |
| `displayPower()` | **不再依赖 `fBacklight`**，直写 PWM。熄屏：duty 0 → 断 BLON → `flipHome()` → 关光标；唤醒：先挂 BLON，等新帧落地再亮 |
| `vblFire()` | 揭幕门控：`debug.phxfb_db_flips` 一变（新帧），立即 `backlightWrite(saved)`；250 ms 内无新帧兜底亮，不会卡黑屏。VBL 是软件定时器（按实测刷新率 tick），熄屏期间天然就是心跳 |
| `setPowerState()` | 接上 `displayPower(ordinal != 0)`，仍立即 `kIOPMAckImplied`，不在控制器线程排队 |
| `debug.phxfb_bl_test` | 可写 0/1 直接走同一条熄灭/唤醒代码，**免重启**验证 |

### 22.3 实测（12-29 09:14，单次重启后；脚本 `/Users/Shared/gpu/diag/bltest.sh`）

```text
手测  sysctl -w debug.phxfb_bl_test=0 / =1
      bl_off 1 · bl_on 1 · bl_reveal_ok 1 · bl_reveal_tmo 0
系统  pmset displaysleepnow + caffeinate -u
      pm_off 1 · bl_off 2 · pm_on 2 · bl_reveal_ok 2 · bl_reveal_tmo 0
```

内核日志（`log show --last 4m | grep "PhxAccel.*backlight"`）：

```text
backlight: display power off, level 1024, blon off
backlight: display power on,  level 1024, blon held
backlight: wake revealed (fresh frame), level 1024      # 17 ms（第二次 62 ms）
```

### 22.4 新增 sysctl（均已补进 `kFbOids[]`，不补会是 unknown oid）

`debug.phxfb_bl_off` / `bl_on` / `bl_reveal_ok` / `bl_reveal_tmo` / `wake_deflash` / `pm_off` / `pm_on` / `bl_test`

### 22.5 版本与回滚

| 项 | 值 |
| --- | --- |
| 二进制 | md5 `60f1e97e0e890bd08888fd062b7bc9c3`，UUID `3E5E637A-660D-3F15-A3BC-9CEB53534A27` |
| 留档 | `/Users/mac/Documents/UM790-EFI恢复/PhxAccel.pmhook-1229-0925`（前一版 `PhxAccel.blonwake-1229-0908`） |
| 回滚 | boot-args 加 `-phxfboff`；或 `sudo cp UX…/PhxAccel.blonwake-1229-0908` 后重建 AuxKC 重启 |

只想关掉“等新帧”的门控、保留 BLON 熄灭：`sudo sysctl -w debug.phxfb_wake_deflash=0`（立即点亮，可能闪一下旧帧）。

### 22.6 EDID / DDC 线的状态（用户已叫停，勿再推进）

合成的 128 字节 EDID（`phxEdidBuild`）、三个 `IODisplayEDID/EDID/EDID,DDC0` 属性、假 I2C 从机状态机仍在代码里；实测 macOS 只问过一次 `kConnectionSupportsLLDDCSense`，**从不调 `getDDCBlock()`、不走 DDC**，`AppleDisplay` 仍是 `unkn/0x717`。当前二进制包含这段代码但 `-phxfbext` 下不触发。

### 22.7 空闲定时熄屏实测（09:20，`displaysleep 1` 加速验证后已恢复 10）

```text
09:19:55  pmset: Display is turned off        ← 系统侧先宣告
09:20:09.920  backlight: display power off, level 1024, blon off   ← 驱动真正切 BLON（滞后约 14 s，属正常 dim→blank 节奏）
09:20:11.479  backlight: display power on,  level 1024, blon held
09:20:11.592  backlight: wake revealed (fresh frame)               ← 112 ms
```

计数收尾：`pm_off 2 · pm_on 3 · bl_off 3 · bl_on 3 · reveal_ok 3 · tmo 0`。结论：**定时熄屏与 `displaysleepnow` 走同一条 `setPowerState` 边沿**，只是晚十几秒到驱动；空闲熄屏可以放心用。

`pmset -a displaysleep 10`，`sleep` 仍 0（不做整机睡眠）。

---

## 23. RADV flat 弱绑定剥离（2026-12-29，已生效，零重启）

### 23.1 做了什么

Mesa 的 `libvulkan_radeon.dylib` 在 Darwin 上用 `-undefined dynamic_lookup` 链接，ld64 把 RADV **未实现**的 Vulkan 入口点全记成 `BIND_SPECIAL_DYLIB_FLAT_LOOKUP`（序号 -2）的 weak-import 指针绑定，共 **6601 条**。dyld 每次加载这个镜像都要逐条平铺扫描进程内所有镜像（与是否命中无关），代价就是加载变慢。这些槽在 `__DATA` 里本来就是 0、进程内也没有任何镜像能提供，删掉不影响任何真实绑定（保留 92 条真实 dylib bind）。

脚本来自上游 `lhdswl/mechrevo-wujie14-macos-tahoe`，本地留档：`/Users/mac/Documents/um790-黑苹果/strip_radv_flat_binds.py`（支持 `--check` 只检不改）。

### 23.2 关键坑：改哪一份

`NVMTLDriver.bundle` 里写死的加载路径是 **`/Library/GPUBundles/nvmtl/`**，不是 `…/CoreTypes.bundle/Contents/Library/PhxGPU/nvmtl/`。两份文件 md5 相同（`ef5c2bd5…`），但只有前者被实际加载——第一版只改了 PhxGPU 那份，实测 `MTLCreateSystemDefaultDevice` 与进程启动**毫无变化**（235→270 ms / 0.24 s），差点判定“这项没收益”。两份现已都处理。

### 23.3 实测（编译成二进制的冷进程，5 次取中位）

| 指标 | 原库 | 剥离后 | 倍数 |
| --- | --- | --- | --- |
| `LC_DYLD_INFO_ONLY bind_size` | `292776 B` | **`712 B`** | 剥离 6601 条 |
| `dlopen`（裸库） | 214.7 ms | **2.0–4.5 ms** | ~50–100× |
| 进程启动 `real`（含 MTL 设备创建） | **0.24 s** | **0.03 s** | ~8× |
| `MTLCreateSystemDefaultDevice` 冷启 | **235.8 ms** | **22.8 ms** | ~10× |

功能验证：`addk` 计算内核 4096 线程 → `out[0]=1.0`、`out[4095]=4096.0`、`status=4`（completed）；`system_profiler SPDisplaysDataType` 正常（3840×2160 / UI 1920×1080）；`NVMTL lazy air … 0 failed`；无 GPU Restart / panic。

### 23.4 部署与回滚

```bash
# 剥离（两份都做，一次性）
sudo python3 /Users/mac/Documents/um790-黑苹果/strip_radv_flat_binds.py /Library/GPUBundles/nvmtl/libvulkan_radeon.dylib
sudo codesign --force --sign - /Library/GPUBundles/nvmtl/libvulkan_radeon.dylib
sudo codesign --verify --strict /Library/GPUBundles/nvmtl/libvulkan_radeon.dylib

# 回滚（原库备份，直接覆盖即可，签名随文件一起回来）
sudo cp -p /Users/mac/Documents/UM790-EFI恢复/libvulkan_radeon.GPUBundles.pre-strip-1229.dylib /Library/GPUBundles/nvmtl/libvulkan_radeon.dylib
```

改动只在这两个 dylib，**不碰 kext、不碰 SSV、不用重启**；升级/重装 `NVMTLDriver.bundle` 或换 RADV 产物后需要重跑一次。

---

## 24. VCN 4.0.2 硬解移植：阶段 1（只读预检通过，2026-12-29）

本机此前 `VTIsHardwareDecodeSupported`：`avc1/hvc1/av01/vp09` **全 false**，视频全走 CPU。上游无界14 的 VCN 不靠 kext 里的 C 函数上电，而是**用户态逐条 MMIO 写寄存器**跑完 `vcn_v4_0_start_dpg_mode`，所以关键只是"kext 有没有暴露那几把螺丝刀"。核对结果：`phxctl` 已有 `regs/wreg/vram/vramw/stage/loadfw`，`PhxBringup` 有 `DBG_WRITE_REG(108)`/`DBG_VRAM_WRITE(109)`/`DBG_FW_STAGE(104)`/`DBG_PSP_LOADIPFW(105)`/`DBG_DOORBELL(110)`，唯一缺口是 SMU 消息白名单里没有 `PowerUpVcn`。

阶段 1 已完成（零风险、零重启）：

| 项 | 结果 |
| --- | --- |
| 固件 `vcn_4_0_2.bin` | 395,664 B，md5 `80a57662b73e69fd15adaa501072bf51` ✓ |
| 布局生成 | `area 289bb833…`(724,992 B)、`ram 769bfa03…`(216 B) 与上游 md5 完全一致（说明 IP 布局相同） |
| kext 补丁 | SMU 白名单加 `PowerUpVcn 0x07` / `PowerDownVcn 0x06`，编译通过，产物 md5 `1f88ea0e…`，**未安装** |
| `vcn_up.sh --check`（纯只读） | **passed**：`phxboot.log done 09:15:41`、`C2PMSG_64 0x80c20000`(bit31=idle)、SMU resp `0x1629a=1`、`UVD_POWER_STATUS 0xffffffff`(VCN0 从未上电)、`GB_ADDR_CONFIG 0x242` |
| `vcn_up.sh --dry` | 8 步流程打印正常 |

部署位置：`/Users/Shared/gpu/fw/vcn_4_0_2.bin`、`/Users/Shared/gpu/vcnup/{vcn_up.sh,vcn/}`；源与计划在 `/Users/mac/Documents/um790-黑苹果/vcn/PLAN.md`。

阶段 2（下一轮）：装 PhxBringup → 重启 → **先武装 90 s 自动重启看门狗** → `vcn_up.sh --run`，判定 `M1 PASS` + decode create/destroy IB 的 `fence 2`。阶段 3 才轮到三套 VideoToolbox 插件与 `debug.phx_av1_cap`（我们这份 `PhxAccel` 没有该 sysctl，要一并移植）。

### 24.1 阶段 3 预置（同日离线完成，未安装）

三套 VideoToolbox 插件已离线归档并核对，与我们的 kext 是**同一套 ABI**（`UC_TYPE 'N48N'`，只用 selector 0/1/3/4/5/6/7/8/21，均在 `PhxBringup` 已有）：

| 产物 | 状态 | 落地位置 |
| --- | --- | --- |
| `PhxVADriver.bundle`（H.264/HEVC/VP9 AVD 加速器） | 已归档，ad-hoc 签名，x86_64 | `…/CoreTypes.bundle/Contents/Library/PhxGPU/` |
| `AMDRadeonVADriver2.bundle`（GVA 桥） | 同上 | 同上 |
| `PhxAV1VideoDecoder.bundle`（系统级 `av01` VT 解码器） | 同上；`CMDependencies` 要求 `IOGVAVP9Decode` 键 | 同上 |
| `PhxMediaExtensions.app` + `PhxAV1Decoder.appex`（沙盒 ME 路径） | 同上 | `/Applications/` |

真正的阻塞是 kext 里**没有 VCN 提交路径**，缺口 7 项（详见 `vcn/PLAN.md` 阶段 3 详勘）：`doSubmit` 拒 `ip_type 7`（`PhxBringup.cpp:2031/2095`）、无 VCN0 统一 ring 的 adopt/门铃/fence（上游 `gpuSubmitVcn` 等，约 600–900 行）、无 MMHUB VMID 1..15 池、QUERYINFO 未置 `PHXN_INFO_VCN`、无 `debug.phxvcn`、`PhxAccel` 缺 `debug.phx_av1_cap`/`phx_hevc_boardid`、`NVMTLDriver` 不在进程内注册 AV1。

已备好：`vcn/stage/`（可直接拷贝的三套插件 + 宿主 app）、`vcn/install-vcn-plugins.sh`（`--install/--rollback/--status`，语法已校验，未执行）、`vcn/repo-files/`（上游原件）。急停开关：`/Library/GPUBundles/phxva-off`。

### 25. VCN 4.0.2 “能不能上电”已实机验证（M1 PASS，零重启）

原先以为必须先把白名单 kext 装进去重启才能试 SMU。其实 `smuMessage()`（`PhxBringup.cpp:1480`）就是 4 笔 MMIO 加一次轮询，用 `phxctl wreg/regs` 手写同一序列即可绕过 `doDbgSmu` 白名单，**不需要换 kext、不需要重启**。

序列（与 kext 完全一致）：`RESP(0x1629a)=0` → `ARG(0x16292)=arg` → `MSG(0x16282)=msg` → 轮询 `RESP != 0` → 读 `ARG`。脚本：`vcn/m1_probe.sh`（预检 + 上电 + 判读 + PowerDownVcn 归还，每步 `sync` 落日志到 `vcn/logs/`）。

实测（2026-12-29 09:51，本次启动、VCN 从未被碰过）：

| 寄存器 | 上电前 | `PowerUpVcn(0x07)` 后 |
| --- | --- | --- |
| SMU `RESP 0x1629a` | `0x00000001` | `0x00000001`（10 ms 应答） |
| `UVD_POWER_STATUS 0x7e02` | `0xffffffff` | **`0x00000001`** |
| `UVD_PGFSM_STATUS 0x7e01` | `0xffffffff` | `0x2aaaaaaa` |
| `UVD_VERSION 0x7e6e` | `0xffffffff` | **`0x00040002`（= VCN 4.0.2，IP 版本对上了）** |

结论：**SMU 在这块 APU 上接受 VCN 上电，块能起来，IP 版本正确**。之前“VCN 到底有没有被 BIOS/PSP 关死”的最大不确定性消掉了，600–900 行的提交路径移植值得做。

两个副作用要记下：

- `PowerDownVcn(0x06)` 回 `OK` 但 `UVD_POWER_STATUS` 仍读 `0x00000001`——下电是延迟的，本 boot 内 VCN 已算“被碰过”，跑完整 8 步必须重启拿干净起点（`vcn_up.sh` 预检也是这么要求的）。
- 因此顺手把白名单 kext 装进了 ESP：`EFI/OC/Kexts/PhxBringup.kext` 现在是 `md5 1f88ea0e…`（旧 `14834c72…` 备份在 `UM790-EFI恢复/PhxBringup.pre-vcnwhitelist-1229/`）。OC 注入不需要签名（新旧都是 unsigned，`amfi=0x80` 放行）。

重启后跑完整 8 步：`echo sbjsw | sudo -S -p '' sh vcn/run_m2.sh`（自带 180 s 看门狗，卡死自动重启，日志落 `vcn/logs/`）。

### 26. VCN 4.0.2 完整 8 步：M1 PASS（2026-12-29）

M1 的前置（SMU 是否接受 `PowerUpVcn`）在不换 kext、不重启的前提下先用 `phxctl wreg` 手写 SMU 邮箱验掉了（见 25 节）。装白名单 kext 重启后跑 `vcn_up.sh --run`，8 步全绿：

| 步骤 | 关键读回 |
| --- | --- |
| 1 PSP LOAD_IP_FW VCN(13) | `kr 0/status 0`，67 ms，fw_addr `0x8008a10000` |
| 2 SMU PowerUpVcn | `resp 0x01 OK`，`POWER_STATUS 0x1`，`VERSION 0x00040002` |
| 3 stage vcn0_area.bin | 724,992 B @ VRAM `0x4a00000` |
| 4 DPG 模式 | `PG_MODE|PG_EN` = `0x105` |
| 5 PSP LOAD_IP_FW VCN0_RAM(49) | `kr 0`，1 ms（VCPU 启动） |
| 6 统一 ring | BASE `0x4a00000`，SIZE `0x400`，`RB_ENABLE 0x1ff`，`fw_shared 0x101→0x001` |
| 7 ring test | WPTR `0x40` → RPTR `0x40`（1 次读到位） |
| 8 IB 测试 | create-session → **fence 1**；destroy → **fence 2** |

`M1 PASS: VCN0 ring test and decode create/destroy IB test passed`。fence 是 VCPU 自己写进 VRAM 的，所以这不是“寄存器能写”，而是 **VCN 真的在执行 IB**。VCN 提交路径的移植自此有实机依据。

**这次踩到两个坑，都已修：**

1. **VCN 开着 DPG + ring 时关机会把 WindowServer 卡死。** 10:01 那次关机，WindowServer 主线程 40 s 没 checkin，被 WATCHDOG 杀掉（`bug_type 409`、`displayState OFF`），表现成“黑屏只剩鼠标，一两分钟后重启”。→ `run_m2.sh` 默认 `POWER_DOWN=1`，跑完先把 VCN0 关掉。
2. **外壳脚本自己的 bug。** `set -u` 下 `$rc，`（中文逗号紧贴变量名）被 bash 当成变量名 `rc，`，报错退出 → 看门狗没被 disarm，到点执行了系统重启。→ 变量全改 `${rc}`，看门狗 disarm 放进 `trap EXIT`，预检失败路径也不会留定时器。

脚本：`vcn/m1_probe.sh`（零重启验上电）、`vcn/run_m2.sh`（8 步 + 看门狗 + 下电收尾），日志在 `vcn/logs/`，计划与缺口表在 `vcn/PLAN.md`。

## 27. 阶段 3 完成：VCN 硬解插件 + AV1 硬编注册（2026-12-29）

### 27.1 硬解部分

- `PhxGPU/VideoPlugIns/PhxAV1VideoDecoder.bundle`、`PhxAV1VideoEncoder.bundle` 装到 `/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU/VideoPlugIns/`，并软链到 `/Library/Video/Plug-Ins/`（root:wheel，重签并 `codesign --verify --strict` 通过）。
- 系统级 VT 插件目录同时有 `PhxVADriver.bundle`、`AMDRadeonVADriver2.bundle`（软链到 `/Library/GPUBundles/`），`local.vcnboot` 开机自启把 VCN ring 拉起来。
- 真样片 4K H.264 / HEVC 硬解通过；`vtprobe` 结果 `h264=true hevc=true av1=true vp9=false`。
- VP9 为 false 不是缺陷：Apple 只给 AV1 提供 IOAVD 能力键，上游同样不发布 VP9 能力键（PhxAccel 里的 `IOGVAVP9Decode` 与上游一致）。

### 27.2 AV1 硬编：缺的一步是进程内注册

直接装 `PhxAV1VideoEncoder.bundle` 后 `VTCompressionSessionCreate('av01')` 报 **-12908**：VideoToolbox 需要进程内调用
`VTRegisterVideoEncoderWithInfo` / `VTRegisterVideoDecoderWithInfo` 注册，光有 bundle 不够。

- 在 `src/nmplugin/NVMTLDevice.m` 的 780M Metal 设备初始化分支（`initWithAcceleratorPort`，vendor `0x1002`）里加入 AV1 解码 + 编码双注册，并用 `_dyld_register_func_for_add_image` 兜底等 VideoToolbox 后加载；
- 路径做 4 级父目录 root 属主校验；提供热开关：`/Library/GPUBundles/phxva-no-enc`（关编码）、`phxav1-off` / `/Users/Shared/gpu/av1-hw-off` / `phxva-off`（关解码）。
- 验证：`phx_av1 selftest` 1080p/4K 8&10bit 全过（PSNR 57–62 dB）；系统级 VT 1080p 60 帧编码 60/60（EncoderID `com.wujie14.videotoolbox.videoencoder.av1.phx`）；VT 编→解往返 4K 15/15、1080p 30/30。
- 测试工具：`vcn/av1vt.m`（`av1vt [w h n]`，先建 Metal 设备再 VT 编→解往返并统计 VCN submits）、`phxctl/phx_av1`。
- git：nullarc `84c0278`。

## 28. boot-args 去掉 `cpuname`：防 Tahoe `AppleSystemInfo` SIGBUS（2026-12-29，已生效）

- 改 ESP `EFI/OC/config.plist` 与 NVRAM：`revpatch=sbvmm,cpuname` → `revpatch=sbvmm`，`revcpu` 1→0（保留 `revcpuname="AMD Ryzen 9 7940HS"`）；`NVRAM/Delete` 补 `cpuname` 相关键，live nvram 删除 `revcpu`/`revpatch` 变量。
- 备份：`/Users/Shared/gpu/backup-pre-cpuname-20261229-122922/config.plist`、ESP `config.plist.bak-cpuname-*`。
- 重启后验收：boot-args 只剩 `revpatch=sbvmm`，无 `rev*` nvram 变量；`debug.phxvcn/phxmmvm/phx_av1_cap` 全 1；CPU 仍显示 `8-Core Intel Xeon W`；`vtprobe` 不变。

## 29. 合并上游 RADV 性能包（PR #67/#68/#73/#74/#75）进本地 NVMTLDriver（2026-12-29）

- 上游 `install_upstream_perf_pack.sh` 是热替换整个 NVMTLDriver 二进制，但该二进制只有 AV1 解码注册、**没有编码器注册**，直接装会破坏 27 节的 AV1 硬编；且它假设 PhxGPU 布局（软链），本机现役是 `/Library/GPUBundles/NVMTLDriver.bundle` 实目录。
- 改为源码合并：把上游 `scripts/macmini/` 的 7 个 wujie14 NVMTL 源码（NVMTLDevice.m / NVMTLDevice_contract.m / NVMTLEventSync.m / NVMTLLibraryLoad.m / NVMTLObjects.m/.h / nvmtl_vk.c/.h）覆盖到 `nullarc/src/nmplugin/`，补入缺失的 `nvmtl_sampler_key.h`（取自 luuumi-dev/nullarc），上游 AV1 注册块替换为 27 节自写的 **解码+编码双注册**版本（绝对路径指向 `PhxGPU/VideoPlugIns/`），沿用 `nvmtl_phx_av1_register()` 调用点。
- 产物标记齐全：`matched AMD Phoenix family accelerator`、`multi-plane surface host-import`、`pso cache: HIT`、`fc fast-memo: HIT`、`VkPipelineCache`、`barrier fix: promoted`、`NVMTL_NO_BARRIER_FIX`、`fc dce: pruned`、`integrated UMA default OFF`、`G13 surface-in async`、`PhxAV1_VTEncoder`；导出符号含 `_nvmtl_surface_prune`、`_nvmtl_compute_pso_cache_key`、`_nvmtl_fc_fast_key`、`_nvmtl_phx_av1_register`、`_nvmtl_fc_dce_air`、`_nvmtl_vk_is_integrated`、`_nvmtl_vk_cmd_image_host_upload`。
- 构建：`src/nmplugin/build.sh /Users/mac/Documents/um790-黑苹果/nullarc-build/Vulkan-Headers/include` → `NVMTLDriver.new` 1,627,864 B。
- 部署：备份 `/Users/Shared/gpu/backup/NVMTLDriver.pre-perfpack-20261229-125402`，替换后重签并 `codesign --verify --strict` 通过；杀 `VTDecoderXPCService`/`VTEncoderXPCService` 后新进程即用新驱动。
- 验收：`av1vt 1920 1080 30` → 30/30 编 + 30/30 解，submits 203→268，stuck=0；`vcn/mtlsmoke`（新增 Metal compute+render 冒烟）→ `RADV PHOENIX` 设备、compute 1024 线程全对、渲染取色正确，`SMOKE PASS`；`libvulkan_radeon.dylib` flat-namespace 绑定 0（已剥离）。
- git：nullarc `65b62cd`（本地仓库，origin 为上游 luuumi-dev/nullarc，仅本地提交）。
- 回滚：把 `NVMTLDriver.pre-perfpack-20261229-125402` 拷回 `/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver` 并重签；WindowServer 等老进程仍需下次重启才全量切到新驱动。

## 30. PhxNativeMetal v62 零 Vulkan 原生 Metal 驱动上线（2026-12-29）

### 30.1 结论先行

- 从上游 `lhdswl/mechrevo-wujie14-macos-tahoe` 取预编译已签名 `PhxNativeMetal v62`（`NVMTLDriver.bundle`，x86_64，UUID `B0357A13-6D8E-365A-8C8F-29C436759A74`，18 MB，零 Vulkan/零 RADV/零 LLVM，内含 AV1 解码+编码双注册），热切换后**新进程立即生效**，A/B 可秒切回 RADV。
- 热试水（apps-only，不动 WindowServer）全部通过：`mtlsmoke` 显示 `AMD Radeon 780M (PhxNativeMetal)`，compute 1024 线程与渲染三角形结果正确（`SMOKE PASS`）；`av1vt` 1080p 30/30 编 + 30/30 解、4K 15/15 编 + 15/15 解，EncoderID 仍为 `com.wujie14.videotoolbox.videoencoder.av1.phx`；`vtprobe` h264/hevc/av1=true。
- 已置 `/Users/Shared/gpu/phx-native-windowserver` 门禁，**重启后 WindowServer 才切到 PhxNativeMetal**（当前 WindowServer 仍在内存里跑旧 RADV）。

### 30.2 本机 A/B 布局（适配本地：不再动系统 PhxGPU 目录）

| 路径 | 内容 |
| --- | --- |
| `/Library/GPUBundles/NVMTLDriver.bundle` | 符号链接（唯一 active 入口，PhxAccel 的 `MetalPluginName` 仍指向它） |
| `/Library/GPUBundles/NVMTL-RADV.bundle` | 原现役 RADV 包（29 节性能包 + 27 节 AV1 编解码注册 + `libnvmtl_translate.dylib` + `air-runtime`） |
| `/Library/GPUBundles/NVMTL-Native.bundle` | 安装后的 PhxNativeMetal v62（重签校验通过，导出符号仅 `_OBJC_CLASS_$_NVMTLDevice`/`_OBJC_METACLASS_$_NVMTLDevice`，`otool -L` 无 Vulkan/LLVM/translator） |
| `/Users/Shared/gpu/phx-native-v62/NVMTLDriver.bundle` | 上游原件留档 |
| `/Users/Shared/gpu/switch_metal_driver.sh` | 本地切换脚本（`--status/--install/--native/--radv/--native-windowserver/--upgrade-ws/--off`） |
| `/Users/Shared/gpu/phx-native-windowserver` | WindowServer 原生门禁（**缺它重启会让 WindowServer 拿到 nil 设备 SIGABRT**） |
| `/Users/Shared/gpu/phx-native-off` | 全局熔断（native 对所有进程返回 nil，仅作标记用） |

- 关键：`nvmtl-allow.txt` 里的 `!WindowServer` 只对旧 RADV 驱动生效；native 包自带别名类只认 `-` 开头的拒绝项和 `phx-native-windowserver` 门禁，所以无需改白名单（phxboot 每次开机仍会重写该文件，保持兼容）。
- 本地布局与上游不同（上游是 `PhxGPU/NVMTLDriver.bundle` + `PhxGPU/Native/NVMTLDriver.bundle`，本机原来是实目录），因此没直接跑上游 `switch_metal_driver.sh --upgrade-ws`，改用等价本地脚本完成同样步骤（先迁 RADV 为实包再建软链索引）。

### 30.3 卸载 / 回滚

```bash
sudo bash /Users/Shared/gpu/switch_metal_driver.sh --radv     # 软链切回 RADV 并删 WS 门禁
# 之后再正常重启一次，WindowServer 与所有进程回到 RADV
```

- 黑屏/无桌面兜底：现有 `phxboot.sh` 在 WindowServer 90 s 内崩 3 次会 `m2_fail` → 关 PhxAMDFB 并自动重启进固件帧缓冲；届时从手机 SSH 或 Ubuntu 跑 `sudo bash /Users/Shared/gpu/switch_metal_driver.sh --radv; sudo rm -f /Users/Shared/gpu/phxboot-off; sudo touch /Users/Shared/gpu/phxboot-m2; sudo nvram phxfb-boot=1` 再重启一次即可回到 RADV 桌面。
- 切换前全量备份：`/Users/Shared/gpu/backup/pre-phxnative-20261229-125833/`（含 `NVMTLDriver.bundle.active-radv.tgz`、`PhxGPU.tgz`、`PhxAccel.kext`、`esp/config.plist`、`OC-Kexts.tgz`、`nvram.plist`、`ioreg.txt`、`sysctl.txt`、`SHA256SUMS.txt`）。

### 30.4 重启后实机验收（2026-12-29 13:03 开机）

| 检查项 | 结果 |
| --- | --- |
| phxboot | `PhxAMDFB on the panel: 1`，13:04:55 `done`，`phxfb-boot=1` 已重新武装，pending 清除 |
| WindowServer | `vmmap`/`lsof` 确认加载 `/Library/GPUBundles/NVMTL-Native.bundle/Contents/MacOS/NVMTLDriver`；PID 200 |
| 其他 GUI 进程 | Finder / loginwindow / ControlCenter / Safari 均加载 `NVMTL-Native.bundle` |
| 崩溃报告 | 13:03 开机后 `DiagnosticReports` 新增 0 条 |
| 显示 | `debug.phxfb_mode=1`、`luma=231`、`iop_ok=4678`、`iop_fail=0` |
| Metal 冒烟 | `mtlsmoke`：设备 `AMD Radeon 780M (PhxNativeMetal)`，compute + render `SMOKE PASS` |
| AV1 硬编 | `av1vt 1920 1080 30`：30/30 编 + 30/30 解；`vtprobe` h264/hevc/av1=true |
| VCN | `vcnib`: submits=65 stuck=0；`debug.phxvcn/phxmmvm/phx_av1_cap` 全 1 |
| WindowServer 占用 | 旧 RADV 约 `30.7% CPU / 442 MB RSS` → 原生约 `21–22% CPU / 380 MB RSS` |

### 30.5 打开软件速度的 A/B 实测（2026-12-29）

用 `scripts/gpu/tools/devbench.m`（新进程建 Metal 设备 + 编译 1 个最简 compute 管线）分别在两种驱动下冷进程各跑 5 次（RADV 测试完后已立刻切回 Native 并恢复 WS 门禁）：

| 指标 | RADV（旧） | PhxNativeMetal v62 | 对比 |
| --- | --- | --- | --- |
| 创建 Metal 设备（预热后） | 23.3–27.6 ms | 17.5–22.4 ms | 约快 5–6 ms |
| 首个 compute 管线编译（预热后） | 37.7–39.7 ms | 1.5–2.8 ms | **约 15×** |
| 设备 + 管线总耗时（预热后） | 63.6–66.9 ms | 19.0–24.5 ms | **约 2.8×** |
| 首次冷编译（首跑） | 291–344 ms | 377–397 ms | 基本同量级（系统着色器缓存主导） |

- 结论：体感提速来自「驱动初始化 + 首个管线编译」；普通 App 主体启动仍由磁盘/框架加载主导（`launchbench.py` 测 Calculator/Safari 从 `open` 到进程出现约 67–68 ms，主要由 LaunchServices 决定，区分不出驱动差异）。
- 附带：`WindowServer` 从旧 RADV 约 30.7% CPU / 442 MB RSS 降到 21–22% / 380 MB；`debug.phxfb_mode=1`、`iop_fail=0`。

### 30.6 第二次重启复核 + 四项收益清单收尾（2026-12-29 14:22 开机）

- `phxboot` 14:22:43 开始、14:24:19 `done`，`phxfb-boot=1` 重新武装，`pending` 清除；`WindowServer`（PID 200）确认加载 `NVMTL-Native.bundle`；本次开机后 `DiagnosticReports` 新增 0 条；`phxfb_mode=1`、`luma=234`、`iop_ok=4326 / iop_fail=0`。
- `av1vt 1920 1080 30`：30/30 编 + 30/30 解；`vcnib submits=71 stuck=0`；`debug.phxvcn=1`。
- 四项收益全部完成：① boot-args 去 `cpuname`（`revpatch=sbvmm`、`revcpu=0`）；② 上游 RADV 性能包已源码合并进 `NVMTL-RADV.bundle`（PR #67/#68/#73/#74/#75 + 我们的 AV1 编解码注册）；③ AV1 硬编已注册并实测通过（VP9 为上游同款能力键限制，非缺陷）；④ PhxNativeMetal v62 原生 Metal 上线（零 Vulkan，A/B 秒切）。
- nullarc 本地提交的源码补丁留档：`docs/patches/nullarc-av1-perfpack.diff`（843d792..65b62cd，仅文本源码，不含二进制）。

## 31. 涉及的 Git 仓库与上游项目记录（2026-12-29 汇总）

| 项目 | 上游地址 | 本机路径 / 状态 | 用途 |
| --- | --- | --- | --- |
| 本文档与脚本仓库（自建） | `git@github.com:xudong7930/um790rtx-macos-tahoe-efi.git`（网页 `https://github.com/xudong7930/um790rtx-macos-tahoe-efi`） | `/Users/mac/Documents/um790-黑苹果/um790rtx-macos-tahoe-efi`，`main` 与 origin 同步 | README、切换/基准脚本、EFI 恢复脚本、补丁留档 |
| NullMoth / nullarc（RADV Metal 插件 + PhxBringup/PhxAccel 基础） | `https://github.com/luuumi-dev/nullarc.git` | `/Users/mac/Documents/um790-黑苹果/nullarc-build/nullarc`，partial clone（blob:none），detached HEAD `65b62cd`；本地多出 2 个提交 `84c0278`（AV1 编解码 VT 注册）、`65b62cd`（合并上游性能包），**未推送上游**（origin 非本人仓库），源码补丁留档在 `docs/patches/nullarc-av1-perfpack.diff` | 29 节性能包合并目标、`src/nmplugin` AV1 注册与构建 |
| 无界 14 macOS Tahoe 上游（`lhdswl`） | `https://github.com/lhdswl/mechrevo-wujie14-macos-tahoe`（tarball：`https://codeload.github.com/lhdswl/mechrevo-wujie14-macos-tahoe/tar.gz/refs/heads/main`） | 不常驻 git clone；2026-12-29 解压到 `/tmp/wj14/mechrevo-wujie14-macos-tahoe-main`（`/tmp` 重启会清）。关键产物已落盘：`/Users/Shared/gpu/phx-native-v62/NVMTLDriver.bundle`（v62，UUID `B0357A13-6D8E-365A-8C8F-29C436759A74`，回退用）；`/Users/Shared/gpu/phx-native-v64/NVMTLDriver.bundle`（v64，UUID `92E4CAEB-A63B-3C79-B7F9-EC311A166EE7`，现役）；`vcn/repo-files/` 有其中 `apps/`、`scripts/` 参考副本 | 27 节 AV1 插件、29 节 RADV 性能包源码（`scripts/macmini/*_wujie14.*`）、30 节 PhxNativeMetal v62、`switch_metal_driver.sh` 原型、README 部署红线 |
| Vulkan-Headers（Khronos） | `https://github.com/KhronosGroup/Vulkan-Headers.git` | `/Users/mac/Documents/um790-黑苹果/nullarc-build/Vulkan-Headers`，commit `b32b336`（Update for Vulkan-Docs 1.4.372） | `src/nmplugin/build.sh` 编译 NVMTLDriver 的头文件 include |
| Linux 内核（Linus） | `https://github.com/torvalds/linux.git` | 原 `/Users/mac/Documents/um790-黑苹果/linux-dc`（sparse clone，commit `e5f0a69` / Linux 6.17）；2026-12-29 清理已删，需要时重新 `git clone --sparse --filter=blob:none` 并 sparse-checkout 三个 `drivers/gpu/drm/amd/{amdgpu,display,include}` | VCN 4.0.2 / PSP / MMHUB / SMU 寄存器与初始化流程参考（M1 8 步移植） |
| MacKernelSDK（Acidanthera） | `https://github.com/acidanthera/MacKernelSDK`（tarball `.../tar.gz/refs/heads/master`） | `/Users/mac/Documents/um790-黑苹果/nullarc-build/MacKernelSDK-master`、`mksdk.tar.gz` | kext 编译头文件与静态库 |
| GenSMBIOS（corpnewt） | `https://github.com/corpnewt/GenSMBIOS` | 未常驻克隆（早期生成三码/机型用） | 生成 MacPro7,1 SMBIOS（现已写入 config.plist，不再重复生成） |

补充说明：

- 上游 `lhdswl/mechrevo-wujie14-macos-tahoe` 自身说明其基础来自 `luuumi-dev/nullarc`；其 `native-metal` 编译栈还依赖 Mesa 的 NIR/ACO（上游源码/预编译产物已包含，未在本机单独建 git 仓库）。
- 本机 `nullarc` 的两个本地提交只在本地（未推送到 `luuumi-dev/nullarc`，避免污染上游）；若以后要在 GitHub 留存，可 fork 到 `xudong7930/nullarc` 后推送，或直接用 `docs/patches/nullarc-av1-perfpack.diff` 重建。
- 历史文档中提及但不属于当前依赖的：VoodooHDA 3.6.8（DP/HDMI 音频实验已回滚，已否决）；SimpleHDA、MacButler/Mac 管家、PhxS0ix/PhxCLPC、WujieBar 等上游项目均未纳入本机 V1 栈。


## 32. 上游 v64 + AV1 解码 D-1 用户态升级（2026-12-29 14:38）

- **PhxNativeMetal v62 → v64（免重启热替换）**：从上游 `scripts/macos/build-out/native-metal/NVMTLDriver.bundle` 取预编译签名包（md5 `22a64fe6b6feea0e610d16a4f321301b`，UUID `92E4CAEB-A63B-3C79-B7F9-EC311A166EE7`），暂存到 `/Users/Shared/gpu/phx-native-v64/`，改 `switch_metal_driver.sh` 的 `SRC_SYS` 为 v64 后执行 `--install`（A/B 布局不变：`NVMTLDriver.bundle` 仍软链 `NVMTL-Native.bundle`）。收益：v63 内存治理、v62 同步的 AIR 切片/缓存 SHA-256 热路径、v64 Metal 3.2 `MTLResidencySet` + `MTLIOCommandQueue`。
- **AV1 硬解插件升级到 D-1**：`PhxAV1VideoDecoder.bundle` 从 md5 `86141b84…` 换为上游 `4e3c23e4…`（AVX2/SSE2 非临时流式平面拷贝，4K AV1 硬解约 +7.3%），部署到 `PhxGPU/VideoPlugIns/`，`/Library/Video/Plug-Ins/` 软链保持有效。
- 备份：`/Users/Shared/gpu/backup/upgrade-v64-av1d-20261229-143752/`（含旧 v62 bundle、旧切换脚本、旧 AV1 解码 bundle、`md5.before`）。
- 实测：`mtlsmoke` → `SMOKE PASS`（`AMD Radeon 780M (PhxNativeMetal)`）；`av1vt` 默认 720p → `frames=60/60`、`vt-decoded=60 decErr=0`；`vtprobe` h264/hevc/av1=true；`phx_av1 selftest` 1080p/4K 8&10bit 全通（PSNR 57.5–62.6 dB）。
- **重启验收（2026-12-29 14:40 开机）**：`phxboot` 14:42:11 `done`、`PhxAMDFB armed for the next boot`、面板 frames 3852；`WindowServer`（PID 200）确认加载 `NVMTL-Native.bundle`（现役 md5 `22a64fe6…`）；**WS RSS 由 v62 约 380 MB 降至 132 MB（-65%），physical footprint 310 MB**，CPU 约 21% 与 v62 持平；开机后 `DiagnosticReports` 新增 0；`mtlsmoke` SMOKE PASS；`av1vt 1920 1080 30` 30/30 编解 `decErr=0`；`vcnib` RESULT: PASS。回滚：`sudo bash /Users/Shared/gpu/switch_metal_driver.sh --install` 前把 `phx-native-v64` 指向旧备份（或手工恢复备份 bundle），或直接 `--radv`。
