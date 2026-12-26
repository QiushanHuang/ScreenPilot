$ErrorActionPreference = 'Continue'

# Match the app without opening settings.ini or changing the Windows UI culture.
$mode = 'system'
$preference = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'ScreenPilotBridge\language.txt'
try {
  if ([IO.File]::Exists($preference) -and ([IO.FileInfo]$preference).Length -le 64) {
    $mode = [IO.File]::ReadAllText($preference).Trim()
  }
} catch { $mode = 'system' }
$chinese = ($mode -ceq 'zh-Hans') -or (($mode -cne 'en') -and ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'zh'))
function Get-ScreenPilotText([string]$ChineseText, [string]$EnglishText) {
  if ($chinese) { return $ChineseText }
  return $EnglishText
}
function Add-ScreenPilotLine([string]$ChineseText, [string]$EnglishText) {
  $lines.Add((Get-ScreenPilotText $ChineseText $EnglishText))
}

$out = Join-Path ([Environment]::GetFolderPath('Desktop')) ('ScreenPilot-Network-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
$lines = New-Object System.Collections.Generic.List[string]
Add-ScreenPilotLine '屏幕管家网络诊断。只读检查，不修改网络设置。' 'ScreenPilot network diagnostics. Read-only checks, no network settings changed.'
$lines.Add((Get-Date).ToString('o'))
Add-ScreenPilotLine '=== IP、DNS 和网关 ===' '=== IP, DNS and gateway ==='
$lines.Add((Get-NetIPConfiguration | Format-List InterfaceAlias,IPv4Address,IPv4DefaultGateway,DNSServer | Out-String))
Add-ScreenPilotLine '=== 默认 IPv4 路由 ===' '=== Default IPv4 routes ==='
$lines.Add((Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Format-Table InterfaceAlias,NextHop,RouteMetric | Out-String))
Add-ScreenPilotLine '=== 代理配置状态（隐藏具体配置） ===' '=== Proxy status (values omitted) ==='
$p = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Add-ScreenPilotLine ("代理启用=$($p.ProxyEnable)，PAC 已配置=$([bool]$p.AutoConfigURL)") ("Proxy enabled=$($p.ProxyEnable), PAC configured=$([bool]$p.AutoConfigURL)")
if ($p.ProxyEnable -eq 1 -and $p.ProxyServer) {
  $parts = ([string]$p.ProxyServer) -split ';'
  foreach ($part in $parts) {
    $address = $part -replace '^[a-zA-Z]+=', ''
    if ($address -match '^(127\.0\.0\.1|localhost):(\d+)$') {
      $tcp = New-Object Net.Sockets.TcpClient
      $wait = $null
      try {
        $job = $tcp.BeginConnect($matches[1], [int]$matches[2], $null, $null)
        $wait = $job.AsyncWaitHandle
        $connected = $wait.WaitOne(2000)
        if ($connected) { $tcp.EndConnect($job) }
        $reachable = $connected -and $tcp.Connected
        Add-ScreenPilotLine "本机代理 $address 可达=$reachable" "Local proxy $address reachable=$reachable"
      } catch {
        Add-ScreenPilotLine "本机代理 $address 不可达" "Local proxy $address unreachable"
      } finally {
        $tcp.Close()
        if ($null -ne $wait) { $wait.Close() }
      }
    }
  }
}
Add-ScreenPilotLine '=== DNS 解析 www.microsoft.com ===' '=== DNS lookup for www.microsoft.com ==='
try {
  $lines.Add((Resolve-DnsName www.microsoft.com -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Select-Object Name,IPAddress | Out-String))
} catch {
  Add-ScreenPilotLine 'DNS 解析失败' 'DNS lookup failed'
  $lines.Add($_.Exception.Message)
}
Add-ScreenPilotLine '=== HTTPS 直连，不使用代理 ===' '=== Direct HTTPS without proxy ==='
if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
  $lines.Add((& curl.exe --noproxy '*' --head --connect-timeout 4 --max-time 8 https://www.microsoft.com 2>&1 | Out-String))
} else {
  Add-ScreenPilotLine '未找到 curl.exe，已跳过此项。' 'curl.exe unavailable, test skipped.'
}
Add-ScreenPilotLine '=== 屏幕管家进程 ===' '=== ScreenPilot processes ==='
$lines.Add((Get-Process ScreenPilotBridge -ErrorAction SilentlyContinue | Select-Object Id,CPU,WorkingSet64 | Out-String))
try {
  $lines | Set-Content -LiteralPath $out -Encoding UTF8 -ErrorAction Stop
  Write-Host (Get-ScreenPilotText '报告已保存。分享前请检查网络地址。' 'Report saved. Check network addresses before sharing.')
  Write-Host $out
  Start-Process notepad.exe -ArgumentList ('"' + $out + '"') -ErrorAction Stop
} catch {
  Write-Host (Get-ScreenPilotText '无法保存或打开报告，请检查桌面目录。' 'Could not save or open the report. Check your desktop folder.')
  exit 1
}
