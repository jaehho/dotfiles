#!/usr/bin/env bash
# Claude Code notifications.
#
# Hook mode (stdin JSON): Stop, StopFailure and Notification -> notify-send,
# with source window/tmux pane carried as hints; on a host with no desktop
# (wonlab), the same toast goes to the laptop over ssh (send_to_laptop).
# Notification, UserPromptSubmit, Stop and StopFailure also go to ome's
# /hooks/session (post_to_ome), when its token is there.
# Focus mode (`notify.sh focus <window> <socket> <pane> [<host> [<url>]]`, run
# by the bar's notification daemon on a click, Notifs.qml `hook`): focus that
# source; for a toast from another host, attach to its pane's tmux window on
# <host> over ssh; for one of ome's alerts (a url), bring ome's tab forward
# (or open it).
# Remote mode (`notify.sh remote <host>`, the laptop's forced command for
# <host>'s key): show a toast send_to_laptop sent from <host>, or close one.
# Alert mode (`notify.sh alert <title> <body> <url>`, run by ome's bridge,
# sessbridge notify, while the owner is here, ome#34): one of ome's alerts as
# a toast with the same beep and quiet rules; prints its id.
# Watch mode (`notify.sh watch ...`, started detached by hook mode): close
# one notification once its source is seen or gone. Watch-remote mode
# (`notify.sh watch-remote ...`, started by send_to_laptop) does that on
# the host with no desktop for its toast on the laptop.
#
# Click path is the daemon's hook, not notify-send --action. That keeps
# notify-send fire-and-forget: no FIFO and no action waiter.
#
# Lifetime: skip entirely if the source pane is already focused at send time.
# A turn that ends in another tmux window of the focused kitty window also
# rings that pane's tmux bell (an orange window number) besides the toast.
# The beep plays only when nothing says to stay quiet (quiet_reason).
# The toast stays in the panel until the user focuses the source
# pane, the pane closes, or the user dismisses it. The watcher has no time
# cap: a toast left for hours must still close when its session is opened.
# Sends, skips and closes are logged to $LOG.

set -euo pipefail

LOG="${XDG_STATE_HOME:-$HOME/.local/state}/claude-notify.log"
# How long a toast's popup stays. -t 0 is NOT "never expire" in the bar's
# daemon: expire_timeout 0 falls back to its default (5s), as swaync's did.
# That only hides the popup; the center keeps the entry. 12s gives the toast
# time to be clicked.
TOAST_MS=12000

log() {
  printf '%s %s\n' "$(date +%FT%T)" "$*" >>"$LOG" 2>/dev/null || true
}

# ── Live Hyprland instance ────────────────────────────────────────────────────
# tmux only refreshes env on client attach, so a pane created before the
# graphical session (or restored by tmux-resurrect) can carry an empty or
# stale HYPRLAND_INSTANCE_SIGNATURE. A stale value points at a dead
# .socket.sock from a previous compositor run; hyprctl then fails and focus
# goes nowhere. Pick a live instance from XDG_RUNTIME_DIR instead.
# A hung compositor leaves hyprctl waiting, and the hook with it, so every
# call below gives up after a second.
hyprctl() {
  timeout 1 "$(type -P hyprctl)" "$@"
}

hypr_ok() {
  hyprctl monitors -j >/dev/null 2>&1
}

