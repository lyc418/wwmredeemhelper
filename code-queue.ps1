param(
    [switch]$NoShow,
    [string]$UsedFile = (Join-Path $PSScriptRoot 'used-codes.txt'),
    [string]$SentFile = (Join-Path $PSScriptRoot 'sent-codes.txt'),
    [string]$CacheFile = (Join-Path $PSScriptRoot 'active-cache.txt')
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
try {
    if (-not ('Wwm.Batch' -as [type])) {
        $sources = @('Recognition.cs', 'GameWindow.cs', 'Batch.cs', 'ActiveCodes.cs') | ForEach-Object { Join-Path $PSScriptRoot $_ }
        Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -Path $sources
    }
} catch {
    if ($NoShow) { throw }
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'無法啟動，請檢查程式檔是否齊全')
    exit 1
}

$script:codes = @()
$script:index = -1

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

function Get-UsedCodes {
    if (Test-Path -LiteralPath $UsedFile) { @(Get-Content -LiteralPath $UsedFile -Encoding UTF8 | Where-Object { $_ }) } else { @() }
}

function Add-UsedCode([string]$Code) {
    if ((Get-UsedCodes) -cnotcontains $Code) { Add-Content -LiteralPath $UsedFile -Value $Code -Encoding UTF8 }
}

function Get-Pending {
    if (Test-Path -LiteralPath $SentFile) {
        $confirmed = @(Get-UsedCodes)
        Get-Content -LiteralPath $SentFile -Encoding UTF8 | Where-Object { $_ -cmatch '^[A-Za-z0-9]{4,}$' -and $confirmed -cnotcontains $_ }
    }
}

function Add-Sent([string]$Code) {
    if (!(Test-Path -LiteralPath $SentFile) -or (@(Get-Content -LiteralPath $SentFile -Encoding UTF8) -cnotcontains $Code)) {
        Add-Content -LiteralPath $SentFile -Value $Code -Encoding UTF8
    }
}

[Wwm.HotkeyForm]::UseDevicePixels()
[Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object Wwm.HotkeyForm
$form.Text = '燕雲十六聲 ｜ 兌換碼助手・連線版'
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
$startBtn.BackColor = $green
$startBtn.ForeColor = [Drawing.Color]::White
$startBtn.FlatAppearance.BorderSize = 0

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
$help = Add-Control Label 18 286 474 46 "切回遊戲的兌換碼頁面或空白彈窗，按 F9 開始。`n按 F10 停止。切換視窗也會停止。"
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
$prevBtn = Add-Control Button 18 506 122 34 '上一組 F7'
$copyBtn = Add-Control Button 148 506 146 34 '複製目前這組'
$nextBtn = Add-Control Button 302 506 190 34 '標為已使用、下一組 F8'
$reviewBtn = Add-Control Button 18 550 159 32 '載入待核對'
$tip = Add-Control Label 187 549 305 34 '自動送出後會先列為待核對。'
$tip.ForeColor = $muted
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
$script:autoReady = $true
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
        Show-Status '已複製。手動貼上並確認成功後，按 F8 記錄。'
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
    if ($script:review) { Show-Status '核對清單。請選取已兌換的碼，按 F8 加入已使用紀錄。' }
    elseif ($Manual -and $mode.SelectedIndex -eq 3) { Copy-Current }
    else { Show-Status '佇列就緒。切回遊戲，確認位於兌換碼頁面後按 F9。' }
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
    $active = $script:running -or $null -ne $script:fetch
    foreach ($control in @($startBtn,$inputBox,$list,$prevBtn,$nextBtn,$copyBtn,$skipUsed,$skipSent,$mode,$target,$reviewBtn,$cacheBtn)) {
        $control.Enabled = !$Active
    }
    $fetchBtn.Enabled = !$script:running -and !$script:cancelFetch
    $fetchBtn.Text = if ($null -ne $script:fetch) { '取消抓取' } else { '抓取 Active' }
    $waitBox.Enabled = !$Active -and $mode.SelectedIndex -in 1,2
    $direct.Enabled = !$Active -and $mode.SelectedIndex -in 0,1,2
}

function Set-Running([bool]$Active) {
    $script:running = $Active
    Update-Controls
}

function Import-Active([Wwm.ActiveCodes]$Data, [bool]$Live) {
    if ($script:running) { return }
    Set-Queue $false ($Data.Codes -join [Environment]::NewLine)
    $source = if ($Live) { '連線' } else { '快取' }
    $n = $Data.Codes.Length
    $queued = $script:codes.Count
    $summary = "$source $($Data.Date) ｜ Active $n 組，略過 $($n-$queued) 組，佇列 $queued 組。"
    if ($Live) {
        try { $Data.Save($CacheFile) }
        catch { Show-Status "$summary 快取寫入失敗。" $true; return }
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
        Show-Status '正在載入 wwmtools.com 的 Active 清單，按 F10 可取消。'
        $fetchTimer.Start()
    } catch { Show-Status $_.Exception.GetBaseException().Message $true }
}

