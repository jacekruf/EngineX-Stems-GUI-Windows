# SPDX-License-Identifier: GPL-3.0-or-later
# EngineX Stems GUI 1.1.8 — Windows 10/11 installer with safe deferred uninstallation.
# This uses Windows PowerShell 5.1 + Windows Forms (built into Windows); no PowerShell 7/.NET desktop runtime is required.
# All app and Python installs are per-user. Administrator rights are requested only by prerequisite installers if needed.
#Requires -Version 5.1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:ProjectRoot = Split-Path -Parent $PSScriptRoot
$script:PythonVersion = '3.13.17'
$script:PythonUrl = 'https://www.python.org/ftp/python/3.13.17/python-3.13.17-amd64.exe'
$script:PythonSha256 = '5DA012101BA2E17113A9A1CD901E9CE1441086F2B7ECB5DE06EC94163899A190'
$script:EngineReleaseApiUrl = 'https://api.github.com/repos/Cd1s/EngineX-OS/releases/latest'
# Known-good r10 fallback, used only when the GitHub latest-release API cannot
# be reached. Once release metadata is received, malformed assets/checksums fail closed.
$script:EngineFallback = [pscustomobject]@{
    Tag = 'v5.4.0.5-r10'
    Name = 'EngineX-Installer-5.4.0.5-windows-amd64.zip'
    Url = 'https://github.com/Cd1s/EngineX-OS/releases/download/v5.4.0.5-r10/EngineX-Installer-5.4.0.5-windows-amd64.zip'
    Sha256 = '0F3C854FEE18DF41767AAB36F731EDB1CABAEBB0C0D55AFC164742A655C1C430'
}
$script:PythonSupportUrl = 'https://www.python.org/downloads/release/python-31317/'
$script:VcRuntimeUrl = 'https://aka.ms/vs/17/release/vc_redist.x64.exe'
$script:DotNet48Url = 'https://go.microsoft.com/fwlink/?linkid=2088631'
$script:PySideVersion = '6.12.1'
$script:InstallMarker = '.enginex-stems-gui-install'
$script:InstallerLog = Join-Path $env:TEMP 'EngineX-Stems-GUI-Windows-Installer.log'

function Write-UiLog([string]$Message) {
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $line = "[$stamp] $Message"
    if ($script:LogBox) {
        $script:LogBox.AppendText($line + [Environment]::NewLine)
        $script:LogBox.SelectionStart = $script:LogBox.TextLength
        $script:LogBox.ScrollToCaret()
        $script:LogBox.Refresh()
    }
    try { Add-Content -LiteralPath $script:InstallerLog -Value $line -Encoding UTF8 } catch {}
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-InstallProgress([int]$Value, [string]$Text) {
    if ($script:ProgressBar) {
        $script:ProgressBar.Style = 'Continuous'
        $script:ProgressBar.Value = [Math]::Max(0, [Math]::Min(100, $Value))
    }
    if ($script:StatusLabel) { $script:StatusLabel.Text = $Text }
    [System.Windows.Forms.Application]::DoEvents()
}

function Download-VerifiedFile([string]$Url, [string]$Destination, [string]$ExpectedSha256, [string]$Description) {
    Write-UiLog "Downloading $Description..."
    $parent = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -TimeoutSec 600
    $actual = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actual -ne $ExpectedSha256.ToUpperInvariant()) {
        Remove-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
        throw "$Description SHA-256 verification failed. Expected $ExpectedSha256 but received $actual."
    }
    Write-UiLog "$Description downloaded and SHA-256 verified."
}

function Get-LatestEngineXWindowsPackage {
    $headers = @{
        'User-Agent' = 'EngineX-Stems-GUI-Installer/1.0'
        'Accept' = 'application/vnd.github+json'
    }
    try {
        $release = Invoke-RestMethod -Uri $script:EngineReleaseApiUrl -Headers $headers -UseBasicParsing -TimeoutSec 30
    } catch {
        Write-UiLog ("Could not query GitHub latest-release API; using the pinned, SHA-256-verified fallback {0}. Reason: {1}" -f $script:EngineFallback.Tag, $_.Exception.Message)
        return $script:EngineFallback
    }

    if ($release.draft -or $release.prerelease -or -not $release.tag_name -or -not $release.assets) {
        throw 'GitHub latest-release metadata is not a published stable release. Refusing an unverified EngineX package.'
    }

    $packageAssets = @($release.assets | Where-Object { $_.name -match '^EngineX-Installer-.+-windows-amd64\.zip$' })
    $sumsAssets = @($release.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' })
    if ($packageAssets.Count -ne 1 -or $sumsAssets.Count -ne 1) {
        throw ("Latest stable release {0} must contain exactly one Windows x64 installer and one SHA256SUMS.txt asset. Refusing ambiguous release." -f $release.tag_name)
    }

    $packageAsset = $packageAssets[0]
    $sumsUrl = [string]$sumsAssets[0].browser_download_url
    $packageUrl = [string]$packageAsset.browser_download_url
    if ($sumsUrl -notmatch '^https://github\.com/' -or $packageUrl -notmatch '^https://github\.com/') {
        throw 'GitHub returned an unexpected EngineX release asset URL. Refusing the download.'
    }

    $sumsPath = Join-Path $env:TEMP ('EngineX-SHA256SUMS-' + [Guid]::NewGuid().ToString('N') + '.txt')
    try {
        Invoke-WebRequest -Uri $sumsUrl -OutFile $sumsPath -UseBasicParsing -TimeoutSec 60
        $sumsText = [System.IO.File]::ReadAllText($sumsPath)
    } catch {
        throw ("Could not download SHA256SUMS.txt for release {0}: {1}" -f $release.tag_name, $_.Exception.Message)
    } finally {
        Remove-Item -LiteralPath $sumsPath -Force -ErrorAction SilentlyContinue
    }

    $escapedName = [regex]::Escape([string]$packageAsset.name)
    $pattern = '(?im)^[ \t]*([a-f0-9]{64})[ \t]+\*?' + $escapedName + '[ \t]*$'
    $checksumMatches = [regex]::Matches($sumsText, $pattern)
    if ($checksumMatches.Count -ne 1) {
        throw ("Expected exactly one SHA-256 entry for {0} in release {1} SHA256SUMS.txt; found {2}. Refusing to install." -f $packageAsset.name, $release.tag_name, $checksumMatches.Count)
    }

    $resolved = [pscustomobject]@{
        Tag = [string]$release.tag_name
        Name = [string]$packageAsset.name
        Url = $packageUrl
        Sha256 = $checksumMatches[0].Groups[1].Value.ToUpperInvariant()
    }
    Write-UiLog ("Latest stable EngineX-OS release: {0}" -f $resolved.Tag)
    Write-UiLog ("Selected package: {0}" -f $resolved.Name)
    Write-UiLog "SHA-256 was read from that release's SHA256SUMS.txt."
    return $resolved
}


function Test-AuthenticodeMicrosoft([string]$Path, [string]$Description) {
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate -or $signature.SignerCertificate.Subject -notmatch 'Microsoft') {
        throw "$Description does not have a valid Microsoft Authenticode signature. It will not be run."
    }
}

function Get-NetFxRelease {
    $key = 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full'
    if (-not (Test-Path -LiteralPath $key)) { return 0 }
    try { return [int](Get-ItemProperty -LiteralPath $key -Name Release -ErrorAction Stop).Release } catch { return 0 }
}

