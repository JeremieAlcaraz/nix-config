#!/usr/bin/env bash
# Construit MimiContent sur Magnolia à partir d'un commit précis. Sans root, sans secret : lecture
# seule du dépôt sur Gitea. Usage : build.sh <référence> ; la dernière ligne donne le commit construit.
set -euo pipefail

REF="${1:?usage: build.sh <branche ou commit>}"
URL=https://host.tailnet.example/jeremiealcaraz/mimicontent.git
GO_VERSION=1.26.6
GO_SHA256=708effb774be8237570d0add163225abbdfaf4fca28b2611df167beba4feef89
BASE="$HOME/.cache/mimicontent-build"
KEEP=3

[[ "$(hostname -s)" == magnolia ]] || { echo "run on magnolia" >&2; exit 1; }
[[ "$REF" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "invalid reference: $REF" >&2; exit 1; }
mkdir -p "$BASE/tools" "$BASE/out"
exec 9>"$BASE/.lock"
flock -n 9 || { echo "another MimiContent build is running" >&2; exit 1; }

if [[ "$REF" =~ ^[0-9a-f]{40}$ ]]; then commit="$REF"; else
  commit="$(git ls-remote --exit-code "$URL" "refs/heads/$REF" | cut -f1)"
fi
out="$BASE/out/$commit"
if [[ -f "$out/SHA256SUMS" ]] && (cd "$out" && sha256sum --check --status SHA256SUMS); then
  touch "$out"
  echo "already built" >&2
  echo "$commit"
  exit 0
fi

go="$BASE/tools/go-$GO_VERSION"
if [[ ! -x "$go/bin/go" ]]; then
  curl -fsSL "https://go.dev/dl/go$GO_VERSION.linux-amd64.tar.gz" -o "$BASE/go.tgz"
  printf '%s  %s\n' "$GO_SHA256" "$BASE/go.tgz" | sha256sum --check --status
  rm -rf "$go" && mkdir -p "$go"
  tar -C "$go" --strip-components=1 -xzf "$BASE/go.tgz"
  rm -f "$BASE/go.tgz"
fi

src="$BASE/src"
rm -rf "$src" "$out"
git init -q --template= "$src"
git -C "$src" fetch -q --depth 1 "$URL" "$commit"
git -C "$src" -c advice.detachedHead=false checkout -q FETCH_HEAD
[[ "$(git -C "$src" rev-parse HEAD)" == "$commit" ]]

cat > "$BASE/compile.sh" <<'X'
set -euo pipefail
cd "$SRC/apps/kiwifs/ui"
# npm 11, comme sur Bluebell : npm 10 refuse les dépendances facultatives de ce lockfile.
npx --yes npm@11.17.0 ci --no-audit --no-fund --ignore-scripts --loglevel=error
npx vite build --logLevel warn
test -s dist/index.html
cd ..
go build -trimpath -ldflags "-s -w -X main.version=$COMMIT" -o "$SRC/kiwifs" .
X
# La compilation de l'interface dépasse 3 Go : au-delà de 2,8 Go elle passe par le swap, sans
# toucher à la mémoire du cache Nix servi par Magnolia.
start="$(date +%s)"
unit="mimicontent-build-${commit:0:12}"
if ! systemd-run --user --quiet --collect --wait --unit="$unit" \
  -p MemoryHigh=2800M -p Nice=10 -p RuntimeMaxSec=1200 \
  --setenv=PATH="$go/bin:$PATH" --setenv=SRC="$src" --setenv=COMMIT="$commit" \
  --setenv=CGO_ENABLED=0 --setenv=GOTOOLCHAIN=local --setenv=GOFLAGS='-buildvcs=false -mod=readonly' \
  --setenv=NODE_OPTIONS=--max-old-space-size=5000 \
  nix shell nixpkgs#nodejs_22 -c bash "$BASE/compile.sh"; then
  journalctl --user -u "$unit" -o cat --no-pager | tail -40 >&2
  exit 1
fi

mkdir -p "$out.part"
gzip -6 -c "$src/kiwifs" > "$out.part/kiwifs.gz"
install -m 0755 "$src/kiwifs" "$out.part/kiwifs"
printf '%s\n' "$commit" > "$out.part/COMMIT"
(cd "$out.part" && sha256sum kiwifs COMMIT > SHA256SUMS)
mv "$out.part" "$out"
rm -rf "$src"
# shellcheck disable=SC2012 # noms de dossiers = commits
ls -1dt "$BASE/out"/*/ | tail -n +$((KEEP + 1)) | xargs -r rm -rf
echo "built in $(($(date +%s) - start))s" >&2
echo "$commit"
