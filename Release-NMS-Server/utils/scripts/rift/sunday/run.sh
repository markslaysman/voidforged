#!/bin/bash
# Sunday steps runner. after_reboot.sh runs it after the weekly reboot with only the DB up, BEFORE the server and
# login containers start, so SQL, Lua and quest files are all in place when the zones boot (no #reload needed) and
# nobody can connect until it finishes.
#
# Staging a change for Sunday = drop a step file in ~/voidforged/sunday/queue/:
#   NN_name.sh      runs in NN order; its data files go in NN_name.d/ (the step sees that folder as $D)
# A step defines bash functions (helpers in lib.sh):
#   ready   checks that change nothing: the image has the C++ it needs, its files exist (required)
#   apply   makes the change (required)
#   verify  proves it landed, e.g. expect "rows" "$(db_value 'SELECT COUNT(*) ...')" 5 (required)
#   undo    puts things back when apply or verify fails (optional; SQL steps should use one transaction instead)
# and may set RUN_AFTER_FAILURE=1 when it doesn't depend on the steps before it (a later step is otherwise skipped
# once one fails, and stays queued for review).
#
#   run.sh             the real run (only after_reboot.sh calls this)
#   run.sh --dry-run   any time: syntax, ready checks, SQL in a rolled-back transaction, patch objects. Changes
#                      nothing. Run it after staging a step and again on Saturday.
#
# Every step ends up in done/<date>/ (worked), failed/<date>/ (failed, undone) or skipped/<date>/ (not run because
# an earlier step failed). STATUS holds one line for the last run; the full log is logs/<date>.log.
. ~/voidforged/sunday/lib.sh
DRY=0
[ "$1" = "--dry-run" ] && DRY=1
export DRY

DAY=$(date -u +%F)
QUEUE=$SUNDAY/queue
mkdir -p $SUNDAY/logs
if [ $DRY = 1 ]; then
	LOG=$SUNDAY/logs/dryrun.log
	: > $LOG
	exec > >(tee -a $LOG) 2>&1
else
	LOG=$SUNDAY/logs/$DAY.log
	exec >> $LOG 2>&1
fi
echo "=== $(date -u) Sunday steps$([ $DRY = 1 ] && echo ' (dry run)')"

steps=$(ls $QUEUE/[0-9]*.sh 2>/dev/null | sort)
if [ -z "$steps" ]; then
	echo "nothing queued"
	looks=$(DRY=$DRY SUNDAY=$SUNDAY $SUNDAY/checks/custom_looks.sh 2>&1); rc=$?
	echo "$looks"
	[ $DRY = 0 ] && echo "$DAY $([ $rc = 0 ] && echo OK || echo FAILED): nothing queued | $(echo "$looks" | tr "\n" " ")" > $SUNDAY/STATUS
	exit $rc
fi

if [ $DRY = 0 ]; then
	cd $VF/src/docker || exit 1
	docker compose up -d db
	for i in $(seq 1 60); do echo "SELECT 1;" | dbq >/dev/null 2>&1 && break; sleep 5; done
	if ! echo "SELECT 1;" | dbq >/dev/null 2>&1; then
		echo "DB DID NOT COME UP, nothing done"
		echo "$DAY FAILED: DB did not come up, no step ran" > $SUNDAY/STATUS
		exit 1
	fi
	DB_NAME=peq LOGIN_DB_NAME=voidforged_login ./backup.sh || {
		echo "BACKUP FAILED, no step ran"
		echo "$DAY FAILED: backup failed, no step ran" > $SUNDAY/STATUS
		exit 1
	}
fi

file_step() {  # file_step <step> <done|failed|skipped>
	[ $DRY = 1 ] && return
	mkdir -p $SUNDAY/$2/$DAY
	mv "$1" $SUNDAY/$2/$DAY/
	[ -d "${1%.sh}.d" ] && mv "${1%.sh}.d" $SUNDAY/$2/$DAY/
}

ok_list="" bad_list="" skip_list="" failed=0
for step in $steps; do
	name=$(basename "$step" .sh)
	echo "--- $name"
	if ! bash -n "$step"; then
		echo "  SYNTAX ERROR"; bad_list="$bad_list $name"; failed=1; file_step "$step" failed; continue
	fi
	(
		D=${step%.sh}.d
		RUN_AFTER_FAILURE=0
		unset -f ready apply verify undo
		. "$step"
		if [ $failed = 1 ] && [ "$RUN_AFTER_FAILURE" != 1 ]; then exit 3; fi
		for f in ready apply verify; do
			declare -F $f >/dev/null || { echo "  step has no $f()"; exit 1; }
		done
		ready || { echo "  NOT READY, nothing changed"; exit 1; }
		if [ $DRY = 1 ]; then
			apply || exit 1
			exit 0
		fi
		if apply && verify; then exit 0; fi
		echo "  FAILED, undoing"
		declare -F undo >/dev/null && undo
		exit 1
	)
	rc=$?
	case $rc in
		0) ok_list="$ok_list $name"; file_step "$step" done ;;
		3) echo "  skipped: an earlier step failed"; skip_list="$skip_list $name"; file_step "$step" skipped ;;
		*) bad_list="$bad_list $name"; failed=1; file_step "$step" failed ;;
	esac
done

# Custom creature looks guard (2026-12-13): puts back custom-model NPC races, syncs stale quests/lua_modules copies
looks=$(DRY=$DRY SUNDAY=$SUNDAY $SUNDAY/checks/custom_looks.sh 2>&1) || failed=1
echo "$looks"
summary="ok:${ok_list:- none}"
summary="$summary | $(echo "$looks" | tr "\n" " ")"
[ -n "$bad_list" ] && summary="$summary | FAILED:$bad_list"
[ -n "$skip_list" ] && summary="$summary | skipped:$skip_list"
if [ $failed = 0 ]; then
	echo "ALL STEPS DONE $(date -u) - $summary"
	[ $DRY = 0 ] && echo "$DAY OK - $summary" > $SUNDAY/STATUS
else
	echo "FINISHED WITH PROBLEMS $(date -u) - $summary"
	[ $DRY = 0 ] && echo "$DAY FAILED - $summary (see logs/$DAY.log)" > $SUNDAY/STATUS
fi
exit $failed
