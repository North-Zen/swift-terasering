#!/bin/sh
# PreToolUse hook for the Bash tool. Blocks commands that break this repository's hard rules.
# Claude Code passes the tool call as JSON on stdin. Exit code 2 blocks the call and shows stderr to the model.
# Plain sh and grep only, so it works without jq or python. It matches on the raw JSON text, so a command that
# merely mentions a blocked pattern (for example in an echo) is blocked too. That is intended: say it differently.
set -u
INPUT=$(cat)

block() {
  echo "Blocked by .claude/hooks/guard-bash.sh: $1" >&2
  echo "If this is really needed, ask the repository owner and let them run it." >&2
  exit 2
}

has() { printf '%s' "$INPUT" | grep -Eq -- "$1"; }

# Never force push, in any spelling (--force, --force-with-lease, -f, a leading plus on a refspec).
has 'git[^|;&]*[[:space:]]push[^|;&]*([[:space:]]--force([[:space:]=\\"]|$)|[[:space:]]--force-with-lease|[[:space:]]-[a-zA-Z]*f[a-zA-Z]*([[:space:]\\"]|$)|[[:space:]]\+[A-Za-z0-9_./-])' \
  && block "force push is not allowed (never force push)."

# Never override the git identity configured on the machine.
has 'git[^|;&]*[[:space:]]-c[[:space:]]+user\.(name|email)' && block "do not pass -c user.name or -c user.email."
has '(^|[^A-Za-z0-9_-])--author([[:space:]=]|\\")' && block "do not pass --author."
has 'GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL|DATE)=' && block "do not set GIT_AUTHOR_* or GIT_COMMITTER_*."
has 'git[^|;&]*[[:space:]]config[^|;&]*user\.(name|email)[[:space:]]+[^[:space:]-]' \
  && block "do not change the git identity."

# Destructive deletes of broad or critical targets.
has 'rm[[:space:]]+(-[a-zA-Z]*[rR][a-zA-Z]*[fF]|-[a-zA-Z]*[fF][a-zA-Z]*[rR]|--recursive[[:space:]]+--force)[[:space:]]+(/|~|\$HOME|\.|\.\.|\*|\.git|\./\*|/\*)([[:space:]\\"]|$)' \
  && block "rm -rf on a broad or critical path."

exit 0
