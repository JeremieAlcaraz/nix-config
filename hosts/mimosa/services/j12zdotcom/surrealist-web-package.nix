{ pkgs }:

let
  version = "3.9.9";
  revision = "859d17973fb223b0200d7798a39cb55bb40cc737";

  sourceArchive = pkgs.fetchurl {
    url = "https://github.com/surrealdb/surrealist/archive/${revision}.tar.gz";
    hash = "sha256-zKeyKsk3WJy9PLUL0R7r+/YGLXEfxE8lboHzsDJaJFw=";
  };

  bun = pkgs.stdenvNoCC.mkDerivation {
    pname = "bun-baseline";
    version = "1.2.8";

    src = pkgs.fetchurl {
      url = "https://github.com/oven-sh/bun/releases/download/bun-v1.2.8/bun-linux-x64-baseline.zip";
      hash = "sha256-HUiuP0ZJ0oGxTv1yPkm2mkTl2pqNc0HWEaPqWOxHjsE=";
    };

    sourceRoot = "bun-linux-x64-baseline";
    nativeBuildInputs = [
      pkgs.autoPatchelfHook
      pkgs.unzip
    ];
    buildInputs = [ pkgs.openssl ];

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm0755 bun "$out/bin/bun"
      ln -s "$out/bin/bun" "$out/bin/bunx"
      runHook postInstall
    '';
  };

  source = pkgs.stdenvNoCC.mkDerivation {
    pname = "surrealist-web-source";
    inherit version;
    src = sourceArchive;

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -R . "$out/"
      runHook postInstall
    '';
  };

  dependencies = pkgs.stdenvNoCC.mkDerivation {
    pname = "surrealist-web-dependencies";
    inherit version source;
    src = source;

    nativeBuildInputs = [
      bun
      pkgs.cacert
    ];

    dontConfigure = true;
    dontPatchShebangs = true;
    dontFixup = true;

    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR"
      bun install --frozen-lockfile --no-progress
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -R node_modules "$out/node_modules"
      runHook postInstall
    '';

    outputHashAlgo = "sha256";
    outputHashMode = "recursive";
    outputHash = "sha256-Y2uvoujiKTyYKBpsk1mPk8QNdsbnZbeqfM24xfFHKfM=";
  };
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "surrealist-web";
  inherit version source;
  src = source;

  nativeBuildInputs = [
    bun
    pkgs.gzip
    pkgs.nodejs_22
  ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    ln -s ${dependencies}/node_modules node_modules
    # Upstream embeds new Date() into every chunk. Pin it to the tagged commit
    # timestamp so repeated builds produce byte-identical asset hashes.
    substituteInPlace vite.config.ts \
      --replace-fail 'JSON.stringify(new Date())' 'JSON.stringify(new Date(1785519422 * 1000))' \
      --replace-fail 'output: {' $'output: {\n\t\t\t\t\tassetFileNames: (assetInfo) => assetInfo.names?.some((name) => name.endsWith(".wasm"))\n\t\t\t\t\t\t? "assets/[name]-rawfix-[hash][extname]"\n\t\t\t\t\t\t: "assets/[name]-[hash][extname]",'
    export HOME="$TMPDIR"
    node node_modules/typescript/bin/tsc
    node node_modules/vite/bin/vite.js build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -R dist/. "$out/"
    test -s "$out/index.html"

    # Upstream emits gzip-compressed WebAssembly bytes while retaining the
    # .wasm filename. Static servers then advertise application/wasm without a
    # matching Content-Encoding header, so instantiateStreaming sees 1f 8b
    # instead of the required 00 61 73 6d magic. Normalize every WASM asset to
    # its raw deterministic representation before publication.
    while IFS= read -r wasm; do
      magic="$(od -An -tx1 -N4 "$wasm" | tr -d ' \n')"
      if [ "$magic" = "1f8b0800" ]; then
        gzip -dc "$wasm" > "$wasm.raw"
        mv "$wasm.raw" "$wasm"
        magic="$(od -An -tx1 -N4 "$wasm" | tr -d ' \n')"
      fi
      test "$magic" = "0061736d"

      # The upstream filename hashes the compressed bytes. Rename the raw
      # payload and rewrite every generated reference so browsers cannot reuse
      # an already cached gzip response under the old immutable asset URL.
      old_name="$(basename "$wasm")"
      new_name="''${old_name%.wasm}-raw.wasm"
      new_path="$(dirname "$wasm")/$new_name"
      mv "$wasm" "$new_path"
      references="$(grep -rlF --exclude='*.wasm' "$old_name" "$out" || true)"
      test -n "$references"
      while IFS= read -r reference; do
        substituteInPlace "$reference" --replace-fail "$old_name" "$new_name"
      done <<< "$references"
    done < <(find "$out" -type f -name '*.wasm' ! -name '*-raw.wasm' -print)

    test -z "$(find "$out" -type f -name '*.wasm' ! -name '*-raw.wasm' -print -quit)"

    runHook postInstall
  '';

  passthru = {
    inherit revision sourceArchive dependencies bun;
    upstreamTag = "surrealist-v${version}";
  };

  meta = {
    description = "Pinned static Surrealist Web application";
    homepage = "https://surrealdb.com/surrealist";
    license = pkgs.lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
  };
}
