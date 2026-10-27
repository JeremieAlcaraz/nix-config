# Sourced by the managed interactive Bash block on Jasmine.
case "$-" in *i*) ;; *) return ;; esac
export PATH="/root/.local/bin:/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin"
export STARSHIP_CONFIG=/srv/jasmine-pi-dev/starship.toml
export SSH_AUTH_SOCK=/run/jasmine-pi-dev/ssh-agent.sock
alias pi=/srv/jasmine-pi-dev/launch.sh
alias cdm='cd /srv/jasmine-pi-dev/repo'
eval "$(/root/.local/bin/starship init bash)"
