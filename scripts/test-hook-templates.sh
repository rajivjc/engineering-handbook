#!/usr/bin/env bash
# Regression tests for the onboarding hook templates. Usage: bash scripts/test-hook-templates.sh .
# Needs bash, git, jq. Builds a scratch repo (path with a space) under a temp dir.
H="$(cd "${1:-.}" && pwd)/onboarding"; pass=0; fail=0
ok(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); printf 'PASS  %s\n' "$1"; else fail=$((fail+1)); printf 'FAIL  %s (got %s, want %s)\n' "$1" "$2" "$3"; fi; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
R="$W/repo with space"; mkdir -p "$R"; cd "$R" || exit 1
git init -q -b main; git commit -q --allow-empty -m init
mkdir -p scripts .claude/hooks; for h in on-stop check-before-pr guard-main-branch; do cp "$H/$h.sh.template" ".claude/hooks/$h.sh"; done
export CLAUDE_PROJECT_DIR="$R" TMPDIR="$R/.tmp"; mkdir -p "$TMPDIR"
j(){ jq -n --arg c "$1" --arg s "${2:-s1}" '{session_id:$s,tool_input:{command:$c}}'; }
red(){ echo 'echo "test X failed"; exit 1' > scripts/verify.sh; }; green(){ echo 'exit 0' > scripts/verify.sh; }
# decision of a PreToolUse hook: deny / allow / block(exit2)
dec(){ local out rc; out=$(j "$2" | bash ".claude/hooks/$1.sh" 2>/dev/null); rc=$?; [ $rc = 2 ] && { echo block; return; }; [ -n "$out" ] && echo "$out" | jq -r .hookSpecificOutput.permissionDecision || echo allow; }

echo "== on-stop"
red
ok "local, not opted in, red -> skipped" "$(j x | CLAUDE_CODE_REMOTE= bash .claude/hooks/on-stop.sh >/dev/null 2>&1; echo $?)" 0
ok "local, ON_STOP_LOCAL=1, red -> 2" "$(j x | ON_STOP_LOCAL=1 bash .claude/hooks/on-stop.sh >/dev/null 2>&1; echo $?)" 2
rm -rf "$TMPDIR"/claude-on-stop
for i in 1 2 3; do ok "cloud red try $i -> 2" "$(j x A | CLAUDE_CODE_REMOTE=true bash .claude/hooks/on-stop.sh >/dev/null 2>&1; echo $?)" 2; done
out=$(j x A | CLAUDE_CODE_REMOTE=true bash .claude/hooks/on-stop.sh 2>/dev/null); rc=$?
ok "cloud red try 4 -> exit 0 (cap)" "$rc" 0
ok "cloud red try 4 -> says three tries" "$(echo "$out" | jq -r .systemMessage | grep -c 'three tries')" 1
for i in 1 2; do j x B | CLAUDE_CODE_REMOTE=true bash .claude/hooks/on-stop.sh >/dev/null 2>&1; done
ok "session C unaffected by B's 2 failures -> 2" "$(j x C | CLAUDE_CODE_REMOTE=true bash .claude/hooks/on-stop.sh >/dev/null 2>&1; echo $?)" 2
ok "stderr carries the failure" "$(j x D | CLAUDE_CODE_REMOTE=true bash .claude/hooks/on-stop.sh 2>&1 >/dev/null | grep -c 'test X failed')" 1
green; ok "cloud green -> 0" "$(j x E | CLAUDE_CODE_REMOTE=true bash .claude/hooks/on-stop.sh >/dev/null 2>&1; echo $?)" 0
red; ok "no stdin, TMPDIR unset, red -> 2" "$(env -u TMPDIR CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$R" bash .claude/hooks/on-stop.sh </dev/null >/dev/null 2>&1; echo $?)" 2; green
ok "bad project dir -> 0 with message" "$(j x | CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR=/nope bash .claude/hooks/on-stop.sh 2>/dev/null | jq -r .systemMessage | grep -c 'cannot cd')" 1
printf 'check:\n\ttrue\n' > Makefile; sed 's|^GATE=.*|GATE="make check"|' .claude/hooks/on-stop.sh > "$W/os-make.sh"
ok "GATE=\"make check\" passes" "$(j x F | CLAUDE_CODE_REMOTE=true bash "$W/os-make.sh" >/dev/null 2>&1; echo $?)" 0
sed 's|^GATE=.*|GATE="bash scripts/\\"ver\\\\ify\\".sh"|' .claude/hooks/on-stop.sh > "$W/os-q.sh"; red
for i in 1 2 3; do j x G | CLAUDE_CODE_REMOTE=true bash "$W/os-q.sh" >/dev/null 2>&1; done
ok "GATE with quotes and backslashes -> valid JSON" "$(j x G | CLAUDE_CODE_REMOTE=true bash "$W/os-q.sh" 2>/dev/null | jq -e . >/dev/null && echo valid)" valid

