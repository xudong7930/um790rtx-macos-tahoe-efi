# 780M 限频与温度监控 —— 解决"风扇常转 / 机器发烫"

> 实测环境：macOS 26.7.3 (25G342) · Ryzen 9 7940HS · Radeon 780M (1002:15bf, gfx1103) · 2026-12-26
> 适用前提：已安装 [nullarc](https://github.com/luuumi-dev/nullarc) 的 `PhxBringup` + `PhxAccel`（780M Metal 加速已跑起来）

---

## 1. 一句话结论

**780M 在 macOS 下空闲时也跑满 2800 MHz（最大 boost 频率），这是空闲 62–65 °C、风扇常转的唯一根因。**

用 SMU 消息 `SetSoftMaxGfxClk (0x1B)` 把上限压到 **1100 MHz**，温度直接落到 **42 °C**，桌面/窗口全部流畅，风扇安静。

| 指标 | 修改前 | 修改后 |
|---|---|---|
| GFX 频率 | 2800 MHz | 1100 MHz |
| CPU 温度（空闲） | 62–65 °C | **42 °C** |
| 对比 Windows | — | Windows 同机空闲 38 °C |

---

## 2. 先看三个曾经踩过的坑（很重要，能省好几天）

### 坑① `kr 0xe00002c1` 不是"SMU 没响应"，是"没权限"

`phxctl smuinfo` 早期全部返回 `kr 0xe00002c1`，一度被判定为"SMU 邮箱全死、固件没加载、需要自己移植 SMU 驱动"。

实际上 `0xe00002c1` = **`kIOReturnNotPrivileged`**。`PhxBringup.cpp` 的 `doDbgSmu` 第一行就是：

```cpp
if (!privileged) return kIOReturnNotPrivileged;
```

凡是普通用户跑，一律被拒。**必须先提权**（`sudo` 或 `osascript ... with administrator privileges`）。提权后：

```
smu 0x02 (GetPmfwVersion)     -> OK, out 0x004c4900
smu 0x03 (GetDriverIfVersion) -> OK, out 0x00000008
smu 0x01 TestMessage 0x1234   -> OK, out 0x00001235
```

SMU 一直是通的，固件早就在跑。

> ⚠️ 用 `osascript` 提权时**别漏 `with administrator privileges`**，否则静默以普通用户（uid 501）执行，又会看到 `0xe00002c1`。

### 坑② "空闲温度与负载无关" 是错的

早期做过三组对照（降分辨率、压 CPU 峰值、改 EPP），温度都稳定 62 °C，于是误判"62 °C 是恒定基线，GPU 不是热源"。

**真正的对照实验是关掉 GPU：**

| 状态 | CPU 温度 | WindowServer CPU |
|---|---|---|
| GPU 加速开启 | 62–65 °C | 9–23% |
| GPU 关闭（`PhxBringup` Enabled=false，走固件帧缓冲） | **46 °C** | **206%（卡）** |

差 17 度 —— GPU 就是热源，无可争议。

### 坑③ `AllowGfxOff` 发得通，但没用

```
smu msg 0x19 arg 0 -> kr 0x00000000 resp 0x01 (OK) out 0x00000000
```

返回 OK，采样 60 秒频率纹丝不动（稳定 2800 MHz）。

原因：`AllowGfxOff` 只是告知 PMFW"允许"GPU 进 GFXOFF，真正执行进入的是 RLC/IMU 固件内部动作，外部 SMU 消息无法触发。**这条路不用再试。**

---

## 3. 原理

AMD APU 的 GPU 频率由 SMU（System Management Unit）管理。Linux `amdgpu` 驱动会通过 SMU 消息设置 soft/hard 频率上下限来实现 DPM 调频；nullarc 的 macOS 驱动目前**没有做这一步**，于是 SMU 保持固件默认 —— GFXCLK 顶在 soft max = hard max = 2800 MHz。

`SetSoftMaxGfxClk` 是**硬限制**：PMFW 必须遵守，生效是即时的（1 秒内），且**不需要重载驱动**。

---

## 4. 操作步骤

### 4.1 先确认 SMU 通、读得到当前频率

双击 `scripts/gpu/92-SMU只读诊断.command`，重点看第 `[2]` 项：

```
--- [2] 当前 GFX 频率 MHz (0x17) ---
smu msg 0x17 arg 0x00000000 -> kr 0x00000000 resp 0x01 (OK) out 0x00000af0
```

`0xAF0 = 2800` → 确认是满频。若返回 `kr 0xe00002c1`，说明没提权或 `PhxBringup` 没加载。

### 4.2 限频

双击 `scripts/gpu/94-GPU安静1100.command`（会弹管理员密码）：

```
smu msg 0x1b arg 0x0000044c -> kr 0x00000000 resp 0x01 (OK) out 0x0000044c
```

`0x44C = 1100 MHz`。**20–30 秒后温度落到 42 °C 左右**，风扇降档。

### 4.3 恢复全速

双击 `scripts/gpu/95-GPU恢复全速.command`（`0x1B` 参数传 `0xAF0 = 2800`）。玩游戏 / 剪视频时用，用完记得切回来。

### 4.4 开机自动生效（关键）

手动发消息只到下次重启。**持久化靠给 `phxboot.sh` 打补丁**，在 GPU bring-up 全部完成、`WindowServer` 确认在跑之后，补一行限频：

```bash
# 补丁文件：scripts/gpu/phxboot-quiet-gpu.patch
sudo cp /Users/Shared/gpu/phxboot.sh /Users/Shared/gpu/phxboot.sh.bak.$(date +%Y%m%d-%H%M%S)
sudo patch -p0 /Users/Shared/gpu/phxboot.sh < scripts/gpu/phxboot-quiet-gpu.patch
bash -n /Users/Shared/gpu/phxboot.sh      # 语法检查，必须过
```

补丁实际插入的内容（在 `rm -f "$MARK"; sync` 之前）：

```bash
# 780M 空闲时跑满 2800MHz，把 CPU 顶到 62-65 度、风扇常转；限到 1100MHz 后实测 42 度
if ioreg -l 2>/dev/null | grep -q '"phx-build"'; then
    $G/phxctl/phxctl smu 0x1B 0x44C >/dev/null 2>&1
    echo "GFX soft-max set to 1100 MHz"
fi
```

`phxboot.sh` 由 LaunchDaemon `local.phxboot` 以 root 运行，权限天然满足；日志写在 `/var/log/phxboot.log`，重启后 `grep "soft-max" /var/log/phxboot.log` 可确认执行。

---

## 5. SMU 消息表（源码确认，不是猜的）

来自 nullarc `src/phxbringup/PhxNativeABI.h` 第 128–143 行，与 Linux `smu_v13_0_1_ppsmc.h` 基本一致：

| 编号 | 名称 | 说明 |
|---|---|---|
| 0x01 | TestMessage | 回显 +1，用来验通路 |
| 0x02 | GetPmfwVersion | 本机返回 `0x004c4900` |
| 0x03 | GetDriverIfVersion | 本机返回 `0x00000008` |
| 0x12 | GetEnabledSmuFeatures | lo `0xf3fbf7ff` / hi `0x07a5f3f3` |
| 0x19 | AllowGfxOff | 允许 GFXOFF（**实测无效**） |
| 0x1A | DisallowGfxOff | 撤销 |
| 0x16 | EnableGfxImu | APU GFX bring-up（v13_0_4 专有，v13_0_1 里是 SPARE） |
| 0x13 | SetHardMinSocclkByFreq | |
| 0x17 | GetGfxclkFrequency | 读 GFX 频率（MHz） |
| 0x18 | GetFclkFrequency | 读 FCLK（MHz） |
| **0x1B** | **SetSoftMaxGfxClk** | **限 GFX 最高频，参数单位 MHz** |
| 0x1C | SetHardMinGfxClk | |
| 0x1D | SetSoftMaxSocclkByFreq | |
| 0x1E | SetSoftMaxFclkByFreq | |
| 0x23 | SetHardMinFclkByFreq | |

> 白名单在 `PhxBringup.cpp` 的 `doDbgSmu` switch 里，以上均已放行；白名单外的消息返回 `kIOReturnNotPermitted (0xe00002c2)`。

---

## 6. 温度监控：PhxEC kext

macOS 用户态没有端口 I/O，读 EC 必须写 kext。这台机器 EC 端口 `0x66(SC)/0x62(DATA)`。

### 6.1 EC 地址映射（三态对照实测）

| 字节 | 空闲 | 16 线程满载 | 冷却 | 判定 |
|---|---|---|---|---|
| 0x03 | 08 | 08 | 08 | 静态 canary，验证读机制 |
| 0x04 | 50 | 55 | 50 | 供电/板载温度 |
| 0x05 | 48 | 52 | 50 | 供电/板载温度 |
| 0x08 | 0 | 0 | 0 | **废槽**（Windows 侧是 38/91，macOS 无人写） |
| **0x09** | 64 | **78** | 60 | **macOS 下真实 CPU 温度** |
| 0x13–0x27 | 全程不变 | | | 风扇曲线静态表 |

### 6.2 风扇曲线（从 EC 读出）

```
温度(°C) : 16  18  21  28  32  33  51
占空比(%) : 45  54  66  76  88  93 100
```

**51 °C 就是 100% 占空比** —— 这就是为什么改之前 62 °C 时风扇必然满转；现在 42 °C 落在最低档 45%。

### 6.3 kext 信息

- Bundle ID `com.phx.PhxEC`，类名 `PhxEC`，`IOProviderClass = IOResources`
- 只读设计：绝不写 EC、每次采样前确认 `IBF=0 && OBF=0`、每次只读 1 字节、开机 10 秒后启动
- 暴露属性：`phx-cpu-temp`(0x09) / `phx-temp-04` / `phx-temp-05` / `phx-temp-08` / `phx-ec-block` 等
- 读法：`ioreg -rc PhxEC -d1`
- 源码：`scripts/phxec/`（`PhxEC.cpp` / `Info.plist` / `build.sh`）

编译（需 Command Line Tools，不需要 Xcode）：

```bash
cd scripts/phxec
./build.sh          # 产物 build/PhxEC.kext
sudo chown -R root:wheel build/PhxEC.kext
```

安装（macOS 26 三方 kext 不能 kmutil 运行时加载，必须走 OpenCore 注入）：

```bash
sudo diskutil mount disk0s1
sudo cp -R build/PhxEC.kext /Volumes/EFI/EFI/OC/Kexts/
# 再在 config.plist → Kernel → Add 增加一条（BundlePath PhxEC.kext, ExecutablePath Contents/MacOS/PhxEC,
#   PlistPath Contents/Info.plist, Enabled=true）
plutil -lint /Volumes/EFI/EFI/OC/config.plist
```

---

## 7. 实测数据

限频过程（每 4 秒采样，全程不动鼠标键盘）：

| 时刻 | GFX | FCLK | CPU 温度 |
|---|---|---|---|
| 发送前 | 2670 MHz | 1400 MHz | 64 °C |
| +4 s | 1100 MHz | 1400 MHz | 60 °C |
| +12 s | 1100 MHz | 1400 MHz | 52 °C |
| +20 s | 1100 MHz | 1400 MHz | 45 °C |
| +28 s | 1100 MHz | 1400 MHz | 43 °C |
| +36 s | 1100 MHz | 1400 MHz | **42 °C** |

体感：桌面滑动流畅、窗口拖动流畅、风扇无明显声音。

---

## 8. 限制与风险

**能做到的：**
- 空闲温度 42 °C，风扇最低档
- 桌面 / 窗口 / 网页浏览完全流畅（1100 MHz 对 4K 桌面绰绰有余）

**做不到的：**
- **不会进 GFXOFF**：`AllowGfxOff` 无效，真正掉电需要 RLC/IMU 固件配合，外部消息触发不了
- **播放视频时仍会发热**：VCN 视频硬解未初始化（nullarc 已知问题 B-10），H.264/HEVC/VP9/AV1 全走 CPU 软解
- **风扇转速读不到**：这台机器不向 OS 暴露（Windows 侧 HWMonitor 也没有 Fans 项），没有数据源
- **最低档 45% 占空比的底噪去不掉**：只能改 EC 的 `0x13–0x27` 曲线表，需要 EC 写命令 `0x81`，与 `AppleACPIEC` 争用可能卡死，写错可能导致风扇不转 → 被动散热 → 热保护关机。**未执行，谨慎评估后再动**

**其他注意：**
- 限频值非持久化到 NVRAM，重启后由 `phxboot.sh` 补丁重新下发；若 `PhxBringup` 未加载（GPU 关闭状态），补丁里的 `ioreg -l | grep '"phx-build"'` 判断会自动跳过
- 若想换档位，`0x1B` 参数就是 MHz 的十六进制：`800=0x320`、`1100=0x44C`、`1600=0x640`、`2800=0xAF0`

---

## 9. 排障

| 现象 | 原因 | 处理 |
|---|---|---|
| `kr 0xe00002c1` | 没提权 | 用 `sudo` 或脚本里的 `sudo -v` |
| `kr 0xe00002c2` | 消息不在白名单 | 只能发白名单内的编号 |
| 发完频率不变 | 参数不是 MHz 或被 hard limit 覆盖 | 读回 `0x17` 确认；必要时先 `0x1C SetHardMinGfxClk` 到低值 |
| 频率变了但温度不降 | 采样太快 / 有其他负载 | 静止 30 秒再测，看 `phx-cpu-temp` |
| 重启后回到 2800 | `phxboot.sh` 补丁没生效 | `grep "soft-max" /var/log/phxboot.log` |
| 画面卡顿 | 限得太低（如 500 以下） | 双击 `95-GPU恢复全速` 或改 1100 |
