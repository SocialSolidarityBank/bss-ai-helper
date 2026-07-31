function Get-HelperHome {
  if ($env:BSS_AI_HELPER_HOME) { return $env:BSS_AI_HELPER_HOME }
  return (Join-Path $HOME '.bss-ai-helper')
}

function Get-StatePath { Join-Path (Get-HelperHome) 'state.json' }
function Get-HistoryPath { Join-Path (Get-HelperHome) 'history.jsonl' }
function Get-ReportPath { Join-Path (Get-HelperHome) 'latest-report.md' }
function Get-ManualPath { Join-Path (Join-Path (Get-HelperHome) 'manual') 'index.html' }

function Get-HelperModelPath {
  return (Join-Path (Join-Path $PSScriptRoot '..\..') 'config\helper-model.json')
}

function Get-HelperModel {
  $path = Get-HelperModelPath
  if (-not (Test-Path $path)) { throw "helper model not found: $path" }
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  return ([System.IO.File]::ReadAllText($path, $utf8) | ConvertFrom-Json)
}

function Get-StepLabel {
  param([string]$Step)
  $model = Get-HelperModel
  $row = @($model.steps) | Where-Object { $_.id -eq $Step } | Select-Object -First 1
  if ($row) { return [string]$row.label }
  return $Step
}

function New-HelperState {
  $model = Get-HelperModel
  return @{
    version = [int]$model.schemaVersion
    schemaVersion = [int]$model.schemaVersion
    steps = @{}
    ai_services = @()
    aiServices = @()
    addons = @{}
    tools = @()
    restartPhrases = @($model.restartPhrases)
  }
}

function ConvertTo-PlainObject {
  param($Value)
  if ($null -eq $Value) { return $null }
  if ($Value -is [System.Collections.IDictionary]) {
    $hash = @{}
    foreach ($key in $Value.Keys) { $hash[$key] = ConvertTo-PlainObject -Value $Value[$key] }
    return $hash
  }
  if ($Value -is [System.Array]) {
    return @($Value | ForEach-Object { ConvertTo-PlainObject -Value $_ })
  }
  if ($Value.PSObject -and $Value.PSObject.Properties.Count -gt 0 -and -not ($Value -is [string])) {
    $hash = @{}
    foreach ($prop in $Value.PSObject.Properties) { $hash[$prop.Name] = ConvertTo-PlainObject -Value $prop.Value }
    return $hash
  }
  return $Value
}

function Read-HelperState {
  $path = Get-StatePath
  if (-not (Test-Path $path)) {
    return (New-HelperState)
  }
  try {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $parsed = [System.IO.File]::ReadAllText($path, $utf8) | ConvertFrom-Json
    $state = ConvertTo-PlainObject -Value $parsed
    $model = Get-HelperModel
    if (-not $state.ContainsKey('version')) { $state['version'] = [int]$model.schemaVersion }
    if (-not $state.ContainsKey('schemaVersion')) { $state['schemaVersion'] = [int]$model.schemaVersion }
    if (-not $state.ContainsKey('steps')) { $state['steps'] = @{} }
    if (-not $state.ContainsKey('ai_services')) { $state['ai_services'] = @() }
    if (-not $state.ContainsKey('aiServices')) { $state['aiServices'] = @($state['ai_services']) }
    if (-not $state.ContainsKey('addons')) { $state['addons'] = @{} }
    if (-not $state.ContainsKey('tools')) { $state['tools'] = @() }
    if (-not $state.ContainsKey('restartPhrases')) { $state['restartPhrases'] = @($model.restartPhrases) }
    return $state
  } catch {
    throw "malformed state.json: $path ($($_.Exception.Message))"
  }
}

function Write-HelperState {
  param([Parameter(Mandatory)]$State)
  $homeDir = Get-HelperHome
  New-Item -ItemType Directory -Path $homeDir -Force | Out-Null
  $State['updated_at'] = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  $path = Get-StatePath
  $temp = Join-Path $homeDir ([System.IO.Path]::GetRandomFileName())
  $json = $State | ConvertTo-Json -Depth 8
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  try {
    [System.IO.File]::WriteAllText($temp, $json + [Environment]::NewLine, $utf8NoBom)
    if (Test-Path $path) {
      [System.IO.File]::Replace($temp, $path, $null)
    } else {
      [System.IO.File]::Move($temp, $path)
    }
  } finally {
    if (Test-Path $temp) { Remove-Item $temp -Force }
  }
}

function Add-Utf8JsonLine {
  param([string]$Path, [string]$Line)
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  $bytes = $utf8NoBom.GetBytes($Line + [Environment]::NewLine)
  $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
  try {
    $stream.Write($bytes, 0, $bytes.Length)
  } finally {
    $stream.Dispose()
  }
}

function Initialize-HelperState {
  $path = Get-StatePath
  if (-not (Test-Path $path)) {
    Write-HelperState -State (New-HelperState)
    return
  }
  Read-HelperState | Out-Null
}

function Set-StepStatus {
  param([string]$Step, [string]$Status, [string]$Note = '')
  $state = Read-HelperState
  if (-not $state.ContainsKey('steps')) { $state['steps'] = @{} }
  $state['steps'][$Step] = @{
    status = $Status
    label = Get-StepLabel -Step $Step
    note = $Note
    reason = $Note
  }
  Write-HelperState -State $state
}

