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

# Note that tcsh doesn't allow the prompt to end in an escape code so the terminal space here is required. iTerm2 ignores spaces after this code.
# This is the second version of this script. It rejects "screen" terminals and uses aliases to make the code readable.

# Prevent the script from running twice.
if ( ! ($?iterm2_shell_integration_installed)) then
  # Make sure this is an interactive shell.
  if ($?prompt) then

    # Define aliases for the start and end of OSC escape codes used by shell integration.
    if ( ! ($?ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX)) then
      setenv ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX ""
    endif

    # Inside tmux (TERM=tmux*, or $TMUX set when tmux uses a screen* TERM), tmux Integration passes
    # the escape codes on intact and plain tmux discards them, so this loads; TERM=tmux* also
    # reaches a host sshed to from a tmux pane. So does TERM=screen-256color, which many tmux users
    # set. Other screen* TERMs without $TMUX are screen, or tmux beyond an ssh hop, and are skipped. ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX forces it on.
    set _iterm2_in_tmux = 0
    if ( $?TMUX ) then
      if ( "$TMUX" != "" ) set _iterm2_in_tmux = 1
    endif
    if ( ( x"$ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX" != x || $_iterm2_in_tmux || "$TERM" !~ screen* || x"$TERM" == xscreen-256color ) && x"$TERM" != xlinux && x"$TERM" != xdumb ) then


      set iterm2_shell_integration_installed="yes"

      # `it2 clone` opened this shell to pick up where another left off. ITERM2_CLONE_STATE holds
      # the other shell's directory and exported variables. It's taken out of the environment, so
      # nothing started later gets it, and loaded now, where Shell Integration is sourced (usually
      # at the end of .tcshrc), so the startup files don't override it. clone-state.sh, carried
      # here in base64, turns it into setenv commands in a file, which is sourced. A Python
      # virtual environment is activated again, so deactivate and its prompt work, once the
      # prompt is marked below: as one activated at a prompt would be, so that its deactivate
      # brings back the marked prompt.
      if ( $?ITERM2_CLONE_STATE ) then
        set _iterm2_clone_state = "$ITERM2_CLONE_STATE"
        unsetenv ITERM2_CLONE_STATE
        # mktemp finds TMPDIR itself: in the backquotes tcsh would read a $ in it again. GNU's
        # can't when TMPDIR is missing or read-only, so then it's /tmp. sh, to hide its complaint.
        set _iterm2_clone_file = "`/bin/sh -c 'mktemp 2>/dev/null || mktemp /tmp/iterm2.XXXXXX 2>/dev/null'`"
        if ( "$_iterm2_clone_file" != "" ) then
          # The state goes to sh in its environment, never as an argument, which any user can
          # read, and only while it runs. Not through env, which would take it as an argument.
          setenv ITERM2_CLONE_STATE "$_iterm2_clone_state"
          printf '%s' 'IyBSZWFkcyB0aGUgc3RhdGUgYGl0MiBjbG9uZWAgc2VuZHMgdG8gYSBuZXcgc2hlbGwsIGZvciB0aGUgc2hlbGxzIHdob3NlIG93biBzeW50YXggY2FuJ3QgdGFrZSBpdAojIGFwYXJ0IChmaXNoLCBudXNoZWxsLCB4b25zaCBhbmQgdGNzaCkuIFRoZWlyIHNjcmlwdHMgY2FycnkgdGhpcyBmaWxlIGluIGJhc2U2NCBhbmQgcnVuIGl0IHdpdGgKIyBzaCAtcywgc28gdGhlIHJ1bGVzIGZvciB3aGljaCB2YXJpYWJsZXMgdG8gdGFrZSBsaXZlIGluIG9uZSBwbGFjZTsgenNoIGFuZCBiYXNoIGRvIHRoZSBzYW1lIGluCiMgdGhlaXIgb3duIHN5bnRheC4KIwojIFVzYWdlOiBJVEVSTTJfQ0xPTkVfU1RBVEU9U1RBVEUgc2ggLXMgLS0gRk9STUFUCiMKIyBTVEFURSBpcyBzaW5nbGUtcXVvdGVkIHNoZWxsIHdvcmRzIGluIGJhc2U2NCAod2l0aCAtIGFuZCBfIGZvciArIGFuZCAvLCB1bnBhZGRlZCksIHRoZSBvdGhlcgojIHNoZWxsJ3MgZGlyZWN0b3J5IGFuZCB0aGVuIE5BTUU9VkFMVUUgZm9yIGVhY2ggb2YgaXRzIGV4cG9ydGVkIHZhcmlhYmxlcywgd2hpY2ggbWF5IHdlbGwgaG9sZAojIHNlY3JldHMuIFNvIGl0IGNvbWVzIGluIHRoZSBlbnZpcm9ubWVudCwgd2hpY2ggb25seSBpdHMgb3duZXIgY2FuIHJlYWQsIGFuZCBuZXZlciBnb2VzIGluIGFuCiMgYXJndW1lbnQsIHRvIHRoaXMgb3IgYW55IGNvbW1hbmQgdGhpcyBydW5zOiBhbnkgdXNlciBjYW4gcmVhZCBhIHByb2Nlc3MncyBhcmd1bWVudHMuIFZhbHVlcyBnbwojIHRvIG90aGVyIGNvbW1hbmRzIG9ubHkgb24gdGhlaXIgaW5wdXQuCiMgRk9STUFUIHNheXMgaG93IHRvIHByaW50IHdoYXQgdG8gdGFrZToKIyAgIG51bCAgIHRoZSBkaXJlY3RvcnksIHRoZW4gZWFjaCBuYW1lIGFuZCBpdHMgdmFsdWUsIGVhY2ggZm9sbG93ZWQgYnkgYSBOVUwgYnl0ZQojICAgdGNzaCAgYSBzZXRlbnYgY29tbWFuZCBmb3IgZWFjaCB2YXJpYWJsZSwgdGhlbiBvbmUgc2V0dGluZyBfaXRlcm0yX2Nsb25lX2RpcmVjdG9yeQojIFRoZSBkaXJlY3RvcnkgaXMgdGhlIG90aGVyIHNoZWxsJ3Mgb3duIG5hbWUgZm9yIGl0LCB0aHJvdWdoIHN5bWJvbGljIGxpbmtzLCBpZiBpdCdzIHN0aWxsIGl0LgojIFZhcmlhYmxlcyB0aGF0IGJlbG9uZyB0byBhIHNlc3Npb24sIGEgY29ubmVjdGlvbiwgYSB0ZXJtaW5hbCBvciBhIHNoZWxsIGFyZW4ndCB0YWtlbi4KIyBFeGl0cyBub256ZXJvLCBwcmludGluZyBub3RoaW5nLCBpZiBTVEFURSBjYW4ndCBiZSByZWFkOyBvdGhlcndpc2UgemVybywgd2hpY2hldmVyIHZhcmlhYmxlcwojIHdlcmUgdGFrZW4uIFNheXMgbm90aGluZyBvbiBzdGRlcnI6IHRoZSBzaGVsbCB0aGF0IHJ1bnMgdGhpcyBzaG93cyBpdC4KCiMgTmFtZXMgYXJlIG1hdGNoZWQgYnl0ZSBieSBieXRlOiBpbiBhbm90aGVyIGxvY2FsZSBzb21lIHNoZWxscyB0YWtlIGxldHRlcnMgb3V0c2lkZSBBU0NJSSBmb3IKIyBvbmVzIGluIEEtWi4KTENfQUxMPUMKZXhwb3J0IExDX0FMTApleGVjIDI+L2Rldi9udWxsCgpmb3JtYXQ9JDEKc3RhdGU9JHtJVEVSTTJfQ0xPTkVfU1RBVEUtfQp1bnNldCBJVEVSTTJfQ0xPTkVfU1RBVEUKIyBWYWx1ZXMgYXJlIHByaW50ZWQgd2l0aCBwcmludGYsIHdoaWNoIG11c3QgYmUgdGhlIHNoZWxsJ3Mgb3duOiBhbiBleHRlcm5hbCBvbmUgd291bGQgZ2V0IHRoZW0gYXMKIyBhcmd1bWVudHMuIEJ1aWx0IGludG8gZGFzaCwgYmFzaCwgYnVzeWJveCBhbmQgenNoLCBidXQgbm90IGV2ZXJ5IGtzaC4KY2FzZSAkKGNvbW1hbmQgLXYgcHJpbnRmKSBpbgogIHByaW50ZikgOzsKICAqKSBleGl0IDEgOzsKZXNhYwplbmNvZGVkPSQocHJpbnRmICclcycgIiRzdGF0ZSIgfCB0ciAtLSAnLV8nICcrLycpCmNhc2UgJGVuY29kZWQgaW4KICAnJ3wqWyFBLVphLXowLTkrL10qKSBleGl0IDEgOzsKZXNhYwp3aGlsZSBbICQoKCAkeyNlbmNvZGVkfSAlIDQgKSkgLW5lIDAgXTsgZG8gZW5jb2RlZD0iJGVuY29kZWQ9IjsgZG9uZQpkZWNvZGVkPSQocHJpbnRmICclcycgIiRlbmNvZGVkIiB8IGJhc2U2NCAtZCAyPi9kZXYvbnVsbCkgfHwgZXhpdCAxCiMgT25seSBxdW90ZWQgd29yZHMsIHdoaWNoIGlUZXJtMiB3cm90ZSwgc28gZXZhbCBqdXN0IHNwbGl0cyB0aGVtLgpldmFsICJzZXQgLS0gJGRlY29kZWQiIDI+L2Rldi9udWxsIHx8IGV4aXQgMQpbICQjIC1ndCAwIF0gfHwgZXhpdCAxCmRpcmVjdG9yeT0kMQpzaGlmdAoKIyBXaGV0aGVyIE5BTUU9VkFMVUUgaW4gJDEgaXMgdG8gYmUgdGFrZW47IHNldHMgbmFtZSBhbmQgdmFsdWUuCnRha2UoKSB7CiAgY2FzZSAkMSBpbgogICAgKj0qKSA7OwogICAgKikgcmV0dXJuIDEgOzsKICBlc2FjCiAgbmFtZT0kezElJT0qfQogIHZhbHVlPSR7MSMqPX0KICAjIFRoZSBzYW1lIGFzIHpzaC5pbiBhbmQgYmFzaC4xIGxlYXZlIG91dCwgcGx1cyBmaXNoJ3MsIG51c2hlbGwncyBhbmQgeG9uc2gncyBvd246IGtlZXAgdGhlCiAgIyB0aHJlZSBsaXN0cyBpbiBzdGVwLgogIGNhc2UgJG5hbWUgaW4KICAgICcnfFswLTldKnwqWyFBLVphLXowLTlfXSopIHJldHVybiAxIDs7CiAgICBQV0R8X3xPTERQV0R8U0hMVkx8VEVSTXxURVJNX1BST0dSQU18VEVSTV9QUk9HUkFNX1ZFUlNJT058VEVSTV9GRUFUVVJFU3xURVJNX1NFU1NJT05fSUQpIHJldHVybiAxIDs7CiAgICBDT0xPUlRFUk18TENfVEVSTUlOQUx8TENfVEVSTUlOQUxfVkVSU0lPTnxDT0xVTU5TfExJTkVTfFdJTkRPV0lEfEdQR19UVFkpIHJldHVybiAxIDs7CiAgICBUTVVYfFRNVVhfUEFORXxTVFl8V0lORE9XfFpFTExJSnxaRUxMSUpfKnxYREdfU0VTU0lPTl9JRCkgcmV0dXJuIDEgOzsKICAgIFNTSF9DT05ORUNUSU9OfFNTSF9DTElFTlR8U1NIX1RUWXxTU0hfQVVUSF9TT0NLfFNTSF9BR0VOVF9QSUR8RElTUExBWSkgcmV0dXJuIDEgOzsKICAgIFBTMXxQUzJ8UFMzfFBTNHxQUk9NUFR8UFJPTVBUX0NPTU1BTkR8VklSVFVBTF9FTlZfUFJPTVBUfF9PTERfVklSVFVBTF8qfF9PTERfRklTSF9QUk9NUFRfT1ZFUlJJREUpIHJldHVybiAxIDs7CiAgICBCQVNIfEJBU0hfKnxCQVNIT1BUU3xTSEVMTE9QVFN8RVVJRHxVSUR8UFBJRHxIT1NUTkFNRXxIT1NUVFlQRXxNQUNIVFlQRXxPU1RZUEUpIHJldHVybiAxIDs7CiAgICBGSVNIX1ZFUlNJT058TlVfVkVSU0lPTnxYT05TSCp8Q1VSUkVOVF9GSUxFfEZJTEVfUFdEfExBU1RfRVhJVF9DT0RFfENNRF9EVVJBVElPTl9NUykgcmV0dXJuIDEgOzsKICAgIElUMl8qfElURVJNXyopIHJldHVybiAxIDs7CiAgICBJVEVSTTJfU1FVRUxDSF8qKSA7OwogICAgSVRFUk0yXyopIHJldHVybiAxIDs7CiAgZXNhYwogIHJldHVybiAwCn0KCmZvciBlbnRyeSBpbiAiJEAiOyBkbwogIGNhc2UgJGVudHJ5IGluCiAgICBQV0Q9KikKICAgICAgaWYgWyAiJHtlbnRyeSNQV0Q9fSIgLWVmICIkZGlyZWN0b3J5IiBdOyB0aGVuCiAgICAgICAgZGlyZWN0b3J5PSR7ZW50cnkjUFdEPX0KICAgICAgZmkKICAgICAgOzsKICBlc2FjCmRvbmUKCiMgU2V0cyByZXBseSB0byAkMSBhcyBhIHNpbmdsZS1xdW90ZWQgdGNzaCB3b3JkLiB0Y3NoIGV4cGFuZHMgaGlzdG9yeSBldmVuIGluIHNpbmdsZSBxdW90ZXMsIGFuZAojIGEgbmV3bGluZSBpbiB0aGVtIG5lZWRzIGEgYmFja3NsYXNoLiBPbmUgc2VkIHBhc3MgZG9lcyBhbGwgdGhyZWUsIHNvIGEgbG9uZyB2YWx1ZSB3aXRoIG1hbnkgb2YKIyB0aGVtIGRvZXNuJ3QgdGFrZSBsb25nOyBtb3N0IHZhbHVlcyBoYXZlIG5vbmUuIFRoZSB4IGtlZXBzIHRoZSB2YWx1ZSdzIHRyYWlsaW5nIG5ld2xpbmVzIGZyb20KIyBjb21tYW5kIHN1YnN0aXR1dGlvbiwgYW5kIHRoZSBuZXdsaW5lIHByaW50ZiBhZGRzIGlzIHRha2VuIGJhY2sgb2ZmLgp0Y3NoX3F1b3RlKCkgewogIGNhc2UgJDEgaW4KICAgICpbXCchXSp8KiIKIiopCiAgICAgIHJlcGx5PSQocHJpbnRmICclc1xuJyAiJDEiIHwgc2VkIC1lICJzLycvJ1xcXFwnJy9nIiAtZSAncy8hL1xcIS9nJyAtZSAnJCFzLyQvXFwvJzsgcHJpbnRmIHgpCiAgICAgIHJlcGx5PSR7cmVwbHkleH0KICAgICAgcmVwbHk9JHtyZXBseSUiCiJ9CiAgICAgIDs7CiAgICAqKSByZXBseT0kMSA7OwogIGVzYWMKICByZXBseT0iJyRyZXBseSciCn0KCmNhc2UgJGZvcm1hdCBpbgogIG51bCkKICAgIHByaW50ZiAnJXNcMCcgIiRkaXJlY3RvcnkiCiAgICBmb3IgZW50cnkgaW4gIiRAIjsgZG8KICAgICAgaWYgdGFrZSAiJGVudHJ5IjsgdGhlbgogICAgICAgIHByaW50ZiAnJXNcMCVzXDAnICIkbmFtZSIgIiR2YWx1ZSIKICAgICAgZmkKICAgIGRvbmUKICAgIDs7CiAgdGNzaCkKICAgIGZvciBlbnRyeSBpbiAiJEAiOyBkbwogICAgICBpZiB0YWtlICIkZW50cnkiOyB0aGVuCiAgICAgICAgdGNzaF9xdW90ZSAiJHZhbHVlIgogICAgICAgIHByaW50ZiAnc2V0ZW52ICVzICVzXG4nICIkbmFtZSIgIiRyZXBseSIKICAgICAgZmkKICAgIGRvbmUKICAgIHRjc2hfcXVvdGUgIiRkaXJlY3RvcnkiCiAgICBwcmludGYgJ3NldCBfaXRlcm0yX2Nsb25lX2RpcmVjdG9yeSA9ICVzXG4nICIkcmVwbHkiCiAgICA7OwogICopCiAgICBleGl0IDEKICAgIDs7CmVzYWMK' | base64 -d | /bin/sh -s -- tcsh >! "$_iterm2_clone_file"
          unsetenv ITERM2_CLONE_STATE
          if ( ! -z "$_iterm2_clone_file" ) then
            # A virtual environment the startup files activated would otherwise come back over
            # the cloned PATH.
            # The then form, because tcsh doesn't expand an alias in a one-line if.
            if ( $?VIRTUAL_ENV ) then
              if ( "`alias deactivate`" != "" ) then
                deactivate
              endif
            endif
            unsetenv VIRTUAL_ENV VIRTUAL_ENV_PROMPT
            unset _OLD_VIRTUAL_PATH _OLD_VIRTUAL_PROMPT
            source "$_iterm2_clone_file"
            # Values go in with :q, as "$x" fails on a newline.
            if ( $_iterm2_clone_directory:q != "" ) cd $_iterm2_clone_directory:q >& /dev/null
            if ( $?VIRTUAL_ENV ) then
              if ( -r $VIRTUAL_ENV:q/bin/activate.csh ) then
                set _iterm2_clone_venv = $VIRTUAL_ENV:q
                set _iterm2_rest = ( )
                foreach _iterm2_dir ( $path:q )
                  if ( $_iterm2_dir:q != $_iterm2_clone_venv:q/bin ) set _iterm2_rest = ( $_iterm2_rest:q $_iterm2_dir:q )
                end
                set path = ( $_iterm2_rest:q )
                unsetenv VIRTUAL_ENV
                unset _iterm2_rest _iterm2_dir
              endif
            endif
            unset _iterm2_clone_directory
          endif
          rm -f "$_iterm2_clone_file"
        endif
        unset _iterm2_clone_state _iterm2_clone_file
      endif

      # Make Option-Left and Option-Right move by word, as they do in other macOS terminals. iTerm2
      # sends them as Alt-arrows (modifier 3), or with modifier 9 when Option isn't treated as Alt.
      # A key already bound is left alone, so a binding of your own wins if it comes first. Set
      # ITERM2_SQUELCH_KEY_BINDINGS before this script is sourced to bind nothing. A later
      # `bindkey -e` or `bindkey -v` clears them, as it does every arrow key's binding. One command
      # substitution asks about all eight keys, a line each, to start one process rather than eight;
      # the keys are written out because a ; in a variable would end the command in backquotes.
      if ( ! $?ITERM2_SQUELCH_KEY_BINDINGS ) then
        set _iterm2_bound = ( "`bindkey '^[[1;3D'; bindkey '^[[1;9D'; bindkey '^[[1;3C'; bindkey '^[[1;9C'; bindkey -a '^[[1;3D'; bindkey -a '^[[1;9D'; bindkey -a '^[[1;3C'; bindkey -a '^[[1;9C'`" )
        if ( $#_iterm2_bound == 8 ) then
          if ( "$_iterm2_bound[1]" =~ Unbound* ) bindkey '^[[1;3D' backward-word
          if ( "$_iterm2_bound[2]" =~ Unbound* ) bindkey '^[[1;9D' backward-word
          if ( "$_iterm2_bound[3]" =~ Unbound* ) bindkey '^[[1;3C' forward-word
          if ( "$_iterm2_bound[4]" =~ Unbound* ) bindkey '^[[1;9C' forward-word
          if ( "$_iterm2_bound[5]" =~ Unbound* ) bindkey -a '^[[1;3D' backward-word
          if ( "$_iterm2_bound[6]" =~ Unbound* ) bindkey -a '^[[1;9D' backward-word
          if ( "$_iterm2_bound[7]" =~ Unbound* ) bindkey -a '^[[1;3C' forward-word
          if ( "$_iterm2_bound[8]" =~ Unbound* ) bindkey -a '^[[1;9C' forward-word
        endif
        unset _iterm2_bound
      endif

      # OSC 133 aid: per-SHELL identifier the receiver uses to target a
      # specific mark for D-by-aid (and cascade-close when an outer
      # command like ssh dies before its inner remote shell's D arrives).
      #
      # tcsh limitation: unlike bash/zsh/fish, tcsh's `set prompt=...`
      # captures the A/B sequences at script-source time via backticks
      # rather than re-evaluating per prompt. We can't make the aid
      # change per-command without restructuring the prompt mechanism,
      # so the aid is constant per shell session. That still
      # disambiguates local vs remote shells in nested ssh (PIDs and
      # start times differ between the outer and inner shells), which
      # is the main use case, but D-by-aid within one tcsh session
      # always targets the most-recently created mark, equivalent to
      # today's topmost-open behavior. tcsh has no $RANDOM/$random; $$
      # (PID) plus `date +%s` (POSIX-standard since 2001, supported on
      # macOS / Linux / *BSD / AIX 5.3+ / Solaris 10+) is the most
      # portable per-shell identifier available at source time.
      set _iterm2_current_aid = "tcsh-$$-`date +%s`"

      alias _iterm2_start 'printf "\033]"'
      alias _iterm2_end 'printf "\007"'
      alias _iterm2_end_prompt 'printf "\007"'

      # Define aliases for printing the current hostname
      # If hostname -f is slow to run on your system, set iterm2_hostname before sourcing this script.
      if ( ! ($?iterm2_hostname)) then
          # hostname is fast on macOS so don't cache it. This lets us have an up to date value if it
          # changes because you connect to a VPN, for example.
          if ( `uname` != Darwin ) then
              set iterm2_hostname=`hostname -f |& cat || false`
              # some flavors of BSD (i.e. NetBSD and OpenBSD) don't have the -f option
              if ( $status != 0 ) then
                  set iterm2_hostname=`hostname`
              endif
          endif
      endif
      # OSC 7: report username, hostname, and working directory as a single file
      # URL, superseding the older 1337;RemoteHost and 1337;CurrentDir codes. The
      # path is percent-encoded byte-wise by awk (LC_ALL=C) so UTF-8 survives. The
      # awk program is stored in a variable to keep the alias quoting manageable.
      # awk splits input on newlines (RS), so a path containing a newline arrives as
      # multiple records; emit the encoded newline (%0A) between them so it is not
      # silently dropped.
      set _iterm2_urlencode_awk = 'BEGIN{for(i=0;i<256;i++)ord[sprintf("%c",i)]=i}{if(NR>1)printf "%%0A";s=$0;for(i=1;i<=length(s);i++){c=substr(s,i,1);if(c~/[\/._~A-Za-z0-9-]/)printf "%s",c;else printf "%%%02X",ord[c]}}'

      # Machine identity for localhost detection (see the OSC 7 machineID design).
      # Version 1 is HMAC-SHA256(fixed key, macOS kern.bootsessionuuid) as hex; the
      # receiver HMACs its own the same way and compares, so it knows the shell
      # shares its filesystem without matching hostnames. We HMAC rather than send
      # the raw per-boot UUID. This is a `set` (not `setenv`) variable, so it never
      # enters the environment and cannot leak across ssh. A non-Darwin host reports
      # "1:" (not this Mac); a Darwin failure reports "0:" (identity unavailable ->
      # hostname fallback).
      if ( ! ($?_iterm2_machine_id) ) then
          if ( `uname` == Darwin ) then
              set _iterm2_bsid = `/usr/sbin/sysctl -n kern.bootsessionuuid`
              set _iterm2_machine_id = "0:"
              if ( "$_iterm2_bsid" != "" ) then
                  set _iterm2_hmac = `printf "%s" "$_iterm2_bsid" | /usr/bin/openssl dgst -sha256 -hmac "iterm2-osc7-machine-id" | awk '{print $NF}'`
                  if ( "$_iterm2_hmac" != "" ) set _iterm2_machine_id = "1:$_iterm2_hmac"
                  unset _iterm2_hmac
              endif
              unset _iterm2_bsid
          else
              set _iterm2_machine_id = "1:"
          endif
      endif
      set _iterm2_machine_id_query = "?machineID=$_iterm2_machine_id"

      # Sanitize the authority: a username or hostname with a URL-structural
      # character (/, ?, #, or whitespace) would silently restructure the URL -
      # recording the wrong directory, or (since the machineID query still parses)
      # poisoning localhost detection with a truncated host. Keep only a safe set so
      # a malformed label degrades to a clean name; the username keeps @ (an AD login
      # like alice@corp.com survives, since URL parsers split on the LAST @).
      # (`hostname -f`, used when iterm2_hostname is unset, is already clean.)
      # Sanitize into script-private variables, NOT the user's iterm2_hostname: every
      # other shell copies into a local and leaves the user's variable intact. The
      # alias expands its variables at emission time, so it must read the sanitized
      # private copy (_iterm2_hostname) rather than $iterm2_hostname - otherwise a
      # value assigned after sourcing would never go through the sed, reopening the
      # URL-restructuring hole.
      set _iterm2_user = `printf "%s" "$USER" | sed 's/[^A-Za-z0-9._@-]//g'`
      if ( $?iterm2_hostname ) then
          set _iterm2_hostname = `printf "%s" "$iterm2_hostname" | sed 's/[^A-Za-z0-9._-]//g'`
      endif

      if ( ! ($?iterm2_hostname)) then
          # Quote the hostname substitution so its output is one argument. An
          # unquoted backtick word-splits: a hostname containing whitespace would
          # then fill several %s and push the trailing ?machineID= argument off the
          # end (silently dropped), and the positions would misalign.
          alias _iterm2_osc7 'printf "\033]7;file://%s@%s%s%s\007" "$_iterm2_user" "`hostname -f`" `printf "%s" "$PWD" | env LC_ALL=C awk "$_iterm2_urlencode_awk"` "$_iterm2_machine_id_query"'
      else
          alias _iterm2_osc7 'printf "\033]7;file://%s@%s%s%s\007" "$_iterm2_user" "$_iterm2_hostname" `printf "%s" "$PWD" | env LC_ALL=C awk "$_iterm2_urlencode_awk"` "$_iterm2_machine_id_query"'
      endif

      # Define aliases for printing the shell integration version this script is written against
      alias _iterm2_shell_integration_version 'printf "\033]1337;ShellIntegrationVersion=14;shell=tcsh\007"'

      # Define aliases for defining the boundary between a command prompt and the
      # output of a command started from that prompt. $_iterm2_current_aid is
      # constant per shell session (see note above) so every C/A/B/D in this
      # shell carries the same aid string.
      if (! $?TERM_PROGRAM) then
          alias _iterm2_between_prompt_and_exec 'printf "\033]133;C;aid=$_iterm2_current_aid\007"'
      else
        if ( x"$TERM_PROGRAM" != x"iTerm.app" ) then
          alias _iterm2_between_prompt_and_exec 'printf "\033]133;C;aid=$_iterm2_current_aid\007"'
        else
          alias _iterm2_between_prompt_and_exec 'printf "\033]133;C;aid=$_iterm2_current_aid\r\007"'
        endif
      endif


      # Define aliases for defining the start of a command prompt.
      alias _iterm2_before_prompt 'printf "\033]133;A;aid=$_iterm2_current_aid\007"'

      # Define aliases for defining the end of a command prompt.
      alias _iterm2_after_prompt 'printf "\033]133;B;aid=$_iterm2_current_aid\007"'

      # Define aliases for defining the start of a right prompt (Semantic Prompt
      # k=r). The receiver records the right prompt's cells as an excluded
      # subrange on the active primary mark, so they aren't saved as part of the
      # command. tcsh pads the gap before rprompt with spaces, so nothing else
      # can tell the right prompt apart from the command.
      alias _iterm2_before_right_prompt 'printf "\033]133;P;k=r;aid=$_iterm2_current_aid\007"'

      # Define aliases for printing the status of the last command.
      alias _iterm2_last_status 'printf "\033]133;D;$?;aid=$_iterm2_current_aid\007"'

      # Usage: iterm2_set_user_var key `printf "%s" value | base64`
      alias iterm2_set_user_var 'printf "\033]1337;SetUserVar=%s=%s\007"'

      # User may override this to set user-defined vars. It should look like this, because your shell is terrible for scripting:
      # alias _iterm2_user_defined_vars (iterm2_set_user_var key1 `printf "%s" value1 | base64`; iterm2_set_user_var key2 `printf "%s" value2 | base64`; ...)
      (which _iterm2_user_defined_vars >& /dev/null) || alias _iterm2_user_defined_vars ''

      # Combines all status update aliases
      alias _iterm2_update_current_state '_iterm2_osc7; _iterm2_user_defined_vars'

      # This is necessary so the first command line will have a hostname and current directory.
      _iterm2_update_current_state
      _iterm2_shell_integration_version

      # Install Shell Integration & Utilities used to alias it2ssh to a copy in .iterm2, which
      # hides the newer it2ssh iTerm2 puts on PATH. Remove that alias, and only that alias, when
      # the it2ssh PATH finds first is the one inside iTerm2's app bundle. Done at the first
      # prompt because the installer appended the alias after this script, and then the alias
      # empties itself. sh makes the whole decision because tcsh substitutes variables in an
      # alias before any of its commands run, and because tcsh's own which reports the alias
      # rather than searching PATH.
      alias _iterm2_drop_stale_it2ssh_alias 'if ({ sh -c '\''case "$1" in */.iterm2/it2ssh) p=$(command -v it2ssh) || exit 1; case "$p" in */Contents/Resources/utilities/it2ssh) exit 0;; esac;; esac; exit 1'\'' sh "`alias it2ssh`" }) unalias it2ssh; alias _iterm2_drop_stale_it2ssh_alias '\'\'''

      # Define precmd, which runs just before the prompt is printed. This could go
      # in $prompt but this keeps things a little simpler in here.
      # No parens or iterm2_start call is allowed prior to evaluating the last status.
      alias precmd '_iterm2_last_status; _iterm2_update_current_state; _iterm2_drop_stale_it2ssh_alias'

      # Define postcmd, which runs just before a command is executed.
      alias postcmd '(_iterm2_between_prompt_and_exec)'

      # Quotes are ignored inside backticks, so use noglob to prevent bug 3393.
      set noglob

      # Remove the terminal space from the prompt to work around a tcsh bug.
      # Set the echo_style so Centos (and perhaps others) will handle multi-
      # line prompts correctly.
      set _iterm2_saved_echo_style=$echo_style
      set echo_style=bsd
      set _iterm2_truncated_prompt=`echo "$prompt" | sed -e 's/ $//'`
      set echo_style=$_iterm2_saved_echo_style
      unset _iterm2_saved_echo_style

      # Wrap the prompt in FinalTerm escape codes and re-add a terminal space.
      set prompt="%{"`_iterm2_before_prompt`"%}$_iterm2_truncated_prompt%{"`_iterm2_after_prompt`"%} "

      # Wrap the right prompt the same way. tcsh draws a %{...%} sequence
      # together with the character after it and drops one at the very end
      # ("we lose the last literal, if it is not followed by a normal
      # character", ed.refresh.c), so the closing B needs a visible character
      # after it. That trailing space moves the right prompt one column left;
      # there's no way to close the mark without one. The value is substituted
      # inside double quotes rather than run through a subshell, which would
      # collapse runs of spaces in it. Skip a right prompt that already
      # contains a 133;P mark, since a second, nested mark would confuse the
      # receiver. ITERM2_SQUELCH_RPROMPT_MARK opts out.
      if ($?rprompt && ! $?ITERM2_SQUELCH_RPROMPT_MARK) then
        if ( "$rprompt" != "" && "$rprompt" !~ *133\;P* ) then
          set rprompt="%{"`_iterm2_before_right_prompt`"%}$rprompt%{"`_iterm2_after_prompt`"%} "
        endif
      endif

      # Turn globbing back on.
      unset noglob

      # The virtual environment of the shell `it2 clone` copied. See where _iterm2_clone_venv is
      # set.
      if ( $?_iterm2_clone_venv ) then
        source $_iterm2_clone_venv:q/bin/activate.csh
        unset _iterm2_clone_venv
      endif
    endif
  endif
