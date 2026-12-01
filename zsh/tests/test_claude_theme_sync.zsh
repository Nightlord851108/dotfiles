#!/bin/zsh -f
# Tests for syncing the system theme into Claude Code's ~/.claude.json.
#
# Background: every open shell reacts to the same light/dark switch.  The old
# `jq ... > ~/.claude.json.tmp && mv ...` shared one temp file between shells
# and accepted empty jq output, which left ~/.claude.json empty and broke
# Claude Code.  The sync must never leave the config empty or invalid.
#
# Usage: zsh -f zsh/tests/test_claude_theme_sync.zsh

source ${0:A:h}/helpers.zsh

# Load zshrc, then point HOME at a scratch dir holding a fake Claude config.
# DOTFILES_THEME is set to the opposite theme so that the next
# `_dotfiles_apply_theme $NEW_THEME` has to sync the config.
# The scratch dir is removed when the case process exits, even after `fail`.
setup_fake_home() {  # $1 = JSON for ~/.claude.json
  load_zshrc
  zmodload -F zsh/stat b:zstat
  FAKE_HOME=$(mktemp -d)
  zshexit_functions+=(cleanup_fake_home)
  HOME=$FAKE_HOME
  CONFIG=$HOME/.claude.json
  print -r -- "$1" > $CONFIG
  DOTFILES_THEME=dark
  NEW_THEME=light
}

cleanup_fake_home() { rm -rf $FAKE_HOME }

leftover_files() { local -a f=($HOME/.claude.json?*(N:t)); REPLY=${(j: :)f} }

case_updates_theme_and_keeps_other_keys() {
  setup_fake_home '{"theme":"dark","numStartups":5,"projects":{"a":{"x":1}}}'
  _dotfiles_apply_theme $NEW_THEME
  [[ $(jq -r .theme $CONFIG) == $NEW_THEME ]] || fail "theme should be $NEW_THEME, file: $(<$CONFIG)"
  [[ $(jq -c '{numStartups, projects}' $CONFIG) == '{"numStartups":5,"projects":{"a":{"x":1}}}' ]] ||
    fail "other keys must be kept, file: $(<$CONFIG)"
  leftover_files
  [[ -z $REPLY ]] || fail "temp files left behind: $REPLY"
}

case_skips_rewrite_when_theme_already_set() {
  setup_fake_home '{"theme":"light","numStartups":5}'
  local before=$(zstat +inode $CONFIG)
  _dotfiles_apply_theme $NEW_THEME
  [[ $(zstat +inode $CONFIG) == $before ]] || fail "config was rewritten although .theme was already $NEW_THEME"
}

# Simulates a read that raced with another writer: jq "succeeds" but prints
# nothing.  The old code then moved an empty file over ~/.claude.json.
case_never_replaces_config_with_empty_output() {
  local original='{"theme":"dark","numStartups":5}'
  setup_fake_home $original
  jq() { [[ $1 == -e ]] && return 1; return 0 }
  _dotfiles_apply_theme $NEW_THEME
  unfunction jq
  [[ $(<$CONFIG) == $original ]] || fail "config must stay intact, got: '$(<$CONFIG)'"
  leftover_files
  [[ -z $REPLY ]] || fail "temp files left behind: $REPLY"
}

# Many shells react to the same theme switch within a short time.  Their timers
# are not aligned, so starts are staggered by a few ms; the config is about as
# large as a real one (~500 KB) so that jq is slow enough to overlap.
case_concurrent_shells_never_corrupt_config() {
  integer n_projects=12000
  setup_fake_home "$(jq -nc --argjson n $n_projects '{theme: "dark", numStartups: 5,
    projects: ([range(0; $n)] | map({key: "p\(.)", value: {history: ["text \(.)", "more"]}}) | from_entries)}')"
  local go=$FAKE_HOME/go target other round i
  for round in {1..10}; do
    if (( round % 2 )); then target=light other=dark; else target=dark other=light; fi
    for i in {0..15}; do
      ( DOTFILES_THEME=$other
        while [[ ! -e $go ]]; do :; done
        sleep $(printf '%.3f' $(( i * 0.005 )))
        _dotfiles_apply_theme $target ) >/dev/null 2>&1 &
    done
    : > $go
    wait
    rm -f $go
    [[ -s $CONFIG ]] || fail "round $round: config is empty"
    jq -e 'type == "object"' $CONFIG >/dev/null 2>&1 || fail "round $round: config is not valid JSON ($(wc -c < $CONFIG) bytes)"
    [[ $(jq -r .theme $CONFIG) == $target ]] || fail "round $round: theme should be $target, got $(jq -r .theme $CONFIG)"
    [[ $(jq '.projects | length' $CONFIG) == $n_projects ]] || fail "round $round: projects were lost"
    leftover_files
    [[ -z $REPLY ]] || fail "round $round: temp files left behind: $REPLY"
  done
}

run_cases "$@"
