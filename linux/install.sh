#!/usr/bin/env bash
#
# bss-ai-boilerplate — install the BSS Linux development environment.
# From a fresh box → build tools, CLI, runtimes, shell, Docker, AI agents
# (gajae-code + codex + lazycodex + Hermes).
#
# Usage:
#   ./install.sh [options]
#   BSS_BOILERPLATE_REPO=<repo-url> ./install.sh
#
# Options:
#   --dry-run        Show what would happen, change nothing.
#   --yes, -y        Non-interactive: accept defaults, never prompt.
#   --only  a,b,c    Run only these steps.
#   --skip  a,b,c    Run all steps except these.
#   --no-agents      Shortcut for --skip agents.
#   --status         Show saved BSS AI Helper progress and exit.
#   --reset-state    Ask before deleting saved resume state.
#   --classic        Run the classic step installer.
#   --wizard         Reserved for the question wizard lanes.
#   --list           List step ids and exit.
#   --version, -V    Print the kit version and exit.
#   --help, -h       Show this help.
#
# Steps (in order): prereqs packages runtimes shell docker git agents
#
# Supported package managers: apt · dnf/yum · pacman · zypper (glibc distros).
# Alpine/musl (apk) is not supported (upstream node/ast-grep/bun lack musl builds).
#
set -euo pipefail

REPO_URL="${BSS_BOILERPLATE_REPO:-${STARTER_KIT_REPO:-https://github.com/socialsolidaritybank/bss-ai-helper.git}}"
REPO_BRANCH="${BSS_BOILERPLATE_BRANCH:-${STARTER_KIT_BRANCH:-main}}"
CLONE_DIR="${BSS_BOILERPLATE_DIR:-${STARTER_KIT_DIR:-$HOME/bss-ai-helper}}"

# ---------------------------------------------------------------------------
# Resolve the repo root (the linux/ dir), or bootstrap by cloning (curl | bash).
# ---------------------------------------------------------------------------
resolve_root() {
  local src="${BASH_SOURCE[0]:-}"
  if [[ -n "$src" ]]; then
    local dir; dir="$(cd "$(dirname "$src")" 2>/dev/null && pwd || true)"
    if [[ -n "$dir" && -f "$dir/scripts/lib.sh" ]]; then
      echo "$dir"; return 0
    fi
  fi
  # Running piped from curl: clone (or update) and hand off to linux/install.sh.
  echo "==> Bootstrapping bss-ai-boilerplate into $CLONE_DIR" >&2
  if ! command -v git >/dev/null 2>&1; then
    echo "==> git not found. Install git first (e.g. sudo apt-get install -y git), then re-run." >&2
    exit 1
  fi
  if [[ -d "$CLONE_DIR/.git" ]]; then
    git -C "$CLONE_DIR" pull --ff-only origin "$REPO_BRANCH" >&2 || true
  else
    git clone --branch "$REPO_BRANCH" --depth 1 "$REPO_URL" "$CLONE_DIR" >&2
  fi
  echo "$CLONE_DIR/linux"
}

ROOT="$(resolve_root)"
# Resolve this script's own absolute path (empty when piped from curl).
SELF=""
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
  SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)/$(basename "${BASH_SOURCE[0]}")"
fi
# If we bootstrapped (cloned), hand off to the cloned copy with the original args.
if [[ "$SELF" != "$ROOT/install.sh" && -f "$ROOT/install.sh" ]]; then
  # When bootstrapped via `curl … | bash`, our stdin is the (now-exhausted) curl
  # pipe. Handed off as-is, the cloned copy would see a non-interactive stdin
  # (`-t 0` false) and skip the question wizard, silently installing the full
  # set instead. Reattach the real terminal so the wizard can prompt. A genuine
  # non-interactive run (CI: no usable /dev/tty, or --yes/--classic) still falls
  # through to direct mode because the wizard gate also checks those.
  # Probe /dev/tty for real openability in a subshell first: the device node can
  # exist yet be unopenable (no controlling terminal), and redirecting from it
  # then would abort the whole install.
  if (exec < /dev/tty) 2>/dev/null; then
    exec bash "$ROOT/install.sh" "$@" < /dev/tty
  fi
  exec bash "$ROOT/install.sh" "$@"
fi

# shellcheck source=scripts/lib.sh
source "$ROOT/scripts/lib.sh"
source "$ROOT/../lib/wizard.sh"

KIT_VERSION="$(cat "$ROOT/../VERSION" 2>/dev/null || echo dev)"

# ---------------------------------------------------------------------------
# Step registry
# ---------------------------------------------------------------------------
STEP_IDS=(prereqs packages runtimes shell docker git agents)

# step_file <id> -> the scripts/NN-*.sh filename for that step
step_file() {
  case "$1" in
    prereqs)  echo 01-prereqs.sh ;;
    packages) echo 02-packages.sh ;;
    runtimes) echo 03-runtimes.sh ;;
    shell)    echo 04-shell.sh ;;
    docker)   echo 05-docker.sh ;;
    git)      echo 06-git.sh ;;
    agents)   echo 07-agents.sh ;;
    *) return 1 ;;
  esac
}

