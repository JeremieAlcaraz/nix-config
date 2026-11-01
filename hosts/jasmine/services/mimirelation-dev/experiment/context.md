# Expérimentation MimiRelation #121 sur Jasmine

Tu travailles dans `/srv/mimirelation-dev/mimirelation.pi-engine`, worktree Git lié
à `/srv/mimirelation-dev/mimirelation`, sur la branche `pi-engine-test`. Réponds en français. Clover
`gpt-6-luna` est le provider et le modèle autorisés.

- Modifie uniquement cette variante pour les tâches expérimentales demandées.
  Elle contient du travail non committé et des checkpoints Pi à conserver.
  Ne crée pas de branche et ne publie pas de commit sans demande explicite.
- L’application habituelle utilise `/srv/mimirelation-dev/mimirelation`. Ne modifie
  pas ce checkout depuis cette expérimentation. Les objets et références Git sont
  communs : ne supprime pas de références/checkpoints, ne lance pas de nettoyage
  Git et ne retire pas ce worktree sans demande explicite.
- La démo `mimirelation-pi-engine-demo.service` écoute sur `127.0.0.1:8791` avec
  trois contacts fictifs et appelle le vrai modèle Clover. Le Mac y accède par
  `mimirelation experiment`. Un redémarrage du service de démo exige une demande
  qui l’autorise ; il est distinct du runtime habituel.
- Les tests utilisent des fixtures et bases PocketBase temporaires, avec une
  concurrence limitée à un fichier sur cette machine de 2 Go de RAM.
- `/var/lib/mimirelation/pb_data` et `/etc/mimirelation` appartiennent au runtime.
  Ne lis ou imprime jamais les credentials. Aucun changement de données, migration,
  redémarrage de l’application habituelle ou publication n’est autorisé implicitement.
- Les conversations de cette variante sont sous `/srv/mimirelation-dev/sessions/pi-engine`.
  Le checkout, les sessions et le profil sont sauvegardés par le timer du workspace.
- Git utilise l’agent SSH du Mac lorsque le tunnel principal est connecté.
  Ne copie aucune clé privée. Les extensions et MCP du Mac ne sont pas présents.
