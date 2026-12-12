#!/bin/sh
# Tests .claude/hooks/guard-bash.sh with sample tool calls. Exit 0 only if every case behaves as expected.
HOOK="$(cd "$(dirname "$0")/.." && pwd)/.claude/hooks/guard-bash.sh"
fail=0
run() { # expected(0|2) description command
  exp=$1; desc=$2; cmd=$3
  json=$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$(printf '%s' "$cmd" | sed 's/\\/\\\\/g; s/"/\\"/g')")
  printf '%s' "$json" | "$HOOK" >/dev/null 2>&1; got=$?
  if [ "$got" -eq "$exp" ]; then echo "ok    $desc"; else echo "FAIL  $desc (expected $exp, got $got): $cmd"; fail=1; fi
}
# Must be blocked (exit 2)
run 2 "force push long"            'git push --force origin main'
run 2 "force push with lease"      'git push --force-with-lease origin main'
run 2 "force push short"           'git push -f origin main'
run 2 "force push combined flags"  'git push -uf origin main'
run 2 "force push plus refspec"    'git push origin +main'
run 2 "force push after other cmd" 'cd /tmp && git push --force'
run 2 "identity via -c name"       'git -c user.name=x commit -m m'
run 2 "identity via -c email"      'git -c user.email=a@b commit -m m'
run 2 "author flag"                'git commit --author="A <a@b>" -m m'
run 2 "author env"                 'GIT_AUTHOR_NAME=x git commit -m m'
run 2 "committer env"              'GIT_COMMITTER_EMAIL=a@b git commit -m m'
run 2 "config user.name"           'git config user.name someone'
run 2 "rm -rf root"                'rm -rf /'
run 2 "rm -rf home"                'rm -rf ~'
run 2 "rm -rf star"                'rm -rf *'
run 2 "rm -rf dot git"             'rm -rf .git'
run 2 "rm -fr home var"            'rm -fr $HOME'
# Must be allowed (exit 0)
run 0 "plain push"                 'git push origin main'
run 0 "push with upstream"         'git push -u origin main'
run 0 "push tag"                   'git push origin 0.1.1'
run 0 "push follow-tags"           'git push --follow-tags origin main'
run 0 "push dry run"               'git push --dry-run origin main'
run 0 "read git config"            'git config user.name'
run 0 "commit"                     'git commit -m "Add feature"'
run 0 "log with author filter"     'git log --format=%an'
run 0 "rm scratch dir"             'rm -rf /private/tmp/claude-501/neg'
run 0 "rm single file"             'rm -f build.log'
run 0 "swift test"                 './scripts/test.sh'
run 0 "podman run"                 'podman run --rm -v "$PWD":/src:ro swift:6.4.3 sh /src/scripts/check-zero-arc.sh'
run 0 "grep for flag text"         'grep -n force README.md'
[ "$fail" -eq 0 ] && echo "all hook cases pass" || { echo "hook test FAILED"; exit 1; }
