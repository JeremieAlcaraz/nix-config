{ lib
, stdenvNoCC
, fetchurl
, makeWrapper
, nodejs_22
, apiOrigin ? "https://host.tailnet.example"
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "mimidoc";
  version = "0.1.0";

  src = fetchurl {
    url = "https://host.tailnet.example/jeremiealcaraz/documents-generator/releases/download/mimidoc-cli-v${finalAttrs.version}/mimidoc-cli-${finalAttrs.version}.tgz";
    hash = "sha256-aby7sKDMLqHejLpcgWCqUOK2QUx25V/mMU+6aIz51rw=";
  };
  sourceRoot = "package";
  nativeBuildInputs = [ makeWrapper ];
  strictDeps = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/libexec" "$out/bin"
    install -m644 mimidoc.mjs "$out/libexec/mimidoc.mjs"
    makeWrapper ${nodejs_22}/bin/node "$out/bin/mimidoc" \
      --add-flags "$out/libexec/mimidoc.mjs" \
      --set-default MIMIDOC_URL ${lib.escapeShellArg apiOrigin}
    runHook postInstall
  '';

  meta.mainProgram = "mimidoc";
})