# usage — print the leading comment block (skip the shebang, stop at the first
# non-comment line) so --help never leaks code that follows the header.
usage() { awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$ROOT/install.sh"; }

# ---------------------------------------------------------------------------
# Arg parsing
# ---------------------------------------------------------------------------
ONLY=""; SKIP=""; STATUS=0; RESET_STATE=0; WIZARD=0; CLASSIC=0; DIRECT_MODE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)   export DRY_RUN=1 ;;
    -y|--yes)    export ASSUME_YES=1; DIRECT_MODE=1 ;;
    --status)    STATUS=1 ;;
    --reset-state) RESET_STATE=1 ;;
    --classic)   CLASSIC=1; DIRECT_MODE=1 ;;
    --wizard)    WIZARD=1 ;;
    --only)      ONLY="${2:-}"; shift; DIRECT_MODE=1 ;;
    --only=*)    ONLY="${1#*=}"; DIRECT_MODE=1 ;;
    --skip)      SKIP="${2:-}"; shift; DIRECT_MODE=1 ;;
    --skip=*)    SKIP="${1#*=}"; DIRECT_MODE=1 ;;
    --no-agents) SKIP="${SKIP:+$SKIP,}agents"; DIRECT_MODE=1 ;;
    --list)      printf '%s\n' "${STEP_IDS[@]}"; exit 0 ;;
    -V|--version) echo "bss-ai-boilerplate $KIT_VERSION"; exit 0 ;;
    -h|--help)   usage; exit 0 ;;
    *) die "unknown option: $1 (try --help)" ;;
  esac
  shift
done

# Normalize --only/--skip (strip spaces so `--only "brew, shell"` works), then
# reject any unknown token up front instead of silently selecting nothing.
ONLY="${ONLY// /}"; SKIP="${SKIP// /}"
_validate_ids() {
  local list="$1" tok id found valid="${STEP_IDS[*]}"
  while [[ -n "$list" ]]; do
    tok="${list%%,*}"
    if [[ "$list" == *,* ]]; then list="${list#*,}"; else list=""; fi
    [[ -z "$tok" ]] && continue
    found=0
    for id in "${STEP_IDS[@]}"; do [[ "$id" == "$tok" ]] && found=1; done
    [[ "$found" == 1 ]] || die "unknown step id: '$tok' (valid: $valid)"
  done
}
[[ -n "$ONLY" ]] && _validate_ids "$ONLY"
[[ -n "$SKIP" ]] && _validate_ids "$SKIP"

if [[ "$STATUS" == "1" ]]; then
  bss_show_status
  exit 0
fi
if [[ "$RESET_STATE" == "1" ]]; then
  bss_reset_state
  exit 0
fi
if [[ "$WIZARD" == "1" || ( "$CLASSIC" != "1" && "$DIRECT_MODE" != "1" && -t 0 ) ]]; then
  if run_wizard linux; then
    exit 0
  else
    wizard_code=$?
    [[ "$wizard_code" == 2 ]] || exit "$wizard_code"
  fi
fi

# Build the active step list honouring --only / --skip
selected() {
  local id keep
  for id in "${STEP_IDS[@]}"; do
    if [[ -n "$ONLY" ]]; then
      [[ ",$ONLY," == *",$id,"* ]] && echo "$id"
    else
      keep=1
      [[ -n "$SKIP" && ",$SKIP," == *",$id,"* ]] && keep=0
      [[ "$keep" == 1 ]] && echo "$id"
    fi
  done
}

# ---------------------------------------------------------------------------
# Pre-flight
# ---------------------------------------------------------------------------
is_linux || die "This kit targets Linux only (macOS users: use the repo root install.sh)."
[[ "$DRY_RUN" == "1" ]] && warn "DRY-RUN: no changes will be made."

printf '%s\n' "$_C_BOLD== bss-ai-boilerplate v$KIT_VERSION ==$_C_RESET"
info "steps: $(selected | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# Execute
# ---------------------------------------------------------------------------
for id in $(selected); do
  file="$ROOT/scripts/$(step_file "$id")"
  fn="step_$id"
  [[ -f "$file" ]] || die "missing step file: $file"
  # shellcheck disable=SC1090
  source "$file"
  "$fn"
done

step "Done."
if [[ "$DRY_RUN" == "1" ]]; then
  info "That was a dry run — re-run without --dry-run to apply."
else
  step "Next steps"
  info "1) Open a NEW terminal (or: source ~/.zshrc) so PATH + prompt load."
  if command -v gh >/dev/null 2>&1 && ! gh auth status >/dev/null 2>&1; then
    info "2) Sign in to GitHub:  gh auth login   (also sets your git identity)"
  fi
  if command -v docker >/dev/null 2>&1 && ! id -nG 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
    info "3) Docker: log out/in (or run 'newgrp docker') so group access applies."
  fi
  info "Set your terminal font to 'JetBrainsMono Nerd Font' for prompt icons."
fi
exit 0
