param([string]$ConfigFile="")
$ErrorActionPreference='Stop'
$principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    $launch='-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'"';if($ConfigFile){$launch+=' -ConfigFile "'+[IO.Path]::GetFullPath($ConfigFile)+'"'};Start-Process powershell.exe -Verb RunAs -ArgumentList $launch;exit
}
$packageRoot=Split-Path $PSScriptRoot -Parent
$store=Join-Path $env:ProgramData 'VpsHotspotPortable'
$svc='WireGuardTunnel$VpsHotspotPortable'
. (Join-Path $PSScriptRoot 'SettingsSupport.ps1')
. (Join-Path $PSScriptRoot 'ServiceControl.ps1')
. (Join-Path $PSScriptRoot 'Origin.ps1')
Show-OriginBanner
[void](Test-PackageIntegrity $packageRoot)
$again=$true;$forceEdit=$false
while($again){
function IPv4([string]$value){$ip=$null;[Net.IPAddress]::TryParse($value,[ref]$ip) -and $ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork}
try{
    if((Get-CimInstance Win32_Processor|Select-Object -First 1).Architecture -ne 9){throw '此包只支持 x64 Windows，不支持 ARM64。'}
    [void](Get-Command ssh.exe -ErrorAction Stop)
    $lock=New-Object Threading.Mutex($false,'Global\VpsHotspotRadioHost');$free=$false
    try{try{$free=$lock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$free=$true};if(!$free){throw '请先从原开关或托盘关闭正在运行的热点，再修改设置。'}}finally{if($free){$lock.ReleaseMutex()};$lock.Dispose()}
    $other=@(Get-NetAdapter -ErrorAction SilentlyContinue|Where-Object {$_.Status -eq 'Up' -and $_.InterfaceDescription -like '*WireGuard*' -and $_.Name -ne 'VpsHotspotPortable'})
    if($other.Count){throw '请先关闭其他 WireGuard 隧道，再初始化便携版；不会替你关闭其他隧道。'}
    Write-Host '读取文本配置并核对；错误可反复修改，不会一次输入后锁死。SSH 密码不保存在配置中。' -ForegroundColor Cyan
    $s=Get-PortableSettingsInteractive $packageRoot $ConfigFile -EditImmediately:$forceEdit
    if(!$s){$again=$false;break}
    $forceEdit=$false;$ConfigFile=''
    $wg=Join-Path $env:ProgramFiles 'WireGuard\wg.exe'
    $wireguard=Join-Path $env:ProgramFiles 'WireGuard\wireguard.exe'
    if(!(Test-Path $wg)){
        $msi=Join-Path $PSScriptRoot 'installers\wireguard-amd64.msi'
        $signature=Get-AuthenticodeSignature -LiteralPath $msi
        if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike '*WireGuard LLC*'){throw 'WireGuard 安装包签名无效。'}
        $installation=Start-Process msiexec.exe -WindowStyle Hidden -PassThru -Wait -ArgumentList ('/i "'+$msi+'" /qn /norestart DO_NOT_LAUNCH=1')
        if($installation.ExitCode -eq 3010){throw 'WireGuard 安装完成，需要重启后再次运行 Settings.cmd。'}
        if($installation.ExitCode -ne 0){throw ('WireGuard 安装失败：'+$installation.ExitCode)}
    }
    [void](New-Item -ItemType Directory -Path $store -Force)
    & icacls.exe $store /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
    if($LASTEXITCODE -ne 0){throw '无法保护本机密钥目录。'}
    $keyFile=Join-Path $store 'client.key'
    if(Test-Path $keyFile){$privateKey=[IO.File]::ReadAllText($keyFile).Trim()}
    else{$privateKey=(& $wg genkey).Trim();[IO.File]::WriteAllText($keyFile,$privateKey,[Text.Encoding]::ASCII)}
    $publicKey=($privateKey|& $wg pubkey).Trim()
    if($publicKey -notmatch '^[A-Za-z0-9+/]{43}=$'){throw 'WireGuard 公钥生成失败。'}
    $remote=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'provision-server.sh')).Replace('__PUBLIC_KEY__',$publicKey).Replace('__LISTEN_PORT__',[string]$s.ServerListenPort).Replace('__EXPECTED_IP__',$s.ExpectedIPv4)
    $arguments=@('-p',[string]$s.SSHPort,'-l',$s.SSHUser,'-o','StrictHostKeyChecking=ask','-o','ConnectTimeout=15','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=2','-o','NumberOfPasswordPrompts=1')
    if($s.SSHKeyFile){$arguments+=@('-i',$s.SSHKeyFile)}
    $remoteCommand=if($s.SSHUseSudo){"tr -d '\015' | sudo -n sh -s 2>&1"}else{"tr -d '\015' | sh -s 2>&1"}
    $arguments+=@($s.SSHHost,$remoteCommand)
    Write-Host '接下来由 ssh 在本机询问密码或密钥口令；输入不显示。新主机需先核对主机指纹，再决定是否接受。' -ForegroundColor Cyan
    $log=Join-Path $store 'server-setup.log'
    $savedEncoding=$OutputEncoding;$OutputEncoding=New-Object Text.UTF8Encoding($false)
    try{$remote|& ssh.exe @arguments|Tee-Object -FilePath $log;$exitCode=$LASTEXITCODE}finally{$OutputEncoding=$savedEncoding}
    if($exitCode -ne 0){throw ('SSH/服务器配置失败：'+$exitCode+'。本机运行配置尚未替换。')}
    $output=[IO.File]::ReadAllText($log)
    $clientMatch=[regex]::Match($output,'(?m)^PORTABLE_CLIENT_IP=(10\.203\.77\.\d{1,3})\r?$')
    $serverMatch=[regex]::Match($output,'(?m)^PORTABLE_SERVER_PUBLIC_KEY=([A-Za-z0-9+/]{43}=)\r?$')
    if(!$clientMatch.Success -or !$serverMatch.Success -or !$output.Contains('PORTABLE_SETUP_DONE')){throw '未收到完整的服务器配置结果。'}
    $clientIP=$clientMatch.Groups[1].Value
    if(!(IPv4 $clientIP)){throw '服务器返回了无效的客户端地址。'}
    $conf=Join-Path $store 'VpsHotspotPortable.conf'
    $profile=Join-Path $store 'profile.json'
    $oldConf=if(Test-Path $conf){[IO.File]::ReadAllBytes($conf)}else{$null}
    $oldProfile=if(Test-Path $profile){[IO.File]::ReadAllBytes($profile)}else{$null}
    $current=Get-Service $svc -ErrorAction SilentlyContinue
    if($current){
        Stop-PortableService $svc
        & $wireguard /uninstalltunnelservice VpsHotspotPortable
        if($LASTEXITCODE -ne 0){throw '原便携版服务未能卸载，未替换本机配置。'}
        for($i=0;$i -lt 30;$i++){if(!(Get-Service $svc -ErrorAction SilentlyContinue)){break};Start-Sleep -Milliseconds 500}
        if(Get-Service $svc -ErrorAction SilentlyContinue){throw '原便携版服务仍在注销，请稍后再运行设置。'}
    }
    try{
        $configuration="[Interface]`nPrivateKey = $privateKey`nAddress = $clientIP/24`nMTU = 1280`nTable = off`n`n[Peer]`nPublicKey = $($serverMatch.Groups[1].Value)`nAllowedIPs = 0.0.0.0/0`nEndpoint = $($s.EndpointIPv4):$($s.EndpointPort)`nPersistentKeepalive = 25`n"
        [IO.File]::WriteAllText($conf,$configuration,[Text.Encoding]::ASCII);$configuration=$null;$privateKey=$null
        [pscustomobject]@{EndpointIPv4=$s.EndpointIPv4;ExpectedIPv4=$s.ExpectedIPv4;EndpointPort=$s.EndpointPort;ClientIPv4=$clientIP;DnsIPv4='10.203.77.1';Ssid=$s.Ssid;WifiPassword=$s.WifiPassword}|ConvertTo-Json|Set-Content $profile -Encoding UTF8
        & $wireguard /installtunnelservice $conf
        if($LASTEXITCODE -ne 0){throw '安装专用通道服务失败。'}
        Wait-PortableServiceReady $svc
        Set-Service $svc -StartupType Manual
        Stop-PortableService $svc
    }catch{
        $failed=Get-Service $svc -ErrorAction SilentlyContinue
        if($failed){try{Set-Service $svc -StartupType Manual;Stop-PortableService $svc}catch{}}
        if($oldConf){[IO.File]::WriteAllBytes($conf,$oldConf)}
        if($oldProfile){[IO.File]::WriteAllBytes($profile,$oldProfile)}
        throw
    }
    $endpointRecord=Join-Path $store 'endpoint-route.json'
    if(Test-Path $endpointRecord){
        $record=Get-Content $endpointRecord -Raw|ConvertFrom-Json
        if($record.DestinationPrefix -and ($record.PSObject.Properties.Name -notcontains 'Owned' -or $record.Owned)){Get-NetRoute -DestinationPrefix $record.DestinationPrefix -InterfaceIndex $record.InterfaceIndex -NextHop $record.NextHop -ErrorAction SilentlyContinue|Remove-NetRoute -Confirm:$false}
        Remove-Item -LiteralPath $endpointRecord
    }
    $desktop=[Environment]::GetFolderPath('Desktop');$shell=New-Object -ComObject WScript.Shell
    $shortcut=$shell.CreateShortcut((Join-Path $desktop 'VPS 热点开关（便携版）.lnk'));$shortcut.TargetPath=Join-Path $packageRoot 'Start.cmd';$shortcut.WorkingDirectory=$packageRoot;$shortcut.Save()
    Write-Host '初始化完成，热点保持关闭。日常双击 Start.cmd 或新建的便携版桌面快捷方式。' -ForegroundColor Green
    Write-Host '首次开启后仍须真实手机验证出口、自动 DNS、IPv6 和断线保护。'
    $again=$false
}catch{
    Write-Host $_.Exception.Message -ForegroundColor Red
    $choice=Read-Host 'R 读取文件重试；E 修改配置后重试；O 打开 Settings.txt；Q 退出（以后仍可重开）'
    switch(([string]$choice).ToUpperInvariant()){
        'R'{$again=$true}
        'E'{$forceEdit=$true;$again=$true}
        'O'{Start-Process notepad.exe -ArgumentList ('"'+(Join-Path $packageRoot 'Settings.txt')+'"') -Wait;$again=$true}
        default{$again=$false}
    }
}
}
[void](Read-Host '按回车退出设置；可随时修改文件后再次运行 Settings.cmd')
