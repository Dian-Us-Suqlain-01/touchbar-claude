#!/bin/sh
# Touchbar Claude hook: records what each Claude Code session is doing.
# Usage (from Claude Code hooks): claudebar-hook.sh idle|working|waiting|done|end
# Writes ~/.claude/claudebar/sessions/<session_id> as: state since workStart updated tool
# Must stay silent on stdout (UserPromptSubmit output would be added to the prompt).

state="$1"
dir="$HOME/.claude/claudebar/sessions"
mkdir -p "$dir" 2>/dev/null

input=$(cat)
field() { printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }
sid=$(field session_id)
case "$sid" in *"Could not extract"*) sid="" ;; esac
tool=$(field tool_name)
case "$tool" in *"Could not extract"*) tool="" ;; esac
tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-')
[ -z "$sid" ] && sid=default
sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-')
f="$dir/$sid"

# Remember where this session's transcript lives (the app reads model + token usage from it).
meta="$HOME/.claude/claudebar/meta"
transcript=$(field transcript_path); case "$transcript" in *"Could not extract"*) transcript="" ;; esac
cwd=$(field cwd); case "$cwd" in *"Could not extract"*) cwd="" ;; esac
if [ -n "$transcript" ] && [ "$state" != "end" ]; then
  mkdir -p "$meta" 2>/dev/null
  # Lines 3-4: the app hosting this session (so tapping the bar can bring it forward).
  # Worked out once per session: bundle id the app passed down, and our ancestor pids.
  app=""; chain=""
  if [ -f "$meta/$sid" ]; then
    app=$(sed -n 3p "$meta/$sid"); chain=$(sed -n 4p "$meta/$sid")
  fi
  if [ -z "$chain" ]; then
    app=$(printf '%s' "${__CFBundleIdentifier:-}" | tr -cd 'A-Za-z0-9._-')
    p=$PPID; i=0
    while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ $i -lt 15 ]; do
      chain="$chain $p"
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
      i=$((i + 1))
    done
    chain=${chain# }
  fi
  # Lines 5-6: project and git branch. Read here because this runs inside Terminal or Claude, which
  # already have access to the folder; the app reading it could bring up a macOS permission prompt.
  project=${cwd##*/}; branch=""
  if [ -n "$cwd" ]; then
    { read -r top; read -r common; read -r ref; } <<GIT
$(unset GIT_DIR GIT_WORK_TREE; git -C "$cwd" rev-parse --show-toplevel --git-common-dir --symbolic-full-name HEAD 2>/dev/null)
GIT
    case "$top" in /*) project=${top##*/} ;; esac
    case "$common" in /*/.git) common=${common%/.git}; project=${common##*/} ;; esac   # worktree: name the main repository
    case "$ref" in refs/heads/*) branch=${ref#refs/heads/} ;; esac                     # otherwise not on a branch
  fi
  # Line 7: the project's own slash commands and skills (names only), for the Touch Bar command list.
  # Listed here for the same reason: the app reading the project folder could bring up a permission prompt.
  pcmds=""
  for root in "$cwd" "$top"; do
    [ -n "$root" ] || continue
    for cf in "$root"/.claude/commands/*.md; do [ -f "$cf" ] && { n=${cf##*/}; pcmds="$pcmds ${n%.md}"; }; done
    for cf in "$root"/.claude/skills/*/SKILL.md; do [ -f "$cf" ] && { n=${cf%/SKILL.md}; pcmds="$pcmds ${n##*/}"; }; done
    [ "$top" = "$cwd" ] && break
  done
  # Line 8: how Claude Code was started (cli, claude-vscode, claude-desktop...), so the Touch Bar can
  # leave out terminal-only commands where there's no terminal (the VS Code panel, the Claude app).
  entry=$(printf '%s' "${CLAUDE_CODE_ENTRYPOINT:-}" | tr -cd 'A-Za-z0-9._-')
  printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' "$transcript" "$cwd" "$app" "$chain" "$project" "$branch" "${pcmds# }" "$entry" > "$meta/$sid"
fi

events="$HOME/.claude/claudebar/events"
if [ "$state" = "end" ]; then
  rm -f "$f" "$HOME/.claude/claudebar/meta/$sid" "$events/$sid" "$HOME/.claude/claudebar/colors/$sid" \
    "$HOME/.claude/claudebar/asks/$sid" "$HOME/.claude/claudebar/todos/$sid" "$HOME/.claude/claudebar/todos/$sid.json" \
    "$HOME/.claude/claudebar/git/$sid"
  exit 0
