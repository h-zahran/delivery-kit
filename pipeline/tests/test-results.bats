#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# Suite for how progress.sh reads the result of any project's test tool
# (feature 063): the TAP that Node, Deno, Vitest and Perl print, and a JUnit
# XML report. The shapes here are written by hand after real output of those
# tools; no name of a person, a computer or a project is in them.
#
# PROGRESS_SH_UNDER_TEST points the suite at another copy of the script, for
# mutation runs: mutate a copy, point the suite at it, watch a test go red.

load ../../tests/helper

setup() {
  PROG="${PROGRESS_SH_UNDER_TEST:-$ROOT/pipeline/scripts/progress.sh}"
  [ -f "$PROG" ] || { echo "no script at $PROG"; return 1; }
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK"
  OUT="$BATS_TEST_TMPDIR/out.txt"
  ERR="$BATS_TEST_TMPDIR/err.txt"
  T=t.tap
  X=t.xml
}

# says <exit code> <text> <args...> — the script's exit code, and the text on
# stdout for 0 and on stderr for 1. The other stream stays empty.
says() {
  local want="$1" text="$2" rc=0 on="$OUT" off="$ERR"; shift 2
  bash "$PROG" "$@" > "$OUT" 2> "$ERR" || rc=$?
  [ "$want" -eq 0 ] || { on="$ERR"; off="$OUT"; }
  [ "$rc" -eq "$want" ] || { echo "exit $rc, expected $want ('$text'): $(cat "$OUT" "$ERR")"; return 1; }
  [[ "$(cat "$on")" == *"$text"* ]] || { echo "expected '$text', got: $(cat "$on")"; return 1; }
  [ ! -s "$off" ] || { echo "the other stream is not empty: $(cat "$off")"; return 1; }
}
tap_green() { says 0 "suite ok: 1..$1, $1 ok, 0 skipped, 0 not ok, 0 non-TAP" tap-check "$T"; }
tap_red() { says 1 "$1" tap-check "$T"; }
xml_green() { says 0 "report ok: $1 tests, 0 skipped, 0 failed" report-check "${2:-$X}"; }
xml_red() { says 1 "$1" report-check "${2:-$X}"; }

# --- TAP ----------------------------------------------------------------------

@test "the TAP of Node, Deno, Vitest and Perl reads green, counted by its innermost tests" {
  # Node: a header, notes, a block under each line, groups before their line,
  # the plan last.
  cat > "$T" <<'TAP'
TAP version 13
# a line the test printed
# Subtest: outer
    # Subtest: a
    ok 1 - a
      ---
      duration_ms: 1.3
      stack: |-
        not ok 7 - this is text of the block

        1..9
      ...
    # Subtest: inner
        # Subtest: b
        ok 1 - b
        # Subtest: c
        ok 2 - c
        1..2
    ok 2 - inner
      ---
      type: 'suite'
      ...
    1..2
ok 1 - outer
# Subtest: name with \# skip in it
ok 2 - name with \# skip in it
# Subtest: ends with {
ok 3 - ends with {
1..3
# tests 5
# pass 5
TAP
  tap_green 5
  # Deno: header 14.
  printf 'TAP version 14\n# ./a_test.ts\nok 1 - a\n# Subtest: b\n    ok 1 - s\n    1..1\nok 2 - b\n1..2\n' > "$T"
  tap_green 2
  # Vitest: the plan first, the group after its line, in braces.
  cat > "$T" <<'TAP'
TAP version 13
1..2
ok 1 - a.test.js # time=11.93ms {
    1..2
    ok 1 - adds # time=7.92ms
    ok 2 - g < { # time=1.82ms {
        1..2
        ok 1 - in # time=1.21ms
        ok 2 - two \# skip-link # time=0.35ms
    }
}
ok 2 - b.test.js # time=21.04ms {
    1..1
    ok 1 - b # time=2.37ms
}
TAP
  tap_green 4
  # Perl: no header, a group with its plan first.
  printf 'ok 1 - a\n# Subtest: s\n    1..2\n    ok 1 - x\n    ok 2 - y\nok 2 - s\n1..2\n' > "$T"
  tap_green 3
  # A group before its line and one after it: two tests, and none taken off.
  printf '1..1\n    1..1\n    ok 1 - s\nok 1 - f {\n    1..1\n    ok 1 - t\n}\n' > "$T"
  tap_green 2
  # CRLF, as a tool on Windows may print it.
  printf 'TAP version 13\r\n    ok 1 - s\r\n      ---\r\n      a: 1\r\n      ...\r\n    1..1\r\nok 1 - b\r\n1..1\r\n' > "$T"
  tap_green 1
}

