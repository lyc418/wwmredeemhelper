param(
    [switch]$NoShow,
    [string]$RecordFile = (Join-Path $PSScriptRoot 'wwmredeemhelper.json')
)

$ErrorActionPreference = 'Stop'
$SeedFile = Join-Path $PSScriptRoot 'data\active-seed.txt'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
try {
    if (-not ('Wwm.Batch' -as [type])) {
        $sources = @('Recognition.cs', 'GameWindow.cs', 'Batch.cs', 'ActiveCodes.cs') | ForEach-Object { Join-Path $PSScriptRoot $_ }
        Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing,System.Web.Extensions -Path $sources
    }
} catch {
    if ($NoShow) { throw }
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'無法啟動，請檢查程式檔是否齊全')
    exit 1
}

$script:codes = @()
$script:index = -1
$script:logging = !$NoShow
$script:logLimit = 300

function Write-Diagnostic([string]$Event) {
    if (!$script:logging) { return }
    try {
        $records = Read-Records
        $records.log = @(@($records.log) + "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Event" | Select-Object -Last $script:logLimit)
        Save-Records $records
    } catch { } # An unwritable log must never interrupt a batch.
}

# 從貼上的文字抓兌換碼：整行都是碼就全拿；夾雜說明文字的行只看第一個詞。
function Get-Codes([string]$Text) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($line in ($Text -split '\r?\n')) {
        $line = ($line -replace '^\s*(?:\d{1,3}[.)、]\s*|[-*•·]\s*)+', '').Trim()
        $tokens = @($line -split '[\s,，、;；|]+' | Where-Object { $_ })
        if ($tokens.Count -eq 0) { continue }
        $looksLikeCode = { param($t) $t -cmatch '^[A-Za-z0-9]{5,}$' -and ($t -cmatch '[0-9]' -or $t -cmatch '[A-Z].*[A-Z]') -and $t -match '[A-Za-z]' }
        if ($tokens.Count -eq 1) {
            $found = @($tokens | Where-Object { $_ -match '^[A-Za-z0-9]{4,}$' })
        } elseif (@($tokens | Where-Object { -not (& $looksLikeCode $_) }).Count -eq 0) {
            $found = $tokens
        } else {
            $first = $tokens[0] -replace '[:：(（].*$', ''
            $found = @($first | Where-Object { & $looksLikeCode $_ })
        }
        foreach ($c in $found) { if ($seen.Add($c)) { $c } }
    }
}

function Read-Records {
    $records = [ordered]@{ used = @(); sent = @(); active = $null; log = @() }
    if (!(Test-Path -LiteralPath $RecordFile)) { return $records }
    $text = [IO.File]::ReadAllText($RecordFile)
    try { $data = ConvertFrom-Json $text } catch { $data = $null }
    if ($data -isnot [Management.Automation.PSCustomObject]) {
        throw "紀錄檔 $(Split-Path -Leaf $RecordFile) 內容損壞，程式沒有改動它。請修正內容，或將它改名後重新啟動。"
    }
    foreach ($name in 'used','sent','log') { $records[$name] = @($data.$name | Where-Object { $_ }) }
    if ($data.active) { $records.active = [ordered]@{ date = $data.active.date; codes = @($data.active.codes) } }
    $records
}

