# 0. 게임과 런쳐를 끕니다
# 1. 우상단의 Raw 버튼을 눌러서 game/ 폴더 안에다 이 스크립트를 저장하세요
# 2. 우클릭 - Powershell로 실행
#    스크립트가 게임 파일이 깨졌는지 확인하고, 깨진 파일을 별도 폴더에 다시 다운로드합니다
# 3. game/ 옆에 있는 별도 폴더 (game-버전명) 내용물을 game 폴더 안에 덮어쓰세요
# 4. 2-3번 반복
# 5. 아무것도 다운받지 않으면 아무 문제 없습니다
#
# 실시간 진행률 표시 + 병렬 다운로드
param (
    [string]$WorkingDirectory,
    [int]$Parallel = 16
)
# Self-elevate the script if required
if (-Not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {
    if ([int](Get-CimInstance -Class Win32_OperatingSystem | Select-Object -ExpandProperty BuildNumber) -ge 6000) {
        $CurrentDirectory = $PWD.Path
        # The elevated process does not inherit a process-scoped execution policy, so pass Bypass explicitly.
        $CommandLine = "-ExecutionPolicy Bypass " +
                      "-File `"" + $MyInvocation.MyCommand.Path + "`" " +
                      "-WorkingDirectory `"$CurrentDirectory`" " +
                      "-Parallel $Parallel " +
                      $MyInvocation.UnboundArguments
        # Re-launch with the same edition (pwsh 7 or Windows PowerShell 5.1) that is running now.
        $HostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }

        Start-Process -FilePath $HostExe -Verb Runas -ArgumentList $CommandLine
        Exit
    }
}
if ($WorkingDirectory) {
    Set-Location -Path $WorkingDirectory
    Write-Host "Working Directory: $WorkingDirectory"
}
$AllowedHosts = @('fcdp.ff14.co.kr')
# Returns an https URL string, or $null if the URL is not http/https on an allowed host.
# The file list still advertises http:// download URLs; the same host serves the same files over https.
function ConvertTo-AllowedHttpsUrl {
    param([string]$Url)
    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri)) { return $null }
    if (@('http', 'https') -notcontains $uri.Scheme) { return $null }
    if ($AllowedHosts -notcontains $uri.Host) { return $null }
    $builder = [UriBuilder]::new($uri)
    $builder.Scheme = 'https'
    $builder.Port = -1
    return $builder.Uri.AbsoluteUri
}
# Returns the absolute path of $RelativePath under $Root, or $null if it is unsafe or would leave $Root.
# The file list names files like "/movie/ex1/00004.bk2", so a single leading "/" means "from the root".
function Resolve-SafeChildPath {
    param([string]$Root, [string]$RelativePath)
    $rel = $RelativePath -replace '^/', ''
    if ([string]::IsNullOrWhiteSpace($rel) -or $rel -match '^[\\/]') { return $null }
    $invalidChars = [IO.Path]::GetInvalidFileNameChars()
    $badSegments = @($rel -split '[\\/]' | Where-Object {
        $_ -eq '' -or $_ -eq '.' -or $_ -eq '..' -or $_.IndexOfAny($invalidChars) -ge 0 -or $_ -ne $_.TrimEnd(' ', '.')
    })
    if ($badSegments.Count -gt 0) { return $null }
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $full = [IO.Path]::GetFullPath([IO.Path]::Combine($rootFull, $rel))
    if (-not $full.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) { return $null }
    return $full
}
# Get JSON data
try {
    $JSON = Invoke-RestMethod -Uri "https://fcdp.ff14.co.kr/FileListGame.json" -ErrorAction Stop
}
catch {
    Write-Host "ERROR: Failed to download file list from server." -ForegroundColor Red
    Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "`nPlease check your internet connection and try again." -ForegroundColor Yellow
    Read-Host "Press Enter to exit"
    exit 1
}
$VERSION = [string]$JSON.Version
$BASE_URL = ConvertTo-AllowedHttpsUrl -Url $JSON.URL
# Version becomes part of the output folder name, so allow only dotted numbers such as 2026.12.01.01.
if ($VERSION -notmatch '^[0-9]+(\.[0-9]+)*$' -or -not $BASE_URL) {
    Write-Host "ERROR: The file list has an unexpected Version or URL. Nothing was downloaded." -ForegroundColor Red
    Write-Host "  Version: $($JSON.Version)" -ForegroundColor Red
    Write-Host "  URL: $($JSON.URL)" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}