@test "a fault inside a group is red, though the line of the group says ok" {
  local body n=0 frag
  while IFS='|' read -r frag body; do
    [ -n "$frag" ] || continue
    # shellcheck disable=SC2059 # the body is a format: it holds the line breaks
    printf "$body" > "$T"
    tap_red "$frag" || { echo "for: $body"; false; }
    n=$((n + 1))
  done <<'CASES'
1 not ok|TAP version 13\n    not ok 1 - s\n    1..1\nok 1 - b\n1..1\n
1 skipped, and a skip is not a pass|TAP version 13\n    ok 1 - s # SKIP no db\n    ok 2 - t\n    1..2\nok 1 - b\n1..1\n
1 marked TODO, and a TODO is not a pass|1..1\nok 1 - f {\n    1..1\n    ok 1 - s # TODO\n}\n
a group of tests holds 1 of the 2 its plan names|TAP version 13\n    ok 1 - s\n    1..2\nok 1 - b\n1..1\n
a group of tests holds 1 of the 2 its plan names|1..1\nok 1 - f {\n    1..2\n    ok 1 - s\n}\n
a group of tests has no plan line|TAP version 13\n    ok 1 - s\nok 1 - b\n1..1\n
a group of tests has no plan line|1..1\nok 1 - f {\n    ok 1 - s\n}\n
a group of tests has no line of its own|TAP version 13\nok 1 - a\n1..1\n    ok 1 - s\n    1..1\n
a group of tests has no line of its own|TAP version 13\n        ok 1 - s\n        1..1\nok 1 - a\n1..1\n
a group of tests has no line of its own|TAP version 13\n    ok 1 - s\n    1..1\n1..1\nok 1 - a\n
a group of tests is not closed|1..1\nok 1 - f {\n    1..1\n    ok 1 - s\n
a group of tests is not closed|1..2\nok 1 - f {\n    1..1\n    ok 1 - s\nok 2 - g\n
a plan that names no test|TAP version 13\nok 1 - a\n    1..0\nok 2 - b\n1..2\n
1 test number(s) missing, repeated or outside the plan|TAP version 13\n    ok 1 - s\n    ok 1 - s\n    1..2\nok 1 - b\n1..1\n
a second plan line|TAP version 13\n    1..1\n    ok 1 - s\n    1..1\nok 1 - b\n1..1\n
CASES
  [ "$n" -eq 15 ] || { echo "$n cases ran"; false; }
}

@test "a TAP result that stopped half way, or holds what TAP does not explain, is red" {
  local body n=0 frag
  while IFS='|' read -r frag body; do
    [ -n "$frag" ] || continue
    # shellcheck disable=SC2059 # the body is a format: it holds the line breaks
    printf "$body" > "$T"
    tap_red "$frag" || { echo "for: $body"; false; }
    n=$((n + 1))
  done <<'CASES'
no plan line|TAP version 13\n# Subtest: one\nok 1 - one\n  ---\n  duration_ms: 0.9\n  ...\n# Interrupted while running: two\n
no plan line|TAP version 13\n
a block of details that never ends|TAP version 13\n1..1\nok 1 - one\n  ---\n  duration_ms: 0.9\n
1 non-TAP line(s)|TAP version 13\nok 1 - a\n1..1\nTAP version 13\n
2 non-TAP line(s)|> pkg@1.0.0 test\nTAP version 13\nok 1 - a\n1..1\n
1 non-TAP line(s)|TAP version 12\nok 1 - a\n1..1\n
1 non-TAP line(s)|1..1\nok 1 - a\n}\n
1 non-TAP line(s)|1..2\nok 1 - a\nBail out! no database\nok 2 - b\n
1 non-TAP line(s)|1..1\nok 1 - a\n   ok 1 - three spaces\n
3 non-TAP line(s)|1..1\n# a note\n  ---\n  a: 1\n  ...\nok 1 - a\n
a test after the plan|TAP version 13\nok 1 - a\n1..2\nok 2 - b\n
ok count 1, expected 2|TAP version 13\nok 1 - a\n1..2\n
1 test number(s) missing, repeated or outside the plan|TAP version 13\nok 1 - a\nok 3 - b\n1..2\n
1 skipped|TAP version 13\nok 1 - a \\\\# SKIP a backslash ends the name\n1..1\n
1 marked TODO|1..2\nok 1 - a\nok 2 - b # TODO # SKIP\n
1 marked TODO|1..2\nok 1 - a\nok 2 - b # SKIP #todo later\n
1 marked TODO, or no plain skip|1..2\nok 1 - a\nok 2 - b # SKIP expected failure\n
1 marked TODO, or no plain skip|1..2\nok 1 - a\nok 2 - b # skip xfail: slow\n
1 marked TODO, or no plain skip|1..2\nok 1 - a\nok 2 - b # SKIP a Known-Bug\n
1 skipped|1..2\nok 1 - a\nok 2 - b # SKIP no display\n
a group of tests is not closed|TAP version 13\n1..1\nok 1 - s.test.js # time=4.31ms {\n
a group of tests is not closed|TAP version 13\n1..1\nok 1 - s.test.js {\n
a group of tests is not closed|TAP version 13\n1..2\nok 1 - s.test.js # time=4.31ms {\nok 2 - b\n
a group of tests is not closed|TAP version 13\n1..1\nok 1 - s.test.js # time=4.31ms {\n}\n
it ends in the middle of a line|TAP version 13\n1..1\nok 1 - s.test.js # ti
it ends in the middle of a line|1..2\nok 1 - a\nok 2 - b
1 not ok|1..1\nok 1 - a\n  ---\nnot ok 2 - b\n  ...\n
a block of details that is not closed|1..1\nok 1 - a\n  ---\nBail out! crash\n  ...\n
a block of details that is not closed|1..1\nok 1 - a\n  ---\n x: 1\n  ...\n
a group of tests is not closed|TAP version 13\n1..2\nok 1 - f # time=1ms {\nok 2 - g # time=1ms {\n    1..1\n    ok 1 - s\n}\n
1 skipped|TAP version 13\n1..2\nok 1 - a\nok 2 - f # SKIP {\n    1..1\n    ok 1 - s\n}\n
1 skipped|1..2\nok 1 - a\n    1..1\n    ok 1 - s\nok 2 - f # SKIP\n
1 skipped|1..2\nok 1 - a\n    1..1\n    ok 1 - s # SKIP\nok 2 - f # SKIP\n
1 skipped|TAP version 13\n1..2\nok 1 - a\nok 2 - f # SKIP why {\n    1..1\n    ok 1 - s # SKIP\n}\n
2 skipped|TAP version 13\n1..2\nok 1 - a\nok 2 - f # SKIP {\n    1..2\n    ok 1 - s # SKIP\n    ok 2 - t # SKIP\n}\n
a group of tests is not closed|TAP version 13\nok 1 - f # time=1ms {\n1..1\n    1..1\n    ok 1 - s\n}\n
it ends in the middle of a line|1..3\nok 1 - a\nok 2 - b # SKIP\nok 3 - c
CASES
  [ "$n" -eq 37 ] || { echo "$n cases ran"; false; }
}

@test "with a count tap-check stays as strict as it was" {
  printf 'TAP version 13\nok 1 - a\n1..1\n' > "$T"
  tap_green 1
  says 1 "the first non-blank line is not the plan line 1..1" tap-check "$T" 1
  printf 'ok 1 - a\n1..1\n' > "$T"
  tap_green 1
  says 1 "the first non-blank line is not the plan line 1..1" tap-check "$T" 1
  printf '1..1\nok 1 - a\n  ---\n  a: 1\n  ...\n' > "$T"
  tap_green 1
  says 1 "3 non-TAP line(s)" tap-check "$T" 1
  printf '1..1\n    1..1\n    ok 1 - s\nok 1 - a\n' > "$T"
  tap_green 1
  says 1 "2 non-TAP line(s)" tap-check "$T" 1
  printf '1..1\nok 1 - a \\# skip\n' > "$T"
  tap_green 1
  says 1 "1 skipped" tap-check "$T" 1
  printf '1..1\nok 1 - a' > "$T"
  says 0 "suite ok: 1..1, 1 ok" tap-check "$T" 1
  printf '1..1\nok 1 - a # TODO # SKIP\n' > "$T"
  says 1 "1 skipped" tap-check "$T" 1
  printf '1..1\nok 1 - a # SKIP known bug\n' > "$T"
  tap_red "1 marked TODO, or no plain skip"
  says 1 "1 skipped" tap-check "$T" 1
}

# --- JUnit XML ----------------------------------------------------------------

@test "the reports of Node, pytest, Deno, Vitest, Playwright and Gradle read green" {
  cat > "$X" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<testsuites>
	<testsuite name="outer &lt; &amp;" disabled="0" errors="0" tests="2" failures="0" skipped="0">
		<testcase name="a > b ]]> c" time="0.001" classname="outer"/>
		<testsuite name="inner" disabled="0" errors="0" tests="2" failures="0" skipped="0">
			<testcase name="b" classname="outer.inner"/>
			<testcase name='it&apos;s "c"' classname="outer.inner"/>
		</testsuite>
	</testsuite>
	<testcase name="alone" classname="test"/>
	<!-- tests 4 <testcase name="in a comment"><failure/> -->
	<!-- fail 0 -->
</testsuites>
XML
  xml_green 4
  # pytest: one line, no line break at the end.
  printf '<?xml version="1.0" encoding="utf-8"?><testsuites name="pytest tests"><testsuite name="pytest" errors="0" failures="0" skipped="0" tests="2" time="0.0"><testcase classname="t" name="a" time="0.001" /><testcase classname="t" name="b" time="0.001"><properties><property name="k" value="v" /></properties></testcase></testsuite></testsuites>' > "$X"
  xml_green 2
  # Output with markup in it, in both ways a tool can write it.
  cat > "$X" <<'XML'
<testsuites id="" name="" tests="2" failures="0" skipped="0" errors="0" time="0.59">
<testsuite name="a.spec.js" tests="2" failures="0" skipped="0" errors="0">
<testcase name="a" classname="a.spec.js" status="run" result="completed">
<system-out>
<![CDATA[<testcase name="x"><failure>no</failure></testcase> ] ]] >
<skipped/>]]>
</system-out>
</testcase>
<testcase name="b" classname="a.spec.js" status="Passed"><system-err>&lt;failure/></system-err></testcase>
</testsuite>
</testsuites>
XML
  xml_green 2
  # Gradle: one suite is the root. A byte order mark and CRLF change nothing.
  printf '\357\273\277<?xml version="1.0" encoding="UTF-8"?>\r\n<testsuite name="com.example.ATest" tests="1" skipped="0" failures="0" errors="0">\r\n  <properties/>\r\n  <testcase name="a" classname="com.example.ATest"/>\r\n  <system-out><![CDATA[]]></system-out>\r\n</testsuite>\r\n' > "$X"
  xml_green 1
  # An inner suite with no test, where the outer one counts tests alone.
  printf '<testsuites tests="1"><testsuite tests="1"><testcase name="a"/></testsuite><testsuite tests="0"></testsuite></testsuites>\n' > "$X"
  xml_green 1
}

