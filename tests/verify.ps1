$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$path = Join-Path ([IO.Path]::GetTempPath()) ('wwm-check-' + [Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $path)
$recordPath = Join-Path $path 'records.json'
$checks = 0
function Assert-Check([bool]$ok, [string]$what) {
    if (!$ok) { throw "FAIL $what" }
    $script:checks++
}

function Invoke-Fake([FakeGame]$fake, [int]$method = 1, [string]$interrupt = '') {
    $b = [Wwm.Batch]::new($fake, [string[]]@('TEST1','TEST2'), 0, [Wwm.ActionMode]$method, 1000)
    for ($t=0; $b.Running -and $t -lt 20000; $t+=80) {
        if ($fake.Actions.Contains('paste-TEST1')) {
            if ($interrupt -eq 'stop') { $b.Stop('stop') }
            if ($interrupt -eq 'alt-tab') { $fake.Active = $false }
            if ($interrupt -eq 'popup') { $fake.Current = 'Unknown' }
        }
        $b.Tick($t)
    }
    Assert-Check (!$b.Running) 'must terminate'
    $b
}

try {
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    $paths = @('Recognition.cs','Batch.cs','GameWindow.cs','ActiveCodes.cs','tests\Fixture.cs') | ForEach-Object { Join-Path $root $_ }
    Add-Type -Path $paths -ReferencedAssemblies System.Windows.Forms,System.Drawing,System.Web.Extensions
    . (Join-Path $root 'wwmredeemhelper.ps1') -NoShow -RecordFile $recordPath
    $script:logging = $true
    $launcher = Get-Content -LiteralPath (Join-Path $root 'start.cmd') -Raw
    Assert-Check ($launcher.Contains('%~dp0wwmredeemhelper.ps1')) 'relative launcher path'
    Assert-Check ($form.Text.StartsWith('wwmredeemhelper')) 'project name in title'
    Assert-Check ([Wwm.GameWindow]::LooksLikeGame('燕雲十六聲')) 'traditional title'
    Assert-Check ([Wwm.GameWindow]::LooksLikeGame('燕云十六声')) 'simplified title'
    Assert-Check ([Wwm.GameWindow]::LooksLikeGame('Where Winds Meet')) 'English title'
    Assert-Check (![Wwm.GameWindow]::LooksLikeGame('Notepad')) 'wrong title'
    $flags = [Reflection.BindingFlags]"Static,NonPublic"
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    Assert-Check ([Wwm.GameWindow].GetMethod("IsElevated",$flags).Invoke($null,@([uint32]$PID)) -eq $admin) "detect own rights"
    [void][Wwm.GameWindow].GetMethod("CheckRights",$flags).Invoke($null,@([uint32]$PID))
    $native = [Wwm.GameWindow].GetNestedType('Input',[Reflection.BindingFlags]::NonPublic)
    $expected = if ([IntPtr]::Size -eq 8) { 40 } else { 28 }
    Assert-Check ([Runtime.InteropServices.Marshal]::SizeOf([type]$native) -eq $expected) 'INPUT layout'
    $character = [Wwm.GameWindow].GetMethod('Character',[Reflection.BindingFlags]'Static,NonPublic')
    foreach ($up in $false,$true) {
        $key = $character.Invoke($null, @([char]'X',$up))
        $flags = if ($up) {6} else {4}
        Assert-Check ($key.type -eq 1 -and $key.data.key.scan -eq 88 -and $key.data.key.flags -eq $flags) 'direct character'
    }
    foreach ($wh in @('1280x720','1366x768','1920x1080','2048x1152','2560x1440','3840x2160','3440x1440','1920x1200','1600x900')) {
        $w,$h = [int[]]($wh -split 'x')
        $s = [Math]::Min($w/2048,$h/1152)
        $v = [FakeGame]::Frame($w,$h,'menu',$true,1)
        Assert-Check ($v.Page -eq 'Settings' -and [Math]::Abs($v.Target.X-($w/2+81*$s)) -le 4 -and [Math]::Abs($v.Target.Y-($h/2-228*$s)) -le 4) "menu $wh $($v.Page) $($v.Target)"
        $v = [FakeGame]::Frame($w,$h,'menu',$false,1)
        Assert-Check ($v.Page -eq 'Settings' -and [Math]::Abs($v.Target.X-1105*$s) -le 4) "left menu $wh"
        foreach ($centered in $true,$false) {
            $v = [FakeGame]::Frame($w,$h,"moved",$centered,1)
            $x = if ($centered) { $w/2+76*$s } else { 1100*$s }
            Assert-Check ($v.Page -eq "Settings" -and [Math]::Abs($v.Target.X-$x) -le 6*$s+1) "moved menu $wh $centered $($v.Page) $($v.Target)"
        }
        $empty = [FakeGame]::Frame($w,$h,'empty',$true,1)
        Assert-Check ($empty.Page -eq 'Dialog' -and $empty.Ink -le 12) "empty $wh"
        $typed = [FakeGame]::Frame($w,$h,'text',$true,1)
        Assert-Check ($typed.Page -eq 'Dialog' -and $typed.Ink -ge $empty.Ink+14) "text $wh"
        foreach ($bad in 'black','noKeys','incomplete') {
            Assert-Check ([FakeGame]::Frame($w,$h,$bad,$true,1).Page -eq 'Unknown') "reject $bad $wh"
        }
    }
    foreach ($zoom in 0.8,0.9,1.1,1.25) {
        Assert-Check ([FakeGame]::Frame(1920,1080,'menu',$true,$zoom).Page -eq 'Settings') "scale menu $zoom"
        Assert-Check ([FakeGame]::Frame(1920,1080,'empty',$true,$zoom).Page -eq 'Dialog') "scale modal $zoom"
    }

    $fake = [FakeGame]::new()
    $fake.Current = 'Settings'
    $b = Invoke-Fake $fake
    Assert-Check ($b.Sent -eq 2 -and ($fake.Actions -join ',') -ceq 'open,focus,paste-TEST1,space,open,focus,paste-TEST2,space') 'settings batch'
    $fake = [FakeGame]::new()
    $fake.Current = 'Dialog'
    $b = Invoke-Fake $fake 2
    Assert-Check ($b.Sent -eq 2 -and ($fake.Actions -join ',') -ceq 'focus,paste-TEST1,click,open,focus,paste-TEST2,click') 'dialog batch'
    $fake = [FakeGame]::new()
    $fake.Current = 'Dialog'
    $b = Invoke-Fake $fake 0
    Assert-Check ($b.Position -eq 0 -and ($fake.Actions -join ',') -ceq 'focus,paste-TEST1') 'fill only'
    foreach ($interrupt in 'alt-tab','popup','stop','blocked','no-paste','prefilled','no-dialog','unknown') {
        $fake = [FakeGame]::new()
        $fake.Current = 'Settings'
        if ($interrupt -eq 'no-paste') { $fake.AcceptPaste = $false }
        if ($interrupt -eq 'blocked') { $fake.FailSubmit = $true }
        if ($interrupt -eq 'prefilled') { $fake.Text = 'OLDVALUE' }
        if ($interrupt -eq 'no-dialog') { $fake.AcceptClick = $false }
        if ($interrupt -eq 'unknown') { $fake.Current = 'Unknown' }
        $b = Invoke-Fake $fake 1 $interrupt
        Assert-Check ($b.Sent -eq 0 -and $b.Position -eq 0 -and !$fake.Actions.Contains('space')) $interrupt
        if ($interrupt -eq 'unknown') { Assert-Check ($fake.Actions.Count -eq 0) 'nothing on wrong screen' }
        if ($interrupt -eq 'no-dialog') { Assert-Check ($fake.Actions.Count -eq 1) 'single click only' }
    }

    $fake = [FakeGame]::new()
    $fake.Current = 'Dialog'
    $fake.ReturnToMenu = $false
    $fake.AcceptCancel = $false
    $b = Invoke-Fake $fake
    Assert-Check ($b.Position -eq 1 -and $b.Sent -eq 1 -and ($fake.Actions -join ',') -eq 'focus,paste-TEST1,space,esc') 'unresponsive dialog gets only one Esc and no double-submit'
    . (Join-Path $root 'tests\recovery.ps1')

    $inputBox.Text = "TEST1 TEST2 TEST1" + [Environment]::NewLine + '3. TEST3 其他說明'
    Add-UsedCode 'TEST3'
    Add-UsedCode 'TEST3'
    Set-Queue
    Assert-Check ($list.Items.Count -eq 2 -and $current.Text -ceq 'TEST1') 'queue and skip used'
    Assert-Check (@(Get-UsedCodes).Count -eq 1) 'deduplicate used'
    $fake = [FakeGame]::new()
    $fake.Current = 'Settings'
    $mode.SelectedIndex = 1
    $script:batch = [Wwm.Batch]::new($fake,[string[]]$script:codes,0,[Wwm.ActionMode]$mode.SelectedIndex,1000)
    Set-Running $true
    for ($t=0; $script:running -and $t -lt 20000; $t+=80) { Update-Batch $t }
    Assert-Check (!$script:running -and $script:index -eq 2 -and $startBtn.Enabled) "end queue $($status.Text)"
    Assert-Check ($status.Text -like '*本輪送出 2 組，剩 0 組*') 'show sent and remaining totals'
    Assert-Check (@(Get-Pending).Count -eq 2 -and @(Get-UsedCodes).Count -eq 1) 'sent not used'
    Set-Queue
    Assert-Check ($list.Items.Count -eq 0) 'skip pending'
    Set-Queue $true
    Assert-Check ($list.Items.Count -eq 2 -and $script:review) 'review'
    Move-Next
    Assert-Check (@(Get-Pending).Count -eq 1 -and @(Get-UsedCodes).Count -eq 2) 'confirm one'
    Move-Previous
    Assert-Check ($script:index -eq 0) 'previous'
    $skipSent.Checked = $false
    Set-Queue
    Assert-Check ($script:codes.Count -eq 1 -and $current.Text -ceq 'TEST2') 'retry pending'
    $inputBox.Text = 'OTHER123'
    Assert-Check ($script:dirty) 'stale queue'
    Set-Queue
    Assert-Check (!$script:dirty -and $current.Text -ceq 'OTHER123') 'refresh'
    $mode.SelectedIndex = 4
    Assert-Check (!$direct.Enabled -and !$waitBox.Enabled) 'inspection mode'
    Show-Detection ([FakeGame]::Frame(2048,1152,'empty',$true,1)) '2048 × 1152'
    Assert-Check ($status.Text -like '2048*空白兌換彈窗*') 'empty diagnostic'
    Show-Detection ([FakeGame]::Frame(2048,1152,'menu',$true,1)) '2048 × 1152'
    Assert-Check ($status.Text -like '2048*兌換碼箭頭*') 'menu diagnostic'

    $mode.SelectedIndex = 0
    $fake = [FakeGame]::new()
    $fake.Current = 'Dialog'
    $script:batch = [Wwm.Batch]::new($fake,[string[]]$script:codes,0,[Wwm.ActionMode]::Fill,1000)
    Set-Running $true
    $clock.Restart()
    $timer.Start()
    while ($script:running -and $clock.ElapsedMilliseconds -lt 5000) {
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 15
    }
    Assert-Check (!$script:running -and !$timer.Enabled -and $script:index -eq 0 -and $script:batch.Sent -eq 0) 'live timer'
    Assert-Check (($fake.Actions -join ',') -ceq 'focus,paste-OTHER123') 'timer did not confirm'
    Assert-Check (@(Get-Pending).Count -eq 1 -and @(Get-UsedCodes).Count -eq 2) 'fill did not change history'
    . (Join-Path $root 'tests\records.ps1')
    . (Join-Path $root 'tests\active.ps1')
    . (Join-Path $root 'tests\buttons.ps1')
    Write-Output "$checks checks passed. No real input was sent."
} finally {
    if ($null -ne $form) { $form.Dispose() }
    if ($null -ne $timer) { $timer.Dispose() }
    if ($null -ne $fetchTimer) { $fetchTimer.Dispose() }
    if (Test-Path -LiteralPath $recordPath) { Remove-Item -LiteralPath $recordPath }
    Remove-Item -LiteralPath $path
}