$BASE_URL = $BASE_URL.TrimEnd('/')
# Absolute paths: background jobs do not share this session's current directory.
$GameRoot = (Get-Location).ProviderPath
$TargetRoot = [IO.Path]::GetFullPath([IO.Path]::Combine($GameRoot, '..', "game-$VERSION"))
Write-Host "Version: $VERSION"
Write-Host "Base URL: $BASE_URL"
Write-Host "Parallel Download: $Parallel threads"
Write-Host ""
function Test-FileIntegrity {
    param (
        [string]$Path,
        [long]$ExpectedSize,
        [string]$ExpectedHash
    )
    if (-not (Test-Path $Path)) {
        return $false
    }
    $actualSize = (Get-Item $Path).Length
    if ($ExpectedSize -ne $actualSize) {
        return $false
    }
    $actualHash = (Get-FileHash -Path $Path -Algorithm MD5).Hash.ToLower()
    if ($ExpectedHash -ne $actualHash) {
        return $false
    }
    return $true
}
function Format-FileSize {
    param([long]$Bytes)
    
    if ($Bytes -ge 1GB) {
        return "{0:N2} GB" -f ($Bytes / 1GB)
    }
    elseif ($Bytes -ge 1MB) {
        return "{0:N2} MB" -f ($Bytes / 1MB)
    }
    elseif ($Bytes -ge 1KB) {
        return "{0:N2} KB" -f ($Bytes / 1KB)
    }
    else {
        return "$Bytes B"
    }
}
function Get-ProgressBar {
    param(
        [int]$Percent,
        [int]$Width = 20
    )
    
    $filled = [math]::Floor($Width * $Percent / 100)
    $empty = $Width - $filled
    
    $bar = ""
    $bar += "█" * $filled
    $bar += "░" * $empty
    
    return $bar
}
# ============================================================================
# 1단계: 파일 검사
# ============================================================================
Write-Host "=== Step 1: Checking files ===" -ForegroundColor Cyan
$downloadList = [System.Collections.ArrayList]::new()
$totalFiles = $JSON.FileList.Count
$checkedCount = 0
$corruptCount = 0
foreach ($file in $JSON.FileList) {
    $path = $file.Name
    $size = $file.Size
    $hash = $file.CheckSum.ToLower()
    if ($path -eq "nvngx_dlss.dll") {
        $checkedCount++
        continue
    }
    $checkedCount++
    $localPath = Resolve-SafeChildPath -Root $GameRoot -RelativePath $path
    $targetPath = Resolve-SafeChildPath -Root $TargetRoot -RelativePath $path
    $url = ConvertTo-AllowedHttpsUrl -Url ("$BASE_URL/" + (($path -replace '^/', '') -replace '\\', '/'))
    if (-not $localPath -or -not $targetPath -or -not $url) {
        Write-Host ""
        Write-Host "ERROR: The file list has an unsafe file name. Nothing was downloaded." -ForegroundColor Red
        Write-Host "  Name: $path" -ForegroundColor Red
        Read-Host "Press Enter to exit"
        exit 1
    }
    $percent = [math]::Floor(($checkedCount / $totalFiles) * 100)
    $progressBar = Get-ProgressBar -Percent $percent -Width 30
    $statusLine = "`rChecking: $progressBar {0,3}% ({1}/{2}) | Corrupt: {3}" -f $percent, $checkedCount, $totalFiles, $corruptCount
    Write-Host $statusLine -NoNewline
    if (-not (Test-FileIntegrity -Path $localPath -ExpectedSize $size -ExpectedHash $hash)) {
        $corruptCount++
        $downloadList.Add(@{
            Name = $path
            Size = $size
            Hash = $hash
            Url = $url
            TargetPath = $targetPath
            ShortName = Split-Path -Path $path -Leaf
        }) | Out-Null
    }
}
Write-Host ""
Write-Host "Check complete: $totalFiles files scanned, $corruptCount corrupted." -ForegroundColor Green
if ($downloadList.Count -eq 0) {
    Write-Host "`n=== All files are OK! ===" -ForegroundColor Green
    Read-Host "Press Enter to exit"
    exit 0
}
$totalSize = ($downloadList | ForEach-Object { $_.Size } | Measure-Object -Sum).Sum
$totalSizeGB = [math]::Round($totalSize / 1GB, 2)
Write-Host "`n=== Step 2: Downloading files ===" -ForegroundColor Cyan
Write-Host "Files to download: $($downloadList.Count)" -ForegroundColor Yellow
Write-Host "Total size: $totalSizeGB GB" -ForegroundColor Yellow
Write-Host ""
# ============================================================================
# 2단계: 병렬 다운로드 + 실시간 진행률 (동시에!)
# ============================================================================
$jobs = @{}
$downloadStates = @{}
$completed = 0
$failed = @()
$startTime = Get-Date
$nextJobIndex = 0
$maxDisplay = [math]::Min($Parallel, 15)
$screenInitialized = $false
# Ctrl+C 시 잔여 Job 정리
$null = Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
    Get-Job | Remove-Job -Force
}
# 메인 루프: Job 시작 + 모니터링 동시 수행
try {
while ($completed -lt $downloadList.Count) {
    # 1. 새 Job 시작 (동시 실행 제한)
    while ($nextJobIndex -lt $downloadList.Count -and (Get-Job -State Running).Count -lt $Parallel) {
        $item = $downloadList[$nextJobIndex]
        $targetPath = $item.TargetPath
        $targetDir = Split-Path -Path $targetPath -Parent
        
        if (-not (Test-Path $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        
        $job = Start-Job -ScriptBlock {
            param($Url, $OutputPath, $ExpectedSize, $ExpectedHash, $MaxRetries)
            
            function Test-FileIntegrity {
                param($Path, $ExpectedSize, $ExpectedHash)
                if (-not (Test-Path $Path)) { return $false }
                $actualSize = (Get-Item $Path).Length
                if ($ExpectedSize -ne $actualSize) { return $false }
                $actualHash = (Get-FileHash -Path $Path -Algorithm MD5).Hash.ToLower()
                return ($actualHash -eq $ExpectedHash)
            }
            
            $lastError = ""
            for ($retry = 0; $retry -lt $MaxRetries; $retry++) {
                try {
                    if ($retry -gt 0) { Start-Sleep -Seconds (2 * $retry) }
                    Invoke-WebRequest -Uri $Url -OutFile $OutputPath -UseBasicParsing
                    
                    if (Test-FileIntegrity -Path $OutputPath -ExpectedSize $ExpectedSize -ExpectedHash $ExpectedHash) {
                        return @{ Success = $true }
                    }
                    else {
                        Remove-Item -Path $OutputPath -Force -ErrorAction SilentlyContinue
                        $lastError = "Integrity check failed"
                    }
                }
                catch {
                    if (Test-Path $OutputPath) {
                        Remove-Item -Path $OutputPath -Force -ErrorAction SilentlyContinue
                    }
                    $lastError = $_.Exception.Message
                }
            }
            return @{ Success = $false; Error = "$lastError (after $MaxRetries attempts)" }
        } -ArgumentList @($item.Url, $targetPath, $item.Size, $item.Hash, 3)
        
        $jobs[$nextJobIndex] = @{
            Job = $job
            Item = $item
            TargetPath = $targetPath
            Index = $nextJobIndex
            StartTime = Get-Date
        }
        
        $downloadStates[$nextJobIndex] = @{
            Name = $item.ShortName
            Size = $item.Size
            CurrentSize = 0
            Percent = 0
            Status = "Downloading"
            Speed = 0
            Path = $targetPath
        }
        
        $nextJobIndex++
    }
    
    # 2. 화면 업데이트 (실시간 진행률)
    # 첫 반복에서만 화면 초기화, 이후에는 커서만 이동
    if (-not $screenInitialized) {
        Clear-Host
        $screenInitialized = $true
    }
    [Console]::SetCursorPosition(0, 0)
    
    # 헤더 다시 출력
    $padWidth = [Console]::WindowWidth - 1
    Write-Host ("=== Downloading ===".PadRight($padWidth)) -ForegroundColor Cyan
    Write-Host (" ".PadRight($padWidth))
    
    # 활성 Job들의 진행률 표시
    $activeJobs = $jobs.Values | Where-Object { $_.Job.State -eq "Running" }
    $displayJobs = $activeJobs | Select-Object -First $maxDisplay
    
    $displayCount = 0
    foreach ($jobInfo in $displayJobs) {
        $state = $downloadStates[$jobInfo.Index]
        
        # 파일 크기 체크
        if (Test-Path $jobInfo.TargetPath) {
            $currentSize = (Get-Item $jobInfo.TargetPath).Length
            $state.CurrentSize = $currentSize
            
            if ($state.Size -gt 0) {
                $state.Percent = [math]::Min([math]::Floor(($currentSize / $state.Size) * 100), 99)
            }
            
            # 속도 계산
            $elapsed = ((Get-Date) - $jobInfo.StartTime).TotalSeconds
            if ($elapsed -gt 0 -and $currentSize -gt 0) {
                $state.Speed = [math]::Round(($currentSize / $elapsed) / 1MB, 2)
            }
        }
        
        # 진행률 바 생성
        $progressBar = Get-ProgressBar -Percent $state.Percent -Width 20
        $sizeStr = "{0}/{1}" -f (Format-FileSize $state.CurrentSize), (Format-FileSize $state.Size)
        
        # 파일명 길이 제한
        $displayName = $state.Name
        if ($displayName.Length -gt 30) {
            $displayName = $displayName.Substring(0, 27) + "..."
        }
        
        # 한 줄 출력 (패딩으로 잔상 제거)
        $line = "[{0:D2}] {1,-33} {2} {3,3}% {4,15} {5,8} MB/s" -f `
            $jobInfo.Index,
            $displayName,
            $progressBar,
            $state.Percent,
            $sizeStr,
            $state.Speed
        
        Write-Host ($line.PadRight($padWidth))
        $displayCount++
    }
    
    # 빈 슬롯 채우기 (이전 줄 잔상 제거)
    for ($i = $displayCount; $i -lt $maxDisplay; $i++) {
        Write-Host (" ".PadRight($padWidth))
    }
    
    # 요약 정보
    $totalElapsed = ((Get-Date) - $startTime).TotalSeconds
    $totalDownloaded = ($downloadStates.Values | Measure-Object -Property CurrentSize -Sum).Sum
    $avgSpeed = if ($totalElapsed -gt 0) { 
        [math]::Round(($totalDownloaded / $totalElapsed) / 1MB, 2) 
    } else { 0 }
    
    Write-Host (" ".PadRight($padWidth))
    Write-Host (("━" * 80).PadRight($padWidth)) -ForegroundColor DarkGray
    
    # 경과 시간 및 예상 남은 시간 계산
    $elapsedSpan = [TimeSpan]::FromSeconds($totalElapsed)
    $elapsedStr = "{0:D2}:{1:D2}:{2:D2}" -f [int]$elapsedSpan.TotalHours, $elapsedSpan.Minutes, $elapsedSpan.Seconds
    $etaStr = "calculating..."
    if ($completed -gt 0 -and $completed -lt $downloadList.Count) {
        $avgPerFile = $totalElapsed / $completed
        $remaining = ($downloadList.Count - $completed) * $avgPerFile
        $etaSpan = [TimeSpan]::FromSeconds($remaining)
        $etaStr = "{0:D2}:{1:D2}:{2:D2}" -f [int]$etaSpan.TotalHours, $etaSpan.Minutes, $etaSpan.Seconds
    }
    
    Write-Host (("Progress: {0}/{1} completed | Active: {2}/{3} | Speed: {4} MB/s" -f `
        $completed, $downloadList.Count,
        $activeJobs.Count, $Parallel, $avgSpeed).PadRight($padWidth)) -ForegroundColor Yellow
    Write-Host (("Elapsed: {0} | ETA: {1} | Queue: {2} waiting" -f `
        $elapsedStr, $etaStr, ($downloadList.Count - $nextJobIndex)).PadRight($padWidth)) -ForegroundColor Yellow
    
    # 3. 완료된 Job 처리
    $completedJobs = $jobs.Values | Where-Object { $_.Job.State -eq "Completed" }
    foreach ($jobInfo in $completedJobs) {
        $result = Receive-Job -Job $jobInfo.Job
        Remove-Job -Job $jobInfo.Job
        
        $state = $downloadStates[$jobInfo.Index]
        
        if ($result.Success) {
            $state.Status = "Completed"
            $state.Percent = 100
            $state.CurrentSize = $state.Size
        }
        else {
            $state.Status = "Failed"
            $failed += @{ Name = $jobInfo.Item.Name; Error = $result.Error }
        }
        
        $completed++
        $jobs.Remove($jobInfo.Index)
    }
    
    # 4. 실패한 Job 처리 (무한루프 방지)
    $failedJobs = $jobs.Values | Where-Object { $_.Job.State -eq "Failed" }
    foreach ($jobInfo in $failedJobs) {
        try { $errorMsg = (Receive-Job -Job $jobInfo.Job 2>&1) -join "; " } catch { $errorMsg = "Job failed unexpectedly" }
        Remove-Job -Job $jobInfo.Job -Force
        
        $state = $downloadStates[$jobInfo.Index]
        $state.Status = "Failed"
        $failed += @{ Name = $jobInfo.Item.Name; Error = $errorMsg }
        
        $completed++
        $jobs.Remove($jobInfo.Index)
    }
    
    Start-Sleep -Milliseconds 500
}
# 최종 정리
Get-Job | Remove-Job -Force
}
finally {
    # 중단되더라도 잔여 Job 정리
    Get-Job | Remove-Job -Force -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier PowerShell.Exiting -ErrorAction SilentlyContinue
}
# ============================================================================
# 3단계: 결과 요약
# ============================================================================
Clear-Host
Write-Host "`n=== Download Complete ===" -ForegroundColor Cyan
Write-Host "Success: $($downloadList.Count - $failed.Count)/$($downloadList.Count)" -ForegroundColor Green
if ($failed.Count -gt 0) {
    Write-Host "`nFailed files:" -ForegroundColor Red
    foreach ($f in $failed) {
        Write-Host "  - $($f.Name): $($f.Error)" -ForegroundColor Red
    }
    Write-Host "`nYou can run this script again to retry failed downloads." -ForegroundColor Yellow
}
Write-Host "`nDownloaded files location: $TargetRoot" -ForegroundColor Yellow
Write-Host "Please copy contents to game folder and overwrite." -ForegroundColor Yellow
Read-Host "Press Enter to exit"