function Update-Fetch {
    if ($null -eq $script:fetch -or !$script:fetch.Work.IsCompleted) { return }
    $fetchTimer.Stop()
    $job = $script:fetch
    $script:fetch = $null
    try {
        if ($script:cancelFetch) { Show-Status '已取消抓取，原清單未變。'; return }
        if ($job.Work.IsFaulted) { throw $job.Work.Exception.GetBaseException() }
        Import-Active $job.Work.Result $true
    } catch {
        Show-Status "抓取失敗，原清單未變。$($_.Exception.GetBaseException().Message)" $true
    } finally {
        $script:cancelFetch = $false
        Update-Controls
    }
}

function Stop-Batch([string]$Reason) {
    $timer.Stop()
    $clock.Stop()
    if ($script:running) {
        $script:batch.Stop($Reason)
        Set-Running $false
        $count = $script:batch.Sent
        if ($count -gt 0) { $Reason += "  本輪送出 $count 組。" }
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

function Start-Batch {
    if ($script:running) { Stop-Batch '已手動停止。'; return }
    try {
        if (!$script:autoReady) { throw 'F9 或 F10 被占用，請排除衝突後重開工具。' }
        $selected = if ($target.SelectedIndex -gt 0) { $target.SelectedItem } else { $null }
        if ($mode.SelectedIndex -eq 4) {
            $game = [Wwm.GameWindow]::new($selected)
            Show-Detection $game.Observe() $game.Resolution
            return
        }
        if ($script:review) { throw '目前為核對清單。請按「建立佇列」再開始。' }
        if ($script:dirty) { throw '輸入或略過選項已更動，請重新建立佇列。' }
        if ($script:index -lt 0 -or $script:index -ge $script:codes.Count) { throw '沒有待處理的項目。請先建立佇列。' }
        if ($mode.SelectedIndex -eq 3) { Copy-Current; return }
        $game = [Wwm.GameWindow]::new($selected)
        $game.DirectInput = $direct.Checked
        $script:batch = [Wwm.Batch]::new($game,[string[]]$script:codes,$script:index,[Wwm.ActionMode]$mode.SelectedIndex,([int]$waitBox.Value * 1000))
        Set-Running $true
        $clock.Restart()
        $timer.Start()
        Show-Status '處理中，按 F10 隨時停止。'
    } catch {
        Show-Status $_.Exception.GetBaseException().Message $true
        if (!$NoShow) { [System.Media.SystemSounds]::Hand.Play() }
    }
}

function Update-Batch([long]$Now = $clock.ElapsedMilliseconds) {
    if (!$script:running) { return }
    try {
        $before = $script:batch.Position
        $script:batch.Tick($Now)
        if ($script:batch.Position -gt $before) {
            $sentCode = $script:codes[$before]
            Set-Current $script:batch.Position $false
            Add-Sent $sentCode
        }
        if (!$script:batch.Running) { Stop-Batch $script:batch.Message }
        else { Show-Status $script:batch.Message }
    } catch {
        Stop-Batch "已停止，請核對本組與紀錄檔。$($_.Exception.GetBaseException().Message)"
    }
}

function Set-Dirty {
    if ($script:index -ge 0 -and !$script:review) {
        $script:dirty = $true
        Show-Status '清單設定已改動。請按「建立佇列」再執行。' $true
    }
}

$timer.Add_Tick({ Update-Batch })
$fetchTimer.Add_Tick({ Update-Fetch })
$fetchBtn.Add_Click({ Start-Fetch })
$cacheBtn.Add_Click({
    try { Import-Active ([Wwm.ActiveCodes]::Load($CacheFile)) $false }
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
    $waitBox.Enabled = $mode.SelectedIndex -in 1,2
    $direct.Enabled = $mode.SelectedIndex -in 0,1,2
    if ($mode.SelectedIndex -eq 3) { Copy-Current }
    elseif ($mode.SelectedIndex -eq 4) { Show-Status '在遊戲內按 F9，切回來查看辨識結果。不需要建立佇列。' }
    elseif ($mode.SelectedIndex -eq 0) { Show-Status '只填一組，請自行確認送出。' }
    else { Show-Status '整批模式會自動送出，請檢查清單。按 F10 可停止。' }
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
    if ($null -ne $script:fetch) {
        if ($id -eq 10) { Stop-Fetch }
        return
    }
    switch ($id) {
        7 { Move-Previous }
        8 { Move-Next }
        9 { Start-Batch }
        10 { Stop-Batch '已按 F10 停止。請核對畫面後再繼續。' }
    }
})
$form.Add_Shown({
    $failed = @()
    foreach ($id in 7,8,9,10) {
        if (!$form.Register($id,[Windows.Forms.Keys]("F$id"))) { $failed += "F$id" }
    }
    if ($failed.Count) {
        $script:autoReady = !('F9' -in $failed -or 'F10' -in $failed)
        $effect = if ($script:autoReady) { '請使用視窗中的按鈕。' } else { '自動模式已停用。排除衝突後請重開工具。' }
        $help.Text = "快速鍵 $($failed -join ' / ') 已被占用。$effect"
        $help.ForeColor = [Drawing.Color]::Firebrick
    }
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
    foreach ($id in 7,8,9,10) { $form.Unregister($id) }
})

if (!$NoShow) {
    try { [void]$form.ShowDialog() }
    finally { $form.Dispose() }
}

