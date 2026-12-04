param(
    [Parameter(Mandatory = $true)]
    [string] $ZipPath,

    [string] $SampleProject = '',
    [switch] $InPlace,
    [string] $Heap = '',
    [int] $Cpus = 0,
    [int] $IndexTimeoutSec = 120,
    [int] $Port = 39547,
    [switch] $AsciiPaths,
    [switch] $KeepTemp
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Get-Sha256Lower([string]$path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
}

function Invoke-JsonApi([string]$method, [string]$url, [hashtable]$headers, $body = $null) {
    $params = @{
        Method      = $method
        Uri         = $url
        Headers     = $headers
        TimeoutSec  = 20
        UseBasicParsing = $true
    }
    if ($null -ne $body) {
        $params.ContentType = 'application/json; charset=utf-8'
        $params.Body = [System.Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Depth 10 -Compress))
    }
    return Invoke-WebRequest @params
}

function Parse-McpResponse($response) {
    $raw = ''
    if ($null -ne $response.RawContentStream) {
        $response.RawContentStream.Position = 0
        $reader = New-Object System.IO.StreamReader($response.RawContentStream, [System.Text.Encoding]::UTF8)
        $raw = $reader.ReadToEnd()
    } else {
        $raw = $response.Content
        if ($raw -is [byte[]]) {
            $raw = [System.Text.Encoding]::UTF8.GetString($raw)
        }
    }
    $trimmed = $raw.Trim()
    if ($trimmed.StartsWith('{')) {
        return ($trimmed | ConvertFrom-Json)
    }
    foreach ($line in ($trimmed -split "`r?`n")) {
        if ($line.StartsWith('data:')) {
            $payload = $line.Substring(5).Trim()
            if ($payload.StartsWith('{')) {
                return ($payload | ConvertFrom-Json)
            }
        }
    }
    throw "Could not parse MCP response: $trimmed"
}

