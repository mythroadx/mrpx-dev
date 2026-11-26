#requires -Version 7.3
param(
    [Parameter(Position = 0)]
    [ValidateSet('new', 'pack', 'run', 'test')]
    [string]$Command = 'run',
    [Parameter(Position = 1)]
    [string]$Project = 'examples\snake',
    [ValidateSet('unicorn')]
    [string]$Runtime = 'unicorn',
    [string]$Screenshot,
    [int]$CaptureDelay = 2200,
    [switch]$Headless
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = $PSScriptRoot

function Ensure-Unicorn {
    $bin = Join-Path $root 'bin\mrpx-v0.0.1-windows-amd64\bin'
    foreach ($file in @('main.exe', 'SDL2.dll', 'libwinpthread-1.dll', 'cfunction.ext',
            'mythroad\system\gb12.uc2', 'mythroad\system\gb16.uc2')) {
        if (-not (Test-Path -LiteralPath (Join-Path $bin $file) -PathType Leaf)) {
            throw "Incomplete bundled mrpx debugger: missing $file in $bin. Restore the SDK files."
        }
    }
    return (Join-Path $bin 'main.exe')
}

function Pack-Project([string]$Path) {
    $dir = [IO.Path]::GetFullPath($Path, $root)
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        throw "Project directory not found: $dir"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'start.mr') -PathType Leaf)) {
        throw "Project must contain start.mr: $dir"
    }
    if (Test-Path -LiteralPath (Join-Path $dir 'mrp-manifest.json')) {
        throw 'mrp-manifest.json is reserved by the archive reconstruction tool and cannot be used in an SDK project.'
    }
    $python = (Get-Command python -ErrorAction Stop).Source
    $runDir = Join-Path $root ("build\apps\app-" + [Guid]::NewGuid().ToString('N'))
    $mrpDir = Join-Path $runDir 'mythroad'
    New-Item -ItemType Directory -Path $mrpDir -Force | Out-Null
    $package = Join-Path $mrpDir 'app.mrp'
    & $python (Join-Path $root 'tools\sdk_pack.py') $dir $package | Out-Host
    if ($LASTEXITCODE -ne 0) {
        Remove-Item -LiteralPath $runDir -Recurse -Force
        throw 'Packing failed; see the error above.'
    }
    Write-Host "MRP: $package"
    return $runDir
}

switch ($Command) {
    'new' {
        if ($Project -notmatch '^[A-Za-z][A-Za-z0-9_-]{0,47}$') {
            throw 'Project name must start with an ASCII letter and contain only letters, digits, _ or - (maximum 48 characters).'
        }
        $destination = Join-Path $root "apps\$Project"
        if (Test-Path -LiteralPath $destination) { throw "Project already exists: $destination" }
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $root 'templates\app\start.mr') -Destination $destination
        $template = [IO.File]::ReadAllText((Join-Path $root 'templates\app\project.mpr'))
        $template = $template.Replace('projectname=MyApp', "projectname=$Project")
        [IO.File]::WriteAllText((Join-Path $destination 'project.mpr'), $template, [Text.UTF8Encoding]::new($false))
        Write-Host "Created: $destination"
    }
    'pack' {
        $null = Pack-Project $Project
    }
    'run' {
        if ($Headless -and -not $Screenshot) { throw '-Headless requires -Screenshot.' }
        $runDir = Pack-Project $Project
        $exe = Ensure-Unicorn
        $bin = Split-Path -Parent $exe
        Copy-Item -LiteralPath (Join-Path $bin 'cfunction.ext') -Destination $runDir
        Copy-Item -LiteralPath (Join-Path $bin 'mythroad\system') `
                -Destination (Join-Path $runDir 'mythroad') -Recurse
        $args = @('--mrp', 'app.mrp', '--module', 'start.mr')
        if ($Screenshot) {
            $capture = [IO.Path]::GetFullPath($Screenshot, $root)
            if (Test-Path -LiteralPath $capture) { throw "Screenshot already exists: $capture" }
            $args += @('--screenshot', $capture, '--capture-delay', "$CaptureDelay")
        }
        $oldRuntime = $env:VMRP_RUNTIME_DIR
        $oldVideo = $env:SDL_VIDEODRIVER
        $oldAudio = $env:SDL_AUDIODRIVER
        $oldNetwork = $env:VMRP_DISABLE_NETWORK
        try {
            $env:VMRP_RUNTIME_DIR = $runDir
            if ($Headless) {
                $env:SDL_VIDEODRIVER = 'dummy'
                $env:SDL_AUDIODRIVER = 'dummy'
                $env:VMRP_DISABLE_NETWORK = '1'
            }
            & $exe @args
        } finally {
            $env:VMRP_RUNTIME_DIR = $oldRuntime
            $env:SDL_VIDEODRIVER = $oldVideo
            $env:SDL_AUDIODRIVER = $oldAudio
            $env:VMRP_DISABLE_NETWORK = $oldNetwork
        }
        if ($LASTEXITCODE -ne 0) { throw "Runtime failed with exit code $LASTEXITCODE." }
    }
    'test' {
        $python = (Get-Command python -ErrorAction Stop).Source
        Push-Location $root
        try {
            & $python -m unittest discover -s tests -p test_sdk_pack.py
            if ($LASTEXITCODE -ne 0) { throw 'SDK packer tests failed.' }
        } finally {
            Pop-Location
        }
        $unicorn = Ensure-Unicorn
        & (Join-Path $root 'tests\mythroad_unicorn_tests.ps1') -Executable $unicorn
        & (Join-Path $root 'tests\sdk_tests.ps1')
    }
}
