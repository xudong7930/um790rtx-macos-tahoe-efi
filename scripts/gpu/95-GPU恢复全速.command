#!/bin/bash
# 95 - GPU 恢复全速 2800 MHz（性能模式，玩游戏/剪视频时用）
# 注意：用完后建议跑 94 切回安静，否则温度会回到 62-65 度
set -u
P=${PHXCTL:-/Users/Shared/gpu/phxctl/phxctl}
sudo -v || { echo "授权失败"; read -r -p "按回车关闭..."; exit 1; }
echo "--- 设置 SetSoftMaxGfxClk = 2800 MHz ---"
sudo $P smu 0x1B 0xAF0
sleep 1
H=$(sudo $P smu 0x17 0 | sed -n 's/.*out 0x\([0-9a-fA-F]*\).*/\1/p')
T=$(ioreg -rc PhxEC -d1 2>/dev/null | awk -F'= ' '/phx-cpu-temp/{print $2}' | tr -d ' ')
echo
echo "当前 GFX: $((16#${H:-0})) MHz    CPU: ${T:-?} °C"
echo
echo "!! 记住跑完跑一下 94-GPU安静1100 切回去"
read -r -p "按回车关闭..."
