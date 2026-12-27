# phases.sh - the rules of each phase, handed out when the phase is reached.
# shellcheck shell=bash
# Sourced by progress.sh, never run. It needs PHASES, SCRIPT_DIR, die and
# phase_known from there, and no program but awk.
#
# Claude Code keeps the first 5,000 tokens of a skill when it shortens a long
# conversation. A run that had read all its rules at the start then went on
# without those of the phases still to come. So the skill holds what binds every
# phase, each phase has a page in skills/pipeline/phases/, and phase-start prints
# it. A page holds these marks, each alone on its line, and none is printed:
#   <!-- share <name> -->  and  <!-- /share -->
#       around a rule that another phase stands on too. RULES_WITH says which.
#   <!-- end -->
#       the page's last line, so a page cut short is told from a whole one.

# RULES_WITH — <phase>:<phase>/<name>,... — what comes with a phase's own page.
# The one rule and never the whole page: J with all of F.5 could take the
# baseline again, and K with all of L could push. rules.bats holds, for each
# phase, words that must arrive and words that never may.
RULES_WITH='F.5:G/ask
I:H.5/late,H.7/change
J:F.5/nosuite,F.5/cite,H.5/late
K:J/carry,L/show,L/guide
L:J/carry
M:J/classify,L/guide
N:F.5/nosuite,F.5/cite,J/evidence,J/classify,J/carry,L/guide
DONE:L/guide'

# RULES_FIRST — the phases that act before they are recorded: pre-flight and A
# run with no state file, B makes it, and DONE rebuilds the guide before it
# closes the run. Those read `rules` first, so phase-start does not repeat them.
# shellcheck disable=SC2034 # read by progress.sh's phase-start
RULES_FIRST=' preflight A B DONE '

# PLUGIN_ROOT — the plugin's folder as this script was called by, which is what
# Claude Code put for ${CLAUDE_PLUGIN_ROOT} in the skill: on Windows a tool that
# is no shell reads C:\... and not /c/.... A relative call gives the real folder.
plugin_root() {
  local src="${BASH_SOURCE[0]}"
  case "$src" in
    /*/scripts/phases.sh|[A-Za-z]:*/scripts/phases.sh) PLUGIN_ROOT="${src%/scripts/phases.sh}" ;;
    *) PLUGIN_ROOT="${SCRIPT_DIR%/*}" ;;
  esac
}

# RULES_AWK prints the pages it is given, in order. Before each file its
# operands set `page`, the name a fault is told by, `from`, the phase it is of,
# and `want`, the shared rule asked for, or nothing for the whole page. A fault
# is the last line it prints, with status 3: the caller prints nothing then. The
# folder comes through the environment, where no character in it is read.
# shellcheck disable=SC2016 # an awk program: its $ names are awk's
RULES_AWK='
  function bad(why) { print cur " " why; fault = 1; exit 3 }
  function shut() {
    if (open != "") bad("opens the shared rule " open " and does not end it")
    if (!ended) bad("does not reach its end mark, so a part of it may be lost")
    if (cw != "" && !found) bad("holds no shared rule named " cw)
  }
  function put(l,   i) {
    while ((i = index(l, "${CLAUDE_PLUGIN_ROOT}")) > 0) {
      printf "%s%s", substr(l, 1, i - 1), ENVIRON["RULES_ROOT"]
      l = substr(l, i + 21)
    }
    print l
  }
  FNR == 1 {
    if (seen++) { shut(); print "" }
    cur = page; cw = want; ended = 0; open = ""; found = 0; said = 0; split("", names)
  }
  { sub(/\r$/, "") }
  ended { bad("goes on after its end mark") }
  $0 == "<!-- end -->" { if (!said) bad("holds no rule"); ended = 1; next }
  $0 == "<!-- /share -->" {
    if (open == "") bad("ends a shared rule it did not open")
    if (!inside) bad("holds the shared rule " open " with nothing in it")
    open = ""; next
  }
  /^<!-- share [a-z]+ -->$/ {
    if (open != "") bad("opens the shared rule " $3 " inside " open)
    if ($3 in names) bad("holds the shared rule " $3 " twice")
    names[$3] = 1; open = $3; inside = 0
    if (open == cw) { found = 1; print "From " from ", and it holds here too:"; print "" }
    next
  }
  /^<!--/ { bad("holds a mark that is none of its marks: " $0) }
  /[^ \t]/ { said = 1; inside = 1 }
  cw == "" || open == cw { put($0) }
  END { if (!fault) shut(); if (fault) exit 3 }'

