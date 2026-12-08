function Wait-PortableServiceReady([string]$name,[int]$timeout=30) {
    $deadline=(Get-Date).AddSeconds($timeout)
    while((Get-Date) -lt $deadline){
        $service=Get-Service -Name $name -ErrorAction SilentlyContinue
        if($service){
            $service.Refresh();$state=$service.Status.ToString()
            if($state -eq 'Running'){return}
            if($state -eq 'Stopped'){
                $detail=Get-CimInstance Win32_Service -Filter ('Name="'+$name+'"') -ErrorAction SilentlyContinue
                if($detail -and $detail.ExitCode -notin @(0,1077)){throw ('专用服务启动后停止；系统退出码 '+$detail.ExitCode+'，服务退出码 '+$detail.ServiceSpecificExitCode+'。')}
            }
        }
        Start-Sleep -Milliseconds 250
    }
    throw ('专用服务在 '+$timeout+' 秒内没有完成启动；未重复执行服务器配置。')
}
function Stop-PortableService([string]$name,[int]$timeout=30) {
    $deadline=(Get-Date).AddSeconds($timeout)
    while((Get-Date) -lt $deadline){
        $service=Get-Service -Name $name -ErrorAction SilentlyContinue
        if(!$service){return}
        $service.Refresh();$state=$service.Status.ToString()
        if($state -eq 'Stopped'){return}
        if($state -in @('Running','Paused') -and $service.CanStop){
            try{$service.Stop()}
            catch{
                $errorCode=0;$errorObject=$_.Exception
                while($errorObject){if($errorObject -is [ComponentModel.Win32Exception]){$errorCode=$errorObject.NativeErrorCode;break};$errorObject=$errorObject.InnerException}
                $service.Refresh()
                if($service.Status.ToString() -eq 'Stopped'){return}
                if($errorCode -notin @(1061,1062) -and $service.Status.ToString() -notin @('StartPending','StopPending','ContinuePending','PausePending')){
                    throw ('停止专用服务失败，Win32 代码 '+$errorCode+'：'+$_.Exception.Message)
                }
            }
        }
        Start-Sleep -Milliseconds 250
    }
    throw ('专用服务未能在 '+$timeout+' 秒内停止；没有强制结束其他进程。')
}
