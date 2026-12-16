$ErrorActionPreference = 'Stop'

function Assert-QuakeWindowsPaths([string]$SourcePath) {
    # Map generation writes temporary files next to the generated assets.
    $generatedPath = 'out\snes_quake\targets\playable-start-source\src\snes_quake\Data\Fly3x\quake\.TextureDivideUnsignedPlayableFallback.i.inc.generated-output-00000000000000000000000000000000-0000.tmp'
    if ($SourcePath.TrimEnd('\').Length + 1 + $generatedPath.Length -lt 260) { return }

    $fileSystem = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'
    $longPaths = (Get-ItemProperty -LiteralPath $fileSystem -Name LongPathsEnabled -ErrorAction SilentlyContinue).LongPathsEnabled
    if ($longPaths -ne 1) {
        throw "This source folder requires Windows long paths. Ask an administrator to turn on the 'Enable Win32 long paths' policy, then reopen PowerShell and run .\build.cmd again. See https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation"
    }
}

function Test-QuakePython([string]$Executable) {
    if (!$Executable -or $Executable -like '*\Microsoft\WindowsApps\*' -or
        !(Test-Path -LiteralPath $Executable -PathType Leaf)) { return $false }
    $ErrorActionPreference = 'Continue'
    $check = & $Executable -c "import ensurepip,platform,struct,sys,sysconfig,venv; print(sys.version_info[:2] == (3,13) and sys.implementation.name == 'cpython' and platform.machine() == 'AMD64' and struct.calcsize('P') == 8 and not sysconfig.get_config_var('Py_GIL_DISABLED'))" 2>$null
    return $LASTEXITCODE -eq 0 -and $check -eq 'True'
}

function Find-QuakePython {
    $candidates = @(
        Get-Command python.exe -CommandType Application -All -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
        foreach ($scope in 'HKCU','HKLM') {
            $key = Get-Item -LiteralPath "${scope}:\Software\Python\PythonCore\3.13\InstallPath" -ErrorAction SilentlyContinue
            if ($key) {
                $registered = $key.GetValue('ExecutablePath')
                if ($registered) { $registered }
                elseif ($key.GetValue('')) { Join-Path ($key.GetValue('')) 'python.exe' }
            }
        }
        Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\python.exe'
    )
    foreach ($candidate in $candidates | Select-Object -Unique) {
        if (Test-QuakePython $candidate) { return $candidate }
    }
}

function Find-QuakeMSBuild {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (!(Test-Path -LiteralPath $vswhere -PathType Leaf)) { return }
    $required = @('-requires','Microsoft.Component.MSBuild','Microsoft.VisualStudio.Component.VC.Tools.x86.x64')
    $find = @('-find','MSBuild\Current\Bin\MSBuild.exe')
    $preferred = & $vswhere -latest -products Microsoft.VisualStudio.Product.BuildTools -version '[18.0,19.0)' @required @find
    if ($preferred -and (Test-Path -LiteralPath $preferred -PathType Leaf)) { return $preferred }
    $available = & $vswhere -latest -products '*' @required @find
    if ($available -and (Test-Path -LiteralPath $available -PathType Leaf)) { return $available }
}

function Find-QuakeWindowsSdk {
    $registry = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots'
    $kits = (Get-ItemProperty -LiteralPath $registry -Name KitsRoot10 -ErrorAction SilentlyContinue).KitsRoot10
    if (!$kits) { $kits = "${env:ProgramFiles(x86)}\Windows Kits\10" }
    foreach ($include in Get-ChildItem -LiteralPath (Join-Path $kits 'Include') -Directory -ErrorAction SilentlyContinue) {
        $header = Join-Path $include.FullName 'um\Windows.h'
        $crtHeader = Join-Path $include.FullName 'ucrt\stdio.h'
        $library = Join-Path $kits "Lib\$($include.Name)\um\x64\kernel32.lib"
        $crtLibrary = Join-Path $kits "Lib\$($include.Name)\ucrt\x64\ucrt.lib"
        if ((Test-Path -LiteralPath $header -PathType Leaf) -and (Test-Path -LiteralPath $crtHeader -PathType Leaf) -and
            (Test-Path -LiteralPath $library -PathType Leaf) -and (Test-Path -LiteralPath $crtLibrary -PathType Leaf)) {
            return $include.Name
        }
    }
}

function Get-QuakeBuildTools {
    $git = (Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    $windowsTar = Join-Path $env:WINDIR 'System32\tar.exe'
    $hasTar = (Test-Path -LiteralPath $windowsTar -PathType Leaf) -or
        (Get-Command bsdtar.exe -CommandType Application -ErrorAction SilentlyContinue)
    [pscustomobject]@{
        Git = $git
        Python = Find-QuakePython
        MSBuild = Find-QuakeMSBuild
        WindowsSdk = Find-QuakeWindowsSdk
        WindowsTar = $hasTar
    }
}

function Get-MissingQuakeTools($Tools) {
    if (!$Tools.Git) { [pscustomobject]@{ Label = 'Git for Windows'; Package = 'Git.Git'; Options = @() } }
    if (!$Tools.Python) { [pscustomobject]@{ Label = '64-bit CPython 3.13'; Package = 'Python.Python.3.13'; Options = @('--scope','user','--architecture','x64') } }
    if (!$Tools.MSBuild -or !$Tools.WindowsSdk) {
        [pscustomobject]@{ Label = 'Visual Studio 2026 Build Tools with Desktop development with C++ and Windows SDK'; Package = 'Microsoft.VisualStudio.BuildTools'; Options = @('--override','--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended') }
    }
}

function Install-QuakeBuildTools([object[]]$Missing) {
    $winget = (Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue).Source
    if (!$winget) { throw 'WinGet is unavailable. Install Microsoft App Installer or install the listed prerequisites manually.' }
    foreach ($tool in $Missing) {
        Write-Host "Installing $($tool.Label)..." -ForegroundColor Cyan
        $arguments = @('install','--exact','--source','winget','--id',$tool.Package,'--silent','--disable-interactivity','--accept-source-agreements','--accept-package-agreements') + $tool.Options
        $startInfo = [Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $winget
        $startInfo.Arguments = ($arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
        $startInfo.UseShellExecute = $false
        $installer = [Diagnostics.Process]::Start($startInfo)
        try {
            $installer.WaitForExit()
            if ($installer.ExitCode -ne 0) {
                $message = "WinGet could not install $($tool.Label) (exit $($installer.ExitCode))."
                if ($tool.Package -eq 'Microsoft.VisualStudio.BuildTools') {
                    $message += ' To update an existing Visual Studio installation, add Desktop development with C++ and the Windows SDK in Visual Studio Installer, then retry.'
                }
                throw $message
            }
        } finally {
            $installer.Dispose()
        }
        Write-Host "Installed $($tool.Label)." -ForegroundColor Green
    }
    $systemPath = [Environment]::GetEnvironmentVariable('Path','Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path','User')
    $env:Path = [Environment]::ExpandEnvironmentVariables("$systemPath;$userPath;$env:Path")
}

function Confirm-QuakeBuildTools {
    $tools = Get-QuakeBuildTools
    if (!$tools.WindowsTar) { throw 'Windows tar.exe is missing. Restore the Windows 11 system tar.exe and try again.' }
    $missing = @(Get-MissingQuakeTools $tools)
    if (!$missing.Count) { return $tools }
    Write-Host 'The build needs these tools:'
    $missing | ForEach-Object { Write-Host "  $($_.Label)" }
    $answer = Read-Host 'Install these tools now with WinGet? [y/N]'
    if ($answer -notmatch '^\s*y(es)?\s*$') { throw 'Setup declined. The ROM build did not start.' }
    Install-QuakeBuildTools $missing
    $tools = Get-QuakeBuildTools
    $remaining = @(Get-MissingQuakeTools $tools)
    if ($remaining.Count) { throw ('Tools still unavailable: ' + ($remaining.Label -join ', ') + '. Finish setup and reopen PowerShell.') }
    $tools
}

$buildArguments = $args
$started = [Diagnostics.Stopwatch]::StartNew()
$originalPath = $env:Path
$originalCache = $env:SNES_MDL_BAKE_CACHE
$exitCode = 1
try {
    Assert-QuakeWindowsPaths $PSScriptRoot
    $tools = Confirm-QuakeBuildTools
    Write-Host 'Build prerequisites are ready.'
    $env:Path = "$(Split-Path -Parent $tools.MSBuild);$(Split-Path -Parent $tools.Git);$env:WINDIR\System32;$env:Path"
    if ([string]::IsNullOrWhiteSpace($env:SNES_MDL_BAKE_CACHE)) {
        $env:SNES_MDL_BAKE_CACHE = Join-Path $env:USERPROFILE 'qb'
    }

    $venv = Join-Path $PSScriptRoot '.venv'
    $python = Join-Path $venv 'Scripts\python.exe'
    if (!(Test-Path -LiteralPath $python -PathType Leaf)) {
        & $tools.Python -m venv $venv
        if ($LASTEXITCODE -ne 0) { throw 'Creating the Python virtual environment failed.' }
    }
    if (!(Test-QuakePython $python)) {
        throw 'The existing .venv cannot run 64-bit CPython 3.13. Move it out of the source folder and retry.'
    }
    $requirements = Join-Path $PSScriptRoot 'requirements.txt'
    & $python -m pip --disable-pip-version-check install --require-hashes -r $requirements
    if ($LASTEXITCODE -ne 0) { throw 'Installing the locked Python requirements failed.' }

    Write-Host 'The first build can take several minutes.'
    $progress = Join-Path $PSScriptRoot 'build_progress.py'
    & $python -u $progress @buildArguments
    $exitCode = $LASTEXITCODE
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
} finally {
    $env:Path = $originalPath
    $env:SNES_MDL_BAKE_CACHE = $originalCache
    Write-Host "Windows build command finished in $($started.Elapsed.ToString('hh\:mm\:ss'))."
}
exit $exitCode