# rules_read <phase>... — sets RULES_TEXT to the rules of the phases, each with
# what comes with it, or stops. It writes nothing, so phase-start asks it before
# it records the phase: a run never works in a phase whose rules it lacks.
rules_read() {
  local p w row d="$SCRIPT_DIR/../skills/pipeline/phases" with args=()
  for p in "$@"; do
    # shellcheck disable=SC2153 # the list is in progress.sh, which reads this file
    phase_known "$p" || die "unknown phase '$p' (legal:${PHASES% })"
    args+=("page=$p.md" "from=$p" want= "$d/$p.md")
    with=''
    while IFS= read -r row; do
      if [ "${row%%:*}" = "$p" ]; then with="${row#*:}"; fi
    done <<EOF
$RULES_WITH
EOF
    while [ -n "$with" ]; do
      w="${with%%,*}"
      if [ "$w" = "$with" ]; then with=''; else with="${with#*,}"; fi
      args+=("page=${w%/*}.md" "from=${w%/*}" "want=${w#*/}" "$d/${w%/*}.md")
    done
  done
  for w in "${args[@]}"; do
    case "$w" in page=*|from=*|want=*) continue ;; esac
    { [ -f "$w" ] && [ -r "$w" ] && [ -s "$w" ]; } || die "the rules of $* cannot be read: ${w##*/} is missing, empty or not readable in the plugin's skills/pipeline/phases folder. Nothing is recorded. Install the plugin again, then go on"
  done
  RULES_TEXT="$(RULES_ROOT="$PLUGIN_ROOT" awk "$RULES_AWK" "${args[@]}")" \
    || die "the rules of $* cannot be read: ${RULES_TEXT##*$'\n'}. Nothing is recorded. Install the plugin again, then go on"
}

# rules_back <phase>... — the last line of a print: how to get the rules again.
# Quoted so that a shell reads the folder's name and nothing else.
rules_back() {
  local path="$PLUGIN_ROOT/scripts/progress.sh" rest q="'" out=''
  case "$path" in
    *[\$\`\"]*)
      rest="$path"
      while case "$rest" in *"$q"*) true ;; *) false ;; esac; do
        out="$out${rest%%"$q"*}'\\''"; rest="${rest#*"$q"}"
      done
      path="'$out$rest'" ;;
    *) path="\"$path\"" ;;
  esac
  printf 'If these rules leave your view, print them again before you act: bash %s rules %s\n' "$path" "$*"
}

# rules <phase>... [flags] — the rules, for a phase not recorded yet or to read
# again. Pre-flight and A run before there is a state file, so the line that says
# where the run is comes from here: C is then the first planned stop.
cmd_rules() {
  local phases=()
  while [ $# -gt 0 ]; do
    case "$1" in --*) break ;; esac
    phases+=("$1"); shift
  done
  [ "${#phases[@]}" -gt 0 ] || die "usage: rules <phase>... [--auto] [--auto-release] [--until <phase>] [--dry-run]"
  where_flags "$@" || die "rules takes --auto, --auto-release, --until <phase> and --dry-run after the phases"
  set -- "${phases[@]}"
  rules_read "$@"
  case "$1" in preflight|A) where_line "$1" C G K L; printf '%s\n\n' "$WHERE" ;; esac
  printf '%s\n\n' "$RULES_TEXT"
  rules_back "$@"
}

plugin_root
