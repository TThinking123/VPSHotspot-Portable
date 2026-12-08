$ErrorActionPreference='Stop'
$principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    Start-Process powershell.exe -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'"');exit
}
try {
    . (Join-Path $PSScriptRoot 'Common.ps1')
    'Off' | Set-Content (Join-Path $store 'hotspot-requested.txt')
    $radioMutex=New-Object Threading.Mutex($false,'Global\VpsHotspotRadioHost')
    $radioStopped=$false
    try{
        try{$radioStopped=$radioMutex.WaitOne(60000)}catch [Threading.AbandonedMutexException]{$radioStopped=$true}
        if(!$radioStopped){throw '热点后台仍在收尾，暂不撤销防护规则，请稍后再运行。'}
    }finally{if($radioStopped){$radioMutex.ReleaseMutex()};$radioMutex.Dispose()}
    $sharing=New-Object -ComObject HNetCfg.HNetShare
    foreach($entry in @($sharing.EnumEveryConnection())) {
        if($sharing.NetConnectionProps($entry).Name -eq 'VpsHotspotPortable') {
            $c=$sharing.INetSharingConfigurationForINetConnection($entry)
            if($c.SharingEnabled){$c.DisableSharing()}
        }
    }
    Stop-Service -Name 'WireGuardTunnel$VpsHotspotPortable' -ErrorAction SilentlyContinue
    Set-Service -Name 'WireGuardTunnel$VpsHotspotPortable' -StartupType Manual
    $record=Join-Path $store 'endpoint-route.json'
    if(Test-Path $record){
        $r=Get-Content $record -Raw|ConvertFrom-Json
        if($r.PSObject.Properties.Name -notcontains 'Owned' -or $r.Owned){
            Get-NetRoute -DestinationPrefix ($profile.EndpointIPv4+'/32') -InterfaceIndex $r.InterfaceIndex -NextHop $r.NextHop -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false
        }
    }
    Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -Path (Join-Path $PSScriptRoot 'HotspotFirewall.cs')
    [HotspotFirewall]::Remove()
    Get-NetFirewallRule -Name 'VpsHotspot-BlockLegacyDns-UDP','VpsHotspot-BlockLegacyDns-TCP' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Write-Host '本机专用通道已停止，专用路由和 WFP 规则已撤销。服务器配置、已安装的软件和密钥仍保留。' -ForegroundColor Green
} catch {Write-Host $_.Exception.Message -ForegroundColor Red}
[void](Read-Host '按回车关闭窗口')
