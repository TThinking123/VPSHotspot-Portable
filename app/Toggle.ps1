param([ValidateSet('Toggle','Off','Host','Verify','Cleanup')][string]$Mode='Toggle')
$ErrorActionPreference='Stop'
$principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    Start-Process powershell.exe -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Mode '+$Mode);exit
}
. (Join-Path $PSScriptRoot 'Common.ps1')
$flag=Join-Path $store 'hotspot-requested.txt'
$hostInfo=Join-Path $store 'radio-process.json'
$mutex=New-Object Threading.Mutex($false,'Global\VpsHotspotRadioHost')
function Test-RadioHost {
    $acquired=$false
    try{try{$acquired=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$acquired=$true};return (!$acquired)}
    finally{if($acquired){$mutex.ReleaseMutex()}}
}
function Stop-RadioHostBounded {
    'Off'|Set-Content $flag
    for($n=0;$n -lt 20;$n++){if(!(Test-RadioHost)){break};Start-Sleep -Milliseconds 500}
    if(Test-RadioHost){
        if(!(Test-Path $hostInfo)){throw '后台仍在运行但缺少身份记录，拒绝结束未知进程。'}
        $owner=Get-Content $hostInfo -Raw|ConvertFrom-Json
        $process=Get-CimInstance Win32_Process -Filter ('ProcessId='+[int]$owner.PID)
        $path=Join-Path $PSScriptRoot 'Toggle.ps1'
        if(!$process -or $process.Name -ne 'powershell.exe' -or $process.CommandLine.IndexOf($path,[StringComparison]::OrdinalIgnoreCase) -lt 0 -or $process.CommandLine -notmatch '-Mode\s+(Host|Verify)\b' -or [math]::Abs(($process.CreationDate-[datetime]$owner.Started).TotalSeconds) -gt 30){throw '后台身份不匹配，未结束任何未知进程。'}
        Stop-Process -Id $owner.PID -Force
        Start-Sleep -Milliseconds 300
    }
    $cleanup=Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Mode Cleanup')
    if(!$cleanup.WaitForExit(12000)){$cleanup.Kill();throw '热点广播已请求停止，但共享服务清理超时，请查看运行记录。'}
    if($cleanup.ExitCode -ne 0){throw '共享服务清理未完成，未重新开启热点。'}
}
if($Mode -eq 'Cleanup'){
    if(Test-RadioHost){throw '后台仍在运行，拒绝并行清理。'}
    $service=Get-Service -Name 'WireGuardTunnel$VpsHotspotPortable'
    if($service.Status -ne 'Stopped'){$service.Stop();$service.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(8))}
    $wifi=@(Get-NetAdapter -IncludeHidden|Where-Object InterfaceDescription -like '*Wi-Fi Direct*')
    if(@($wifi|Where-Object Status -eq Up).Count){throw '无线网卡仍在使用，停止清理。'}
    $s=New-Object -ComObject HNetCfg.HNetShare
    foreach($entry in @(Get-OurSharingConnections $s)){
        $props=$s.NetConnectionProps($entry);$c=$s.INetSharingConfigurationForINetConnection($entry)
        if($c.SharingEnabled -and ($props.Name -eq 'VpsHotspotPortable' -or [guid]$props.Guid -in @($wifi|ForEach-Object {[guid]$_.InterfaceGuid}))){$c.DisableSharing()}
    }
    foreach($w in $wifi){
        $ip=@(Get-NetIPAddress -InterfaceIndex $w.ifIndex -IPAddress 192.168.137.1 -ErrorAction SilentlyContinue)
        if($ip.Count){$ip|Remove-NetIPAddress -Confirm:$false;Set-NetIPInterface -InterfaceIndex $w.ifIndex -AddressFamily IPv4 -Dhcp Enabled}
    }
    if(Test-Path $hostInfo){Remove-Item -LiteralPath $hostInfo}
    'Off'|Set-Content $flag
    Write-OurStatus '关闭' '热点后台及专用通道已停止，残留共享已清理。'
    $mutex.Dispose();exit
}
if($Mode -notin @('Host','Verify')){
    . (Join-Path $PSScriptRoot 'Origin.ps1')
    Show-OriginBanner
    [void](Test-PackageIntegrity (Split-Path $PSScriptRoot -Parent))
    try {
        $running=Test-RadioHost
        $requested=if(Test-Path $flag){[IO.File]::ReadAllText($flag).Trim()}else{'Off'}
        $startRequested=$Mode -eq 'Toggle' -and (!$running -or $requested -eq 'Off')
        if(!$startRequested){
            Write-Host '正在关闭热点……'
            Stop-RadioHostBounded
            Write-Host '热点已关闭。' -ForegroundColor Green
        }else{
            if($running -or (Test-Path $hostInfo)){Write-Host '正在清理上次关闭的残留状态……';Stop-RadioHostBounded}
            'Starting'|Set-Content $flag
            Write-OurStatus '启动中' '正在检查通道并直接创建专用 Wi-Fi 广播。'
            Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Mode Host')
            Write-Host '正在检查专用通道并启动 Wi-Fi，请等待（最长约三分钟）……' -ForegroundColor Cyan
            for($i=0;$i -lt 360;$i++){
                $state=[IO.File]::ReadAllText($flag).Trim()
                if($state -eq 'On'){
                    Write-Host '热点已启动。' -ForegroundColor Green
                    Write-Host ('iPhone 连接：'+$profile.Ssid)
                    Write-Host ('Wi-Fi 密码：'+$profile.WifiPassword)
                    Write-Host '再次双击同一入口关闭。Win+A 不控制本版 Wi-Fi 广播。'
                    Write-Host ('手机关闭移动数据及 VPN 后访问 https://api.ipify.org，应显示 '+$profile.ExpectedIPv4)
                    break
                }
                if($state -eq 'Off'){Get-Content (Join-Path (Split-Path $PSScriptRoot -Parent) '最近运行结果.txt');break}
                Start-Sleep -Milliseconds 500
            }
            if([IO.File]::ReadAllText($flag).Trim() -eq 'Starting'){
                'Off'|Set-Content $flag
                throw '启动超时，已请求停止；请查看最近运行结果.txt。'
            }
        }
    }catch{Write-Host $_.Exception.Message -ForegroundColor Red}
    finally{$mutex.Dispose()}
    [void](Read-Host '按回车关闭窗口；热点是否运行以上方状态为准')
    exit
}
$owned=$false;$radio=$null;$privateGuid=$null;$stage='后台初始化';$failure=$null
$assignedPrivateAddress=$false;$previousPrivateDhcp=$null;$tray=$null;$dnsDhcp=$null
$peers=New-Object 'System.Collections.Generic.List[object]'
try {
    try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
    if(!$owned){exit}
    if($Mode -eq 'Verify'){'Starting'|Set-Content $flag}
    if([IO.File]::ReadAllText($flag).Trim() -ne 'Starting'){exit}
    [pscustomobject]@{PID=$PID;Started=(Get-Date -Format o)}|ConvertTo-Json|Set-Content $hostInfo
    $stage='检查其他 VPN'
    $other=@(Get-NetAdapter | Where-Object {$_.Status -eq 'Up' -and $_.Name -ne 'VpsHotspotPortable' -and ($_.Name -match 'FlClash|Clash|Wintun' -or $_.InterfaceDescription -match 'Clash|Wintun')})
    if($other.Count -and $Mode -ne 'Verify'){throw '其他 VPN/TUN 仍在线，请自行退出后再运行。本工具不会关闭你的聊天 VPN。'}
    $stage='检查原有共享'
    $sharing=New-Object -ComObject HNetCfg.HNetShare
    foreach($entry in @(Get-OurSharingConnections $sharing)){
        $c=$sharing.INetSharingConfigurationForINetConnection($entry)
        if($c.SharingEnabled -and $sharing.NetConnectionProps($entry).Name -ne 'VpsHotspotPortable'){throw '存在其他活动共享，请先关闭 Windows 移动热点或其他共享，再运行。'}
    }
    $stage='检查专用通道'
    Update-OurEndpointRoute
    Set-Service -Name 'WireGuardTunnel$VpsHotspotPortable' -StartupType Manual
    Start-Service -Name 'WireGuardTunnel$VpsHotspotPortable'
    for($attempt=0;$attempt -lt 2;$attempt++){
        try{Test-OurTunnel;break}catch{if($attempt -eq 1){throw};Start-Sleep -Seconds 2}
    }
    if([IO.File]::ReadAllText($flag).Trim() -ne 'Starting'){exit}
    $adapter=Get-NetAdapter -Name VpsHotspotPortable
    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $profile.DnsIPv4
    $sharing=New-Object -ComObject HNetCfg.HNetShare
    $entries=@(Get-OurSharingConnections $sharing)
    $tunnel=@($entries|Where-Object {$sharing.NetConnectionProps($_).Name -eq 'VpsHotspotPortable'})
    if($tunnel.Count -ne 1){throw '不能唯一识别专用 WireGuard 连接。'}
    $stage='在无线广播之前启用 WireGuard 共享'
    Set-OurSharingRole $tunnel[0] 0 $stage -AllowServiceRecovery
    $stage='固定热点 DHCP DNS'
    foreach($protocol in @('UDP','TCP')){
        $ruleName='VpsHotspot-BlockLegacyDns-'+$protocol
        if(!(Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue)){
            New-NetFirewallRule -Name $ruleName -DisplayName ('VPS hotspot: block legacy ICS DNS '+$protocol) -Direction Inbound -Action Block -Protocol $protocol -LocalAddress 192.168.137.1 -RemoteAddress 192.168.137.0/24 -LocalPort 53 -Profile Any | Out-Null
        }
    }
    $driverPath=Join-Path $PSScriptRoot 'dns\WinDivert64.sys'
    if((Get-AuthenticodeSignature -LiteralPath $driverPath).Status -ne 'Valid'){throw 'DHCP DNS 驱动签名校验失败。'}
    Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -Path (Join-Path $PSScriptRoot 'HotspotDhcpDns.cs')
    [HotspotDhcpDns]::DnsIPv4=$profile.DnsIPv4
    $dnsDhcp=New-Object HotspotDhcpDns
    $dnsDhcp.Start((Join-Path $PSScriptRoot 'dns\WinDivert.dll'))
    $stage='创建独立 Wi-Fi 广播'
    Add-Type -Path (Join-Path $PSScriptRoot 'HotspotRadio.dll')
    [void][Windows.Devices.WiFiDirect.WiFiDirectDevice,Windows.Devices.WiFiDirect,ContentType=WindowsRuntime]
    $before=@(Get-NetAdapter -IncludeHidden | Where-Object {$_.InterfaceDescription -like '*Wi-Fi Direct*' -and $_.Status -eq 'Up'})
    if($before.Count){throw 'Wi-Fi Direct 资源正在使用，请先关闭其他热点或无线投屏。'}
    $radio=New-Object HotspotRadio
    $radio.Start($profile.Ssid,$profile.WifiPassword)
    for($i=0;$i -lt 40;$i++){
        if($radio.Status -eq 'Started'){break}
        if($radio.Status -eq 'Aborted'){throw ('无线广播被系统终止：'+$radio.LastError)}
        Start-Sleep -Milliseconds 250
    }
    if($radio.Status -ne 'Started'){throw ('无线广播没有启动：'+$radio.Status+' '+$radio.LastError)}
    $stage='识别独立热点私有网卡'
    $private=@()
    for($i=0;$i -lt 30;$i++){
        $wifi=@(Get-NetAdapter -IncludeHidden|Where-Object {$_.InterfaceDescription -like '*Wi-Fi Direct*' -and $_.Status -eq 'Up'})
        $ids=@($wifi|ForEach-Object {[guid]$_.InterfaceGuid})
        $sharing=New-Object -ComObject HNetCfg.HNetShare
        $entries=@(Get-OurSharingConnections $sharing)
        $private=@($entries|Where-Object {[guid]$sharing.NetConnectionProps($_).Guid -in $ids})
        if($private.Count -eq 1){break};Start-Sleep -Milliseconds 500
    }
    if($private.Count -ne 1){throw '不能唯一识别独立热点的 ICS 私有连接。'}
    $privateGuid=[guid]$sharing.NetConnectionProps($private[0]).Guid
    $privateAdapter=Get-NetAdapter -IncludeHidden|Where-Object {[guid]$_.InterfaceGuid -eq $privateGuid}
    $stage='安装热点转发保护'
    Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -Path (Join-Path $PSScriptRoot 'HotspotFirewall.cs')
    $privateIndices=@(Get-NetAdapter -IncludeHidden|Where-Object InterfaceDescription -like '*Wi-Fi Direct*'|ForEach-Object ifIndex)
    [HotspotFirewall]::Install($adapter.ifIndex,[int[]]$privateIndices)
    Disable-NetAdapterBinding -Name $privateAdapter.Name -ComponentID ms_tcpip6 -Confirm:$false|Out-Null
    $stage='启用独立热点私有共享'
    Set-OurSharingRole $private[0] 1 $stage
    $stage='核对实际共享状态及热点地址'
    for($i=0;$i -lt 20;$i++){
        $addresses=@(Get-NetIPAddress -InterfaceIndex $privateAdapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue|Where-Object IPAddress -eq 192.168.137.1)
        if($addresses.Count){break};Start-Sleep -Milliseconds 500
    }
    if(!$addresses.Count){
        $stage='初始化热点私有 IPv4 地址'
        $scope=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters' -Name ScopeAddress).ScopeAddress
        if($scope -ne '192.168.137.1'){throw ('ICS 地址范围与防护配置不一致：'+$scope)}
        $sharing=New-Object -ComObject HNetCfg.HNetShare
        $role=$sharing.INetSharingConfigurationForINetConnection($private[0])
        if(!$role.SharingEnabled -or $role.SharingConnectionType -ne 1){throw '私有共享状态已失效，拒绝设置地址。'}
        $privateAdapter=Get-NetAdapter -IncludeHidden|Where-Object {[guid]$_.InterfaceGuid -eq $privateGuid}
        if(!$privateAdapter -or $privateAdapter.Status -ne 'Up' -or $privateAdapter.InterfaceDescription -notlike '*Wi-Fi Direct*'){throw '热点私有网卡已变化，拒绝设置地址。'}
        $conflictingRoute=@(Get-NetRoute -DestinationPrefix '192.168.137.0/24' -ErrorAction SilentlyContinue|Where-Object InterfaceIndex -ne $privateAdapter.ifIndex)
        $conflictingAddress=@(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue|Where-Object {$_.IPAddress -like '192.168.137.*' -and $_.InterfaceIndex -ne $privateAdapter.ifIndex})
        if($conflictingRoute.Count -or $conflictingAddress.Count){throw '192.168.137.0/24 与其他接口冲突，未修改任何物理网卡。'}
        $previousPrivateDhcp=(Get-NetIPInterface -InterfaceIndex $privateAdapter.ifIndex -AddressFamily IPv4).Dhcp.ToString()
        $assignedPrivateAddress=$true
        New-NetIPAddress -InterfaceIndex $privateAdapter.ifIndex -IPAddress '192.168.137.1' -PrefixLength 24 -AddressFamily IPv4 -PolicyStore ActiveStore | Out-Null
        for($i=0;$i -lt 20;$i++){
            $addresses=@(Get-NetIPAddress -InterfaceIndex $privateAdapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue|Where-Object {$_.IPAddress -eq '192.168.137.1' -and $_.AddressState -eq 'Preferred'})
            if($addresses.Count){break};Start-Sleep -Milliseconds 500
        }
        if(!$addresses.Count){
            $actual=@(Get-NetIPAddress -InterfaceIndex $privateAdapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue|ForEach-Object {$_.IPAddress+'/'+$_.PrefixLength+' '+$_.AddressState}) -join ', '
            throw ('热点静态地址未就绪：'+$actual)
        }
    }
    $sharing=New-Object -ComObject HNetCfg.HNetShare
    $public=@(Get-OurSharingConnections $sharing|Where-Object {$sharing.INetSharingConfigurationForINetConnection($_).SharingEnabled -and $sharing.INetSharingConfigurationForINetConnection($_).SharingConnectionType -eq 0})
    if($public.Count -ne 1 -or $sharing.NetConnectionProps($public[0]).Name -ne 'VpsHotspotPortable'){throw '实际公共共享源不是 WireGuard。'}
    $stage='共享配置后的通道复检'
    Test-OurTunnel
    if([IO.File]::ReadAllText($flag).Trim() -ne 'Starting'){exit}
    $stage='显示热点运行状态'
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $tray=New-Object System.Windows.Forms.NotifyIcon
    $tray.Icon=[System.Drawing.SystemIcons]::Information
    $tray.Text='VPS 热点运行中（便携版）'
    $menu=New-Object System.Windows.Forms.ContextMenuStrip
    $item=$menu.Items.Add('关闭 VPS 热点')
    $item.add_Click({ 'Off' | Set-Content (Join-Path $env:ProgramData 'VpsHotspotPortable\hotspot-requested.txt') })
    $tray.ContextMenuStrip=$menu
    $tray.Visible=$true
    'On'|Set-Content $flag
    Write-OurStatus '独立热点已启动，待手机验收' 'Wi-Fi 名称见设置；公共共享源 VpsHotspot；热点地址 192.168.137.1；DHCP 使用配置中指定的 DNS，旧网关 DNS 已阻断。手机应将配置 DNS 改为自动并重新连接后验收。'
    if($Mode -eq 'Verify'){
        [pscustomobject]@{Time=(Get-Date -Format o);Radio=$radio.Status;PublicSource='VpsHotspotPortable';PrivateAddress='192.168.137.1';ExitIPv4=$profile.ExpectedIPv4;PhoneVerified=$false}|ConvertTo-Json|Set-Content (Join-Path $store 'desktop-validation.json') -Encoding UTF8
        Start-Sleep -Seconds 3
        $item.PerformClick()
        [System.Windows.Forms.Application]::DoEvents()
        if([IO.File]::ReadAllText($flag).Trim() -ne 'Off'){throw '托盘关闭动作未更新关闭请求。'}
        exit
    }
    $lastCheck=Get-Date
    while([IO.File]::ReadAllText($flag).Trim() -eq 'On'){
        [System.Windows.Forms.Application]::DoEvents()
        if($dnsDhcp.Error){throw ('热点 DHCP DNS 模块异常：'+$dnsDhcp.Error)}
        $stage='运行中连接处理'
        $request=$null
        while($radio.Requests.TryDequeue([ref]$request)){
            try{
                $device=Await-Operation ([Windows.Devices.WiFiDirect.WiFiDirectDevice]::FromIdAsync($request.DeviceInformation.Id)) ([Windows.Devices.WiFiDirect.WiFiDirectDevice])
                if($device){$radio.TrackPeer($device);$peers.Add($device)}
            }finally{if($request){$request.Dispose()}}
        }
        if($radio.Status -ne 'Started'){throw ('无线广播已停止：'+$radio.Status+' '+$radio.LastError)}
        if(((Get-Date)-$lastCheck).TotalSeconds -ge 15){
            $stage='运行中通道检查';Test-OurTunnel
            $s=New-Object -ComObject HNetCfg.HNetShare
            $p=@(Get-OurSharingConnections $s|Where-Object {$s.INetSharingConfigurationForINetConnection($_).SharingEnabled -and $s.INetSharingConfigurationForINetConnection($_).SharingConnectionType -eq 0})
            if($p.Count -ne 1 -or $s.NetConnectionProps($p[0]).Name -ne 'VpsHotspotPortable'){throw '共享上游发生改变。'}
            [pscustomobject]@{Time=(Get-Date -Format o);FixedDNS=$profile.DnsIPv4;RewrittenDhcpReplies=$dnsDhcp.RewrittenReplies;Error=$dnsDhcp.Error}|ConvertTo-Json|Set-Content (Join-Path $store 'dhcp-dns-status.json') -Encoding UTF8
            $lastCheck=Get-Date
        }
        Start-Sleep -Milliseconds 250
    }
}catch{$failure=$_}
finally{
    if($owned){
        if($tray){$tray.Visible=$false;$tray.Dispose()}
        if($radio){
            try{
                $stopping=$radio.StopAsync();$deadline=(Get-Date).AddSeconds(8)
                while(!$stopping.IsCompleted -and (Get-Date) -lt $deadline){[System.Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 50}
            }catch{}
        }
        $peers.Clear()
        if($dnsDhcp){try{
            [pscustomobject]@{Time=(Get-Date -Format o);FixedDNS=$profile.DnsIPv4;RewrittenDhcpReplies=$dnsDhcp.RewrittenReplies;Error=$dnsDhcp.Error}|ConvertTo-Json|Set-Content (Join-Path $store 'dhcp-dns-status.json') -Encoding UTF8
            $dnsDhcp.Dispose()
        }catch{}}
        try{
            $s=New-Object -ComObject HNetCfg.HNetShare
            foreach($entry in @(Get-OurSharingConnections $s)){
                $p=$s.NetConnectionProps($entry);$c=$s.INetSharingConfigurationForINetConnection($entry)
                if($c.SharingEnabled -and ($p.Name -eq 'VpsHotspotPortable' -or ($privateGuid -and [guid]$p.Guid -eq $privateGuid))){$c.DisableSharing()}
            }
        }catch{}
        if($assignedPrivateAddress -and $privateGuid){
            try{
                $oldPrivate=Get-NetAdapter -IncludeHidden|Where-Object {[guid]$_.InterfaceGuid -eq $privateGuid}
                if($oldPrivate){
                    Get-NetIPAddress -InterfaceIndex $oldPrivate.ifIndex -IPAddress '192.168.137.1' -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false
                    if($previousPrivateDhcp -eq 'Enabled'){Set-NetIPInterface -InterfaceIndex $oldPrivate.ifIndex -AddressFamily IPv4 -Dhcp Enabled}
                }
            }catch{}
        }
        try{$tunnelService=Get-Service -Name 'WireGuardTunnel$VpsHotspotPortable';if($tunnelService.Status -ne 'Stopped'){$tunnelService.Stop();$tunnelService.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(8))}}catch{}
        if($failure){Write-OurStatus '未开启或已关闭' ($stage+'：'+$failure.Exception.Message+"`r`n失败位置："+$failure.InvocationInfo.PositionMessage)}
        elseif($Mode -eq 'Verify'){Write-OurStatus '桌面端自动检查通过，热点已关闭' '已实测广播启动、实际共享来源、私有网卡地址、共享后的专用出口 配置中指定的 IPv4；随后主动关闭。真实手机及断线验收尚未执行。'}
        else{Write-OurStatus '关闭' '用户请求关闭，独立 Wi-Fi 广播与本次专用隧道已停止。'}
        'Off'|Set-Content $flag
        if(Test-Path $hostInfo){$currentOwner=Get-Content $hostInfo -Raw|ConvertFrom-Json;if($currentOwner.PID -eq $PID){Remove-Item -LiteralPath $hostInfo}}
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
}
