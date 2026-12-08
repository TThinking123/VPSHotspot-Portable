$script:OriginMeta = [ordered]@{
    Project     = 'VPSHotspot-Portable'
    Author      = 'TThinking123'
    Repo        = 'https://github.com/TThinking123/VPSHotspot-Portable'
    Fingerprint = 'VHP-TThinking123-8B1A3440'
}

function Show-OriginBanner {
    Write-Host ('[' + $script:OriginMeta.Project + '] 作者: ' + $script:OriginMeta.Author + ' | 免费开源，仅供个人非商用，严禁倒卖') -ForegroundColor Cyan
    Write-Host ('官方地址: ' + $script:OriginMeta.Repo + ' （如系付费购买请立即退款）') -ForegroundColor DarkGray
}

function Test-PackageIntegrity([string]$PackageRoot) {
    $issues = [Collections.Generic.List[string]]::new()
    $manifestPath = Join-Path $PackageRoot 'MANIFEST.json'
    $licensePath = Join-Path $PackageRoot 'LICENSE'
    $dllPath = Join-Path $PackageRoot 'app\HotspotRadio.dll'

    if (!(Test-Path -LiteralPath $licensePath)) {
        $issues.Add('缺少非商用版权协议文件 LICENSE')
    }
    if (Test-Path -LiteralPath $dllPath) {
        $fvi = [Diagnostics.FileVersionInfo]::GetVersionInfo($dllPath)
        if ($fvi.CompanyName -ne $script:OriginMeta.Author) {
            $issues.Add('app/HotspotRadio.dll 作者元数据不匹配')
        }
    } else {
        $issues.Add('缺少核心模块 app/HotspotRadio.dll')
    }

    if (!(Test-Path -LiteralPath $manifestPath)) {
        $issues.Add('缺少完整性校验清单 MANIFEST.json')
    } else {
        try {
            $entries = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $editable = @('Settings.json', 'Settings.txt')
            foreach ($entry in $entries) {
                if ($entry.Path -in $editable) { continue }
                $full = Join-Path $PackageRoot ($entry.Path -replace '/', '\')
                if (!(Test-Path -LiteralPath $full)) {
                    $issues.Add('缺失文件: ' + $entry.Path)
                    continue
                }
                $actual = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
                if ($actual -ne $entry.SHA256) {
                    $issues.Add('文件已被修改: ' + $entry.Path)
                }
            }
        } catch {
            $issues.Add('MANIFEST.json 无法解析或已损坏')
        }
    }

    if ($issues.Count -gt 0) {
        Write-Host ''
        Write-Host '================ 完整性与防盗版提示 ================' -ForegroundColor Yellow
        Write-Host '检测到当前工具包与官方原始清单不一致（可能为二次修改版或倒卖打包版）：' -ForegroundColor Yellow
        foreach ($item in ($issues | Select-Object -First 8)) {
            Write-Host ('  - ' + $item) -ForegroundColor Red
        }
        if ($issues.Count -gt 8) {
            Write-Host ('  ... 其余 ' + ($issues.Count - 8) + ' 项略') -ForegroundColor Red
        }
        Write-Host ('请前往官方免费仓库核对原版: ' + $script:OriginMeta.Repo) -ForegroundColor Yellow
        Write-Host '====================================================' -ForegroundColor Yellow
        Write-Host ''
        return $false
    }
    return $true
}
