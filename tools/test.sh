#!/usr/bin/env bash
# Usage: tools/test.sh   (exit code 0 = everything passed)
# Import, then unit tests and smoke tests all at the same time on separate ports (what CI runs).
# On GitHub Actions it also writes a job summary, and the step output budget_message when over budget.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/tools/free_port.sh"
free_port
port="$PORT"
# Time budget (AGENTS.md), in CPU seconds of every test process: steadier than wall time,
# which swings with machine load and core count. Over BUDGET warns, over LIMIT fails the run.
BUDGET=60
LIMIT=120
SECONDS=0
out="$(mktemp -d)"
# Own user folder: settings and session files are not shared with other runs or the real game.
export XDG_DATA_HOME="$out/user_data"
summary=("| Test | Result | CPU |" "|---|---|---|")

cpu_seconds() {  # cpu_seconds <file written by times>: whole CPU seconds of the finished child processes
	awk 'NR == 2 { split($1, u, /[ms]/); split($2, s, /[ms]/); printf "%d", u[1] * 60 + u[2] + s[1] * 60 + s[2] }' "$1"
}

github() {  # github <annotation level> <message>: on GitHub Actions, shows the message on the run and the step output
	[[ -n "${GITHUB_ACTIONS:-}" ]] || return 0
	echo "::$1 title=Test time budget::$2"
	echo "budget_message=$2" >>"$GITHUB_OUTPUT"
}

check_time() {  # prints the run time; returns 1 when over LIMIT
	# Not inside $(...): a subshell would only count its own children.
	times >"$out/all.times"
	local cpu message=""
	cpu="$(cpu_seconds "$out/all.times")"
	echo "Test time: ${cpu} s CPU (budget ${BUDGET} s, limit ${LIMIT} s); ${SECONDS} s wall clock"
	if ((cpu > LIMIT)); then
		message="Tests used ${cpu} s of CPU, over the ${LIMIT} s limit. Find what got slower and fix it before merging (see AGENTS.md)."
		github error "$message"
	elif ((cpu > BUDGET)); then
		message="Tests used ${cpu} s of CPU, over the ${BUDGET} s budget. Find what got slower and fix it, or ask a human (see AGENTS.md)."
		github warning "$message"
	fi
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
		printf '%s\n' "${summary[@]}" "" "**Total: ${cpu} s CPU** (budget ${BUDGET} s, limit ${LIMIT} s); ${SECONDS} s wall clock" \
			"${message:+$'\n'**${message}**}" >>"$GITHUB_STEP_SUMMARY"
	fi
	[[ -z "$message" ]] && return 0
	echo "########################################################################"
	echo "${message/ Find/$'\n'Find}"
	echo "########################################################################"
	((cpu <= LIMIT))
}

if ! godot --headless --path "$root/game" --import >"$out/import.txt" 2>&1; then
	echo "Godot import failed (log: $out/import.txt); last lines:" >&2
	tail -n 20 "$out/import.txt" >&2
	exit 1
fi
# Ctrl-C or a kill stops every running test (background jobs ignore Ctrl-C on their own).
stop_tests() {
	for pid in $(jobs -p); do pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$out"
}
trap 'stop_tests; exit 130' INT TERM
tests=()
run_test() {  # run_test <name> <command...>: runs it in the background; output in <name>.txt, CPU in <name>.times
	local name="$1"
	shift
	(
		if "$@" >"$out/$name.txt" 2>&1; then status=0; else status=$?; fi
		times >"$out/$name.times"
		exit "$status"
	) &
	tests+=("$name:$!")
}
# Unit tests and smoke tests all run at the same time; each smoke test has its own ports
# (the network test uses its port +0, +10, +20, +30 and +60).
run_test unit env -C "$root/game" godot --headless -s tests/run_tests.gd
run_test net env PORT="$port" "$root/tools/net_smoke_test.sh"
run_test match env PORT=$((port + 40)) ROUND=5 MAX_ROUNDS=2 "$root/tools/match_smoke_test.sh" 2 2
run_test solo env PORT=$((port + 50)) MAX_ROUNDS=1 "$root/tools/match_smoke_test.sh" 0 1
run_test reef env PORT=$((port + 70)) MAP=Reef ROUND=24 MAX_ROUNDS=1 "$root/tools/match_smoke_test.sh" 1 1
run_test space env PORT=$((port + 80)) MAP=Space ROUND=24 MAX_ROUNDS=1 "$root/tools/match_smoke_test.sh" 1 1
failed=0
for test in "${tests[@]}"; do
	name="${test%%:*}"
	if wait "${test##*:}"; then status="passed"; else status="FAILED"; failed=1; fi
	cpu="$(cpu_seconds "$out/$name.times")"
	echo "== $name tests $status ($cpu s CPU)"
	summary+=("| $name | $status | $cpu s |")
	if [[ "$name" == unit && "$status" == passed ]]; then
		tail -n 1 "$out/$name.txt"
	else
		cat "$out/$name.txt"
	fi
done
if ((failed)); then
	check_time || true
	echo "SOME TESTS FAILED (logs: $out)"
	exit 1
fi
if ! check_time; then
	echo "SOME TESTS FAILED"
	exit 1
fi
rm -rf "$out"
echo "ALL TESTS PASSED"