fi

now=$(date +%s)

# Moments the mascot reacts to, as "kind time" in events/<session_id>:
# a failed tool (oops), and a successful commit or test run (commit, tests).
kind=""
case "$(field hook_event_name)" in
  PostToolUseFailure)
    case "$(field is_interrupt)" in true|1) ;; *) kind=oops ;; esac   # pressing Esc is not a mistake
    ;;
  PostToolUse)
    if [ "$tool" = "Bash" ]; then
      cmd=$(field tool_input.command)
      case "$cmd" in
        *"Could not extract"*) ;;
        *"git commit"*) kind=commit ;;
        *" install "*|*" add "*) ;;                       # installing a test runner isn't running it
        *pytest*|*"npm test"*|*"npm run test"*|*"yarn test"*|*"pnpm test"*|*"bun test"*|*jest*|*vitest*|\
        *"go test"*|*"cargo test"*|*"swift test"*|*rspec*|*"make test"*|*"xcodebuild test"*|*"mix test"*) kind=tests ;;
      esac
    fi
    ;;
esac
if [ -n "$kind" ]; then
  mkdir -p "$events" 2>/dev/null
  printf '%s %s\n' "$kind" "$now" > "$events/$sid.tmp" && mv -f "$events/$sid.tmp" "$events/$sid"
fi
event=$(field hook_event_name)

# What a permission prompt would be about: the tool and a short summary of its input, saved before
# every tool runs (the prompt's own notification doesn't say), shown next to Allow / Deny.
if [ "$event" = "PreToolUse" ] && [ -n "$tool" ]; then
  case "$tool" in
    Bash) what=$(field tool_input.command) ;;
    Edit|MultiEdit|Write|Read|NotebookEdit) what=$(field tool_input.file_path); what=${what##*/} ;;
    WebFetch) what=$(field tool_input.url) ;;
    WebSearch) what=$(field tool_input.query) ;;
    *) what="" ;;
  esac
  case "$what" in *"Could not extract"*) what="" ;; esac
  what=$(printf '%s' "$what" | tr '\n\t' '  ' | cut -c1-90)
  mkdir -p "$HOME/.claude/claudebar/asks" 2>/dev/null
  printf '%s %s\n' "$tool" "$what" > "$HOME/.claude/claudebar/asks/$sid.tmp" && mv -f "$HOME/.claude/claudebar/asks/$sid.tmp" "$HOME/.claude/claudebar/asks/$sid"
fi

if [ "$event" = "PostToolUse" ]; then
  case "$tool" in
    # Claude's to-do list, for the progress bar.
    TodoWrite|TaskCreate|TaskUpdate)
      printf '%s' "$input" | python3 "$HOME/.claude/claudebar/claudebar-todos.py" >/dev/null 2>&1 || true ;;
  esac
fi

# How much the session has changed in git ("+120 -34"), after edits and when Claude finishes.
case "$event:$tool" in
  PostToolUse:Edit|PostToolUse:MultiEdit|PostToolUse:Write|PostToolUse:NotebookEdit|Stop:*)
    if [ -n "$cwd" ]; then
      stat=$(unset GIT_DIR GIT_WORK_TREE; git -C "$cwd" diff --shortstat HEAD 2>/dev/null)
      add=$(printf '%s' "$stat" | sed -n 's/.* \([0-9][0-9]*\) insertion.*/\1/p'); del=$(printf '%s' "$stat" | sed -n 's/.* \([0-9][0-9]*\) deletion.*/\1/p')
      mkdir -p "$HOME/.claude/claudebar/git" 2>/dev/null
      printf '%s %s\n' "${add:-0}" "${del:-0}" > "$HOME/.claude/claudebar/git/$sid.tmp" && mv -f "$HOME/.claude/claudebar/git/$sid.tmp" "$HOME/.claude/claudebar/git/$sid"
    fi ;;
esac

pstate=""; psince=$now; pwork=$now
if [ -f "$f" ]; then
  read -r pstate psince pwork _rest < "$f"
fi

since=$now; work=$now
case "$state" in
  working)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "working" ] && since=$psince
    ;;
  waiting|done)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "$state" ] && since=$psince
    ;;
esac

printf '%s %s %s %s %s\n' "$state" "$since" "$work" "$now" "$tool" > "$f.tmp" && mv -f "$f.tmp" "$f"
exit 0
