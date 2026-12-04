status is-interactive; or return

# ── fd ───────────────────────────────────────────────────────────────────────
if command -q fd
    abbr --add fd 'fd -HI'
end

# ── fzf ──────────────────────────────────────────────────────────────────────
if command -q fzf; and fzf --fish &>/dev/null
    fzf --fish | source
end

# ── direnv ──────────────────────────────────────────────────────────────────
if command -q direnv
    direnv hook fish | source
end

# ── zoxide ───────────────────────────────────────────────────────────────────
if command -q zoxide
    zoxide init fish | source
end
