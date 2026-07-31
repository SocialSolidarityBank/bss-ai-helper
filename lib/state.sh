#!/usr/bin/env bash

_STATE_LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$_STATE_LIB_DIR/state-paths.sh"
source "$_STATE_LIB_DIR/state-status.sh"

_state_python() {
  if command -v python3 >/dev/null 2>&1; then
    printf 'python3\n'
  elif command -v python >/dev/null 2>&1; then
    printf 'python\n'
  else
    return 1
  fi
}

_state_model_version() {
  sed -n 's/^[[:space:]]*"schemaVersion":[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$(bss_model_path)" | head -n 1
}

_state_model_restart_phrases_json() {
  awk '
    /"restartPhrases"[[:space:]]*:/ { active=1; next }
    active && /^[[:space:]]*]/ { exit }
    active {
      line=$0
      sub(/^[[:space:]]*/, "", line)
      sub(/,[[:space:]]*$/, "", line)
      if (line ~ /^".*"$/) {
        values = values separator line
        separator = ","
      }
    }
    END { print "[" values "]" }
  ' "$(bss_model_path)"
}

state_validate() {
  local path="${1:-$(state_path)}" py
  [[ -f "$path" ]] || return 2
  py="$(_state_python)" || return 0
  "$py" - "$path" <<'PY' >/dev/null 2>&1
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
if not isinstance(data, dict):
    raise SystemExit(1)
PY
}

state_init() {
  local path model py version phrases
  bss_ensure_home
  path="$(state_path)"
  model="$(bss_model_path)"
  if [[ ! -f "$path" ]]; then
    py="$(_state_python)" || {
      version="$(_state_model_version)"
      phrases="$(_state_model_restart_phrases_json)"
      [[ -n "$version" && "$phrases" != "[]" ]] || return 1
      printf '{"version":%s,"schemaVersion":%s,"steps":{},"ai_services":[],"aiServices":[],"addons":{},"tools":[],"restartPhrases":%s}\n' \
        "$version" "$version" "$phrases" > "$path"
      return 0
    }
    "$py" - "$path" "$model" <<'PY'
import json
import os
import sys
import tempfile

path, model_path = sys.argv[1:]
model = json.load(open(model_path, encoding="utf-8"))
data = {
    "version": model.get("schemaVersion", 1),
    "schemaVersion": model.get("schemaVersion", 1),
    "steps": {},
    "ai_services": [],
    "aiServices": [],
    "addons": {},
    "tools": [],
    "restartPhrases": model.get("restartPhrases", []),
}
fd, tmp = tempfile.mkstemp(prefix=".state.", suffix=".tmp", dir=os.path.dirname(path) or ".")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, path)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)
PY
    return 0
  fi
  state_validate "$path" || return 1
  py="$(_state_python)" || return 0
  "$py" - "$path" "$model" <<'PY'
import json
import os
import sys
import tempfile

path, model_path = sys.argv[1:]
model = json.load(open(model_path, encoding="utf-8"))
with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)
changed = False
for key, default in [
    ("version", model.get("schemaVersion", 1)),
    ("schemaVersion", model.get("schemaVersion", 1)),
    ("steps", {}),
    ("ai_services", []),
    ("aiServices", []),
    ("addons", {}),
    ("tools", []),
    ("restartPhrases", model.get("restartPhrases", [])),
]:
    if key not in data:
        data[key] = default
        changed = True
if changed:
    fd, tmp = tempfile.mkstemp(prefix=".state.", suffix=".tmp", dir=os.path.dirname(path) or ".")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.write("\n")
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
PY
}

