# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
# 
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
# 
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.

# Variables that turn parts of this script off. Set any of them to a nonempty value.
#   ITERM2_SQUELCH_MARK            Don't mark where the prompt starts (OSC 133;A), for a prompt
#                                  that marks itself.
#   ITERM2_SQUELCH_PS2_MARK        Don't mark continuation prompts (PS2).
#   ITERM2_SQUELCH_RPROMPT_MARK    Don't mark the right prompt (RPROMPT and RPS2).
#   ITERM2_SQUELCH_COMMAND_MARKS   Don't mark where a command's output starts and ends (OSC 133;C
#                                  and D), for a theme that sends them itself. The prompt
#                                  marks then carry no aid, so iTerm2 can't tell a redrawn
#                                  prompt from a new one, and the auto composer drops text you
#                                  haven't sent when the prompt is redrawn.
#   ITERM2_SQUELCH_KEY_BINDINGS    Don't bind Option-Left and Option-Right to word movement.
# ITERM2_SQUELCH_KEY_BINDINGS takes effect if set before the first prompt, as in .zshrc. The
# others take effect at the next prompt.

# Clone Session's token (see below) is taken out of the environment first, so a command doesn't
# get it even when the rest of this script doesn't load.
# One that came in the environment is another shell's.
[[ "${parameters[__iterm2_clone_token]-}" != *export* ]] || unset __iterm2_clone_token
if [[ -z "${__iterm2_clone_token-}" && -n "${ITERM2_CLONE_TOKEN-}" ]]; then
  typeset -gH __iterm2_clone_token="$ITERM2_CLONE_TOKEN"
  typeset +x __iterm2_clone_token
fi
unset ITERM2_CLONE_TOKEN