function Add-AiService {
  param([string[]]$Services)
  $state = Read-HelperState
  $state['ai_services'] = @($Services | Where-Object { $_ })
  $state['aiServices'] = @($Services | Where-Object { $_ })
  foreach ($service in $state['ai_services']) {
    if ($service -eq 'Codex') {
      Set-ToolInState -State $state -Name 'Codex CLI' -Status 'complete' -Kind 'ai'
    } elseif ($service -eq 'Claude') {
      Set-ToolInState -State $state -Name 'Claude Code' -Status 'complete' -Kind 'ai'
    } else {
      Set-ToolInState -State $state -Name $service -Status 'recorded' -Kind 'ai' -Reason '자동 설치 없음'
    }
  }
  Write-HelperState -State $state
}

function Set-ToolInState {
  param(
    [Parameter(Mandatory)]$State,
    [Parameter(Mandatory)][string]$Name,
    [Parameter(Mandatory)][string]$Status,
    [Parameter(Mandatory)][string]$Kind,
    [string]$Reason = ''
  )
  if (-not $State.ContainsKey('tools')) { $State['tools'] = @() }
  $tools = @($State['tools'])
  $found = $false
  for ($i = 0; $i -lt $tools.Count; $i++) {
    if ($tools[$i]['name'] -eq $Name) {
      $tools[$i]['status'] = $Status
      $tools[$i]['kind'] = $Kind
      if ($Reason) { $tools[$i]['reason'] = $Reason }
      $found = $true
    }
  }
  if (-not $found) {
    $row = @{ name = $Name; status = $Status; kind = $Kind }
    if ($Reason) { $row['reason'] = $Reason }
    $tools += $row
  }
  $State['tools'] = $tools
}

function Set-AiServiceStatus {
  param([string[]]$Services, [string]$Status, [string]$Reason = '')
  $state = Read-HelperState
  foreach ($service in @($Services | Where-Object { $_ })) {
    if ($service -eq 'Codex') {
      Set-ToolInState -State $state -Name 'Codex CLI' -Status $Status -Kind 'ai' -Reason $Reason
    } elseif ($service -eq 'Claude') {
      Set-ToolInState -State $state -Name 'Claude Code' -Status $Status -Kind 'ai' -Reason $Reason
    } else {
      Set-ToolInState -State $state -Name $service -Status $Status -Kind 'ai' -Reason $Reason
    }
  }
  Write-HelperState -State $state
}

function Set-AddonStatus {
  param([string]$Id, [string]$Title, [string]$Status, [string]$Note = '')
  $state = Read-HelperState
  if (-not $state.ContainsKey('addons')) { $state['addons'] = @{} }
  $state['addons'][$Id] = @{ title = $Title; status = $Status; seen = $true; note = $Note }
  Set-ToolInState -State $state -Name $Title -Status $Status -Kind 'addon' -Reason $Note
  Write-HelperState -State $state
}

function Append-History {
  param([string]$Event = 'event', [string]$Status = 'ok', [string]$Detail = '')
  New-Item -ItemType Directory -Path (Get-HelperHome) -Force | Out-Null
  $row = @{
    timestamp = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    event = $Event
    status = $Status
    detail = $Detail
  } | ConvertTo-Json -Compress
  Add-Utf8JsonLine -Path (Get-HistoryPath) -Line $row
}

function Clear-ResumeState {
  Write-HelperState -State (New-HelperState)
}

function Show-Status {
  $path = Get-StatePath
  if (-not (Test-Path $path)) { Write-Info "진행 상태가 아직 없습니다."; return }
  try {
    $state = Read-HelperState
  } catch {
    Write-Output 'BSS AI Helper 진행 상태'
    Write-Output "상태 파일을 읽을 수 없습니다: $path"
    Write-Output "원인: $($_.Exception.Message)"
    Write-Output '파일은 지우지 않았습니다. `-ResetState`를 선택하기 전까지 그대로 둡니다.'
    return
  }
  $model = Get-HelperModel
  $labels = @($model.steps | ForEach-Object { @{ key = [string]$_.id; label = [string]$_.label } })
  $icons = @{
    complete = '● 완료'
    completed = '● 완료'
    skipped = '△ 건너뜀'
    failed = '× 실패'
    in_progress = '◐ 진행 중'
    running = '◐ 진행 중'
    pending = '○ 대기'
  }
  $progressed = 0
  $failed = @()
  foreach ($item in $labels) {
    $key = $item.key
    $row = $null
    if ($state['steps']) { $row = $state['steps'][$key] }
    if ($row -and @('complete', 'completed', 'skipped') -contains $row['status']) { $progressed += 1 }
    if ($row -and $row['status'] -eq 'failed') {
      $reason = if ($row['reason']) { $row['reason'] } elseif ($row['note']) { $row['note'] } else { '원인 미기록' }
      $failed += @{ label = $item.label; reason = $reason }
    }
  }
  Write-Output 'BSS AI Helper 진행 상태'
  Write-Output "$progressed/$($labels.Count) 진행됨"
  foreach ($item in $labels) {
    $key = $item.key
    $row = $null
    if ($state['steps']) { $row = $state['steps'][$key] }
    $status = if ($row) { $row['status'] } else { 'pending' }
    $note = if ($row -and $row['note']) { $row['note'] } elseif ($row -and $row['reason']) { $row['reason'] } else { '' }
    $suffix = if ($note) { " - $note" } else { '' }
    $icon = if ($icons.ContainsKey($status)) { $icons[$status] } else { '○ 대기' }
    Write-Output "$icon  $($item.label)$suffix"
  }
  if ($failed.Count -gt 0) {
    Write-Output ''
    Write-Output '다음 행동'
    foreach ($item in $failed) { Write-Output "- $($item.label): $($item.reason)" }
  }
  Write-Output ''
  Write-Output '다시 시작 문구: BSS AI Helper 실행해줘'
}

function Show-HelperStatus {
  Show-Status
}