function Test-VcRuntimeInstalled {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x64'
    )
    foreach ($path in $paths) {
        try {
            $item = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
            if ([int]$item.Installed -eq 1) { return $true }
        } catch {}
    }
    return $false
}

function Ensure-Prerequisites {
    Write-UiLog 'Checking Windows version and architecture...'
    if (-not [Environment]::Is64BitOperatingSystem) {
        throw 'This installer requires 64-bit Windows (x64).'
    }
    $os = Get-CimInstance Win32_OperatingSystem
    $build = [int]$os.BuildNumber
    if ($os.Caption -notmatch 'Windows 10|Windows 11' -or $build -lt 19045) {
        throw "This build targets Windows 10 22H2 (build 19045) or Windows 11 x64. Detected: $($os.Caption), build $build."
    }
    Write-UiLog "Detected $($os.Caption), build $build, x64."

    $release = Get-NetFxRelease
    if ($release -lt 528040) {
        Write-UiLog '.NET Framework 4.8 is missing or older than required; downloading the official Microsoft offline installer.'
        $netPath = Join-Path $env:TEMP 'ndp48-x86-x64-allos-enu.exe'
        Invoke-WebRequest -Uri $script:DotNet48Url -OutFile $netPath -UseBasicParsing -TimeoutSec 600
        Test-AuthenticodeMicrosoft $netPath '.NET Framework 4.8 installer'
        $result = Start-Process -FilePath $netPath -ArgumentList '/q /norestart' -Wait -PassThru
        if ($result.ExitCode -eq 3010) { throw '.NET Framework 4.8 was installed and Windows must restart. Restart the laptop, then run this installer again.' }
        if ($result.ExitCode -ne 0) { throw ".NET Framework 4.8 installer failed with exit code $($result.ExitCode)." }
        if ((Get-NetFxRelease) -lt 528040) { throw '.NET Framework 4.8 installation could not be confirmed. Restart Windows and try again.' }
        Write-UiLog '.NET Framework 4.8 is ready.'
    } else {
        Write-UiLog ".NET Framework detected (Release $release); no .NET download is needed."
    }

    if (-not (Test-VcRuntimeInstalled)) {
        Write-UiLog 'Microsoft Visual C++ 2015–2022 x64 runtime is missing; downloading the Microsoft installer.'
        $vcPath = Join-Path $env:TEMP 'vc_redist.x64.exe'
        Invoke-WebRequest -Uri $script:VcRuntimeUrl -OutFile $vcPath -UseBasicParsing -TimeoutSec 600
        Test-AuthenticodeMicrosoft $vcPath 'Visual C++ Redistributable installer'
        $result = Start-Process -FilePath $vcPath -ArgumentList '/install /quiet /norestart' -Wait -PassThru
        if ($result.ExitCode -eq 3010) { throw 'The Visual C++ runtime was installed and Windows must restart. Restart the laptop, then run this installer again.' }
        if ($result.ExitCode -ne 0) { throw "Visual C++ Redistributable installer failed with exit code $($result.ExitCode)." }
        if (-not (Test-VcRuntimeInstalled)) { throw 'The Visual C++ x64 runtime could not be detected after installation. Restart Windows and try again.' }
        Write-UiLog 'Microsoft Visual C++ x64 runtime is ready.'
    } else {
        Write-UiLog 'Microsoft Visual C++ x64 runtime already installed; skipping download.'
    }
}

function Get-Python313Probe([string]$PythonExe) {
    $probe = [ordered]@{
        Path = $PythonExe
        Exists = $false
        Started = $false
        ExitCode = $null
        StdOut = ''
        StdErr = ''
        IsValid = $false
        Error = ''
    }
    if (-not $PythonExe -or -not (Test-Path -LiteralPath $PythonExe -PathType Leaf)) {
        $probe.Error = 'The executable path does not exist.'
        return [pscustomobject]$probe
    }
    $probe.Exists = $true

    $process = $null
    try {
        # Use ProcessStartInfo rather than PowerShell's native-command pipeline.
        # This avoids relying on $LASTEXITCODE/stdout formatting in Windows
        # PowerShell 5.1 and gives useful output when an existing python.exe
        # is present but cannot start or is missing a runtime DLL.
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $PythonExe
        $startInfo.Arguments = '-I -c "import struct, sys; print(''ENGINEX_PYTHON|%d|%d|%d'' % (sys.version_info[0], sys.version_info[1], struct.calcsize(''P'') * 8))"'
        $startInfo.WorkingDirectory = Split-Path -Parent $PythonExe
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        $null = $process.Start()
        $probe.Started = $true
        if (-not $process.WaitForExit(15000)) {
            try { $process.Kill() } catch {}
            $probe.Error = 'Python did not finish its version check within 15 seconds.'
            return [pscustomobject]$probe
        }
        $probe.ExitCode = $process.ExitCode
        $probe.StdOut = $process.StandardOutput.ReadToEnd().Trim()
        $probe.StdErr = $process.StandardError.ReadToEnd().Trim()
        $match = [regex]::Match($probe.StdOut, '(?m)^\s*ENGINEX_PYTHON\|(\d+)\|(\d+)\|(\d+)\s*$')
        $probe.IsValid = ($probe.ExitCode -eq 0 -and $match.Success -and
            $match.Groups[1].Value -eq '3' -and
            $match.Groups[2].Value -eq '13' -and
            $match.Groups[3].Value -eq '64')
        if (-not $probe.IsValid -and -not $probe.StdErr) {
            $probe.Error = 'Python started, but did not report the expected 3.13 x64 marker.'
        }
    } catch {
        $probe.Error = $_.Exception.Message
    } finally {
        if ($process) { $process.Dispose() }
    }
    return [pscustomobject]$probe
}

function Test-Python313([string]$PythonExe) {
    $probe = Get-Python313Probe -PythonExe $PythonExe
    return [bool]$probe.IsValid
}

