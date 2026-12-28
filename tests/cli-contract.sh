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
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "statistics") throw new Error("unexpected envelope");
  if (!Array.isArray(d.scope.statuses) || d.scope.statuses.length === 0) throw new Error("missing scope.statuses");
  if (d.scope.kind !== "project" || d.scope.id !== ".") throw new Error("unexpected scope");
'

# 2. Task creation preserves leading dashes, quotes, shell chars, and Unicode.
TITLE='--leading-dash "quotes" $HOME 日本語'
backlog --project . task create --status="To Do" --ac="First check" --ac="Second check" -- "$TITLE" >/dev/null
ID="$(backlog --project . task list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "task-list" || d.tasks.length !== 1) throw new Error("unexpected task-list");
  console.log(d.tasks[0].id);
')"
backlog --project . task view "$ID" --json | EXPECTED="$TITLE" node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "task-view") throw new Error("unexpected task-view");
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
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "milestone-list" || d.milestones.length !== 1) throw new Error("unexpected milestone list");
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

# 12. Draft, doc, and decision lifecycles (including flags before -- on edit commands).
backlog --project . draft create --description="Sketch" --label=idea --assignee=@alice -- "Draft idea" >/dev/null
DRAFT_ID="$(backlog --project . draft list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "draft-list" || d.drafts.length !== 1) throw new Error("unexpected draft list");
  console.log(d.drafts[0].id);
')"
backlog --project . draft archive -- "$DRAFT_ID" >/dev/null
backlog --project . draft list --archived --json | DRAFT_ID="$DRAFT_ID" node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (!d.drafts.some(x => x.id === process.env.DRAFT_ID)) throw new Error("draft archive failed");
'
backlog --project . draft restore -- "$DRAFT_ID" >/dev/null
backlog --project . draft promote -- "$DRAFT_ID" >/dev/null
backlog --project . task list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (!d.tasks.some(t => t.title === "Draft idea")) throw new Error("draft promote failed");
'
backlog --project . draft create -- "Delete draft" >/dev/null
DEL_DRAFT_ID="$(backlog --project . draft list --json | node -e '
  console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).drafts.find(x => x.title === "Delete draft").id);
')"
backlog --project . draft archive -- "$DEL_DRAFT_ID" >/dev/null
backlog --project . draft delete -- "$DEL_DRAFT_ID" >/dev/null

backlog --project . doc create --path=guides --label=onboarding --content="# Start" -- "Getting Started" >/dev/null
DOC_ID="$(backlog --project . doc list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "document-list" || d.documents.length !== 1) throw new Error("unexpected doc list");
  console.log(d.documents[0].id);
')"
backlog --project . doc edit --title="Quick Start" --content="# Updated" --label=guide -- "$DOC_ID" >/dev/null
backlog --project . doc view "$DOC_ID" --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "document-view") throw new Error("unexpected doc view");
  if (d.document.title !== "Quick Start" || !d.document.content.includes("Updated")) throw new Error("doc edit failed: " + JSON.stringify(d.document));
'
backlog --project . doc edit --clear-labels --clear-content -- "$DOC_ID" >/dev/null
backlog --project . doc view "$DOC_ID" --json | node -e '
  const doc = JSON.parse(require("fs").readFileSync(0, "utf8")).document;
  if ((doc.labels && doc.labels.length > 0) || (doc.content && doc.content.trim() !== "")) throw new Error("doc clear failed: " + JSON.stringify(doc));
'
backlog --project . doc archive -- "$DOC_ID" >/dev/null
backlog --project . doc list --archived --json | DOC_ID="$DOC_ID" node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (!d.documents.some(x => x.id === process.env.DOC_ID)) throw new Error("doc archive failed");
'
backlog --project . doc restore -- "$DOC_ID" >/dev/null
backlog --project . doc archive -- "$DOC_ID" >/dev/null
backlog --project . doc delete -- "$DOC_ID" >/dev/null

backlog --project . decision create --status=proposed --context="Need DB" --decision="Use SQLite" --consequences="Simple ops" -- "Storage Engine" >/dev/null
DEC_ID="$(backlog --project . decision list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "decision-list" || d.decisions.length !== 1) throw new Error("unexpected decision list");
  console.log(d.decisions[0].id);
')"
backlog --project . decision edit --title="Local Storage" --alternatives="Postgres" -- "$DEC_ID" >/dev/null
backlog --project . decision view "$DEC_ID" --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "decision-view") throw new Error("unexpected decision view");
  if (d.decision.title !== "Local Storage" || !d.decision.content.includes("SECTION:ALTERNATIVES:BEGIN")) throw new Error("decision edit failed: " + JSON.stringify(d.decision));
'
backlog --project . decision accept -- "$DEC_ID" >/dev/null
backlog --project . decision view "$DEC_ID" --json | node -e '
  const dec = JSON.parse(require("fs").readFileSync(0, "utf8")).decision;
  if (dec.status.toLowerCase() !== "accepted") throw new Error("decision accept failed: " + JSON.stringify(dec));
'
backlog --project . decision reject -- "$DEC_ID" >/dev/null
backlog --project . decision view "$DEC_ID" --json | node -e '
  const dec = JSON.parse(require("fs").readFileSync(0, "utf8")).decision;
  if (dec.status.toLowerCase() !== "rejected") throw new Error("decision reject failed: " + JSON.stringify(dec));
'
backlog --project . decision archive -- "$DEC_ID" >/dev/null
backlog --project . decision list --archived --json | DEC_ID="$DEC_ID" node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (!d.decisions.some(x => x.id === process.env.DEC_ID)) throw new Error("decision archive failed");
'
backlog --project . decision restore -- "$DEC_ID" >/dev/null
backlog --project . decision archive -- "$DEC_ID" >/dev/null
backlog --project . decision delete -- "$DEC_ID" >/dev/null

# 13. Task answer, promote-answer, demote, and global search.
backlog --project . task create --status="To Do" -- "Question host" >/dev/null
Q_ID="$(backlog --project . task list --json | node -e '
  console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).tasks.find(t => t.title === "Question host").id);
')"
backlog --project . task ask "$Q_ID" "Which cache?" >/dev/null
backlog --project . task answer --author=@tester -- "$Q_ID" 1 "Use LRU" >/dev/null
backlog --project . task promote-answer -- "$Q_ID" 1 >/dev/null
backlog --project . task view "$Q_ID" --json | node -e '
  const q = JSON.parse(require("fs").readFileSync(0, "utf8")).task.questions[0];
  const ans = Array.isArray(q.answers) ? q.answers[0] : q.answer;
  if (!ans || ans.body !== "Use LRU" || !q.decisionId) throw new Error("answer/promote failed: " + JSON.stringify(q));
'
backlog --project . search "LRU" --type=decision --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if ((d.schemaVersion !== 2 && d.schemaVersion !== 3) || d.kind !== "search" || d.results.length < 1 || d.results[0].type !== "decision") throw new Error("search failed: " + JSON.stringify(d));
'
backlog --project . task demote -- "$Q_ID" >/dev/null
backlog --project . draft list --json | node -e '
  const d = JSON.parse(require("fs").readFileSync(0, "utf8"));
  if (!d.drafts.some(x => x.title === "Question host")) throw new Error("demote failed");
'

echo "CLI contract checks passed."