endif

# Put iTerm2's uploaded it2 on PATH, ahead of the shell function below. Exported, so a program
# started from this shell passes it on: a Claude Code hook runs through `sh -c` and an agent's
# Bash tool does too, and neither sees a shell function. Done here rather than from the app
# because the real PATH is only known in the login shell; the conductor cannot express a prepend
# (its setenv does no re-expansion) and an absolute value there would break conductor.sh itself.
# Guarded on the directory existing, so a host iTerm2 never uploaded to keeps a clean PATH. Moved
# to the front if it is already on PATH, so iTerm2's it2 wins over any other (a login profile's
# path_helper or a `brew shellenv` may have put other directories ahead of it), and never
# duplicated, so re-sourcing does not stack copies.
if ( -d "$HOME/.iterm2/bin" ) then
  set _iterm2_rest = ( )
  foreach _iterm2_dir ( $path:q )
    if ( "$_iterm2_dir" != "$HOME/.iterm2/bin" ) set _iterm2_rest = ( $_iterm2_rest:q "$_iterm2_dir" )
  end
  set path = ( "$HOME/.iterm2/bin" $_iterm2_rest:q )
  unset _iterm2_rest _iterm2_dir
endif

# it2 CLI over iTerm2 SSH integration: materialize the embedded copy (named by
# content hash, so a shipped update replaces a stale one) and alias it2 unless it
# already exists (tcsh's which builtin also reports aliases). Without python3, alias
# it2 to a clear message rather than a bare, failing python3 call.
which it2 >& /dev/null
if ( $status != 0 ) then
  which python3 >& /dev/null
  if ( $status == 0 ) then
    if ( ! -f "$HOME/.iterm2/it2.ddebe7a4289ca3cc.py" ) then
      python3 -c 'import base64,gzip,os,sys,tempfile; d=os.path.expanduser("~/.iterm2"); os.makedirs(d,exist_ok=True); data=gzip.decompress(base64.b64decode(sys.argv[1])); fd,tmp=tempfile.mkstemp(dir=d); os.write(fd,data); os.close(fd); os.replace(tmp,sys.argv[2])' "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" "$HOME/.iterm2/it2.ddebe7a4289ca3cc.py"
    endif
    alias it2 'python3 "$HOME/.iterm2/it2.ddebe7a4289ca3cc.py" \!*'
  else
    # Diagnostic to stderr with a non-zero exit, matching the other shells, so callers
    # like `set x = \`it2 ...\`` do not capture it as output and see success.
    alias it2 'sh -c "echo it2: python3 is required >&2; exit 1"'
  endif
endif