function Find-Python313([string[]]$ExtraPaths = @()) {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($extra in $ExtraPaths) {
        if ($extra) { $candidates.Add($extra) }
    }

    # Ask every discoverable Python launcher to list registered interpreter paths.
    $launcherCandidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Launcher\py.exe'),
        (Join-Path $env:WINDIR 'py.exe'),
        (Join-Path $env:ProgramFiles 'Python Launcher\py.exe')
    )
    if (${env:ProgramFiles(x86)}) {
        $launcherCandidates += (Join-Path ${env:ProgramFiles(x86)} 'Python Launcher\py.exe')
    }
    foreach ($cmd in @(Get-Command 'py.exe' -All -ErrorAction SilentlyContinue)) {
        if ($cmd.Source) { $launcherCandidates += $cmd.Source }
    }
    foreach ($launcher in ($launcherCandidates | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $launcher -PathType Leaf) {
            try {
                $listed = & $launcher -0p 2>$null
                foreach ($line in $listed) {
                    if ($line -match '([A-Za-z]:\\.*?python(?:w)?\.exe)\s*$') {
                        $candidates.Add($Matches[1].Trim())
                    }
                }
                $fromLauncher = & $launcher -3.13 -c 'import sys; print(sys.executable)' 2>$null
                if ($LASTEXITCODE -eq 0 -and $fromLauncher) {
                    $candidates.Add((($fromLauncher | Select-Object -Last 1).Trim()))
                }
            } catch {}
        }
    }

    # Python's registration key is versioned; inspect both registry views and
    # accept both the generic 3.13 and architecture-qualified 3.13-64 tags.
    foreach ($hive in @([Microsoft.Win32.RegistryHive]::CurrentUser, [Microsoft.Win32.RegistryHive]::LocalMachine)) {
        foreach ($view in @([Microsoft.Win32.RegistryView]::Registry64, [Microsoft.Win32.RegistryView]::Registry32)) {
            $baseKey = $null
            $coreKey = $null
            try {
                $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, $view)
                $coreKey = $baseKey.OpenSubKey('SOFTWARE\Python\PythonCore')
                if ($coreKey) {
                    foreach ($tag in @('3.13', '3.13-64')) {
                        $installKey = $null
                        try {
                            $installKey = $coreKey.OpenSubKey(($tag + '\InstallPath'))
                            if ($installKey) {
                                $install = [string]$installKey.GetValue('')
                                if ($install) { $candidates.Add((Join-Path $install 'python.exe')) }
                                $exe = [string]$installKey.GetValue('ExecutablePath')
                                if ($exe) { $candidates.Add($exe) }
                            }
                        } catch {} finally {
                            if ($installKey) { $installKey.Dispose() }
                        }
                    }
                }
            } catch {} finally {
                if ($coreKey) { $coreKey.Dispose() }
                if ($baseKey) { $baseKey.Dispose() }
            }
        }
    }

    $standardRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313'),
        (Join-Path $env:LOCALAPPDATA 'Python\Python313'),
        (Join-Path $env:ProgramFiles 'Python313'),
        (Join-Path $env:ProgramFiles 'Python 3.13'),
        'C:\Python313',
        'C:\Python313-x64'
    )
    if (${env:ProgramFiles(x86)}) {
        $standardRoots += (Join-Path ${env:ProgramFiles(x86)} 'Python313')
        $standardRoots += (Join-Path ${env:ProgramFiles(x86)} 'Python 3.13')
    }
    foreach ($root in $standardRoots) {
        $candidates.Add((Join-Path $root 'python.exe'))
    }

    # Search known Python install roots one level deep (never scan the full disk).
    foreach ($root in @((Join-Path $env:LOCALAPPDATA 'Programs\Python'), $env:ProgramFiles)) {
        if ($root -and (Test-Path -LiteralPath $root -PathType Container)) {
            try {
                Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match '^Python(\s|3|$)' } |
                    ForEach-Object { $candidates.Add((Join-Path $_.FullName 'python.exe')) }
            } catch {}
        }
    }

    foreach ($name in @('python.exe', 'python3.exe', 'python3.13.exe')) {
        foreach ($command in @(Get-Command $name -All -ErrorAction SilentlyContinue)) {
            if ($command.Source) { $candidates.Add($command.Source) }
        }
    }

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (Test-Python313 $candidate) {
            Write-UiLog "Found Python 3.13 at: $candidate"
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    return $null
}

function Find-PythonLauncher {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Launcher\py.exe'),
        (Join-Path $env:WINDIR 'py.exe'),
        (Join-Path $env:ProgramFiles 'Python Launcher\py.exe')
    )) {
        if ($candidate) { $candidates.Add($candidate) }
    }
    if (${env:ProgramFiles(x86)}) {
        $candidates.Add((Join-Path ${env:ProgramFiles(x86)} 'Python Launcher\py.exe'))
    }
    foreach ($command in @(Get-Command 'py.exe' -All -ErrorAction SilentlyContinue)) {
        if ($command.Source) { $candidates.Add($command.Source) }
    }
    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            try {
                & $candidate -3.13 -c 'import sys; print(sys.version_info[:2])' *> $null
                if ($LASTEXITCODE -eq 0) { return (Resolve-Path -LiteralPath $candidate).Path }
            } catch {}
        }
    }
    return $null
}

