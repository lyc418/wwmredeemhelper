# 燕雲十六聲 兌換碼排隊工具
# 只會把「下一個兌換碼」放進剪貼簿；不會對遊戲送出任何按鍵或點擊，也不讀取遊戲畫面或記憶體。
param(
    [switch]$NoShow,
    [string]$UsedFile = (Join-Path $PSScriptRoot 'used-codes.txt')
)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;
public class HotkeyForm : Form {
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
    [DllImport("user32.dll")]
    static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    const uint MOD_NOREPEAT = 0x4000;
    public event Action<int> HotkeyPressed;
    public bool Register(int id, Keys key) { return RegisterHotKey(Handle, id, MOD_NOREPEAT, (uint)key); }
    public void Unregister(int id) { UnregisterHotKey(Handle, id); }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0312 && HotkeyPressed != null) HotkeyPressed(m.WParam.ToInt32());
        base.WndProc(ref m);
    }
}
'@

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

# ---- 介面 ----
[System.Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object HotkeyForm
$form.Text = '燕雲兌換碼排隊'
$form.ClientSize = New-Object System.Drawing.Size(340, 500)
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.TopMost = $true
$form.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 10)

function Add-Control($Type, $X, $Y, $W, $H, $Text) {
    $c = New-Object "System.Windows.Forms.$Type"
    $c.SetBounds($X, $Y, $W, $H)
    $c.Text = $Text
    $form.Controls.Add($c)
    $c
}

$null     = Add-Control Label 12 10 316 22 '1. 把兌換碼整批貼在這裡（夾雜說明也可以）'
$inputBox = Add-Control TextBox 12 34 316 120 ''
$inputBox.Multiline = $true; $inputBox.ScrollBars = 'Vertical'; $inputBox.MaxLength = 0
$skipUsed = Add-Control CheckBox 12 160 190 26 '跳過以前輸入過的'
$skipUsed.Checked = $true
$startBtn = Add-Control Button 218 158 110 30 '開始'
$status   = Add-Control Label 12 198 316 22 '尚未開始'
$current  = Add-Control Label 12 222 316 40 ''
$current.Font = New-Object System.Drawing.Font('Consolas', 18, [System.Drawing.FontStyle]::Bold)
$current.AutoEllipsis = $true
$list     = Add-Control ListBox 12 268 316 140 ''
$prevBtn  = Add-Control Button 12 416 154 32 '上一個 (F7)'
$nextBtn  = Add-Control Button 174 416 154 32 '下一個 (F8)'
$help     = Add-Control Label 12 454 316 42 '2. 遊戲內：Ctrl+V → 確認 → 按 F8 換下一個'

function Set-Current([int]$i) {
    if ($script:codes.Count -eq 0) { return }
    $script:index = [Math]::Max(0, [Math]::Min($i, $script:codes.Count))
    if ($script:index -eq $script:codes.Count) {
        $status.Text = "全部 $($script:codes.Count) 個都輸入完了，記得去信箱領獎勵"
        $current.Text = '完成'
        $list.ClearSelected()
        [System.Media.SystemSounds]::Exclamation.Play()
        return
    }
    $code = $script:codes[$script:index]
    $current.Text = $code
    if ($list.SelectedIndex -ne $script:index) { $list.SelectedIndex = $script:index }
    try {
        # 其他程式可能正占用剪貼簿，最多重試 10 次
        [System.Windows.Forms.Clipboard]::SetDataObject($code, $true, 10, 50)
        $status.Text = "第 $($script:index + 1) / $($script:codes.Count) 個，已複製，可以貼上"
        [System.Media.SystemSounds]::Asterisk.Play()
    } catch {
        $status.Text = '複製失敗（剪貼簿被占用），請點一下清單重試'
        [System.Media.SystemSounds]::Hand.Play()
    }
}

function Move-Next {
    if ($script:index -lt 0 -or $script:index -ge $script:codes.Count) { return }
    Add-UsedCode $script:codes[$script:index]
    Set-Current ($script:index + 1)
}

function Move-Previous {
    if ($script:index -gt 0) { Set-Current ($script:index - 1) }
}

$startBtn.Add_Click({
    $all = @(Get-Codes $inputBox.Text)
    $used = @(if ($skipUsed.Checked) { Get-UsedCodes })
    $script:codes = @($all | Where-Object { $used -cnotcontains $_ })
    $script:index = -1
    $list.Items.Clear()
    $current.Text = ''
    if ($script:codes.Count -eq 0) {
        $status.Text = if ($all.Count) { "這 $($all.Count) 個以前都輸入過了" } else { '沒有找到兌換碼' }
        return
    }
    $list.Items.AddRange([object[]]$script:codes)
    Set-Current 0
})
$nextBtn.Add_Click({ Move-Next })
$prevBtn.Add_Click({ Move-Previous })
$list.Add_Click({ if ($list.SelectedIndex -ge 0) { Set-Current $list.SelectedIndex } })
$form.add_HotkeyPressed({ param($id) if ($id -eq 1) { Move-Next } else { Move-Previous } })

$script:hotkeyNext = $form.Register(1, [System.Windows.Forms.Keys]::F8)
$script:hotkeyPrev = $form.Register(2, [System.Windows.Forms.Keys]::F7)
if (-not ($script:hotkeyNext -and $script:hotkeyPrev)) {
    $help.Text = 'F7/F8 被其他程式占用，請改用上面的按鈕換下一個'
    $help.ForeColor = [System.Drawing.Color]::Firebrick
}
$form.Add_FormClosed({ $form.Unregister(1); $form.Unregister(2) })

if (-not $NoShow) { [void]$form.ShowDialog() }
