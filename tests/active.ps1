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
foreach ($bad in @(
    $sample.Replace('Active codes','Expired codes'),
    $sample.Replace('class="grid"','class="grid grid-archived"'),
    $sample.Replace('is-unused','is-expired'),
    $sample.Replace('NEW123','NEW123;foo'),
    $sample.Replace('TESTx5','TESTx5<input>'),
    $sample.Replace('class="code-field"','class="other"'),
    $sample.Replace('<strong>5</strong>','<strong>6</strong>'),
    $sample.Replace('<html>','<html><span>Loading…</span>'),
    $sample.Substring(0,[int]($sample.Length/2)),
    '<html><title>Error</title></html>'
)) {
    $failed=$false
    try { [void][Wwm.ActiveCodes]::Parse($bad) } catch { $failed=$true }
    Assert-Check $failed 'reject invalid source'
}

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
    $script:fetch=[pscustomobject]@{Work=[pscustomobject]@{IsCompleted=$true;IsFaulted=$true;Exception=[IO.IOException]::new('network error')}}
    Update-Fetch
    Assert-Check ($status.Text -like '*network error*' -and $inputBox.Text -ceq $previous -and $script:codes.Count -eq 2) 'failed fetch retains queue'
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
