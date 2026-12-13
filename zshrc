# Shell setup for the container, sourced from ~/.zshrc. Edit here, then ./run.sh.
HISTFILE=~/.zsh_history
HISTSIZE=10000
SAVEHIST=10000
setopt APPEND_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE
bindkey -e
autoload -Uz compinit && compinit
PROMPT='%B%F{green}%n@%m%f:%F{blue}%~%f%b%# '

alias ccc='echo "Remember to compact! (ccn if no context)" && claude --dangerously-skip-permissions --continue'
alias ccn='claude --dangerously-skip-permissions'
alias aaa='agy --dangerously-skip-permissions --continue'
alias aan='agy --dangerously-skip-permissions'
alias ddd='codex resume --last --dangerously-bypass-approvals-and-sandbox --dangerously-bypass-hook-trust'
alias ddn='codex --dangerously-bypass-approvals-and-sandbox --dangerously-bypass-hook-trust'
alias ll='ls -lA'
