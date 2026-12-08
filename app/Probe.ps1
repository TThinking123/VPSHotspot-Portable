$ErrorActionPreference='Stop'
if(-not ('HotspotChannel' -as [type])){Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -Path (Join-Path $PSScriptRoot 'HotspotChannel.cs')}
[HotspotChannel]::LocalIPv4=$profile.ClientIPv4
[HotspotChannel]::ResolverIPv4=$profile.DnsIPv4
$adapter=Get-NetAdapter -Name VpsHotspotPortable
$index=$adapter.ifIndex
Set-NetIPInterface -InterfaceIndex $index -AddressFamily IPv4 -AutomaticMetric Disabled -InterfaceMetric 9000
if(!(Get-NetRoute -InterfaceIndex $index -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)){
    New-NetRoute -InterfaceIndex $index -DestinationPrefix '0.0.0.0/0' -NextHop 0.0.0.0 -RouteMetric 9000 -PolicyStore ActiveStore | Out-Null
}
$diagnostic=[ordered]@{Time=(Get-Date -Format o);TunnelIndex=$index;Attempts=@();Success=$false;ExitIPv4=$null;Handshake=@()}
$timer=[Diagnostics.Stopwatch]::StartNew()
try{
    foreach($name in @('api.ipify.org','checkip.amazonaws.com')){
        $addresses=@()
        try{$addresses=@([HotspotChannel]::DnsA($index,$name,2500))}
        catch{$diagnostic.Attempts+=@{Host=$name;Stage='DNS through WireGuard';Error=$_.Exception.Message};continue}
        foreach($ip in @($addresses|Select-Object -First 3)){
            if($timer.Elapsed.TotalSeconds -gt 45){break}
            $exitIP=$null
            $probeRoute=$null
            try{
                $prefix=$ip+'/32'
                $existing=@(Get-NetRoute -DestinationPrefix $prefix -ErrorAction SilentlyContinue)
                if($existing.Count -and @($existing|Where-Object InterfaceIndex -ne $index).Count){throw '检测目标已有其他接口的专用路由，跳过该地址。'}
                if(!$existing.Count){$probeRoute=New-NetRoute -DestinationPrefix $prefix -InterfaceIndex $index -NextHop 0.0.0.0 -RouteMetric 1 -PolicyStore ActiveStore}
                $exitIP=[HotspotChannel]::PublicIPv4($index,$ip,$name,4000)
                $diagnostic.Attempts+=@{Host=$name;Address=$ip;ExitIPv4=$exitIP}
                if($exitIP -ne $profile.ExpectedIPv4){throw ('实际出口不符合目标：'+$exitIP)}
                $diagnostic.Success=$true;$diagnostic.ExitIPv4=$exitIP
                Write-Output $exitIP
                return
            }catch{
                $diagnostic.Attempts+=@{Host=$name;Address=$ip;Stage='HTTPS through WireGuard';Error=$_.Exception.Message}
                if($exitIP -and $exitIP -ne $profile.ExpectedIPv4){throw}
            }finally{if($probeRoute){$probeRoute|Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue}}
        }
    }
    $brief=($diagnostic.Attempts|ForEach-Object {if($_.Error){$_.Host+': '+$_.Error}}) -join '; '
    throw ('多地址公网自检未通过：'+$brief)
}finally{
    $diagnostic.Handshake=@(& 'C:\Program Files\WireGuard\wg.exe' show VpsHotspotPortable latest-handshakes)
    $diagnostic.DurationSeconds=[math]::Round($timer.Elapsed.TotalSeconds,1)
    $diagnostic|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $env:ProgramData 'VpsHotspotPortable\channel-diagnostics.json') -Encoding UTF8
}
