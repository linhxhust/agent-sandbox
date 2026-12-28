set -gx EDITOR hx

alias gst="git status"
alias glg="git log --stat"
alias glo="git log --oneline --decorate --color"
alias glog="git log --oneline --decorate --color --graph"
alias glogg="git log --oneline --decorate --color --graph --all"
alias g="git"
alias ga="git add"
alias gd="git diff"
alias gst="git status"
alias gf="git fetch"
alias gco="git checkout"
alias git_current_branch="git branch --show-current"
alias ggpull='git pull origin $(git_current_branch)'

set -U fish_greeting ""

# Add your own aliases here, e.g. a second Claude profile:
# alias claude-alt='CLAUDE_CONFIG_DIR="$HOME/.claude-alt" claude'
