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

# Whether fish writes its own OSC 133 A, C and D. fish 4.0 and later do, unless
# the mark-prompt feature is turned off (set -Ua fish_features no-mark-prompt),
# which fish 4.0.6 introduced. `status test-feature` exits 1 only for a feature
# that is off; it exits 2 for one this fish doesn't know, as 4.0.0 through 4.0.2
# don't know mark-prompt, and those always mark. Earlier versions never mark.
function iterm2_fish_marks_prompt
    if test -z "$FISH_VERSION"
        # Not fish
        return 1
    end

    set -l major (string split . $FISH_VERSION)[1]
    if test $major -ge 4
        status test-feature mark-prompt
        test $status -ne 1
        return
    end
    return 1
end


# Clone Session's token (see below) is taken out of the environment first, so a command doesn't
# get it even when the rest of this script doesn't load. One that came exported is another shell's.
set -q __iterm2_clone_token; and set -qx __iterm2_clone_token; and set -e __iterm2_clone_token
if not set -q __iterm2_clone_token; and set -q ITERM2_CLONE_TOKEN
    set -g __iterm2_clone_token $ITERM2_CLONE_TOKEN
end
set -e ITERM2_CLONE_TOKEN

# Inside tmux (TERM=tmux*, or $TMUX set when tmux uses a screen* TERM), tmux Integration passes the
# escape codes on intact and plain tmux discards them, so this loads; TERM=tmux* also reaches a host
# sshed to from a tmux pane. So does TERM=screen-256color, which many tmux users set. Other screen*
# TERMs without $TMUX are screen, or tmux beyond an ssh hop, and are skipped. ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX forces it on.
if begin; status --is-interactive; and not functions -q -- iterm2_status; and begin; test -n "$ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX"; or test -n "$TMUX"; or not string match -q -- 'screen*' "$TERM"; or test "$TERM" = screen-256color; end; and test "$TERM" != dumb; and test "$TERM" != linux; end
  begin
    # fish emits its own OSC 7 on every prompt and every PWD change. It carries no
    # username and no machineID, so iTerm2 treats it as third-party: it
    # re-establishes the prompt (133;A already owns that, so this adds a blank line
    # in Auto Composer mode) and re-derives locality from the hostname, discarding
    # our machineID verdict. Shadow it with a no-op. __iterm2_shadow_cwd_osc does the
    # work: for each known native emitter name, if it is absent OR exists with an OSC 7
    # emitter body (the "file://" match, so a user's unrelated override is left alone),
    # (re)define it as a no-op. Redefining an existing emitter in place stops it now;
    # because our replacement carries no --on-variable PWD, that also clears fish's
    # PWD-change handler. Defining a stub for an ABSENT name pre-empts fish 4.x, whose
    # __fish_config_interactive skips its own definition when the function already
    # exists (its `functions --query` guard) - so on 4.x even the one-time startup
    # emission never happens. fish 3.x has no such guard: it defines the emitter
    # unconditionally, clobbering our stub, which is why the one-shot handler below is
    # also needed. The function is __fish_update_cwd_osc on fish 4.x but
    # __update_cwd_osc on fish 3.x, so handle both; `function $var` needs eval to
    # expand the name.
    #
    # We must not depend on whether this file is sourced before or after fish's own
    # __fish_config_interactive defines that emitter, so we shadow twice:
    #  - Inline, right now. This covers the injected vendor_conf.d loader, which
    #    sources us on the first fish_prompt AFTER __fish_config_interactive has
    #    already defined the emitter: we neutralize it immediately, with no window
    #    before the next prompt. In the pre-prompt case it instead plants the stub that
    #    fish 4.x's guard honors.
    #  - From a one-shot fish_prompt handler. This covers a manual
    #    `source ~/.iterm2_shell_integration.fish` in config.fish, which runs BEFORE
    #    the first prompt on fish 3.x, where __fish_config_interactive later defines the
    #    emitter unconditionally (clobbering the stub) and would resume emitting. fish
    #    registers __fish_on_interactive (which runs __fish_config_interactive) in its
    #    own share/config.fish before any user config.fish or conf.d, and event handlers
    #    fire in registration order, so our handler is guaranteed to run after the
    #    emitter exists. A handler registered mid-dispatch fires on the NEXT event,
    #    which is exactly why inline (not the handler) is what covers the loader path.
    # Both paths and both fish major versions verified on fish 3.7.1 and 4.x.
    #
    # Gated on iTerm2 because other terminals rely on fish's version: TERM_PROGRAM
    # catches the local case, and LC_TERMINAL (which iTerm2 forwards over ssh, unlike
    # TERM_PROGRAM) catches a remote shell reached through iTerm2. Caveat: these are
    # private, undocumented fish API; if fish ever removes them this simply no-ops. On
    # fish 3.x a single native OSC 7 (the __fish_config_interactive startup run-once)
    # can precede suppression on the first prompt; on 4.x the guard removes even that.
    # Steady state is clean on both.
    if test "$TERM_PROGRAM" = "iTerm.app"; or test "$LC_TERMINAL" = "iTerm2"
      function __iterm2_shadow_cwd_osc
        for _iterm2_cwd_osc_fn in __fish_update_cwd_osc __update_cwd_osc
          if not functions -q $_iterm2_cwd_osc_fn; or functions $_iterm2_cwd_osc_fn | string match -q "*file://*"
            eval "function $_iterm2_cwd_osc_fn --description \"Suppressed by iTerm2 shell integration, which reports OSC 7 itself\"; end"
          end
        end
        set -e _iterm2_cwd_osc_fn
      end
      __iterm2_shadow_cwd_osc
      function __iterm2_suppress_cwd_osc --on-event fish_prompt
        functions --erase __iterm2_suppress_cwd_osc
        __iterm2_shadow_cwd_osc
        functions --erase __iterm2_shadow_cwd_osc
      end
    end

    # OSC 133 aid: per-command identifier the receiver uses to target a
    # specific mark for D-by-aid (and cascade-close when an outer command
    # like ssh dies before its inner remote shell's D arrives). The salt
    # is rolled once at shell-source time; the counter increments per
    # prompt cycle inside iterm2_common_prompt.
    #
    # NOTE: fish 4.0 and later emit OSC 133 natively and the script's A/C/D
    # paths short-circuit when ITERM2_FISH_MARKS_PROMPT is set. Native fish
    # doesn't know about aid yet, so then the only markers that carry aid
    # are the script's B (iterm2_prompt_end) and right prompt marks. That's
    # fine — the receiver still closes inner marks by the topmost-open path
    # when no aid is present; the nested-session benefit only kicks in once
    # fish native emits aid too. The answer can't change while fish runs,
    # so it's computed once.
    set -g ITERM2_FISH_MARKS_PROMPT
    if iterm2_fish_marks_prompt
      set ITERM2_FISH_MARKS_PROMPT 1
    end
    set -g ITERM2_AID_SALT (random)(random)
    set -g ITERM2_AID_COUNTER 0
    set -g ITERM2_CURRENT_AID "$ITERM2_AID_SALT-0"

    # Install Shell Integration & Utilities used to alias it2ssh to a copy in .iterm2, which
    # hides the newer it2ssh iTerm2 puts on PATH. Remove that alias, and only that alias, when
    # the it2ssh PATH finds first is the one inside iTerm2's app bundle. Done at the first
    # prompt because the installer appended the alias after this script.
    function __iterm2_drop_stale_it2ssh_alias --on-event fish_prompt
      functions --erase __iterm2_drop_stale_it2ssh_alias
      if functions -q it2ssh; and functions it2ssh | string match -qr -- "--description 'alias it2ssh=\S*/\.iterm2/it2ssh'"
        set -l found (command -s it2ssh)
        if string match -q -- "*/Contents/Resources/utilities/it2ssh" $found
          functions --erase it2ssh
        end
      end
    end

    function iterm2_status
        if test -z "$ITERM2_FISH_MARKS_PROMPT"
          printf "\033]133;D;%s;aid=%s\007" $argv $ITERM2_CURRENT_AID
        end
    end

    # Mark start of prompt
    function iterm2_prompt_mark
        if test -z "$ITERM2_FISH_MARKS_PROMPT"
          printf "\033]133;A;aid=%s\007" $ITERM2_CURRENT_AID
        end
    end

    # Mark end of prompt
    function iterm2_prompt_end
      printf "\033]133;B;aid=%s\007" $ITERM2_CURRENT_AID
    end

    # Tell terminal to create a mark at this location
    function iterm2_preexec --on-event fish_preexec
      # For other shells we would output status here but we can't do that in fish.
      if test -z "$ITERM2_FISH_MARKS_PROMPT"
        if test "$TERM_PROGRAM" = "iTerm.app"
            printf "\033]133;C;aid=%s\r\007" $ITERM2_CURRENT_AID
        else
            printf "\033]133;C;aid=%s\007" $ITERM2_CURRENT_AID
        end
      end
    end

    # Usage: iterm2_set_user_var key value
    # These variables show up in badges (and later in other places). For example
    # iterm2_set_user_var currentDirectory "$PWD"
    # Gives a variable accessible in a badge by \(user.currentDirectory)
    # Calls to this go in iterm2_print_user_vars.
    function iterm2_set_user_var
      printf "\033]1337;SetUserVar=%s=%s\007" $argv[1] (printf "%s" $argv[2] | base64 | tr -d "\n")
    end

    function iterm2_write_remotehost_currentdir_uservars
      # OSC 7: report username, hostname, and working directory as a single file
      # URL. This supersedes the older 1337;RemoteHost and 1337;CurrentDir codes.
      set -l _iterm2_host
      if not set -q -g iterm2_hostname
        set _iterm2_host (hostname -f 2>/dev/null)
      else
        set _iterm2_host $iterm2_hostname
      end
      # Sanitize the authority: a username or hostname with a URL-structural
      # character (/, ?, #, or whitespace) would silently restructure the URL -
      # recording the wrong directory, or (since the machineID query still parses)
      # poisoning localhost detection with a truncated host. Keep only a safe set so
      # a malformed label degrades to a clean name; the username keeps @ (an AD
      # login like alice@corp.com survives, since URL parsers split on the LAST @).
      # Collapse the list FIRST: `set x (...)` splits on newlines and `set -g
      # iterm2_hostname my host` is itself a multi-element list, so `string replace`
      # alone runs per-element and never sees the separator (re-joined with a space
      # in the quoted URL).
      set _iterm2_host (string replace -ra '[^A-Za-z0-9._-]' '' -- (string join '' -- $_iterm2_host))
      set -l _iterm2_user (string replace -ra '[^A-Za-z0-9._@-]' '' -- (string join '' -- $USER))
      # Append the machine identity (computed once at source time, see below).
      set -l _iterm2_url "file://$_iterm2_user@$_iterm2_host"(string escape --style=url -- "$PWD")"?machineID=$_iterm2_machine_id"
      printf "\033]7;%s\007" "$_iterm2_url"

      # Users can define a function called iterm2_print_user_vars.
      # It should call iterm2_set_user_var and produce no other output.
      if functions -q -- iterm2_print_user_vars
        iterm2_print_user_vars
      end
    end

    functions -c fish_prompt iterm2_fish_prompt

    function iterm2_common_prompt
      set -l last_status $status

      # D for the just-finished command uses the OLD aid.
      iterm2_status $last_status

      # Roll the per-command aid AFTER D and BEFORE A/B/C for the
      # upcoming command get emitted. PS1/A is rendered below; B fires
      # later in fish_prompt; C fires in iterm2_preexec when the user
      # presses Enter — all see the same new aid.
      set -g ITERM2_AID_COUNTER (math $ITERM2_AID_COUNTER + 1)
      set -g ITERM2_CURRENT_AID "$ITERM2_AID_SALT-$ITERM2_AID_COUNTER"

      iterm2_write_remotehost_currentdir_uservars
      functions -q __iterm2_report_clone_state; and __iterm2_report_clone_state
      if not functions iterm2_fish_prompt | string match -q "*iterm2_prompt_mark*"
        iterm2_prompt_mark
      end
      return $last_status
    end

    # Mark the right prompt (Semantic Prompt k=r), which fish never does
    # itself. The receiver records its cells as an excluded subrange on the
    # active primary mark, so they aren't saved as part of the command, and
    # drops the subrange if fish later erases the right prompt or draws the
    # command over it.
    if functions -q fish_right_prompt
      functions -c fish_right_prompt iterm2_fish_right_prompt
      function fish_right_prompt --description 'Write out the right prompt; do not replace this. Instead, change fish_right_prompt before sourcing .iterm2_shell_integration.fish, or modify iterm2_fish_right_prompt instead.'
        set -l last_status $status
        # Give the original the status it would have seen. A function that
        # returns it sets $status for the command that follows.
        set -l right_prompt (iterm2_return $last_status; iterm2_fish_right_prompt $argv | string collect)
        # Don't nest a second mark inside one the right prompt already
        # carries. An empty right prompt needs no special case: fish doesn't
        # draw a right prompt with no width, marks and all.
        if string match -q -- '*133;P*' "$right_prompt"
          printf "%s" "$right_prompt"
          return $last_status
        end
        printf "\033]133;P;k=r;aid=%s\007%s" $ITERM2_CURRENT_AID "$right_prompt"
        iterm2_prompt_end
        return $last_status
      end
    end

    function iterm2_return
      return $argv[1]
    end

    function iterm2_check_function -d "Check if function is defined and non-empty"
      test (functions $argv[1] | grep -cvE '^ *(#|function |end$|$)') != 0
    end

    if iterm2_check_function fish_mode_prompt
      # Only override fish_mode_prompt if it is non-empty. This works around a problem created by a
      # workaround in starship: https://github.com/starship/starship/issues/1283
      functions -c fish_mode_prompt iterm2_fish_mode_prompt
      function fish_mode_prompt --description 'Write out the mode prompt; do not replace this. Instead, change fish_mode_prompt before sourcing .iterm2_shell_integration.fish, or modify iterm2_fish_mode_prompt instead.'
        iterm2_common_prompt
        iterm2_fish_mode_prompt $argv
      end

      function fish_prompt --description 'Write out the prompt; do not replace this. Instead, change fish_prompt before sourcing .iterm2_shell_integration.fish, or modify iterm2_fish_prompt instead.'
        # Remove the trailing newline from the original prompt. This is done
        # using the string builtin from fish, but to make sure any escape codes
        # are correctly interpreted, use %b for printf.
        printf "%b" (string join "\n" -- (iterm2_fish_prompt $argv))

        iterm2_prompt_end
      end
    else
      # fish_mode_prompt is empty or unset.
      function fish_prompt --description 'Write out the mode prompt; do not replace this. Instead, change fish_mode_prompt before sourcing .iterm2_shell_integration.fish, or modify iterm2_fish_mode_prompt instead.'
        iterm2_common_prompt

        # Remove the trailing newline from the original prompt. This is done
        # using the string builtin from fish, but to make sure any escape codes
        # are correctly interpreted, use %b for printf.
        printf "%b" (string join "\n" -- (iterm2_fish_prompt $argv))

        iterm2_prompt_end
      end
    end

    # If hostname -f is slow for you, set iterm2_hostname before sourcing this script
    if not set -q -g iterm2_hostname
      # hostname -f is fast on macOS so don't cache it. This lets us get an updated version when
      # it changes, such as if you attach to a VPN.
      if test (uname) != Darwin
        set -g iterm2_hostname (hostname -f 2>/dev/null)
        # some flavors of BSD (i.e. NetBSD and OpenBSD) don't have the -f option
        if test $status -ne 0
          set -g iterm2_hostname (hostname)
        end
      end
    end

    # Machine identity for OSC 7 localhost detection, computed ONCE and cached in a
    # private, global-but-NOT-exported variable (set -g, never set -gx, so it cannot
    # cross ssh; the _iterm2_ prefix matches the peer scripts and marks it as not a
    # user-facing knob, unlike iterm2_hostname). Value is "1:<hmac>". We HMAC
    # kern.bootsessionuuid with a fixed protocol key rather than sending the raw
    # per-boot UUID; iTerm2 HMACs its own the same way and compares. The sysctl and
    # openssl run once here, not per prompt. A known non-Darwin host can't be this
    # Mac, so it sends the empty value ("1:"); a Darwin failure, or an OS we cannot
    # determine at all (uname missing or silent), sends "0:" (identity unavailable, so
    # the receiver falls back to hostname matching). uname is captured into one
    # variable and quoted so an empty result is a single argument to test rather than
    # a parse error, and guarded by `type -q` so a missing uname prints nothing.
    if not set -q -g _iterm2_machine_id
      set -l _iterm2_uname
      if type -q uname
        set _iterm2_uname (uname 2>/dev/null)
      end
      if test "$_iterm2_uname" = Darwin
        set -l _iterm2_bsid (sysctl -n kern.bootsessionuuid 2>/dev/null)
        set -g _iterm2_machine_id "0:"
        if test -n "$_iterm2_bsid"
          set -l _iterm2_hmac (printf '%s' "$_iterm2_bsid" | /usr/bin/openssl dgst -sha256 -hmac "iterm2-osc7-machine-id" 2>/dev/null | awk '{print $NF}')
          if test -n "$_iterm2_hmac"
            set -g _iterm2_machine_id "1:$_iterm2_hmac"
          end
        end
      else if test -z "$_iterm2_uname"
        set -g _iterm2_machine_id "0:"
      else
        set -g _iterm2_machine_id "1:"
      end
    end

    iterm2_write_remotehost_currentdir_uservars
  end
  printf "\033]1337;ShellIntegrationVersion=30;shell=fish\007"
