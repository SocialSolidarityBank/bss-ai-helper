. (Join-Path $PSScriptRoot 'state.ps1')

function ConvertTo-ReportHtml {
  param([AllowNull()]$Value)
  return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function ConvertTo-ReportMarkdown {
  param([AllowNull()]$Value)
  return ([string]$Value -replace '([\\`*_\[\]<>!|])', '\$1')
}

function Get-ToolSummary {
  param([Parameter(Mandatory)]$Tool)
  $name = if ($Tool['name']) { [string]$Tool['name'] } else { '이름 없는 도구' }
  if ($Tool['placeholder']) { return $name }
  $status = if ($Tool['status']) { [string]$Tool['status'] } else { 'unknown' }
  $details = @()
  if ($Tool['reason']) { $details += [string]$Tool['reason'] }
  if ($Tool['nextAction']) { $details += [string]$Tool['nextAction'] }
  if ($details.Count -gt 0) { return "$name`: $status - $($details -join ' / ')" }
  return "$name`: $status"
}

function New-HelperReport {
  $home = Get-HelperHome
  $statePath = Get-StatePath
  if (-not (Test-Path $statePath)) { throw "state file not found: $statePath" }
  New-Item -ItemType Directory -Force -Path $home | Out-Null
  New-Item -ItemType Directory -Force -Path (Join-Path $home 'manual') | Out-Null
  $report = Join-Path $home 'latest-report.md'
  $manual = Join-Path $home 'manual\index.html'
  $history = Join-Path $home 'history.jsonl'
  $data = Read-HelperState
  $model = Get-HelperModel
  $phrases = if ($data['restartPhrases']) { @($data['restartPhrases']) } else { @($model.restartPhrases) }
  $aliases = @($model.commandAliases)
  $tools = @($data['tools'])
  $installed = @($tools | Where-Object { @('installed', 'complete', 'completed') -contains $_['status'] })
  $notInstalled = @($tools | Where-Object { @('installed', 'complete', 'completed') -notcontains $_['status'] })
  $installedCount = $installed.Count
  $notInstalledCount = $notInstalled.Count
  if ($installed.Count -eq 0) { $installed = @(@{ name='아직 설치 완료로 기록된 도구가 없습니다.'; placeholder=$true }) }
  if ($notInstalled.Count -eq 0) { $notInstalled = @(@{ name='설치하지 않은 도구가 없습니다.'; placeholder=$true }) }
  $now = (Get-Date).ToString('o')
  $cloneDir = ([char]126) + '/bss-ai-helper'
  $lines = @(
    '# BSS AI Helper 리포트',
    '',
    "생성 시각: $now",
    '',
    '## 처음 시작하기',
    '먼저 GitHub 레포를 clone하고, 정해진 폴더에서 Codex를 실행합니다.',
    '',
    '```powershell',
    "git clone https://github.com/socialsolidaritybank/bss-ai-helper.git $cloneDir",
    "cd $cloneDir",
    'codex',
    '```',
    '',
    'Codex가 열리면 `BSS AI Helper 실행해줘`라고 말합니다.',
    '',
    '## 설치한 도구'
  )
  $lines += $installed | ForEach-Object { "- $(ConvertTo-ReportMarkdown (Get-ToolSummary -Tool $_))" }
  $lines += @('', '## 설치하지 않은 도구')
  $lines += $notInstalled | ForEach-Object { "- $(ConvertTo-ReportMarkdown (Get-ToolSummary -Tool $_))" }
  $lines += @('', '## 다시 시작하기')
  $lines += $phrases | ForEach-Object { "- ``$_``" }
  $aliasText = @($aliases | ForEach-Object { ([char]96) + [string]$_ + ([char]96) }) -join ', '
  $lines += @('', "터미널에서는 ${aliasText}를 사용할 수 있습니다.")
  $lines | Set-Content -Encoding UTF8 $report

  $installedHtml = @($installed | ForEach-Object { '<li>' + (ConvertTo-ReportHtml (Get-ToolSummary -Tool $_)) + '</li>' }) -join [Environment]::NewLine
  $notInstalledHtml = @($notInstalled | ForEach-Object { '<li>' + (ConvertTo-ReportHtml (Get-ToolSummary -Tool $_)) + '</li>' }) -join [Environment]::NewLine
  $phrasesHtml = @($phrases | ForEach-Object { '<li><code>' + (ConvertTo-ReportHtml $_) + '</code></li>' }) -join [Environment]::NewLine
  $docsHtml = @($model.officialDocs | ForEach-Object { '<li><a href="' + (ConvertTo-ReportHtml $_.url) + '">' + (ConvertTo-ReportHtml $_.label) + '</a></li>' }) -join [Environment]::NewLine
  @"
<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>BSS AI Helper 사용 설명서</title>
<style>
body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; line-height: 1.6; max-width: 860px; margin: 0 auto; padding: 32px 20px 72px; color: #17202a; background: #fafafa; }
h1, h2 { line-height: 1.25; }
code { background: #eef1f5; padding: 2px 5px; border-radius: 4px; }
pre { background: #101820; color: #eef6ff; padding: 16px; overflow-x: auto; border-radius: 8px; }
section { border-top: 1px solid #d8dde6; padding-top: 20px; margin-top: 24px; }
details { border: 1px solid #d8dde6; border-radius: 8px; padding: 12px 14px; background: #fff; }
</style>
</head>
<body>
<h1>BSS AI Helper 사용 설명서</h1>
<p>처음 시작하기: 먼저 GitHub 레포를 clone하고, 정해진 폴더에서 Codex를 실행합니다.</p>
<pre><code>git clone https://github.com/socialsolidaritybank/bss-ai-helper.git $cloneDir
cd $cloneDir
codex</code></pre>
<p>Codex가 열리면 <code>BSS AI Helper 실행해줘</code>라고 말합니다. 설치 방법만 안내하고 끝내지 않고, 승인하면 직접 설치를 시도합니다.</p>
<section><h2>설치한 도구</h2><ul>$installedHtml</ul></section>
<section><h2>설치하지 않은 도구</h2><ul>$notInstalledHtml</ul></section>
<section><h2>다시 시작하기</h2><ul>$phrasesHtml</ul></section>
<section><h2>공식 문서</h2><ul>$docsHtml</ul></section>
<details><summary>고급 보기</summary><p>개발자와 CI는 <code>-Classic</code>, <code>-Status</code>, <code>-DryRun</code>, <code>-List</code>를 사용할 수 있습니다. HTML 설명서는 자동으로 열지 않습니다. 열기 전에 반드시 사용자에게 묻습니다.</p></details>
</body>
</html>
"@ | Set-Content -Encoding UTF8 $manual
  $historyRow = @{ createdAt = $now; reportPath = $report; manualPath = $manual; installedCount = $installedCount; notInstalledCount = $notInstalledCount } | ConvertTo-Json -Compress
  Add-Utf8JsonLine -Path $history -Line $historyRow
  Write-Output "latest-report.md: $report"
  Write-Output "manual/index.html: $manual"
  Write-Output "history.jsonl: $history"
}
