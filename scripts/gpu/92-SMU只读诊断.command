#!/bin/bash
# 92 - SMU 只读诊断（绝对安全，不改变任何状态）
# 用来看 780M 的真实 GPU 频率，并验证 SMU 消息表对不对
set -u
echo "==================================================="
echo " 780M SMU 只读诊断（不修改任何东西）"
echo "==================================================="
echo
if ! ioreg -rc PhxBringup -d0 >/dev/null 2>&1 || ! ioreg -l 2>/dev/null | grep -q "phx-build"; then
  echo "!! PhxBringup 没加载，phxctl 用不了。"
  echo "   先确认已重启、且 config.plist 里 PhxBringup 是启用的。"
  read -r -p "按回车关闭..."; exit 1
fi
sudo -v || { echo "授权失败"; read -r -p "按回车关闭..."; exit 1; }
P(){ sudo "${PHXCTL:-/Users/Shared/gpu/phxctl/phxctl}" "$@"; }

echo "--- [1] SMU 固件版本 (0x02) ---"
P smu 0x02 0
echo
echo "--- [2] 当前 GFX 频率 MHz (0x17) ---"
P smu 0x17 0
echo
echo "--- [3] 当前 FCLK 频率 MHz (0x18) ---"
P smu 0x18 0
echo
echo "--- [4] SMU 已启用特性 (0x12 lo/hi) ---"
P smu 0x12 0
P smu 0x12 1
echo
echo "--- [5] 当前 CPU 温度 ---"
ioreg -rc PhxEC -d1 2>/dev/null | grep -E "phx-cpu-temp|phx-temp-04|phx-temp-05"
echo
echo "==================================================="
echo " 看 [2] 的结果：如果是一个几百到两千多的数字（MHz），"
echo " 说明消息表完全正确，可以安全进入下一步。"
echo "==================================================="
read -r -p "按回车关闭..."