end

# Put iTerm2's uploaded it2 on PATH, ahead of the shell function below. Exported, so a program
# started from this shell passes it on: a Claude Code hook runs through `sh -c` and an agent's
# Bash tool does too, and neither sees a shell function. Done here rather than from the app
# because the real PATH is only known in the login shell; the conductor cannot express a prepend
# (its setenv does no re-expansion) and an absolute value there would break conductor.sh itself.
# Guarded on the directory existing, so a host iTerm2 never uploaded to keeps a clean PATH. Moved
# to the front if it is already on PATH, so iTerm2's it2 wins over any other (a login profile's
# path_helper or a `brew shellenv` may have put other directories ahead of it), and never
# duplicated, so re-sourcing does not stack copies.
function __iterm2_put_it2_first
    if test -d "$HOME/.iterm2/bin"
        set -l __iterm2_rest
        set -l __iterm2_dir
        for __iterm2_dir in $PATH
            if test "$__iterm2_dir" != "$HOME/.iterm2/bin"
                set __iterm2_rest $__iterm2_rest $__iterm2_dir
            end
        end
        set -gx PATH "$HOME/.iterm2/bin" $__iterm2_rest
    end
end
__iterm2_put_it2_first

# Clone Session from the menu. With the user's consent iTerm2 gives each shell a token in
# ITERM2_CLONE_TOKEN, and at each prompt where something changed the shell reports its directory
# and the exported variables changed since its first prompt, as the state described below (a bare
# NAME for one it unset), so a clone runs its own config and then applies just those changes. The
# token is good for one report, which registers a key the shell makes; later reports carry the
# key. Neither is exported, so nothing this shell runs gets them. iTerm2's loader in vendor_conf.d
# takes the token before config.fish runs; a manual install takes it here. Nothing is reported in
# tmux, which would carry it to every client.
if status is-interactive
    # One that came in the environment is another shell's.
    set -q __iterm2_clone_key; and set -qx __iterm2_clone_key; and set -e __iterm2_clone_key
    if set -q __iterm2_clone_token; and not set -q TMUX; and not set -q __iterm2_clone_key
        # From /dev/urandom through a pipe, so it never appears in an argument.
        set -g __iterm2_clone_key (od -An -N16 -tx1 /dev/urandom 2>/dev/null | string join '' | string replace -ra '[^0-9a-f]' '')
    end
    if test (string length -- "$__iterm2_clone_key") -eq 32
        set -g __iterm2_clone_reported ''

        # Whether a variable belongs to a session, a connection, a terminal or a shell, so a clone
        # neither takes nor sends it. The same names clone-state.sh leaves out: keep them in step.
        function __iterm2_clone_skips_name
            string match -qr -- '^(PWD|_|OLDPWD|SHLVL|TERM|TERM_PROGRAM|TERM_PROGRAM_VERSION|TERM_FEATURES|TERM_SESSION_ID|COLORTERM|LC_TERMINAL|LC_TERMINAL_VERSION|COLUMNS|LINES|WINDOWID|GPG_TTY|XPC_SERVICE_NAME|XPC_FLAGS|TMUX|TMUX_PANE|STY|WINDOW|ZELLIJ|ZELLIJ_.*|XDG_SESSION_ID|SSH_CONNECTION|SSH_CLIENT|SSH_TTY|SSH_AUTH_SOCK|SSH_AGENT_PID|DISPLAY|PS[1-4]|PROMPT|PROMPT_COMMAND|RPROMPT|RPS1|RPS2|VIRTUAL_ENV_PROMPT|_OLD_VIRTUAL_.*|_OLD_FISH_PROMPT_OVERRIDE|BASH|BASH_.*|BASHOPTS|SHELLOPTS|EUID|UID|PPID|HOSTNAME|HOSTTYPE|MACHTYPE|OSTYPE|FISH_VERSION|NU_VERSION|XONSH.*|CURRENT_FILE|FILE_PWD|LAST_EXIT_CODE|LAST_RETURN_CODE|CMD_DURATION_MS|IT2_.*|ITERM_.*|iterm2_.*|__iterm2_.*|_iterm2_.*|__bp_.*)$' $argv[1]
            and return 0
            string match -q -- 'ITERM2_SQUELCH_*' $argv[1]; and return 1
            string match -q -- 'ITERM2_*' $argv[1]
        end

        # Prints $argv[1] in single quotes; take it with `| string collect`. Each string command
        # adds a newline and string collect takes off every one at the end, so an x goes on the
        # end, to keep the value's own, until the closing quote replaces it.
        function __iterm2_clone_quote
            set -l __iterm2_marked (string replace -a -- "'" "'\\''" "$argv[1]x" | string collect)
            string replace -r -- 'x\z' "'" "'$__iterm2_marked" | string collect
        end

        # At the first prompt, after config.fish, and before the state a clone was given is loaded,
        # so a clone of this shell gets that state too. Each value is in __iterm2_cb_NAME, since
        # fish has no dictionaries.
        function __iterm2_clone_take_baseline
            set -q __iterm2_clone_baseline_names; and return
            set -g __iterm2_clone_baseline_names (set -xn)
            for __iterm2_name in $__iterm2_clone_baseline_names
                # Quoted, a variable is what a command gets: a path variable's elements joined
                # with colons, any other's with spaces.
                set -g __iterm2_cb_$__iterm2_name "$$__iterm2_name"
            end
        end

        function __iterm2_report_clone_state
            __iterm2_clone_take_baseline
            set -l __iterm2_words (__iterm2_clone_quote $PWD | string collect)
            set -l __iterm2_now (set -xn)
            for __iterm2_name in $__iterm2_now
                __iterm2_clone_skips_name $__iterm2_name; and continue
                set -l __iterm2_value "$$__iterm2_name"
                set -l __iterm2_baseline __iterm2_cb_$__iterm2_name
                if contains -- $__iterm2_name $__iterm2_clone_baseline_names; and test "$$__iterm2_baseline" = "$__iterm2_value"
                    continue
                end
                set -a __iterm2_words (__iterm2_clone_quote "$__iterm2_name=$__iterm2_value" | string collect)
            end
            for __iterm2_name in $__iterm2_clone_baseline_names
                contains -- $__iterm2_name $__iterm2_now; and continue
                __iterm2_clone_skips_name $__iterm2_name; and continue
                set -a __iterm2_words "'$__iterm2_name'"
            end
            set -l __iterm2_state (string join ' ' -- $__iterm2_words | string collect)
            test "$__iterm2_state" = "$__iterm2_clone_reported"; and return
            # Values may hold secrets, so they go through a pipe, never in an argument.
            set -l __iterm2_encoded (printf '%s' $__iterm2_state | base64 | string join '' | string replace -a = '' | string replace -a + - | string replace -a / _)
            test -n "$__iterm2_encoded"; or return
            printf '\e]1337;CloneState=%s:%s:%s\a' "$__iterm2_clone_token" $__iterm2_clone_key $__iterm2_encoded
            set -g __iterm2_clone_reported $__iterm2_state
            set -e __iterm2_clone_token
        end
    else
        set -e __iterm2_clone_token
        set -e __iterm2_clone_key
    end
