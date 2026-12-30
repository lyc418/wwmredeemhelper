# Exercise the form's Click events with no desktop input, real hotkeys or game process.
$mockWindow = [Wwm.TargetWindow]::new([IntPtr]11,123,'燕云十六声')
$other = [Wwm.TargetWindow]::new([IntPtr]12,456,'Where Winds Meet Codes - Browser')
$otherGame = [Wwm.TargetWindow]::new([IntPtr]13,789,'Where Winds Meet')
Assert-Check ([Wwm.GameWindow]::PickGame(@($other,$mockWindow)).Handle -eq $mockWindow.Handle) 'exact title before focus'
foreach ($candidates in @(,@($other)) + @(,@($mockWindow,$otherGame))) {
    $failed=$false
    try { [void][Wwm.GameWindow]::PickGame($candidates) } catch { $failed=$true }
    Assert-Check $failed 'do not focus wrong or ambiguous title'
}

function Get-LaunchWindow { return $mockWindow }
function Request-GameFocus($Window) { $script:focusCalls++; return $script:focusWorks }
function Open-GameClient($Window) {
    if ($Window.Handle -ne $mockWindow.Handle) { throw 'wrong window' }
    $script:clientCalls++
    $script:mockGame.Guard()
    return $script:mockGame
}
function Invoke-TestButton([Windows.Forms.Button]$button) {
    if (!$button.Enabled) { throw "disabled button $($button.Text)" }
    $event = $button.GetType().GetMethod('OnClick',[Reflection.BindingFlags]'Instance,NonPublic')
    $event.Invoke($button,@([EventArgs]::Empty))
}
$script:focusCalls=0
$script:clientCalls=0
$script:focusWorks=$true
$script:mockGame=[FakeGame]::new()
$script:mockGame.Current='Dialog'
$mode.SelectedIndex=0
$inputBox.Text='HELLO1'
Assert-Check (!$keys.Checked -and $script:registeredKeys.Count -eq 0) 'no global shortcuts by default'
Invoke-TestButton $runBtn
Assert-Check (!$script:counting -and $script:focusCalls -eq 0 -and $status.Text -like '*重新建立*') 'reject stale queue'
Invoke-TestButton $startBtn
Invoke-TestButton $runBtn
Assert-Check ($script:counting -and $runBtn.Text -eq '5 秒後開始' -and $stopBtn.Enabled -and !$runBtn.Enabled) 'button arms countdown'
Assert-Check (!$inputBox.Enabled -and !$target.Enabled -and !$mode.Enabled -and !$keys.Enabled -and !$fetchBtn.Enabled) 'countdown locks controls'
Update-Countdown 4999
Assert-Check ($runBtn.Text -eq '1 秒後開始' -and $script:clientCalls -eq 0) 'wait full five seconds'
Invoke-TestButton $stopBtn
Update-Countdown 5000
Assert-Check (!$script:counting -and !$script:running -and !$timer.Enabled -and $script:clientCalls -eq 0 -and $runBtn.Enabled) 'cancel prevents delayed start'
Invoke-TestButton $runBtn
Update-Countdown 8500
Assert-Check (!$script:running -and $script:clientCalls -eq 0 -and $status.Text -like '*中斷太久*') 'late timer cancels'
$script:focusWorks=$false
$script:mockGame.Active=$false
Invoke-TestButton $runBtn
Assert-Check ($status.Text -like '*手動切回*') 'manual switch reminder'
Update-Countdown 5000
Assert-Check (!$script:running -and $runBtn.Enabled -and $status.Text -eq 'lost focus' -and !$script:mockGame.Actions.Count) 'wrong focus blocks input'
$script:mockGame.Active=$true
$script:focusWorks=$true
$mode.SelectedIndex=4
$inputBox.Text=''
Invoke-TestButton $startBtn
Invoke-TestButton $runBtn
Update-Countdown 5000
Assert-Check ($status.Text -like '*空白兌換彈窗*' -and !$script:mockGame.Actions.Count -and !$timer.Enabled) 'detect without queue'
$mode.SelectedIndex=1
Invoke-TestButton $runBtn
Assert-Check (!$script:counting -and $status.Text -like '*沒有待處理*') 'empty queue blocked'
$inputBox.Text="HELLO1 HELLO2"
Invoke-TestButton $startBtn
Invoke-TestButton $runBtn
Update-Countdown 5000
Assert-Check ($script:running -and $stopBtn.Enabled -and !$runBtn.Enabled -and $stopBtn.Text -eq '停止') 'batch starts with no hotkey'
Update-Batch 0
Update-Batch 160
Invoke-TestButton $stopBtn
Update-Batch 1000
Assert-Check (!$script:running -and $script:index -eq 0 -and ($script:mockGame.Actions -join ',') -eq 'focus') 'stop before paste'
$script:mockGame=[FakeGame]::new()
$script:mockGame.Current='Settings'
$mode.SelectedIndex=2
Invoke-TestButton $runBtn
Update-Countdown 5000
for ($t=0; $script:running -and $t -lt 20000; $t+=80) { Update-Batch $t }
Assert-Check (!$script:running -and $script:batch.Sent -eq 2 -and $script:index -eq 2) 'button batch completes'
Assert-Check (($script:mockGame.Actions -join ',') -eq 'open,focus,paste-HELLO1,click,open,focus,paste-HELLO2,click') 'batch order'
$mode.SelectedIndex=0
$inputBox.Text='SINGLE123'
Invoke-TestButton $startBtn
$script:mockGame=[FakeGame]::new()
$script:mockGame.Current='Dialog'
$elapsed=[Diagnostics.Stopwatch]::StartNew()
Invoke-TestButton $runBtn
while (($script:counting -or $script:running) -and $elapsed.ElapsedMilliseconds -lt 10000) {
    [Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 12
}
Assert-Check ($elapsed.ElapsedMilliseconds -ge 5000 -and !$script:counting -and !$script:running -and !$timer.Enabled) 'actual countdown timer'
Assert-Check (($script:mockGame.Actions -join ',') -eq 'focus,paste-SINGLE123' -and $runBtn.Enabled -and !$stopBtn.Enabled) 'button fill only'

# Simulate the original interruption and a fresh import using the same pending file.
$skipSent.Checked=$true
$skipUsed.Checked=$true
$mode.SelectedIndex=2
$inputBox.Text=($nine -join [Environment]::NewLine)
Invoke-TestButton $startBtn
$script:mockGame=[FakeGame]::new()
$script:mockGame.Current='Settings'
Invoke-TestButton $runBtn
Update-Countdown 5000
for ($t=0; $script:running -and $t -lt 35000; $t+=80) {
    $script:mockGame.ReturnToMenu=$script:batch.Sent -ne 1
    $script:mockGame.AcceptCancel=$false
    Update-Batch $t
}
Assert-Check (!$script:running -and $status.Text -like '*送出 2 組，剩 7 組*Esc 1 次*') 'stalled after one Esc with totals'
Invoke-TestButton $startBtn
Assert-Check ($script:codes.Count -eq 7 -and $current.Text -eq 'CODE3') 'rebuild skips exactly two pending entries'
$script:mockGame=[FakeGame]::new()
$script:mockGame.Current='Settings'
Invoke-TestButton $runBtn
Update-Countdown 5000
for ($t=0; $script:running -and $t -lt 65000; $t+=80) {
    $script:mockGame.ReturnToMenu=$script:batch.Sent -ne 1
    Update-Batch $t
}
Assert-Check (!$script:running -and $status.Text -like '*送出 7 組，剩 0 組*Esc 1 次*') 'click mode resumes and recovers'
Assert-Check ((@((Get-Pending) | Where-Object {$_ -like 'CODE*'}) -join ',') -ceq ($nine -join ',')) 'each sent code pending exactly once'
$records=Get-Content -LiteralPath $script:diagnosticPath -Raw -Encoding UTF8
Assert-Check ($records -like '*batch Esc after item=2*phase=AfterCancel page=Dialog sent=2 remaining=7 esc=1*' -and $records -notmatch 'CODE[1-9]|HELLO[12]') 'batch log includes phase and counts only'
