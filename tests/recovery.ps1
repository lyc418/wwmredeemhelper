# Simulate a nine-code queue with an exceptional result on the second code.
$nine=[string[]]@(1..9 | ForEach-Object { "CODE$_" })
foreach ($case in 'normal','rejected','empty','delayed','unknown','different','cancel-fails','race','alt-tab','stop','last','every') {
    $g=[FakeGame]::new()
    $g.Current='Settings'
    $engine=[Wwm.Batch]::new($g,$nine,0,[Wwm.ActionMode]::Space,3000)
    $secondAt=-1
    $escAt=-1
    for ($t=0; $engine.Running -and $t -le 130000; $t+=80) {
        $g.ReturnToMenu=!(($engine.Sent -eq 1 -and $case -notin 'normal','last') -or ($case -eq 'last' -and $engine.Sent -eq 8) -or $case -eq 'every')
        if ($engine.Sent -eq 2) {
            if ($secondAt -lt 0) { $secondAt=$t }
            $since=$t-$secondAt
            switch ($case) {
                'empty' { if ($since -eq 0) { $g.Text='' } }
                'delayed' {
                    if ($since -lt 13000) { $g.Current='Unknown' }
                    elseif ($g.Current -eq 'Unknown') { $g.Current='Settings'; $g.Text='' }
                }
                'unknown' { $g.Current='Unknown' }
                'different' { if ($since -eq 0) { $g.Text='CODE9' } }
                'cancel-fails' { $g.AcceptCancel=$false }
                'race' { $g.ChangeBeforeCancel=$true }
                'alt-tab' { if ($since -gt 3500) { $g.Active=$false } }
                'stop' { if ($since -gt 3500) { $engine.Stop('manual stop') } }
            }
        }
        $engine.Tick($t)
        if ($escAt -lt 0 -and $g.Actions.Contains('esc')) { $escAt=$t }
    }
    Assert-Check (!$engine.Running) "bounded run $case"
    $expected = if ($case -in 'unknown','different','cancel-fails','alt-tab','stop') { 2 } else { 9 }
    $escapes = if ($case -eq 'every') { 9 } elseif ($case -in 'rejected','last','cancel-fails') { 1 } else { 0 }
    $entered=@($g.Actions | Where-Object { $_ -like 'paste-*' } | ForEach-Object { $_.Substring(6) })
    Assert-Check ($engine.Sent -eq $expected -and $engine.Position -eq $expected) "progress $case / $($engine.Message)"
    Assert-Check (($entered -join ',') -ceq ($nine[0..($expected-1)] -join ',')) "no skipped or duplicate entries $case"
    Assert-Check ($engine.CancelledDialogs -eq $escapes -and @($g.Actions | Where-Object {$_ -eq 'esc'}).Count -eq $escapes) "Esc count $case"
    if ($case -eq 'rejected') {
        Assert-Check ($escAt-$secondAt -ge 4900) 'do not close while a normal result is pending'
        Assert-Check (($g.Actions -join ',') -like '*paste-CODE2,space,esc,open,focus,paste-CODE3,space*') 'return to settings before next code'
    }
}

foreach ($wh in '1280x720','1920x1080','2560x1440') {
    $w,$h = [int[]]($wh -split 'x')
    $typed=[FakeGame]::Frame($w,$h,'text',$true,1)
    Assert-Check ($typed.SameEntry([FakeGame]::Frame($w,$h,'text',$true,1))) "stable visible strokes $wh"
    Assert-Check (!$typed.SameEntry([FakeGame]::Frame($w,$h,'empty',$true,1))) "blank field not unchanged $wh"
    Assert-Check (!$typed.SameEntry([FakeGame]::Frame($w,$h,'short',$true,1))) "different text not unchanged $wh"
}