echo "== check-before-pr (gate red)"
red
ok "gh pr create -> deny" "$(dec check-before-pr 'gh pr create -t x')" deny
ok "gh pr new -> deny" "$(dec check-before-pr 'gh pr new -t x')" deny
ok "double space -> deny" "$(dec check-before-pr 'gh  pr  create -t x')" deny
ok "--draft=false -> deny" "$(dec check-before-pr 'gh pr create --draft=false -t x')" deny
ok "title contains -d -> deny" "$(dec check-before-pr 'gh pr create --title "fix -d flag"')" deny
ok "trailing -d -> allow" "$(dec check-before-pr 'gh pr create -t x -d')" allow
ok "--draft -> allow" "$(dec check-before-pr 'gh pr create --draft -t x')" allow
ok "after && -> deny" "$(dec check-before-pr 'git push && gh pr create -t x')" deny
ok "unrelated -> allow" "$(dec check-before-pr 'ls -la')" allow
ok "create; branch -d elsewhere -> deny" "$(dec check-before-pr 'gh pr create -t x; git branch -d old')" deny
ok "(gh pr create) subshell -> deny" "$(dec check-before-pr '(gh pr create -t x)')" deny
ok "GH_REPO=o/r gh pr create -> deny" "$(dec check-before-pr 'GH_REPO=o/r gh pr create -t x')" deny
ok "gh pr create 2>&1 -> deny" "$(dec check-before-pr 'gh pr create -t x 2>&1')" deny
ok "(gh pr create -t x) -> deny" "$(dec check-before-pr '(gh pr create)')" deny
ok "gh pr create 2>/dev/null -> deny" "$(dec check-before-pr 'gh pr create -t x 2>/dev/null')" deny
ok "create on second line -> deny" "$(dec check-before-pr $'git push\ngh pr create -t x')" deny
green; ok "gate green -> allow" "$(dec check-before-pr 'gh pr create -t x')" allow
sed 's|^GATE=.*|GATE="make check"|' .claude/hooks/check-before-pr.sh > .claude/hooks/cbp-make.sh
ok "GATE=\"make check\" green -> allow" "$(dec cbp-make 'gh pr create -t x')" allow