end

# `it2 clone` opened this shell to pick up where another left off. ITERM2_CLONE_STATE holds the
# other shell's directory and exported variables; clone-state.sh, carried here in base64, reads
# it. It's taken out of the environment now, so nothing started later gets it, and loaded after
# config.fish, so it doesn't override it: right away when an automatic install sources this at
# the first prompt (its loader has erased __it2_schedule, but IT2_FISH_XDG_DATA_DIRS is still
# set), and otherwise at the first prompt, as when config.fish sources it, whether or not
# automatic loading is on too.
# A Python virtual environment is activated again, so deactivate and its prompt work.
if status is-interactive; and set -q ITERM2_CLONE_STATE
    set -g __iterm2_clone_state $ITERM2_CLONE_STATE
    set -e ITERM2_CLONE_STATE
    function __iterm2_load_clone_state
        functions -e __iterm2_load_clone_state
        functions -q __iterm2_clone_take_baseline; and __iterm2_clone_take_baseline
        # The state goes to sh in its environment, never as an argument, which any user can read.
        set -lx ITERM2_CLONE_STATE $__iterm2_clone_state
        set -e __iterm2_clone_state
        set -l __iterm2_fields (printf '%s' 'IyBSZWFkcyB0aGUgc3RhdGUgYGl0MiBjbG9uZWAgc2VuZHMgdG8gYSBuZXcgc2hlbGwsIGZvciB0aGUgc2hlbGxzIHdob3NlIG93biBzeW50YXggY2FuJ3QgdGFrZSBpdAojIGFwYXJ0IChmaXNoLCBudXNoZWxsLCB4b25zaCBhbmQgdGNzaCkuIFRoZWlyIHNjcmlwdHMgY2FycnkgdGhpcyBmaWxlIGluIGJhc2U2NCBhbmQgcnVuIGl0IHdpdGgKIyBzaCAtcywgc28gdGhlIHJ1bGVzIGZvciB3aGljaCB2YXJpYWJsZXMgdG8gdGFrZSBsaXZlIGluIG9uZSBwbGFjZTsgenNoIGFuZCBiYXNoIGRvIHRoZSBzYW1lIGluCiMgdGhlaXIgb3duIHN5bnRheC4KIwojIFVzYWdlOiBJVEVSTTJfQ0xPTkVfU1RBVEU9U1RBVEUgc2ggLXMgLS0gRk9STUFUCiMgICAgICAgIHNoIC1zIC0tIGJhc2VsaW5lCiMgICAgICAgIElURVJNMl9DTE9ORV9CQVNFTElORT1CQVNFTElORSBzaCAtcyAtLSByZXBvcnQKIwojIFNUQVRFIGlzIHNpbmdsZS1xdW90ZWQgc2hlbGwgd29yZHMgaW4gYmFzZTY0ICh3aXRoIC0gYW5kIF8gZm9yICsgYW5kIC8sIHVucGFkZGVkKSwgdGhlIG90aGVyCiMgc2hlbGwncyBkaXJlY3RvcnkgYW5kIHRoZW4gTkFNRT1WQUxVRSBmb3IgZWFjaCBvZiBpdHMgZXhwb3J0ZWQgdmFyaWFibGVzIChvciBhIGJhcmUgTkFNRSwgZnJvbQojIENsb25lIFNlc3Npb24sIGZvciBvbmUgdGhlIG90aGVyIHNoZWxsIHVuc2V0KSwgd2hpY2ggbWF5IHdlbGwgaG9sZAojIHNlY3JldHMuIFNvIGl0IGNvbWVzIGluIHRoZSBlbnZpcm9ubWVudCwgd2hpY2ggb25seSBpdHMgb3duZXIgY2FuIHJlYWQsIGFuZCBuZXZlciBnb2VzIGluIGFuCiMgYXJndW1lbnQsIHRvIHRoaXMgb3IgYW55IGNvbW1hbmQgdGhpcyBydW5zOiBhbnkgdXNlciBjYW4gcmVhZCBhIHByb2Nlc3MncyBhcmd1bWVudHMuIFZhbHVlcyBnbwojIHRvIG90aGVyIGNvbW1hbmRzIG9ubHkgb24gdGhlaXIgaW5wdXQuCiMgRk9STUFUIHNheXMgaG93IHRvIHByaW50IHdoYXQgdG8gdGFrZToKIyAgIG51bCAgIHRoZSBkaXJlY3RvcnksIHRoZW4gZWFjaCBuYW1lIGFuZCBpdHMgdmFsdWUsIGVhY2ggZm9sbG93ZWQgYnkgYSBOVUwgYnl0ZTsgYSBuYW1lIHRvCiMgICAgICAgICB1bnNldCBjb21lcyBhcyAtTkFNRSB3aXRoIGFuIGVtcHR5IHZhbHVlCiMgICB0Y3NoICBhIHNldGVudiBvciB1bnNldGVudiBjb21tYW5kIGZvciBlYWNoIHZhcmlhYmxlLCB0aGVuIG9uZSBzZXR0aW5nCiMgICAgICAgICBfaXRlcm0yX2Nsb25lX2RpcmVjdG9yeQojIFRoZSBkaXJlY3RvcnkgaXMgdGhlIG90aGVyIHNoZWxsJ3Mgb3duIG5hbWUgZm9yIGl0LCB0aHJvdWdoIHN5bWJvbGljIGxpbmtzLCBpZiBpdCdzIHN0aWxsIGl0LgojIFZhcmlhYmxlcyB0aGF0IGJlbG9uZyB0byBhIHNlc3Npb24sIGEgY29ubmVjdGlvbiwgYSB0ZXJtaW5hbCBvciBhIHNoZWxsIGFyZW4ndCB0YWtlbi4KIyBFeGl0cyBub256ZXJvLCBwcmludGluZyBub3RoaW5nLCBpZiBTVEFURSBjYW4ndCBiZSByZWFkOyBvdGhlcndpc2UgemVybywgd2hpY2hldmVyIHZhcmlhYmxlcwojIHdlcmUgdGFrZW4uIFNheXMgbm90aGluZyBvbiBzdGRlcnI6IHRoZSBzaGVsbCB0aGF0IHJ1bnMgdGhpcyBzaG93cyBpdC4KIwojIGJhc2VsaW5lIGFuZCByZXBvcnQgYXJlIGZvciB0Y3NoLCB3aGljaCBjYW4ndCBjb21wYXJlIGl0cyB2YXJpYWJsZXMgaXRzZWxmLCB0byByZXBvcnQgaXRzIHN0YXRlCiMgZm9yIENsb25lIFNlc3Npb24gKHNlZSBpdGVybTJfc2hlbGxfaW50ZWdyYXRpb24uenNoKS4gYmFzZWxpbmUgcHJpbnRzLCBpbiBiYXNlNjQgb24gb25lIGxpbmUsCiMgdGhlIGV4cG9ydGVkIHZhcmlhYmxlcyB0aGlzIHdhcyBzdGFydGVkIHdpdGguIHJlcG9ydCBwcmludHMgU1RBVEUsIGluIHRoZSBmb3JtIGFib3ZlIGFuZCBpbgojIGJhc2U2NHVybCwgZm9yIHRoZSBleHBvcnRlZCB2YXJpYWJsZXMgY2hhbmdlZCBzaW5jZSBJVEVSTTJfQ0xPTkVfQkFTRUxJTkUsIHdoaWNoIGJhc2VsaW5lCiMgcHJpbnRlZDogdGhlIGRpcmVjdG9yeSwgTkFNRT1WQUxVRSBmb3IgZWFjaCBvbmUgYWRkZWQgb3IgY2hhbmdlZCwgYW5kIGEgYmFyZSBOQU1FIGZvciBlYWNoIG9uZQojIHJlbW92ZWQuIFdpdGggSVRFUk0yX0NMT05FX0lEIGl0IGFsc28gc2VuZHMgdGhhdCB0byBpVGVybTIgb24gc3RkZXJyIHdoZW4gaXQgZGlmZmVycyBmcm9tCiMgSVRFUk0yX0NMT05FX1JFUE9SVEVELgoKIyByZXBvcnQgd3JpdGVzIHRvIHRoZSBzaGVsbCdzIHN0ZGVyciwga2VwdCBhcyAzLgpleGVjIDM+JjIgMj4vZGV2L251bGwKCiMgVmFsdWVzIGFyZSBwcmludGVkIHdpdGggcHJpbnRmLCB3aGljaCBtdXN0IGJlIHRoZSBzaGVsbCdzIG93bjogYW4gZXh0ZXJuYWwgb25lIHdvdWxkIGdldCB0aGVtIGFzCiMgYXJndW1lbnRzLiBCdWlsdCBpbnRvIGRhc2gsIGJhc2gsIGJ1c3lib3ggYW5kIHpzaCwgYnV0IG5vdCBldmVyeSBrc2guCmNhc2UgJChjb21tYW5kIC12IHByaW50ZikgaW4KICBwcmludGYpIDs7CiAgKikgZXhpdCAxIDs7CmVzYWMKCiMgV2hldGhlciBhIHZhcmlhYmxlIGJlbG9uZ3MgdG8gYSBzZXNzaW9uLCBhIGNvbm5lY3Rpb24sIGEgdGVybWluYWwgb3IgYSBzaGVsbCwgc28gYSBjbG9uZSBuZWl0aGVyCiMgdGFrZXMgbm9yIHNlbmRzIGl0LiBFdmVyeSBzaGVsbCdzIHNjcmlwdCBsZWF2ZXMgb3V0IHRoZSBzYW1lIG5hbWVzLCBzbyBhIHN0YXRlIGdvZXMgdG8gYSBjbG9uZQojIGluIGFub3RoZXIgc2hlbGwgdGhlIHNhbWU6IGtlZXAgdGhlIGxpc3RzIGluIHN0ZXAuCnNraXBzKCkgewogIGNhc2UgJDEgaW4KICAgICcnfFswLTldKnwqWyFBLVphLXowLTlfXSopIHJldHVybiAwIDs7CiAgICBQV0R8X3xPTERQV0R8U0hMVkx8VEVSTXxURVJNX1BST0dSQU18VEVSTV9QUk9HUkFNX1ZFUlNJT058VEVSTV9GRUFUVVJFU3xURVJNX1NFU1NJT05fSUQpIHJldHVybiAwIDs7CiAgICBDT0xPUlRFUk18TENfVEVSTUlOQUx8TENfVEVSTUlOQUxfVkVSU0lPTnxDT0xVTU5TfExJTkVTfFdJTkRPV0lEfEdQR19UVFl8WFBDX1NFUlZJQ0VfTkFNRXxYUENfRkxBR1MpIHJldHVybiAwIDs7CiAgICBUTVVYfFRNVVhfUEFORXxTVFl8V0lORE9XfFpFTExJSnxaRUxMSUpfKnxYREdfU0VTU0lPTl9JRCkgcmV0dXJuIDAgOzsKICAgIFNTSF9DT05ORUNUSU9OfFNTSF9DTElFTlR8U1NIX1RUWXxTU0hfQVVUSF9TT0NLfFNTSF9BR0VOVF9QSUR8RElTUExBWSkgcmV0dXJuIDAgOzsKICAgIFBTMXxQUzJ8UFMzfFBTNHxQUk9NUFR8UFJPTVBUX0NPTU1BTkR8UlBST01QVHxSUFMxfFJQUzJ8VklSVFVBTF9FTlZfUFJPTVBUfF9PTERfVklSVFVBTF8qfF9PTERfRklTSF9QUk9NUFRfT1ZFUlJJREUpIHJldHVybiAwIDs7CiAgICBCQVNIfEJBU0hfKnxCQVNIT1BUU3xTSEVMTE9QVFN8RVVJRHxVSUR8UFBJRHxIT1NUTkFNRXxIT1NUVFlQRXxNQUNIVFlQRXxPU1RZUEUpIHJldHVybiAwIDs7CiAgICBGSVNIX1ZFUlNJT058TlVfVkVSU0lPTnxYT05TSCp8Q1VSUkVOVF9GSUxFfEZJTEVfUFdEfExBU1RfRVhJVF9DT0RFfExBU1RfUkVUVVJOX0NPREV8Q01EX0RVUkFUSU9OX01TKSByZXR1cm4gMCA7OwogICAgSVQyXyp8SVRFUk1fKnxpdGVybTJfKnxfX2l0ZXJtMl8qfF9pdGVybTJfKnxfX2JwXyopIHJldHVybiAwIDs7CiAgICBJVEVSTTJfU1FVRUxDSF8qKSByZXR1cm4gMSA7OwogICAgSVRFUk0yXyopIHJldHVybiAwIDs7CiAgZXNhYwogIHJldHVybiAxCn0KCiMgYmFzZWxpbmUgYW5kIHJlcG9ydCByZWFkIHRoZSB2YXJpYWJsZXMgdGhpcyB3YXMgc3RhcnRlZCB3aXRoLCBzbyBldmVyeXRoaW5nIHRoZXkgc2V0IGlzCiMgcHJlZml4ZWQsIHdoaWNoIHRoZSBuYW1lcyBhYm92ZSBsZWF2ZSBvdXQsIHJhdGhlciB0aGFuIG92ZXJ3cml0ZSBvbmUgb2YgdGhlbS4KY2FzZSAkMSBpbgogIGJhc2VsaW5lfHJlcG9ydCkKICAgICMgU2V0cyBfX2l0ZXJtMl9yZXBseSB0byAkMSBpbiBzaW5nbGUgcXVvdGVzLCB3aXRob3V0IHN0YXJ0aW5nIGEgcHJvY2Vzcy4KICAgIF9faXRlcm0yX3F1b3RlKCkgewogICAgICBfX2l0ZXJtMl9yZXN0PSQxCiAgICAgIF9faXRlcm0yX3JlcGx5PQogICAgICB3aGlsZSA6OyBkbwogICAgICAgIGNhc2UgJF9faXRlcm0yX3Jlc3QgaW4KICAgICAgICAgICpcJyopIF9faXRlcm0yX3JlcGx5PSIkX19pdGVybTJfcmVwbHkke19faXRlcm0yX3Jlc3QlJVwnKn0nXFwnJyI7IF9faXRlcm0yX3Jlc3Q9JHtfX2l0ZXJtMl9yZXN0IypcJ30gOzsKICAgICAgICAgICopIF9faXRlcm0yX3JlcGx5PSInJF9faXRlcm0yX3JlcGx5JF9faXRlcm0yX3Jlc3QnIjsgYnJlYWsgOzsKICAgICAgICBlc2FjCiAgICAgIGRvbmUKICAgIH0KICAgICMgVGFrZW4gZmlyc3QsIHNvIHRoZSBjb21tYW5kcyB0aGlzIHJ1bnMgZG9uJ3QgZ2V0IHRoZW0uCiAgICBfX2l0ZXJtMl9iYXNlbGluZT0ke0lURVJNMl9DTE9ORV9CQVNFTElORS19CiAgICBfX2l0ZXJtMl9pZD0ke0lURVJNMl9DTE9ORV9JRC19CiAgICBfX2l0ZXJtMl9yZXBvcnRlZD0ke0lURVJNMl9DTE9ORV9SRVBPUlRFRC19CiAgICB1bnNldCBJVEVSTTJfQ0xPTkVfQkFTRUxJTkUgSVRFUk0yX0NMT05FX0lEIElURVJNMl9DTE9ORV9SRVBPUlRFRAogICAgIyBUaGUgbmFtZXMgb2YgdGhlIHZhcmlhYmxlcyB0aGlzIHdhcyBzdGFydGVkIHdpdGguIEEgbGluZSBvZiBhIHZhbHVlIGNhbiBsb29rIGxpa2Ugb25lIG9mCiAgICAjIGV4cG9ydCAtcCdzLCBzbyBvbmx5IHRoZSBuYW1lcyBvZiB2YXJpYWJsZXMgdGhhdCBhcmUgc2V0IGNvdW50LgogICAgX19pdGVybTJfbmFtZXM9CiAgICBmb3IgX19pdGVybTJfbmFtZSBpbiAkKGV4cG9ydCAtcCB8IExDX0FMTD1DIHNlZCAtbiAncy9eZXhwb3J0IFwoW0EtWmEtel9dW0EtWmEtejAtOV9dKlwpLiovXDEvcCcpOyBkbwogICAgICBldmFsICJbIC1uIFwiXCR7JF9faXRlcm0yX25hbWUreH1cIiBdIiAmJiBfX2l0ZXJtMl9uYW1lcz0iJF9faXRlcm0yX25hbWVzCiRfX2l0ZXJtMl9uYW1lIgogICAgZG9uZQogICAgaWYgWyAiJDEiID0gYmFzZWxpbmUgXTsgdGhlbgogICAgICAjIFNoZWxsIGNvZGUgdGhhdCBzZXRzIF9faXRlcm0yX2JfTkFNRSBmb3IgZWFjaCBhbmQgX19pdGVybTJfYmFzZWxpbmVfbmFtZXMgdG8gdGhlIG5hbWVzLgogICAgICB7CiAgICAgICAgZm9yIF9faXRlcm0yX25hbWUgaW4gJF9faXRlcm0yX25hbWVzOyBkbwogICAgICAgICAgZXZhbCAiX19pdGVybTJfcXVvdGUgXCJcJHskX19pdGVybTJfbmFtZX1cIiIKICAgICAgICAgIHByaW50ZiAnX19pdGVybTJfYl8lcz0lc1xuJyAiJF9faXRlcm0yX25hbWUiICIkX19pdGVybTJfcmVwbHkiCiAgICAgICAgZG9uZQogICAgICAgIF9faXRlcm0yX3F1b3RlICIkX19pdGVybTJfbmFtZXMiCiAgICAgICAgcHJpbnRmICdfX2l0ZXJtMl9iYXNlbGluZV9uYW1lcz0lc1xuJyAiJF9faXRlcm0yX3JlcGx5IgogICAgICB9IHwgYmFzZTY0IHwgdHIgLWQgJ1xuJwogICAgICBleGl0IDAKICAgIGZpCiAgICAjIE9ubHkgYXNzaWdubWVudHMgb2YgcXVvdGVkIHdvcmRzLCB3aGljaCBiYXNlbGluZSB3cm90ZSwgc28gZXZhbCBqdXN0IHNldHMgdGhlbS4KICAgIF9faXRlcm0yX2Jhc2VsaW5lPSQocHJpbnRmICclcycgIiRfX2l0ZXJtMl9iYXNlbGluZSIgfCBiYXNlNjQgLWQgMj4vZGV2L251bGwpIHx8IGV4aXQgMQogICAgZXZhbCAiJF9faXRlcm0yX2Jhc2VsaW5lIiB8fCBleGl0IDEKICAgICMgVGhlIGludGVncmF0aW9uIHNjcmlwdCBtb3ZlcyBpdDIncyBkaXJlY3RvcnkgdG8gdGhlIGZyb250IG9mIFBBVEggYWZ0ZXIgdGhlIGJhc2VsaW5lIGlzCiAgICAjIHRha2VuLCB3aGljaCBzaG91bGRuJ3QgY291bnQgYXMgYSBjaGFuZ2UuCiAgICBfX2l0ZXJtMl9iaW49JEhPTUUvLml0ZXJtMi9iaW4KICAgIGlmIFsgLW4gIiR7X19pdGVybTJfYl9QQVRIK3h9IiBdICYmIFsgLWQgIiRfX2l0ZXJtMl9iaW4iIF07IHRoZW4KICAgICAgX19pdGVybTJfcmVzdD0kX19pdGVybTJfYl9QQVRICiAgICAgIF9faXRlcm0yX2JfUEFUSD0kX19pdGVybTJfYmluCiAgICAgIHdoaWxlIFsgLW4gIiRfX2l0ZXJtMl9yZXN0IiBdOyBkbwogICAgICAgIF9faXRlcm0yX2Rpcj0ke19faXRlcm0yX3Jlc3QlJToqfQogICAgICAgIGNhc2UgJF9faXRlcm0yX3Jlc3QgaW4gKjoqKSBfX2l0ZXJtMl9yZXN0PSR7X19pdGVybTJfcmVzdCMqOn0gOzsgKikgX19pdGVybTJfcmVzdD0gOzsgZXNhYwogICAgICAgIFsgIiRfX2l0ZXJtMl9kaXIiID0gIiRfX2l0ZXJtMl9iaW4iIF0gfHwgX19pdGVybTJfYl9QQVRIPSRfX2l0ZXJtMl9iX1BBVEg6JF9faXRlcm0yX2RpcgogICAgICBkb25lCiAgICBmaQogICAgX19pdGVybTJfZGlyZWN0b3J5PSRQV0QKICAgIFsgLW4gIiRfX2l0ZXJtMl9kaXJlY3RvcnkiIF0gJiYgWyAiJF9faXRlcm0yX2RpcmVjdG9yeSIgLWVmIC4gXSB8fCBfX2l0ZXJtMl9kaXJlY3Rvcnk9JChwd2QgLVApCiAgICBfX2l0ZXJtMl9xdW90ZSAiJF9faXRlcm0yX2RpcmVjdG9yeSIKICAgIF9faXRlcm0yX3dvcmRzPSRfX2l0ZXJtMl9yZXBseQogICAgZm9yIF9faXRlcm0yX25hbWUgaW4gJF9faXRlcm0yX25hbWVzOyBkbwogICAgICBza2lwcyAiJF9faXRlcm0yX25hbWUiICYmIGNvbnRpbnVlCiAgICAgIGV2YWwgIl9faXRlcm0yX3ZhbHVlPVwkeyRfX2l0ZXJtMl9uYW1lfTsgX19pdGVybTJfd2FzPVwke19faXRlcm0yX2JfJF9faXRlcm0yX25hbWUtfTsgX19pdGVybTJfaGFkPVwke19faXRlcm0yX2JfJF9faXRlcm0yX25hbWUreH0iCiAgICAgIFsgLW4gIiRfX2l0ZXJtMl9oYWQiIF0gJiYgWyAiJF9faXRlcm0yX3dhcyIgPSAiJF9faXRlcm0yX3ZhbHVlIiBdICYmIGNvbnRpbnVlCiAgICAgIF9faXRlcm0yX3F1b3RlICIkX19pdGVybTJfbmFtZT0kX19pdGVybTJfdmFsdWUiCiAgICAgIF9faXRlcm0yX3dvcmRzPSIkX19pdGVybTJfd29yZHMgJF9faXRlcm0yX3JlcGx5IgogICAgZG9uZQogICAgZm9yIF9faXRlcm0yX25hbWUgaW4gJHtfX2l0ZXJtMl9iYXNlbGluZV9uYW1lcy19OyBkbwogICAgICBza2lwcyAiJF9faXRlcm0yX25hbWUiICYmIGNvbnRpbnVlCiAgICAgIGNhc2UgIgokX19pdGVybTJfbmFtZXMKIiBpbgogICAgICAgICoiCiRfX2l0ZXJtMl9uYW1lCiIqKSA7OwogICAgICAgICopIF9faXRlcm0yX3dvcmRzPSIkX19pdGVybTJfd29yZHMgJyRfX2l0ZXJtMl9uYW1lJyIgOzsKICAgICAgZXNhYwogICAgZG9uZQogICAgX19pdGVybTJfZW5jb2RlZD0kKHByaW50ZiAnJXMnICIkX19pdGVybTJfd29yZHMiIHwgYmFzZTY0IHwgdHIgLWQgJ1xuPScgfCB0ciAnKy8nICctXycpCiAgICAjIElURVJNMl9DTE9ORV9JRCBpcyB0aGUgdG9rZW4gYW5kIGtleSwgVE9LRU46S0VZLCBnaXZlbiBoZXJlIGluIHRoZSBlbnZpcm9ubWVudCByYXRoZXIgdGhhbgogICAgIyBhcyBhcmd1bWVudHMsIHdoaWNoIGFueSB1c2VyIGNhbiByZWFkLiBUaGUgcmVwb3J0IGdvZXMgb3V0IG9ubHkgaWYgdGhlIHN0YXRlIGNoYW5nZWQgc2luY2UKICAgICMgSVRFUk0yX0NMT05FX1JFUE9SVEVELCB0aGUgbGFzdCBvbmUsIGFuZCBpbiBhbnkgY2FzZSB0aGUgc3RhdGUgaXMgcHJpbnRlZCB0byBiZSB0aGF0IG5leHQKICAgICMgdGltZS4KICAgIGlmIFsgLW4gIiRfX2l0ZXJtMl9pZCIgXSAmJiBbIC1uICIkX19pdGVybTJfZW5jb2RlZCIgXSAmJiBbICIkX19pdGVybTJfZW5jb2RlZCIgIT0gIiRfX2l0ZXJtMl9yZXBvcnRlZCIgXTsgdGhlbgogICAgICBwcmludGYgJ1wwMzNdMTMzNztDbG9uZVN0YXRlPSVzOiVzXDAwNycgIiRfX2l0ZXJtMl9pZCIgIiRfX2l0ZXJtMl9lbmNvZGVkIiA+JjMKICAgIGZpCiAgICBwcmludGYgJyVzJyAiJF9faXRlcm0yX2VuY29kZWQiCiAgICBleGl0IDAKICAgIDs7CmVzYWMKZm9ybWF0PSQxCgojIE5hbWVzIGFyZSBtYXRjaGVkIGJ5dGUgYnkgYnl0ZTogaW4gYW5vdGhlciBsb2NhbGUgc29tZSBzaGVsbHMgdGFrZSBsZXR0ZXJzIG91dHNpZGUgQVNDSUkgZm9yCiMgb25lcyBpbiBBLVouCkxDX0FMTD1DCmV4cG9ydCBMQ19BTEwKc3RhdGU9JHtJVEVSTTJfQ0xPTkVfU1RBVEUtfQp1bnNldCBJVEVSTTJfQ0xPTkVfU1RBVEUKZW5jb2RlZD0kKHByaW50ZiAnJXMnICIkc3RhdGUiIHwgdHIgLS0gJy1fJyAnKy8nKQpjYXNlICRlbmNvZGVkIGluCiAgJyd8KlshQS1aYS16MC05Ky9dKikgZXhpdCAxIDs7CmVzYWMKd2hpbGUgWyAkKCggJHsjZW5jb2RlZH0gJSA0ICkpIC1uZSAwIF07IGRvIGVuY29kZWQ9IiRlbmNvZGVkPSI7IGRvbmUKZGVjb2RlZD0kKHByaW50ZiAnJXMnICIkZW5jb2RlZCIgfCBiYXNlNjQgLWQgMj4vZGV2L251bGwpIHx8IGV4aXQgMQojIE9ubHkgcXVvdGVkIHdvcmRzLCB3aGljaCBpVGVybTIgd3JvdGUsIHNvIGV2YWwganVzdCBzcGxpdHMgdGhlbS4KZXZhbCAic2V0IC0tICRkZWNvZGVkIiAyPi9kZXYvbnVsbCB8fCBleGl0IDEKWyAkIyAtZ3QgMCBdIHx8IGV4aXQgMQpkaXJlY3Rvcnk9JDEKc2hpZnQKCiMgV2hldGhlciBOQU1FPVZBTFVFIG9yIGEgYmFyZSBOQU1FIGluICQxIGlzIHRvIGJlIHRha2VuOyBzZXRzIG5hbWUsIGFuZCB2YWx1ZSBmb3IgTkFNRT1WQUxVRS4KIyBMZWF2ZXMgdW5zZXR0aW5nIGVtcHR5IGZvciBOQU1FPVZBTFVFIGFuZCBzZXRzIGl0IHRvIDEgZm9yIE5BTUUuCnRha2UoKSB7CiAgbmFtZT0kezElJT0qfQogIGNhc2UgJDEgaW4KICAgICo9KikgdmFsdWU9JHsxIyo9fTsgdW5zZXR0aW5nPSA7OwogICAgKikgdmFsdWU9OyB1bnNldHRpbmc9MSA7OwogIGVzYWMKICAhIHNraXBzICIkbmFtZSIKfQoKZm9yIGVudHJ5IGluICIkQCI7IGRvCiAgY2FzZSAkZW50cnkgaW4KICAgIFBXRD0qKQogICAgICBpZiBbICIke2VudHJ5I1BXRD19IiAtZWYgIiRkaXJlY3RvcnkiIF07IHRoZW4KICAgICAgICBkaXJlY3Rvcnk9JHtlbnRyeSNQV0Q9fQogICAgICBmaQogICAgICA7OwogIGVzYWMKZG9uZQoKIyBTZXRzIHJlcGx5IHRvICQxIGFzIGEgc2luZ2xlLXF1b3RlZCB0Y3NoIHdvcmQuIHRjc2ggZXhwYW5kcyBoaXN0b3J5IGV2ZW4gaW4gc2luZ2xlIHF1b3RlcywgYW5kCiMgYSBuZXdsaW5lIGluIHRoZW0gbmVlZHMgYSBiYWNrc2xhc2guIE9uZSBzZWQgcGFzcyBkb2VzIGFsbCB0aHJlZSwgc28gYSBsb25nIHZhbHVlIHdpdGggbWFueSBvZgojIHRoZW0gZG9lc24ndCB0YWtlIGxvbmc7IG1vc3QgdmFsdWVzIGhhdmUgbm9uZS4gVGhlIHgga2VlcHMgdGhlIHZhbHVlJ3MgdHJhaWxpbmcgbmV3bGluZXMgZnJvbQojIGNvbW1hbmQgc3Vic3RpdHV0aW9uLCBhbmQgdGhlIG5ld2xpbmUgcHJpbnRmIGFkZHMgaXMgdGFrZW4gYmFjayBvZmYuCnRjc2hfcXVvdGUoKSB7CiAgY2FzZSAkMSBpbgogICAgKltcJyFdKnwqIgoiKikKICAgICAgcmVwbHk9JChwcmludGYgJyVzXG4nICIkMSIgfCBzZWQgLWUgInMvJy8nXFxcXCcnL2ciIC1lICdzLyEvXFwhL2cnIC1lICckIXMvJC9cXC8nOyBwcmludGYgeCkKICAgICAgcmVwbHk9JHtyZXBseSV4fQogICAgICByZXBseT0ke3JlcGx5JSIKIn0KICAgICAgOzsKICAgICopIHJlcGx5PSQxIDs7CiAgZXNhYwogIHJlcGx5PSInJHJlcGx5JyIKfQoKY2FzZSAkZm9ybWF0IGluCiAgbnVsKQogICAgcHJpbnRmICclc1wwJyAiJGRpcmVjdG9yeSIKICAgIGZvciBlbnRyeSBpbiAiJEAiOyBkbwogICAgICBpZiAhIHRha2UgIiRlbnRyeSI7IHRoZW4KICAgICAgICA6CiAgICAgIGVsaWYgWyAtbiAiJHVuc2V0dGluZyIgXTsgdGhlbgogICAgICAgIHByaW50ZiAtLSAnLSVzXDBcMCcgIiRuYW1lIgogICAgICBlbHNlCiAgICAgICAgcHJpbnRmICclc1wwJXNcMCcgIiRuYW1lIiAiJHZhbHVlIgogICAgICBmaQogICAgZG9uZQogICAgOzsKICB0Y3NoKQogICAgZm9yIGVudHJ5IGluICIkQCI7IGRvCiAgICAgIGlmICEgdGFrZSAiJGVudHJ5IjsgdGhlbgogICAgICAgIDoKICAgICAgZWxpZiBbIC1uICIkdW5zZXR0aW5nIiBdOyB0aGVuCiAgICAgICAgcHJpbnRmICd1bnNldGVudiAlc1xuJyAiJG5hbWUiCiAgICAgIGVsc2UKICAgICAgICB0Y3NoX3F1b3RlICIkdmFsdWUiCiAgICAgICAgcHJpbnRmICdzZXRlbnYgJXMgJXNcbicgIiRuYW1lIiAiJHJlcGx5IgogICAgICBmaQogICAgZG9uZQogICAgdGNzaF9xdW90ZSAiJGRpcmVjdG9yeSIKICAgIHByaW50ZiAnc2V0IF9pdGVybTJfY2xvbmVfZGlyZWN0b3J5ID0gJXNcbicgIiRyZXBseSIKICAgIDs7CiAgKikKICAgIGV4aXQgMQogICAgOzsKZXNhYwo=' | base64 -d | /bin/sh -s -- nul | string split0)
        set -e ITERM2_CLONE_STATE
        test (count $__iterm2_fields) -gt 0; or return
        # A virtual environment config.fish activated would otherwise come back over the cloned
        # PATH.
        if set -q VIRTUAL_ENV; and functions -q deactivate
            deactivate
        end
        for __iterm2_name in VIRTUAL_ENV VIRTUAL_ENV_PROMPT _OLD_VIRTUAL_PATH _OLD_VIRTUAL_PYTHONHOME _OLD_FISH_PROMPT_OVERRIDE
            set -e $__iterm2_name
        end
        # Counted once: counting a long list on every turn would make this take time in the
        # square of its length.
        set -l __iterm2_count (count $__iterm2_fields)
        set -l __iterm2_i 2
        while test $__iterm2_i -lt $__iterm2_count
            # A variable fish keeps for itself, like a read-only one, is left alone. -NAME is one
            # the other shell unset.
            set -l __iterm2_name $__iterm2_fields[$__iterm2_i]
            if string match -q -- '-*' $__iterm2_name
                set -e (string sub -s 2 -- $__iterm2_name) 2>/dev/null
            else
                set -gx $__iterm2_name $__iterm2_fields[(math $__iterm2_i + 1)] 2>/dev/null
            end
            set __iterm2_i (math $__iterm2_i + 2)
        end
        if test -n "$__iterm2_fields[1]"
            cd $__iterm2_fields[1] 2>/dev/null
        end
        if set -q VIRTUAL_ENV; and test -r "$VIRTUAL_ENV/bin/activate.fish"
            set -l __iterm2_venv $VIRTUAL_ENV
            set -l __iterm2_rest
            for __iterm2_dir in $PATH
                if test "$__iterm2_dir" != "$__iterm2_venv/bin"
                    set __iterm2_rest $__iterm2_rest $__iterm2_dir
                end
            end
            set -gx PATH $__iterm2_rest
            set -e VIRTUAL_ENV
            source "$__iterm2_venv/bin/activate.fish"
        end
        __iterm2_put_it2_first
    end
    if set -q IT2_FISH_XDG_DATA_DIRS; and not functions -q __it2_schedule
        __iterm2_load_clone_state
    else
        function __iterm2_load_clone_state_at_first_prompt --on-event fish_prompt
            functions -e __iterm2_load_clone_state_at_first_prompt
            __iterm2_load_clone_state
        end
    end
end

# it2 CLI over iTerm2 SSH integration: define it2 (materializing the embedded copy,
# named by content hash, on first use) unless it2 already exists. `type -q` also
# detects an existing function/alias; fish's `command -v` (--search) would not and
# would silently clobber a user-defined it2.
if not type -q it2
    function it2
        set -l it2_py "$HOME/.iterm2/it2.ddebe7a4289ca3cc.py"
        if not test -f "$it2_py"
            if not command -v python3 > /dev/null 2>&1
                echo "it2: python3 is required" >&2
                return 1
            end
            python3 -c 'import base64,gzip,os,sys,tempfile; d=os.path.expanduser("~/.iterm2"); os.makedirs(d,exist_ok=True); data=gzip.decompress(base64.b64decode(sys.argv[1])); fd,tmp=tempfile.mkstemp(dir=d); os.write(fd,data); os.close(fd); os.replace(tmp,sys.argv[2])' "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" "$it2_py"; or return 1
        end
        command python3 "$it2_py" $argv
    end
end
