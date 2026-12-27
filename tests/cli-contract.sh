#!/usr/bin/env bash
set -euo pipefail

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

git init -q "$TMP/repo"
cd "$TMP/repo"
git config user.email "test@example.com"
git config user.name "Test"

backlog init "smoke-proj" --defaults >/dev/null
git add .
git commit -qm "init"

# 1. Statistics schema includes scope.statuses and project path.
backlog --project . statistics --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (d.schemaVersion !== 2 || d.kind !== "statistics") throw new Error("unexpected envelope");
  if (!Array.isArray(d.scope.statuses) || d.scope.statuses.length === 0) throw new Error("missing scope.statuses");
  if (d.scope.kind !== "project" || d.scope.id !== ".") throw new Error("unexpected scope");
'

# 2. Task creation preserves leading dashes, quotes, shell chars, and Unicode.
TITLE='--leading-dash "quotes" $HOME 日本語'
backlog --project . task create --status="To Do" --ac="First check" --ac="Second check" -- "$TITLE" >/dev/null
ID="$(backlog --project . task list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (d.schemaVersion !== 2 || d.kind !== "task-list" || d.tasks.length !== 1) throw new Error("unexpected task-list");
  console.log(d.tasks[0].id);
')"
backlog --project . task view "$ID" --json | EXPECTED="$TITLE" node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (d.schemaVersion !== 2 || d.kind !== "task-view") throw new Error("unexpected task-view");
  if (d.task.title !== process.env.EXPECTED) throw new Error("title mismatch: " + d.task.title);
'

# 3. Moving to Done with unchecked acceptance criteria is rejected.
if backlog --project . task edit "$ID" --status="Done" >/dev/null 2>&1; then
  echo "FAIL: expected move to Done with unchecked AC to be rejected" >&2
  exit 1
fi

# 4. Incremental AC replacement preserves checked state.
backlog --project . task edit "$ID" --remove-ac=2 --remove-ac=1 --ac="New 1" --ac="New 2" --check-ac=1 --uncheck-ac=2 >/dev/null
backlog --project . task view "$ID" --json | node -e '
  const ac = JSON.parse(require("fs").readFileSync(0, "utf8")).task.acceptanceCriteria;
  if (ac.length !== 2 || ac[0].text !== "New 1" || !ac[0].checked || ac[1].text !== "New 2" || ac[1].checked) {
    throw new Error("unexpected AC: " + JSON.stringify(ac));
  }
'

# 5. DoD replacement + follow-up check-dod preserves checked state.
backlog --project . task edit "$ID" --dod="DoD A" --dod="DoD B" >/dev/null
backlog --project . task edit "$ID" --remove-dod=2 --remove-dod=1 --dod="DoD 1" --dod="DoD 2" >/dev/null
backlog --project . task edit "$ID" --check-dod=2 >/dev/null
backlog --project . task view "$ID" --json | node -e '
  const dod = JSON.parse(require("fs").readFileSync(0, "utf8")).task.definitionOfDone;
  if (dod.length !== 2 || dod[0].checked || !dod[1].checked) {
    throw new Error("unexpected DoD: " + JSON.stringify(dod));
  }
'

# 6. Normalized fields (including hierarchical subtask dependency 1.1 -> TASK-1.1) round-trip as Backlog.md 2.0.6 stores them.
backlog --project . task create --status="To Do" -- 'Dep target' >/dev/null
backlog --project . task create --status="To Do" --parent=TASK-1 -- 'Dep subtask' >/dev/null
DEP_ID="$(backlog --project . task list --json | node -e '
  const tasks = JSON.parse(require("fs").readFileSync(0, "utf8")).tasks;
  console.log(tasks.find(t => t.title === "Dep target").id);
')"
backlog --project . task create --status="To Do" --description="  hello world  " --dep=1 --dep=1.1 --ac="Plain criterion" --plan="  step 1  " --notes="  note 1  " --final-summary="  done 1  " -- 'Normalized task' >/dev/null
NORM_ID="$(backlog --project . task list --json | node -e '
  const tasks = JSON.parse(require("fs").readFileSync(0, "utf8")).tasks;
  console.log(tasks.find(t => t.title === "Normalized task").id);
')"
backlog --project . task view "$NORM_ID" --json | node -e '
  const t = JSON.parse(require("fs").readFileSync(0, "utf8")).task;
  if (t.description !== "hello world") throw new Error("description not trimmed: " + JSON.stringify(t.description));
  if (t.implementationPlan !== "step 1") throw new Error("plan not trimmed");
  if (t.implementationNotes !== "note 1") throw new Error("notes not trimmed");
  if (t.finalSummary !== "done 1") throw new Error("finalSummary not trimmed");
  if (t.dependencies.length !== 2 || t.dependencies[0] !== "TASK-1" || t.dependencies[1] !== "TASK-1.1") {
    throw new Error("deps not normalized: " + JSON.stringify(t.dependencies));
  }
  if (t.acceptanceCriteria.length !== 1 || t.acceptanceCriteria[0].text !== "Plain criterion" || t.acceptanceCriteria[0].checked !== false) {
    throw new Error("plain AC not formatted: " + JSON.stringify(t.acceptanceCriteria));
  }
'

# 7. Interrupted multi-command save simulation: step 1 commits comment + DoD text,
#    step 2 fails (--check-dod on invalid index), retry runs only --check-dod=1 without duplicating comment.
backlog --project . task edit "$NORM_ID" --dod="DoD retry item" --comment="Single comment" >/dev/null
if backlog --project . task edit "$NORM_ID" --check-dod=99 >/dev/null 2>&1; then
  echo "FAIL: expected invalid --check-dod index to fail" >&2
  exit 1