echo "== guard-main-branch (on main)"
ok "commit on main -> deny" "$(dec guard-main-branch 'git commit -m x')" deny
ok "git -C . commit on main -> deny" "$(dec guard-main-branch 'git -C . commit -m x')" deny
ok "--no-verify -> deny" "$(dec guard-main-branch 'git push --no-verify')" deny
ok "git -C quoted path commit on main -> deny" "$(dec guard-main-branch 'git -C "/some/path" commit -m x')" deny
ok "git --no-pager commit on main -> deny" "$(dec guard-main-branch 'git --no-pager commit -m x')" deny
ok "bare git push on main -> deny" "$(dec guard-main-branch 'git push')" deny
ok "push origin HEAD on main -> deny" "$(dec guard-main-branch 'git push origin HEAD')" deny
ok "push -u origin HEAD on main -> deny" "$(dec guard-main-branch 'git push -u origin HEAD')" deny
ok "push origin 2>&1 on main -> deny" "$(dec guard-main-branch 'git push origin 2>&1')" deny
ok "(git commit) subshell on main -> deny" "$(dec guard-main-branch '(git commit -m x)')" deny
ok "env FOO=1 git commit on main -> deny" "$(dec guard-main-branch 'env FOO=1 git commit -m x')" deny
ok "VAR=x git commit on main -> deny" "$(dec guard-main-branch 'GIT_AUTHOR_NAME=x git commit -m x')" deny
ok "push origin 2>/dev/null on main -> deny" "$(dec guard-main-branch 'git push origin 2>/dev/null')" deny
ok "push origin > log on main -> deny" "$(dec guard-main-branch 'git push origin > /tmp/log')" deny
ok "push origin >log 2>&1 on main -> deny" "$(dec guard-main-branch 'git push origin >/tmp/log 2>&1')" deny
ok "push origin &>/tmp/log on main -> deny" "$(dec guard-main-branch 'git push origin &>/tmp/log')" deny
ok "push origin &> /tmp/log on main -> deny" "$(dec guard-main-branch 'git push origin &> /tmp/log')" deny
ok "push origin &>> /tmp/log on main -> deny" "$(dec guard-main-branch 'git push origin &>> /tmp/log')" deny
ok "(git push) on main -> deny" "$(dec guard-main-branch '(git push)')" deny
ok "(cd sub && git push) on main -> deny" "$(dec guard-main-branch '(cd sub && git push)')" deny
ok "here-string then push on main -> deny" "$(dec guard-main-branch $'grep a <<< "main"\ngit push')" deny
ok "checkout a file, commit on main -> deny" "$(dec guard-main-branch 'git checkout f.txt && git commit -am x')" deny
ok "checkout -b then commit, from main -> allow" "$(dec guard-main-branch 'git checkout -b feat/z && git commit -m x')" allow
git checkout -q -b feat/x
echo "== guard-main-branch (on feat/x)"
ok "commit -n -> deny" "$(dec guard-main-branch 'git commit -n -m x')" deny
ok "commit -anm -> deny" "$(dec guard-main-branch 'git commit -anm x')" deny
ok "push origin main -> deny" "$(dec guard-main-branch 'git push origin main')" deny
ok "push origin HEAD:main -> deny" "$(dec guard-main-branch 'git push origin HEAD:main')" deny
ok "checkout main && commit -> deny" "$(dec guard-main-branch 'git checkout main && git commit -am x')" deny
ok "plain commit on branch -> allow" "$(dec guard-main-branch 'git commit -m "fix main menu"')" allow
ok "commit --amend -> allow" "$(dec guard-main-branch 'git commit --amend -m x')" allow
ok "push origin feat/main-fix -> allow" "$(dec guard-main-branch 'git push origin feat/main-fix')" allow
ok "push -u origin feat/x -> allow" "$(dec guard-main-branch 'git push -u origin feat/x')" allow
ok "git commit-tree -> allow" "$(dec guard-main-branch 'git commit-tree abc -m x')" allow
ok "unrelated -> allow" "$(dec guard-main-branch 'npm test')" allow
ok "push HEAD:refs/heads/main -> deny" "$(dec guard-main-branch 'git push origin HEAD:refs/heads/main')" deny
ok "push feat/x:refs/heads/main -> deny" "$(dec guard-main-branch 'git push origin feat/x:refs/heads/main')" deny
ok "push +main -> deny" "$(dec guard-main-branch 'git push origin +main')" deny
ok "-c core.hooksPath commit -> deny" "$(dec guard-main-branch 'git -c core.hooksPath=/dev/null commit -m x')" deny
ok "push branch && checkout main -> allow" "$(dec guard-main-branch 'git push -u origin feat/x && git checkout main')" allow
ok "checkout main, pull, new branch, commit -> allow" "$(dec guard-main-branch 'git checkout main && git pull && git checkout -b feat/y && git commit -m x')" allow
ok "push branch # then main (comment) -> allow" "$(dec guard-main-branch 'git push origin feat/x # then main')" allow
ok "commit, newline, git log -n 5 -> allow" "$(dec guard-main-branch $'git commit -m x\ngit log -n 5')" allow
ok "switch main then push -> deny" "$(dec guard-main-branch 'git switch main && git push')" deny
ok "push -u origin HEAD on branch -> allow" "$(dec guard-main-branch 'git push -u origin HEAD 2>&1')" allow
ok "commit --no-veri (abbrev) -> deny" "$(dec guard-main-branch 'git commit --no-veri -m x')" deny
ok "push --all -> deny" "$(dec guard-main-branch 'git push --all origin')" deny
ok "push --mirror -> deny" "$(dec guard-main-branch 'git push --mirror origin')" deny
ok "push main:main -> deny" "$(dec guard-main-branch 'git push origin main:main')" deny
ok "restore file from main, commit -> allow" "$(dec guard-main-branch 'git checkout main -- src/a.ts && git commit -m x')" allow
ok "checkout main file, commit -> allow" "$(dec guard-main-branch 'git checkout main src/a.ts && git commit -m x')" allow
ok "checkout main, checkout -, commit -> allow" "$(dec guard-main-branch 'git checkout main && git checkout - && git commit -m x')" allow
ok "heredoc message mentioning push main -> allow" "$(dec guard-main-branch $'git commit -F - <<EOF\nfix it\ngit push origin main\nEOF')" allow
ok "checkout a file, commit on branch -> allow" "$(dec guard-main-branch 'git checkout f.txt && git commit -am x')" allow
ok "checkout --track origin/main, commit -> deny" "$(dec guard-main-branch 'git checkout --track origin/main && git commit -m x')" deny
ok "switch -t origin/main, commit -> deny" "$(dec guard-main-branch 'git switch -t origin/main && git commit -m x')" deny
ok "commit message containing <<EOF -> allow" "$(dec guard-main-branch $'git commit -m "see <<EOF"\ngit push origin feat/x')" allow
ok "push to branch 2>&1 | tail -> allow" "$(dec guard-main-branch 'git push -u origin feat/x 2>&1 | tail -5')" allow
ok "push branch &> log -> allow" "$(dec guard-main-branch 'git push -u origin feat/x &> /tmp/log')" allow
ok "push --tags -> allow" "$(dec guard-main-branch 'git push origin --tags')" allow