recover_hypr() {
  hypr_ok && return 0
  local _runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" _d
  [[ -d "$_runtime/hypr" ]] || return 1
  for _d in "$_runtime"/hypr/*/; do
    [[ -d "$_d" ]] || continue
    export HYPRLAND_INSTANCE_SIGNATURE="$(basename "$_d")"
    hypr_ok && return 0
  done
  return 1
}

active_window() {
  hyprctl activewindow -j 2>/dev/null | jq -r '.address // empty' 2>/dev/null \
    || true
}

window_alive() {
  hyprctl clients -j 2>/dev/null \
    | jq -e --arg a "$1" '.[] | select(.address == $a)' >/dev/null 2>&1
}

# Prints the address of the window, among `hyprctl clients -j` output, whose
# process is pid or one of its ancestors (terminal-agnostic).
window_of_pid() {
  local clients="$1" pid="$2" addr
  while [ "$pid" -gt 1 ] 2>/dev/null; do
    addr=$(printf '%s' "$clients" | jq -r --argjson p "$pid" \
      '.[] | select(.pid == $p) | .address' 2>/dev/null)
    if [[ -n "$addr" ]]; then
      printf '%s' "$addr"
      return 0
    fi
    pid=$(awk '/^PPid:/{print $2}' "/proc/$pid/status" 2>/dev/null) || break
  done
  return 1
}

# Prints the address of a window that shows a tmux session: the window of one
# of its clients. Returns 1 when no window here shows it (no client, or only
# clients from elsewhere, such as ssh from the phone), 2 when hyprctl fails.
session_window() {
  local session="$1" socket="${2:-}" clients pid
  clients=$(hyprctl clients -j 2>/dev/null) || return 2
  while read -r pid; do
    window_of_pid "$clients" "$pid" && return 0
  done < <(tmux ${socket:+-S "$socket"} list-clients -t "$session" \
    -F '#{client_pid}' 2>/dev/null)
  return 1
}

# Prints gone, shown or hidden for a tmux pane id (%N). display-message
# exits 0 even when its target is missing (a missing %N prints empty
# fields; a missing session:window.pane silently means the current pane),
# so the printed id is the only proof the pane still exists.
pane_state() {
  local pane="$1" socket="${2:-}" out
  # shown also needs a client on the session: tmux answers a session no
  # client shows with another session's client, so kitty having focus says
  # nothing about it.
  out=$(tmux ${socket:+-S "$socket"} display-message -t "$pane" \
    -p '#{pane_id} #{window_active}#{pane_active}#{?session_attached,1,0}' \
    2>/dev/null) || { echo gone; return 0; }
  case "$out" in
    "$pane 111") echo shown ;;
    "$pane "*) echo hidden ;;
    *) echo gone ;;
  esac
}

# Whether a client with focus shows the tmux session that holds pane, which
# is how a host with no desktop (wonlab) tells that the owner is looking at
# it. kitty reports its window's focus to the program inside it, through
# ssh too, as tmux asks it to (focus-events on). tmux counts a client as
# focused from the moment it attaches or changes session until its
# terminal reports otherwise, so only kitty's clients count: a terminal
# that never reports, as on the phone, would count as looking forever.
session_focused() {
  local pane="$1" socket="${2:-}" session
  session=$(tmux ${socket:+-S "$socket"} display-message -t "$pane" \
    -p '#{session_id}' 2>/dev/null) || return 1
  [[ -n "$session" ]] || return 1
  tmux ${socket:+-S "$socket"} list-clients -t "$session" \
    -F '#{client_termname} #{client_flags}' 2>/dev/null \
    | grep -q '^xterm-kitty .*\bfocused\b'
}

# Whether process pid is an ssh to host: host, or user@host, is one of its
# arguments.
ssh_reaches() {
  local pid="$1" host="$2" word
  while IFS= read -r -d '' word; do
    [[ "$word" == "$host" || "$word" == *"@$host" ]] && return 0
  done <"/proc/$pid/cmdline"
  return 1
} 2>/dev/null

# Prints the address of a window here that shows tmux session on host over
# ssh: a window holding an ssh to host, titled "<session>:<window>" as
# .tmux.conf's set-titles-string has tmux title it there. The ssh process,
# not its connection, says which window: ssh shares one connection to a
# host among all its sessions (ControlMaster). Returns 1 when none does.
remote_session_window() {
  local host="$1" session="$2" clients pid addr
  [[ -n "$session" ]] || return 1
  clients=$(hyprctl clients -j 2>/dev/null) || return 1
  for pid in $(pgrep -x ssh); do
    ssh_reaches "$pid" "$host" || continue
    addr=$(window_of_pid "$clients" "$pid") || continue
    if jq -e --arg a "$addr" --arg s "$session:" \
        'any(.[]; .address == $a and (.title | startswith($s)))' \
        <<<"$clients" >/dev/null 2>&1; then
      printf '%s' "$addr"
      return 0
    fi
  done
  return 1
}

# Unique bus name of the notification daemon. A daemon restart drops
# every toast and numbers new ones from 1 again, so a watcher must not
# close an id once the owner has changed.
notif_owner() {
  gdbus call --session --dest org.freedesktop.DBus \
    --object-path /org/freedesktop/DBus \
    --method org.freedesktop.DBus.GetNameOwner org.freedesktop.Notifications \
    2>/dev/null | tr -d "(),' " || true
}

close_notification() {
  timeout 1 gdbus call --session \
    --dest org.freedesktop.Notifications \
    --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.CloseNotification \
    "$1" >/dev/null 2>&1 || true
}

# Records id, shown by the daemon owner, as the last toast of one session
# (file), and closes the one recorded before it, so a session keeps one
# toast (#124). Closing it, not replacing it (replaces_id): the bar pops a
# replaced toast up again only when its text changed, and a second
# permission prompt can read like the first. A restarted daemon numbers
# its notifications from 1 again, so only its own are closed. Within one
# daemon ids only grow, so the higher one is the newer toast, whichever
# hook takes the lock first.
replace_last() {
  local file="$1" id="$2" owner="$3" last_id="" last_owner="" old="" new=""
  {
    flock 8
    read -r last_id last_owner 2>/dev/null <"$file" || true
    if [[ "$last_owner" != "$owner" || ! "$last_id" =~ ^[0-9]+$ ]]; then
      printf '%s %s\n' "$id" "$owner" >"$file"
    elif (( last_id > id )); then
      old=$id new=$last_id
    elif (( last_id < id )); then
      printf '%s %s\n' "$id" "$owner" >"$file"
      old=$last_id new=$id
    fi
  } 8>>"$file.lock"
  [[ -n "$old" ]] || return 0
  close_notification "$old"
  log "close id=$old reason=replaced by=$new"
}

# Older daemons passed hints via GLib Variant.print, single-quoted; the
# bar passes them plain, so this only trims quotes when present.
unquote() {
  local v="${1:-}"
  v="${v#\'}"
  v="${v%\'}"
  v="${v#\"}"
  v="${v%\"}"
  printf '%s' "$v"
}

# The bar reads markup in a toast's body, and a reply is plain text: an
# unknown tag such as the <String> of Vec<String> would vanish (#118).
escape_markup() {
  printf '%s' "$1" | jq -Rrs 'gsub("&"; "&amp;") | gsub("<"; "&lt;")
    | gsub(">"; "&gt;")'
}

play_sound() {
  setsid ffplay -nodisp -autoexit -loglevel quiet -f lavfi "sine=f=800:d=0.15" </dev/null &>/dev/null &
}

# Why to stay quiet now, or nothing. The bar already hides the popup under
# Do Not Disturb; the beep is ours, so it has to ask too. An open capture
# stream is a call or a steno recording: no beep into it, and no reply text
# on a screen that may be shared. Each check gives up after a second, so a
# bar that is not running cannot hold the hook.
quiet_reason() {
  if [[ -n "$(timeout 1 pactl list short source-outputs 2>/dev/null)" ]]; then
    echo mic
  elif [[ "$(timeout 1 qs -c bar ipc call notifs dnd 2>/dev/null)" == "true" ]]; then
    echo dnd
  elif away; then
    echo away
  else
    return 1
  fi
}

# ActivityWatch's AFK watcher says afk, and said so in the last two minutes.
# A stopped watcher or server counts as present, so the beep fails on.
away() {
  curl -s -m 1 "http://127.0.0.1:5600/api/0/buckets/aw-watcher-afk_$(uname -n)/events?limit=1" 2>/dev/null \
    | jq -e --argjson now "$(date +%s)" '.[0]
        | .data.status == "afk"
          and (.timestamp | sub("\\.[0-9]+"; "") | fromdateiso8601) + .duration > $now - 120' \
      >/dev/null 2>&1
}

# A host or tmux target from another machine, which a remote shell reads:
# no spaces or shell characters, and no leading dash, which ssh or tmux would
# take for an option.
plain_word() {
  [[ "${1:-}" =~ ^[A-Za-z0-9_.:%@=+][A-Za-z0-9_.:%@=+-]*$ ]]
}

# The laptop, for a host with no desktop (wonlab): ssh with that host's own
# key, which omnibook's authorized_keys lets run only remote mode, naming
# this host (restrict, from=, command="$HOME/.claude/hooks/notify.sh remote
# wonlab"). `Host omnibook-notify` in this host's ~/.ssh/config names the
# key and the laptop's address, which stay out of dotfiles. The command is
# named here too, so a key line without its forced command runs remote mode
# rather than a shell reading the toast. The ssh connect limit is the one
# ome's bridge uses; the whole call gives up well after remote mode's own
# limits (5 s for notify-send, a second per quiet check).
NOTIFY_KEY="$HOME/.ssh/claude_notify"
to_laptop() {
  timeout 20 ssh -T -o BatchMode=yes -o ConnectTimeout=5 omnibook-notify \
    .claude/hooks/notify.sh remote "$(uname -n)" 2>/dev/null
}

# Where one pane's files are kept: the ids of its toasts on the laptop, for
# their watcher (watch-remote), one per pane however many toasts it sent,
# and its last toast here (.last, replace_last).
watch_base() {
  local pane="$1" socket="${2:-}" dir
  dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/claude-notify"
  mkdir -p "$dir"
  printf '%s/watch-%s-%s' "$dir" "${socket//[^A-Za-z0-9]/_}" "${pane#%}"
}

# ── Focus mode: the daemon's hook on a click ─────────────────────────────────
if [[ "${1:-}" == "focus" ]]; then
  addr=$(unquote "${2:-}")
  socket=$(unquote "${3:-}")
  target=$(unquote "${4:-}")
  host=$(unquote "${5:-}")
  url=$(unquote "${6:-}")

  # A toast from a session on another host (remote mode): there, its pane
  # becomes current in its session (show-pane mode); here, a kitty that
  # shows that session comes forward, else a new kitty attaches to it. A
  # pane gone there opens nothing; a host that does not answer gets the new
  # kitty, whose ssh says why.
  if [[ -n "$host" ]]; then
    plain_word "$host" && plain_word "$target" || exit 0
    recover_hypr || true
    if session=$(timeout 10 ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" \
        .claude/hooks/notify.sh show-pane "$target" </dev/null 2>/dev/null); then
      if addr=$(remote_session_window "$host" "$session"); then
        hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null 2>&1
        exit 0
      fi
    elif (( $? == 3 )); then
      exit 0
    fi
    setsid -f kitty -e ssh -t "$host" tmux attach-session -t "$target" \
      </dev/null >/dev/null 2>&1
    exit 0
  fi
  # One of ome's alerts (alert mode): its page of ome in the browser.
  if [[ -n "$url" ]]; then
    if [[ "$url" == https://* ]]; then
      # tabctl brings Firefox's open ome tab forward (it matches the address
      # less its #fragment) rather than opening another; xdg-open when
      # Firefox or tabctl's extension does not answer.
      timeout 5 tabctl open "$url" </dev/null >/dev/null 2>&1 \
        || setsid -f xdg-open "$url" </dev/null >/dev/null 2>&1
    fi
    exit 0
  fi

  recover_hypr || true
  if [[ -n "$target" ]]; then
    # target is a pane id (%N), or session:window.pane on older toasts.
    # select-window resolves a pane id to the window holding it.
    tmux ${socket:+-S "$socket"} select-window -t "${target%.*}" 2>/dev/null || true
    tmux ${socket:+-S "$socket"} select-pane -t "$target" 2>/dev/null || true
    # The window comes from the pane, now, not from the toast's address: that
    # address is whatever had focus when the toast's command started (done) or
    # a client's window at send time, and once that window closes Hyprland can
    # hand its address to the next window it opens. A session no window here
    # shows gets a kitty attached to it.
    read -r pane session < <(tmux ${socket:+-S "$socket"} \
      display-message -t "$target" -p '#{pane_id} #{session_id}' \
      2>/dev/null) || true
    if [[ "${pane:-}" == "${target##*.}" ]]; then
      if addr=$(session_window "$session" "$socket"); then
        hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null 2>&1
      elif (( $? == 1 )); then
        setsid -f kitty -e tmux ${socket:+-S "$socket"} attach-session -t "$session" \
          </dev/null >/dev/null 2>&1
      fi
      exit 0
    fi
  fi
  if [[ -n "$addr" ]] && window_alive "$addr"; then
    hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null 2>&1
  fi
  exit 0
fi

# ── Show-pane mode: make a pane current in its tmux session ─────────────────
# Run over ssh by a click on the laptop (focus mode) on a toast this host
# sent: the pane's window and the pane become current, so a kitty showing
# its session shows the pane, and the session's name is printed for focus
# mode to find that kitty by its title. Exits 3 when the pane is gone.
if [[ "${1:-}" == "show-pane" ]]; then
  pane="${2:-}"
  [[ "$pane" == %* ]] && plain_word "$pane" || exit 2
  [[ "$(pane_state "$pane")" != gone ]] || exit 3
  tmux select-window -t "$pane" 2>/dev/null || true
  tmux select-pane -t "$pane" 2>/dev/null || true
  tmux display-message -t "$pane" -p '#{session_name}'
  exit 0
fi

# ── Watch mode: close one notification once its source is seen or gone ──────
if [[ "${1:-}" == "watch" ]]; then
  id="$2" addr="$3" pane="$4" socket="$5" owner="$6"
  start=$SECONDS

  finish() {
    local reason="$1"
    if [[ "$(notif_owner)" == "$owner" ]]; then
      close_notification "$id"
      log "close id=$id pane=${pane:-none} reason=$reason after=$((SECONDS - start))s"
    else
      log "drop id=$id pane=${pane:-none} reason=daemon-restarted after=$((SECONDS - start))s"
    fi
    exit 0
  }

  # Its session's next toast closed it (replace_last), and has a watcher
  # of its own.
  replaced() {
    local last
    [[ -n "$pane" ]] || return 1
    read -r last _ 2>/dev/null <"$(watch_base "$pane" "$socket").last" \
      || return 1
    [[ "$last" != "$id" ]]
  }

  checks=0
  while sleep 3; do
    replaced && exit 0
    if [[ -n "$pane" ]]; then
      state=$(pane_state "$pane" "$socket")
      [[ "$state" == gone ]] && finish pane-gone
      [[ "$state" == shown && "$(active_window)" == "$addr" ]] && finish focused
    else
      window_alive "$addr" || finish window-gone
      [[ "$(active_window)" == "$addr" ]] && finish focused
    fi
    (( ++checks % 20 )) || [[ "$(notif_owner)" == "$owner" ]] \
      || finish daemon-restarted
  done
  exit 0
fi

# ── Watch-remote mode: close a pane's toasts on the laptop once it is seen ──
# Runs on the host with no desktop, which alone can see its panes: seen is
# shown (pane_state) to a client with focus (session_focused). One watcher
# per pane (the .run lock) closes every toast send_to_laptop added to the
# pane's .ids since, in one call; the laptop closes only toasts it showed
# for this host while its daemon runs (remote mode). It stops once the pane
# is gone, or once it is seen with no toast left. A laptop that sleeps
# through the close keeps the toasts.
if [[ "${1:-}" == "watch-remote" ]]; then
  pane="$2" socket="${3:-}"
  base=$(watch_base "$pane" "$socket")
  exec 9>>"$base.run"
  flock -n 9 || exit 0
  start=$SECONDS
  while sleep 3; do
    case "$(pane_state "$pane" "$socket")" in
      gone) reason=pane-gone ;;
      shown) session_focused "$pane" "$socket" || continue
        reason=focused ;;
      *) continue ;;
    esac
    { flock 8; ids=$(cat "$base.ids" 2>/dev/null) || ids=""; : >"$base.ids"; } \
      8>>"$base.lock"
    if [[ -n "$ids" ]]; then
      jq -Rnc '{close: [inputs | select(test("^[0-9]+$")) | tonumber]}' \
        <<<"$ids" | to_laptop >/dev/null || reason="$reason-unsent"
      log "remote close ids=${ids//$'\n'/,} pane=$pane reason=$reason after=$((SECONDS - start))s"
    fi
    {
      flock 8
      if [[ "$reason" == pane-gone* ]]; then
        rm -f "$base.ids"
        exit 0
      fi
      [[ -s "$base.ids" ]] || exit 0
    } 8>>"$base.lock"
  done
  exit 0
fi

# ── Remote mode: a toast from a session on another host (send_to_laptop) ───
# The forced command of that host's key, which names the host. stdin is one
# JSON object: a toast, {title, body, urgency, tmux: the pane id a click
# attaches to there}, whose id this prints for the sender's watcher, or
# {close: [ids]}. The record keeps each toast this host was shown with the
# daemon's bus name then, so a close reaches only those, and none once the
# daemon has restarted and numbered other notifications from 1 again, and
# the pane, so a pane's new toast closes its one before (as replace_last
# does for a pane here). The
# beep and call rules are hook mode's. The pane goes in a hint of its own,
# claude-host-tmux: a bar whose Notifs.qml predates it (it reloads only on
# a restart) passes claude-tmux to focus mode as a pane of the laptop's
# tmux, and would select whatever pane there has that id. An ssh session
# may have no D-Bus address of its own; the session bus is found from
# XDG_RUNTIME_DIR.
if [[ "${1:-}" == "remote" ]]; then
  HOST="${2:-}"
  plain_word "$HOST" || exit 2
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  RECORD="$XDG_RUNTIME_DIR/claude-notify/remote-$HOST"
  mkdir -p "${RECORD%/*}"
  INPUT=$(head -c 65536)
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$INPUT" || exit 2
  if jq -e 'has("close")' >/dev/null <<<"$INPUT"; then
    mapfile -t WANTED < <(jq -r '.close | arrays | .[] | numbers | tostring' <<<"$INPUT")
    OWNER=$(notif_owner)
    {
      flock 8
      kept=()
      while read -r id owner pane; do
        [[ -n "$OWNER" && "$owner" == "$OWNER" ]] || continue
        if [[ " ${WANTED[*]} " == *" $id "* ]]; then
          close_notification "$id"
          log "remote close id=$id host=$HOST"
        else
          kept+=("$id $owner${pane:+ $pane}")
        fi
      done < <(cat "$RECORD" 2>/dev/null)
      if (( ${#kept[@]} )); then printf '%s\n' "${kept[@]}"; fi >"$RECORD"
    } 8>>"$RECORD.lock"
    exit 0
  fi
  TITLE=$(jq -r '.title | strings' <<<"$INPUT")
  BODY=$(escape_markup "$(jq -r '.body | strings' <<<"$INPUT")")
  URGENCY=$(jq -r '.urgency | strings' <<<"$INPUT")
  TARGET=$(jq -r '.tmux | strings' <<<"$INPUT")
  [[ -n "$TITLE" ]] || exit 2
  [[ "$URGENCY" =~ ^(low|normal|critical)$ ]] || URGENCY=normal
  plain_word "$TARGET" || TARGET=""
  QUIET=$(quiet_reason) || QUIET=""
  case "$QUIET" in
    "") play_sound ;;
    mic) BODY="Open the session to read it." ;;
  esac
  NOTIF_ID=$(timeout 5 notify-send --print-id \
    --app-name="Claude Code" \
    -u "$URGENCY" \
    -t "$TOAST_MS" \
    -h "string:claude-host:$HOST" \
    ${TARGET:+-h "string:claude-host-tmux:$TARGET"} \
    -- "$TITLE" "$BODY" 2>/dev/null) || exit 1
  [[ "$NOTIF_ID" =~ ^[0-9]+$ ]] || exit 1
  OWNER=$(notif_owner)
  replaced=() newer=""
  {
    flock 8
    kept=()
    while read -r id owner pane; do
      if [[ -n "$TARGET" && "$pane" == "$TARGET" && "$owner" == "$OWNER" \
          && "$id" =~ ^[0-9]+$ ]]; then
        if (( id > NOTIF_ID )); then
          newer=$id
          kept+=("$id $owner $pane")
        else
          replaced+=("$id")
        fi
      else
        kept+=("$id $owner${pane:+ $pane}")
      fi
    done < <(cat "$RECORD" 2>/dev/null)
    # The pane's newer toast got here first (ids only grow, as in
    # replace_last): it stays, and this one goes.
    if [[ -n "$newer" ]]; then
      replaced+=("$NOTIF_ID")
    else
      kept+=("$NOTIF_ID $OWNER${TARGET:+ $TARGET}")
    fi
    printf '%s\n' "${kept[@]}" >"$RECORD"
  } 8>>"$RECORD.lock"
  for id in "${replaced[@]}"; do
    close_notification "$id"
    log "remote close id=$id host=$HOST reason=replaced by=${newer:-$NOTIF_ID}"
  done
  log "remote id=$NOTIF_ID host=$HOST pane=${TARGET:-none} quiet=${QUIET:-none}"
  printf '%s\n' "$NOTIF_ID"
  exit 0
fi

# ── Alert mode: one of ome's alerts, from its bridge (ome#34) ───────────────
# The bridge runs this only while the screen is unlocked, the one sign ome
# takes that the owner is here; `away` still quiets the beep, as it does a
# Claude Code toast's. In a call the title goes
# too: ome's titles name a mail's sender and subject. The click goes to focus
# mode through the bar's hook for app name ome, with the url hint. The bridge
# takes the printed id as proof the toast showed; without one, ome pushes
# the alert to the phone instead, so a notify-send that hangs is cut off
# well inside the bridge's own limit, before it can show the toast late.
# The icon, dev.jaeho.Ome, is a copy of ome's src/ome/static/icon.svg that
# the hypr package stows into the hicolor theme; a new ome icon goes there.
if [[ "${1:-}" == "alert" ]]; then
  TITLE="${2:-}" BODY="${3:-}" URL="${4:-}"
  QUIET=$(quiet_reason) || QUIET=""
  case "$QUIET" in
    "") play_sound ;;
    mic) TITLE="ome" BODY="Open ome to read it." ;;
  esac
  NOTIF_ID=$(timeout 5 notify-send --print-id \
    --app-name=ome \
    --app-icon=dev.jaeho.Ome \
    -u normal \
    -t "$TOAST_MS" \
    -h "string:ome-url:$URL" \
    -- "$TITLE" "$BODY" 2>/dev/null) || exit 1
  log "alert id=$NOTIF_ID quiet=${QUIET:-none}"
  printf '%s\n' "$NOTIF_ID"
  exit 0
fi

# When this hook started, on this host's clock, which is also the clock of
# Claude Code's session registry. ome ends a wait when the registry says the
# session's status changed after it, and the post below can reach ome
# seconds later (it goes as the hook ends, after the toast): timed by its
# arrival, an answer given while the hook ran would keep the wait (ome#43).
HOOK_AT_MS=$(date +%s%3N)
INPUT=$(cat)
EVENT=$(echo "$INPUT" | jq -r '.hook_event_name // empty')
TMUX_SOCKET="${TMUX:-}"
TMUX_SOCKET="${TMUX_SOCKET%%,*}"

# A session ome's chat marked quiet with the tmux option @ome-quiet (ome#61)
# never reaches the owner by itself: no toast, bell or beep here or on the
# laptop. Its posts still go to ome, saying quiet, so ome records its waits
# for the Sessions page without pushing them to the phone. The format, unlike
# show-options -w, also finds a mark set on the session or globally. When
# tmux does not answer within a second, the posts leave quiet out and ome
# goes by its own listing of the session. The limit is on the read: a tmux
# client hands the server its output, so a hung server holds that pipe open
# even once the client is killed.
OME_QUIET=false
if [[ "${TMUX_PANE:-}" == %* ]]; then
  if IFS= read -r -t 1 OME_MARK < <(timeout -s KILL 1 \
      tmux ${TMUX_SOCKET:+-S "$TMUX_SOCKET"} display-message -p \
      -t "$TMUX_PANE" '#{@ome-quiet}' </dev/null 2>/dev/null); then
    [[ "$OME_MARK" == on ]] && OME_QUIET=true
  else
    OME_QUIET=""
  fi
fi

# ── ome: a push when a session waits on the owner (ome#21 step 4) ───────────
# Posts this session's hook event to ome's /hooks/session, which starts a
# waiting episode on a Notification that needs the owner, pushes once, and
# ends it on the next UserPromptSubmit or Stop. A StopFailure (a turn cut off
# by a rate limit) adds its error type, and as message the error text Claude
# Code shows (it names a usage limit's reset), for ome's "limited" state.
# Stop's last_assistant_message is Claude's reply and is never posted.
# A Notification's post goes as the hook ends, saying where its toast went
# (LAPTOP): shown, by notify-send here or on the laptop (send_to_laptop,
# which posts once the laptop answers), or seen, as the owner is looking at
# the pane. ome pushes the wait to the phone unless the laptop showed it or
# he is looking, and the laptop is unlocked, so a toast that fails falls
# back to the phone. The others go at once, except that they wait for the
# session's Notification posts still pending (their marks, up to 30 s for
# a hook that died with its mark): a Notification that reached ome after
# the session's next prompt or Stop would open a wait already answered.
# In the background with a 2 s timeout, so it never holds the hook, except
# a quiet session's Notification (ome_took_quiet), the one post whose answer
# is read.
# The bearer token lives outside dotfiles, in each host's
# ~/.config/ome/session-hook.token; without it nothing is posted. The token
# goes to curl as a header file, never on its command line. The URL has no
# override: a project's settings env reaches hooks, and an override there
# would send the token wherever it pointed. For the same reason curl's
# first option is -q, so a .curlrc cannot add a URL or a proxy.
post_to_ome() {
  local laptop="${1:-}" token_file="$HOME/.config/ome/session-hook.token"
  local token body
  [[ -r "$token_file" ]] || return 0
  token=$(<"$token_file")
  body=$(jq -c --arg host "$(uname -n)" --arg laptop "$laptop" \
    --arg quiet "$OME_QUIET" --arg at_ms "$HOOK_AT_MS" \
    '{host: $host, session_id, hook_event_name, notification_type, title,
      message, cwd, at_ms: ($at_ms | tonumber? // null)}
     + if .hook_event_name == "StopFailure"
       then {error, message: .last_assistant_message} else {} end
     + if $laptop != "" then {laptop: $laptop} else {} end
     + if $quiet != "" then {quiet: ($quiet == "true")} else {} end' \
    <<<"$INPUT") || return 0
  curl -q -s -f -m 2 -X POST https://ome.jaehho.com/hooks/session \
    -H @<(printf 'Authorization: Bearer %s\n' "$token") \
    -H 'Content-Type: application/json' --data-binary "$body" || true
}
LAPTOP="" POST_AT_EXIT=""
POST_MARKS="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/claude-notify"
POST_SESSION=$(jq -r '.session_id // "" | gsub("[^A-Za-z0-9-]"; "")' <<<"$INPUT")
POST_MARK="$POST_MARKS/post-$POST_SESSION.$$"
post_notification() {
  post_to_ome "$LAPTOP"
  rm -f "$POST_MARK"
}
# Posts a quiet session's Notification now, not as the hook ends, and says
# whether ome took its wait as quiet (it answers "quiet": true), which is
# what tells chat of it. A post that fails, or a wait ome joins to one
# already open, would otherwise reach no one, so those still toast.
ome_took_quiet() {
  local answer
  POST_AT_EXIT=""
  answer=$(post_to_ome)
  rm -f "$POST_MARK"
  jq -e '.quiet == true' >/dev/null 2>&1 <<<"$answer"
}
post_at_exit() {
  [[ -z "$POST_AT_EXIT" ]] || (post_notification &) >/dev/null 2>&1
}
post_after_notifications() {
  local _
  for _ in {1..60}; do
    compgen -G "$POST_MARKS/post-$POST_SESSION.*" >/dev/null || break
    sleep 0.5
  done
  post_to_ome
}
case "$EVENT" in
  UserPromptSubmit|Stop|StopFailure)
    (post_after_notifications &) >/dev/null 2>&1
    ;;
  Notification)
    { mkdir -p "$POST_MARKS" && : >"$POST_MARK"; } 2>/dev/null || true
    POST_AT_EXIT=1
    trap post_at_exit EXIT
    ;;
esac
# UserPromptSubmit is only ome's: no toast for it.
[[ "$EVENT" == UserPromptSubmit ]] && exit 0

truncate() {
  local text="$1" max="${2:-200}"
  if (( ${#text} > max )); then
    echo "${text:0:$max}…"
  else
    echo "$text"
  fi
}

case "$EVENT" in

  Stop)
    [[ $(echo "$INPUT" | jq -r '.stop_hook_active // false') == "true" ]] && exit 0

    TITLE="Claude finished"
    FULL_MSG=$(echo "$INPUT" | jq -r '.last_assistant_message // "Response complete."')
    BODY=$(truncate "$FULL_MSG" 300)
    URGENCY="normal"
    ;;

  # settings.json runs this only for rate_limit, which the title assumes.
  StopFailure)
    TITLE="Claude hit a limit"
    FULL_MSG=$(echo "$INPUT" | jq -r '.last_assistant_message // "The turn ended on a rate limit."')
    BODY=$(truncate "$FULL_MSG" 300)
    URGENCY="normal"
    ;;

  Notification)
    TYPE=$(echo "$INPUT" | jq -r '.notification_type // "unknown"')
    MSG=$(echo "$INPUT" | jq -r '.message // empty')
    HOOK_TITLE=$(echo "$INPUT" | jq -r '.title // empty')

    # Actionable types only. Quota, computer-use, and plugin chatter stay out.
    # idle_prompt is intentionally not handled: Stop already notified with the
    # assistant message when the turn ended; "waiting for input" is just a
    # later nudge with no content.
    case "$TYPE" in
      permission_prompt)
        TITLE="Permission needed"
        BODY="${MSG:-Claude needs your approval.}"
        URGENCY="normal"
        ;;
      worker_permission_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog)
        TITLE="${HOOK_TITLE:-Claude}"
        BODY="${MSG:-$TYPE}"
        URGENCY="normal"
        ;;
      *)
        exit 0
        ;;
    esac
    ;;

  *) exit 0 ;;
esac

if [[ "$OME_QUIET" == true ]]; then
  if [[ "$EVENT" != Notification ]] || ome_took_quiet; then
    log "skip event=$EVENT pane=${TMUX_PANE:-none} reason=quiet-session"
    exit 0
  fi
  log "toast event=$EVENT pane=${TMUX_PANE:-none} reason=quiet-not-taken"
fi

# ── Resolve source window + tmux pane (for notification focus) ────────────────
resolve_window_address() {
  local clients pid

  clients=$(hyprctl clients -j 2>/dev/null) || return 1

  # tmux client PID bridges the client/server split; fall back to own PID
  pid=$(tmux display-message -p '#{client_pid}' 2>/dev/null) || pid=$$
  window_of_pid "$clients" "$pid" && return 0

  # Last resort: focused window (likely correct right after a response)
  active_window
}

# True when the user is already looking at the source window and tmux pane.
# Skip the notification then: the TUI already shows the result. Anything
# that fires while they are elsewhere still lands and stays in the panel.
source_focused() {
  local addr="${1:-}" pane="${2:-}" socket="${3:-}"
  [[ -n "$addr" && "$(active_window)" == "$addr" ]] || return 1
  [[ -z "$pane" || "$(pane_state "$pane" "$socket")" == shown ]]
}

# The source's kitty window has focus but tmux shows another window: ring the
# pane's bell (the caller toasts too). tmux flags that window, .tmux.conf's
# window-status-format draws the flag as an orange index, and tmux clears it
# when you go there; kitty has enable_audio_bell no, so it makes no sound. A
# pane in the window you are on is already on screen, and tmux flags nothing
# for it. A session no client shows gets only the toast: nobody would see a bell.
ring_source_window() {
  local addr="${1:-}" target="${2:-}" socket="${3:-}"
  [[ -n "$addr" && -n "$target" ]] || return 1
  [[ "$(active_window)" == "$addr" ]] || return 1
  ring_pane_bell "$target" "$socket"
}

ring_pane_bell() {
  local target="$1" socket="${2:-}" tty
  tty=$(tmux ${socket:+-S "$socket"} display-message -t "$target" \
    -p '#{?session_attached,#{pane_tty},}' 2>/dev/null) || return 1
  [[ -c "$tty" && -w "$tty" ]] || return 1
  printf '\a' >"$tty"
}

# ── To the laptop: the toast of a host with no desktop (wonlab) ─────────────
# In the background, as the ssh call can take seconds; a Notification's
# post to ome waits for its answer. Remote mode on the laptop shows the
# toast with the beep and quiet rules there, and prints its id, which goes
# to this pane's watcher (watch-remote). The tmux place a click attaches to
# is this pane's id, as for a toast here; the click runs a plain `tmux` over
# ssh, so it goes only for a pane of this host's default tmux server.
send_to_laptop() {
  local place="" id base
  [[ "$TMUX_SOCKET" == "${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)/default" ]] \
    && place="$TMUX_TARGET"
  id=$(jq -nc --arg title "$TITLE" --arg body "$BODY" \
    --arg urgency "${URGENCY:-normal}" --arg tmux "$place" \
    '{title: $title, body: $body, urgency: $urgency, tmux: $tmux}' \
    | to_laptop) || id=""
  if [[ ! "$id" =~ ^[0-9]+$ ]]; then
    log "remote unsent event=$EVENT pane=${TMUX_TARGET:-none}"
    [[ -z "$POST_AT_EXIT" ]] || post_notification
    return 0
  fi
  log "remote send id=$id event=$EVENT pane=${TMUX_TARGET:-none}"
  LAPTOP=shown
  [[ -z "$POST_AT_EXIT" ]] || post_notification
  if [[ -n "$TMUX_TARGET" ]]; then
    base=$(watch_base "$TMUX_TARGET" "$TMUX_SOCKET")
    { flock 8; printf '%s\n' "$id" >>"$base.ids"; } 8>>"$base.lock"
    setsid "${BASH_SOURCE[0]}" watch-remote "$TMUX_TARGET" "$TMUX_SOCKET" \
      </dev/null &>/dev/null &
  fi
}

# ── Dispatch ──────────────────────────────────────────────────────────────────
# Desktop: notify-send when a live Hyprland is reachable; otherwise, on a
# host with its key to the laptop (wonlab), the laptop shows it
# (send_to_laptop).
# SSH_CONNECTION is not a signal: a pane or claude started while tmux was
# attached over ssh keeps it for life.
_runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
  for _sock in "$_runtime"/wayland-*; do
    [[ -S "$_sock" ]] && { export WAYLAND_DISPLAY="${_sock##*/}"; break; }
  done