$suiteRoot = Split-Path -Parent $PSScriptRoot
$workBase = Join-Path $suiteRoot ('work\smoke-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
# Deliberately test spaces (and Cyrillic characters when Windows ACP supports them).
$bundleDir = Join-Path $workBase $(if ($AsciiPaths) { 'BSL Desktop Test' } else { 'Комплект Desktop Тест' })
$dataDir = Join-Path $workBase $(if ($AsciiPaths) { 'Client Data' } else { 'Данные клиента' })
$projectDir = if ($InPlace -and $SampleProject) { $SampleProject } else { Join-Path $workBase $(if ($AsciiPaths) { 'Project 1C Test' } else { 'Проект 1С Тест' }) }
$managedDir = Join-Path $dataDir 'managed'
$indexDir = Join-Path $dataDir 'index'
$tmpDir = Join-Path $dataDir 'tmp'
$logsDir = Join-Path $dataDir 'logs'

$javaProc = $null
$hubProc = $null
$javaOutTask = $null
$javaErrTask = $null
$javaLogBuilder = New-Object System.Text.StringBuilder

try {
    foreach ($d in @($bundleDir, $managedDir, $indexDir, $tmpDir, $logsDir, $projectDir)) {
        [void][IO.Directory]::CreateDirectory($d)
    }

    Write-Host "1. Extracting $ZipPath -> $bundleDir"
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $bundleDir)

    Write-Host '2. Verifying component SHA-256 against versions.json'
    $versions = Get-Content -LiteralPath (Join-Path $bundleDir 'versions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($comp in $versions.components) {
        $full = Join-Path $bundleDir ($comp.file -replace '/', '\')
        if (!(Test-Path -LiteralPath $full)) { throw "Missing component in archive: $($comp.file)" }
        $actual = Get-Sha256Lower $full
        if ($actual -ine $comp.sha256) { throw "SHA-256 mismatch for $($comp.file): expected $($comp.sha256), got $actual" }
    }
    Write-Host "   Verified $($versions.components.Count) components."

    if ($SampleProject -and (Test-Path -LiteralPath $SampleProject)) {
        if (!$InPlace) {
            $null = & robocopy $SampleProject $projectDir /E /NFL /NDL /NJH /NJS /NP
            if ($LASTEXITCODE -ge 8) { throw "Failed to copy sample project ($LASTEXITCODE)" }
            $global:LASTEXITCODE = 0
        }
    } else {
        $modDir = Join-Path $projectDir 'CommonModules\Проверка\Ext'
        [void][IO.Directory]::CreateDirectory($modDir)
        Set-Content -LiteralPath (Join-Path $modDir 'Module.bsl') -Encoding UTF8 -Value @"
Функция ПолучитьЧисло() Экспорт
    Возврат 42;
КонецФункции

Процедура Служебная()
    Значение = 1;
КонецПроцедуры
"@
    }

    $bslFile = (Get-ChildItem -LiteralPath $projectDir -Filter '*.bsl' -Recurse | Select-Object -First 1).FullName
    if (!$bslFile) { throw "No .bsl file found in $projectDir" }

    $token = [Guid]::NewGuid().ToString('N') + [Guid]::NewGuid().ToString('N')
    $tokenFile = Join-Path $tmpDir 'control.token'
    [IO.File]::WriteAllText($tokenFile, $token, (New-Object System.Text.UTF8Encoding($false)))

    Write-Host '3. Starting bundled bslls-sqlite (Java 25) + local BSL Hub'
    $javaExe = Join-Path $bundleDir 'java\bin\java.exe'
    $jarFile = Join-Path $bundleDir 'bslls-sqlite.jar'
    $hubExe = Join-Path $bundleDir 'bsl-sync-hub.exe'
    $javaOut = Join-Path $logsDir 'java.stdout.log'
    $javaErr = Join-Path $logsDir 'java.stderr.log'
    $hubOut = Join-Path $logsDir 'hub.stdout.log'
    $hubErr = Join-Path $logsDir 'hub.stderr.log'

    $javaArgs = New-Object System.Collections.Generic.List[string]
    $releaseFile = Join-Path $bundleDir 'java\release'
    $isOpenJ9 = (Test-Path -LiteralPath $releaseFile) -and ((Get-Content -LiteralPath $releaseFile -Raw) -match 'openj9|semeru')
    if ($isOpenJ9) {
        $sccDir = Join-Path $dataDir 'scc'
        [void][IO.Directory]::CreateDirectory($sccDir)
        [void]$javaArgs.Add('-Xms128m')
        if (![string]::IsNullOrWhiteSpace($Heap)) {
            [void]$javaArgs.Add("-Xmx$($Heap.Trim())")
        }
        if ($Cpus -gt 0) {
            [void]$javaArgs.Add("-XX:ActiveProcessorCount=$Cpus")
        }
        [void]$javaArgs.Add('-XX:+IdleTuningGcOnIdle')
        [void]$javaArgs.Add('-XX:+IdleTuningCompactOnIdle')
        [void]$javaArgs.Add('-XX:IdleTuningMinIdleWaitTime=30')
        [void]$javaArgs.Add("`"-Xshareclasses:name=bslls-sqlite,cacheDir=$sccDir,nonfatal`"")
        [void]$javaArgs.Add('-Xscmx160m')
        [void]$javaArgs.Add('-Xscmaxaot48m')
    } else {
        [void]$javaArgs.Add('-XX:+UseCompactObjectHeaders')
        if (![string]::IsNullOrWhiteSpace($Heap)) {
            [void]$javaArgs.Add("-Xmx$($Heap.Trim())")
        }
        if ($Cpus -gt 0) {
            [void]$javaArgs.Add("-XX:ActiveProcessorCount=$Cpus")
        }
    }
    [void]$javaArgs.Add('-Dserver.address=127.0.0.1')
    [void]$javaArgs.Add('-Dserver.port=0')
    [void]$javaArgs.Add("`"-Djava.io.tmpdir=$tmpDir`"")
    [void]$javaArgs.Add("`"-Duser.home=$dataDir`"")
    [void]$javaArgs.Add('--enable-native-access=ALL-UNNAMED')
    [void]$javaArgs.Add('-jar')
    [void]$javaArgs.Add("`"$jarFile`"")
    [void]$javaArgs.Add('mcp')
    [void]$javaArgs.Add('--protocol')
    [void]$javaArgs.Add('streamable')
    [void]$javaArgs.Add('--hub-managed')
    [void]$javaArgs.Add('--hub-external-roots')
    [void]$javaArgs.Add("`"--hub-workspace-root=$managedDir`"")
    [void]$javaArgs.Add("`"--hub-cache-root=$indexDir`"")
    [void]$javaArgs.Add("`"--hub-control-token-file=$tokenFile`"")

    $psiJava = New-Object System.Diagnostics.ProcessStartInfo
    $psiJava.FileName = $javaExe
    $psiJava.WorkingDirectory = $dataDir
    $psiJava.Arguments = ($javaArgs -join ' ')
    $psiJava.UseShellExecute = $false
    $psiJava.RedirectStandardOutput = $true
    $psiJava.RedirectStandardError = $true
    $psiJava.CreateNoWindow = $true
    # Deliberately verify zero BSL_HUB_* env vars are required for bslls-sqlite.
    foreach ($envKey in @('BSL_HUB_EXTERNAL_ROOTS', 'BSL_HUB_WORKSPACE_ROOT', 'BSL_HUB_CACHE_ROOT', 'BSL_HUB_CONTROL_TOKEN_FILE')) {
        if ($psiJava.EnvironmentVariables.ContainsKey($envKey)) {
            $psiJava.EnvironmentVariables.Remove($envKey)
        }
    }

    $javaProc = [System.Diagnostics.Process]::Start($psiJava)
    $javaPort = $null
    $deadline = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $deadline) {
        if ($javaProc.HasExited) {
            $restOut = $javaProc.StandardOutput.ReadToEnd()
            $restErr = $javaProc.StandardError.ReadToEnd()
            throw "Java exited prematurely with code $($javaProc.ExitCode)`nSTDOUT:`n$($javaLogBuilder.ToString())$restOut`nSTDERR:`n$restErr"
        }
        $line = $javaProc.StandardOutput.ReadLine()
        if ($null -ne $line) {
            [void]$javaLogBuilder.AppendLine($line)
            if ($line -match 'Tomcat started on port ([0-9]+) \(http\)') {
                $javaPort = $Matches[1]
                break
            }
        }
    }
    if (!$javaPort) { throw 'Timed out waiting for bslls-sqlite HTTP port' }

    # Drain stdout/stderr asynchronously and flush full log on exit.
    $javaOutTask = $javaProc.StandardOutput.ReadToEndAsync()
    $javaErrTask = $javaProc.StandardError.ReadToEndAsync()

    $hubAddr = "127.0.0.1:$Port"
    $psiHub = New-Object System.Diagnostics.ProcessStartInfo
    $psiHub.FileName = $hubExe
    $psiHub.WorkingDirectory = $dataDir
    $psiHub.UseShellExecute = $false
    $psiHub.RedirectStandardOutput = $true
    $psiHub.RedirectStandardError = $true
    $psiHub.CreateNoWindow = $true
    $psiHub.EnvironmentVariables['BSL_HUB_LOCAL'] = '1'
    $psiHub.EnvironmentVariables['HUB_ADDR'] = $hubAddr
    $psiHub.EnvironmentVariables['BSL_ENDPOINT'] = "http://127.0.0.1:$javaPort/mcp"
    $psiHub.EnvironmentVariables['BSL_HUB_CONTROL_TOKEN_FILE'] = $tokenFile
    $psiHub.EnvironmentVariables['BSL_LOCAL_DATA_DIR'] = $dataDir
    $psiHub.EnvironmentVariables['BSL_HUB_CONTROL_URL'] = "http://127.0.0.1:$javaPort/_hub/v1"

    $hubProc = [System.Diagnostics.Process]::Start($psiHub)
    $hubOutTask = $hubProc.StandardOutput.ReadToEndAsync()
    $hubErrTask = $hubProc.StandardError.ReadToEndAsync()

    $headers = @{ 'X-BSL-Hub-Token' = $token }
    $hubBase = "http://$hubAddr"
    $health = $null
    $lastHealthErr = ''
    $healthDeadline = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $healthDeadline) {
        if ($hubProc.HasExited) {
            throw "Local BSL Hub exited ($($hubProc.ExitCode))`nOUT: $($hubOutTask.Result)`nERR: $($hubErrTask.Result)"
        }
        try {
            $resp = Invoke-JsonApi 'GET' "$hubBase/healthz" $headers
            if ($resp.StatusCode -eq 200) {
                $health = $resp.Content | ConvertFrom-Json
                break
            }
        } catch {
            $lastHealthErr = $_.Exception.Message
            Start-Sleep -Milliseconds 300
        }
    }
    if (!$health) {
        $hOut = if ($hubOutTask.IsCompleted) { $hubOutTask.Result } else { '' }
        $hErr = if ($hubErrTask.IsCompleted) { $hubErrTask.Result } else { '' }
        throw "Local BSL Hub did not become healthy. Last error: $lastHealthErr`nHub exited=$($hubProc.HasExited)`nOUT: $hOut`nERR: $hErr"
    }
    Write-Host "   Runtime healthy: Hub=$($health.hubVersion) bslls-sqlite=$($health.analyzerVersion) MCP=$hubBase/mcp"

    Write-Host '4. Registering project (in-place) and waiting for cold indexing + telemetry'
    # Client resolves Windows junctions (e.g. C:\dev.vibe -> C:\dev\#vibe) before PutProject.
    $projectRealDir = $projectDir -replace '^C:\\dev\.vibe(?=[\\/]|$)', 'C:\dev\#vibe'
    $bslRealFile = $bslFile -replace '^C:\\dev\.vibe(?=[\\/]|$)', 'C:\dev\#vibe'
    $projectId = [Guid]::NewGuid().ToString()
    $swIndex = [System.Diagnostics.Stopwatch]::StartNew()
    $null = Invoke-JsonApi 'PUT' "$hubBase/local/v1/projects/$projectId" $headers @{ name = 'smoke_test'; root = $projectRealDir }

    $status = $null
    $idxDeadline = (Get-Date).AddSeconds($IndexTimeoutSec)
    $lastStage = ''
    $lastLoggedAt = Get-Date
    $observedStages = New-Object System.Collections.Generic.List[string]
    while ((Get-Date) -lt $idxDeadline) {
        $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
        $status = $resp.Content | ConvertFrom-Json
        if ($status.state -eq 'ready') { break }
        if ($status.state -eq 'unavailable') { throw "Indexing failed: $($status.message)" }
        $stage = [string]$status.progressStage
        if ($stage -and !$observedStages.Contains($stage)) {
            [void]$observedStages.Add($stage)
        }
        $now = Get-Date
        if ($stage -ne $lastStage -or ($now - $lastLoggedAt).TotalSeconds -ge 5) {
            $pct = if ($status.progressTotal -gt 0) { [int](([double]$status.progressCurrent / [double]$status.progressTotal) * 100) } else { 0 }
            Write-Host ("   [{0,5:F1}s] progress: stage={1} {2}/{3} ({4}%)" -f $swIndex.Elapsed.TotalSeconds, $stage, $status.progressCurrent, $status.progressTotal, $pct)
            $lastStage = $stage
            $lastLoggedAt = $now
        }
        Start-Sleep -Milliseconds 300
    }
    $swIndex.Stop()
    if ($status.state -ne 'ready') { throw "Timed out waiting for project ready (state=$($status.state))" }
    if (!$status.indexingStartedAt -or !$status.indexedAt -or $status.lastBuildKind -ne 'full' -or $status.documents -lt 1) {
        throw "Unexpected telemetry payload: $($status | ConvertTo-Json -Compress)"
    }
    Write-Host ("   Indexed OK in {0:F2}s wall-clock: kind={1} docs={2} durationMs={3} stages=[{4}]" -f $swIndex.Elapsed.TotalSeconds, $status.lastBuildKind, $status.documents, $status.lastBuildDurationMs, ($observedStages -join ','))

    Write-Host '5. Verifying MCP initialize, list_workspace_folders, and document_symbols (exact + lowercase drive)'
    $mcpHeaders = @{
        'X-BSL-Hub-Token' = $token
        'Accept'          = 'application/json, text/event-stream'
    }
    $initResp = Invoke-JsonApi 'POST' "$hubBase/mcp" $mcpHeaders @{
        jsonrpc = '2.0'
        id      = 1
        method  = 'initialize'
        params  = @{
            protocolVersion = '2025-11-25'
            capabilities    = @{}
            clientInfo      = @{ name = 'bslsuite-smoke'; version = '1.0' }
        }
    }
    $sessionId = ($initResp.Headers['Mcp-Session-Id'] | Select-Object -First 1)
    if ($sessionId) { $sessionId = "$sessionId".Trim() }
    if (!$sessionId) { throw 'Missing Mcp-Session-Id header' }
    $mcpHeaders['Mcp-Session-Id'] = $sessionId
    $mcpHeaders['MCP-Protocol-Version'] = '2025-11-25'

    $listResp = Parse-McpResponse (Invoke-JsonApi 'POST' "$hubBase/mcp" $mcpHeaders @{
        jsonrpc = '2.0'; id = 2; method = 'tools/call'
        params  = @{ name = 'list_workspace_folders'; arguments = @{} }
    })
    $listText = ($listResp.result.content | ForEach-Object { $_.text }) -join "`n"
    $listPayload = $listText | ConvertFrom-Json
    if (!$listPayload.workspaceFolders -or $listPayload.workspaceFolders.Count -lt 1) {
        throw "list_workspace_folders returned empty list: $listText"
    }
    if (!$listPayload.workspaceFolders[0].uri.StartsWith('file:///')) {
        throw "Expected canonical file:/// URI, got: $($listPayload.workspaceFolders[0].uri)"
    }
    Write-Host "   Workspace listed: $($listPayload.workspaceFolders[0].uri)"

    $symResp = Parse-McpResponse (Invoke-JsonApi 'POST' "$hubBase/mcp" $mcpHeaders @{
        jsonrpc = '2.0'; id = 3; method = 'tools/call'
        params  = @{ name = 'document_symbols'; arguments = @{ file = $bslRealFile } }
    })
    if ($symResp.error -or $symResp.result.isError) {
        throw "document_symbols failed (exact path): $($symResp | ConvertTo-Json -Depth 8 -Compress)"
    }
    $symText = ($symResp.result.content | ForEach-Object { $_.text }) -join "`n"
    if ([string]::IsNullOrWhiteSpace($symText) -or $symText -match 'outside the confirmed') {
        throw "document_symbols returned unexpected output: $symText"
    }

    $lowerDriveFile = $bslRealFile.Substring(0, 1).ToLowerInvariant() + $bslRealFile.Substring(1)
    $symLower = Parse-McpResponse (Invoke-JsonApi 'POST' "$hubBase/mcp" $mcpHeaders @{
        jsonrpc = '2.0'; id = 4; method = 'tools/call'
        params  = @{ name = 'document_symbols'; arguments = @{ file = $lowerDriveFile } }
    })
    if ($symLower.error -or $symLower.result.isError) {
        throw "document_symbols failed (lowercase drive): $($symLower | ConvertTo-Json -Depth 8 -Compress)"
    }
    Write-Host '   MCP document_symbols passed for both exact and lowercase-drive paths.'

    if (!$InPlace) {
        Write-Host '6. Verifying incremental refresh (modify, add .bsl, add stray .xml, delete .bsl) + clean unregister'
        $origContent = Get-Content -LiteralPath $bslFile -Raw -Encoding UTF8
        $updatedContent = $origContent + "`r`n// smoke-edit`r`n"
        [IO.File]::WriteAllText($bslFile, $updatedContent, (New-Object System.Text.UTF8Encoding($false)))
        $relPath = $bslFile.Substring($projectDir.Length + 1) -replace '\\', '/'
        $prevVersion = $status.version
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @($relPath); full = $false }

        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($status.state -ne 'ready' -or $status.version -eq $prevVersion -or $status.lastBuildKind -ne 'delta' -or $status.documentsRead -ne 1) {
            throw "Modify refresh failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Modify OK: kind=$($status.lastBuildKind) read=$($status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        # Add a single new .bsl file -> must be incremental delta (read=1, docs=+1)
        $addedBsl = Join-Path $projectDir 'NewCopy.bsl'
        [IO.File]::WriteAllText($addedBsl, "Процедура Новая()`r`nКонецПроцедуры`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $prevVersion = $status.version
        $prevDocs = $status.documents
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @('NewCopy.bsl'); full = $false }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'delta' -or $status.documentsRead -ne 1 -or $status.documents -ne ($prevDocs + 1)) {
            throw "Add .bsl refresh failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Add .bsl OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$($status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        # Add an unreferenced stray XML file -> must reuse previous snapshot (delta, read=0)
        $strayXml = Join-Path $projectDir 'Configuration - Copy.xml'
        [IO.File]::WriteAllText($strayXml, '<Unreferenced/>', (New-Object System.Text.UTF8Encoding($false)))
        $prevVersion = $status.version
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @('Configuration - Copy.xml'); full = $false }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'delta' -or [int]$status.documentsRead -ne 0) {
            throw "Stray .xml refresh failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Stray .xml add OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        # Delete the unreferenced stray XML file -> must also apply as O(1) delta (read=0)
        Remove-Item -LiteralPath $strayXml -Force
        $prevVersion = $status.version
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @('Configuration - Copy.xml'); full = $false }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'delta' -or [int]$status.documentsRead -ne 0) {
            throw "Stray .xml delete refresh failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Stray .xml delete OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        # Delete the added .bsl file -> must be incremental delta (read=0, docs=-1)
        Remove-Item -LiteralPath $addedBsl -Force
        $prevVersion = $status.version
        $prevDocs = $status.documents
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @('NewCopy.bsl'); full = $false }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'delta' -or [int]$status.documentsRead -ne 0 -or $status.documents -ne ($prevDocs - 1)) {
            throw "Delete .bsl refresh failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Delete .bsl OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        Write-Host '7. Verifying fast startup (BSL_LOCAL_VERIFY_ON_START=0), post-fast-start delta, and manual full check'
        if ($hubProc -and !$hubProc.HasExited) {
            $hubProc.Kill()
            [void]$hubProc.WaitForExit(5000)
        }
        $psiHub.EnvironmentVariables['BSL_LOCAL_VERIFY_ON_START'] = '0'
        $hubProc = [System.Diagnostics.Process]::Start($psiHub)
        $hubOutTask = $hubProc.StandardOutput.ReadToEndAsync()
        $hubErrTask = $hubProc.StandardError.ReadToEndAsync()

        $healthDeadline = (Get-Date).AddSeconds(20)
        $fastHealthy = $false
        while ((Get-Date) -lt $healthDeadline) {
            if ($hubProc.HasExited) { throw "Fast-start Hub exited ($($hubProc.ExitCode))" }
            try {
                $resp = Invoke-JsonApi 'GET' "$hubBase/healthz" $headers
                if ($resp.StatusCode -eq 200) { $fastHealthy = $true; break }
            } catch { Start-Sleep -Milliseconds 200 }
        }
        if (!$fastHealthy) { throw 'Fast-start Hub did not become healthy' }

        $fastDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $fastDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready') { break }
            if ($status.state -eq 'unavailable') { throw "Fast-start restore failed: $($status.message)" }
            Start-Sleep -Milliseconds 150
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'restore' -or [int]$status.documentsRead -ne 0) {
            throw "Fast-start restore check failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Fast-start OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        # Add and delete a .bsl file AFTER fast start (when Hub has digests=nil -> uses upsert/delete)
        $fastAdded = Join-Path $projectDir 'FastCopy.bsl'
        [IO.File]::WriteAllText($fastAdded, "Процедура Быстрая()`r`nКонецПроцедуры`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $prevVersion = $status.version
        $prevDocs = $status.documents
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @('FastCopy.bsl'); full = $false }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 200
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'delta' -or [int]$status.documentsRead -ne 1 -or $status.documents -ne ($prevDocs + 1)) {
            throw "Post-fast-start add .bsl failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Post-fast-start add OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        Remove-Item -LiteralPath $fastAdded -Force
        $prevVersion = $status.version
        $prevDocs = $status.documents
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ paths = @('FastCopy.bsl'); full = $false }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 200
        }
        if ($status.state -ne 'ready' -or $status.lastBuildKind -ne 'delta' -or [int]$status.documentsRead -ne 0 -or $status.documents -ne ($prevDocs - 1)) {
            throw "Post-fast-start delete .bsl failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Post-fast-start delete OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"

        # Manual full verification (Actions -> Полная проверка изменений)
        $prevVersion = $status.version
        $null = Invoke-JsonApi 'POST' "$hubBase/local/v1/projects/$projectId/refresh" $headers @{ full = $true }
        $refreshDeadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $refreshDeadline) {
            $resp = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            $status = $resp.Content | ConvertFrom-Json
            if ($status.state -eq 'ready' -and $status.version -ne $prevVersion) { break }
            Start-Sleep -Milliseconds 200
        }
        if ($status.state -ne 'ready' -or ($status.lastBuildKind -ne 'restore' -and $status.lastBuildKind -ne 'delta') -or [int]$status.documentsRead -ne 0) {
            throw "Manual full check failed: $($status | ConvertTo-Json -Compress)"
        }
        Write-Host "   Manual full check OK: kind=$($status.lastBuildKind) docs=$($status.documents) read=$([int]$status.documentsRead) durationMs=$($status.lastBuildDurationMs)"
    } else {
        Write-Host '6. Skipping source edit in -InPlace mode; verifying clean unregister'
    }

    $null = Invoke-JsonApi 'DELETE' "$hubBase/local/v1/projects/$projectId" $headers
    $delDeadline = (Get-Date).AddSeconds(15)
    $deleted = $false
    while ((Get-Date) -lt $delDeadline) {
        try {
            $null = Invoke-JsonApi 'GET' "$hubBase/local/v1/projects/$projectId" $headers
            Start-Sleep -Milliseconds 200
        } catch {
            $deleted = $true
            break
        }
    }
    if (!$deleted) { throw 'Project was not deleted cleanly from local Hub' }
    if (!(Test-Path -LiteralPath $bslFile)) { throw 'Source file was unexpectedly removed!' }

    Write-Host 'SMOKE PASSED: All checks succeeded.'
} finally {
    foreach ($proc in @($hubProc, $javaProc)) {
        if ($proc -and !$proc.HasExited) {
            try { $proc.Kill() } catch {}
            try { [void]$proc.WaitForExit(5000) } catch {}
        }
    }
    if ($javaOutTask -and (Test-Path -LiteralPath $logsDir)) {
        try {
            [void]$javaOutTask.Wait(2000)
            $fullJavaOut = $javaLogBuilder.ToString() + $(if ($javaOutTask.IsCompleted) { $javaOutTask.Result } else { '' })
            [IO.File]::WriteAllText($javaOut, $fullJavaOut)
            if ($javaErrTask) {
                [void]$javaErrTask.Wait(2000)
                if ($javaErrTask.IsCompleted -and $javaErrTask.Result) {
                    [IO.File]::WriteAllText($javaErr, $javaErrTask.Result)
                }
            }
            if ($KeepTemp) {
                Write-Host "   Saved Java log: $javaOut"
            } else {
                $perfLines = ($fullJavaOut -split "`r?`n") | Where-Object { $_ -match 'Persistent index|Fast-restored|Reused previous|Hub index|populate|metadata|scan|finalize|External|Opened managed|snapshot|seal|checkpoint|elapsed|ms\b' }
                if ($perfLines) {
                    Write-Host '--- bslls-sqlite key log lines ---'
                    $perfLines | Select-Object -Last 25 | ForEach-Object { Write-Host "   $_" }
                }
            }
        } catch {}
    }
    if (!$KeepTemp -and (Test-Path -LiteralPath $workBase)) {
        Start-Sleep -Milliseconds 300
        Remove-Item -LiteralPath $workBase -Recurse -Force -ErrorAction SilentlyContinue
    }
}