fi
backlog --project . task edit "$NORM_ID" --check-dod=1 >/dev/null
backlog --project . task view "$NORM_ID" --json | node -e '
  const t = JSON.parse(require("fs").readFileSync(0, "utf8")).task;
  if (t.definitionOfDone.length !== 1 || !t.definitionOfDone[0].checked) {
    throw new Error("DoD follow-up retry failed: " + JSON.stringify(t.definitionOfDone));
  }
  const comments = t.comments || [];
  if (comments.length !== 1) throw new Error("expected exactly 1 comment, got: " + comments.length);
'

# 8. Assignment takeover requires --take-over <revision> and succeeds when supplied.
backlog --project . task edit "$NORM_ID" --assignee=@alice >/dev/null
TAKEOVER_OUT="$(backlog --project . task edit "$NORM_ID" --assignee=@bob 2>&1 || true)"
TAKEOVER_REV="$(echo "$TAKEOVER_OUT" | node -e '
  const s = require("fs").readFileSync(0, "utf8");
  const m = s.match(/--take-over[= ]+([^\s,;.:)]+)/);
  console.log(m ? m[1] : "");
')"
if [ -z "$TAKEOVER_REV" ]; then
  echo "FAIL: expected --take-over revision in output: $TAKEOVER_OUT" >&2
  exit 1
fi
backlog --project . task edit "$NORM_ID" --assignee=@bob --take-over="$TAKEOVER_REV" >/dev/null
backlog --project . task view "$NORM_ID" --json | node -e '
  const t = JSON.parse(require("fs").readFileSync(0, "utf8")).task;
  if (!t.assignees || t.assignees[0] !== "@bob") throw new Error("takeover failed: " + JSON.stringify(t.assignees));
'

# 9. Archive and delete contract: unfinished deletes directly, completed requires --force.
backlog --project . task create --status="To Do" -- 'Archive me' >/dev/null
ARCH_ID="$(backlog --project . task list --json | node -e '
  console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).tasks.find(t => t.title === "Archive me").id);
')"
backlog --project . task archive "$ARCH_ID" >/dev/null
backlog --project . task delete "$ARCH_ID" >/dev/null

backlog --project . task create --status="Done" -- 'Completed delete me' >/dev/null
DONE_ID="$(backlog --project . task list --json | node -e '
  console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).tasks.find(t => t.title === "Completed delete me").id);
')"
backlog --project . task archive "$DONE_ID" >/dev/null
if backlog --project . task delete "$DONE_ID" >/dev/null 2>&1; then
  echo "FAIL: expected completed task delete without --force to fail" >&2
  exit 1
fi
backlog --project . task delete --force "$DONE_ID" >/dev/null

# 10. Linked worktree keeps its own scope path and reports missing local file for uncommitted tasks.
git worktree add -q -b wt "$TMP/wt"
cd "$TMP/wt"
backlog --project . statistics --json | WT_ROOT="$(pwd -P)" node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (d.scope.path !== process.env.WT_ROOT) throw new Error("unexpected worktree path: " + d.scope.path);
'
backlog --project . task view "$ID" --json | node -e '
  const t = JSON.parse(require("fs").readFileSync(0, "utf8")).task;
  if (t.path !== null) throw new Error("expected null path for task missing in worktree, got: " + t.path);
'

# 11. Milestone lifecycle: add, list --show-completed, rename --clear-due-date, archive, restore, delete.
cd "$TMP/repo"
backlog --project . milestone add --description="Scope" --due-date="2026-07-01" -- "Release 1.0" >/dev/null
backlog --project . milestone list --show-completed --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (d.schemaVersion !== 2 || d.kind !== "milestone-list" || d.milestones.length !== 1) throw new Error("unexpected milestone list");
  if (d.milestones[0].id !== "m-0" || d.milestones[0].dueDate !== "2026-07-01") throw new Error("unexpected milestone entry");
'
backlog --project . milestone rename --clear-due-date -- "m-0" "Release 1.1" >/dev/null
backlog --project . milestone list --show-completed --json | node -e '
  const m = JSON.parse(require("fs").readFileSync(0, "utf8")).milestones[0];
  if (m.title !== "Release 1.1" || m.dueDate !== null) throw new Error("rename/clear failed: " + JSON.stringify(m));
'
backlog --project . milestone archive -- "m-0" >/dev/null
backlog --project . milestone list --archived --show-completed --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (d.milestones.length !== 1 || d.milestones[0].id !== "m-0") throw new Error("archive failed");
'
backlog --project . milestone restore -- "m-0" >/dev/null
backlog --project . milestone add -- "Release 2.0" >/dev/null
backlog --project . task create --status="To Do" --milestone="m-0" -- "Reassign me" >/dev/null
REASSIGN_ID="$(backlog --project . task list --json | node -e '
  console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).tasks.find(t => t.title === "Reassign me").id);
')"
backlog --project . milestone remove --task-handling=reassign --reassign-to="m-1" -- "m-0" >/dev/null
backlog --project . task view "$REASSIGN_ID" --json | node -e '
  const t = JSON.parse(require("fs").readFileSync(0, "utf8")).task;
  if (t.milestone !== "m-1") throw new Error("milestone reassign failed: " + JSON.stringify(t.milestone));
'
backlog --project . milestone delete -- "m-0" >/dev/null

echo "CLI contract checks passed."
