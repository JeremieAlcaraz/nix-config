# Sourced by the managed interactive Bash block on Jasmine.
case "$-" in *i*) ;; *) return ;; esac
export PATH="/root/.local/bin:/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin"
export STARSHIP_CONFIG=/srv/mimirelation-dev/starship.toml
# Optional Mac relay; MimiRelation Git explicitly ignores SSH agents.
export SSH_AUTH_SOCK=/run/mimirelation-dev/ssh-agent.sock
export GITEA_CONFIG_PATH=/var/lib/mimirelation-gitea/tea.json
alias pi=/srv/mimirelation-dev/launch.sh
alias cdm='cd /srv/mimirelation-dev/mimirelation'
eval "$(/root/.local/bin/starship init bash)"
