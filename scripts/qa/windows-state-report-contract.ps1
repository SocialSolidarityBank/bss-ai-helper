param([string]$ResultPath = '')

$ErrorActionPreference = 'Stop'

function Assert-Contract {
  param([bool]$Condition, [string]$Message)
  if (-not $Condition) { throw $Message }
}

$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$helperHome = Join-Path ([System.IO.Path]::GetTempPath()) ("bss-helper-contract-" + [Guid]::NewGuid().ToString('N'))
$malformedHome = Join-Path ([System.IO.Path]::GetTempPath()) ("bss-helper-malformed-" + [Guid]::NewGuid().ToString('N'))
$env:BSS_AI_HELPER_HOME = $helperHome

. (Join-Path $Root 'windows\scripts\lib.ps1')
. (Join-Path $Root 'windows\scripts\state.ps1')
. (Join-Path $Root 'windows\scripts\report.ps1')

New-Item -ItemType Directory -Force -Path $helperHome | Out-Null
Copy-Item (Join-Path $Root 'scripts\qa\fixtures\state-contract.json') (Get-StatePath)
Initialize-HelperState
Set-StepStatus -Step 'report' -Status 'complete' -Note '질문형 설치 결과'
Set-AddonStatus -Id 'demo' -Title 'Demo Tool' -Status 'failed' -Note '권한 필요'
Add-AiService -Services @('![tracker](https://invalid.example/pixel)')
Append-History -Event 'demo' -Status 'failed' -Detail 'quote="ok" slash=\'
New-HelperReport | Out-Null

$state = Read-HelperState
$tool = @($state['tools'] | Where-Object { $_['name'] -eq 'Demo Tool' }) | Select-Object -First 1
$status = Show-Status | Out-String
$report = Get-Content (Get-ReportPath) -Raw -Encoding UTF8
$manual = Get-Content (Get-ManualPath) -Raw -Encoding UTF8
$history = @(Get-Content (Get-HistoryPath) | ForEach-Object { $_ | ConvertFrom-Json })

Assert-Contract ($state['schemaVersion'] -eq 1) 'schemaVersion mismatch'
Assert-Contract ($state['steps']['report']['label'] -eq '마무리 리포트') 'report label mismatch'
Assert-Contract ($state['addons']['demo']['status'] -eq 'failed') 'addon state mismatch'
Assert-Contract ($tool -and $tool['status'] -eq 'failed') 'addon was not reflected in tools'
Assert-Contract ($state['restartPhrases'].Count -eq 3) 'restart phrases mismatch'
Assert-Contract ($status -match '2/6 진행됨') 'status did not use the six-step model'
Assert-Contract ($status -match '권한 확인 필요' -and $status -match '다음 행동') 'status lost failure reason or next action'
Assert-Contract ($status -notmatch 'mystery' -and $status -match '○ 대기  터미널 편의 설정') 'unknown status was not masked'
Assert-Contract ($report -match 'Demo Tool: failed - 권한 필요') 'report lost addon failure detail'
Assert-Contract ($manual -match 'Demo Tool: failed - 권한 필요') 'manual lost addon failure detail'
Assert-Contract ($manual -match 'https://developers.openai.com/codex/cli') 'manual lost official docs'
Assert-Contract ($report -notmatch '!\[tracker\]' -and $report -match '\\!\\\[tracker\\\]') 'Markdown metacharacters were not escaped'
Assert-Contract (@($history | Where-Object { $_.detail -eq 'quote="ok" slash=\' }).Count -eq 1) 'history detail mismatch'
Assert-Contract (@($history | Where-Object { $_.installedCount -eq 1 -and $_.notInstalledCount -eq 2 }).Count -eq 1) 'report history counts mismatch'
$historyBytes = [System.IO.File]::ReadAllBytes((Get-HistoryPath))
Assert-Contract (-not ($historyBytes.Length -ge 3 -and $historyBytes[0] -eq 0xEF -and $historyBytes[1] -eq 0xBB -and $historyBytes[2] -eq 0xBF)) 'history.jsonl has a UTF-8 BOM'
$allowedFiles = @('state.json', 'history.jsonl', 'latest-report.md')
$tempFiles = @(Get-ChildItem $helperHome -File -ErrorAction SilentlyContinue | Where-Object { $allowedFiles -notcontains $_.Name }).Count
Assert-Contract ($tempFiles -eq 0) 'temporary state file was left behind'

New-Item -ItemType Directory -Force -Path $malformedHome | Out-Null
$env:BSS_AI_HELPER_HOME = $malformedHome
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Get-StatePath), '{ broken json', $utf8NoBom)
$before = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Get-StatePath)))
$mutationFailed = $false
try { Set-StepStatus -Step 'report' -Status 'complete' -Note 'should not write' } catch { $mutationFailed = $true }
$reportFailed = $false
try { New-HelperReport | Out-Null } catch { $reportFailed = $true }
$malformedStatus = Show-Status | Out-String
$after = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Get-StatePath)))
Assert-Contract $mutationFailed 'malformed state mutation unexpectedly succeeded'
Assert-Contract $reportFailed 'malformed state report unexpectedly succeeded'
Assert-Contract ($before -eq $after) 'malformed state bytes changed'
Assert-Contract ($malformedStatus -match '상태 파일을 읽을 수 없습니다') 'malformed status message missing'

$env:BSS_AI_HELPER_HOME = $helperHome
$result = [ordered]@{
  schemaVersion = [int]$state['schemaVersion']
  progress = '2/6'
  reportStatus = [string]$state['steps']['report']['status']
  addonToolStatus = [string]$tool['status']
  statusHasFailureReason = [bool]($status -match '권한 확인 필요')
  statusMasksUnknown = [bool]($status -notmatch 'mystery')
  reportHasAddonReason = [bool]($report -match 'Demo Tool: failed - 권한 필요')
  manualHasOfficialDocs = [bool]($manual -match 'https://developers.openai.com/codex/cli')
  historyCounts = @(1, 2)
  tempFiles = $tempFiles
}
if ($ResultPath) {
  [System.IO.File]::WriteAllText($ResultPath, ($result | ConvertTo-Json -Compress), $utf8NoBom)
}

Write-Output 'PASS G014-POWERSHELL'

Remove-Item $helperHome -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item $malformedHome -Recurse -Force -ErrorAction SilentlyContinue
