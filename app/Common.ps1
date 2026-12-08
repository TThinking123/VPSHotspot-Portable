$ErrorActionPreference='Stop'
$store=Join-Path $env:ProgramData 'VpsHotspotPortable'
$profileFile=Join-Path $store 'profile.json'
if(!(Test-Path $profileFile)){throw '请先运行 Settings.cmd 完成初始化。'}
$profile=Get-Content $profileFile -Raw -Encoding UTF8|ConvertFrom-Json

Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime]
[void][Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
[void][Windows.Networking.NetworkOperators.NetworkOperatorTetheringAccessPointConfiguration,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
function Await-Operation($operation,$type) {
    $method=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {$_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'} | Select-Object -First 1
    $task=$method.MakeGenericMethod($type).Invoke($null,@($operation));if(!$task.Wait(30000)){throw 'Windows 操作超时'};$task.Result
}
function Await-Action($operation) {
    $method=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {$_.Name -eq 'AsTask' -and !$_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'} | Select-Object -First 1
    $task=$method.Invoke($null,@($operation));if(!$task.Wait(30000)){throw 'Windows 操作超时'}
}
function Get-HotspotManager {
    $adapter=Get-NetAdapter -Name VpsHotspotPortable -ErrorAction Stop
    $profile=[Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles() | Where-Object {[guid]$_.NetworkAdapter.NetworkAdapterId -eq [guid]$adapter.InterfaceGuid} | Select-Object -First 1
    if(!$profile){
        $networkAdapter=[Windows.Networking.Connectivity.NetworkInformation]::GetHostNames() | Where-Object {$_.IPInformation -and [guid]$_.IPInformation.NetworkAdapter.NetworkAdapterId -eq [guid]$adapter.InterfaceGuid} | ForEach-Object {$_.IPInformation.NetworkAdapter} | Select-Object -First 1
        if($networkAdapter){try{$profile=Await-Operation ($networkAdapter.GetConnectedProfileAsync()) ([Windows.Networking.Connectivity.ConnectionProfile])}catch{}}
    }
    if(!$profile){
        $physical=@(Get-NetAdapter -Physical | Where-Object Status -eq Up)
        $profile=[Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles() | Where-Object {$candidate=$_; ($physical | Where-Object {[guid]$_.InterfaceGuid -eq [guid]$candidate.NetworkAdapter.NetworkAdapterId}) -and $candidate.GetNetworkConnectivityLevel().ToString() -eq 'InternetAccess'} | Select-Object -First 1
    }
    if(!$profile){throw 'Windows 没有可启动移动热点的物理连接配置。'}
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
}
function Stop-OurHotspot {
    try {$m=Get-HotspotManager;if($m.TetheringOperationalState.ToString() -ne 'Off'){[void](Await-Operation $m.StopTetheringAsync() ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))}}catch {
        $profile=[Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
        if($profile){$m=[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile);[void](Await-Operation $m.StopTetheringAsync() ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))}
    }
}
function Test-OurTunnel {
    $result=@(& (Join-Path $PSScriptRoot 'Probe.ps1'))
    if(($result -join '').Trim() -ne $profile.ExpectedIPv4){throw '专用出口自检失败，热点保持关闭。'}
}
function Get-OurSharingConnections($sharing) {
    if(-not ('HotspotConnections' -as [type])){Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -Path (Join-Path $PSScriptRoot 'HotspotConnections.cs')}
    $seen=@{}
    foreach($connection in @($sharing.EnumEveryConnection())+@([HotspotConnections]::All())){
        $id=$sharing.NetConnectionProps($connection).Guid.ToString()
        if(!$seen.ContainsKey($id)){$seen[$id]=$true;Write-Output $connection}
    }
}
function Set-OurSharingRole($connection,[int]$role,[string]$label,[switch]$AllowServiceRecovery) {
    $s=New-Object -ComObject HNetCfg.HNetShare
    $c=$s.INetSharingConfigurationForINetConnection($connection)
    if($c.SharingEnabled -and $c.SharingConnectionType -eq $role){return}
    $failure=$null
    try{$c.EnableSharing($role)}catch{$failure=$_}
    # Some COM notifications fail after the setting has already been committed.
    # Accept only a read-back confirming the requested role, never the exception alone.
    for($i=0;$i -lt 8;$i++){
        $fresh=New-Object -ComObject HNetCfg.HNetShare
        $actual=$fresh.INetSharingConfigurationForINetConnection($connection)
        if($actual.SharingEnabled -and $actual.SharingConnectionType -eq $role){return}
        Start-Sleep -Milliseconds 250
    }
    if($failure -and $AllowServiceRecovery -and $role -eq 0){
        $id=[guid]$s.NetConnectionProps($connection).Guid
        $active=@(Get-OurSharingConnections $s|Where-Object {$s.INetSharingConfigurationForINetConnection($_).SharingEnabled})
        $radios=@(Get-NetAdapter -IncludeHidden|Where-Object {$_.InterfaceDescription -like '*Wi-Fi Direct*' -and $_.Status -eq 'Up'})
        if(!$active.Count -and !$radios.Count){
            Restart-Service SharedAccess -Force
            Start-Sleep -Seconds 2
            $refresh=New-Object -ComObject HNetCfg.HNetShare
            $match=@(Get-OurSharingConnections $refresh|Where-Object {[guid]$refresh.NetConnectionProps($_).Guid -eq $id})
            if($match.Count -eq 1){Set-OurSharingRole $match[0] $role $label;return}
        }
    }
    if($failure){throw ($label+'未生效：'+$failure.Exception.Message)}
    throw ($label+'调用完成但状态核对失败。')
}
function Update-OurEndpointRoute {
    $physical=@(Get-NetAdapter -Physical | Where-Object Status -eq Up)
    $indices=@($physical | ForEach-Object ifIndex)
    $route=Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object {$_.InterfaceIndex -in $indices} | Sort-Object @{Expression={
        $ipif=Get-NetIPInterface -AddressFamily IPv4 -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue
        [long]$_.RouteMetric+[long]$ipif.InterfaceMetric
    }} | Select-Object -First 1
    if(!$route){throw '没有找到可上网的物理网卡默认路由。'}
    $record=Join-Path $store 'endpoint-route.json'
    $prefix=$profile.EndpointIPv4+'/32'
    $previous=$null
    if(Test-Path $record){$previous=Get-Content $record -Raw|ConvertFrom-Json}
    $existing=@(Get-NetRoute -DestinationPrefix $prefix -ErrorAction SilentlyContinue)
    $ownedPrevious=$previous -and ($previous.PSObject.Properties.Name -notcontains 'Owned' -or $previous.Owned)
    # Delete only a route recorded as ours; borrowed routes always remain untouched.
    foreach($r in $existing){
        if($ownedPrevious -and (!$previous.DestinationPrefix -or $previous.DestinationPrefix -eq $prefix) -and
           $r.InterfaceIndex -eq $previous.InterfaceIndex -and $r.NextHop -eq $previous.NextHop -and
           ($r.InterfaceIndex -ne $route.InterfaceIndex -or $r.NextHop -ne $route.NextHop)){
            $r|Remove-NetRoute -Confirm:$false
        }
    }
    $existing=@(Get-NetRoute -DestinationPrefix $prefix -ErrorAction SilentlyContinue)
    $conflicts=@($existing|Where-Object {$_.InterfaceIndex -ne $route.InterfaceIndex -or $_.NextHop -ne $route.NextHop})
    if($conflicts.Count){throw '已有 VPS 专用路由指向其他上游，无法安全复用。请关闭旧版热点或其他 VPN 后重试；仍失败请提供此提示。'}
    $owned=$false
    if($existing.Count){
        $owned=[bool]($ownedPrevious -and $previous.InterfaceIndex -eq $route.InterfaceIndex -and $previous.NextHop -eq $route.NextHop)
    }else{
        New-NetRoute -DestinationPrefix $prefix -InterfaceIndex $route.InterfaceIndex -NextHop $route.NextHop -RouteMetric 1 -PolicyStore ActiveStore | Out-Null
        $owned=$true
    }
    [pscustomobject]@{InterfaceIndex=$route.InterfaceIndex;NextHop=$route.NextHop;DestinationPrefix=$prefix;Owned=$owned}|ConvertTo-Json|Set-Content $record -Encoding UTF8
}
function Write-OurStatus([string]$state,[string]$message){
    $report=Join-Path (Split-Path $PSScriptRoot -Parent) '最近运行结果.txt'
    @((Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),('状态：'+$state),$message,'手机出口、DNS、IPv6和断线保护仍须真实手机验收；本记录不代替手机读数。')|Set-Content -LiteralPath $report -Encoding UTF8
}
