param(
    [ValidateSet('AllInOne', 'Thin', 'All')]
    [string] $Profile = 'AllInOne',

    [ValidateSet('None', 'Client', 'Hub', 'LS', 'Unpack', 'All')]
    [string[]] $Build = @('None'),

    [string] $ManifestPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'manifest.json'),
    [string] $WorkspaceRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [string] $OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'),

    [bool] $IncludeUnpackInThin = $true,
    [switch] $VerifyExpectedSha,
    [switch] $SkipZip,
    [switch] $KeepStage,

    [string] $GoExecutable = '',
    [string] $RsrcExecutable = '',
    [string] $JavaHome = '',
    [string] $GradleUserHome = '',
    [string] $InitScript = '',
    [string] $JdkSource = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Resolve-WorkspacePath([string]$rel) {
    if ([IO.Path]::IsPathRooted($rel)) { return $rel }
    return (Join-Path $WorkspaceRoot $rel)
}

function Get-Sha256Lower([string]$path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
}

function Get-GitMeta([string]$repoDir) {
    if (!(Test-Path -LiteralPath (Join-Path $repoDir '.git'))) {
        return @{ revision = $null; workingTree = $false }
    }
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $rev = (& git -c core.excludesFile= -C $repoDir rev-parse HEAD 2>$null)
        if ($LASTEXITCODE -ne 0) { $rev = $null } else { $rev = ($rev | Select-Object -First 1).Trim() }
        $status = (& git -c core.excludesFile= -C $repoDir status --porcelain 2>$null)
        $dirty = ($null -ne $status -and ($status | Measure-Object).Count -gt 0)
        return @{ revision = $rev; workingTree = $dirty }
    } finally {
        $ErrorActionPreference = $prevPref
    }
}

function Find-Tool([string]$explicit, [string[]]$candidates, [string]$cmdName) {
    if ($explicit) { return $explicit }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    if ($cmdName) {
        $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    return ''
}

function Copy-Tree([string]$src, [string]$dst) {
    [void][IO.Directory]::CreateDirectory($dst)
    $null = & robocopy $src $dst /E /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) {
        throw "robocopy failed ($LASTEXITCODE): $src -> $dst"
    }
    $global:LASTEXITCODE = 0
}

$manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$c = $manifest.components

$goExe = Find-Tool $GoExecutable @(
    (Join-Path $WorkspaceRoot '.work\go\bin\go.exe')
) 'go'
$rsrcExe = Find-Tool $RsrcExecutable @(
    (Join-Path $WorkspaceRoot '.work\rsrc-v0.10.2.exe')
) ''
$jdkCandidates = @((Resolve-WorkspacePath $c.jdk.sourceDir))
if ($c.jdk.PSObject.Properties['fallbackDir'] -and $c.jdk.fallbackDir) {
    $jdkCandidates += (Resolve-WorkspacePath $c.jdk.fallbackDir)
}
$jdkDir = Find-Tool $JdkSource $jdkCandidates ''
$javaHomeDir = Find-Tool $JavaHome @(
    $jdkDir,
    $env:JAVA_HOME
) ''
$gradleHomeDir = Find-Tool $GradleUserHome @(
    (Join-Path $WorkspaceRoot 'tmp\bslls-toolchain\gradle')
) ''
$initScriptPath = Find-Tool $InitScript @(
    (Join-Path (Resolve-WorkspacePath $c.ls.repoPath) 'gradle\workspace-ajc.init.gradle'),
    (Join-Path $WorkspaceRoot 'tmp\bslls-toolchain\workspace.init.gradle')
) ''

$buildSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($item in $Build) {
    if ($item -ieq 'All') {
        @('Client', 'Hub', 'LS', 'Unpack') | ForEach-Object { [void]$buildSet.Add($_) }
    } elseif ($item -ine 'None') {
        [void]$buildSet.Add($item)
    }
}

