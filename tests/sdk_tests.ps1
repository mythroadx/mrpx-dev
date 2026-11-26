#requires -Version 7.3
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent
$dev = Join-Path $root 'dev.ps1'
$pwsh = (Get-Command pwsh -ErrorAction Stop).Source
$name = 'SdkTest' + [Guid]::NewGuid().ToString('N')
$project = Join-Path $root "apps\$name"
$temp = Join-Path ([IO.Path]::GetTempPath()) ("mrpx-sdk-test-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
$outputs = [Collections.Generic.List[string]]::new()

function Invoke-Dev([string[]]$Arguments, [bool]$Success = $true, [string]$DevScript = $dev) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $pwsh
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($arg in (@('-NoProfile', '-File', $DevScript) + $Arguments)) { $info.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(60000)) {
            Stop-Process -Id $process.Id -Force
            throw 'SDK command timed out.'
        }
        $log = $stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()
        foreach ($match in [regex]::Matches($log, '(?m)^MRP: (.+)\r?$')) {
            $package = $match.Groups[1].Value.Trim()
            $outputs.Add((Split-Path (Split-Path $package -Parent) -Parent))
        }
        if (($process.ExitCode -eq 0) -ne $Success) {
            throw "Unexpected exit $($process.ExitCode): $log"
        }
        return $log
    } finally { $process.Dispose() }
}

