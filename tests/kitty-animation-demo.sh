#!/bin/bash
#
# Demonstrates animation in the kitty graphics protocol: loading frames (a=f),
# controlling the animation (a=a), composing frames (a=c) and deleting frames
# (d=f). Run it in iTerm2 (or kitty, to compare). Each demo waits for Return.
#
#   tests/kitty-animation-demo.sh            run every demo
#   tests/kitty-animation-demo.sh 3 5        run demos 3 and 5
#   tests/kitty-animation-demo.sh -n         don't wait for Return
#
# Demos:
#   1. Feature query: what the terminal says it supports for a=f, a=a and a=c
#   2. Bouncing ball: partial frames at offsets over a base frame, looping
#   3. Traffic light: whole frames with a different gap for each frame
#   4. Loop count: a fade that plays twice and then stops
#   5. Stepping: the shell picks the frame to show, with no animation running
#   6. Composition: copying rectangles between frames, blended and replaced
#   7. Loading: frames that arrive while the animation plays
#   8. Frame deletion: removing a frame from a running animation
#
# Pixels are made by python3. Every command has q=2 so that no reply is typed
# into the shell, except for the feature query, which reads its reply.

set -e

PAUSE=1
DEMOS=()
for arg in "$@"; do
    case "$arg" in
        -n) PAUSE=0 ;;
        *) DEMOS+=("$arg") ;;
    esac
done

# Writes a graphics command with control data $1 and optional payload $2.
apc() {
    if [ -n "$2" ]; then
        printf '\033_G%s;%s\033\\' "$1" "$2"
    else
        printf '\033_G%s\033\\' "$1"
    fi
}

