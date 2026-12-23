$ErrorActionPreference = "Continue"

try {
    $InputDir   = "D:\ALEX\Tmp2"
    $OutputDir  = ""
    $Suffix     = "_V1"
    $Throttle   = 6                                          # thread count
    $Fx         = "bass=g=3.5:f=90:w=0.7,extrastereo=m=1.15"
    $TargetLufs = -14
    $TruePeakDb = -1.5
    $Mp3Quality = 0

    if (-not (Test-Path -LiteralPath $InputDir)) {
        Write-Host "Folder not found: $InputDir" -ForegroundColor Red
        return
    }

    $resolvedIn = (Resolve-Path -LiteralPath $InputDir).Path.TrimEnd('\', '/')
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $parentDir  = Split-Path -Path $resolvedIn -Parent
        $folderName = Split-Path -Path $resolvedIn -Leaf
        $OutputDir  = Join-Path $parentDir ($folderName + $Suffix)
    }

    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

    $files = @(Get-ChildItem -LiteralPath $resolvedIn -Recurse -File | Where-Object { $_.Extension -in ".flac", ".mp3" })
    if ($files.Count -eq 0) {
        Write-Warning "No .flac or .mp3 files found."
        return
    }

    $pool = [runspacefactory]::CreateRunspacePool(1, $Throttle)
    $pool.Open()

    $worker = {
        param($InFile, $OutFile, $Fx, $TargetLufs, $TruePeakDb, $Mp3Quality)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()

        $measureChain = "$Fx,loudnorm=I=${TargetLufs}:TP=${TruePeakDb}:LRA=11:print_format=json"
        $rawLog = (& ffmpeg -hide_banner -nostats -loglevel error -i $InFile -af $measureChain -f null - 2>&1) | Out-String
        if ([string]::IsNullOrWhiteSpace($rawLog)) {
            $rawLog = (& ffmpeg -hide_banner -nostats -loglevel info -i $InFile -af $measureChain -f null - 2>&1) | Out-String
        }

        $match = [regex]::Match($rawLog, '\{[\s\S]*?"input_tp"[\s\S]*?\}')
        if (-not $match.Success) {
            return [PSCustomObject]@{ Ok = $false; Name = (Split-Path $InFile -Leaf); Sec = [math]::Round($sw.Elapsed.TotalSeconds, 1); Msg = "JSON parse failed" }
        }

        $m = $match.Value | ConvertFrom-Json
        $applyChain = "$Fx,loudnorm=I=${TargetLufs}:TP=${TruePeakDb}:LRA=11:measured_I=$($m.input_i):measured_TP=$($m.input_tp):measured_LRA=$($m.input_lra):measured_thresh=$($m.input_thresh):offset=$($m.target_offset):linear=true"

        & ffmpeg -hide_banner -nostats -loglevel error -y -i $InFile -af $applyChain -map 0:a -map 0:v? -c:v copy -c:a libmp3lame -q:a $Mp3Quality $OutFile 2>$null
        $ok = ($LASTEXITCODE -eq 0)

        return [PSCustomObject]@{
            Ok   = $ok
            Name = (Split-Path $InFile -Leaf)
            Sec  = [math]::Round($sw.Elapsed.TotalSeconds, 1)
            Msg  = if ($ok) { "OK" } else { "Encode failed" }
        }
    }

    $jobs = New-Object System.Collections.Generic.List[object]
    $skipped = 0

    foreach ($file in $files) {
        $relDir = Split-Path -Path $file.FullName -Parent
        if ($relDir.Length -gt $resolvedIn.Length) {
            $relSub = $relDir.Substring($resolvedIn.Length).TrimStart('\', '/')
            $parts  = $relSub -split '[\\/]+'
            $parts[$parts.Length - 1] = $parts[$parts.Length - 1] + $Suffix
            $destDir = Join-Path $OutputDir ($parts -join '\')
        }
        else {
            $destDir = $OutputDir
        }

        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        $out = Join-Path $destDir ($file.BaseName + ".mp3")

        if (Test-Path -LiteralPath $out) { $skipped++; continue }

        $ps = [powershell]::Create().AddScript($worker).AddParameters(@{
            InFile     = $file.FullName
            OutFile    = $out
            Fx         = $Fx
            TargetLufs = $TargetLufs
            TruePeakDb = $TruePeakDb
            Mp3Quality = $Mp3Quality
        })
        $ps.RunspacePool = $pool
        $jobs.Add([PSCustomObject]@{ Pipe = $ps; Handle = $ps.BeginInvoke() })
    }

    $total = $jobs.Count
    $done  = 0
    $batchSw = [System.Diagnostics.Stopwatch]::StartNew()

    while ($jobs.Count -gt 0) {
        for ($i = $jobs.Count - 1; $i -ge 0; $i--) {
            $j = $jobs[$i]
            if ($j.Handle.IsCompleted) {
                $res = $j.Pipe.EndInvoke($j.Handle)
                $j.Pipe.Dispose()
                $jobs.RemoveAt($i)
                $done++

                if ($res.Ok) {
                    Write-Host "[$done/$total] $($res.Name) ($($res.Sec)s)" -ForegroundColor Gray
                } else {
                    Write-Warning "[$done/$total] $($res.Name): $($res.Msg)"
                }
            }
        }
        Start-Sleep -Milliseconds 250
    }

    $pool.Close()
    $pool.Dispose()

    Write-Host "Done: $done encoded, $skipped skipped in $([math]::Round($batchSw.Elapsed.TotalSeconds, 1))s -> '$OutputDir'" -ForegroundColor Green
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Read-Host "Press Enter to close"
}