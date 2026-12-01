# Shared harness for zsh/tests/test_*.zsh.
#
# A test file sources this, defines `case_*` functions, then calls
# `run_cases "$@"`.  Every case runs in its own fresh `$ZSH_BIN -f` process,
# so cases cannot leak state into each other.

ZSHRC=${${(%):-%x}:A:h:h}/zshrc
ZSH_BIN=${ZSH_BIN:-/bin/zsh}
TEST_FILE=${ZSH_ARGZERO:A}

fail() { print -r -- "    assertion failed: $*"; exit 1 }

load_zshrc() { source $ZSHRC >/dev/null 2>&1 }

run_cases() {
  if [[ $1 == --case ]]; then
    $2
    exit $?
  fi

  local c out
  integer failures=0
  for c in ${(ok)functions[(I)case_*]}; do
    if out=$($ZSH_BIN -f $TEST_FILE --case $c 2>&1); then
      print -r -- "PASS $c"
    else
      print -r -- "FAIL $c"
      print -r -- "$out"
      (( failures++ ))
    fi
  done
  print -r -- "---- $failures failure(s)"
  (( failures == 0 ))
}
