<#
.SYNOPSIS
    为任意"跑在本机的 Web 服务"建立一条 Cloudflare 命名隧道，并注册开机自启。

.DESCRIPTION
    一条命令完成：环境检查 → 建隧道（或复用）→ 生成配置 → 绑 DNS → 注册计划任务 → 自检。
    适用于把 127.0.0.1 上的服务（AI 面板、Jupyter、NAS、自建后台）安全地暴露到公网：
    不开放任何入站端口，隧道由本机主动外连。

    前置条件（必须满足）：
      1. 已把域名接入 Cloudflare，且状态为 Active
      2. 已完成 cloudflared tunnel login，本机存在 %USERPROFILE%\.cloudflared\cert.pem
      3. 本机服务已在运行（脚本会检查端口）

.PARAMETER Hostname
    要绑定的域名，例如 dsh.example.com。第一段会作为默认隧道名。

.PARAMETER LocalPort
    本地服务端口，默认 8790。

.PARAMETER Http2
    强制走 HTTP/2（TCP 443）。公司/校园网络屏蔽 UDP 7844 时必加。

.PARAMETER TunnelName
    隧道名，默认取域名的第一段（dsh.example.com → dsh）。

.PARAMETER CloudflaredPath
    cloudflared.exe 路径，默认 C:\ProgramData\cf-tunnel\cloudflared.exe；不存在时自动下载。

.PARAMETER DryRun
    只做检查并打印将执行的动作，不产生任何改动。

.EXAMPLE
    .\setup-tunnel.ps1 -Hostname dsh.example.com -LocalPort 8790

.EXAMPLE
    # 先看计划
    .\setup-tunnel.ps1 -Hostname dsh.example.com -DryRun

.EXAMPLE
    # 公司网络屏蔽 UDP 时
    .\setup-tunnel.ps1 -Hostname dsh.example.com -Http2

.NOTES
    需要管理员权限（注册计划任务）。脚本会自动申请提权。
    凭证文件 cert.pem 等同于账号级的隧道管理权，请勿提交到代码仓库或通过聊天工具传输。
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Hostname,

    [int]$LocalPort = 8790,

    [switch]$Http2,

    [string]$TunnelName,

    [string]$CloudflaredPath = 'C:\ProgramData\cf-tunnel\cloudflared.exe',

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$BaseDir  = Split-Path -Parent $CloudflaredPath
$CertPath = Join-Path $env:USERPROFILE '.cloudflared\cert.pem'