_state_update() {
  local action="$1" path model py
  shift
  state_init || return 1
  path="$(state_path)"
  model="$(bss_model_path)"
  py="$(_state_python)" || die "python is required to update ${path/#$HOME/~}"
  "$py" - "$path" "$model" "$action" "$@" <<'PY'
import json
import os
import sys
import tempfile
import time

path, model_path, action, args = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
model = json.load(open(model_path, encoding="utf-8"))
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    data = {}

data.setdefault("version", model.get("schemaVersion", 1))
data.setdefault("schemaVersion", model.get("schemaVersion", 1))
data.setdefault("steps", {})
data.setdefault("ai_services", [])
data.setdefault("aiServices", data.get("ai_services") or [])
data.setdefault("addons", {})
data.setdefault("tools", [])
data.setdefault("restartPhrases", model.get("restartPhrases", []))
data["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())

labels = {row["id"]: row["label"] for row in model.get("steps", [])}

def upsert_tool(name, status, kind, reason="", next_action=""):
    tools = data.setdefault("tools", [])
    for tool in tools:
        if tool.get("name") == name:
            tool.update({"status": status, "kind": kind})
            if reason:
                tool["reason"] = reason
            if next_action:
                tool["nextAction"] = next_action
            return
    row = {"name": name, "status": status, "kind": kind}
    if reason:
        row["reason"] = reason
    if next_action:
        row["nextAction"] = next_action
    tools.append(row)

if action == "step":
    step, status = args[0], args[1]
    note = args[2] if len(args) > 2 else ""
    data["steps"][step] = {
        "status": status,
        "label": labels.get(step, step),
        "note": note,
        "reason": note,
    }
elif action == "ai_services":
    services = [x for x in args if x]
    data["ai_services"] = services
    data["aiServices"] = services
    for service in services:
        if service == "Codex":
            upsert_tool("Codex CLI", "complete", "ai")
        elif service == "Claude":
            upsert_tool("Claude Code", "complete", "ai")
        else:
            upsert_tool(service, "recorded", "ai", "자동 설치 없음")
elif action == "ai_service_status":
    status = args[0]
    note = args[1] if len(args) > 1 else ""
    services = [x for x in args[2:] if x]
    for service in services:
        if service == "Codex":
            upsert_tool("Codex CLI", status, "ai", note)
        elif service == "Claude":
            upsert_tool("Claude Code", status, "ai", note)
        else:
            upsert_tool(service, status, "ai", note)
elif action == "addon":
    addon_id, title, status = args[0], args[1], args[2]
    note = args[3] if len(args) > 3 else ""
    row = data["addons"].setdefault(addon_id, {})
    row.update({"title": title, "status": status, "seen": True})
    if note:
        row["note"] = note
    upsert_tool(title, status, "addon", note)
elif action == "clear":
    data = {
        "version": model.get("schemaVersion", 1),
        "schemaVersion": model.get("schemaVersion", 1),
        "steps": {},
        "ai_services": [],
        "aiServices": [],
        "addons": {},
        "tools": [],
        "restartPhrases": model.get("restartPhrases", []),
        "updated_at": data["updated_at"],
    }
else:
    raise SystemExit(f"unknown state action: {action}")

fd, tmp = tempfile.mkstemp(prefix=".state.", suffix=".tmp", dir=os.path.dirname(path) or ".")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, path)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)
PY
}

state_get() {
  local key="$1" path
  path="$(state_path)"
  case "$key" in
    helper_home) helper_home ;;
    state_path) state_path ;;
    history_path) history_path ;;
    report_path) report_path ;;
    manual_path) manual_path ;;
    steps.*|step:*)
      local step_id="${key#steps.}"
      step_id="${step_id#step:}"
      if [[ -f "$path" ]] && command -v python3 >/dev/null 2>&1; then
        python3 - "$path" "$step_id" <<'PY'
import json
import sys

try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("pending")
    raise SystemExit(0)
step = data.get("steps", {}).get(sys.argv[2], {})
print(step.get("status", "pending") if isinstance(step, dict) else str(step or "pending"))
PY
      else
        printf 'pending\n'
      fi
      ;;
    *) return 1 ;;
  esac
}

state_set_step_status() {
  _state_update step "$1" "$2" "${3:-}"
}

state_record_ai_services() {
  _state_update ai_services "$@"
}

state_set_ai_services_status() {
  _state_update ai_service_status "$@"
}

state_record_ai_service() {
  state_record_ai_services "$@"
}

state_record_addon() {
  _state_update addon "$1" "$2" "$3" "${4:-}"
}

state_clear_resume() {
  _state_update clear
}

state_append_history() {
  local event="${1:-event}" status="${2:-ok}" detail="${3:-}" history py
  history="$(history_path)"
  mkdir -p "$(dirname "$history")"
  py="$(_state_python)" || die "python is required to update ${history/#$HOME/~}"
  "$py" - "$history" "$event" "$status" "$detail" <<'PY'
import datetime as dt
import json
import sys

path, event, status, detail = sys.argv[1:]
row = {
    "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z"),
    "event": event,
    "status": status,
    "detail": detail,
}
with open(path, "a", encoding="utf-8") as f:
    f.write(json.dumps(row, ensure_ascii=False) + "\n")
PY
}

state_read() {
  [[ -f "$(state_path)" ]] && cat "$(state_path)"
}
