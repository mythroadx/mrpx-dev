#requires -Version 7.3
param([Parameter(Mandatory = $true)][string]$Executable)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent
$exe = (Resolve-Path -LiteralPath $Executable).Path
$runtimeBin = Split-Path -Parent $exe
$python = (Get-Command python -ErrorAction Stop).Source
$directory = Join-Path ([IO.Path]::GetTempPath()) ("mrpx-dev-unicorn-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $directory -ErrorAction Stop | Out-Null

function Pack-Source([string]$Name, [string]$Source) {
    $inputDir = Join-Path $directory "$Name-input"
    New-Item -ItemType Directory -Path $inputDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $inputDir 'start.mr'), $Source, [Text.UTF8Encoding]::new($false))
    $package = Join-Path $directory "runtime\mythroad\$Name.mrp"
    & $python (Join-Path $root 'tools\sdk_pack.py') $inputDir $package
    if ($LASTEXITCODE -ne 0) { throw "Could not pack $Name.mrp." }
}

function Run-Case([string]$Name, [switch]$SendKey) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $exe
    $info.WorkingDirectory = $directory
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.Environment['VMRP_RUNTIME_DIR'] = Join-Path $directory 'runtime'
    $info.Environment['VMRP_DISABLE_NETWORK'] = '1'
    $info.Environment['SDL_VIDEODRIVER'] = 'dummy'
    $info.Environment['SDL_AUDIODRIVER'] = 'dummy'
    $capture = Join-Path $directory "$Name.bmp"
    $arguments = @('--mrp', "$Name.mrp", '--module', 'start.mr', '--screenshot', $capture,
        '--capture-delay', '2200')
    if ($SendKey) { $arguments += @('--right-softkey-after', '200') }
    foreach ($arg in $arguments) { $info.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(20000)) {
            Stop-Process -Id $process.Id -Force
            throw "$Name timed out."
        }
        $log = $stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) { throw "$Name failed: $log" }
        if (-not $log.Contains("bridge_dsm_mr_start_dsm('$Name.mrp','start.mr',NULL): 0x0") -or
            -not (Test-Path -LiteralPath $capture -PathType Leaf)) {
            throw "$Name did not start or capture: $log"
        }
        if ($log -match 'Invalid Guest|Tracing mem_invalid|dealevent is nil|timer failed') {
            throw "$Name reported a runtime error: $log"
        }
        return $log
    } finally {
        $process.Dispose()
    }
}

