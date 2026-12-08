function Get-PortableDefaults {
    [ordered]@{SSHHost='';SSHPort=22;SSHUser='root';SSHKeyFile='';SSHUseSudo=$false;EndpointIPv4='';EndpointPort=443;ServerListenPort=443;ExpectedIPv4='';Ssid='VPS-Home-IP';WifiPassword='ChangeMe2026'}
}
function Test-PortableIPv4([string]$value) {
    if($value -notmatch '^\d{1,3}(\.\d{1,3}){3}$'){return $false}
    $ip=$null
    if(![Net.IPAddress]::TryParse($value,[ref]$ip)){return $false}
    return $ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and $ip.ToString() -eq $value
}
function Read-PortableSettings([string]$root,[string]$file='') {
    $map=Get-PortableDefaults
    if($file -and !(Test-Path -LiteralPath $file -PathType Leaf)){throw '指定的导入文件不存在。'}
    if(!$file){$file=Join-Path $root 'Settings.txt';if(!(Test-Path -LiteralPath $file)){$file=Join-Path $root 'Settings.json'}}
    if(!(Test-Path -LiteralPath $file)){return [pscustomobject]$map}
    if([IO.Path]::GetExtension($file) -eq '.json'){
        try{$data=Get-Content -LiteralPath $file -Raw -Encoding UTF8|ConvertFrom-Json}catch{throw 'JSON 格式不正确；可改用 Settings.txt（每行一项，不需要逗号和双引号）。'}
        foreach($p in $data.PSObject.Properties){
            if(!$map.Contains($p.Name)){throw 'JSON 含不支持的配置项；请参照模板，SSH 密码及密钥口令只能在 ssh 窗口输入。'}
            if($p.Value -is [array] -or $p.Value -is [pscustomobject]){throw ('配置项 '+$p.Name+' 必须是单个值。')}
            $map[$p.Name]=$p.Value
        }
    }else{
        $aliases=@{'IP'='SSHHost';'服务器IP'='SSHHost';'SSH地址'='SSHHost';'SSH端口'='SSHPort';'SSH用户名'='SSHUser';'SSH私钥路径'='SSHKeyFile';'免密sudo'='SSHUseSudo';'对端IP'='EndpointIPv4';'公网UDP端口'='EndpointPort';'监听UDP端口'='ServerListenPort';'出口IP'='ExpectedIPv4';'热点名称'='Ssid';'热点密码'='WifiPassword'}
        $seen=@{};$number=0
        foreach($line in [IO.File]::ReadAllLines($file,[Text.Encoding]::UTF8)){
            $number++;$trimmed=$line.Trim();if(!$trimmed -or $trimmed.StartsWith('#') -or $trimmed.StartsWith(';')){continue}
            $split=$line.IndexOf('=');if($split -lt 1){throw ('第 '+$number+' 行应写成 配置项=值。')}
            $key=$line.Substring(0,$split).Trim();$value=$line.Substring($split+1).Trim()
            if($aliases.ContainsKey($key)){$key=$aliases[$key]}
            if(!$map.Contains($key)){throw ('第 '+$number+' 行存在不支持的配置项；请参照模板，不要导入密码或私钥文件。')}
            if($seen.ContainsKey($key)){throw ('第 '+$number+' 行：重复配置项 '+$key)};$seen[$key]=$true
            if($value.Length -ge 2 -and (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'")))){$value=$value.Substring(1,$value.Length-2)}
            $map[$key]=$value
        }
    }
    return [pscustomobject]$map
}
function Complete-PortableDefaults($settings) {
    $defaults=Get-PortableDefaults
    foreach($key in @('SSHPort','SSHUser','SSHUseSudo','EndpointPort','ServerListenPort','Ssid','WifiPassword')){
        if([string]::IsNullOrWhiteSpace([string]$settings.$key)){$settings.$key=$defaults[$key]}
    }
    if(!$settings.EndpointIPv4 -and (Test-PortableIPv4 $settings.SSHHost)){$settings.EndpointIPv4=$settings.SSHHost}
    if(!$settings.ExpectedIPv4 -and (Test-PortableIPv4 $settings.EndpointIPv4)){$settings.ExpectedIPv4=$settings.EndpointIPv4}
    return $settings
}
function Test-PortableSettings($settings) {
    $messages=New-Object 'System.Collections.Generic.List[string]'
    if($settings.SSHHost -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]*$'){$messages.Add('SSHHost：填写 IP、域名或 OpenSSH 连接名，不带 root@。')}
    if($settings.SSHUser -notmatch '^[A-Za-z_][A-Za-z0-9_-]*$'){$messages.Add('SSHUser：用户名格式不正确。')}
    foreach($key in @('SSHPort','EndpointPort','ServerListenPort')){
        $port=0;if(![int]::TryParse([string]$settings.$key,[ref]$port) -or $port -lt 1 -or $port -gt 65535){$messages.Add($key+'：端口应是 1～65535 的整数。')}else{$settings.$key=$port}
    }
    foreach($key in @('EndpointIPv4','ExpectedIPv4')){if(!(Test-PortableIPv4 ([string]$settings.$key))){$messages.Add($key+'：填写完整的四段十进制 IPv4。')}}
    $boolean=([string]$settings.SSHUseSudo).ToLowerInvariant()
    if($boolean -in @('true','1','yes','是')){$settings.SSHUseSudo=$true}
    elseif($boolean -in @('false','0','no','否')){$settings.SSHUseSudo=$false}
    else{$messages.Add('SSHUseSudo：填写 true 或 false。')}
    if([Text.Encoding]::UTF8.GetByteCount([string]$settings.Ssid) -lt 1 -or [Text.Encoding]::UTF8.GetByteCount([string]$settings.Ssid) -gt 32 -or $settings.Ssid -match '[\x00-\x1f\x7f]'){$messages.Add('Ssid：热点名称应为 1～32 UTF-8 字节，不含换行。')}
    if(([string]$settings.WifiPassword).Length -lt 8 -or ([string]$settings.WifiPassword).Length -gt 63 -or $settings.WifiPassword -notmatch '^[\x20-\x7e]+$'){$messages.Add('WifiPassword：使用 8～63 个 ASCII 字符。')}
    if($settings.SSHKeyFile){
        $path=[Environment]::ExpandEnvironmentVariables([string]$settings.SSHKeyFile)
        if($path.StartsWith('~\') -or $path.StartsWith('~/')){$path=Join-Path $env:USERPROFILE $path.Substring(2)}
        if(!(Test-Path -LiteralPath $path -PathType Leaf)){$messages.Add('SSHKeyFile：私钥文件不存在；密码登录时请留空。')}
        elseif([IO.Path]::GetExtension($path) -eq '.pub'){$messages.Add('SSHKeyFile：请选择私钥文件，而非 .pub 公钥文件。')}
        else{$settings.SSHKeyFile=(Resolve-Path -LiteralPath $path).Path}
    }
    return $messages.ToArray()
}
function Save-PortableSettings($settings,[string]$root) {
    $lines=@('# 可用记事本编辑；每行 配置项=值；保存为 UTF-8。','# 不要填写 SSH 密码或密钥口令，登录时由 ssh 单独询问。','# 修改后重新运行 Settings.cmd 应用；Settings.txt 优先于 Settings.json。','# 对端/出口留空时，会根据 SSH IPv4 建议默认值；地址不同请分别填写并核对。')
    foreach($key in (Get-PortableDefaults).Keys){$value=[string]$settings.$key;if($value.StartsWith(' ') -or $value.EndsWith(' ')){$value='"'+$value+'"'};$lines+=($key+'='+$value)}
    [IO.File]::WriteAllLines((Join-Path $root 'Settings.txt'),$lines,(New-Object Text.UTF8Encoding($true)))
    $settings|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $root 'Settings.json') -Encoding UTF8
}
function Show-PortableSettings($settings) {
    $i=0
    foreach($key in (Get-PortableDefaults).Keys){
        $i++;$value=[string]$settings.$key
        if($key -eq 'WifiPassword' -and $value){$value='********（'+$value.Length+' 字符）'}
        Write-Host ('{0,2}. {1} = {2}' -f $i,$key,$value)
    }
}
function Edit-PortableSettings($settings) {
    $keys=@((Get-PortableDefaults).Keys)
    while($true){
        Show-PortableSettings $settings
        $selection=Read-Host '输入要修改的编号；A 逐项修改；直接回车完成修改'
        if(!$selection){return $settings}
        $selected=@();$n=0
        if($selection -eq 'A'){$selected=$keys}
        elseif([int]::TryParse($selection,[ref]$n) -and $n -ge 1 -and $n -le $keys.Count){$selected=@($keys[$n-1])}
        else{Write-Host '请输入列表中的编号或 A。' -ForegroundColor Yellow;continue}
        foreach($key in $selected){
            $current=if($key -eq 'WifiPassword'){'已隐藏'}else{[string]$settings.$key}
            $value=Read-Host ($key+' ['+$current+']；回车保留，输入 ! 清空')
            if($value -eq '!'){$settings.$key=''}elseif($value -ne ''){$settings.$key=$value.Trim()}
        }
    }
}
function Get-PortableSettingsInteractive([string]$root,[string]$file='',[switch]$EditImmediately) {
    $draft=$null
    :settingsLoop while($true){
        if(!$draft){
            try{$draft=Read-PortableSettings $root $file}catch{
                Write-Host $_.Exception.Message -ForegroundColor Red
                $action=Read-Host 'E 打开文本修正后重新读取；Q 退出'
                if($action -ne 'E'){return $null}
                $target=if($file){$file}else{Join-Path $root 'Settings.txt'}
                Start-Process notepad.exe -ArgumentList ('"'+$target+'"') -Wait;continue
            }
        }
        if($EditImmediately){$draft=Edit-PortableSettings $draft;$EditImmediately=$false}
        $draft=Complete-PortableDefaults $draft
        Write-Host '请核对配置：以下地址会用于连接 VPS；此时尚未安装或修改网络。' -ForegroundColor Cyan
        Show-PortableSettings $draft
        $action=Read-Host '回车验证并应用；E 修改编号；R 从文件重读；O 用记事本编辑；Q 退出'
        switch(([string]$action).ToUpperInvariant()){
            'Q'{return $null}
            'E'{$draft=Edit-PortableSettings $draft;continue settingsLoop}
            'R'{$draft=$null;continue settingsLoop}
            'O'{$target=if($file){$file}else{Join-Path $root 'Settings.txt'};Start-Process notepad.exe -ArgumentList ('"'+$target+'"') -Wait;$draft=$null;continue settingsLoop}
            ''{}
            default{Write-Host '请选择回车、E、R、O 或 Q。' -ForegroundColor Yellow;continue settingsLoop}
        }
        $errors=@(Test-PortableSettings $draft)
        if($errors.Count){$errors|ForEach-Object {Write-Host $_ -ForegroundColor Red};$EditImmediately=$true;continue}
        Save-PortableSettings $draft $root
        return $draft
    }
}