if ($buildSet.Count -gt 0) {
    $savedGoCache = $env:GOCACHE
    $savedGoPath = $env:GOPATH
    if (!$env:GOCACHE -and (Test-Path -LiteralPath (Join-Path $WorkspaceRoot '.work\go-build'))) {
        $env:GOCACHE = Join-Path $WorkspaceRoot '.work\go-build'
    }
    if (!$env:GOPATH -and (Test-Path -LiteralPath (Join-Path $WorkspaceRoot '.work\gopath'))) {
        $env:GOPATH = Join-Path $WorkspaceRoot '.work\gopath'
    }
    try {
        if ($buildSet.Contains('Client')) {
            Write-Host '=== Building BSLSyncClient ==='
            if (!$goExe) { throw 'Go executable not found for BSLSyncClient build.' }
            $script = Resolve-WorkspacePath 'BSLSyncClient\build.ps1'
            if ($rsrcExe) {
                & $script -GoExecutable $goExe -RsrcExecutable $rsrcExe
            } else {
                & $script -GoExecutable $goExe
            }
            if ($LASTEXITCODE -ne 0) { throw 'BSLSyncClient build failed.' }
        }
        if ($buildSet.Contains('Hub')) {
            Write-Host '=== Building BSLHub (Windows amd64) ==='
            if (!$goExe) { throw 'Go executable not found for BSLHub build.' }
            & (Resolve-WorkspacePath 'BSLHub\build.ps1') -GoExecutable $goExe -TargetOS windows
            if ($LASTEXITCODE -ne 0) { throw 'BSLHub build failed.' }
        }
        if ($buildSet.Contains('Unpack')) {
            Write-Host '=== Building BSLunpack ==='
            if (!$goExe) { throw 'Go executable not found for BSLunpack build.' }
            & (Resolve-WorkspacePath 'BSLunpack\build.ps1') -GoExecutable $goExe
            if ($LASTEXITCODE -ne 0) { throw 'BSLunpack build failed.' }
        }
        if ($buildSet.Contains('LS')) {
            Write-Host '=== Building bslls-sqlite bootJar ==='
            if (!$javaHomeDir) { throw 'JDK 25 JAVA_HOME not found for bslls-sqlite build.' }
            $lsRepo = Resolve-WorkspacePath $c.ls.repoPath
            $savedJava = $env:JAVA_HOME
            $savedGradle = $env:GRADLE_USER_HOME
            try {
                $env:JAVA_HOME = $javaHomeDir
                if ($gradleHomeDir) { $env:GRADLE_USER_HOME = $gradleHomeDir }
                Push-Location -LiteralPath $lsRepo
                $gradleArgs = @('--offline', '--no-daemon')
                if ($initScriptPath) { $gradleArgs += @('--init-script', $initScriptPath) }
                $gradleArgs += 'bootJar'
                & '.\gradlew.bat' @gradleArgs
                if ($LASTEXITCODE -ne 0) { throw 'bslls-sqlite bootJar failed.' }
                $built = Get-ChildItem (Join-Path $lsRepo 'build\libs') -Filter "*$($c.ls.version)*.jar" |
                    Sort-Object Length -Descending | Select-Object -First 1
                if (!$built) { throw "Built JAR for $($c.ls.version) not found in build/libs." }
                $dest = Resolve-WorkspacePath $c.ls.artifact
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dest))
                Copy-Item -LiteralPath $built.FullName -Destination $dest -Force
            } finally {
                Pop-Location
                $env:JAVA_HOME = $savedJava
                $env:GRADLE_USER_HOME = $savedGradle
            }
        }
    } finally {
        $env:GOCACHE = $savedGoCache
        $env:GOPATH = $savedGoPath
    }
}

function Verify-ExpectedHash([string]$name, [string]$actual, [string]$expected) {
    if ($VerifyExpectedSha -and $expected -and ($actual -ine $expected)) {
        throw "SHA-256 mismatch for ${name}: expected $expected, got $actual"
    }
}

