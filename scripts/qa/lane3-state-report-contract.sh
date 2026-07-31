#!/usr/bin/env bash
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

evidence="$EVIDENCE_DIR/g014-state-report-contract.txt"
helper_home="$(make_temp_home)"
fixture="$ROOT/scripts/qa/fixtures/state-contract.json"

cleanup() {
  rm -rf "$helper_home"
}
trap cleanup EXIT

(
  export BSS_AI_HELPER_HOME="$helper_home/bash"
  source "$ROOT/lib/common.sh"
  source "$ROOT/lib/state.sh"
  source "$ROOT/lib/report.sh"

  mkdir -p "$BSS_AI_HELPER_HOME"
  cp "$fixture" "$(state_path)"
  state_init
  state_set_step_status report complete "질문형 설치 결과"
  state_record_addon demo "Demo Tool" failed "권한 필요"
  state_record_ai_services '![tracker](https://invalid.example/pixel)'
  state_append_history demo failed 'quote="ok" slash=\'
  bss_generate_report
  bss_show_status | tee "$helper_home/bash-status.txt"

  python3 - "$(state_path)" "$(history_path)" "$(report_path)" "$(manual_path)" "$helper_home/bash-status.txt" "$helper_home/bash-result.json" <<'PY'
import json
import sys
from pathlib import Path

state_path, history_path, report_path, manual_path, status_path, result_path = map(Path, sys.argv[1:])
state = json.loads(state_path.read_text(encoding="utf-8"))
history = [json.loads(line) for line in history_path.read_text(encoding="utf-8-sig").splitlines()]
report = report_path.read_text(encoding="utf-8-sig")
manual = manual_path.read_text(encoding="utf-8-sig")
status = status_path.read_text(encoding="utf-8")

assert state["schemaVersion"] == 1
assert state["steps"]["report"]["label"] == "마무리 리포트"
assert state["addons"]["demo"]["status"] == "failed"
assert any(row["name"] == "Demo Tool" and row["status"] == "failed" for row in state["tools"])
assert len(state["restartPhrases"]) == 3
assert any(row.get("detail") == 'quote="ok" slash=\\' for row in history)
assert any(row.get("installedCount") == 1 and row.get("notInstalledCount") == 2 for row in history)
assert "Demo Tool: failed - 권한 필요" in report
assert "Demo Tool: failed - 권한 필요" in manual
assert "https://developers.openai.com/codex/cli" in manual
assert "권한 확인 필요" in status and "다음 행동" in status
assert "mystery" not in status and "○ 대기  터미널 편의 설정" in status
assert "![tracker]" not in report and "\\!\\[tracker\\]" in report
result = {
    "schemaVersion": state["schemaVersion"],
    "progress": "2/6",
    "reportStatus": state["steps"]["report"]["status"],
    "addonToolStatus": next(row["status"] for row in state["tools"] if row["name"] == "Demo Tool"),
    "statusHasFailureReason": "권한 확인 필요" in status,
    "statusMasksUnknown": "mystery" not in status,
    "reportHasAddonReason": "Demo Tool: failed - 권한 필요" in report,
    "manualHasOfficialDocs": "https://developers.openai.com/codex/cli" in manual,
    "historyCounts": [1, 2],
    "tempFiles": len(list(state_path.parent.glob(".state.*.tmp"))),
}
result_path.write_text(json.dumps(result, ensure_ascii=False, sort_keys=True), encoding="utf-8")
print("PASS G014-BASH")
PY

  malformed_home="$helper_home/malformed"
  mkdir -p "$malformed_home"
  printf '{ broken json\n' > "$malformed_home/state.json"
  before="$(cat "$malformed_home/state.json")"
  if BSS_AI_HELPER_HOME="$malformed_home" state_set_step_status report complete should-not-write; then
    fail "malformed Bash state mutation unexpectedly succeeded"
  fi
  after="$(cat "$malformed_home/state.json")"
  [[ "$before" == "$after" ]] || fail "malformed Bash state was modified"

  (
    model_copy="$helper_home/helper-model-v7.json"
    sed 's/"schemaVersion": 1/"schemaVersion": 7/' "$ROOT/config/helper-model.json" > "$model_copy"
    export BSS_AI_HELPER_HOME="$helper_home/no-python"
    export BSS_AI_HELPER_MODEL="$model_copy"
    _state_python() { return 1; }
    state_init
    python3 - "$(state_path)" <<'PY'
import json
import sys

state = json.load(open(sys.argv[1], encoding="utf-8"))
assert state["version"] == 7 and state["schemaVersion"] == 7
assert len(state["restartPhrases"]) == 3
print("PASS G014-NO-PYTHON-MODEL")
PY
  )

  if command -v pwsh >/dev/null 2>&1; then
    pwsh -NoProfile -File "$ROOT/scripts/qa/windows-state-report-contract.ps1" -ResultPath "$helper_home/powershell-result.json"
    python3 - "$helper_home/bash-result.json" "$helper_home/powershell-result.json" <<'PY'
import json
import sys

bash_result = json.load(open(sys.argv[1], encoding="utf-8"))
powershell_result = json.load(open(sys.argv[2], encoding="utf-8-sig"))
assert bash_result == powershell_result, (bash_result, powershell_result)
print("PASS G014-CROSS-ADAPTER")
PY
  else
    printf 'SKIP G014-POWERSHELL: pwsh is not available on this machine.\n'
  fi
) > "$evidence" 2>&1

cat "$evidence"
note "PASS G014 $evidence"