try {
    $runtime = Join-Path $directory 'runtime'
    New-Item -ItemType Directory -Path $runtime | Out-Null
    Copy-Item -LiteralPath (Join-Path $runtimeBin 'cfunction.ext') -Destination $runtime
    Copy-Item -LiteralPath (Join-Path $runtimeBin 'mythroad') -Destination $runtime -Recurse
    $snake = [IO.File]::ReadAllText((Join-Path $root 'examples\snake\start.mr'), [Text.Encoding]::UTF8)
    Pack-Source 'snake' $snake
    $null = Run-Case 'snake'
    Add-Type -AssemblyName System.Drawing
    $bitmap = [Drawing.Bitmap]::new((Join-Path $directory 'snake.bmp'))
    try {
        if ($bitmap.Width -ne 240 -or $bitmap.Height -ne 320) { throw 'Unexpected screenshot dimensions.' }
        $head = $bitmap.GetPixel(67, 95)
        $food = $bitmap.GetPixel(105, 99)
        if ($head.R -ne 80 -or $head.G -ne 220 -or $head.B -ne 136 -or
            $food.R -ne 232 -or $food.G -ne 80 -or $food.B -ne 72) {
            throw 'Unexpected snake or food pixels in Unicorn screenshot.'
        }
    } finally {
        $bitmap.Dispose()
    }
    $driver = @'
snake_real_event = dealevent
snake_real_tick = tick
def dealevent(code, key, extra)
  if code == 0 && key == 18 then
    snake_real_event(0, 20, 0)
  else
    snake_real_event(code, key, extra)
  end
end
def tick()
  snake_real_tick()
  print("SNAKE_TEST|" .. _str(snake_x[1]) .. "|" .. _str(snake_y[1]) .. "|" .. _str(score) .. "|" .. _str(state))
  if state == 0 && snake_x[1] == 5 && snake_y[1] == 3 then
    snake_real_event(0, 12, 0)
    snake_real_event(0, 17, 0)
    print("SNAKE_TEST|pause|" .. _str(state))
    snake_real_event(0, 17, 0)
    print("SNAKE_TEST|resume|" .. _str(state))
  end
end
'@
    Pack-Source 'snake-driven' ($snake + "`n" + $driver)
    $log = Run-Case 'snake-driven' -SendKey
    foreach ($marker in @('Sent right softkey for screenshot capture.', 'SNAKE_TEST|4|3|0|0',
        'SNAKE_TEST|5|3|1|0', 'SNAKE_TEST|pause|1', 'SNAKE_TEST|resume|0',
        'SNAKE_TEST|5|2|1|0', 'SNAKE_TEST|5|1|1|0', 'SNAKE_TEST|5|1|1|2')) {
        if (-not $log.Contains($marker)) { throw "Missing $marker in Unicorn output: $log" }
    }
    Write-Host 'PASS: Unicorn MRP startup, pixels, timer, food, input, pause and collision.'

    $sokoban = [IO.File]::ReadAllText((Join-Path $root 'examples\sokoban\start.mr'), [Text.Encoding]::UTF8)
    $sokobanDriver = @'
real_event = dealevent
def dealevent(code, key, extra)
  if code == 0 && key == 18 then
    real_event(0, 15, 0)
    real_event(0, 15, 0)
    if won && pushes == 2 then print("SOKOBAN_TEST|won") end
  else
    real_event(code, key, extra)
  end
end
'@
    Pack-Source 'sokoban-driven' ($sokoban + "`n" + $sokobanDriver)
    $log = Run-Case 'sokoban-driven' -SendKey
    if (-not $log.Contains('SOKOBAN_TEST|won')) { throw "Sokoban input failed: $log" }
    $sokobanChecks = @'
def expect(ok, name)
  if !ok then print("SOKOBAN|FAIL|" .. name) missing() end
end
dealevent(1, 15, 0)
expect(player_x == 3 && moves == 0, "release ignored")
move(-1, 0) move(-1, 0)
expect(player_x == 2 && moves == 1, "wall blocks")
dealevent(0, 18, 0)
move(1, 0)
expect(boxes[1] == 45 && pushes == 1 && !won, "push")
move(1, 0)
expect(boxes[1] == 46 && won, "first level")
dealevent(0, 20, 0)
expect(level == 2 && !won, "next level")
move(0, -1) move(1, 0) move(1, 0) move(-1, 0)
move(0, 1) move(-1, 0) move(0, 1) move(1, 0) move(1, 0)
expect(won && pushes == 4, "second level")
dealevent(0, 20, 0)
expect(level == 3 && !won, "third level")
move(0, -1) move(1, 0) move(1, 0) move(-1, 0)
move(0, 1) move(-1, 0) move(0, 1) move(1, 0) move(1, 0)
move(-1, 0) move(0, 1) move(-1, 0) move(0, 1) move(1, 0) move(1, 0)
expect(won && pushes == 6, "third level complete")
dealevent(0, 20, 0)
expect(level == 3 && won, "final level stays complete")
dealevent(0, 18, 0)
expect(level == 3 && !won && moves == 0, "restart")
print("SOKOBAN|logic|ok")
'@
    Pack-Source 'sokoban-logic' ($sokoban + "`n" + $sokobanChecks)
    $log = Run-Case 'sokoban-logic'
    if (-not $log.Contains('SOKOBAN|logic|ok')) { throw "Sokoban logic failed: $log" }

    $dino = [IO.File]::ReadAllText((Join-Path $root 'examples\dino\start.mr'), [Text.Encoding]::UTF8)
    $dinoDriver = @'
real_event = dealevent
real_tick = tick
def dealevent(code, key, extra)
  if code == 0 && key == 18 then
    real_event(0, 20, 0)
  else
    real_event(code, key, extra)
  end
end
def tick()
  real_tick()
  if score == 1 then
    print("DINO_TEST|start|" .. _str(obstacle_x))
    real_event(0, 12, 0)
  elif score == 2 then
    print("DINO_TEST|jump|" .. _str(jump_height))
  end
end
'@
    Pack-Source 'dino-driven' ($dino + "`n" + $dinoDriver)
    $log = Run-Case 'dino-driven' -SendKey
    foreach ($marker in @('DINO_TEST|start|226', 'DINO_TEST|jump|12')) {
        if (-not $log.Contains($marker)) { throw "Missing $marker in Unicorn output: $log" }
    }
    $dinoChecks = @'
def expect(ok, name)
  if !ok then print("DINO|FAIL|" .. name) missing() end
end
expect(state == 0 && score == 0, "ready")
dealevent(1, 20, 0)
expect(state == 0, "release ignored")
dealevent(0, 20, 0)
tick()
expect(state == 1 && score == 1 && obstacle_x == 226, "start")
dealevent(0, 12, 0)
tick()
expect(jump_height == 12 && jump_velocity == 10, "jump")
dealevent(0, 12, 0)
expect(jump_velocity == 10, "no double jump")
dealevent(0, 17, 0)
tick()
expect(state == 3 && score == 2, "pause")
dealevent(0, 17, 0)
expect(state == 1, "resume")
while jump_height > 0 do tick() end
expect(jump_velocity == 0, "landing")
score = 79
obstacle_x = 200
tick()
expect(speed == 5 && score == 80, "speed increases")
obstacle_x = 40
tick()
expect(state == 2 && best == 81, "collision")
dealevent(0, 20, 0)
expect(state == 1 && score == 0 && best == 81, "restart retains best")
print("DINO|logic|ok")
'@
    Pack-Source 'dino-logic' ($dino + "`n" + $dinoChecks)
    $log = Run-Case 'dino-logic'
    if (-not $log.Contains('DINO|logic|ok')) { throw "Dino logic failed: $log" }
    Write-Host 'PASS: Unicorn Sokoban levels and Dino input, timer and game logic.'

    $calculator = [IO.File]::ReadAllText((Join-Path $root 'examples\calculator\start.mr'), [Text.Encoding]::UTF8)
    $calculatorChecks = @'
def expect(ok, name)
  if !ok then print("CALC|FAIL|" .. name) missing() end
end
dealevent(1, 20, 0)
expect(value == 0, "release ignored")
dealevent(0, 20, 0)
dealevent(0, 15, 0)
dealevent(0, 20, 0)
expect(value == 78, "grid selection")
press("+") press("2") press("=")
expect(value == 80 && pending == "", "addition")
press("-") press("9") press("0") press("=")
expect(value == -10, "subtraction")
press("/") press("3") press("=")
expect(value == -3, "division rounds toward zero")
press("C") press("9") press("9") press("9") press("*") press("9") press("9") press("9") press("=")
expect(value == 998001, "multiplication")
press("*") press("2") press("=")
expect(error_msg == "OUT OF RANGE", "multiplication overflow")
press("7") press("/") press("0") press("=")
expect(error_msg == "DIV BY ZERO", "division by zero")
dealevent(0, 18, 0)
expect(value == 0 && error_msg == "" && pending == "", "clear")
press("9") press("9") press("9") press("9") press("9") press("9") press("9")
expect(error_msg == "OUT OF RANGE", "input overflow")
press("9") press("9") press("9") press("9") press("9") press("9") press("+") press("1") press("=")
expect(error_msg == "OUT OF RANGE", "addition overflow")
press("1") press("+") press("2") press("*") press("3") press("=")
expect(value == 9, "left to right")
print("CALC|logic|ok")
'@
    Pack-Source 'calculator-logic' ($calculator + "`n" + $calculatorChecks)
    $log = Run-Case 'calculator-logic'
    if (-not $log.Contains('CALC|logic|ok')) { throw "Calculator logic failed: $log" }
    $calculatorDriver = @'
real_event = dealevent
def dealevent(code, key, extra)
  if code == 0 && key == 18 then
    real_event(0, 20, 0)
    if value == 7 then print("CALC|input|ok") end
  else
    real_event(code, key, extra)
  end
end
'@
    Pack-Source 'calculator-driven' ($calculator + "`n" + $calculatorDriver)
    $log = Run-Case 'calculator-driven' -SendKey
    if (-not $log.Contains('CALC|input|ok')) { throw "Calculator input failed: $log" }

    $stopwatch = [IO.File]::ReadAllText((Join-Path $root 'examples\stopwatch\start.mr'), [Text.Encoding]::UTF8)
    $stopwatchChecks = @'
mock_time = 1000
def now_ms() return mock_time end
def expect(ok, name)
  if !ok then print("STOPWATCH|FAIL|" .. name) missing() end
end
dealevent(1, 20, 0)
expect(!running && elapsed == 0, "release ignored")
dealevent(0, 20, 0)
mock_time = 1123
tick()
expect(running && elapsed == 123, "elapsed uses clock")
mock_time = 1200
dealevent(0, 17, 0)
expect(!running && elapsed == 200, "pause includes partial tick")
mock_time = 5000
tick()
expect(elapsed == 200, "paused time excluded")
dealevent(0, 20, 0)
mock_time = 5099
tick()
expect(elapsed == 299, "resume")
dealevent(0, 18, 0)
expect(!running && elapsed == 0, "reset while running")
mock_time = 2147483640
dealevent(0, 20, 0)
mock_time = -2147483640
tick()
expect(elapsed == 16, "signed uptime wrap")
elapsed = 5999980
mock_time = -2147483620
tick()
expect(!running && elapsed == 5999990, "maximum")
dealevent(0, 18, 0)
expect(two_digits(9) == "09" && two_digits(10) == "10", "time formatting")
mock_time = 1000
dealevent(0, 20, 0)
mock_time = 999
tick()
expect(!running && clock_error, "clock error")
dealevent(0, 18, 0)
expect(!clock_error && elapsed == 0, "clear clock error")
print("STOPWATCH|logic|ok")
'@
    Pack-Source 'stopwatch-logic' ($stopwatch + "`n" + $stopwatchChecks)
    $log = Run-Case 'stopwatch-logic'
    if (-not $log.Contains('STOPWATCH|logic|ok')) { throw "Stopwatch logic failed: $log" }
    $stopwatchDriver = @'
real_event = dealevent
real_tick = tick
def dealevent(code, key, extra)
  if code == 0 && key == 18 then
    real_event(0, 20, 0)
  else
    real_event(code, key, extra)
  end
end
def tick()
  real_tick()
  if elapsed >= 100 && running then
    real_event(0, 20, 0)
    if !running then print("STOPWATCH|timer|ok") end
  end
end
'@
    Pack-Source 'stopwatch-driven' ($stopwatch + "`n" + $stopwatchDriver)
    $log = Run-Case 'stopwatch-driven' -SendKey
    if (-not $log.Contains('STOPWATCH|timer|ok')) { throw "Stopwatch timer failed: $log" }
    Write-Host 'PASS: Calculator input and arithmetic; Stopwatch clock, controls and timer.'
} finally {
    Remove-Item -LiteralPath $directory -Recurse -Force
}
