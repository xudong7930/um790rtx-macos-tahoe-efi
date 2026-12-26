#!/bin/bash
# 94 - GPU 限频 1100 MHz（安静模式，推荐日常用）
# 实测：空闲 2800MHz/64°C -> 1100MHz/42°C
set -u
P=${PHXCTL:-/Users/Shared/gpu/phxctl/phxctl}
sudo -v || { echo "授权失败"; read -r -p "按回车关闭..."; exit 1; }
echo "--- 设置 SetSoftMaxGfxClk = 1100 MHz ---"
sudo $P smu 0x1B 0x44C
sleep 1
H=$(sudo $P smu 0x17 0 | sed -n 's/.*out 0x\([0-9a-fA-F]*\).*/\1/p')
T=$(ioreg -rc PhxEC -d1 2>/dev/null | awk -F'= ' '/phx-cpu-temp/{print $2}' | tr -d ' ')
echo
echo "当前 GFX: $((16#${H:-0})) MHz    CPU: ${T:-?} °C"
echo "（等 20~30 秒温度会落到 42 左右，风扇降档）"
read -r -p "按回车关闭..."