fi

# The pane id (%N), never session:window.pane: renumber-windows shifts
# indexes when a window closes, so an index target ends up naming
# another window or, once missing, the current pane.
TMUX_TARGET=""
if [[ "${TMUX_PANE:-}" == %* \
      && "$(pane_state "$TMUX_PANE" "$TMUX_SOCKET")" != gone ]]; then
  TMUX_TARGET="$TMUX_PANE"
fi

if recover_hypr; then
  WINDOW_ADDR=$(resolve_window_address) || true

  # Already on the source pane: no toast, no sound, no panel entry.
  if source_focused "${WINDOW_ADDR:-}" "$TMUX_TARGET" "$TMUX_SOCKET"; then
    log "skip event=$EVENT pane=${TMUX_TARGET:-none} reason=focused"
    LAPTOP=seen
    exit 0
  fi
  # A finished turn in another tmux window of this kitty: flag that window
  # orange as well as toasting below, so both say it.
  if [[ "$EVENT" == Stop || "$EVENT" == StopFailure ]] \
      && ring_source_window "${WINDOW_ADDR:-}" "$TMUX_TARGET" "$TMUX_SOCKET"; then
    log "bell event=$EVENT pane=$TMUX_TARGET"
  fi

  QUIET=$(quiet_reason) || QUIET=""
  case "$QUIET" in
    "") play_sound ;;
    mic) BODY="Open the session to read it." ;;
  esac
  [[ -n "$QUIET" ]] && log "quiet event=$EVENT reason=$QUIET"
  BODY=$(escape_markup "$BODY")

  NOTIF_ID=$(timeout 5 notify-send --print-id \
    --app-name="Claude Code" \
    -u "${URGENCY:-normal}" \
    -t "$TOAST_MS" \
    ${WINDOW_ADDR:+-h "string:claude-window:$WINDOW_ADDR"} \
    ${TMUX_SOCKET:+-h "string:claude-tmux-socket:$TMUX_SOCKET"} \
    ${TMUX_TARGET:+-h "string:claude-tmux:$TMUX_TARGET"} \
    -- "$TITLE" "$BODY" 2>/dev/null) || true
  [[ -n "${NOTIF_ID:-}" ]] && LAPTOP=shown
  OWNER=$(notif_owner)
  if [[ -n "${NOTIF_ID:-}" && -n "$TMUX_TARGET" && -n "$OWNER" ]]; then
    replace_last "$(watch_base "$TMUX_TARGET" "$TMUX_SOCKET").last" \
      "$NOTIF_ID" "$OWNER"
  fi

  # Close it from the panel once the user goes to the source, or it dies.
  # Without a window address there is nothing to watch for.
  if [[ -n "${NOTIF_ID:-}" && -n "${WINDOW_ADDR:-}" && -n "$OWNER" ]]; then
    setsid "${BASH_SOURCE[0]}" watch "$NOTIF_ID" "$WINDOW_ADDR" \
      "$TMUX_TARGET" "$TMUX_SOCKET" "$OWNER" </dev/null &>/dev/null &
    log "send id=$NOTIF_ID event=$EVENT pane=${TMUX_TARGET:-none} addr=$WINDOW_ADDR"
  else
    log "send id=${NOTIF_ID:-none} event=$EVENT pane=${TMUX_TARGET:-none} unwatched addr=${WINDOW_ADDR:-none} owner=${OWNER:-none}"
  fi
