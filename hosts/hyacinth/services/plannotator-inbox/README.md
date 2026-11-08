# Plannotator Inbox sur hyacinth

Service indépendant de Hermes, lancé sous root pour partager l'Inbox locale des agents de ce compte. `apply.sh` vérifie l'identité de l'hôte et l'empreinte du binaire existant, préserve les autres options de `config.json`, installe les unités et démarre les services. Il ne met pas à jour le binaire ni ne redémarre une instance déjà active. Depuis marigold :

```sh
bash hosts/hyacinth/services/plannotator-inbox/apply.sh
ssh root@hyacinth 'systemctl is-active plannotator-inbox; plannotator inbox status; plannotator inbox link --list; systemctl is-active plannotator-inbox-backup.timer'
```

L'URL courante est donnée par `plannotator inbox status`. Le serveur conserve normalement son port entre démarrages, mais peut en choisir un autre si celui-ci est occupé : vérifier l'URL après reconstruction ou conflit de port. La publication utilise le proxy d'interface propre à Plannotator, jamais une exposition manuelle du port local de l'Inbox. Hyacinth est tagué : seul le compte autorisé dans `inboxTailscaleAllow` peut ouvrir l'interface, avec les restrictions d'un invité sur les fonctions réservées au propriétaire.

## Associer une machine

Une liaison est directe et bilatérale, sans transitivité. Les fils restent sur leur machine d'origine. Avant toute opération, vérifier `plannotator inbox link --list` des deux côtés ; ne pas relancer une association dont le résultat est incertain. Une fois l'Inbox de la machine source démarrée et Tailscale fonctionnel, lancer depuis cette machine (adapter le nom SSH de la machine distante si nécessaire) :

```sh
pairing_offer=$(ssh root@hyacinth 'plannotator inbox link --offer --tailscale')
plannotator inbox link "$pairing_offer"
unset pairing_offer
plannotator inbox link --list
ssh root@hyacinth 'plannotator inbox link --list'
```

Ne pas afficher ou enregistrer le code : il contient un secret. Ne pas activer les traces shell. Après interruption, inspecter les deux listes et les journaux avant toute action ; une liaison asymétrique demande une investigation. Les agents se connectent à l'Inbox locale de leur propre machine.

## Sauvegarde et restauration

Le timer `plannotator-inbox-backup.timer` sauvegarde chaque jour `/root/.plannotator` dans le dépôt Restic chiffré existant de Hermes, avec le tag `plannotator-inbox`. Il utilise les identifiants du backup Hermes et n'applique aucune politique de suppression aux snapshots Inbox. Cette copie contient des jetons de liaison et des messages : traiter la restauration comme un secret. Le backup lit les fichiers pendant que l'Inbox fonctionne ; il n'est pas transactionnel entre plusieurs fichiers et une association en cours peut nécessiter une nouvelle liaison après restauration. Les données des autres machines ne sont pas répliquées et nécessitent leur propre sauvegarde.

Vérifier le résultat avec `systemctl status plannotator-inbox-backup.service` et `journalctl -u plannotator-inbox-backup.service`. Pour une restauration, identifier un snapshot `plannotator-inbox` dans le dépôt chiffré puis tester d'abord dans un répertoire isolé avec `restic restore <snapshot> --target <répertoire-isolé>` en chargeant l'environnement du backup Hermes. Vérifier les permissions et la cohérence des données avant toute restauration en place. La restauration en place nécessite une procédure d'arrêt et une autorisation distincte ; ne pas écraser une Inbox active.
