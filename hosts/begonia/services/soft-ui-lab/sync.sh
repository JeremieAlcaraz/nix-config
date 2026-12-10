#!/usr/bin/env bash
# Pulls the latest private build (orphan branch build/private, written by the
# soft-ui-lab Gitea workflow) with a read-only deploy key and switches
# /srv/soft-ui-lab/current atomically. Keeps the last 3 releases.
set -euo pipefail
base=/srv/soft-ui-lab
cache=/var/cache/soft-ui-lab-sync/repo.git
remote=gitea@host.tailnet.example:jeremiealcaraz/soft-ui-lab.git
export GIT_SSH_COMMAND="ssh -i /etc/infra/soft-ui-lab/git.key -o IdentitiesOnly=yes -o UserKnownHostsFile=/etc/infra/soft-ui-lab/known_hosts -o StrictHostKeyChecking=yes -o BatchMode=yes -o ConnectTimeout=15"
[[ -d $cache ]] || git init -q --bare "$cache"
git -C "$cache" fetch -q --depth=1 --force "$remote" +refs/heads/build/private:refs/heads/build/private
rel=$(git -C "$cache" show build/private:RELEASE)
[[ $rel =~ ^[0-9a-f]{12}$ ]] || { echo "bad RELEASE: $rel" >&2; exit 1; }
[[ $(readlink "$base/current" 2>/dev/null) == "releases/$rel" ]] && exit 0
tmp=$base/releases/.$rel.tmp
rm -rf "$tmp"; mkdir -p "$tmp"
git -C "$cache" archive build/private | tar -x -C "$tmp"
[[ -f $tmp/index.html ]]
rm -rf "${base:?}/releases/$rel"; mv "$tmp" "$base/releases/$rel"
ln -sfn "releases/$rel" "$base/current.new"; mv -T "$base/current.new" "$base/current"
ls -1t "$base/releases" | tail -n +4 | while read -r old; do [[ $old == "$rel" ]] || rm -rf "${base:?}/releases/$old"; done
git -C "$cache" gc -q --prune=now
echo "current -> releases/$rel"