@test "a report that is not whole is red, and says what is wrong" {
  local body n=0 frag
  while IFS='|' read -r frag body; do
    [ -n "$frag" ] || continue
    printf '%s\n' "$body" > "$X"
    xml_red "$frag" || { echo "for: $body"; false; }
    n=$((n + 1))
  done <<'CASES'
it ends before it is closed|<?xml version="1.0"?><testsuites>
it ends before it is closed|<testsuites><testsuite tests="1"><testcase name="a"/></testsuite>
it ends before it is closed|<testsuite tests="1"><testcase name="a"/></testsuite><!-- cut
it ends before it is closed|<testsuite tests="1"><testcase name="a"/><system-out><![CDATA[ cut </system-out></testsuite>
it holds a tag that cannot be read|<testsuite tests="1"><testcase name="a"/></testsuite
it holds a tag that cannot be read|<testsuite tests="1"><testcase name="a/></testsuite>
it holds a tag that cannot be read|<testsuite tests=1><testcase name="a"/></testsuite>
it holds a tag that cannot be read|<testsuite tests="1" tests="2"><testcase name="a"/></testsuite>
it holds a comment that cannot be read|<testsuite tests="1"><testcase name="a"/><!-- pass 1 -- <!-- fail 0 --></testsuite>
</testsuites> closes nothing that is open|<testsuites><testsuite tests="1"><testcase name="a"/></testsuites></testsuite>
</testsuite> closes nothing that is open|<testsuite tests="1"><testcase name="a"/></testsuite></testsuite>
it goes on after its end|<testsuite tests="1"><testcase name="a"/></testsuite><testsuite tests="1"><testcase name="a"/></testsuite>
it goes on after its end|<testsuite tests="1"><testcase name="a"/></testsuite> Error: worker crashed
it is no XML|1..1
it is no XML|warning: x <testsuite tests="1"><testcase name="a"/></testsuite>
it holds a DOCTYPE|<!DOCTYPE testsuite [<!ENTITY a "b">]><testsuite tests="1"><testcase name="a"/></testsuite>
its root is <html>|<html><body/></html>
it holds no test|<testsuites name="pytest tests"><testsuite name="pytest" tests="0"/></testsuites>
a suite declares 8 tests, and 1 is listed|<testsuites><testsuite tests="8"><testcase name="a"/></testsuite></testsuites>
a suite declares 2 tests, and 1 is listed|<testsuites><testsuite tests="2"><testcase name="a"/><testsuite tests="0"/></testsuite></testsuites>
a suite declares 'x' tests|<testsuite tests="x"><testcase name="a"/></testsuite>
a suite declares 'none' tests|<testsuite tests="none"><testcase name="a"/></testsuite>
a suite declares '?1?' failures|<testsuite failures=" 1 "><testcase name="a"/></testsuite>
1 failed|<testsuite errors="&#49;"><testcase name="a"/></testsuite>
a suite declares '-1' skipped|<testsuite skipped="-1"><testcase name="a"/></testsuite>
a suite declares '' disabled|<testsuite disabled=""><testcase name="a"/></testsuite>
CASES
  [ "$n" -eq 26 ] || { echo "$n cases ran"; false; }
  : > "$X"
  xml_red "it is empty"
}

@test "each outcome of a test in a report is read, and one that is not known is red" {
  local body n=0 frag
  while IFS='|' read -r frag body; do
    [ -n "$frag" ] || continue
    printf '<testsuites><testsuite><testcase name="z"/>%s</testsuite></testsuites>\n' "$body" > "$X"
    xml_red "$frag" || { echo "for: $body"; false; }
    n=$((n + 1))
  done <<'CASES'
1 failed|<testcase name="a" failure="a &lt;b> ]]>"><failure message="a > b">text &lt;x></failure></testcase>
1 failed|<testcase name="a"><error/></testcase>
1 failed|<testcase name="a"><flakyFailure><stackTrace>x</stackTrace></flakyFailure></testcase>
1 failed|<testcase name="a"><flakyError/></testcase>
1 failed|<testcase name="a"><rerunFailure/></testcase>
1 failed|<testcase name="a"><rerunError/></testcase>
1 failed|<testcase name="a"><failure/><failure/><skipped/></testcase>
1 failed|<testcase name="a" failure="assertion failed"/>
1 failed|<testcase name="a" error="true"/>
1 failed|<testcase name="a" flakyFailure="true"/>
1 failed|<testcase name="a" flakyError="1"/>
1 failed|<testcase name="a" rerunFailure="1"/>
1 failed|<testcase name="a" rerunError="1"/>
1 failed, and the report 't.xml': a test holds <timeout>, which this reader does not know|<testcase name="a"><failure/></testcase><testcase name="b"><timeout/></testcase>
1 skipped, and a skip is not a pass|<testcase name="a" skipped="true"/>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a" skipped="pytest.xfail"/>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a" skipped="TODO"/>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a" skipped="&#116;odo"/>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a" skipped="TODO"><skipped/></testcase>
1 skipped, and a skip is not a pass|<testcase name="a" disabled="true"/>
1 skipped, and a skip is not a pass|<testcase name="a" ignored="1"/>
1 skipped, and a skip is not a pass|<testcase name="a" notrun="true"/>
1 failed|<testcase name="a" skipped="true"><rerunError/></testcase>
1 failed|<testcase name="a"><flakyFailure/><skipped message="todo"/></testcase>
1 failed|<testsuite failures="1"><testsuite failures="1"><testcase name="a"><failure/></testcase></testsuite></testsuite>
2 failed|<testsuite failures="2"><testsuite failures="1"><testcase name="a"><failure/></testcase></testsuite></testsuite>
a test has the status '', which this reader does not know|<testcase name="a" status=""/>
a test has the result '', which this reader does not know|<testcase name="a" result=""/>
a suite has the status '', which this reader does not know|<testsuite status=""><testcase name="a"/></testsuite>
a suite has the result '', which this reader does not know|<testsuite result=""><testcase name="a"/></testsuite>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a"><skipped type="pytest.x&#102;ail"/></testcase>
1 failed|<testcase name="a" status="failed"/>
1 failed|<testcase name="a" status="passed" result="error"/>
1 failed|<error message="the suite did not start"/>
1 failed|<testsuite status="failed"><testcase name="a"/></testsuite>
1 failed|<testsuite result="Failure" failures="1"><testcase name="a"/></testsuite>
a suite declares 1 skipped, and 0 are listed|<testsuite status="skipped"><testcase name="a"/></testsuite>
a suite has the status 'timeout', which this reader does not know|<testsuite status="timeout"><testcase name="a"/></testsuite>
a suite has the result 'odd', which this reader does not know|<testsuite result="odd"><testcase name="a"/></testsuite>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a"><skipped type="expectedFailure"/></testcase>
1 failed|<testsuite failures="1"><testcase name="a"/></testsuite>
2 failed|<testsuite errors="2"><testcase name="a"/></testsuite>
1 skipped, and a skip is not a pass|<testcase name="a"><skipped/></testcase>
1 skipped, and a skip is not a pass|<testcase name="a" status="notrun" result="suppressed"/>
1 skipped, and a skip is not a pass|<testcase name="a" status="disabled"/>
1 skipped, and a skip is not a pass|<testsuite skipped="1" disabled="1"><testcase name="a"><skipped type="pytest.skip" message="r">x</skipped></testcase></testsuite>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a"><skipped type="pytest.xfail" message="" /></testcase>
1 marked TODO, or no plain skip, and neither is a pass|<testcase name="a"><skipped type="todo" message="true"/></testcase>
a suite declares 1 skipped, and 0 are listed|<testsuite tests="1" skipped="1"><testcase name="a"/></testsuite>
a suite declares 1 skipped, and 0 are listed|<testsuite tests="1" disabled="1"><testcase name="a"/></testsuite>
a test holds <aborted>, which this reader does not know|<testcase name="a"><aborted/></testcase>
a test holds <testcase>, which this reader does not know|<testcase name="a"><testcase name="b"/></testcase>
a suite holds <crash>, which this reader does not know|<crash/>
a test has the status 'timeout', which this reader does not know|<testcase name="a" status="timeout"/>
CASES
  [ "$n" -eq 54 ] || { echo "$n cases ran"; false; }
}

@test "a skip is plain only when its type and its reason say no more" {
  local body n=0 want
  while IFS='|' read -r want body; do
    [ -n "$want" ] || continue
    case "$want" in plain) want="1 skipped, and a skip is not a pass" ;; todo) want="1 marked TODO, or no plain skip, and neither is a pass" ;; esac
    printf '<testsuite><testcase name="y"/><testcase name="a"%s</testcase><testcase name="z"/></testsuite>\n' "$body" > "$X"
    xml_red "$want" || { echo "for: $body"; false; }
    n=$((n + 1))
  done <<'CASES'
plain|><skipped/>
plain|><skipped type="" message=""></skipped>
plain|><skipped type="Skipped" message="no display">needs a screen</skipped>
plain|><skipped type="pytest.skip" message="r">test_s.py:3: r</skipped>
plain|><skipped><![CDATA[a < b]]></skipped>
plain|><skipped message="&amp;#116;odo"/>
plain|><skipped><![CDATA[&#116;odo]]></skipped>
plain|><skipped/><system-out>todo: later</system-out>
plain|><skipped/><system-out><![CDATA[todo: later]]></system-out>
todo|><skipped type="org.opentest4j.TestAbortedException"/>
todo|><skipped message="TODO"/>
todo|><skipped>pytest.xfail</skipped>
todo|><skipped>&#84;ODO</skipped>
todo|><skipped>to<![CDATA[do]]></skipped>
todo|><skipped><![CDATA[a < todo]]></skipped>
todo|><skipped>known<!-- note --> failure</skipped>
todo|><skipped message="&#x54;&#0079;DO"/>
todo|><skipped type="pytest.s&#x6B;ip2"/>
todo|><skipped type="skip" message="known bug"/><skipped/>
todo|><skipped/><skipped type="skip" message="known_bug"/>
todo|><skipped message="expectedFailure"/>
todo|><skipped message="EXPECTED-FAILURE"/>
todo|><skipped message="expected&#10;  to fail"/>
todo|><skipped message="expectedToFail"/>
todo|><skipped message="notYetImplemented"/>
todo| message="known"><skipped message="bug"/>
todo|><skipped message="known"/><skipped>bug</skipped>
todo|><skipped message="not implemented"/>
todo|><skipped message="Not yet implemented"/>
todo|><skipped message="xpass"/>
todo| status="skipped" message="xfail">
todo| skipped="yes" message="xfail">
a skip holds <failure>, which this reader does not know|><skipped><failure/></skipped>
a skip holds <b>, which this reader does not know|><skipped>x<b>y</b></skipped>
CASES
  [ "$n" -eq 34 ] || { echo "$n cases ran"; false; }
  # A reason that is very long is no plain one, wherever it stands: in one
  # piece, in two, in an attribute, and in TAP.
  for body in '><skipped>%s</skipped>' '><skipped>%s<!-- -->x</skipped>' '><skipped message="%s"/>' ' message="%s"><skipped/>'; do
    # shellcheck disable=SC2059 # the body is a format: it holds the place
    { printf '<testsuite><testcase name="y"/><testcase name="a"'; printf "$body" "$(printf '%010001d' 0)"; printf '</testcase></testsuite>\n'; } > "$X"
    xml_red "1 marked TODO, or no plain skip" || { echo "for: $body"; false; }
  done
  printf '1..2\nok 1 - a\nok 2 - b # SKIP %010001d\n' 0 > "$T"
  tap_red "1 marked TODO, or no plain skip"
  # The name of a test is no part of its reason.
  printf '1..2\nok 1 - a\nok 2 - names a known bug # SKIP no display\n' > "$T"
  tap_red "1 skipped, and a skip is not a pass"
  # What one test says is not said of the next one, in this file or another.
  printf '<testsuite><testcase name="a"><skipped message="todo"/></testcase><testcase name="b"><skipped/></testcase><testcase name="c"/></testsuite>\n' > "$X"
  printf '<testsuite><testcase name="d"/></testsuite>\n' > d.xml
  run bash "$PROG" report-check "$X" d.xml
  [ "$output" = "progress.sh: 1 marked TODO, or no plain skip, and neither is a pass" ] || { echo "$output"; false; }
}

@test "a test that says it did not fail and was not skipped passes" {
  printf '<testsuite><testcase name="a" failure="" error="0" skipped="false"/></testsuite>\n' > "$X"
  xml_green 1
  # A test that ran has no reason to judge.
  printf '<testsuite><testcase name="a" message="known bug"/></testsuite>\n' > "$X"
  xml_green 1
  # The last tag may end the file with no line end after it.
  printf '<testsuite><testcase name="a"/></testsuite>' > "$X"
  xml_green 1
  # The start of a tag may end a file that was cut.
  printf '<testsuite><testcase name="a"/></testsuite><' > "$X"
  xml_red "it ends before it is closed"
}

@test "report-check names the failed tests, of each report that can be read" {
  mkdir r
  printf '<testsuite><testcase classname="m" name="bad"><failure/></testcase></testsuite>\n' > r/a.xml
  printf '<testsuite>\n' > r/b.xml
  run bash "$PROG" report-check gone.xml r r2
  [ "$status" -eq 1 ]
  [ "$output" = "progress.sh: 1 failed, and the report 'gone.xml' is not there: the command did not write it
failed tests:
m > bad" ] || { echo "$output"; false; }
  rm r/a.xml
  xml_red "the report 'gone.xml' is not there" gone.xml r
}

@test "a failed test is named with its file, and with no path of this machine" {
  # Node calls each test at the top of a file `test`: only the file tells two
  # of them apart.
  t() { printf '<testcase classname="test" name="bad" file="%s"><failure/></testcase>' "$1"; }
  { printf '<testsuites>'
    t "$PWD/a/x &amp; y.test.js"; t "$(pwd -P)/b.test.js"; t c/d.test.js
    t /srv/someone/e.test.js; t 'C:\work\someone\f.test.js'; t file:///srv/someone/g.test.js; t ../someone/h.test.js; t http://localhost:8080/srv/someone/i.test.js; t test
    # Mocha writes the file on the suite. An empty one is none, and the suite
    # beside it has nothing of it.
    printf '<testsuite file="m.js"><testsuite file=""><testcase classname="s" name="in" file=""><failure/></testcase></testsuite><testcase name="own" file="o.js"><failure/></testcase></testsuite>'
    printf '<testsuite><testcase name="none"><failure/></testcase></testsuite></testsuites>\n'; } > "$X"
  run bash "$PROG" report-check "$X"
  [ "$status" -eq 1 ]
  [ "$(sed -n '3,$p' <<<"$output")" = "a/x & y.test.js > test > bad
b.test.js > test > bad
c/d.test.js > test > bad
e.test.js > test > bad
f.test.js > test > bad
g.test.js > test > bad
h.test.js > test > bad
i.test.js > test > bad
test > bad
m.js > s > in
o.js > own
none" ] || { echo "$output"; false; }
}

@test "no folder of this machine is in the line of a failed test, wherever it stands" {
  # The folder is found letter by letter: nothing in it is a pattern.
  local top="$BATS_TEST_TMPDIR/we [x]+(.)&app" home="$BATS_TEST_TMPDIR/ho me" drive=D:
  mkdir "$top" "$home"
  cd "$top"
  f() { printf '<testcase%s><failure/></testcase>' "$(printf ' %s="%s"' "$@" | sed 's/&/\&amp;/g')"; }
  # Braces where an Arabic letter follows: bash 3.2 on macOS takes the first
  # byte of it for a part of the name.
  { printf '<testsuite>'
    f name "$PWD/sub/a.js"; f classname "$PWD/b.js" name b file "$PWD/b.js"; f name "reads $PWD/c.js and $PWD, twice"
    f name "$PWD""lication/d.js here"; f name "cannot open $PWD."; f name "cc -I$PWD/include -L$PWD"; f name "$PWD.old/x"; f name "$PWD-2"; f name "a$PWD"; f name "home is $home."
    f name "تعذر فتح ${PWD}، حاول مرة أخرى"; f name "cannot read “$home/.env”"; f name "无法打开$PWD/a.js文件"; f name "$home/e.js is there"; f classname /srv/agent/other/f.js name f
    f classname file:///srv/agent/other/k.js name k; f file "in $(printf %s "$PWD" | tr / '\\')\\y.js" name y
    f classname "$drive"'\agent\other\g.js' name '\\server\share\h.js'; f name 'GET /api/users'; f name /api/users; f classname 'App\Tests\UserTest' name i
    # Written as numbers, they are read before they are cut.
    printf '<testcase name="&#47;srv&#x2f;agent&#47;j.js"><failure/></testcase><testcase name="k&#10;&#13;&#x1b;[31m&#39;&#x26;lt;"><failure/></testcase>'
    printf '</testsuite>\n'; } > "$X"
  HOME="$home" run bash "$PROG" report-check "$X"
  [ "$status" -eq 1 ]
  [ "$(sed -n '3,$p' <<<"$output")" = "sub/a.js
b.js > b
reads c.js and ., twice
$PWD""lication/d.js here
cannot open ..
cc -Iinclude -L.
$PWD.old/x
$PWD-2
a$PWD
home is ~.
تعذر فتح .، حاول مرة أخرى
cannot read “~/.env”
无法打开a.js文件
~/e.js is there
f.js > f
k.js > k
in y.js > y
g.js > h.js
GET /api/users
/api/users
App\\Tests\\UserTest > i
j.js
k   [31m'&lt;" ] || { echo "$output"; false; }
  # Windows names a folder in a form of its own, in either letter case.
  pwd() { if [ "${1:-}" = -W ]; then printf 'C:/Work/App\n'; else builtin pwd "$@"; fi; }
  export -f pwd
  { printf '<testsuite>'
    f file 'c:\work\APP\sub\a.js' name a; f file 'file:///C:/Work/App/sub/b.js' name b; f name 'in C:\Work\App\c.js too'; f file 'C:\Work\Application\d.js' name d
    printf '</testsuite>\n'; } > "$X"
  run bash "$PROG" report-check "$X"
  [ "$(sed -n '3,$p' <<<"$output")" = "sub/a.js > a
sub/b.js > b
in c.js too
d.js > d" ] || { echo "$output"; false; }
}

@test "a letter that is written as a number is read, whatever its language" {
  # Some tools write each letter that is not English as a number, and a folder
  # may hold one of two bytes, of three and of four.
  local top="$BATS_TEST_TMPDIR/hé無𠮷" home="$BATS_TEST_TMPDIR/مشروع" t="$BATS_TEST_TMPDIR/h&#233;&#x7121;&#134071;" h="$BATS_TEST_TMPDIR/&#1605;&#1588;&#1585;&#1608;&#1593;"
  mkdir "$top" "$home"
  cd "$top"
  { printf '<testsuite>'
    printf '<testcase name="%s"><failure/></testcase>' "$t/x.js" "reads $t/c.js and $h/.env" "&#1578;&#1593;&#1584;&#1585; $t&#1548; h&#233;"
    # One that turns the line around, one that is not seen, and four that are
    # no letters.
    printf '<testcase name="a&#8238;b&#0;c&#xD800;d&#x110000;e&#127;f&#917569;g"><failure/></testcase></testsuite>\n'; } > "$X"
  HOME="$home" run bash "$PROG" report-check "$X"
  [ "$status" -eq 1 ]
  [ "$(sed -n '3,$p' <<<"$output")" = "x.js
reads c.js and ~/.env
تعذر .، hé
a?b?c?d?e f?g" ] || { echo "$output"; false; }
  # Windows asks no letter case of these letters either.
  pwd() { if [ "${1:-}" = -W ]; then printf 'C:/Work/José\n'; else builtin pwd "$@"; fi; }
  export -f pwd
  printf '<testsuite><testcase name="%s"><failure/></testcase></testsuite>\n' 'in c:\work\JOS&#201;\a.js' > "$X"
  run bash "$PROG" report-check "$X"
  [ "$(sed -n '3,$p' <<<"$output")" = "in a.js" ] || { echo "$output"; false; }
}

@test "a top level or a home folder that is the root cuts nothing" {
  printf '<testsuite><testcase name="a / b"><failure/></testcase><testcase name="GET /api/users"><failure/></testcase></testsuite>\n' > "$X"
  local report="${PWD#/}/$X"
  cd /
  HOME=/ run bash "$PROG" report-check "$report"
  [ "$status" -eq 1 ]
  [ "$(sed -n '3,$p' <<<"$output")" = "a / b
GET /api/users" ] || { echo "$output"; false; }
}

@test "a name that ends in a brace is a name where no header says otherwise" {
  # bats prints no header, and its last test may be called so.
  printf '1..2\nok 1 a\nok 2 it reads {\n' > "$T"
  tap_green 2
  printf '1..1\nok 1 it parses # time=1ms {\n' > "$T"
  tap_green 1
  printf 'TAP version 13\nok 1 - it reads {\nok 2 - b\n1..2\n' > "$T"
  tap_green 2
}

@test "report-check needs only bash and awk" {
  local bin="$BATS_TEST_TMPDIR/onlyawk"
  mkdir -p "$bin"
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v awk)" > "$bin/awk"
  chmod +x "$bin/awk"
  printf '<testsuite tests="1"><testcase name="a"/></testsuite>\n' > "$X"
  PATH="$bin" run "$BASH" "$PROG" report-check "$X"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 'report ok: 1 tests, 0 skipped, 0 failed' ] || { echo "$output"; false; }
}

@test "many reports are read as one, and each must be whole" {
  mkdir -p "r/sub"
  printf '<testsuite tests="1"><testcase name="a"/></testsuite>\n' > r/TEST-a.xml
  printf '<testsuite tests="2"><testcase name="b"/><testcase name="c"/></testsuite>\n' > 'r/TEST-b c=1.xml'
  printf 'not a report\n' > r/notes.txt
  printf 'not a report\n' > r/sub/deep.xml
  xml_green 3 r
  says 0 "report ok: 3 tests, 0 skipped, 0 failed" report-check r r/TEST-a.xml ./r//TEST-a.xml
  printf '<testsuite><testcase name="d"><failure/></testcase></testsuite>\n' > r/.TEST-d.xml
  xml_red "1 failed" r
  mv r/.TEST-d.xml r/.xml
  xml_red "1 failed" r
  rm r/.xml
  printf '<testsuites>\n' > r/TEST-c.xml
  xml_red "TEST-c.xml': it ends before it is closed" r
  rm r/*.xml
  xml_red "the folder 'r' holds no .xml file" r
  xml_red "the report 'gone.xml' is not there" gone.xml
}