function Ensure-Python313 {
    $python = Find-Python313
    $launcherExe = Join-Path $env:LOCALAPPDATA 'Programs\Python\Launcher\py.exe'
    $launcherPath = Find-PythonLauncher

    # The upstream worker calls py.exe -3.13 to create its private environment.
    # Install the official launcher together with Python when either is absent.
    if (-not $python -or -not $launcherPath) {
        Write-UiLog 'Python 3.13 or the Python launcher is missing. Installing the official Python 3.13.17 x64 package.'
        $installer = Join-Path $env:TEMP 'python-3.13.17-amd64.exe'
        Download-VerifiedFile $script:PythonUrl $installer $script:PythonSha256 'Python 3.13.17 x64'
        $target = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313'
        $pythonLog = Join-Path $env:TEMP 'EngineX-Python-3.13-install.log'
        $args = '/quiet /log "' + $pythonLog + '" InstallAllUsers=0 PrependPath=0 Include_exe=1 Include_lib=1 Include_launcher=1 InstallLauncherAllUsers=0 Include_pip=1 Include_test=0 Include_doc=0 Shortcuts=0 TargetDir="' + $target + '"'
        $result = Start-Process -FilePath $installer -ArgumentList $args -Wait -PassThru
        Write-UiLog "Python setup process finished with exit code $($result.ExitCode)."
        if ($result.ExitCode -ne 0) { throw "Python installer failed with exit code $($result.ExitCode). See $pythonLog for Python setup details." }

        # First use the exact TargetDir passed to python-3.13.17-amd64.exe.
        # This avoids depending on registry writes or a refreshed PATH in the
        # PowerShell process that launched the installer.
        $explicitPython = Join-Path $target 'python.exe'
        $python = $null
        # setup.exe can return before antivirus/registry activity has settled.
        # Poll the known destination and refresh discovery rather than requiring a reboot.
        for ($attempt = 1; $attempt -le 15 -and -not $python; $attempt++) {
            Start-Sleep -Seconds 1
            if (Test-Python313 $explicitPython) {
                $python = (Resolve-Path -LiteralPath $explicitPython).Path
                Write-UiLog "Python 3.13 verified in the requested install directory: $python"
                break
            }
            $python = Find-Python313 -ExtraPaths @($explicitPython)
        }
        if (-not $python) {
            Write-UiLog 'Python was not accepted at the requested TargetDir after 15 seconds; collecting execution diagnostics.'
            $pythonProbe = Get-Python313Probe -PythonExe $explicitPython
            Write-UiLog ("Python executable exists: {0}; started: {1}; exit code: {2}" -f $pythonProbe.Exists, $pythonProbe.Started, $pythonProbe.ExitCode)
            if ($pythonProbe.StdOut) { Write-UiLog ("Python version-check stdout: {0}" -f $pythonProbe.StdOut) }
            if ($pythonProbe.StdErr) { Write-UiLog ("Python version-check stderr: {0}" -f $pythonProbe.StdErr) }
            if ($pythonProbe.Error) { Write-UiLog ("Python version-check detail: {0}" -f $pythonProbe.Error) }
            foreach ($probePath in @(
                (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\python.exe'),
                (Join-Path $env:ProgramFiles 'Python313\python.exe'),
                (Join-Path $env:LOCALAPPDATA 'Programs\Python\Launcher\py.exe')
            )) {
                Write-UiLog ("Probe {0}: {1}" -f $probePath, (Test-Path -LiteralPath $probePath -PathType Leaf))
            }
            $python = Find-Python313 -ExtraPaths @($explicitPython)
        }
        if (-not $python) {
            $nearby = @()
            foreach ($root in @((Join-Path $env:LOCALAPPDATA 'Programs\Python'), (Join-Path $env:ProgramFiles 'Python313'))) {
                if (Test-Path -LiteralPath $root -PathType Container) {
                    try { $nearby += Get-ChildItem -LiteralPath $root -Force | Select-Object -ExpandProperty FullName } catch {}
                }
            }
            if ($nearby.Count -gt 0) { Write-UiLog ('Python install directory contents: ' + ($nearby -join '; ')) }
            if (Test-Path -LiteralPath $pythonLog) { Write-UiLog "Python setup log saved at: $pythonLog" }
            throw "Python setup reported success, but the interpreter failed its direct 3.13 x64 execution check. Expected: $explicitPython. The EngineX installer log now includes the executable's stdout, stderr and exit code. Python setup log: $pythonLog. EngineX installer log: $script:InstallerLog."
        }

        $launcherPath = Find-PythonLauncher
        if (-not $launcherPath -and (Test-Path -LiteralPath $launcherExe -PathType Leaf)) {
            $launcherPath = (Resolve-Path -LiteralPath $launcherExe).Path
        }
    }

    if (-not $launcherPath) {
        throw 'Python 3.13 is installed, but the Python launcher py.exe is missing. Run the Python installer again with the Python Launcher feature enabled, then retry EngineX Stems setup.'
    }
    $launcherDir = Split-Path -Parent $launcherPath
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $pathParts = @($userPath -split ';' | Where-Object { $_ })
    if (-not ($pathParts | Where-Object { $_.TrimEnd('\') -ieq $launcherDir.TrimEnd('\') })) {
        $newUserPath = (($pathParts + $launcherDir) -join ';')
        [Environment]::SetEnvironmentVariable('Path', $newUserPath, 'User')
        Write-UiLog 'Added the Python launcher to the current user PATH for future sessions.'
    }
    if (-not (($env:PATH -split ';') | Where-Object { $_.TrimEnd('\') -ieq $launcherDir.TrimEnd('\') })) {
        $env:PATH = $launcherDir + ';' + $env:PATH
    }
    Write-UiLog "Python 3.13 is ready: $python"
    Write-UiLog "Python launcher is ready: $launcherPath"
    return $python
}

function Expand-SafeZip([string]$Archive, [string]$Destination) {
    [System.IO.Directory]::CreateDirectory($Destination) | Out-Null
    $root = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\') + '\'
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        foreach ($entry in $zip.Entries) {
            $relative = $entry.FullName.Replace('/', '\')
            if ([System.IO.Path]::IsPathRooted($relative) -or $relative -match '(^|\\)\.\.(\\|$)') {
                throw "Unsafe path in EngineX package archive: $($entry.FullName)"
            }
            $target = [System.IO.Path]::GetFullPath((Join-Path $Destination $relative))
            if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Archive entry escapes the installation directory: $($entry.FullName)"
            }
            if ($entry.FullName.EndsWith('/')) {
                [System.IO.Directory]::CreateDirectory($target) | Out-Null
                continue
            }
            $parent = Split-Path -Parent $target
            [System.IO.Directory]::CreateDirectory($parent) | Out-Null
            $input = $entry.Open()
            try {
                $output = [System.IO.File]::Open($target, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                try { $input.CopyTo($output) } finally { $output.Dispose() }
            } finally { $input.Dispose() }
        }
    } finally { $zip.Dispose() }
}

function Find-EnginePackageRoot([string]$Path) {
    $candidate = (Resolve-Path -LiteralPath $Path).Path
    if ((Split-Path -Leaf $candidate) -ieq 'stems') { $candidate = Split-Path -Parent $candidate }
    $possible = @($candidate)
    try {
        $possible += Get-ChildItem -LiteralPath $candidate -Directory -Force | Select-Object -ExpandProperty FullName
    } catch {}
    foreach ($root in $possible) {
        $stems = Join-Path $root 'stems'
        $installer = Join-Path $root 'enginex-installer.exe'
        if ((Test-Path -LiteralPath $stems -PathType Container) -and (Test-Path -LiteralPath $installer -PathType Leaf)) {
            $required = @('run-home-worker.ps1', 'drive_stems.py', 'worker.py')
            $missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $stems $_) -PathType Leaf) })
            if ($missing.Count -eq 0) { return (Resolve-Path -LiteralPath $root).Path }
        }
    }
    throw 'The selected folder is not an extracted Windows EngineX package. Select its root (with enginex-installer.exe and stems\) or its stems\ folder.'
}

function Create-Shortcut([string]$ShortcutPath, [string]$TargetPath, [string]$Arguments, [string]$WorkingDirectory, [string]$IconPath) {
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($ShortcutPath)
    $shortcut.TargetPath = $TargetPath
    $shortcut.Arguments = $Arguments
    $shortcut.WorkingDirectory = $WorkingDirectory
    if ($IconPath -and (Test-Path -LiteralPath $IconPath)) { $shortcut.IconLocation = $IconPath }
    $shortcut.Save()
}

function Write-WindowsUninstaller([string]$InstallDir, [string]$DataDir, [string]$StartMenuDir, [string]$DesktopShortcut) {
    $uninstaller = @'
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$installDir = '__INSTALL__'
$marker = Join-Path $installDir '.enginex-stems-gui-install'
if (-not (Test-Path -LiteralPath $marker)) {
    [System.Windows.Forms.MessageBox]::Show('The EngineX Stems installation marker is missing. Nothing was removed.', 'EngineX Stems Uninstaller', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    exit 1
}
$lines = Get-Content -LiteralPath $marker
if ($lines -notcontains 'product=EngineX-Stems-GUI-Windows' -or $lines -notcontains ('install_dir=' + $installDir)) {
    [System.Windows.Forms.MessageBox]::Show('The installation marker does not match this folder. Nothing was removed.', 'EngineX Stems Uninstaller', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    exit 1
}
$message = "This removes the complete EngineX Stems installation folder:`r`n$installDir`r`n`r`nThe application and any active EngineX worker jobs will be closed before removal.`r`n`r`nIt also removes the Start menu and desktop shortcuts and the GUI's private Python/PySide6 environment.`r`n`r`nThe shared EngineX worker environment and models under $($env:USERPROFILE)\.enginex-stems are kept. Python 3.13 and Microsoft runtimes are kept because other applications may use them.`r`n`r`nContinue?"
$answer = [System.Windows.Forms.MessageBox]::Show($message, 'Uninstall EngineX Stems', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { exit 0 }

# Run deletion from a separate PowerShell process staged in %TEMP%. This lets
# the current uninstaller exit before Windows is asked to remove its own folder.
$startMenuDir = '__STARTMENU__'
$desktopShortcut = '__DESKTOP__'
$dataDir = '__DATA__'
$helperLines = @(
'param([int]$ParentPid)',
'$ErrorActionPreference = ''SilentlyContinue''',
'Add-Type -AssemblyName System.Windows.Forms',
'$config = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String(''__CONFIG__'')) | ConvertFrom-Json',
'$installDir = [string]$config.InstallDir',
'$startMenuDir = [string]$config.StartMenuDir',
'$desktopShortcut = [string]$config.DesktopShortcut',
'$dataDir = [string]$config.DataDir',
'$logPath = Join-Path $env:TEMP ''EngineX-Stems-GUI-Uninstall.log''',
'function Write-UninstallLog([string]$Text) { try { Add-Content -LiteralPath $logPath -Value (''[{0}] {1}'' -f (Get-Date -Format ''HH:mm:ss''), $Text) -Encoding UTF8 } catch {} }',
'Write-UninstallLog ''Cleanup helper started.''',
'for ($wait = 0; $wait -lt 80; $wait++) { try { Get-Process -Id $ParentPid -ErrorAction Stop | Out-Null; Start-Sleep -Milliseconds 250 } catch { break } }',
'Write-UninstallLog ''Uninstaller process has exited; closing remaining EngineX processes.''',
'$all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)',
'$killIds = @()',
'foreach ($proc in $all) { $processId = [int]$proc.ProcessId; if ($processId -eq $PID -or $processId -eq $ParentPid) { continue }; $name = [string]$proc.Name; $cmd = [string]$proc.CommandLine; if ($cmd.IndexOf($installDir, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }; $isPythonWorker = ($name -match ''^pythonw?\.exe$'' -and $cmd -match ''(enginex_stems_qt|enginex_stems_progress_worker|drive_stems|worker)\.py''); $isPowerShellWorker = ($name -match ''^(powershell|pwsh)\.exe$'' -and $cmd -match ''run-home-worker(-gui)?\.ps1''); $isBatchLauncher = ($name -match ''^cmd\.exe$'' -and $cmd -match ''start-gui\.bat''); if ($isPythonWorker -or $isPowerShellWorker -or $isBatchLauncher) { if ($killIds -notcontains $processId) { $killIds += $processId } } }',
'$changed = $true',
'while ($changed) { $changed = $false; foreach ($proc in $all) { $processId = [int]$proc.ProcessId; $parentId = [int]$proc.ParentProcessId; if ($killIds -notcontains $processId -and $killIds -contains $parentId) { $killIds += $processId; $changed = $true } } }',
'foreach ($processId in $killIds) { try { $proc = Get-Process -Id $processId -ErrorAction Stop; if ($proc.MainWindowHandle -ne 0) { [void]$proc.CloseMainWindow() } } catch {} }',
'if ($killIds.Count -gt 0) { Write-UninstallLog (''Closing {0} EngineX-related process(es).'' -f $killIds.Count); Start-Sleep -Seconds 3; foreach ($processId in $killIds) { try { Stop-Process -Id $processId -Force -ErrorAction Stop } catch {} } }',
'Start-Sleep -Milliseconds 700',
'$removed = $false',
'$lastError = ''The installation folder is still in use.''',
'$nl = [Environment]::NewLine',
'for ($attempt = 1; $attempt -le 12; $attempt++) { try { if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction Stop }; if (-not (Test-Path -LiteralPath $installDir)) { $removed = $true; break } } catch { $lastError = $_.Exception.Message; Write-UninstallLog (''Removal attempt {0} failed: {1}'' -f $attempt, $lastError); Start-Sleep -Seconds 1 } }',
'if (-not $removed) { $stillRunning = @(); foreach ($proc in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) { $cmd = [string]$proc.CommandLine; if ($cmd.IndexOf($installDir, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $stillRunning += (''{0} (PID {1})'' -f $proc.Name, $proc.ProcessId) } }; $detail = if ($stillRunning.Count) { $nl + ''Processes still referencing the installation:'' + $nl + ($stillRunning -join $nl) } else { '''' }; Write-UninstallLog (''ERROR: installation folder could not be removed. '' + $lastError + $detail); [System.Windows.Forms.MessageBox]::Show((''EngineX Stems could not remove its installation folder.'' + $nl + $nl + $lastError + $detail + $nl + $nl + ''Close any remaining EngineX Stems windows or terminals opened inside the installation folder, then run the uninstaller again. Diagnostic log: '' + $logPath), ''Uninstall incomplete'', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null; exit 1 }',
'Write-UninstallLog ''Installation folder removed successfully.''',
'$uninstallKey = ''HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\EngineXStemsGUI''',
'try { Remove-Item -LiteralPath $uninstallKey -Recurse -Force -ErrorAction SilentlyContinue } catch {}',
'try { if (Test-Path -LiteralPath $startMenuDir) { Remove-Item -LiteralPath $startMenuDir -Recurse -Force -ErrorAction SilentlyContinue } } catch {}',
'try { if (Test-Path -LiteralPath $desktopShortcut) { Remove-Item -LiteralPath $desktopShortcut -Force -ErrorAction SilentlyContinue } } catch {}',
'$dataCleanupWarning = ''''',
'try { if (Test-Path -LiteralPath $dataDir) { Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction Stop }; Write-UninstallLog ''Private GUI Python environment removed.'' } catch { $dataCleanupWarning = $_.Exception.Message; Write-UninstallLog (''Could not remove GUI Python environment: '' + $dataCleanupWarning) }',
'Write-UninstallLog ''Uninstall completed.''',
'if ($dataCleanupWarning) { [System.Windows.Forms.MessageBox]::Show((''The EngineX Stems application folder was removed, but its private GUI Python environment could not be deleted:'' + $nl + $dataDir + $nl + $dataCleanupWarning + $nl + $nl + ''You can remove that folder manually after closing any process using it.''), ''Uninstall completed with a warning'', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null } else { [System.Windows.Forms.MessageBox]::Show(''EngineX Stems has been completely removed. Shared Python, worker environments, models and system runtimes were left in place.'', ''Uninstall complete'', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null }'
)
$helperText = $helperLines -join [Environment]::NewLine
$configJson = [ordered]@{ InstallDir = $installDir; StartMenuDir = $startMenuDir; DesktopShortcut = $desktopShortcut; DataDir = $dataDir } | ConvertTo-Json -Compress
$configBase64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($configJson))
$helperText = $helperText.Replace('__CONFIG__', $configBase64)
$helperPath = Join-Path $env:TEMP ('EngineX-Stems-Uninstall-' + [Guid]::NewGuid().ToString('N') + '.ps1')
Set-Content -LiteralPath $helperPath -Value $helperText -Encoding UTF8
Set-Location $env:TEMP
$powerShellPath = Join-Path $PSHOME 'powershell.exe'
$helperArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $helperPath + '" -ParentPid ' + $PID
Start-Process -FilePath $powerShellPath -ArgumentList $helperArgs -WindowStyle Hidden
[System.Windows.Forms.MessageBox]::Show('Uninstallation has started. EngineX Stems and its active worker processes will close, then the installation files will be removed.', 'EngineX Stems Uninstaller', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
exit 0
'@
    $uninstaller = $uninstaller.Replace('__INSTALL__', $InstallDir.Replace("'", "''"))
    $uninstaller = $uninstaller.Replace('__STARTMENU__', $StartMenuDir.Replace("'", "''"))
    $uninstaller = $uninstaller.Replace('__DESKTOP__', $DesktopShortcut.Replace("'", "''"))
    $uninstaller = $uninstaller.Replace('__DATA__', $DataDir.Replace("'", "''"))
    $path = Join-Path $InstallDir 'uninstall-enginex-stems.ps1'
    Set-Content -LiteralPath $path -Value $uninstaller -Encoding UTF8
}
function Install-EngineX {
    param([string]$SelectedPackage, [string]$InstallDir)
    $InstallDir = [System.IO.Path]::GetFullPath($InstallDir)
    $dataDir = Join-Path $env:LOCALAPPDATA 'EngineX-Stems-GUI'
    $guiVenv = Join-Path $dataDir 'gui-venv'
    $tempRoot = Join-Path $env:TEMP ('EngineX-Stems-Setup-' + [Guid]::NewGuid().ToString('N'))
    $startMenuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\EngineX Stems'
    $desktopShortcut = Join-Path ([Environment]::GetFolderPath('Desktop')) 'EngineX Stems.lnk'
    $python = $null
    try {
        Set-InstallProgress 3 'Checking prerequisites...'
        Ensure-Prerequisites
        $python = Ensure-Python313

        Set-InstallProgress 18 'Preparing EngineX-OS package...'
        New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
        $packageRoot = $null
        $engineReleaseTag = 'local package (user selected)'
        if ($SelectedPackage -and (Test-Path -LiteralPath $SelectedPackage -PathType Container)) {
            $packageRoot = Find-EnginePackageRoot $SelectedPackage
            Write-UiLog "Using the selected EngineX package: $packageRoot"
        } else {
            $engineRelease = Get-LatestEngineXWindowsPackage
            $engineReleaseTag = $engineRelease.Tag
            $archive = Join-Path $tempRoot $engineRelease.Name
            Download-VerifiedFile $engineRelease.Url $archive $engineRelease.Sha256 ("EngineX-OS {0} Windows x64 package" -f $engineRelease.Tag)
            $extractDir = Join-Path $tempRoot 'engine-package'
            Expand-SafeZip $archive $extractDir
            $packageRoot = Find-EnginePackageRoot $extractDir
        }

        $packageFull = [System.IO.Path]::GetFullPath($packageRoot).TrimEnd('\')
        $installFull = [System.IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
        if ($packageFull -ieq $installFull -or $packageFull.StartsWith($installFull + '\', [StringComparison]::OrdinalIgnoreCase) -or $installFull.StartsWith($packageFull + '\', [StringComparison]::OrdinalIgnoreCase)) {
            throw 'The installation destination must be separate from the selected EngineX source package. Choose a different destination folder.'
        }

        Set-InstallProgress 38 'Checking installation destination...'
        $parent = Split-Path -Parent $InstallDir
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        $writeProbe = Join-Path $parent ('.enginex-write-test-' + [Guid]::NewGuid().ToString('N'))
        try { [System.IO.File]::WriteAllText($writeProbe, 'test') } finally { Remove-Item -LiteralPath $writeProbe -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $InstallDir) {
            $marker = Join-Path $InstallDir $script:InstallMarker
            if (Test-Path -LiteralPath $marker) {
                $markerText = Get-Content -LiteralPath $marker
                if ($markerText -notcontains 'product=EngineX-Stems-GUI-Windows' -or $markerText -notcontains ('install_dir=' + $InstallDir)) {
                    throw 'The existing destination has an invalid EngineX Stems marker. Choose a different folder.'
                }
                Write-UiLog 'Upgrading a previous EngineX Stems GUI installation in place.'
                Remove-Item -LiteralPath $InstallDir -Recurse -Force
            } elseif ((Get-ChildItem -LiteralPath $InstallDir -Force | Measure-Object).Count -gt 0) {
                throw 'The destination folder is not empty and is not a managed EngineX Stems installation. Choose another folder.'
            }
        }
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
        Get-ChildItem -LiteralPath $packageRoot -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $InstallDir -Recurse -Force
        }
        $stemsDir = Join-Path $InstallDir 'stems'
        foreach ($required in @('run-home-worker.ps1','drive_stems.py','worker.py')) {
            if (-not (Test-Path -LiteralPath (Join-Path $stemsDir $required) -PathType Leaf)) { throw "Required Windows worker file is missing after staging: $required" }
        }
        $daemonPath = Join-Path $stemsDir 'enginex-stemsd.exe'
        if (-not (Test-Path -LiteralPath $daemonPath -PathType Leaf)) {
            $daemonPath = Join-Path $InstallDir 'enginex-stemsd.exe'
        }
        if (-not (Test-Path -LiteralPath $daemonPath -PathType Leaf)) {
            Write-UiLog 'Note: enginex-stemsd.exe was not found. Drive-based GUI tasks use -Drive and do not require the LAN daemon.'
        }

        # Preserve the upstream worker logic, but select Python 3.13 when the known
        # py.exe -3 venv creation command is present. This avoids choosing a newer interpreter.
        $workerPath = Join-Path $stemsDir 'run-home-worker.ps1'
        $workerText = [System.IO.File]::ReadAllText($workerPath)
        $pythonLauncherCommand = Get-Command 'py.exe' -ErrorAction Stop
        $pythonLauncherDirectory = Split-Path -Parent $pythonLauncherCommand.Source
        $pathBootstrap = @'
# EngineX Stems GUI: make the Python launcher visible even when Explorer
# was started before the installer updated the user's PATH.
$pythonLauncherDirectory = '__PY_LAUNCHER_DIR__'
if (Test-Path (Join-Path $pythonLauncherDirectory 'py.exe')) {
    if (-not (($env:PATH -split ';') | Where-Object { $_ -ieq $pythonLauncherDirectory })) { $env:PATH = $pythonLauncherDirectory + ';' + $env:PATH }
}
'@
        $pathBootstrap = $pathBootstrap.Replace('__PY_LAUNCHER_DIR__', $pythonLauncherDirectory.Replace("'", "''"))
        if ($workerText -notmatch 'EngineX Stems GUI: make the per-user Python launcher visible') {
            $hereLine = '$here = $PSScriptRoot'
            if ($workerText.Contains($hereLine)) { $workerText = $workerText.Replace($hereLine, $hereLine + "`r`n" + $pathBootstrap) }
        }
        $workerPattern = 'Invoke-Checked\s+py\.exe\s+-3\s+-m\s+venv\s+\$venv'
        if ($workerText -match $workerPattern) {
            $workerText = [regex]::Replace($workerText, $workerPattern, 'Invoke-Checked py.exe -3.13 -m venv $venv', 1)
            [System.IO.File]::WriteAllText($workerPath, $workerText, (New-Object System.Text.UTF8Encoding($true)))
            Write-UiLog 'Configured the worker to use Python 3.13 for its isolated processing environment.'
        } elseif ($workerText -notmatch 'py\.exe\s+-3\.13\s+-m\s+venv') {
            Write-UiLog 'Warning: the worker launcher does not contain the recognised Python venv command; check its Python selection before processing.'
        }

        Set-InstallProgress 55 'Adding the EngineX Stems GUI...'
        $payload = Join-Path $script:ProjectRoot 'payload'
        foreach ($file in @('enginex_stems_qt.py','enginex_stems_progress_worker.py')) {
            $source = Join-Path $payload $file
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing GUI payload: $source" }
            Copy-Item -LiteralPath $source -Destination (Join-Path $stemsDir $file) -Force
        }

        # Keep the official EngineX worker untouched. Create a sibling launcher
        # copy that can route drive jobs through our telemetry shim. If a future
        # EngineX release changes this exact call site, retain a functional
        # stock launcher and let the GUI fall back to the worker's own messages.
        $guiWorkerPath = Join-Path $stemsDir 'run-home-worker-gui.ps1'
        $driveArgsAnchor = '$driveArgs = @((Join-Path $here ''drive_stems.py''), ''--drive'', $Drive)'
        $driveArgsReplacement = @'
$guiDriveScript = if ($env:ENGINEX_GUI_DRIVE_SCRIPT -and (Test-Path -LiteralPath $env:ENGINEX_GUI_DRIVE_SCRIPT -PathType Leaf)) { $env:ENGINEX_GUI_DRIVE_SCRIPT } else { Join-Path $here 'drive_stems.py' }
$driveArgs = @($guiDriveScript, '--drive', $Drive)
'@
        $guiWorkerText = $workerText
        $anchorCount = ([regex]::Matches($guiWorkerText, [regex]::Escape($driveArgsAnchor))).Count
        if ($anchorCount -eq 1) {
            $guiWorkerText = $guiWorkerText.Replace($driveArgsAnchor, $driveArgsReplacement.Trim())
            Write-UiLog 'Enabled detailed GUI activity events for drive rendering; the official EngineX worker remains unchanged.'
        } else {
            Write-UiLog "The EngineX drive-launcher line was not uniquely recognised ($anchorCount matches). Detailed telemetry will use standard worker output for this release."
        }
        [System.IO.File]::WriteAllText($guiWorkerPath, $guiWorkerText, (New-Object System.Text.UTF8Encoding($true)))

        $sourceIcons = Join-Path $payload 'icons'
        $destIcons = Join-Path $stemsDir 'icons'
        New-Item -ItemType Directory -Path $destIcons -Force | Out-Null
        foreach ($icon in @('enginex-stems.svg','enginex-stems.ico')) {
            $iconSource = Join-Path $sourceIcons $icon
            if (Test-Path -LiteralPath $iconSource) { Copy-Item -LiteralPath $iconSource -Destination (Join-Path $destIcons $icon) -Force }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $destIcons 'enginex-stems.ico'))) {
            throw 'The Windows application icon (enginex-stems.ico) is missing from the installer payload.'
        }
        $markerText = @(
            'product=EngineX-Stems-GUI-Windows',
            "install_dir=$InstallDir",
            "enginex_os_release=$engineReleaseTag",
            "python_version=$script:PythonVersion"
        )
        Set-Content -LiteralPath (Join-Path $InstallDir $script:InstallMarker) -Value $markerText -Encoding UTF8

        Set-InstallProgress 65 'Preparing the private GUI Python environment...'
        if (Test-Path -LiteralPath $guiVenv) { Remove-Item -LiteralPath $guiVenv -Recurse -Force }
        New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
        $venvResult = Start-Process -FilePath $python -ArgumentList ('-m venv "' + $guiVenv + '"') -Wait -PassThru -NoNewWindow
        if ($venvResult.ExitCode -ne 0) { throw "Could not create the GUI Python environment (exit $($venvResult.ExitCode))." }
        $guiPython = Join-Path $guiVenv 'Scripts\python.exe'
        $guiPythonw = Join-Path $guiVenv 'Scripts\pythonw.exe'
        if (-not (Test-Path -LiteralPath $guiPythonw)) { throw 'pythonw.exe is missing from the GUI Python environment.' }
        Write-UiLog 'Installing PySide6 Essentials (Qt GUI runtime).'
        $pipResult = Start-Process -FilePath $guiPython -ArgumentList '-m pip install --upgrade pip' -Wait -PassThru -NoNewWindow
        if ($pipResult.ExitCode -ne 0) { throw 'Could not upgrade pip in the private GUI environment.' }
        $pysideResult = Start-Process -FilePath $guiPython -ArgumentList ("-m pip install PySide6-Essentials==$script:PySideVersion") -Wait -PassThru -NoNewWindow
        if ($pysideResult.ExitCode -ne 0) { throw 'PySide6 Essentials could not be installed. Check internet access and try again.' }
        & $guiPython -c "from PySide6.QtWidgets import QApplication; print('Qt ready')"
        if ($LASTEXITCODE -ne 0) { throw 'The GUI Python runtime failed its PySide6 import test.' }

        Set-InstallProgress 88 'Creating Start menu and desktop shortcuts...'
        New-Item -ItemType Directory -Path $startMenuDir -Force | Out-Null
        $guiScript = Join-Path $stemsDir 'enginex_stems_qt.py'
        $iconPath = Join-Path $destIcons 'enginex-stems.ico'
        Create-Shortcut (Join-Path $startMenuDir 'EngineX Stems.lnk') $guiPythonw ('"' + $guiScript + '"') $stemsDir $iconPath
        Create-Shortcut (Join-Path $startMenuDir 'Uninstall EngineX Stems.lnk') (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $InstallDir 'uninstall-enginex-stems.ps1') + '"') $env:TEMP $iconPath
        if ($script:DesktopCheck.Checked) { Create-Shortcut $desktopShortcut $guiPythonw ('"' + $guiScript + '"') $stemsDir $iconPath }
        Write-WindowsUninstaller $InstallDir $dataDir $startMenuDir $desktopShortcut

        $uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\EngineXStemsGUI'
        New-Item -Path $uninstallKey -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name DisplayName -Value 'EngineX Stems GUI' -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name DisplayVersion -Value '1.1.8' -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name Publisher -Value 'EngineX Stems GUI' -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name InstallLocation -Value $InstallDir -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name UninstallString -Value ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $InstallDir 'uninstall-enginex-stems.ps1') + '"') -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name NoModify -Value 1 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $uninstallKey -Name NoRepair -Value 1 -PropertyType DWord -Force | Out-Null

        $bat = '@echo off' + "`r`n" + '"' + $guiPython + '" "' + $guiScript + '" %*' + "`r`n"
        Set-Content -LiteralPath (Join-Path $stemsDir 'start-gui.bat') -Value $bat -Encoding ASCII
        Set-InstallProgress 100 'Installation complete.'
        Write-UiLog "Installed EngineX Stems to $InstallDir"
        Write-UiLog 'The app has a Start menu entry and (if selected) a desktop shortcut.'
        Write-UiLog 'The EngineX worker creates its separate .enginex-stems environment and downloads the Demucs/PyTorch model on first processing run.'
        [System.Windows.Forms.MessageBox]::Show("EngineX Stems GUI was installed successfully.`r`n`r`nApplication folder:`r`n$InstallDir`r`n`r`nPython: $script:PythonVersion`r`nGUI runtime: private PySide6 environment`r`nUninstaller: $InstallDir\uninstall-enginex-stems.ps1`r`n`r`nLaunch EngineX Stems from the Start menu or desktop shortcut.", 'Installation complete', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# Build the compact Windows Forms installer window.
$form = New-Object System.Windows.Forms.Form
$installerIconPath = Join-Path $script:ProjectRoot 'payload\icons\enginex-stems.ico'
if (Test-Path -LiteralPath $installerIconPath) {
    try { $form.Icon = New-Object -TypeName System.Drawing.Icon -ArgumentList $installerIconPath }
    catch { Write-UiLog ("Could not load the custom installer icon: {0}" -f $_.Exception.Message) }
}
$form.Text = 'EngineX Stems GUI Installer'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(760, 600)
$form.MinimumSize = New-Object System.Drawing.Size(760, 600)
$form.MaximizeBox = $false
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'EngineX Stems'
$title.Font = New-Object System.Drawing.Font('Segoe UI', 17, [System.Drawing.FontStyle]::Bold)
$title.Location = New-Object System.Drawing.Point(22, 18)
$title.Size = New-Object System.Drawing.Size(690, 34)
$form.Controls.Add($title)

$description = New-Object System.Windows.Forms.Label
$description.Text = 'Install the Windows EngineX-OS worker package and the standalone desktop GUI. Python and missing Windows runtimes are checked automatically.'
$description.Location = New-Object System.Drawing.Point(24, 58)
$description.Size = New-Object System.Drawing.Size(700, 38)
$form.Controls.Add($description)

$sourceLabel = New-Object System.Windows.Forms.Label
$sourceLabel.Text = 'Existing extracted EngineX Windows package (optional)'
$sourceLabel.Location = New-Object System.Drawing.Point(24, 112)
$sourceLabel.Size = New-Object System.Drawing.Size(680, 20)
$form.Controls.Add($sourceLabel)
$sourceBox = New-Object System.Windows.Forms.TextBox
$sourceBox.Location = New-Object System.Drawing.Point(24, 136)
$sourceBox.Size = New-Object System.Drawing.Size(580, 25)
$form.Controls.Add($sourceBox)
$sourceBrowse = New-Object System.Windows.Forms.Button
$sourceBrowse.Text = 'Browse...'
$sourceBrowse.Location = New-Object System.Drawing.Point(614, 134)
$sourceBrowse.Size = New-Object System.Drawing.Size(110, 28)
$sourceBrowse.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Select the extracted EngineX-OS Windows package root or its stems folder.'
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $sourceBox.Text = $dialog.SelectedPath }
})
$form.Controls.Add($sourceBrowse)
$sourceHint = New-Object System.Windows.Forms.Label
$sourceHint.Text = 'Select the package root containing enginex-installer.exe and stems\, or select stems\ directly. Leave empty for automatic download.'
$sourceHint.ForeColor = [System.Drawing.Color]::DimGray
$sourceHint.Location = New-Object System.Drawing.Point(24, 164)
$sourceHint.Size = New-Object System.Drawing.Size(700, 32)
$form.Controls.Add($sourceHint)

$installLabel = New-Object System.Windows.Forms.Label
$installLabel.Text = 'Installation destination'
$installLabel.Location = New-Object System.Drawing.Point(24, 210)
$installLabel.Size = New-Object System.Drawing.Size(680, 20)
$form.Controls.Add($installLabel)
$installBox = New-Object System.Windows.Forms.TextBox
$installBox.Text = Join-Path $env:LOCALAPPDATA 'Programs\EngineX Stems'
$installBox.Location = New-Object System.Drawing.Point(24, 234)
$installBox.Size = New-Object System.Drawing.Size(580, 25)
$form.Controls.Add($installBox)
$installBrowse = New-Object System.Windows.Forms.Button
$installBrowse.Text = 'Browse...'
$installBrowse.Location = New-Object System.Drawing.Point(614, 232)
$installBrowse.Size = New-Object System.Drawing.Size(110, 28)
$installBrowse.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Choose the folder where EngineX Stems will be installed.'
    $dialog.SelectedPath = Split-Path -Parent $installBox.Text
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $installBox.Text = Join-Path $dialog.SelectedPath 'EngineX Stems' }
})
$form.Controls.Add($installBrowse)
$installHint = New-Object System.Windows.Forms.Label
$installHint.Text = 'Default: %LOCALAPPDATA%\Programs\EngineX Stems. Per-user installation; administrator rights are not normally required.'
$installHint.ForeColor = [System.Drawing.Color]::DimGray
$installHint.Location = New-Object System.Drawing.Point(24, 262)
$installHint.Size = New-Object System.Drawing.Size(700, 30)
$form.Controls.Add($installHint)