if [[ -o interactive ]]; then
  # Don't run in IDE terminals. TERM_PROGRAM is set by the local terminal but not
  # forwarded over SSH. LC_TERMINAL is set by iTerm2 and may be forwarded over SSH.
  # Inside tmux (TERM=tmux*, or $TMUX set when tmux uses a screen* TERM), tmux Integration passes
  # the escape codes on intact and plain tmux discards them, so this loads; TERM=tmux* also reaches
  # a host sshed to from a tmux pane. So does TERM=screen-256color, which many tmux users set.
  # Other screen* TERMs without $TMUX are screen, or tmux beyond an ssh hop, and are skipped. ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX forces it on. In tmux,
  # TERM_PROGRAM is tmux's own.
  if [[ -n "${ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX-}" || -n "${TMUX-}" || "${TERM-}" != screen* || "${TERM-}" = screen-256color ]] &&
     [[ -z "${TERM_PROGRAM-}" || "${TERM_PROGRAM-}" = "iTerm.app" || "${LC_TERMINAL-}" = "iTerm2" ||
        ( "${TERM_PROGRAM-}" = "tmux" && ( -n "${TMUX-}" || "${TERM-}" = tmux* ) ) ]] &&
     [[ "${ITERM_SHELL_INTEGRATION_INSTALLED-}" = "" && "$TERM" != linux && "$TERM" != dumb ]]; then
    ITERM_SHELL_INTEGRATION_INSTALLED=Yes
    ITERM2_SHOULD_DECORATE_PROMPT="1"

    # OSC 133 aid: per-command identifier the receiver uses to target a
    # specific mark for D-by-aid (and cascade-close when an outer command
    # like ssh dies before its inner remote shell's D arrives). The salt
    # is rolled once at shell-source time; the counter increments per
    # prompt cycle in iterm2_precmd.
    typeset -g ITERM2_AID_SALT="${RANDOM}${RANDOM}"
    typeset -gi ITERM2_AID_COUNTER=0
    # Pre-seeded so emissions before the first iterm2_precmd (e.g.
    # iterm2_print_state_data at install time) have a defined aid value
    # rather than the empty string.
    typeset -g ITERM2_CURRENT_AID="${ITERM2_AID_SALT}-0"

    # Indicates start of command output. Runs just before command executes.
    iterm2_before_cmd_executes() {
      [[ -z "${ITERM2_SQUELCH_COMMAND_MARKS-}" ]] || return 0
      if [ "$TERM_PROGRAM" = "iTerm.app" ]; then
        printf "\033]133;C;aid=%s\r\007" "$ITERM2_CURRENT_AID"
      else
        printf "\033]133;C;aid=%s\007" "$ITERM2_CURRENT_AID"
      fi
    }

    iterm2_set_user_var() {
      printf "\033]1337;SetUserVar=%s=%s\007" "$1" $(printf "%s" "$2" | base64 | tr -d '\n')
    }

    # Users can write their own version of this method. It should call
    # iterm2_set_user_var but not produce any other output.
    # e.g., iterm2_set_user_var currentDirectory $PWD
    # Accessible in iTerm2 (in a badge now, elsewhere in the future) as
    # \(user.currentDirectory).
    whence -v iterm2_print_user_vars > /dev/null 2>&1
    if [ $? -ne 0 ]; then
      iterm2_print_user_vars() {
          true
      }
    fi

    # Percent-encode $1 per RFC 3986, preserving unreserved characters and the path
    # separator. nomultibyte + LC_ALL=C force byte-wise iteration so each UTF-8 byte
    # is encoded individually (matching how the receiver decodes it). Stores the
    # result in the global _iterm2_encoded_path rather than printing it, so the
    # caller reads a variable instead of forking a command substitution per prompt.
    iterm2_encode_path() {
      emulate -L zsh
      setopt nomultibyte
      local _iterm2_path="$1"
      local _iterm2_i _iterm2_ch _iterm2_hexch _iterm2_out=""
      local LC_ALL=C
      for (( _iterm2_i = 1; _iterm2_i <= ${#_iterm2_path}; ++_iterm2_i )); do
        _iterm2_ch="${_iterm2_path[_iterm2_i]}"
        if [[ "$_iterm2_ch" == [/._~A-Za-z0-9-] ]]; then
          _iterm2_out+="$_iterm2_ch"
        else
          printf -v _iterm2_hexch '%02X' "$(( #_iterm2_ch & 0xFF ))"
          _iterm2_out+="%$_iterm2_hexch"
        fi
      done
      _iterm2_encoded_path="$_iterm2_out"
    }

    iterm2_print_state_data() {
      local _iterm2_hostname="${iterm2_hostname-}"
      if [ -z "${iterm2_hostname:-}" ]; then
        _iterm2_hostname=$(hostname -f 2>/dev/null)
      fi
      # Sanitize the authority: a username or hostname with a URL-structural
      # character (/, ?, #, or whitespace) would silently restructure the URL -
      # recording the wrong directory, or (since the machineID query still parses)
      # poisoning localhost detection with a truncated host. Keep only a safe set so
      # a malformed label degrades to a clean name. The username keeps @ (an AD
      # login like alice@corp.com survives, since URL parsers split on the LAST @).
      local _iterm2_user="${USER//[^A-Za-z0-9._@-]/}"
      _iterm2_hostname="${_iterm2_hostname//[^A-Za-z0-9._-]/}"
      # OSC 7: report username, hostname, and working directory as a single file
      # URL. This supersedes the older 1337;RemoteHost and 1337;CurrentDir codes.
      local _iterm2_encoded_path=""
      iterm2_encode_path "$PWD"
      # Append the machine identity (computed once at source time, see below).
      local _iterm2_url="file://${_iterm2_user}@${_iterm2_hostname}${_iterm2_encoded_path}?machineID=${_iterm2_machine_id}"
      printf "\033]7;%s\007" "$_iterm2_url"
      iterm2_print_user_vars
    }

    # Report return code of command; runs after command finishes but before prompt.
    # Uses the OLD aid (the one in effect for the just-finished command). The
    # counter increments AFTER this call so the new A/B/C cycle starts fresh.
    iterm2_after_cmd_executes() {
      if [[ -z "${ITERM2_SQUELCH_COMMAND_MARKS-}" ]]; then
        printf "\033]133;D;%s;aid=%s\007" "$1" "$ITERM2_CURRENT_AID"
      fi
      iterm2_print_state_data
    }

    # The aid parameter of a prompt mark. Left off when the integration doesn't
    # send D: an aid that no D closes would make iTerm2 treat every later command
    # as part of this one.
    iterm2_print_aid() {
      [[ -n "${ITERM2_SQUELCH_COMMAND_MARKS-}" ]] || printf ";aid=%s" "$ITERM2_CURRENT_AID"
    }

    # Mark start of prompt
    iterm2_prompt_mark() {
      printf "\033]133;A"; iterm2_print_aid; printf "\007"
    }

    # Mark start of a PS2 continuation prompt (Semantic Prompt k=s — non-editable
    # secondary). Receiver-side (iTerm2 r600+) treats this as a non-mark-creating
    # signal that paste-helpers can use to advance past PS2 lines (issue 5749) and
    # that records the PS2 prefix cells as an excluded subrange on the active
    # primary mark, so selection / share / AI consumers can subtract them.
    iterm2_ps2_mark() {
      printf "\033]133;A;k=s"; iterm2_print_aid; printf "\007"
    }

    # Mark start of a right prompt (RPROMPT or RPS2; Semantic Prompt k=r). The
    # receiver records the right prompt's cells as an excluded subrange on the
    # active primary mark, so they aren't saved as part of the command, and drops
    # the subrange if zsh later erases the right prompt or draws the command over
    # it.
    iterm2_right_prompt_mark() {
      printf "\033]133;P;k=r"; iterm2_print_aid; printf "\007"
    }

    # Mark end of prompt
    iterm2_prompt_end() {
      printf "\033]133;B"; iterm2_print_aid; printf "\007"
    }

    # There are three possible paths in life.
    #
    # 1) A command is entered at the prompt and you press return.
    #    The following steps happen:
    #    * iterm2_preexec is invoked
    #      * PS1 is set to ITERM2_PRECMD_PS1
    #      * ITERM2_SHOULD_DECORATE_PROMPT is set to 1
    #    * The command executes (possibly reading or modifying PS1)
    #    * iterm2_precmd is invoked, then the other precmd hooks, then iterm2_precmd_decorate_prompt
    #      * ITERM2_PRECMD_PS1 is set to PS1 (as modified by command execution and the hooks)
    #      * PS1 gets our escape sequences added to it
    #    * zsh displays your prompt
    #    * You start entering a command
    #
    # 2) You press ^C while entering a command at the prompt.
    #    The following steps happen:
    #    * (iterm2_preexec is NOT invoked)
    #    * iterm2_precmd and iterm2_precmd_decorate_prompt are invoked
    #      * iterm2_before_cmd_executes is called since we detected that iterm2_preexec was not run
    #      * (ITERM2_PRECMD_PS1 and PS1 are not messed with, since PS1 already has our escape
    #        sequences and ITERM2_PRECMD_PS1 already has PS1's original value)
    #    * zsh displays your prompt
    #    * You start entering a command
    #
    # 3) A new shell is born.
    #    * PS1 has some initial value, either zsh's default or a value set before this script is sourced.
    #    * iterm2_precmd and iterm2_precmd_decorate_prompt are invoked
    #      * ITERM2_SHOULD_DECORATE_PROMPT is initialized to 1
    #      * ITERM2_PRECMD_PS1 is set to the initial value of PS1
    #      * PS1 gets our escape sequences added to it
    #    * Your prompt is shown and you may begin entering a command.
    #
    # Invariants:
    # * ITERM2_SHOULD_DECORATE_PROMPT is 1 during and just after command execution, and "" while the prompt is
    #   shown and until you enter a command and press return.
    # * PS1 does not have our escape sequences during command execution
    # * After the command executes but before a new one begins, PS1 has escape sequences and
    #   ITERM2_PRECMD_PS1 has PS1's original value.
    iterm2_decorate_prompt() {
      # This should be a raw PS1 without iTerm2's stuff. It could be changed during command
      # execution.
      ITERM2_PRECMD_PS1="$PS1"
      ITERM2_PRECMD_PS2="$PS2"
      ITERM2_SHOULD_DECORATE_PROMPT=""

      # Add our escape sequences just before the prompt is shown.
      # Use ITERM2_SQUELCH_MARK for people who can't modify PS1 directly, like powerlevel9k users.
      # This is gross but I had a heck of a time writing a correct if statetment for zsh 5.0.2.
      local PREFIX=""
      if [[ $PS1 == *"$(iterm2_prompt_mark)"* ]]; then
        PREFIX=""
      elif [[ "${ITERM2_SQUELCH_MARK-}" != "" ]]; then
        PREFIX=""
      else
        PREFIX="%{$(iterm2_prompt_mark)%}"
      fi
      PS1="$PREFIX$PS1%{$(iterm2_prompt_end)%}"
      ITERM2_DECORATED_PS1="$PS1"

      # Wrap PS2 with k=s so the receiver can subtract the PS2 prefix cells from
      # the typed-command region and so paste-helpers can advance past PS2 lines.
      # Skip if PS2 already contains our mark (user re-sourced this script) or if
      # the user has opted out via ITERM2_SQUELCH_PS2_MARK. The wrap is idempotent
      # in steady state because iterm2_preexec restores PS2 from
      # ITERM2_PRECMD_PS2 before the next cycle.
      if [[ $PS2 != *"$(iterm2_ps2_mark)"* ]] && [[ "${ITERM2_SQUELCH_PS2_MARK-}" == "" ]]; then
        PS2="%{$(iterm2_ps2_mark)%}$PS2%{$(iterm2_prompt_end)%}"
      fi
      ITERM2_DECORATED_PS2="$PS2"

      iterm2_decorate_right_prompts
    }

    # Put the right prompts back to their raw values, but only if they still
    # hold what iterm2_decorate_right_prompts made of them. Anything else was
    # set since then by the user or a plugin (e.g., an async theme updating
    # RPROMPT from a zle callback) and is left alone.
    iterm2_undecorate_right_prompts() {
      if [[ "${RPROMPT-}" == "${ITERM2_DECORATED_RPROMPT-}" ]]; then
        RPROMPT="${ITERM2_PRECMD_RPROMPT-}"
      fi
      if [[ "${RPS2-}" == "${ITERM2_DECORATED_RPS2-}" ]]; then
        RPS2="${ITERM2_PRECMD_RPS2-}"
      fi
    }

    # Wrap the right prompts with k=r, saving their raw values for
    # iterm2_preexec to restore. Skip an empty one, since there is nothing to
    # mark, and one that already contains a 133;P mark, since a second, nested
    # mark would confuse the receiver. That guards against a theme that marks
    # its own right prompt (as some do for Warp) or a mark added by hand.
    # ITERM2_SQUELCH_RPROMPT_MARK opts out.
    iterm2_decorate_right_prompts() {
      # After ^C, iterm2_preexec didn't run, so the right prompts may still be
      # wrapped from the previous prompt. Start from their raw values.
      iterm2_undecorate_right_prompts
      ITERM2_PRECMD_RPROMPT="${RPROMPT-}"
      ITERM2_PRECMD_RPS2="${RPS2-}"
      if [[ "${ITERM2_SQUELCH_RPROMPT_MARK-}" == "" ]]; then
        if [[ -n "${RPROMPT-}" && $RPROMPT != *"133;P"* ]]; then
          RPROMPT="%{$(iterm2_right_prompt_mark)%}$RPROMPT%{$(iterm2_prompt_end)%}"
        fi
        if [[ -n "${RPS2-}" && $RPS2 != *"133;P"* ]]; then
          RPS2="%{$(iterm2_right_prompt_mark)%}$RPS2%{$(iterm2_prompt_end)%}"
        fi
      fi
      ITERM2_DECORATED_RPROMPT="${RPROMPT-}"
      ITERM2_DECORATED_RPS2="${RPS2-}"
    }

    # Install Shell Integration & Utilities used to alias it2ssh to a copy in .iterm2, which
    # hides the newer it2ssh iTerm2 puts on PATH. Remove that alias, and only that alias, when
    # the it2ssh PATH finds first is the one inside iTerm2's app bundle. Done at the first
    # prompt because the installer appended the alias after this script.
    iterm2_drop_stale_it2ssh_alias() {
      [[ "${aliases[it2ssh]-}" == */.iterm2/it2ssh ]] || return 0
      local found
      found="$(whence -p it2ssh)" || return 0
      [[ "$found" == */Contents/Resources/utilities/it2ssh ]] && unalias it2ssh
      return 0
    }

    # `it2 clone` opened this shell to pick up where another left off. ITERM2_CLONE_STATE holds
    # single-quoted words in base64 (with - and _ for + and /, unpadded): the other shell's
    # directory, then NAME=VALUE for each of its exported variables, or a bare NAME for one to unset
    # (Clone Session sends only what changed since the other shell started). It's taken out of the
    # environment now, so nothing started later gets it. It's loaded by a hook at the front of
    # precmd_functions, once: after the startup files, which an automatic install runs after
    # this (it's sourced from .zshenv), so they don't override it, and before a theme's hook
    # builds the first prompt. Variables that belong to a session, a connection or a terminal
    # aren't taken. A Python virtual environment is activated again, so deactivate and its
    # prompt work.
    # Whether a variable belongs to a session, a connection, a terminal or a shell, so a clone
    # neither takes nor sends it. Every shell's script leaves out the same names, so a state goes
    # to a clone in another shell the same: keep the lists in step.
    iterm2_clone_skips_name() {
      case "$1" in
        (''|[0-9]*|*[!A-Za-z0-9_]*) return 0 ;;
        (PWD|_|OLDPWD|SHLVL|TERM|TERM_PROGRAM|TERM_PROGRAM_VERSION|TERM_FEATURES|TERM_SESSION_ID) return 0 ;;
        (COLORTERM|LC_TERMINAL|LC_TERMINAL_VERSION|COLUMNS|LINES|WINDOWID|GPG_TTY|XPC_SERVICE_NAME|XPC_FLAGS) return 0 ;;
        (TMUX|TMUX_PANE|STY|WINDOW|ZELLIJ|ZELLIJ_*|XDG_SESSION_ID) return 0 ;;
        (SSH_CONNECTION|SSH_CLIENT|SSH_TTY|SSH_AUTH_SOCK|SSH_AGENT_PID|DISPLAY) return 0 ;;
        (PS1|PS2|PS3|PS4|PROMPT|PROMPT_COMMAND|RPROMPT|RPS1|RPS2|VIRTUAL_ENV_PROMPT|_OLD_VIRTUAL_*|_OLD_FISH_PROMPT_OVERRIDE) return 0 ;;
        (BASH|BASH_*|BASHOPTS|SHELLOPTS|EUID|UID|PPID|HOSTNAME|HOSTTYPE|MACHTYPE|OSTYPE) return 0 ;;
        (FISH_VERSION|NU_VERSION|XONSH*|CURRENT_FILE|FILE_PWD|LAST_EXIT_CODE|LAST_RETURN_CODE|CMD_DURATION_MS) return 0 ;;
        (IT2_*|ITERM_*|iterm2_*|__iterm2_*|_iterm2_*|__bp_*) return 0 ;;
        (ITERM2_SQUELCH_*) return 1 ;;
        (ITERM2_*) return 0 ;;
      esac
      return 1
    }

    iterm2_load_clone_state() {
      emulate -L zsh
      # Locals are prefixed: what this exports would land in a local of the same name.
      local -a __iterm2_entries
      local __iterm2_encoded="${${__iterm2_clone_state-}//-/+}" __iterm2_decoded
      __iterm2_encoded="${__iterm2_encoded//_//}"
      unset __iterm2_clone_state
      [[ -n "$__iterm2_encoded" && "$__iterm2_encoded" != *[^A-Za-z0-9+/]* ]] || return 0
      while (( ${#__iterm2_encoded} % 4 )); do __iterm2_encoded+="="; done
      __iterm2_decoded="$(print -rn -- "$__iterm2_encoded" | command base64 -d 2>/dev/null)" || return 0
      # Only quoted words, which iTerm2 wrote, so eval just splits them.
      eval "__iterm2_entries=($__iterm2_decoded)" 2>/dev/null
      (( ${#__iterm2_entries} )) || return 0
      local __iterm2_directory="${__iterm2_entries[1]}" __iterm2_entry __iterm2_name __iterm2_pwd=""
      # A venv the startup files activated would otherwise come back over the cloned PATH.
      if [[ -n "${VIRTUAL_ENV-}" ]] && (( ${+functions[deactivate]} )); then
        deactivate
      fi
      unset VIRTUAL_ENV VIRTUAL_ENV_PROMPT _OLD_VIRTUAL_PATH _OLD_VIRTUAL_PYTHONHOME _OLD_VIRTUAL_PS1
      for __iterm2_entry in "${(@)__iterm2_entries[2,-1]}"; do
        __iterm2_name="${__iterm2_entry%%=*}"
        [[ "$__iterm2_name" =~ '^[A-Za-z_][A-Za-z0-9_]*$' ]] || continue
        if [[ "$__iterm2_name" == PWD && "$__iterm2_entry" == *=* ]]; then
          __iterm2_pwd="${__iterm2_entry#*=}"
          continue
        fi
        ! iterm2_clone_skips_name "$__iterm2_name" || continue
        # Leave alone what zsh won't let a variable change, and its lowercase specials, like
        # path, which an exported variable shouldn't set.
        if [[ "${parameters[$__iterm2_name]-}" == *readonly* ||
              ( "${parameters[$__iterm2_name]-}" == *special* && "$__iterm2_name" != "${(U)__iterm2_name}" ) ]]; then
          continue
        fi
        if [[ "$__iterm2_entry" == *=* ]]; then
          export "$__iterm2_name=${__iterm2_entry#*=}"
        else
          unset "$__iterm2_name"
        fi
      done
      # The other shell's own name for its directory, through symbolic links, if it's still it.
      if [[ -n "$__iterm2_pwd" && "$__iterm2_pwd" -ef "$__iterm2_directory" ]]; then
        __iterm2_directory="$__iterm2_pwd"
      fi
      if [[ "$PWD" -ef "$__iterm2_directory" ]]; then
        # Usually where the session started: only its name changes, so chpwd hooks (an
        # automatic ls) stay quiet.
        builtin cd -q -- "$__iterm2_directory" 2>/dev/null
      elif [[ -n "$__iterm2_directory" ]]; then
        builtin cd -- "$__iterm2_directory" 2>/dev/null
      fi
      if [[ -n "${VIRTUAL_ENV-}" && -r "$VIRTUAL_ENV/bin/activate" ]]; then
        local __iterm2_venv="$VIRTUAL_ENV"
        path=("${(@)path:#"$__iterm2_venv/bin"}")
        unset VIRTUAL_ENV
        builtin source "$__iterm2_venv/bin/activate"
      fi
      # As where this script is sourced, so it2 is found.
      if [[ -d "${HOME}/.iterm2/bin" ]]; then
        path=("${HOME}/.iterm2/bin" "${(@)path[@]:#"${HOME}/.iterm2/bin"}")
      fi
    }
    if [[ -n "${ITERM2_CLONE_STATE-}" ]]; then
      typeset -g __iterm2_clone_state="$ITERM2_CLONE_STATE"
      # Not exported even under allexport, or what this starts before the first prompt gets it.
      typeset +x __iterm2_clone_state
      unset ITERM2_CLONE_STATE
      # Does nothing after the first prompt. Left in place: zsh is running the hooks.
      iterm2_load_clone_state_once() {
        [[ -z "${__iterm2_clone_state-}" ]] || iterm2_load_clone_state
      }
      precmd_functions=(iterm2_load_clone_state_once ${precmd_functions-})
    fi

    # Clone Session from the menu. With the user's consent iTerm2 gives each shell a token in
    # ITERM2_CLONE_TOKEN, and at each prompt where something changed the shell reports its
    # directory and the exported variables changed since its first prompt, in the form above,
    # so a clone runs its own startup files and then applies just those changes. The token is
    # good for one report, which registers a key the shell makes; later reports carry the key.
    # Neither is exported, so nothing this shell runs gets them. iTerm2's .zshenv takes the
    # token before any startup file runs; a manual install takes it here. Nothing is reported
    # in tmux, which would carry it to every client.
    # One that came in the environment is another shell's.
    [[ "${parameters[__iterm2_clone_key]-}" != *export* ]] || unset __iterm2_clone_key
    if [[ -n "${__iterm2_clone_token-}" && -z "${TMUX-}" && -z "${__iterm2_clone_key-}" ]]; then
      # From /dev/urandom through a pipe, so it never appears in an argument. One assignment,
      # and then not exported: under allexport each assignment exports again.
      typeset -gH __iterm2_clone_key="${$(command od -An -N16 -tx1 /dev/urandom 2>/dev/null)//[^0-9a-f]/}"
      typeset +x __iterm2_clone_key
    fi
    if (( ${#${__iterm2_clone_key-}} == 32 )); then
      typeset -gHA __iterm2_clone_baseline
      typeset -gH __iterm2_clone_reported=""
      typeset +x __iterm2_clone_reported
      # At the first prompt, after the startup files and before the hook above loads any state a
      # clone was given, so a clone of this shell gets that state too.
      # Whether a command gets the variable named $1. Under allexport zsh marks a hash or array
      # exported too, which a command never gets, and a caller's local, which this shouldn't
      # count: the report runs from a hook with locals of its own.
      iterm2_clone_is_exported() {
        [[ "${parameters[$1]-}" == *export* && "${parameters[$1]}" != (association|array)* &&
           "${parameters[$1]}" != *local* ]]
      }

      iterm2_clone_take_baseline() {
        emulate -L zsh
        precmd_functions=(${precmd_functions:#iterm2_clone_take_baseline})
        # iTerm2's .zshenv moves it2's directory to the front of PATH at the first prompt. Done
        # first, so it doesn't count as a change.
        (( ! ${+functions[_iterm2_put_bin_first]} )) || _iterm2_put_bin_first
        # Locals are prefixed, so they don't hide exported variables of the same name.
        local __iterm2_name
        for __iterm2_name in ${(k)parameters[(R)*export*]}; do
          iterm2_clone_is_exported "$__iterm2_name" || continue
          __iterm2_clone_baseline[$__iterm2_name]="${(P)__iterm2_name}"
        done
      }
      precmd_functions=(iterm2_clone_take_baseline ${precmd_functions-})

      iterm2_report_clone_state() {
        emulate -L zsh
        # Locals are prefixed, so they don't hide exported variables of the same name.
        local __iterm2_name __iterm2_value __iterm2_state __iterm2_encoded
        local -a __iterm2_words
        __iterm2_words=("${(qq)PWD}")
        for __iterm2_name in ${(ko)parameters[(R)*export*]}; do
          iterm2_clone_is_exported "$__iterm2_name" || continue
          ! iterm2_clone_skips_name "$__iterm2_name" || continue
          __iterm2_value="${(P)__iterm2_name}"
          if (( ! ${+__iterm2_clone_baseline[$__iterm2_name]} )) ||
             [[ "${__iterm2_clone_baseline[$__iterm2_name]}" != "$__iterm2_value" ]]; then
            __iterm2_words+=("${(qq):-$__iterm2_name=$__iterm2_value}")
          fi
        done
        for __iterm2_name in ${(ko)__iterm2_clone_baseline}; do
          ! iterm2_clone_is_exported "$__iterm2_name" || continue
          ! iterm2_clone_skips_name "$__iterm2_name" || continue
          __iterm2_words+=("${(qq)__iterm2_name}")
        done
        __iterm2_state="${(j: :)__iterm2_words}"
        [[ "$__iterm2_state" != "$__iterm2_clone_reported" ]] || return 0
        # Values may hold secrets, so they go through a pipe, never in an argument.
        __iterm2_encoded="$(print -rn -- "$__iterm2_state" | command base64 | command tr -d '\n=' | command tr '+/' '-_')"
        [[ -n "$__iterm2_encoded" ]] || return 0
        printf '\033]1337;CloneState=%s:%s:%s\007' "${__iterm2_clone_token-}" "$__iterm2_clone_key" "$__iterm2_encoded"
        __iterm2_clone_reported="$__iterm2_state"
        unset __iterm2_clone_token
      }
    else
      unset __iterm2_clone_token __iterm2_clone_key
    fi

    # Report the end of the previous command. This runs where the script was sourced among the
    # precmd hooks, so what later hooks print belongs to the prompt, not to that command's output.
    iterm2_precmd() {
      # Prefixed, so it doesn't hide a variable of the user's from the hooks this calls.
      local __iterm2_status="$?"
      if [[ -z "${ITERM2_CHECKED_IT2SSH_ALIAS-}" ]]; then
        ITERM2_CHECKED_IT2SSH_ALIAS=1
        iterm2_drop_stale_it2ssh_alias
      fi
      if [ -z "${ITERM2_SHOULD_DECORATE_PROMPT-}" ]; then
        # You pressed ^C while entering a command (iterm2_preexec did not run)
        iterm2_before_cmd_executes
      fi

      iterm2_after_cmd_executes "$__iterm2_status"
      (( ! ${+functions[iterm2_report_clone_state]} )) || iterm2_report_clone_state

      # Once, at the first prompt, after the startup files. See iterm2_bind_word_movement.
      if (( ${+functions[iterm2_bind_word_movement]} )); then
        [[ -n "${ITERM2_SQUELCH_KEY_BINDINGS-}" ]] || iterm2_bind_word_movement
        unfunction iterm2_bind_word_movement
      fi

      # Roll the per-command aid AFTER D for the previous command has fired
      # and BEFORE the new prompt is decorated: iterm2_decorate_prompt writes
      # the current aid into PS1 when it adds the A mark.
      ITERM2_AID_COUNTER=$((ITERM2_AID_COUNTER + 1))
      ITERM2_CURRENT_AID="${ITERM2_AID_SALT}-${ITERM2_AID_COUNTER}"
    }

    # Add the marks to the prompt. This is kept the last precmd hook (see
    # iterm2_keep_decorate_prompt_last), so the prompt it marks is the one other hooks built.
    iterm2_precmd_decorate_prompt() {
      if [ -z "${ITERM2_SHOULD_DECORATE_PROMPT-}" ]; then
        # You pressed ^C while entering a command (iterm2_preexec did not run)
        if [ "$PS1" != "${ITERM2_DECORATED_PS1-}" ]; then
          # PS1 changed, perhaps in another precmd. See issue 9938.
          ITERM2_SHOULD_DECORATE_PROMPT="1"
        elif [ "${RPROMPT-}" != "${ITERM2_DECORATED_RPROMPT-}" ] || [ "${RPS2-}" != "${ITERM2_DECORATED_RPS2-}" ]; then
          # Only a right prompt changed. PS1 still has our escape sequences, so
          # wrap just the right prompts rather than decorating PS1 a second time.
          iterm2_decorate_right_prompts
        fi
      fi

      if [ -n "$ITERM2_SHOULD_DECORATE_PROMPT" ]; then
        iterm2_decorate_prompt
      fi
      iterm2_keep_decorate_prompt_last
    }

    # A precmd hook added after this script was sourced (a theme that rebuilds PS1 at every
    # prompt, or a plugin loaded after the first prompt) would run after
    # iterm2_precmd_decorate_prompt and replace the marked prompt with one that has no marks, so
    # move that hook to the end. zsh runs the hooks from a copy of precmd_functions, so a change
    # takes effect at the next prompt; iterm2_preexec calls this too, to catch hooks added while a
    # prompt was showing, and a precmd function does for the first prompt (see below). A hook the
    # user removed stays removed. powerlevel10k is left alone: it keeps its own hook last, depends
    # on that, and marks the prompt for iTerm2 itself.
    iterm2_keep_decorate_prompt_last() {
      emulate -L zsh
      local hook=iterm2_precmd_decorate_prompt
      if (( ${precmd_functions[(Ie)$hook]} )) &&
         [[ "${precmd_functions[-1]}" != $hook ]] &&
         ! (( ${precmd_functions[(Ie)_p9k_precmd]} )); then
        precmd_functions=("${(@)precmd_functions:#$hook}" $hook)
      fi
    }

    # This is not run if you press ^C while entering a command.
    iterm2_preexec() {
      iterm2_keep_decorate_prompt_last
      # Set the prompts back to their raw values prior to executing the command.
      PS1="$ITERM2_PRECMD_PS1"
      PS2="$ITERM2_PRECMD_PS2"
      iterm2_undecorate_right_prompts
      ITERM2_SHOULD_DECORATE_PROMPT="1"
      iterm2_before_cmd_executes
    }

    # If hostname -f is slow on your system set iterm2_hostname prior to
    # sourcing this script. We know it is fast on macOS so we don't cache
    # it. That lets us handle the hostname changing like when you attach
    # to a VPN.
    if [ -z "${iterm2_hostname-}" ]; then
      if [ "$(uname)" != "Darwin" ]; then
        iterm2_hostname=`hostname -f 2>/dev/null`
        # Some flavors of BSD (i.e. NetBSD and OpenBSD) don't have the -f option.
        if [ $? -ne 0 ]; then
          iterm2_hostname=`hostname`
        fi
      fi
    fi

    # Machine identity for OSC 7 localhost detection, computed ONCE and cached in a
    # NON-EXPORTED shell variable (never `export`/`typeset -x`, so it cannot cross
    # ssh) as "1:<hmac>". We HMAC kern.bootsessionuuid with a fixed protocol key
    # rather than sending the raw per-boot UUID; iTerm2 HMACs its own the same way
    # and compares. The sysctl and openssl run once here, not per prompt. A known
    # non-Darwin host can't be this Mac, so it sends the empty value ("1:"); a Darwin
    # failure, or an OS we cannot determine at all (empty $OSTYPE), sends "0:"
    # (identity unavailable, so the receiver falls back to hostname matching).
    if [ -z "${_iterm2_machine_id+set}" ]; then
      case "${OSTYPE-}" in
        darwin*)
          _iterm2_bsid=$(sysctl -n kern.bootsessionuuid 2>/dev/null)
          _iterm2_machine_id="0:"
          if [ -n "$_iterm2_bsid" ]; then
            _iterm2_hmac=$(printf '%s' "$_iterm2_bsid" | /usr/bin/openssl dgst -sha256 -hmac "iterm2-osc7-machine-id" 2>/dev/null | awk '{print $NF}')
            [ -n "$_iterm2_hmac" ] && _iterm2_machine_id="1:$_iterm2_hmac"
            unset _iterm2_hmac
          fi
          unset _iterm2_bsid
          ;;
        "")
          _iterm2_machine_id="0:"
          ;;
        *)
          _iterm2_machine_id="1:"
          ;;
      esac
    fi


    # Make Option-Left and Option-Right move by word, as they do in other macOS terminals.
    # iTerm2 sends them as ESC [1;3D and ESC [1;3C, or with modifier 9 instead of 3 when the
    # profile's “Treat ⌥ as Alt for special keys like arrows” setting is off. zsh binds none of
    # these. Bind each one in the emacs and vi keymaps only if it is unbound there, so a binding
    # of the user's own wins. iterm2_precmd calls this at the first prompt: an automatic install
    # sources this script from .zshenv, before the startup files that bind keys of their own or
    # set ITERM2_SQUELCH_KEY_BINDINGS.
    iterm2_bind_word_movement() {
      emulate -L zsh
      local keymap key line
      # Look every key up in a single subshell, since each one costs a fork. A line reads
      # like: emacs "^[[1;3D" undefined-key
      local lookups="$(
        for keymap in emacs viins vicmd; do
          for key in '^[[1;3D' '^[[1;3C' '^[[1;9D' '^[[1;9C'; do
            print -rn -- "$keymap "
            bindkey -M $keymap "$key" 2>/dev/null || print
          done
        done)"
      for line in "${(@f)lookups}"; do
        [[ "$line" == *" undefined-key" ]] || continue
        keymap="${line%% *}"
        key="${${line#* \"}%\" undefined-key}"
        if [[ "$key" == *D ]]; then
          bindkey -M $keymap "$key" backward-word
        else
          bindkey -M $keymap "$key" forward-word
        fi
      done
    }

    # The first prompt's hooks include those the startup files add after this script, such as a
    # theme's, which an automatic install (sourced from .zshenv) always runs later. zsh calls the
    # precmd function before it reads precmd_functions, so moving iterm2_precmd_decorate_prompt
    # last from here marks the first prompt too. Only if there is no precmd function already,
    # and once: it removes itself, unless something wrapped it in a precmd of its own, which stays.
    # A precmd function defined later instead replaces it, and then the prompts are marked from
    # the second one on.
    if (( ! ${+functions[precmd]} )); then
      iterm2_first_precmd() {
        iterm2_keep_decorate_prompt_last
        if [[ "${functions[precmd]-}" == "$ITERM2_FIRST_PRECMD" ]]; then
          unfunction precmd
          unset ITERM2_FIRST_PRECMD
        fi
      }
      precmd() { iterm2_first_precmd }
      typeset -g ITERM2_FIRST_PRECMD="${functions[precmd]}"
      typeset +x ITERM2_FIRST_PRECMD
    fi

    [[ -z ${precmd_functions-} ]] && precmd_functions=()
    precmd_functions=($precmd_functions iterm2_precmd iterm2_precmd_decorate_prompt)

    [[ -z ${preexec_functions-} ]] && preexec_functions=()
    preexec_functions=($preexec_functions iterm2_preexec)

    iterm2_print_state_data
    printf "\033]1337;ShellIntegrationVersion=28;shell=zsh\007"
  fi
fi

# Put iTerm2's uploaded it2 on PATH, ahead of the shell function below. Exported, so a program
# started from this shell passes it on: a Claude Code hook runs through `sh -c` and an agent's
# Bash tool does too, and neither sees a shell function. Done here rather than from the app
# because the real PATH is only known in the login shell; the conductor cannot express a prepend
# (its setenv does no re-expansion) and an absolute value there would break conductor.sh itself.
# Guarded on the directory existing, so a host iTerm2 never uploaded to keeps a clean PATH. Moved
# to the front if it is already on PATH, so iTerm2's it2 wins over any other (a login profile's
# path_helper or a `brew shellenv` may have put other directories ahead of it), and never
# duplicated, so re-sourcing does not stack copies.
if [[ -d "${HOME}/.iterm2/bin" ]]; then
  # Quoted, (@) and [@] so the user's options (KSH_ARRAYS, SH_WORD_SPLIT, GLOB_SUBST) can't
  # truncate PATH, split an entry with a space, or treat $HOME as a pattern.
  path=("${HOME}/.iterm2/bin" "${(@)path[@]:#"${HOME}/.iterm2/bin"}")
  export PATH
fi

# it2 CLI over iTerm2 SSH integration (see bash for details).
if ! command -v it2 > /dev/null 2>&1; then
  it2() {
    command -v python3 > /dev/null 2>&1 || { printf 'it2: python3 is required\n' >&2; return 1; }
    if [ ! -f "${HOME}/.iterm2/it2.ddebe7a4289ca3cc.py" ]; then
      python3 -c 'import base64,gzip,os,sys,tempfile; d=os.path.expanduser("~/.iterm2"); os.makedirs(d,exist_ok=True); data=gzip.decompress(base64.b64decode(sys.argv[1])); fd,tmp=tempfile.mkstemp(dir=d); os.write(fd,data); os.close(fd); os.replace(tmp,sys.argv[2])' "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" "${HOME}/.iterm2/it2.ddebe7a4289ca3cc.py" || return 1
    fi
    command python3 "${HOME}/.iterm2/it2.ddebe7a4289ca3cc.py" "$@"
  }
fi