function Read-MrpEntries([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ([Text.Encoding]::ASCII.GetString($bytes, 0, 4) -ne 'MRPG') { throw 'Invalid MRP signature.' }
    $position = [int][BitConverter]::ToUInt32($bytes, 12)
    $end = [int][BitConverter]::ToUInt32($bytes, 4) + 8
    $entries = @{}
    while ($position -lt $end) {
        $length = [int][BitConverter]::ToUInt32($bytes, $position)
        $position += 4
        $name = [Text.Encoding]::ASCII.GetString($bytes, $position, $length - 1)
        $position += $length
        $offset = [int][BitConverter]::ToUInt32($bytes, $position)
        $size = [int][BitConverter]::ToUInt32($bytes, $position + 4)
        $position += 12
        $content = [byte[]]::new($size)
        [Array]::Copy($bytes, $offset, $content, 0, $size)
        if ($entries.ContainsKey($name)) { throw "Duplicate MRP entry: $name" }
        $entries[$name] = $content
    }
    if ($position -ne $end) { throw 'Invalid MRP index length.' }
    return $entries
}

try {
    $null = Invoke-Dev @('new', $name)
    if (-not (Test-Path -LiteralPath (Join-Path $project 'start.mr'))) { throw 'New project has no entry.' }
    $generatedDescriptor = Join-Path $project 'project.mpr'
    if (-not (Test-Path -LiteralPath $generatedDescriptor -PathType Leaf) -or
        -not ([IO.File]::ReadAllText($generatedDescriptor).Contains("projectname=$name"))) {
        throw 'New project has no matching MPR descriptor.'
    }
    Remove-Item -LiteralPath $generatedDescriptor
    $null = Invoke-Dev @('new', $name) $false
    $null = Invoke-Dev @('new', '..\unsafe') $false
    $null = Invoke-Dev @('pack', (Join-Path $temp 'missing')) $false
    $reserved = Join-Path $project 'mrp-manifest.json'
    [IO.File]::WriteAllText($reserved, '{}')
    $null = Invoke-Dev @('pack', $project) $false
    Remove-Item -LiteralPath $reserved
    [IO.File]::WriteAllText((Join-Path $project 'asset.txt'), 'resource')
    $null = Invoke-Dev @('pack', $project)
    $null = Invoke-Dev @('pack', $project)
    if ($outputs.Count -ne 2 -or $outputs[0] -eq $outputs[1]) { throw 'Repeated packs must produce distinct packages.' }
    $package = Join-Path $outputs[0] 'mythroad\app.mrp'
    $entries = Read-MrpEntries $package
    if ($entries.Count -ne 2 -or -not $entries.ContainsKey('start.mr') -or -not $entries.ContainsKey('asset.txt')) {
        throw 'Package is missing the entry or project resource.'
    }
    if ([Convert]::ToHexString($entries['start.mr']) -ne
        [Convert]::ToHexString([IO.File]::ReadAllBytes((Join-Path $project 'start.mr')))) {
        throw 'Packaged entry differs from project source.'
    }
    $descriptor = @'
[information]
projectname=demo
filename=demo.mrp
appname=Demo App
appid=123456
version=7
vendor=Test
description=Test project

[files]
file00=start.mr
file01=asset.txt
'@
    $descriptorPath = Join-Path $project 'project.mpr'
    [IO.File]::WriteAllText($descriptorPath, $descriptor, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $project 'unused.txt'), 'not included')
    $null = Invoke-Dev @('pack', $project)
    $described = Join-Path $outputs[2] 'mythroad\app.mrp'
    $bytes = [IO.File]::ReadAllBytes($described)
    if ([Text.Encoding]::ASCII.GetString($bytes, 16, 8) -ne 'demo.mrp' -or
        [Text.Encoding]::ASCII.GetString($bytes, 28, 8) -ne 'Demo App' -or
        [Text.Encoding]::ASCII.GetString($bytes, 88, 4) -ne 'Test' -or
        [Text.Encoding]::ASCII.GetString($bytes, 128, 12) -ne 'Test project' -or
        [BitConverter]::ToUInt32($bytes, 68) -ne 123456 -or
        [BitConverter]::ToUInt32($bytes, 72) -ne 7 -or
        $bytes[192] -ne 0 -or $bytes[193] -ne 1 -or $bytes[194] -ne 226 -or $bytes[195] -ne 64 -or
        $bytes[196] -ne 0 -or $bytes[197] -ne 0 -or $bytes[198] -ne 0 -or $bytes[199] -ne 7) {
        throw 'Descriptor metadata did not reach both MRP header representations.'
    }
    $describedEntries = Read-MrpEntries $described
    if ($describedEntries.Count -ne 2 -or -not $describedEntries.ContainsKey('start.mr') -or
        -not $describedEntries.ContainsKey('asset.txt')) {
        throw 'Descriptor file list is incorrect.'
    }
    [IO.File]::WriteAllText($descriptorPath, $descriptor.Replace('file01=asset.txt', 'file01=..\outside.txt'))
    $null = Invoke-Dev @('pack', $project) $false
    [IO.File]::WriteAllText($descriptorPath, $descriptor.Replace('appid=123456', 'appid=-1'))
    $failure = Invoke-Dev @('pack', $project) $false
    if (-not $failure.Contains('appid must be a decimal integer')) { throw 'Invalid appid error was not reported.' }
    [IO.File]::WriteAllText($descriptorPath, $descriptor.Replace('appname=Demo App', 'appname=ABCDEFGHIJKLMNOPQRSTUVWX'))
    $failure = Invoke-Dev @('pack', $project) $false
    if (-not $failure.Contains('appname must fit in 23 GBK bytes')) { throw 'Oversized app name was not rejected.' }
    [IO.File]::WriteAllText($descriptorPath, $descriptor.Replace('file00=start.mr', 'file00=missing.mr'))
    $null = Invoke-Dev @('pack', $project) $false
    [IO.File]::WriteAllText($descriptorPath, $descriptor, [Text.UTF8Encoding]::new($false))
    $isolated = Join-Path $temp 'missing-debugger'
    New-Item -ItemType Directory -Path (Join-Path $isolated 'tools') -Force | Out-Null
    Copy-Item -LiteralPath $dev -Destination $isolated
    Copy-Item -LiteralPath (Join-Path $root 'tools\sdk_pack.py') -Destination (Join-Path $isolated 'tools')
    $failure = Invoke-Dev @('run', $project) $false (Join-Path $isolated 'dev.ps1')
    if (-not $failure.Contains('Incomplete bundled mrpx debugger: missing main.exe')) {
        throw "Missing bundled debugger was not reported: $failure"
    }
    $capture = Join-Path $temp 'app.bmp'
    $log = Invoke-Dev @('run', $project, '-Headless', '-Screenshot', $capture)
    if (-not (Test-Path -LiteralPath $capture -PathType Leaf) -or
        -not $log.Contains("bridge_dsm_mr_start_dsm('app.mrp','start.mr',NULL): 0x0")) {
        throw "Default run did not start the generated MRP: $log"
    }
    $demoIds = @{ snake = 10001; sokoban = 10002; dino = 10003; calculator = 10004; stopwatch = 10005 }
    foreach ($example in @('snake', 'sokoban', 'dino', 'calculator', 'stopwatch')) {
        $image = Join-Path $temp "$example.bmp"
        $log = Invoke-Dev @('run', "examples\$example", '-Headless', '-Screenshot', $image)
        if (-not (Test-Path -LiteralPath $image -PathType Leaf) -or
            -not $log.Contains("bridge_dsm_mr_start_dsm('app.mrp','start.mr',NULL): 0x0") -or
            $log -match 'Invalid Guest|Tracing mem_invalid|startup failed') {
            throw "$example failed to start its packaged MRP: $log"
        }
        $demoPackage = Join-Path $outputs[$outputs.Count - 1] 'mythroad\app.mrp'
        $demoBytes = [IO.File]::ReadAllBytes($demoPackage)
        if ([BitConverter]::ToUInt32($demoBytes, 68) -ne $demoIds[$example]) {
            throw "$example descriptor ID was not written to its MRP."
        }
    }
    Write-Host 'PASS: project descriptors, metadata, resource selection, validation and five Unicorn demos.'
} finally {
    if (Test-Path -LiteralPath $project) { Remove-Item -LiteralPath $project -Recurse -Force }
    foreach ($output in $outputs) {
        if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output -Recurse -Force }
    }
    Remove-Item -LiteralPath $temp -Recurse -Force
}
