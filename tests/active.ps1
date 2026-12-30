function New-ActiveFixture([string[]]$Values) {
    $rows = foreach ($v in $Values) {
        '<li class="code-card is-unused"><div class="card-top"><span class="code-field">' + $v +
        '</span><button class="card-flag" aria-label="Flag OTHERCODE as expired"></button></div>' +
        '<div class="card-bottom"><time>12/28</time><span class="tag tag-verified">✓</span></div></li>'
    }
    '<html><script>var example = "<span class=""code-field"">FAKE00</span>"</script>' +
    '<section class="group"><h2 class="group-label"><span>Active codes</span></h2>' +
    '<ol class="grid">' + ($rows -join '') + '</ol></section>' +
    '<details class="archive"><summary>Expired codes</summary><ol class="grid grid-archived">' +
    '<li class="code-card is-expired is-archived"><span class="code-field">OLD999</span></li></ol></details>' +
    '<div class="about-stats"><div class="about-stat"><strong>' + $Values.Length +
    '</strong><span>Active codes</span></div></div></html>'
}

$sample = New-ActiveFixture @('NEW123','ABC123','NEW123','1234','TESTx5')
$import = [Wwm.ActiveCodes]::Parse($sample)
Assert-Check (($import.Codes -join ',') -ceq 'NEW123,ABC123,1234,TESTx5') 'order, duplicates and archive exclusion'
$variant = $sample.Replace('class="group-label"',"id='a' class='large group-label'").Replace(
    '<span>Active codes</span>','有效兌換碼').Replace('class="code-field"', "class='code-field highlighted'").Replace(
    '<div class="about-stats">','<span class="ledger-count">5</span><div>')
Assert-Check (([Wwm.ActiveCodes]::Parse($variant).Codes -join ',') -ceq ($import.Codes -join ',')) 'class tokens, translated header and ledger count'
foreach ($bad in @(
    $sample.Replace('Active codes','Expired codes'),
    $sample.Replace('class="grid"','class="grid grid-archived"'),
    $sample.Replace('is-unused','is-expired'),
    $sample.Replace('NEW123','NEW123;foo'),
    $sample.Replace('TESTx5','TESTx5<input>'),
    $sample.Replace('class="code-field"','class="other"'),
    $sample.Replace('class="code-field"','class="code-field-helper"'),
    $sample.Replace('<html>','<html><span class="ledger-count">9</span>'),
    $sample.Replace('<html>','<html><div>ERR_NAME_NOT_RESOLVED</div>'),
    $sample.Replace('<strong>5</strong>','<strong>6</strong>'),
    $sample.Replace('<html>','<html><span>Loading…</span>'),
    $sample.Substring(0,[int]($sample.Length/2)),
    '<html><title>Error</title></html>'
)) {
    $failed=$false
    try { [void][Wwm.ActiveCodes]::Parse($bad) } catch { $failed=$true }
    Assert-Check $failed 'reject invalid source'
}

$browsers = [string[]]@('msedge.exe','chrome.exe')
$job = [FakeFetch]::new()
$result = $job.Run($browsers,$sample,'timeout')
Assert-Check ($result.Codes.Length -eq 4 -and $job.Browsers.Count -eq 1) 'no retry on success'
$job = [FakeFetch]::new()
$result = $job.Run($browsers,'<span>Loading…</span>',$sample)
Assert-Check (($job.Browsers -join ',') -eq 'msedge.exe,chrome.exe' -and $result.Codes.Length -eq 4) 'partial response retries with other browser'
Assert-Check ($job.Details -like '*Edge*仍在載入*Chrome OK*' -and $job.Progress -like '*重試*') 'transient problem is recorded'
$job = [FakeFetch]::new()
$result = $job.Run(@('chrome.exe'),'timeout',$sample)
Assert-Check (($job.Browsers -join ',') -eq 'chrome.exe,chrome.exe' -and $job.Details -like '*逾時*') 'single browser retry'
$job = [FakeFetch]::new()
$failure = ''
try { [void]$job.Run($browsers,'<div>ERR_CONNECTION_RESET</div>',$sample.Replace('<strong>5','<strong>6')) }
catch { $failure = $_.Exception.GetBaseException().Message }
Assert-Check ($job.Browsers.Count -eq 2 -and $failure -like '*ERR_CONNECTION_RESET*6 組*5 組*') 'two failed attempts retain both reasons'
$details = $job.Details
$job = [FakeFetch]::new()
$job.CancelAfterFirst = $true
$failed = $false
try { [void]$job.Run($browsers,'timeout',$sample) } catch { $failed = $_.Exception.GetBaseException() -is [OperationCanceledException] }
Assert-Check ($failed -and $job.Browsers.Count -eq 1) 'no retry after cancellation'

