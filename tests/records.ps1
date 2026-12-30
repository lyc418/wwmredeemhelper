$keepRecordFile = $RecordFile
$box = Join-Path $path 'records-test'
[void](New-Item -ItemType Directory -Path $box)
try {
    $RecordFile = Join-Path $box 'wwmredeemhelper.json'
    Import-OldRecords
    Assert-Check (!(Test-Path -LiteralPath $RecordFile)) 'nothing written before first use'
    Add-UsedCode 'Abc123'
    Add-UsedCode 'ABC123'
    Add-UsedCode 'ABC123'
    Add-Sent 'ABC123'
    Add-Sent 'WAIT99'
    Write-Diagnostic '測試 "引號" \ 與 <符號>'
    Save-ActiveCache ([Wwm.ActiveCodes]::Load($SeedFile))
    $saved = Read-Records
    Assert-Check (($saved.used -join ',') -ceq 'Abc123,ABC123') 'case-sensitive codes without duplicates'
    Assert-Check ((@(Get-Pending) -join ',') -ceq 'WAIT99') 'pending excludes confirmed codes'
    Assert-Check ($saved.log.Count -eq 1 -and $saved.log[0].EndsWith('測試 "引號" \ 與 <符號>')) 'text survives JSON escaping'
    Assert-Check ((Get-ActiveCache).Codes.Length -eq [Wwm.ActiveCodes]::Load($SeedFile).Codes.Length) 'cached list in the same file'
    Assert-Check (((Get-ChildItem -LiteralPath $box).Name -join ',') -eq 'wwmredeemhelper.json') 'only one record file and no leftovers'
    $plain = ConvertFrom-Json ([IO.File]::ReadAllText($RecordFile))
    Assert-Check ($plain.sent[0] -is [string] -and $plain.used.Count -eq 2 -and $plain.active.codes[0] -is [string]) 'plain JSON arrays'
    $long = Read-Records
    $long.log = @(1..$script:logLimit | ForEach-Object { "line $_" })
    Save-Records $long
    Write-Diagnostic 'newest'
    $log = (Read-Records).log
    Assert-Check ($log.Count -eq $script:logLimit -and $log[0] -eq 'line 2' -and $log[-1] -like '*newest') 'log keeps the newest entries'

    foreach ($broken in '','{"used":["ABC123"','[]') {
        [IO.File]::WriteAllText($RecordFile,$broken)
        $failed = $false
        try { Add-UsedCode 'NEW123' } catch { $failed = $_.Exception.Message -like '*損壞*' }
        Write-Diagnostic 'must not overwrite'
        Assert-Check ($failed -and [IO.File]::ReadAllText($RecordFile) -ceq $broken) 'damaged records are never overwritten'
    }
    Remove-Item -LiteralPath $RecordFile

    [IO.File]::WriteAllText("$box\used-codes.txt","OLD111`r`nOLD222`r`n",[Text.Encoding]::UTF8)
    [IO.File]::WriteAllText("$box\sent-codes.txt","OLD333`r`n",[Text.Encoding]::UTF8)
    Copy-Item -LiteralPath $SeedFile -Destination "$box\active-cache.txt"
    Import-OldRecords
    $moved = Read-Records
    Assert-Check (($moved.used -join ',') -ceq 'OLD111,OLD222' -and ($moved.sent -join ',') -ceq 'OLD333' -and $moved.active.codes.Count -gt 100) 'import old text records'
    Assert-Check (Test-Path -LiteralPath "$box\used-codes.txt") 'old files are kept'
    Add-UsedCode 'LATER1'
    Import-OldRecords
    Assert-Check ((Read-Records).used.Count -eq 3) 'import old records only once'
} finally {
    $RecordFile = $keepRecordFile
    Remove-Item -LiteralPath $box -Recurse
}