ok "checkout @{-1} (previous was main), commit -> deny" "$(dec guard-main-branch 'git checkout @{-1} && git commit -m x')" deny
ok "switch - (previous was main), commit -> deny" "$(dec guard-main-branch 'git switch - && git commit -m x')" deny
mkdir -p "$W/other"; git -C "$W/other" init -q -b main; git -C "$W/other" commit -q --allow-empty -m i
ok "git -C other-repo-on-main commit -> deny" "$(dec guard-main-branch "git -C $W/other commit -m x")" deny
git -C "$W/other" checkout -q -b feat/o
ok "git -C other-repo-on-branch commit -> allow" "$(dec guard-main-branch "git -C $W/other commit -m x")" allow

echo "== jq missing"
mkdir -p "$W/nojq"; for b in bash git cat sed tr; do ln -sf "$(command -v $b)" "$W/nojq/$b"; done
ok "guard without jq -> blocks loudly" "$(echo '{}' | PATH="$W/nojq" bash .claude/hooks/guard-main-branch.sh >/dev/null 2>&1; echo $?)" 2
ok "pre-PR without jq -> blocks loudly" "$(echo '{}' | PATH="$W/nojq" bash .claude/hooks/check-before-pr.sh >/dev/null 2>&1; echo $?)" 2

echo; echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