$script:DesktopCheck = New-Object System.Windows.Forms.CheckBox
$script:DesktopCheck.Text = 'Create desktop shortcut'
$script:DesktopCheck.Checked = $true
$script:DesktopCheck.Location = New-Object System.Drawing.Point(24, 298)
$script:DesktopCheck.Size = New-Object System.Drawing.Size(220, 24)
$form.Controls.Add($script:DesktopCheck)

$script:StatusLabel = New-Object System.Windows.Forms.Label
$script:StatusLabel.Text = 'Ready'
$script:StatusLabel.Location = New-Object System.Drawing.Point(24, 332)
$script:StatusLabel.Size = New-Object System.Drawing.Size(700, 20)
$form.Controls.Add($script:StatusLabel)
$script:ProgressBar = New-Object System.Windows.Forms.ProgressBar
$script:ProgressBar.Location = New-Object System.Drawing.Point(24, 354)
$script:ProgressBar.Size = New-Object System.Drawing.Size(700, 22)
$script:ProgressBar.Minimum = 0
$script:ProgressBar.Maximum = 100
$form.Controls.Add($script:ProgressBar)
$script:LogBox = New-Object System.Windows.Forms.TextBox
$script:LogBox.Location = New-Object System.Drawing.Point(24, 388)
$script:LogBox.Size = New-Object System.Drawing.Size(700, 115)
$script:LogBox.Multiline = $true
$script:LogBox.ReadOnly = $true
$script:LogBox.ScrollBars = 'Vertical'
$script:LogBox.WordWrap = $false
$form.Controls.Add($script:LogBox)

