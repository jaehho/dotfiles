status is-interactive; or return

# Inside tmux: pull Hyprland/Wayland env from tmux global before each command.
# Fixes existing panes after a Hyprland restart. A new session still inherits
# from the shell that starts it; publish updates with `tmux setenv -g`.
# It also runs once here, before done.fish decides at load whether it can see
# a focused window: a client attaching without these variables (a phone over
# ssh) removes them from its session (tmux.conf's update-environment), so a
# pane opened after that starts without them.
function __refresh_hyprland_env --on-event fish_preexec
    set -q TMUX; or return
    for var in HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY DISPLAY
        set -l line (tmux show-environment -g $var 2>/dev/null)
        or continue
        string match -q -- '-*' $line; and continue
        set -l val (string replace -r '^[^=]+=' '' -- $line)
        test -n "$val"; and set -gx $var $val
    end
end
__refresh_hyprland_env