# Sends control data $1 with the base64 payload $2, in chunks of 4096 bytes
# when it is longer than that.
send() {
    local keys=$1 data=$2
    local n=${#data} i=0 m
    if [ "$n" -le 4096 ]; then
        apc "$keys" "$data"
        return
    fi
    while [ "$i" -lt "$n" ]; do
        m=$(( i + 4096 < n ? 1 : 0 ))
        if [ "$i" -eq 0 ]; then
            apc "$keys,m=$m" "${data:i:4096}"
        else
            apc "m=$m" "${data:i:4096}"
        fi
        i=$(( i + 4096 ))
    done
}

# Prints base64 RGBA pixels. The first argument picks the picture:
#   solid W H R G B A           one color
#   gradient W H R G B R G B    top color to bottom color
#   disc W H R G B              a filled circle, transparent around it
#   light INDEX                 a 20x48 traffic light with light INDEX lit
#                               (0 red, 1 yellow, 2 green)
# Prefix it with z to compress the pixels with zlib (send them with o=z).
pixels() {
    python3 -I - "$@" <<'PY'
import base64, sys, zlib
args = sys.argv[1:]
compress = args[0] == "z"
if compress:
    args = args[1:]
kind, rest = args[0], [int(a) for a in args[1:]]
out = bytearray()
if kind == "solid":
    w, h, r, g, b, a = rest
    out += bytes([r, g, b, a]) * (w * h)
elif kind == "gradient":
    w, h, r1, g1, b1, r2, g2, b2 = rest
    for y in range(h):
        t = y / max(1, h - 1)
        row = bytes([round(r1 + (r2 - r1) * t), round(g1 + (g2 - g1) * t), round(b1 + (b2 - b1) * t), 255])
        out += row * w
elif kind == "disc":
    w, h, r, g, b = rest
    cx, cy, radius = (w - 1) / 2, (h - 1) / 2, min(w, h) / 2
    for y in range(h):
        for x in range(w):
            inside = (x - cx) ** 2 + (y - cy) ** 2 <= radius ** 2
            out += bytes([r, g, b, 255]) if inside else bytes(4)
elif kind == "light":
    lit = rest[0]
    colors = [(255, 40, 40), (255, 200, 0), (40, 220, 80)]
    w, h = 20, 48
    for y in range(h):
        for x in range(w):
            pixel = (60, 60, 60)
            for i, color in enumerate(colors):
                cy = 8 + i * 16
                if (x - 9.5) ** 2 + (y - cy) ** 2 <= 36:
                    pixel = color if i == lit else tuple(c // 5 for c in color)
            out += bytes(pixel + (255,))
data = zlib.compress(bytes(out)) if compress else bytes(out)
sys.stdout.write(base64.b64encode(data).decode())
PY
}

heading() {
    printf '\n\033[1m%s\033[m\n%s\n\n' "$1" "$2"
}

wait_for_return() {
    if [ "$PAUSE" = 1 ]; then
        printf '\n(Press Return to continue) '
        read -r _
    else
        printf '\n'
    fi
}

# Deletes image $1 and its placements, so each demo starts from nothing.
fresh() {
    apc "a=d,d=I,i=$1,q=2"
}

demo1() {
    heading "1. Feature query" \
"The terminal replies with the keys it supports for each animation action.
kitty replies e=f with every key below but w and h."
    if [ ! -t 0 ]; then
        echo "(Skipped: standard input is not a terminal.)"
        return
    fi
    local saved query reply
    saved=$(stty -g)
    for query in \
        "a=q,i=1,e=f,t=f,o=z,f=32,s=10,v=20,S=30,O=40,x=3,y=4,c=9,r=10,z=-3,X=1,Y=8,w=5,h=6" \
        "a=q,i=1,e=a,s=3,v=4,r=10,c=9,z=-3" \
        "a=q,i=1,e=c,r=10,c=9,x=3,y=4,w=5,h=6,X=7,Y=8,C=1"; do
        stty -echo -icanon min 0 time 20
        apc "$query"
        reply=""
        IFS= read -r -d '\' reply || true
        stty "$saved"
        printf 'Sent:    %s\nReplied: %s\n\n' "$query" "$(printf '%s' "$reply" | tr -d '\033' | sed 's/^_G//')"
    done
}

demo2() {
    local id=102 ball x y i
    heading "2. Bouncing ball" \
"An 80x40 sky (compressed with o=z) is the root frame. Each other frame is a
10x10 ball at an offset (x=, y=) drawn over the root (c=1), shown for 50 ms
(z=50). s=3 runs the animation and v=1 loops it forever."
    fresh $id
    send "a=T,i=$id,f=32,s=80,v=40,o=z,c=20,r=5,q=2" "$(pixels z gradient 80 40 90 150 255 220 240 255)"
    ball=$(pixels disc 10 10 255 90 30)
    for i in $(seq 0 13); do
        x=$(( i * 5 ))
        y=$(( 30 - (30 * (4 * i * (13 - i))) / 169 ))
        apc "a=f,i=$id,f=32,s=10,v=10,x=$x,y=$y,c=1,z=50,q=2" "$ball"
    done
    apc "a=a,i=$id,s=3,v=1,q=2"
    printf '\n'
}

demo3() {
    local id=103
    heading "3. Traffic light" \
"Three whole frames: red, green and yellow. a=a with r= and z= gives each
frame its own gap: red and green for 1.5 seconds, yellow for 0.5."
    fresh $id
    apc "a=T,i=$id,f=32,s=20,v=48,c=5,r=6,q=2" "$(pixels light 0)"
    apc "a=f,i=$id,f=32,s=20,v=48,q=2" "$(pixels light 2)"
    apc "a=f,i=$id,f=32,s=20,v=48,q=2" "$(pixels light 1)"
    apc "a=a,i=$id,r=1,z=1500,q=2"
    apc "a=a,i=$id,r=2,z=1500,q=2"
    apc "a=a,i=$id,r=3,z=500,q=2"
    apc "a=a,i=$id,s=3,v=1,q=2"
    printf '\n'
}

demo4() {
    local id=104 i level
    heading "4. Loop count" \
"Eight frames fade from black to white, 100 ms each. v=N plays the frames
N-1 times, so v=3 plays them twice, and then the animation stops on white."
    fresh $id
    apc "a=T,i=$id,f=32,s=40,v=40,c=10,r=5,q=2" "$(pixels solid 40 40 0 0 0 255)"
    apc "a=a,i=$id,r=1,z=100,q=2"
    for i in $(seq 1 7); do
        level=$(( i * 255 / 7 ))
        apc "a=f,i=$id,f=32,s=40,v=40,z=100,q=2" "$(pixels solid 40 40 $level $level $level 255)"
    done
    apc "a=a,i=$id,s=3,v=3,q=2"
    printf '\n'
}

demo5() {
    local id=105 i
    heading "5. Stepping" \
"Four frames, red, yellow, green and blue. No animation runs: the script
makes each frame current in turn with a=a,c=N, twice a second."
    fresh $id
    apc "a=T,i=$id,f=32,s=40,v=40,c=10,r=5,q=2" "$(pixels solid 40 40 230 50 50 255)"
    apc "a=f,i=$id,f=32,s=40,v=40,q=2" "$(pixels solid 40 40 240 200 40 255)"
    apc "a=f,i=$id,f=32,s=40,v=40,q=2" "$(pixels solid 40 40 50 200 80 255)"
    apc "a=f,i=$id,f=32,s=40,v=40,q=2" "$(pixels solid 40 40 50 90 230 255)"
    printf '\n'
    for i in 1 2 3 4 1 2 3 4; do
        apc "a=a,i=$id,c=$i,q=2"
        printf '\rFrame %d ' "$i"
        sleep 0.5
    done
    printf '\n'
}

demo6() {
    local id=106 x y
    heading "6. Composition" \
"The root frame is white. Frame 2 holds a red square and frame 3 a
translucent blue one; neither is shown. a=c copies a 10x10 red square from
frame 2 onto the root at each step to make a checkerboard. Then the blue
square is composed twice: blended (left) and replacing what is beneath (C=1,
right), which lets the terminal's background show through."
    fresh $id
    apc "a=T,i=$id,f=32,s=60,v=60,c=12,r=6,q=2" "$(pixels solid 60 60 255 255 255 255)"
    apc "a=f,i=$id,f=32,s=10,v=10,q=2" "$(pixels solid 10 10 220 30 30 255)"
    apc "a=f,i=$id,f=32,s=20,v=20,q=2" "$(pixels solid 20 20 0 0 255 110)"
    printf '\n'
    for y in 0 10 20; do
        for x in 0 10 20 30 40 50; do
            if [ $(( (x + y) / 10 % 2 )) = 0 ]; then
                apc "a=c,i=$id,r=2,c=1,x=$x,y=$y,w=10,h=10,q=2"
                sleep 0.08
            fi
        done
    done
    sleep 0.5
    apc "a=c,i=$id,r=3,c=1,x=5,y=35,w=20,h=20,q=2"
    sleep 0.5
    apc "a=c,i=$id,r=3,c=1,x=35,y=35,w=20,h=20,C=1,q=2"
}

demo7() {
    local id=107 i level
    heading "7. Loading" \
"s=2 is the loading state: the animation plays the frames it has and waits
at the last one for more. The script sends a frame every 0.4 seconds, then
switches to s=3 so that the animation loops."
    fresh $id
    apc "a=T,i=$id,f=32,s=40,v=40,c=10,r=5,q=2" "$(pixels solid 40 40 20 20 120 255)"
    apc "a=a,i=$id,r=1,z=150,s=2,q=2"
    printf '\n'
    for i in $(seq 1 8); do
        level=$(( 20 + i * 29 ))
        apc "a=f,i=$id,f=32,s=40,v=40,z=150,q=2" "$(pixels solid 40 40 $level 20 $(( 255 - level )) 255)"
        printf '\rFrames sent: %d ' "$(( i + 1 ))"
        sleep 0.4
    done
    apc "a=a,i=$id,s=3,v=1,q=2"
    printf '\rAll frames sent; looping.\n'
}

demo8() {
    local id=108
    heading "8. Frame deletion" \
"The traffic light runs again. After three seconds d=f deletes frame 3, the
yellow light, so the light goes straight from green to red. d=F would also
delete the image once only its root frame was left."
    fresh $id
    apc "a=T,i=$id,f=32,s=20,v=48,c=5,r=6,q=2" "$(pixels light 0)"
    apc "a=f,i=$id,f=32,s=20,v=48,z=700,q=2" "$(pixels light 2)"
    apc "a=f,i=$id,f=32,s=20,v=48,z=700,q=2" "$(pixels light 1)"
    apc "a=a,i=$id,r=1,z=700,s=3,v=1,q=2"
    printf '\n'
    sleep 3
    apc "a=d,d=f,i=$id,r=3,q=2"
    printf 'Deleted the yellow frame.\n'
}

if [ ${#DEMOS[@]} -eq 0 ]; then
    DEMOS=(1 2 3 4 5 6 7 8)
fi
for demo in "${DEMOS[@]}"; do
    "demo$demo"
    printf '\n'
    wait_for_return
done