function Save-Records($Records) {
    foreach ($name in 'used','sent','log') { $Records[$name] = [string[]]@($Records[$name]) }
    $temp = "$RecordFile.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temp,(ConvertTo-Json $Records -Depth 5),[Text.UTF8Encoding]::new($false))
        for ($try = 1; ; $try++) {
            try {
                if ([IO.File]::Exists($RecordFile)) { [IO.File]::Replace($temp,$RecordFile,[NullString]::Value) }
                else { [IO.File]::Move($temp,$RecordFile) }
                break
            } catch {
                # A virus scanner or sync client may hold the file for a moment.
                if ($try -ge 5) { throw }
                Start-Sleep -Milliseconds 40
            }
        }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Import-OldRecords {
    if (Test-Path -LiteralPath $RecordFile) { return }
    $folder = Split-Path -Parent $RecordFile
    $records = Read-Records
    foreach ($pair in @('used','used-codes.txt'),@('sent','sent-codes.txt')) {
        $old = Join-Path $folder $pair[1]
        if (Test-Path -LiteralPath $old) {
            $records[$pair[0]] = @([IO.File]::ReadAllLines($old) | ForEach-Object { $_.Trim() } | Where-Object { $_ -cmatch '^[A-Za-z0-9]{4,}$' })
        }
    }
    $old = Join-Path $folder 'active-cache.txt'
    if (Test-Path -LiteralPath $old) {
        try {
            $data = [Wwm.ActiveCodes]::Load($old)
            $records.active = [ordered]@{ date = $data.Date; codes = $data.Codes }
        } catch { }
    }
    if ($records.used.Count -or $records.sent.Count -or $records.active) { Save-Records $records }
}

function Get-UsedCodes { @((Read-Records).used) }

function Add-UsedCode([string]$Code) {
    $records = Read-Records
    if ($records.used -cnotcontains $Code) {
        $records.used += $Code
        Save-Records $records
    }
}

function Get-Pending {
    $records = Read-Records
    $records.sent | Where-Object { $_ -cmatch '^[A-Za-z0-9]{4,}$' -and $records.used -cnotcontains $_ }
}

function Add-Sent([string]$Code) {
    $records = Read-Records
    if ($records.sent -cnotcontains $Code) {
        $records.sent += $Code
        Save-Records $records
    }
}

try {
    Import-OldRecords
    [void](Read-Records)
} catch {
    if ($NoShow) { throw }
    [void][Windows.Forms.MessageBox]::Show($_.Exception.GetBaseException().Message,'無法讀取紀錄檔')
    exit 1
}

[Wwm.HotkeyForm]::UseDevicePixels()
[Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object Wwm.HotkeyForm
$form.Text = 'wwmredeemhelper ｜ 燕雲十六聲兌換碼助手'
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.AutoScaleMode = 'None'
$form.AutoScroll = $true
$form.Font = New-Object Drawing.Font('Microsoft JhengHei UI', 10)
$form.BackColor = [Drawing.Color]::FromArgb(246,248,247)
$form.ForeColor = [Drawing.Color]::FromArgb(27,45,49)
$green = [Drawing.Color]::FromArgb(22,98,89)
$muted = [Drawing.Color]::FromArgb(74,94,101)
$graphics = $form.CreateGraphics()
$scale = $graphics.DpiX / 96
$graphics.Dispose()
function Measure-Px([int]$v) { [int][Math]::Round($v * $scale) }
$area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$height = [Math]::Min((Measure-Px 654), $area.Height - (Measure-Px 54))
$width = (Measure-Px 510)
if ($height -lt (Measure-Px 654)) { $width += [Windows.Forms.SystemInformation]::VerticalScrollBarWidth }
$form.ClientSize = New-Object Drawing.Size($width, $height)

function Add-Control($Type, $X, $Y, $W, $H, $Text) {
    $c = New-Object "System.Windows.Forms.$Type"
    $c.SetBounds((Measure-Px $X), (Measure-Px $Y), (Measure-Px $W), (Measure-Px $H))
    $c.Text = $Text
    if ($Type -eq 'Button') {
        $c.FlatStyle = 'Flat'
        $c.BackColor = [Drawing.Color]::White
        $c.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(197,208,208)
        $c.Cursor = 'Hand'
    }
    if ($Type -eq 'Label') { $c.TextAlign = 'MiddleLeft' }
    $form.Controls.Add($c)
    $c
}

$title = Add-Control Label 18 9 163 27 '1   匯入或貼上兌換碼'
$title.ForeColor = $green
$title.Font = New-Object Drawing.Font($form.Font, [Drawing.FontStyle]::Bold)
$cacheBtn = Add-Control Button 185 6 117 32 '載入快取'
$fetchBtn = Add-Control Button 310 6 182 32 '抓取 Active'
$fetchBtn.ForeColor = [Drawing.Color]::White
$fetchBtn.BackColor = $green
$fetchBtn.FlatAppearance.BorderSize = 0
$inputBox = Add-Control TextBox 18 45 474 89 ''
$inputBox.Multiline = $true
$inputBox.Height = Measure-Px 89
$inputBox.ScrollBars = 'Vertical'
$inputBox.MaxLength = 0
$skipUsed = Add-Control CheckBox 18 143 149 28 '略過已使用'
$skipSent = Add-Control CheckBox 170 143 162 28 '略過待核對'
$skipUsed.Checked = $skipSent.Checked = $true
$startBtn = Add-Control Button 346 140 146 34 '建立佇列'
$startBtn.ForeColor = $green

$section = Add-Control Label 18 185 130 26 '2   選擇操作'
$section.ForeColor = $green
$section.Font = $title.Font
$direct = Add-Control CheckBox 245 184 247 28 '直接輸入文字（不用剪貼簿）'
$mode = Add-Control ComboBox 18 218 304 28 ''
$mode.DropDownStyle = 'DropDownList'
$mode.Items.AddRange([object[]]@('只填目前一組，不送出','整批填入，按 Space 確認','整批填入，點擊「確認」','手動操作，只複製到剪貼簿','只辨識畫面，不點擊或輸入'))
$mode.SelectedIndex = 0
$null = Add-Control Label 332 218 76 26 '間隔 (秒)'
$waitBox = Add-Control NumericUpDown 412 218 80 28 ''
$waitBox.Minimum = 1
$waitBox.Maximum = 60
$waitBox.Value = 3
$waitBox.Enabled = $false
$null = Add-Control Label 18 253 74 26 '遊戲視窗'
$target = Add-Control ComboBox 100 253 392 28 ''
$target.DropDownStyle = 'DropDownList'
$autoText = '自動比對「燕雲十六聲」或 Where Winds Meet'
$null = $target.Items.Add($autoText)
$target.SelectedIndex = 0
$runBtn = Add-Control Button 18 289 170 43 '開始填入'
$runBtn.Font = $title.Font
$runBtn.FlatAppearance.BorderSize = 0
$runBtn.BackColor = $green
$runBtn.ForeColor = [Drawing.Color]::White
$stopBtn = Add-Control Button 196 289 82 43 '停止'
$stopBtn.Enabled = $false
$stopBtn.ForeColor = [Drawing.Color]::Firebrick
$help = Add-Control Label 290 285 202 50 "按下後倒數 5 秒並切回遊戲。`n請先開啟兌換碼頁面。"
$help.ForeColor = $muted

$positionLabel = Add-Control Label 18 342 134 34 '目前  0 / 0'
$current = Add-Control Label 152 342 340 34 '尚未建立佇列'
$current.Font = New-Object Drawing.Font('Consolas', 15, [Drawing.FontStyle]::Bold)
$current.AutoEllipsis = $true
$current.ForeColor = $green
$list = Add-Control ListBox 18 382 474 115 ''
$list.IntegralHeight = $false
$list.Height = Measure-Px 115
$list.HorizontalScrollbar = $true
$prevBtn = Add-Control Button 18 506 122 34 '上一組'
$copyBtn = Add-Control Button 148 506 146 34 '複製目前這組'
$nextBtn = Add-Control Button 302 506 190 34 '標為已使用、下一組'
$reviewBtn = Add-Control Button 18 550 159 32 '載入待核對'
$keys = Add-Control CheckBox 195 549 297 34 '啟用快捷鍵 F7 至 F10（選用）'
$keys.Checked = $false
$status = Add-Control Label 18 591 474 53 '按「抓取 Active」從 WWM Tools 匯入並建立佇列，或自行貼上兌換碼。'
$status.BackColor = [Drawing.Color]::FromArgb(227,238,235)
$status.Padding = New-Object Windows.Forms.Padding((Measure-Px 8),0,(Measure-Px 8),0)
$status.AutoEllipsis = $true
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 80
$fetchTimer = New-Object Windows.Forms.Timer
$fetchTimer.Interval = 160
$script:fetch = $null
$script:cancelFetch = $false
$clock = New-Object Diagnostics.Stopwatch
$script:batch = $null
$script:running = $false
$script:counting = $false
$script:launchTarget = $null
$script:registeredKeys = @()
$script:delayMs = 5000
$script:review = $false
$script:dirty = $false

function Show-Status([string]$Message, [bool]$Problem = $false) {
    $status.Text = $Message
    $status.ForeColor = if ($Problem) { [Drawing.Color]::Firebrick } else { $green }
}

function Copy-Current {
    if ($script:index -lt 0 -or $script:index -ge $script:codes.Count) { return }
    try {
        [Windows.Forms.Clipboard]::SetDataObject($script:codes[$script:index], $true, 5, 40)
        Show-Status '已複製。手動貼上並確認成功後，點「標為已使用」。'
    } catch { Show-Status '剪貼簿被占用，請按「複製目前這組」重試。' $true }
}

function Set-Current([int]$i, [bool]$Manual = $true) {
    if (!$script:codes.Count) { return }
    $script:index = [Math]::Max(0, [Math]::Min($i, $script:codes.Count))
    $done = $script:index -eq $script:codes.Count
    $n = if ($done) { $script:index } else { $script:index + 1 }
    $positionLabel.Text = "目前  $n / $($script:codes.Count)"
    if ($done) {
        $current.Text = '已到末尾'
        $list.ClearSelected()
        Show-Status '已到佇列末尾。'
        return
    }
    $current.Text = $script:codes[$script:index]
    $list.SelectedIndex = $script:index
    if ($script:review) { Show-Status '核對清單。請選取已兌換的碼，點「標為已使用」。' }
    elseif ($Manual -and $mode.SelectedIndex -eq 3) { Copy-Current }
    else { Show-Status '佇列就緒。請先在遊戲開啟兌換碼頁面，再回來按開始。' }
}

function Set-Queue([bool]$Review = $false, [string]$ImportText = '') {
    if ($script:running) { return }
    if ($Review) {
        $queue = @(Get-Pending)
    } else {
        $text = if ($ImportText) { $ImportText } else { $inputBox.Text }
        $all = @(Get-Codes $text)
        $used = @(if ($skipUsed.Checked) { Get-UsedCodes })
        $pending = @(if ($skipSent.Checked) { Get-Pending })
        $queue = @($all | Where-Object { $used -cnotcontains $_ -and $pending -cnotcontains $_ })
    }
    if ($ImportText) {
        $inputBox.SelectAll()
        $inputBox.SelectedText = $ImportText
        $inputBox.SelectionStart = 0
        $inputBox.ScrollToCaret()
    }
    $script:codes = $queue
    $script:review = $Review
    $script:dirty = $false
    $script:index = -1
    $list.Items.Clear()
    $current.Text = ''
    $positionLabel.Text = '目前  0 / 0'
    if (!$script:codes.Count) {
        if ($Review) { Show-Status '目前沒有待核對的兌換碼。' }
        elseif ($all.Count) { Show-Status '已全部略過。要重試可取消上方的略過選項，再建立佇列。' }
        else { Show-Status '找不到兌換碼，請每行放一組英數字。' $true }
        return
    }
    $list.Items.AddRange([object[]]$script:codes)
    Set-Current 0
}

function Move-Next {
    if ($script:running -or $script:index -lt 0 -or $script:index -ge $script:codes.Count) { return }
    try {
        Add-UsedCode $script:codes[$script:index]
        Set-Current ($script:index + 1)
    } catch { Show-Status "無法寫入已使用紀錄。$($_.Exception.Message)" $true }
}

function Move-Previous {
    if (!$script:running -and $script:index -gt 0) { Set-Current ($script:index - 1) }
}

function Update-Controls {
    $active = $script:running -or $script:counting -or $null -ne $script:fetch
    foreach ($control in @($startBtn,$inputBox,$list,$prevBtn,$nextBtn,$copyBtn,$skipUsed,$skipSent,$mode,$target,$reviewBtn,$cacheBtn,$keys,$runBtn)) {
        $control.Enabled = !$Active
    }
    $runBtn.Text = if ($script:running) { '執行中' } elseif ($script:counting) { '準備中' } else {
        @('開始填入','開始整批兌換','開始整批兌換','複製目前這組','開始辨識')[$mode.SelectedIndex]
    }
    $stopBtn.Text = if ($script:counting) { '取消' } else { '停止' }
    $stopBtn.Enabled = $script:running -or $script:counting
    $stopBtn.BackColor = if ($stopBtn.Enabled) { [Drawing.Color]::MistyRose } else { [Drawing.Color]::White }
    $fetchBtn.Enabled = !$script:running -and !$script:counting -and !$script:cancelFetch
    $fetchBtn.Text = if ($null -ne $script:fetch) { '取消抓取' } else { '抓取 Active' }
    $waitBox.Enabled = !$Active -and $mode.SelectedIndex -in 1,2
    $direct.Enabled = !$Active -and $mode.SelectedIndex -in 0,1,2
}

function Set-Running([bool]$Active) {
    $script:running = $Active
    Update-Controls
}

function Get-ActiveCache {
    $saved = (Read-Records).active
    if ($saved) { return [Wwm.ActiveCodes]::Restore($saved.date,[string[]]$saved.codes) }
    return [Wwm.ActiveCodes]::Load($SeedFile)
}

function Save-ActiveCache([Wwm.ActiveCodes]$Data) {
    $records = Read-Records
    $records.active = [ordered]@{ date = $Data.Date; codes = $Data.Codes }
    Save-Records $records
}

function Import-Active([Wwm.ActiveCodes]$Data, [bool]$Live) {
    if ($script:running) { return }
    Set-Queue $false ($Data.Codes -join [Environment]::NewLine)
    $source = if ($Live) { '連線' } else { '快取' }
    $n = $Data.Codes.Length
    $queued = $script:codes.Count
    $summary = "$source $($Data.Date) ｜ Active $n 組，略過 $($n-$queued) 組，佇列 $queued 組。"
    Write-Diagnostic "import $summary"
    if ($Live) {
        try { Save-ActiveCache $Data }
        catch {
            Write-Diagnostic "cache write failed $($_.Exception.GetBaseException().GetType().Name)"
            Show-Status "$summary 快取寫入失敗。" $true
            return
        }
    }
    Show-Status $summary
}

function Stop-Fetch {
    if ($null -eq $script:fetch) { return }
    $script:cancelFetch = $true
    $script:fetch.Cancel()
    Update-Controls
    Show-Status '取消抓取中…'
}

function Start-Fetch {
    if ($script:running) { return }
    if ($null -ne $script:fetch) { Stop-Fetch; return }
    try {
        $script:fetch = [Wwm.ActiveFetch]::new()
        Update-Controls
        Show-Status '正在從 wwmtools.com 下載 Active 清單，點「取消抓取」可中止。'
        $fetchTimer.Start()
    } catch { Show-Status $_.Exception.GetBaseException().Message $true }
}

function Update-Fetch {
    if ($null -eq $script:fetch) { return }
    if (!$script:fetch.Work.IsCompleted) {
        if (!$script:cancelFetch -and $script:fetch.Progress) { Show-Status $script:fetch.Progress }
        return
    }
    $fetchTimer.Stop()
    $job = $script:fetch
    $script:fetch = $null
    try {
        if ($script:cancelFetch) {
            Write-Diagnostic 'fetch cancelled'
            Show-Status '已取消抓取，原清單未變。'
            return
        }
        if ($job.Work.IsFaulted) {
            $problem = $job.Work.Exception.GetBaseException()
            Write-Diagnostic "fetch failed $($problem.GetType().Name) $($job.Details)"
            if (!$inputBox.TextLength -and !$script:codes.Count -and !$script:review -and $mode.SelectedIndex -ne 3) {
                try {
                    $fallback = Get-ActiveCache
                    Import-Active $fallback $false
                    Show-Status "抓取失敗，已改用$($status.Text) 原因已寫入紀錄檔。" $true
                    return
                } catch {
                    Write-Diagnostic "fallback failed $($_.Exception.GetBaseException().GetType().Name)"
                }
            }
            Show-Status "抓取失敗，保留原清單。可按「載入快取」。$($problem.Message)" $true
            return
        }
        Write-Diagnostic "fetch complete $($job.Details)"
        Import-Active $job.Work.Result $true
    } catch {
        Write-Diagnostic "import failed $($_.Exception.GetBaseException().GetType().Name)"
        Show-Status "匯入失敗。$($_.Exception.GetBaseException().Message)" $true
    } finally {
        $script:cancelFetch = $false
        Update-Controls
    }
}

function Stop-Batch([string]$Reason, [string]$LogReason = $Reason) {
    $timer.Stop()
    $clock.Stop()
    if ($script:counting) {
        $script:counting = $false
        $script:launchTarget = $null
        Update-Controls
        Show-Status '已取消倒數，沒有輸入或送出兌換碼。'
        return
    }
    if ($script:running) {
        $script:batch.Stop($Reason)
        Set-Running $false
        $count = $script:batch.Sent
        $left = $script:codes.Count - $script:batch.Position
        $escapes = $script:batch.CancelledDialogs
        Write-Diagnostic "batch stop phase=$($script:batch.Phase) page=$($script:batch.LastPage) sent=$count remaining=$left esc=$escapes $LogReason"
        if ($count -gt 0) { $Reason += " 本輪送出 $count 組，剩 $left 組，按 Esc $escapes 次。" }
        Show-Status $Reason
        if (!$NoShow) { [System.Media.SystemSounds]::Asterisk.Play() }
    }
}

function Show-Detection([Wwm.View]$View, [string]$Resolution) {
    switch ($View.Page) {
        'Settings' { Show-Status "$Resolution　已辨識設定頁的兌換碼箭頭。未操作。" }
        'Dialog' {
            if ($View.Ink -gt 12) { Show-Status "$Resolution　已辨識兌換彈窗，請清空輸入欄。" $true }
            else { Show-Status "$Resolution　已辨識空白兌換彈窗。未操作。" }
        }
        default { Show-Status "$Resolution　無法辨識。請開啟空白兌換彈窗，確認沒有遮擋。" $true }
    }
}

function Assert-Ready {
    if ($mode.SelectedIndex -eq 4) { return }
    if ($script:review) { throw '目前為核對清單。請按「建立佇列」再開始。' }
    if ($script:dirty) { throw '輸入或略過選項已更動，請重新建立佇列。' }
    if ($script:index -lt 0 -or $script:index -ge $script:codes.Count) { throw '沒有待處理的項目。請先抓取 Active、載入快取或建立佇列。' }
}

function Get-LaunchWindow {
    if ($target.SelectedIndex -gt 0) { return $target.SelectedItem }
    return [Wwm.GameWindow]::PickGame([Wwm.GameWindow]::Choices())
}

function Request-GameFocus($Window) {
    return [Wwm.GameWindow]::TryFocus($Window)
}

function Open-GameClient($Window) {
    $client = [Wwm.GameWindow]::new($Window)
    $client.DirectInput = $direct.Checked
    return $client
}

function Start-Batch($Window) {
    try {
        Assert-Ready
        if ($mode.SelectedIndex -eq 3) { Copy-Current; return }
        $game = Open-GameClient $Window
        if ($mode.SelectedIndex -eq 4) {
            Show-Detection $game.Observe() $game.Resolution
            return
        }
        $script:batch = [Wwm.Batch]::new($game,[string[]]$script:codes,$script:index,[Wwm.ActionMode]$mode.SelectedIndex,([int]$waitBox.Value * 1000))
        Write-Diagnostic "batch start mode=$($mode.SelectedIndex) remaining=$($script:codes.Count-$script:index) interval=$($waitBox.Value)"
        Set-Running $true
        $clock.Restart()
        $timer.Start()
        Show-Status '處理中，切離遊戲或按「停止」即可中止。'
    } catch {
        Show-Status $_.Exception.GetBaseException().Message $true
        if (!$NoShow) { [System.Media.SystemSounds]::Hand.Play() }
    }
}

function Update-Countdown([long]$Now = $clock.ElapsedMilliseconds) {
    if (!$script:counting) { return }
    if ($Now -lt $script:delayMs) {
        $left = [Math]::Ceiling(($script:delayMs - $Now) / 1000.0)
        $runBtn.Text = "$left 秒後開始"
        Show-Status "$left 秒後開始。$script:focusHint"
        return
    }
    $window = $script:launchTarget
    $script:launchTarget = $null
    $script:counting = $false
    $timer.Stop()
    $clock.Stop()
    Update-Controls
    if ($Now -gt $script:delayMs + 2000) {
        Show-Status '倒數中斷太久，已取消。請重新開始。' $true
        return
    }
    Start-Batch $window
}

function Start-FromButton {
    if ($script:running -or $script:counting -or $null -ne $script:fetch) { return }
    try {
        Assert-Ready
        if ($mode.SelectedIndex -eq 3) { Copy-Current; return }
        $window = Get-LaunchWindow
        $focused = Request-GameFocus $window
        $script:focusHint = if ($focused) { '請讓遊戲留在前景。需要中止時，切回工具按「取消」。' }
                            else { '未能自動切換，請手動切回遊戲並放開滑鼠和 Alt 鍵。' }
        $script:launchTarget = $window
        $script:counting = $true
        Update-Controls
        $clock.Restart()
        Update-Countdown 0
        $timer.Start()
    } catch {
        $reason = $_.Exception.GetBaseException().Message
        if ($script:counting) { Stop-Batch '已取消' }
        Show-Status $reason $true
    }
}

function Update-Batch([long]$Now = $clock.ElapsedMilliseconds) {
    if (!$script:running) { return }
    try {
        $before = $script:batch.Position
        $escapes = $script:batch.CancelledDialogs
        $script:batch.Tick($Now)
        if ($script:batch.CancelledDialogs -gt $escapes) {
            Write-Diagnostic "batch Esc after item=$($script:batch.Position) page=$($script:batch.LastPage)"
        }
        if ($script:batch.Position -gt $before) {
            $sentCode = $script:codes[$before]
            Set-Current $script:batch.Position $false
            Add-Sent $sentCode
        }
        if (!$script:batch.Running) { Stop-Batch $script:batch.Message }
        else { Show-Status $script:batch.Message }
    } catch {
        Stop-Batch "已停止，請核對本組與紀錄檔。$($_.Exception.GetBaseException().Message)" "update error $($_.Exception.GetBaseException().GetType().Name)"
    }
}

function Set-Dirty {
    if ($script:index -ge 0 -and !$script:review) {
        $script:dirty = $true
        Show-Status '清單設定已改動。請按「建立佇列」再執行。' $true
    }
}

$timer.Add_Tick({ if ($script:counting) { Update-Countdown } else { Update-Batch } })
$runBtn.Add_Click({ Start-FromButton })
$stopBtn.Add_Click({ Stop-Batch '已手動停止。請確認遊戲狀態後再繼續。' })
$fetchTimer.Add_Tick({ Update-Fetch })
$fetchBtn.Add_Click({ Start-Fetch })
$cacheBtn.Add_Click({
    try { Import-Active (Get-ActiveCache) $false }
    catch { Show-Status '快取不存在或內容不完整，請按「抓取 Active」更新。' $true }
})
$inputBox.Add_TextChanged({ Set-Dirty })
$skipUsed.Add_CheckedChanged({ Set-Dirty })
$skipSent.Add_CheckedChanged({ Set-Dirty })
$startBtn.Add_Click({ try { Set-Queue } catch { Show-Status $_.Exception.Message $true } })
$reviewBtn.Add_Click({ try { Set-Queue $true } catch { Show-Status $_.Exception.Message $true } })
$nextBtn.Add_Click({ Move-Next })
$prevBtn.Add_Click({ Move-Previous })
$copyBtn.Add_Click({ Copy-Current })
$list.Add_Click({ if (!$script:running -and $list.SelectedIndex -ge 0) { Set-Current $list.SelectedIndex } })
$mode.Add_SelectedIndexChanged({
    Update-Controls
    $help.Text = "按下後倒數 5 秒並切回遊戲。`n請先開啟兌換碼頁面。"
    if ($mode.SelectedIndex -eq 3) {
        $help.Text = "手動模式只複製兌換碼。`n不會切換視窗。"
        Copy-Current
    }
    elseif ($mode.SelectedIndex -eq 4) { Show-Status '點「開始辨識」，倒數後切回工具查看結果。不需要建立佇列。' }
    elseif ($mode.SelectedIndex -eq 0) { Show-Status '只填一組，請自行確認送出。' }
    else { Show-Status '整批模式會自動送出，請先檢查清單。切離遊戲可停止。' }
})
$target.Add_DropDown({
    $old = $target.SelectedItem
    $target.Items.Clear()
    [void]$target.Items.Add($autoText)
    $target.SelectedIndex = 0
    foreach ($w in [Wwm.GameWindow]::Choices()) {
        $i = $target.Items.Add($w)
        if ($old -is [Wwm.TargetWindow] -and $w.Handle -eq $old.Handle -and $w.Pid -eq $old.Pid) {
            $target.SelectedIndex = $i
        }
    }
})
$form.add_HotkeyPressed({
    param($id)
    if ($id -notin $script:registeredKeys) { return }
    if ($null -ne $script:fetch) {
        if ($id -eq 10) { Stop-Fetch }
        return
    }
    if ($script:counting -or $script:running) {
        if ($id -eq 10) { Stop-Batch '已按 F10 停止。請核對畫面後再繼續。' }
        return
    }
    switch ($id) {
        7 { Move-Previous }
        8 { Move-Next }
        9 {
            $selected = if ($target.SelectedIndex -gt 0) { $target.SelectedItem } else { $null }
            Start-Batch $selected
        }
    }
})
$keys.Add_CheckedChanged({
    foreach ($id in $script:registeredKeys) { $form.Unregister($id) }
    $script:registeredKeys = @()
    if (!$keys.Checked) {
        Show-Status '已停用全域快捷鍵，所有功能都可使用按鈕操作。'
        return
    }
    $failed = @()
    foreach ($id in 7,8,9,10) {
        if ($form.Register($id,[Windows.Forms.Keys]("F$id"))) { $script:registeredKeys += $id }
        else { $failed += "F$id" }
    }
    if ($failed.Count) {
        Show-Status "快速鍵 $($failed -join ' / ') 無法使用。開始與停止按鈕仍可正常操作。" $true
    } else { Show-Status 'F7 上一組，F8 標為已使用，F9 立即開始，F10 停止。' }
})
$form.Add_Shown({
    $inputBox.Focus() | Out-Null
})
$form.Add_FormClosed({
    $fetchTimer.Stop()
    $fetchTimer.Dispose()
    if ($null -ne $script:fetch) {
        $script:fetch.Cancel()
        try { [void]$script:fetch.Work.Wait(2500) } catch {}
    }
    $timer.Stop()
    $timer.Dispose()
    foreach ($id in $script:registeredKeys) { $form.Unregister($id) }
})

if (!$NoShow) {
    try { [void]$form.ShowDialog() }
    finally { $form.Dispose() }
}
