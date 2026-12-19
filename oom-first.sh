# oom-first: make a command the kernel OOM killer's first choice.
#
# Source this file from ~/.bashrc or ~/.zshrc, then wrap your heavy tools:
#
#   source /path/to/linux-anti-freeze/oom-first.sh
#   alias mytool='oomfirst mytool'
#
# It raises the command's oom_score_adj (300 by default, override with
# OOMFIRST_ADJ). Raising it needs no root, and child processes inherit it.

oomfirst() {
    command choom -n "${OOMFIRST_ADJ:-300}" -- "$@"
}
