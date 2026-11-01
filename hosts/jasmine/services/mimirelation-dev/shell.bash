# Sourced by the managed interactive Bash block on Jasmine.
case "$-" in *i*) ;; *) return ;; esac
export PATH="/root/.local/bin:/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin"
export STARSHIP_CONFIG=/srv/mimirelation-dev/starship.toml
export SSH_AUTH_SOCK=/run/mimirelation-dev/ssh-agent.sock
alias pi=/srv/mimirelation-dev/launch.sh
alias cdm='cd /srv/mimirelation-dev/mimirelation'
eval "$(/root/.local/bin/starship init bash)"
