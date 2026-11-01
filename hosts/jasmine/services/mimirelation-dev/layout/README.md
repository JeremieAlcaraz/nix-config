# Renommage du checkout `repo` → `mimirelation`

Applique sur Jasmine la [convention des checkouts](../../../../../ops/dev-shell/README.md#convention-des-checkouts) :
`/srv/mimirelation-dev/mimirelation` pour le principal, `mimirelation.<variante>` à côté.

```sh
python3 hosts/jasmine/services/mimirelation-dev/layout/manage.py             # plan local + empreinte
python3 hosts/jasmine/services/mimirelation-dev/layout/manage.py preflight   # lecture seule
python3 hosts/jasmine/services/mimirelation-dev/layout/manage.py apply --expected-source-sha256 <sha>
python3 hosts/jasmine/services/mimirelation-dev/layout/manage.py status      # journal + processus bloquants
python3 hosts/jasmine/services/mimirelation-dev/layout/manage.py finish --expected-source-sha256 <sha>
```

`apply` (une seule fois, refusé si le journal existe) :

1. prend le verrou de la sauvegarde workspace et arrête son timer ;
2. conserve dans le journal les 12 fichiers déployés qu'il remplace (drop-in systemd, launch/shell/context/preview, config de sauvegarde, script de sauvegarde PocketBase) ;
3. arrête `mimirelation`, renomme le dossier, laisse un lien `repo → mimirelation` pour les shells et Pi déjà ouverts ;
4. redémarre le service et vérifie les santés 5173/8170/8181, le `WorkingDirectory`, HEAD et l'état Git ;
5. lance une sauvegarde avec restauration vérifiée, puis réactive le timer.

Tout échec après l'étape 1 remet automatiquement l'ancien dossier, les anciens fichiers, le service et le timer.
`rollback` fait de même manuellement tant que `finish` n'a pas eu lieu.

`finish` retire le lien `repo` seulement si aucun processus lancé avant le renommage n'a encore son
répertoire dans le checkout (Pi et shells TUIOS ouverts avant). Le lien `/srv/jasmine-pi-dev` reste
inchangé. Après `apply`, lancer `just dev-shell jasmine apply` pour régénérer `INFRA_DEV_REPO`.

Journal : `/var/lib/mimirelation-dev-layout/journal.json` (root, 0600). Ne jamais rejouer `apply`.