elif [[ -r "$NOTIFY_KEY" ]]; then
  # No desktop here, and this host's key to the laptop (wonlab): seen and
  # rung as above, with a kitty client's focus in place of the focused
  # window (session_focused), and the toast goes to the laptop.
  if [[ -n "$TMUX_TARGET" \
        && "$(pane_state "$TMUX_TARGET" "$TMUX_SOCKET")" == shown ]] \
      && session_focused "$TMUX_TARGET" "$TMUX_SOCKET"; then
    log "skip event=$EVENT pane=$TMUX_TARGET reason=focused"
    LAPTOP=seen
    exit 0
  fi
  if [[ "$EVENT" == Stop || "$EVENT" == StopFailure ]] \
      && [[ -n "$TMUX_TARGET" ]] \
      && session_focused "$TMUX_TARGET" "$TMUX_SOCKET" \
      && ring_pane_bell "$TMUX_TARGET" "$TMUX_SOCKET"; then
    log "bell event=$EVENT pane=$TMUX_TARGET"
  fi
  # The send posts to ome itself once the laptop answers: it took
  # POST_AT_EXIT along, and this hook's own exit must not post too.
  (send_to_laptop &) >/dev/null 2>&1
  POST_AT_EXIT=""
else
  # Neither (the laptop with its compositor not answering): a kitty OSC 99
  # desktop notification. Clicking focuses the kitty window; we deliberately
  # do NOT auto-switch tmux. The only available trigger would be a global
  # client-focus-in hook, but that fires on any unrelated refocus (not just
  # the notification click) and can yank a different session.
  log "osc event=$EVENT"
  "$HOME/.local/bin/notify" "$TITLE" "$BODY" &
fi

exit 0
