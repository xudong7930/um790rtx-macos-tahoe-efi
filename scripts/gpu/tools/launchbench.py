#!/usr/bin/env python3
# launchbench.py — 测量 GUI App 从 open 到进程出现的耗时（3 次取中位数）
# 用法: python3 launchbench.py Calculator Calculator
import subprocess, sys, time
app = sys.argv[1]
proc = sys.argv[2]

def running():
    return subprocess.run(['pgrep', '-x', proc], capture_output=True).returncode == 0

def quit_app():
    subprocess.run(['osascript', '-e', f'tell application "{app}" to quit'], capture_output=True)
    for _ in range(50):
        if not running():
            break
        time.sleep(0.1)

if running():
    quit_app()
    time.sleep(1)
res = []
for _ in range(3):
    t0 = time.perf_counter()
    subprocess.run(['open', '-g', '-a', app], check=False)
    while not running():
        time.sleep(0.002)
    res.append((time.perf_counter() - t0) * 1000)
    time.sleep(1.2)
    quit_app()
    time.sleep(1.0)
print(f"{app}: " + " ".join(f"{x:.0f}ms" for x in res) + f"  median={sorted(res)[1]:.0f}ms")