$full = [Wwm.ActiveCodes]::Load((Join-Path $root 'data\active-seed.txt'))
Assert-Check (!(Test-Path -LiteralPath $CacheFile)) 'no download required for a clean checkout'
Assert-Check (((Get-ActiveCache).Codes -join ',') -ceq ($full.Codes -join ',')) 'bundled seed loads without local cache'
$fromHtml = [Wwm.ActiveCodes]::Parse((New-ActiveFixture $full.Codes))
Assert-Check (($fromHtml.Codes -join ',') -ceq ($full.Codes -join ',')) 'all cached values in order'
$cacheCopy=Join-Path $path 'active-test.txt'
$CacheFile=$cacheCopy
try {
    $skipSent.Checked=$true
    $skipUsed.Checked=$true
    $mode.SelectedIndex=0
    $import.Save($cacheCopy)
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
    $full.Save($cacheCopy)
    $loaded = [Wwm.ActiveCodes]::Load($cacheCopy)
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
    $cached=[Wwm.ActiveCodes]::Load($cacheCopy)
    Assert-Check ($cached.Codes.Count -eq 4) 'live result cached'
    $previous=$inputBox.Text
    $script:fetch=[pscustomobject]@{Progress='正在重試（2/2）';Work=[pscustomobject]@{IsCompleted=$false}}
    Update-Fetch
    Assert-Check ($status.Text -like '*重試*' -and $inputBox.Text -ceq $previous) 'show retry without modifying queue'
    $script:fetch=[pscustomobject]@{Details=$details;Work=[pscustomobject]@{IsCompleted=$true;IsFaulted=$true;Exception=[IO.IOException]::new('network error')}}
    Update-Fetch
    Assert-Check ($status.Text -like '*network error*' -and $inputBox.Text -ceq $previous -and $script:codes.Count -eq 2) 'failed fetch retains queue'
    Assert-Check (((Get-ActiveCache).Codes -join ',') -ceq ($cached.Codes -join ',')) 'failed fetch retains cache'
    $records = Get-Content -LiteralPath $script:diagnosticPath -Raw -Encoding UTF8
    Assert-Check ($records -like '*fetch failed*ERR_CONNECTION_RESET*' -and $records -notmatch 'NEW123|TESTx5|ABC123|<html>') 'diagnostics omit codes and raw HTML'
    $script:fetch=[pscustomobject]@{Work=[Threading.Tasks.Task]::FromResult([object]$full)}
    $script:cancelFetch=$true
    Update-Fetch
    Assert-Check ($inputBox.Text -ceq $previous -and $cacheBtn.Enabled -and !$script:cancelFetch) 'cancellation retains queue'
    $skipUsed.Checked=$false
    $skipSent.Checked=$false
    Import-Active $cached $false
    Assert-Check ($script:codes.Count -eq 4 -and $status.Text -like '快取*' -and !$script:dirty) 'cache action without filters'
    Add-Content -LiteralPath $cacheCopy -Value 'EXTRA' -Encoding UTF8
    $failed=$false
    try { [void](Get-ActiveCache) } catch { $failed=$true }
    Assert-Check $failed 'reject damaged cache'
} finally {
    if (Test-Path -LiteralPath $cacheCopy) { Remove-Item -LiteralPath $cacheCopy }
}
