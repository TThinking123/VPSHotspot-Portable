<#
.SYNOPSIS
    VPSHotspot-Portable 原创指纹与溯源取证脚本 (by TThinking123)
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\VerifyOrigin.ps1
    powershell -ExecutionPolicy Bypass -File .\VerifyOrigin.ps1 -TargetPath "D:\Downloads\疑似倒卖包"
#>
param(
    [string]$TargetPath = $PSScriptRoot
)

$ErrorActionPreference = 'Stop'
$expectedAuthor = 'TThinking123'
$expectedFingerprint = 'VHP-TThinking123-8B1A3440'
$expectedRepo = 'https://github.com/TThinking123/VPSHotspot-Portable'
$wfpGuidPrefix = '8b1a3440-4bfa-41bf-8d28-'

if (!(Test-Path -LiteralPath $TargetPath)) {
    Write-Host ('目标路径不存在: ' + $TargetPath) -ForegroundColor Red
    exit 1
}

$targetFull = (Resolve-Path -LiteralPath $TargetPath).Path
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host ' VPSHotspot-Portable 溯源验真报告' -ForegroundColor Cyan
Write-Host (' 原作者: ' + $expectedAuthor + ' | 指纹: ' + $expectedFingerprint) -ForegroundColor Cyan
Write-Host (' 检测目标: ' + $targetFull) -ForegroundColor Gray
Write-Host '============================================================' -ForegroundColor Cyan

$allFiles = @(Get-ChildItem -LiteralPath $targetFull -Recurse -File -ErrorAction SilentlyContinue)
$layersHit = 0

# Layer 1: DLL Assembly Metadata & Binary Fingerprint
$dllHits = [Collections.Generic.List[string]]::new()
foreach ($f in ($allFiles | Where-Object { $_.Extension -ieq '.dll' })) {
    $fvi = [Diagnostics.FileVersionInfo]::GetVersionInfo($f.FullName)
    $rawAscii = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($f.FullName))
    $rel = $f.FullName.Substring($targetFull.Length).TrimStart('\')
    if ($fvi.CompanyName -eq $expectedAuthor -or $rawAscii.Contains($expectedFingerprint)) {
        $dllHits.Add("$rel (Company='$($fvi.CompanyName)', Product='$($fvi.ProductName)', FingerprintMatched=$($rawAscii.Contains($expectedFingerprint)))")
    }
}
Write-Host ''
Write-Host '[1/5] 二进制 DLL 元数据与指纹检测:' -ForegroundColor White
if ($dllHits.Count -gt 0) {
    $layersHit++
    foreach ($h in $dllHits) { Write-Host ('  [命中] ' + $h) -ForegroundColor Green }
} else {
    Write-Host '  [未命中] 未在 .dll 中发现原作者元数据/指纹' -ForegroundColor DarkGray
}

