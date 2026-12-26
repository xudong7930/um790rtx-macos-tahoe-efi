#Requires -Version 5.1
# ============================================================
#  UM790 黑苹果 EFI 配置一键恢复（Windows 侧）
#  用途：改 DisableIoMapper 崩溃后，在 Windows 里恢复 EFI 配置
#  用法：右键「恢复EFI配置.bat」→ 以管理员身份运行
# ============================================================

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

Write-Host "=============================================="
Write-Host "  UM790 黑苹果 EFI 配置一键恢复"
Write-Host "=============================================="
Write-Host ""

# ---- 管理员检查 ----
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($id)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[X] 需要管理员权限" -ForegroundColor Red
    Write-Host "    请右键『恢复EFI配置.bat』→ 以管理员身份运行" -ForegroundColor Yellow
    Read-Host "按回车退出"
    exit 1
}

# ---- 扫描所有 ESP 分区 ----
$espGuid = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'   # EFI System Partition
$esps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espGuid })
Write-Host "扫描到 $($esps.Count) 个 EFI 系统分区" -ForegroundColor Cyan

$targetLetter = $null

foreach ($part in $esps) {
    $vol = @($part.AccessPaths | Where-Object { $_ -like '\\?\Volume*' }) | Select-Object -First 1
    if (-not $vol) { continue }

    # 清理可能残留的 Z: 挂载
    mountvol Z: /d 2>$null | Out-Null
    Start-Sleep -Milliseconds 200
    mountvol Z: $vol 2>$null | Out-Null
    Start-Sleep -Milliseconds 400

    if (Test-Path 'Z:\EFI\OC\config.plist') {
        Write-Host "  [命中] 磁盘 $($part.DiskNumber) 分区 $($part.PartitionNumber) = macOS EFI" -ForegroundColor Green
        $targetLetter = 'Z:'
        break
    }
    else {
        Write-Host "  [跳过] 磁盘 $($part.DiskNumber) 分区 $($part.PartitionNumber) 不是 macOS EFI" -ForegroundColor DarkGray
        mountvol Z: /d 2>$null | Out-Null
    }
}

if (-not $targetLetter) {
    Write-Host ""
    Write-Host "[X] 没找到含 EFI\OC\config.plist 的分区" -ForegroundColor Red
    Write-Host "    请打开同目录『手动恢复说明.txt』按步骤手动处理"
    Read-Host "按回车退出"
    exit 1
}

# ---- 找备份文件 ----
$baks = @(Get-ChildItem 'Z:\EFI\OC\config.plist.bak.vtd-*' -File -ErrorAction SilentlyContinue)
if ($baks.Count -eq 0) {
    Write-Host ""
    Write-Host "[X] EFI 内没有 config.plist.bak.vtd-* 备份文件" -ForegroundColor Red
    Write-Host "    请手动检查 Z:\EFI\OC\ 目录"
    mountvol Z: /d 2>$null | Out-Null
    Read-Host "按回车退出"
    exit 1
}

$bak = $baks | Sort-Object Name -Descending | Select-Object -First 1
Write-Host ""
Write-Host "将使用备份: $($bak.Name)" -ForegroundColor Yellow
Write-Host "  大小: $($bak.Length) 字节"
Write-Host "  时间: $($bak.LastWriteTime)"

# ---- 先把当前坏配置另存 ----
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
Copy-Item 'Z:\EFI\OC\config.plist' "Z:\EFI\OC\config.plist.broken-$stamp" -Force
Write-Host "当前配置已另存: config.plist.broken-$stamp"

# ---- 恢复 ----
Copy-Item $bak.FullName 'Z:\EFI\OC\config.plist' -Force
$new = Get-Item 'Z:\EFI\OC\config.plist'
Write-Host ""
Write-Host "[OK] 恢复完成，新 config.plist 大小: $($new.Length) 字节" -ForegroundColor Green

# ---- 内容校验 ----
$head = @(Get-Content 'Z:\EFI\OC\config.plist' -TotalCount 5 -Encoding UTF8)
$headText = $head -join "`n"
if ($headText -match '<plist' -or $headText -match '<?xml') {
    Write-Host "[OK] 文件头校验通过（plist 格式正常）" -ForegroundColor Green
} else {
    Write-Host "[!] 警告：文件头不像 plist，请人工确认" -ForegroundColor Yellow
}

# ---- 卸载 ----
mountvol Z: /d 2>$null | Out-Null

Write-Host ""
Write-Host "=============================================="
Write-Host "  恢复完成"
Write-Host "  下一步：重启 → OpenCore 菜单选『AppleOS』"
Write-Host "=============================================="
Read-Host "按回车退出"