function Step($m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "    [OK] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "    [!!] $m" -ForegroundColor Yellow }
function Fail($m) { Write-Host "    [XX] $m" -ForegroundColor Red }

# ── 0. 管理员检查 / 自动提权 ────────────────────────────────
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $DryRun) {
    Warn '需要管理员权限（注册开机自启），正在申请提权...'
    $args = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Hostname `"$Hostname`" -LocalPort $LocalPort"
    if ($Http2)              { $args += ' -Http2' }
    if ($TunnelName)         { $args += " -TunnelName `"$TunnelName`"" }
    if ($CloudflaredPath)    { $args += " -CloudflaredPath `"$CloudflaredPath`"" }
    try {
        Start-Process powershell -ArgumentList $args -Verb RunAs -Wait
        exit 0
    } catch {
        Fail '提权被取消。请右键「以管理员身份运行」后重试。'
        exit 1
    }
}

Write-Host "`n===== Cloudflare 命名隧道一键接入 =====" -ForegroundColor White
Write-Host "域名: $Hostname   本地端口: $LocalPort"

# ── 1. 参数校验 ───────────────────────────────────────────
Step '检查参数'
if ($Hostname -notmatch '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$') {
    Fail "域名格式不合法: $Hostname"
    exit 1
}
if (-not $TunnelName) { $TunnelName = ($Hostname -split '\.')[0] }
Ok "域名合法；隧道名: $TunnelName"

# ── 2. 本地服务是否在跑 ────────────────────────────────────
Step "检查本地服务 127.0.0.1:$LocalPort"
$portOk = $false
try {
    $tcp = New-Object Net.Sockets.TcpClient
    $tcp.Connect('127.0.0.1', $LocalPort)
    $portOk = $tcp.Connected
    $tcp.Close()
} catch { $portOk = $false }
if (-not $portOk) {
    Fail "127.0.0.1:$LocalPort 连不上。请先启动本地服务。"
    exit 1
}
Ok "端口可访问"

# ── 3. cloudflared ────────────────────────────────────────
Step '检查 cloudflared'
if (Test-Path $CloudflaredPath) {
    $ver = (& $CloudflaredPath --version 2>&1 | Select-Object -First 1)
    Ok "已存在: $ver"
} elseif ($DryRun) {
    Warn "未安装，正式运行时会下载到 $CloudflaredPath"
} else {
    Warn '未找到，正在下载（约 40 MB）...'
    New-Item -ItemType Directory -Path $BaseDir -Force | Out-Null
    $url = 'https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe'
    try {
        Invoke-WebRequest -Uri $url -OutFile $CloudflaredPath -UseBasicParsing -TimeoutSec 300
        Ok "下载完成"
    } catch {
        Fail "下载失败: $($_.Exception.Message)"
        Warn '可手动下载后放到上面的路径。'
        exit 1
    }
}

# ── 4. 账号凭证 ───────────────────────────────────────────
Step '检查 Cloudflare 账号凭证'
if (-not (Test-Path $CertPath)) {
    Fail "缺少 $CertPath"
    Warn '先在该机器上执行一次：cloudflared tunnel login（会弹浏览器授权）。'
    exit 1
}
Ok "凭证就绪"

# ── 5. 建隧道 / 复用 ──────────────────────────────────────
Step "准备隧道 '$TunnelName'"
$tunnels = @()
try {
    $json = & $CloudflaredPath tunnel list --output json 2>$null
    if ($json) { $tunnels = $json | ConvertFrom-Json }
} catch { }

$existing = $tunnels | Where-Object { $_.name -eq $TunnelName } | Select-Object -First 1
if ($existing) {
    $TunnelId = $existing.id
    Ok "复用已存在的隧道: $TunnelId"
} elseif ($DryRun) {
    Warn "将创建新隧道 '$TunnelName'"
    $TunnelId = '<new-id>'
} else {
    $out = & $CloudflaredPath tunnel create $TunnelName 2>&1
    $m = [regex]::Match(($out -join "`n"), '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})')
    if (-not $m.Success) {
        Fail "创建隧道失败:`n$($out -join "`n")"
        exit 1
    }
    $TunnelId = $m.Groups[1].Value
    Ok "隧道已创建: $TunnelId"
}

# ── 6. 配置与凭证（统一放到 BaseDir，避免 SYSTEM 读不到用户目录）──
Step '生成隧道配置'
$CredSrc = Join-Path $env:USERPROFILE ".cloudflared\$TunnelId.json"
$CredDst = Join-Path $BaseDir "$TunnelId.json"
$CfgPath = Join-Path $BaseDir "config-$TunnelName.yml"

if ($DryRun) {
    Warn "将写入配置: $CfgPath"
} else {
    New-Item -ItemType Directory -Path $BaseDir -Force | Out-Null
    if (Test-Path $CredSrc) { Copy-Item $CredSrc $CredDst -Force }
    @"
tunnel: $TunnelId
credentials-file: $CredDst

ingress:
  - hostname: $Hostname
    service: http://127.0.0.1:$LocalPort
    originRequest:
      connectTimeout: 30s
      httpHostHeader: $Hostname
  - service: http_status:404
"@ | Set-Content -Path $CfgPath -Encoding utf8
    Ok "配置已写入"
}

# ── 7. 绑定 DNS ───────────────────────────────────────────
Step "绑定 DNS: $Hostname"
if ($DryRun) {
    Warn '将执行 cloudflared tunnel route dns'
} else {
    $route = & $CloudflaredPath tunnel route dns $TunnelName $Hostname 2>&1
    if ($route -match 'Added CNAME|already exists') {
        Ok "DNS 已就绪"
    } else {
        Warn "输出: $($route -join ' ')"
        Warn '若提示记录已存在，可忽略。'
    }
}

# ── 8. 开机自启（计划任务）─────────────────────────────────
Step '注册开机自启（计划任务）'
$taskName = "CF Tunnel $TunnelName"
$protoArg = ''
if ($Http2) { $protoArg = ' --protocol http2' }
$argument = "--config `"$CfgPath`" tunnel run$protoArg"

if ($DryRun) {
    Warn "将注册任务 '$taskName'"
    Warn "命令: `"$CloudflaredPath`" $argument"
} else {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    $action    = New-ScheduledTaskAction     -Execute $CloudflaredPath -Argument $argument
    $trigger   = New-ScheduledTaskTrigger    -AtStartup
    $settings  = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
                    -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                    -ExecutionTimeLimit ([TimeSpan]::Zero)
    $principal = New-ScheduledTaskPrincipal  -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal `
        -Description "Cloudflare 隧道: $Hostname -> 127.0.0.1:$LocalPort" -Force | Out-Null
    Ok "任务已注册: $taskName"

    Start-ScheduledTask -TaskName $taskName
    Start-Sleep -Seconds 10
    Ok "任务状态: $((Get-ScheduledTask -TaskName $taskName).State)"
}

# ── 9. 自检 ──────────────────────────────────────────────
if (-not $DryRun) {
    Step '自检'
    Start-Sleep -Seconds 3

    $ha = $null
    try {
        $metrics = curl.exe -s --noproxy '*' --max-time 8 http://127.0.0.1:20242/metrics 2>$null
        $line = $metrics | Select-String 'cloudflared_tunnel_ha_connections'
        if ($line) { $ha = ($line -split '\s+')[-1] }
    } catch { }
    if ($ha) { Ok "隧道连接数: $ha（4 为健康）" } else { Warn '未读到隧道指标；可能在 20243–20245 端口，可忽略' }

    $code = curl.exe -s -o NUL -w "%{http_code}" --noproxy '*' --max-time 20 "https://$Hostname/" 2>$null
    if ($code -and $code -ne '000') {
        Ok "公网访问正常（HTTP $code）"
    } else {
        Warn '公网暂未通。常见原因：'
        Warn '  1) DNS 尚未生效（等 2–5 分钟）'
        Warn '  2) 国内网络对部分 Cloudflare 边缘 IP 有干扰（刷新重试）'
        Warn '  3) 本机网络屏蔽 UDP，可加 -Http2 重跑'
    }

    Step '完成'
    Write-Host ""
    Write-Host "  访问地址: https://$Hostname/" -ForegroundColor Green
    Write-Host "  建议先带令牌访问一次: https://$Hostname/?token=<你的服务令牌>" -ForegroundColor Green
    Write-Host ""
    Write-Host "  维护命令：" -ForegroundColor Gray
    Write-Host "    重启隧道:  schtasks /End /TN `"$taskName`" ; schtasks /Run /TN `"$taskName`"" -ForegroundColor Gray
    Write-Host "    查看日志:  `"$CloudflaredPath`" --config `"$CfgPath`" tunnel run" -ForegroundColor Gray
    Write-Host "    停用清理:  Unregister-ScheduledTask -TaskName `"$taskName`" -Confirm:`$false" -ForegroundColor Gray
    Write-Host "                `"$CloudflaredPath`" tunnel delete $TunnelName" -ForegroundColor Gray
} else {
    Write-Host "`n[DryRun] 以上为计划，未做任何改动。" -ForegroundColor Yellow
}
