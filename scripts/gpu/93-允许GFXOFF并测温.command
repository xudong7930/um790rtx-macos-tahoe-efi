#!/bin/bash
# 93 - 允许 GPU 空闲掉电 (AllowGfxOff) + 频率/温度观察
# 前提：先跑过 92，确认 GetGfxclkFrequency 返回合理频率
set -u
P=${PHXCTL:-/Users/Shared/gpu/phxctl/phxctl}

getfreq(){
  local h
  h=$(sudo $P smu 0x17 0 2>/dev/null | sed -n 's/.*out 0x\([0-9a-fA-F]*\).*/\1/p')
  if [ -z "$h" ]; then echo "?"; else echo $((16#$h)); fi
}
gett(){
  ioreg -rc PhxEC -d1 2>/dev/null | awk -F'= ' '/phx-cpu-temp/{print $2}' | tr -d ' '
}

echo "==================================================="
echo " 允许 GPU 空闲掉电 (AllowGfxOff) + 观察"
echo "==================================================="
echo
sudo -v || { echo "授权失败"; read -r -p "按回车关闭..."; exit 1; }
echo

echo "前置状态：GFX=$(getfreq) MHz   CPU=$(gett) C"
echo
echo "--- 发送 AllowGfxOff (0x19, arg 0) ---"
sudo $P smu 0x19 0
echo
echo "--- 采样 90 秒（每 6 秒），这期间别碰鼠标键盘 ---"
for i in $(seq 1 15); do
  printf "  %2d   CPU=%3s C    GFX=%5s MHz\n" "$i" "$(gett)" "$(getfreq)"
  sleep 6
done
echo
echo "==================================================="
echo " GFX 掉到 800 左右或显示 ? -> 已进 GFXOFF，成功"
echo " GFX 仍 2800              -> GFXOFF 没进，改走限频方案"
echo
echo " 恢复默认（不允许 GFXOFF）："
echo "   sudo $P smu 0x1A 0"
echo "==================================================="
read -r -p "按回车关闭..."
