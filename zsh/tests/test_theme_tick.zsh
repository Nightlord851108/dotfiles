#!/bin/zsh -f
# Tests for the sched-based theme / clock ticker in zsh/zshrc.
#
# Background: the old implementation used `TMOUT=1` + `TRAPALRM`, which runs
# shell code from a signal handler every second and randomly crashes zsh
# (malloc double free in endparamscope).  The ticker must instead be driven by
# `sched`, which only runs at safe points (before a prompt / while zle waits).
#
# Usage: zsh -f zsh/tests/test_theme_tick.zsh
#        ZSH_BIN=/opt/homebrew/bin/zsh zsh -f zsh/tests/test_theme_tick.zsh

SELF=${0:A}
ZSHRC=${SELF:h:h}/zshrc
ZSH_BIN=${ZSH_BIN:-/bin/zsh}

fail() { print -r -- "    assertion failed: $*"; exit 1 }

load_zshrc() { source $ZSHRC >/dev/null 2>&1 }

tick_event_count() { REPLY=${#${(M)zsh_scheduled_events:#*:_dotfiles_tick}} }

# A shell that was started with the old zshrc and then runs `sz` must end up
# without the signal-based timer.
case_no_signal_timer_after_upgrade() {
  TMOUT=1
  TRAPALRM() { : }
  load_zshrc
  (( ${+TMOUT} )) && fail "TMOUT should be unset, got '$TMOUT'"
  (( $+functions[TRAPALRM] )) && fail "TRAPALRM should not be defined (body: ${functions[TRAPALRM]})"
  return 0
}

# Re-sourcing zshrc (`sz`) must not start a second ticker chain.
case_single_tick_scheduled_even_when_sourced_twice() {
  load_zshrc
  tick_event_count
  (( REPLY == 1 )) || fail "expected 1 scheduled _dotfiles_tick after first load, got $REPLY"
  load_zshrc
  tick_event_count
  (( REPLY == 1 )) || fail "expected 1 scheduled _dotfiles_tick after second load, got $REPLY"
}

case_tick_follows_theme_and_redraws_only_when_needed() {
  load_zshrc

  # Keep _dotfiles_apply_theme away from the real ~/.claude.json.
  local tmp_home=$(mktemp -d)
  HOME=$tmp_home
  trap "rm -rf ${(q)tmp_home}" EXIT

  # Avoid a minute boundary between two ticks.
  while (( EPOCHSECONDS % 60 >= 58 )); do sleep 1; done

  MOCK_THEME=$DOTFILES_THEME
  defaults() { [[ $MOCK_THEME == dark ]] }
  zle_active=1
  typeset -ga zle_calls
  zle() {
    if (( $# == 0 )); then (( zle_active )); return; fi
    zle_calls+=("$*")
  }

  local before
  tick_event_count; before=$REPLY
  zle_calls=()
  _dotfiles_tick
  tick_event_count
  (( REPLY == before + 1 )) || fail "tick should schedule exactly one follow-up (before=$before after=$REPLY)"
  [[ ${zle_calls[*]} == .reset-prompt ]] || fail "first tick should redraw once, zle calls: (${zle_calls[*]})"

  zle_calls=()
  _dotfiles_tick
  (( ${#zle_calls} == 0 )) || fail "same minute + same theme should not redraw, zle calls: (${zle_calls[*]})"

  if [[ $DOTFILES_THEME == dark ]]; then MOCK_THEME=light; else MOCK_THEME=dark; fi
  zle_calls=()
  _dotfiles_tick
  [[ $DOTFILES_THEME == $MOCK_THEME ]] || fail "DOTFILES_THEME should follow the system ($MOCK_THEME), got $DOTFILES_THEME"
  [[ ${zle_calls[*]} == .reset-prompt ]] || fail "theme change should redraw once, zle calls: (${zle_calls[*]})"

  _dotfiles_last_minute=0
  zle_calls=()
  _dotfiles_tick
  [[ ${zle_calls[*]} == .reset-prompt ]] || fail "minute change should redraw once, zle calls: (${zle_calls[*]})"

  zle_active=0
  _dotfiles_last_minute=0
  zle_calls=()
  _dotfiles_tick
  (( ${#zle_calls} == 0 )) || fail "no widget call expected while zle is inactive, zle calls: (${zle_calls[*]})"
}

# sched runs the tick at top level, so its return status becomes the user's $?.
# The tick must hand back whatever $? was before it ran (TRAPALRM did this too).
case_tick_preserves_exit_status() {
  load_zshrc

  local tmp_home=$(mktemp -d)
  HOME=$tmp_home
  trap "rm -rf ${(q)tmp_home}" EXIT

  defaults() { [[ $DOTFILES_THEME == dark ]] }  # theme never changes
  zle_active=0
  zle() { if (( $# == 0 )); then (( zle_active )); return; fi }
  return_with() { return $1 }

  local st label
  for label zle_active _dotfiles_last_minute in \
      "redraw, zle inactive" 0 0 \
      "redraw, zle active"   1 0 \
      "no redraw"            1 $(( EPOCHSECONDS / 60 )); do
    return_with 3
    _dotfiles_tick
    st=$?
    (( st == 3 )) || fail "$label: tick must preserve the previous \$? (expected 3, got $st)"
  done
}

if [[ $1 == --case ]]; then
  $2
  exit $?
fi

integer failures=0
for c in ${(ok)functions[(I)case_*]}; do
  if out=$($ZSH_BIN -f $SELF --case $c 2>&1); then
    print -r -- "PASS $c"
  else
    print -r -- "FAIL $c"
    print -r -- "$out"
    (( failures++ ))
  fi
done
print -r -- "---- $failures failure(s)"
(( failures == 0 ))
