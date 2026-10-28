# Interactive only: noninteractive Fish and SSH commands retain their environment.
status is-interactive; or return

set -g fish_greeting
fish_add_path --path "$INFRA_DEV_SHELL_ROOT/bin" $HOME/.local/bin $INFRA_DEV_EXTRA_PATHS
set -gx STARSHIP_CONFIG "$INFRA_DEV_SHELL_ROOT/starship.toml"
set -gx EDITOR nano
set -gx VISUAL nano
set -gx FZF_DEFAULT_COMMAND 'rg --files --hidden -g !.git'
if set -q INFRA_DEV_AGENT_SOCKET; and test -S "$INFRA_DEV_AGENT_SOCKET"
    set -gx SSH_AUTH_SOCK "$INFRA_DEV_AGENT_SOCKET"
end

function c --description 'Rejoindre le dépôt de cet hôte'
    cd "$INFRA_DEV_REPO"
end
function cdm --description 'Rejoindre le dépôt (compatibilité du pilote)'
    c
end
function pi --description 'Pi avec le profil du projet distant'
    "$INFRA_DEV_PI" $argv
end
function bat --description 'bat (nom Debian : batcat)'
    command batcat $argv
end
function fd --description 'fd (nom Debian : fdfind)'
    command fdfind $argv
end
abbr --erase ll
abbr --erase la
function ll --wraps eza --description 'Liste détaillée comme sur le Mac'
    command eza -la --icons --group-directories-first \
        --ignore-glob='.DS_Store|Android|Movies|Music|Pictures|node_modules|__pycache__|.pyc|venv|.venv|.git|.svn|.hg' $argv
end
function la --wraps eza --description 'Liste détaillée comme sur le Mac'
    ll $argv
end
function lla --wraps eza --description 'Liste détaillée sans exclusions'
    command eza -la --icons --group-directories-first $argv
end
function shell-help --description 'Raccourcis du profil distant'
    printf '%s\n' \
        'c : dépôt · pi : assistant · reload : nouveau shell Fish' \
        'gs/ga/gc/gd/gdc/gl/gp/gpl : Git (gpl = pull --ff-only)' \
        'll/la : eza comme sur le Mac · lla : tout afficher · bat : lecture colorée · fd/rg : recherche' \
        't2/t3 : arborescence · htop : processus' \
        'Ctrl-R : historique · Ctrl-T : fichiers · Alt-C : répertoires'
end

abbr --add gs 'git status'
abbr --add ga 'git add'
abbr --add gc 'git commit'
abbr --add gd 'git diff'
abbr --add gdc 'git diff --cached'
abbr --add gl 'git log --oneline --graph --decorate -15'
abbr --add gp 'git push'
abbr --add gpl 'git pull --ff-only'
abbr --add t2 'tree -L 2'
abbr --add t3 'tree -L 3'
abbr --add .. 'cd ..'
abbr --add ... 'cd ../..'
abbr --add reload 'exec fish'

# Debian's packaged bindings work with Fish 3.6; `fzf --fish` needs newer fzf.
if test -r /usr/share/doc/fzf/examples/key-bindings.fish
    source /usr/share/doc/fzf/examples/key-bindings.fish
    fzf_key_bindings
end
"$INFRA_DEV_STARSHIP" init fish | source
