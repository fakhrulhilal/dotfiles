#!/bin/sh
# Completion is optional: always exits 0, so it never fails the mise install that calls it.
#   completion.sh [--shell zsh|bash] <command> '<generator>'        {shell}: zsh|bash, {file}: _<command>|<command>.bash
#   completion.sh [--shell zsh|bash] <command> --from-help [<depth>] depth > 1 also runs `<command> <subcommand> --help`
#   completion.sh [--shell zsh|bash] <command> --cli-schema          from `<command> cli-schema --format kdl` (csharp:*)
#   completion.sh --queued                                           finish the jobs above that lacked usage or bun
queue="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/completion"
if [ "$1" = "--queued" ]; then
  command -v usage >/dev/null || exit 0
  for job in "$queue"/*; do
    [ -f "$job" ] || continue
    read -r generator depth shells < "$job"
    rm -f "$job"
    sh "$0" --shell "$shells" "${job##*/}" "$generator" "$depth"
  done
  exit 0
fi

shells="zsh bash"
if [ "$1" = "--shell" ]; then
  shells="$2"
  shift 2
fi
command="$1"
generator="$2"
depth="${3:-1}"
if [ -z "$command" ] || [ -z "$generator" ]; then
  echo "Warning: usage: completion.sh [--shell zsh|bash] <command> <generator>|--from-help [<depth>]|--cli-schema" >&2
  exit 0
fi

# usage completes file names itself: case-sensitively and without expanding $VAR, so hand those back to the shell
use_shell_files() {
  if [ "$1" = "bash" ]; then
    sed 's/-o bashdefault/-o bashdefault -o default/'
    return
  fi
  while IFS= read -r line; do
    case "$line" in *'(( needs_menu )) &&'*) cat <<'ZSH' ;; esac
  local candidate not_file=
  for candidate in "${values[@]}"; do
    [[ -e "${candidate/#\~/$HOME}" ]] || { not_file=1; break; }
  done
  if [[ "${words[CURRENT]}" != -* && -z "$not_file" ]]; then
    setopt localoptions "${_comp_options[@]}"
    _files
    return
  fi
ZSH
    printf '%s\n' "$line"
  done
}

work_dir="$(mktemp -d)" || exit 0
trap 'rm -rf "$work_dir"' EXIT

print_spec() {
  case "$generator" in
    --from-help) bun run "$DOT_HOME/js/help-to-usage.ts" "$command" "$depth" ;;
    --cli-schema) "$command" cli-schema --format kdl ;;
  esac
}

case "$generator" in --from-help | --cli-schema)
  if ! command -v usage >/dev/null || { [ "$generator" = "--from-help" ] && ! command -v bun >/dev/null; }; then
    mkdir -p "$queue" && echo "$generator $depth $shells" > "$queue/$command"
    exit 0
  fi
  if ! print_spec > "$work_dir/spec.kdl" </dev/null; then
    echo "Warning: can't get a usage spec of $command with $generator" >&2
    exit 0
  fi
  generator="usage generate completion {shell} $command --file '$work_dir/spec.kdl'"
  from_spec=1
  ;;
esac

for shell in $shells; do
  case "$shell" in
    zsh) target="$HOME/.local/share/zsh/completion/_$command" file="_$command" ;;
    bash) target="$HOME/.local/share/bash-completion/completions/$command" file="$command.bash" ;;
    *) continue ;;
  esac
  mkdir -p "${target%/*}" || continue

  script="$work_dir/$shell"
  # some generators pick the shell from $SHELL
  SHELL="/bin/$shell" sh -c "$(printf '%s\n' "$generator" | sed "s/{shell}/$shell/g; s/{file}/$file/g")" \
    > "$script" </dev/null
  if [ $? -ne 0 ] || [ ! -s "$script" ]; then
    echo "Warning: no $shell completion for $command" >&2
    continue
  fi

  if [ -n "$from_spec" ]; then
    use_shell_files "$shell" < "$script" > "$script.files"
    script="$script.files"
  fi
  if [ "$shell" = "zsh" ]; then
    # compinit needs #compdef on the first line. A script that only registers its completer when loaded would ignore
    # the first Tab, so the last line hands that Tab over to whatever got registered.
    {
      head -n 1 "$script" | grep -q '^#compdef' || echo "#compdef $command"
      cat "$script"
      # keep the exit code: on failure zsh retries with the next matcher-list entry, e.g. case-insensitively
      printf '\nlocal ret=$?\n[ "${_comps[%s]}" = "_%s" ] || { eval "${_comps[%s]}"; ret=$?; }\nreturn $ret\n' \
        "$command" "$command" "$command"
    } > "$script.zsh"
    script="$script.zsh"
  fi
  rm -f "$target" # may be a link into this repo
  cp "$script" "$target"
done
exit 0