# Layer 2: Unique WFP Firewall GUID Prefix
$textExts = @('.ps1', '.cs', '.sh', '.cmd', '.txt', '.json', '.md', '')
$textFiles = @($allFiles | Where-Object { $_.Extension.ToLowerInvariant() -in $textExts -and $_.Length -lt 5MB -and $_.Name -ne 'VerifyOrigin.ps1' })
$guidHits = [Collections.Generic.List[string]]::new()
foreach ($f in $textFiles) {
    if (Select-String -LiteralPath $f.FullName -SimpleMatch $wfpGuidPrefix -Quiet -ErrorAction SilentlyContinue) {
        $guidHits.Add($f.FullName.Substring($targetFull.Length).TrimStart('\'))
    }
}
Write-Host '[2/5] WFP 防火墙专属 GUID 指纹 (8b1a3440-4bfa-41bf-8d28-):' -ForegroundColor White
if ($guidHits.Count -gt 0) {
    $layersHit++
    foreach ($h in $guidHits) { Write-Host ('  [命中] ' + $h) -ForegroundColor Green }
} else {
    Write-Host '  [未命中]' -ForegroundColor DarkGray
}

# Layer 3: Structural / Protocol Identifiers (Subnet, Interface, Mutex, iptables comment)
$structTokens = @('vps-hotspot-portable', 'wg-hs0', '10.203.77.1', '10.203.77.2', 'Global\VpsHotspotRadioHost', 'VpsHotspotPortable')
$structMatchedTokens = [Collections.Generic.HashSet[string]]::new()
foreach ($f in $textFiles) {
    $content = [IO.File]::ReadAllText($f.FullName)
    foreach ($tok in $structTokens) {
        if ($content.IndexOf($tok, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            [void]$structMatchedTokens.Add($tok)
        }
    }
}
Write-Host '[3/5] 协议与架构特征 (专属子网/网卡名/互斥锁/iptables标签):' -ForegroundColor White
if ($structMatchedTokens.Count -ge 3) {
    $layersHit++
    Write-Host ('  [命中 ' + $structMatchedTokens.Count + '/' + $structTokens.Count + '] ' + (($structMatchedTokens | Sort-Object) -join ', ')) -ForegroundColor Green
} else {
    Write-Host ('  [弱命中 ' + $structMatchedTokens.Count + '/' + $structTokens.Count + '] ' + (($structMatchedTokens | Sort-Object) -join ', ')) -ForegroundColor DarkGray
}

# Layer 4: Cross-file SHA256 Content Match against Official MANIFEST.json (Resilient to Renaming)
$refManifestPath = Join-Path $PSScriptRoot 'MANIFEST.json'
$hashMatches = [Collections.Generic.List[string]]::new()
$coreHashTotal = 0
if (Test-Path -LiteralPath $refManifestPath) {
    $refEntries = Get-Content -LiteralPath $refManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $skip = @('Settings.json', 'Settings.txt', 'app/dns/LICENSE', 'app/dns/WinDivert.dll', 'app/dns/WinDivert64.sys', 'app/installers/LICENSE-WireGuard.txt', 'app/installers/wireguard-amd64.msi')
    $refByHash = @{}
    foreach ($e in $refEntries) {
        if ($e.Path -in $skip) { continue }
        $coreHashTotal++
        $refByHash[$e.SHA256] = $e.Path
    }
    foreach ($f in $allFiles) {
        $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
        if ($refByHash.ContainsKey($h)) {
            $rel = $f.FullName.Substring($targetFull.Length).TrimStart('\')
            $orig = $refByHash[$h]
            $note = if (($rel -replace '\\', '/') -ne $orig) { "  <-- 疑似改名搬运 (原文件: $orig)" } else { '' }
            $hashMatches.Add("$rel$note")
        }
    }
}
Write-Host '[4/5] 核心文件 SHA256 内容比对 (抗改名搬运):' -ForegroundColor White
if ($hashMatches.Count -gt 0) {
    $layersHit++
    Write-Host ('  [命中 ' + $hashMatches.Count + '/' + $coreHashTotal + ' 个核心自研文件完全一致]') -ForegroundColor Green
    foreach ($m in ($hashMatches | Select-Object -First 10)) { Write-Host ('    - ' + $m) -ForegroundColor Gray }
    if ($hashMatches.Count -gt 10) { Write-Host ('    ... 其余 ' + ($hashMatches.Count - 10) + ' 个一致文件略') -ForegroundColor Gray }
} else {
    Write-Host '  [未命中] 核心文件哈希无完全一致项' -ForegroundColor DarkGray
}

# Layer 5: License & Attribution Check (Detect Tampering / Stripping)
$hasLicense = Test-Path -LiteralPath (Join-Path $targetFull 'LICENSE')
$authorMentioned = $false
foreach ($f in $textFiles) {
    if (Select-String -LiteralPath $f.FullName -SimpleMatch $expectedAuthor -Quiet -ErrorAction SilentlyContinue) {
        $authorMentioned = $true; break
    }
}
Write-Host '[5/5] 版权声明与作者标识完整性:' -ForegroundColor White
if ($hasLicense -and $authorMentioned) {
    $layersHit++
    Write-Host '  [完整] 保留了 LICENSE 与原作者标识' -ForegroundColor Green
} else {
    Write-Host ('  [疑似抹除版权!] LICENSE存在=' + $hasLicense + ', 作者标识存在=' + $authorMentioned) -ForegroundColor Red
}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Cyan
if ($layersHit -ge 3) {
    Write-Host ('结论：高度确认为 ' + $expectedAuthor + ' 原创项目（命中 ' + $layersHit + '/5 层特征）') -ForegroundColor Green
    if (!$hasLicense -or !$authorMentioned) {
        Write-Host '警告：目标副本抹除了版权协议或作者标识，涉嫌侵权/倒卖！' -ForegroundColor Red
    }
} elseif ($layersHit -ge 1) {
    Write-Host ('结论：发现部分同源特征（命中 ' + $layersHit + '/5 层），建议人工比对源码。') -ForegroundColor Yellow
} else {
    Write-Host '结论：未检测到本项目特征。' -ForegroundColor Gray
}
Write-Host ('官方原版仓库: ' + $expectedRepo) -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan
