function New-ActiveFixture([string[]]$Values) {
    $rows = foreach ($v in $Values) { '{"code":"' + $v + '","addedAt":"2026-12-28T16:29:40.161Z"}' }
    '{"updatedAt":"2026-12-28T16:29:40.161Z","active":[' + ($rows -join ',') +
    '],"expired":[{"code":"OLD999","expiredAt":"2026-07-02T04:26:08.212Z"}]}'
}

$sample = New-ActiveFixture @('NEW123','ABC123','NEW123','1234','TESTx5')
$import = [Wwm.ActiveCodes]::Parse($sample)
Assert-Check (($import.Codes -join ',') -ceq 'NEW123,ABC123,1234,TESTx5') 'order, duplicates and expired exclusion'
foreach ($bad in @(
    '',
    '<html><title>Error</title></html>',
    '[]',
    '{"active":[]}',
    '{"active":"NEW123"}',
    '{"active":["NEW123"]}',
    '{"active":[{"code":123456}]}',
    $sample.Replace('"active"','"current"'),
    $sample.Replace('"code":"ABC123"','"value":"ABC123"'),
    $sample.Replace('NEW123','NEW123;foo'),
    $sample.Substring(0,[int]($sample.Length/2))
)) {
    $failed=$false
    try { [void][Wwm.ActiveCodes]::Parse($bad) } catch { $failed=$_.Exception.GetBaseException() -is [IO.InvalidDataException] }
    Assert-Check $failed "reject invalid source $bad"
}

$job = [FakeFetch]::new()
$result = $job.Run($sample,'timeout')
Assert-Check ($result.Codes.Length -eq 4 -and $job.Attempts -eq 1 -and $job.Details -eq 'OK') 'no retry on success'
$job = [FakeFetch]::new()
$result = $job.Run('timeout',$sample)
Assert-Check ($job.Attempts -eq 2 -and $result.Codes.Length -eq 4) 'retry once after a timeout'
Assert-Check ($job.Details -like '*逾時* OK' -and $job.Progress -like '*重試*') 'transient problem is recorded'
$job = [FakeFetch]::new()
$failure = ''
try { [void]$job.Run('timeout','<html>') } catch { $failure = $_.Exception.GetBaseException().Message }
Assert-Check ($job.Attempts -eq 2 -and $failure -like '*逾時*不是清單資料*') 'two failed attempts retain both reasons'
$job = [FakeFetch]::new()
$job.CancelAfterFirst = $true
$failed = $false
try { [void]$job.Run('timeout',$sample) } catch { $failed = $_.Exception.GetBaseException() -is [OperationCanceledException] }
Assert-Check ($failed -and $job.Attempts -eq 1) 'no retry after cancellation'

function Wait-Fetch($Fetch) {
    try { [void]$Fetch.Work.Wait(8000) } catch { }
    Assert-Check $Fetch.Work.IsCompleted 'download finishes'
}
$site = [FakeSite]::new("503|busy","200|$sample")
try {
    $download = $site.Fetch()
    Wait-Fetch $download
    Assert-Check (($download.Work.Result.Codes -join ',') -ceq ($import.Codes -join ',') -and $site.Requests -eq 2) 'download recovers from a server error'
    Assert-Check ($download.Details -like '*HTTP 503*OK') 'server error is recorded'
} finally { $site.Dispose() }
$site = [FakeSite]::new("503|$sample")
try {
    $download = $site.Fetch()
    Wait-Fetch $download
    Assert-Check ($download.Work.IsFaulted -and $site.Requests -eq 2) 'error pages are never imported'
    $details = $download.Details
} finally { $site.Dispose() }
$site = [FakeSite]::new('0|')
try {
    $download = $site.Fetch()
    $elapsed = [Diagnostics.Stopwatch]::StartNew()
    while (!$site.Requests -and $elapsed.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 20 }
    $elapsed.Restart()
    $download.Cancel()
    Wait-Fetch $download
    Assert-Check ($elapsed.ElapsedMilliseconds -lt 2000 -and $site.Requests -eq 1 -and
        $download.Work.Exception.GetBaseException() -is [OperationCanceledException]) 'cancel interrupts a silent server'
} finally { $site.Dispose() }