function Build-Bundle([string]$bundleProfile) {
    $isAllInOne = ($bundleProfile -eq 'AllInOne')
    $packageName = if ($isAllInOne) {
        "BSL-Desktop-AllInOne-$($manifest.version)-windows-x64"
    } else {
        "BSL-Client-Thin-$($manifest.version)-windows-x64"
    }

    $stageRoot = Join-Path (Split-Path -Parent $PSScriptRoot) (Join-Path '.stage' $packageName)
    if (Test-Path -LiteralPath $stageRoot) {
        Remove-Item -LiteralPath $stageRoot -Recurse -Force
    }
    [void][IO.Directory]::CreateDirectory($stageRoot)

    $entries = New-Object System.Collections.ArrayList

    # 1. BSLSyncClient
    $clientSrc = Resolve-WorkspacePath $c.client.artifact
    if (!(Test-Path -LiteralPath $clientSrc)) { throw "Missing client binary: $clientSrc" }
    $clientDst = Join-Path $stageRoot $c.client.targetFile
    Copy-Item -LiteralPath $clientSrc -Destination $clientDst -Force
    foreach ($guideName in @('how-to-patch.html', 'how-to-connect-db.html')) {
        $guideSrc = Join-Path (Split-Path -Parent $clientSrc) $guideName
        if (Test-Path -LiteralPath $guideSrc) {
            Copy-Item -LiteralPath $guideSrc -Destination (Join-Path $stageRoot $guideName) -Force
        }
    }
    $clientSha = Get-Sha256Lower $clientDst
    Verify-ExpectedHash 'client' $clientSha $c.client.expectedSha256
    $clientGit = Get-GitMeta (Resolve-WorkspacePath $c.client.repoPath)
    [void]$entries.Add([ordered]@{
        file        = $c.client.targetFile
        version     = $c.client.version
        revision    = $clientGit.revision
        workingTree = $clientGit.workingTree
        sha256      = $clientSha
    })

    # 2. Local MCP runtime (Hub + bslls-sqlite + Semeru jlink) for AllInOne
    if ($isAllInOne) {
        $hubSrc = Resolve-WorkspacePath $c.hub.artifact
        if (!(Test-Path -LiteralPath $hubSrc)) { throw "Missing hub binary: $hubSrc" }
        $hubDst = Join-Path $stageRoot $c.hub.targetFile
        Copy-Item -LiteralPath $hubSrc -Destination $hubDst -Force
        $hubSha = Get-Sha256Lower $hubDst
        Verify-ExpectedHash 'hub' $hubSha $c.hub.expectedSha256
        $hubGit = Get-GitMeta (Resolve-WorkspacePath $c.hub.repoPath)
        [void]$entries.Add([ordered]@{
            file        = $c.hub.targetFile
            version     = $c.hub.version
            revision    = $hubGit.revision
            workingTree = $hubGit.workingTree
            sha256      = $hubSha
        })

        if (!$jdkDir -or !(Test-Path -LiteralPath (Join-Path $jdkDir 'bin\java.exe'))) {
            throw "Bundled JDK not found. Pass -JdkSource or place JDK at $($c.jdk.sourceDir)."
        }
        $javaDst = Join-Path $stageRoot $c.jdk.targetDir
        Copy-Tree $jdkDir $javaDst
        $javaExeDst = Join-Path $javaDst 'bin\java.exe'

        $lsSrc = Resolve-WorkspacePath $c.ls.artifact
        if (!(Test-Path -LiteralPath $lsSrc)) { throw "Missing bslls-sqlite JAR: $lsSrc" }
        $lsSourceSha = Get-Sha256Lower $lsSrc
        Verify-ExpectedHash 'ls' $lsSourceSha $c.ls.expectedSha256
        $lsDst = Join-Path $stageRoot $c.ls.targetFile
        $extractTmp = Join-Path ([IO.Path]::GetTempPath()) ('bslls-sqlite-extract-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][IO.Directory]::CreateDirectory($extractTmp)
        try {
            & $javaExeDst -Djarmode=tools -jar $lsSrc extract --destination $extractTmp
            if ($LASTEXITCODE -ne 0) { throw "Failed to extract bslls-sqlite bootJar ($LASTEXITCODE)" }
            $extractedJar = Get-ChildItem -LiteralPath $extractTmp -Filter '*.jar' -File | Select-Object -First 1
            if (!$extractedJar) { throw "Extracted thin JAR not found in $extractTmp" }
            Copy-Item -LiteralPath $extractedJar.FullName -Destination $lsDst -Force
            $extractedLib = Join-Path $extractTmp 'lib'
            if (Test-Path -LiteralPath $extractedLib) {
                Copy-Tree $extractedLib (Join-Path $stageRoot 'lib')
            }
        } finally {
            if (Test-Path -LiteralPath $extractTmp) { Remove-Item -LiteralPath $extractTmp -Recurse -Force }
        }
        $lsSha = Get-Sha256Lower $lsDst
        $lsGit = Get-GitMeta (Resolve-WorkspacePath $c.ls.repoPath)
        [void]$entries.Add([ordered]@{
            file         = $c.ls.targetFile
            version      = $c.ls.version
            revision     = $lsGit.revision
            workingTree  = $lsGit.workingTree
            sha256       = $lsSha
            sourceSha256 = $lsSourceSha
            layout       = 'extracted'
        })

        $modulesDst = Join-Path $javaDst 'lib\modules'
        [void]$entries.Add([ordered]@{
            file    = 'java/bin/java.exe'
            version = $c.jdk.version
            sha256  = (Get-Sha256Lower $javaExeDst)
        })
        if (Test-Path -LiteralPath $modulesDst) {
            [void]$entries.Add([ordered]@{
                file          = 'java/lib/modules'
                version       = $c.jdk.version
                runtimeLayout = $c.jdk.runtimeLayout
                sha256        = (Get-Sha256Lower $modulesDst)
            })
        }
    }

    # 3. BSLunpack + ibcmd-bsl engine (AllInOne, and optionally Thin)
    if ($isAllInOne -or $IncludeUnpackInThin) {
        $unpackSrc = Resolve-WorkspacePath $c.unpack.artifact
        if (Test-Path -LiteralPath $unpackSrc) {
            $unpackDst = Join-Path $stageRoot $c.unpack.targetFile
            Copy-Item -LiteralPath $unpackSrc -Destination $unpackDst -Force
            $unpackSha = Get-Sha256Lower $unpackDst
            Verify-ExpectedHash 'unpack' $unpackSha $c.unpack.expectedSha256
            $unpackGit = Get-GitMeta (Resolve-WorkspacePath $c.unpack.repoPath)
            [void]$entries.Add([ordered]@{
                file        = $c.unpack.targetFile
                version     = $c.unpack.version
                revision    = $unpackGit.revision
                workingTree = $unpackGit.workingTree
                sha256      = $unpackSha
            })
            if ($c.unpack.PSObject.Properties['codecDir'] -and $c.unpack.codecDir) {
                $codecSrc = Resolve-WorkspacePath $c.unpack.codecDir
                if (Test-Path -LiteralPath $codecSrc) {
                    Copy-Tree $codecSrc (Join-Path $stageRoot $c.unpack.targetCodecDir)
                }
            }
            if ($c.PSObject.Properties['engine'] -and $c.engine) {
                $engineSrc = Resolve-WorkspacePath $c.engine.artifact
                $engineDst = Join-Path $stageRoot ($c.engine.targetFile -replace '/', '\')
                if (Test-Path -LiteralPath $engineSrc) {
                    $engineParent = Split-Path -Parent $engineDst
                    if ($engineParent) { [void][IO.Directory]::CreateDirectory($engineParent) }
                    Copy-Item -LiteralPath $engineSrc -Destination $engineDst -Force
                }
                if (Test-Path -LiteralPath $engineDst) {
                    $engineSha = Get-Sha256Lower $engineDst
                    Verify-ExpectedHash 'engine' $engineSha $c.engine.expectedSha256
                    $engineGit = Get-GitMeta (Resolve-WorkspacePath $c.engine.repoPath)
                    [void]$entries.Add([ordered]@{
                        file        = $c.engine.targetFile
                        version     = $c.engine.version
                        revision    = $engineGit.revision
                        workingTree = $engineGit.workingTree
                        sha256      = $engineSha
                    })
                } else {
                    throw "Missing engine binary: $engineSrc"
                }
            }
        } else {
            Write-Warning "bslunpack.exe not found at $unpackSrc; skipping CF/CFE unpacker."
        }
    }

    # 3.5. BSLDataMCP.cfe + lite-apache (AllInOne and Thin)
    if ($c.PSObject.Properties['dataExtension'] -and $c.dataExtension) {
        $extSrc = Resolve-WorkspacePath $c.dataExtension.artifact
        if (!(Test-Path -LiteralPath $extSrc)) { throw "Missing BSLDataMCP extension: $extSrc" }
        $extDst = Join-Path $stageRoot $c.dataExtension.targetFile
        Copy-Item -LiteralPath $extSrc -Destination $extDst -Force
        $extSha = Get-Sha256Lower $extDst
        Verify-ExpectedHash 'dataExtension' $extSha $c.dataExtension.expectedSha256
        [void]$entries.Add([ordered]@{
            file    = $c.dataExtension.targetFile
            version = $c.dataExtension.version
            sha256  = $extSha
        })
    }
    if ($c.PSObject.Properties['liteApache'] -and $c.liteApache) {
        $apacheSrc = Resolve-WorkspacePath $c.liteApache.sourceDir
        if (!(Test-Path -LiteralPath (Join-Path $apacheSrc 'bin\httpd.exe'))) {
            throw "Missing lite-apache directory: $apacheSrc"
        }
        $apacheDst = Join-Path $stageRoot $c.liteApache.targetDir
        Copy-Tree $apacheSrc $apacheDst
        $httpdDst = Join-Path $apacheDst 'bin\httpd.exe'
        [void]$entries.Add([ordered]@{
            file    = "$($c.liteApache.targetDir)/bin/httpd.exe"
            version = $c.liteApache.version
            license = $c.liteApache.license
            sha256  = (Get-Sha256Lower $httpdDst)
        })
    }

    # 4. Distribution README, licenses and notices
    $suiteDir = Split-Path -Parent $PSScriptRoot
    $distReadmeSrc = Join-Path $suiteDir 'docs\DIST-README.md'
    if (Test-Path -LiteralPath $distReadmeSrc) {
        Copy-Item -LiteralPath $distReadmeSrc -Destination (Join-Path $stageRoot 'README.md') -Force
    }
    foreach ($docName in @('LICENSE', 'AUTHORS.md')) {
        $docSrc = Join-Path $suiteDir $docName
        if (Test-Path -LiteralPath $docSrc) {
            Copy-Item -LiteralPath $docSrc -Destination (Join-Path $stageRoot $docName) -Force
        }
    }
    $licenseDirSrc = Join-Path $suiteDir 'license'
    if (Test-Path -LiteralPath $licenseDirSrc) {
        Copy-Tree $licenseDirSrc (Join-Path $stageRoot 'license')
    }

    $versionsObj = [ordered]@{
        suite      = $manifest.suite
        version    = $manifest.version
        package    = $packageName
        profile    = $bundleProfile
        platform   = $manifest.platform
        builtAtUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        components = $entries
    }
    $versionsPath = Join-Path $stageRoot 'versions.json'
    $versionsObj | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $versionsPath -Encoding UTF8

    [void][IO.Directory]::CreateDirectory($OutputDirectory)
    if ($SkipZip) {
        Write-Host "Staged $packageName at $stageRoot"
        return [ordered]@{ profile = $bundleProfile; stage = $stageRoot }
    }

    $zipPath = Join-Path $OutputDirectory ($packageName + '.zip')
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stageRoot, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)

    $zipSha = Get-Sha256Lower $zipPath
    $shaPath = $zipPath + '.sha256'
    "$zipSha *$packageName.zip" | Set-Content -LiteralPath $shaPath -Encoding ASCII

    $sizeMB = [Math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 1)
    Write-Host "Created $zipPath ($sizeMB MB) SHA256=$zipSha"

    if (!$KeepStage) {
        Remove-Item -LiteralPath $stageRoot -Recurse -Force
    }
    return [ordered]@{
        profile = $bundleProfile
        zip     = $zipPath
        sha256  = $zipSha
        sizeMB  = $sizeMB
    }
}

$profilesToBuild = if ($Profile -eq 'All') { @('AllInOne', 'Thin') } else { @($Profile) }
$results = @()
foreach ($p in $profilesToBuild) {
    $results += Build-Bundle $p
}

$results | ConvertTo-Json -Depth 4
