#!/bin/bash
# Makes the kernel's full process table read (sysctl KERN_PROC_ALL, as used by ps and by
# iTerm2's process cache) stall, to test issue 13326. Run it on a test VM, never on your own
# Mac: it runs an NFS server and replaces the pf firewall rules until "stop".
#
# How it works: the kernel marks a process "in transition" while exec loads its program, and
# the full table read waits for every process in transition. This mounts an NFS share from this
# machine to itself, blocks the NFS port with pf, and starts a program stored on the share.
# Reading the program then waits for the server, so the exec stays in transition and so does
# every full table read. (Stopping nfsd isn't enough: the server runs in kernel threads.)
# Per-process calls such as proc_listchildpids and PROC_PIDTBSDINFO keep working.
#
#   sudo tests/stall_process_table.sh start   # begin the stall
#   sudo tests/stall_process_table.sh check   # show whether ps hangs
#   sudo tests/stall_process_table.sh stop    # end it and undo everything

set -u
EXPORT_DIR=/System/Volumes/Data/private/tmp/iterm2-stall-export
MOUNT_DIR=/private/tmp/iterm2-stall-mount
# macOS won't let even root write /etc/exports, so nfsd gets its own exports file.
EXPORTS=/private/tmp/iterm2-stall-exports
PF_RULES=/private/tmp/iterm2-stall-pf.conf
PF_TOKEN=/private/tmp/iterm2-stall-pf.token

if [[ $(id -u) != 0 ]]; then
    echo "Run with sudo." >&2
    exit 1
fi

# Exits 0 if ps finishes within 5 seconds.
ps_finishes() {
    ps ax > /dev/null 2>&1 &
    local pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$pid" 2>/dev/null || return 0
        /bin/sleep 0.5
    done
    kill -9 "$pid" 2>/dev/null
    return 1
}

case "${1:-}" in
start)
    mkdir -p "$EXPORT_DIR" "$MOUNT_DIR"
    # A new file, so no page of it is cached and exec must read it from the server. A script
    # rather than a copy of a system program, which its launch constraint would kill.
    rm -f "$EXPORT_DIR/stalled-program"
    printf '#!/bin/sh\nexit 0\n' > "$EXPORT_DIR/stalled-program"
    chmod 755 "$EXPORT_DIR/stalled-program"
    echo "$EXPORT_DIR -maproot=root localhost" > "$EXPORTS"
    # Run nfsd directly rather than through launchd, which would use /etc/exports. Run this
    # way, it stays in the foreground.
    pkill -x nfsd
    nohup nfsd -F "$EXPORTS" > /dev/null 2>&1 &
    for _ in $(seq 1 20); do
        showmount -e localhost 2>/dev/null | grep -q iterm2-stall-export && break
        /bin/sleep 0.5
    done
    mount -t nfs -o hard,actimeo=600,nolocks,vers=3 "localhost:$EXPORT_DIR" "$MOUNT_DIR" || exit 1
    # Cache the program's attributes so exec gets past lookup and permission checks.
    ls -l "$MOUNT_DIR/stalled-program" > /dev/null
    # pf skips loopback by default; these rules don't.
    printf 'block drop quick on lo0 proto tcp from any to any port 2049\nblock drop quick on lo0 proto tcp from any port 2049 to any\n' > "$PF_RULES"
    pfctl -E 2>&1 | sed -n 's/^Token : //p' > "$PF_TOKEN"
    pfctl -q -f "$PF_RULES" 2>/dev/null || exit 1
    nohup "$MOUNT_DIR/stalled-program" stall-ended > /dev/null 2>&1 &
    echo "Started the stalled exec as pid $!."
    /bin/sleep 1
    if ps_finishes; then
        echo "ps still finishes, so the stall didn't take." >&2
        exit 1
    fi
    echo "ps hangs: the full process table read is stalled."
    ;;
check)
    if ps_finishes; then echo "ps finishes: no stall."; else echo "ps hangs: stalled."; fi
    ;;
stop)
    pfctl -q -f /etc/pf.conf 2>/dev/null
    [[ -s "$PF_TOKEN" ]] && pfctl -q -X "$(cat "$PF_TOKEN")"
    rm -f "$PF_RULES" "$PF_TOKEN"
    # Let the NFS client reach the server again and finish the stalled exec before taking the
    # server away; otherwise the hard mount waits forever. Its retries back off, so allow a
    # couple of minutes.
    for _ in $(seq 1 24); do
        ps_finishes && break
    done
    # Unmount while the server still runs. System Policy refuses umount from an ssh session,
    # but diskutil asks diskarbitrationd, which may.
    diskutil unmount force "$MOUNT_DIR" > /dev/null 2>&1 || umount -f "$MOUNT_DIR" 2>/dev/null
    if mount | grep -q " on $MOUNT_DIR "; then
        echo "Couldn't unmount $MOUNT_DIR; leaving nfsd running so it doesn't hang." >&2
        exit 1
    fi
    pkill -x nfsd
    rm -f "$EXPORTS"
    rm -rf "$EXPORT_DIR"
    rmdir "$MOUNT_DIR" 2>/dev/null
    if ps_finishes; then echo "Stall ended."; else echo "ps still hangs." >&2; exit 1; fi
    ;;
*)
    echo "Usage: sudo $0 start|check|stop" >&2
    exit 1
    ;;
esac
