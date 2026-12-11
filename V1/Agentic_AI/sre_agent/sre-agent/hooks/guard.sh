#!/bin/sh
# Guard hook for the SRE agent (PreToolUse). Reads the tool call as JSON on stdin.
# Exit 0 = allow. Exit 2 = block (the message on stderr goes back to Claude).
# Any error, missing jq or unreadable input blocks the call (fail closed).
# This is a last check, not a security boundary. See README "What the hook cannot stop".

deny() { echo "SRE guard blocked this: $1" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || deny "jq is not installed"
input=$(cat)
[ -n "$input" ] || deny "empty input"
tool=$(printf '%s' "$input" | jq -er '.tool_name') || deny "cannot read tool_name"

# --- Shell commands: a short denylist (easy to get around, see README) ---
if [ "$tool" = "Bash" ]; then
  cmd=$(printf '%s' "$input" | jq -er '.tool_input.command') || deny "cannot read the command"
  printf '%s' "$cmd" | grep -Eiq 'terraform[[:space:]]+(apply|destroy)' && deny "terraform apply/destroy"
  printf '%s' "$cmd" | grep -Eiq '(^|[^[:alnum:]_.-])aws[[:space:]]' && deny "aws CLI"
  printf '%s' "$cmd" | grep -Eiq 'gh[[:space:]]+(pr[[:space:]]+merge|workflow|run)([[:space:]]|$)' && deny "gh merge/workflow/run"
  printf '%s' "$cmd" | grep -Eiq 'gh[[:space:]]+api[[:space:]].*(-X|--method|-f|-F|--field|--raw-field|--input)' && deny "gh api write"
  exit 0
fi

# --- GitHub tools of this plugin: allowlist only ---
prefix="mcp__plugin_sre-agent_github__"
case "$tool" in
  "$prefix"*) name="${tool#"$prefix"}" ;;
  *) exit 0 ;;   # not ours; the hook matcher should not send these
esac

case "$name" in
  get_file_contents|get_repository_tree|list_branches|list_commits|get_commit|search_code) exit 0 ;;
  pull_request_read|list_pull_requests|search_pull_requests) exit 0 ;;
  actions_list|actions_get|get_job_logs) exit 0 ;;
  create_pull_request) exit 0 ;;
  create_branch|create_or_update_file|push_files) ;;   # checked below
  *) deny "tool $name is not on the allowlist" ;;
esac

# --- Writes: branch must be sre-agent/*, every path must be inside terraform/ ---
branch=$(printf '%s' "$input" | jq -er '.tool_input.branch') || deny "no branch given"
case "$branch" in
  sre-agent/?*) ;;
  *) deny "branch '$branch' is not sre-agent/*" ;;
esac

[ "$name" = "create_branch" ] && exit 0

# No symlink writes; every path starts with terraform/, has no .. or . segment, no % or control characters.
printf '%s' "$input" | jq -e '
  (.tool_input.allow_symlink_write // false) != true
  and ((.tool_input.files // []) | type == "array")
  and ((.tool_input.files // []) | all(.[]; (.path | type) == "string"))
  and ([(.tool_input.path // empty), ((.tool_input.files // [])[].path)] as $p
       | ($p | length) > 0
       and ($p | all(.[]; type == "string"
            and test("^terraform/[^\\x00-\\x1f%\\\\]+$")
            and (test("(^|/)\\.\\.?(/|$)") | not))))
' >/dev/null 2>&1 || deny "path outside terraform/ or unreadable path"

exit 0