$installButton = New-Object System.Windows.Forms.Button
$installButton.Text = 'Install EngineX Stems'
$installButton.Location = New-Object System.Drawing.Point(465, 516)
$installButton.Size = New-Object System.Drawing.Size(160, 32)
$installButton.Add_Click({
    $source = $sourceBox.Text.Trim()
    $destination = $installBox.Text.Trim()
    if (-not $destination) {
        [System.Windows.Forms.MessageBox]::Show('Choose an installation destination.', 'EngineX Stems', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $installButton.Enabled = $false
    $sourceBrowse.Enabled = $false
    $installBrowse.Enabled = $false
    $form.UseWaitCursor = $true
    $script:LogBox.Clear()
    try {
        Install-EngineX -SelectedPackage $source -InstallDir $destination
    } catch {
        Write-UiLog "ERROR: $($_.Exception.Message)"
        Set-InstallProgress 0 'Installation failed.'
        [System.Windows.Forms.MessageBox]::Show("Installation failed:`r`n$($_.Exception.Message)`r`n`r`nInstaller log: $script:InstallerLog", 'EngineX Stems Installer', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    } finally {
        $form.UseWaitCursor = $false
        $installButton.Enabled = $true
        $sourceBrowse.Enabled = $true
        $installBrowse.Enabled = $true
    }
})
$form.Controls.Add($installButton)
$closeButton = New-Object System.Windows.Forms.Button
$closeButton.Text = 'Close'
$closeButton.Location = New-Object System.Drawing.Point(638, 516)
$closeButton.Size = New-Object System.Drawing.Size(86, 32)
$closeButton.Add_Click({ $form.Close() })
$form.Controls.Add($closeButton)

Write-UiLog 'Windows installer ready. It will detect installed runtimes and install only missing prerequisites.'
[void]$form.ShowDialog()