$full = [Wwm.ActiveCodes]::Load((Join-Path $root 'data\active-seed.txt'))
Assert-Check ($null -eq (Read-Records).active) 'no download required for a clean checkout'
Assert-Check (((Get-ActiveCache).Codes -join ',') -ceq ($full.Codes -join ',')) 'bundled seed loads without local cache'
$fromSite = [Wwm.ActiveCodes]::Parse((New-ActiveFixture $full.Codes))
Assert-Check (($fromSite.Codes -join ',') -ceq ($full.Codes -join ',')) 'all listed values in order'
try {
    $skipSent.Checked=$true
    $skipUsed.Checked=$true
    $mode.SelectedIndex=0
    Save-ActiveCache $import
    Assert-Check (((Get-ActiveCache).Codes -join ',') -ceq ($import.Codes -join ',')) 'downloaded cache takes precedence'
    $inputBox.Text=''
    Set-Queue
    $script:fetch=[pscustomobject]@{Details=$details;Work=[pscustomobject]@{IsCompleted=$true;IsFaulted=$true;Exception=[IO.IOException]::new('network error')}}
    Update-Fetch
    Assert-Check ($status.Text -like '抓取失敗，已改用快取*Active 4*' -and $script:codes.Count -eq 4 -and !$script:running) 'empty form falls back to cache without starting'
    $inputBox.Text='KEEPWHATITYPED'
    $script:fetch=[pscustomobject]@{Details=$details;Work=[pscustomobject]@{IsCompleted=$true;IsFaulted=$true;Exception=[IO.IOException]::new('network error')}}
    Update-Fetch
    Assert-Check ($inputBox.Text -ceq 'KEEPWHATITYPED' -and $script:dirty -and $status.Text -like '*保留原清單*') 'fallback never replaces unsaved input'
    Save-ActiveCache $full
    $loaded = Get-ActiveCache
    Assert-Check (($full.Codes -join ',') -ceq ($loaded.Codes -join ',')) 'cache replace and reload'
    Add-UsedCode 'ABC123'
    Add-Sent '1234'
    $script:fetch=[pscustomobject]@{Work=[Threading.Tasks.Task]::FromResult([object]$import)}
    Update-Controls
    Assert-Check (!$startBtn.Enabled -and !$cacheBtn.Enabled -and $fetchBtn.Enabled) 'fetch control lock'
    Update-Fetch
    Assert-Check ($startBtn.Enabled -and $cacheBtn.Enabled -and !$script:running) 'fetch does not submit'
    Assert-Check (($script:codes -join ',') -ceq 'NEW123,TESTx5') 'skip pending and confirmed during import'
    Assert-Check ($inputBox.Lines.Count -eq 4 -and $status.Text -like '*Active 4*') 'full list and counts'
    $cached=Get-ActiveCache
    Assert-Check ($cached.Codes.Count -eq 4) 'live result cached'
    $previous=$inputBox.Text
    $script:fetch=[pscustomobject]@{Progress='正在重試（2/2）';Work=[pscustomobject]@{IsCompleted=$false}}
    Update-Fetch
    Assert-Check ($status.Text -like '*重試*' -and $inputBox.Text -ceq $previous) 'show retry without modifying queue'
    $script:fetch=[pscustomobject]@{Details=$details;Work=[pscustomobject]@{IsCompleted=$true;IsFaulted=$true;Exception=[IO.IOException]::new('network error')}}
    Update-Fetch
    Assert-Check ($status.Text -like '*network error*' -and $inputBox.Text -ceq $previous -and $script:codes.Count -eq 2) 'failed fetch retains queue'
    Assert-Check (((Get-ActiveCache).Codes -join ',') -ceq ($cached.Codes -join ',')) 'failed fetch retains cache'
    $records = (Read-Records).log -join "`n"
    Assert-Check ($records -like '*fetch failed*HTTP 503*' -and $records -notmatch 'NEW123|TESTx5|ABC123|"code"') 'diagnostics omit codes and raw content'
    $script:fetch=[pscustomobject]@{Work=[Threading.Tasks.Task]::FromResult([object]$full)}
    $script:cancelFetch=$true
    Update-Fetch
    Assert-Check ($inputBox.Text -ceq $previous -and $cacheBtn.Enabled -and !$script:cancelFetch) 'cancellation retains queue'
    $skipUsed.Checked=$false
    $skipSent.Checked=$false
    Import-Active $cached $false
    Assert-Check ($script:codes.Count -eq 4 -and $status.Text -like '快取*' -and !$script:dirty) 'cache action without filters'
    $damaged = Read-Records
    $damaged.active.codes += 'BAD;CODE'
    Save-Records $damaged
    $failed=$false
    try { [void](Get-ActiveCache) } catch { $failed=$true }
    Assert-Check $failed 'reject damaged cache'
} finally {
    $clean = Read-Records
    $clean.active = $null
    Save-Records $clean
}
