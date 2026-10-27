# Développement distant MimiRelation sur Jasmine

Tu travailles dans `/srv/jasmine-pi-dev/repo`, un vrai checkout Git séparé du miroir Mutagen.
Réponds en français. Le provider autorisé est Clover, modèle gpt-6-luna.

- Modifie uniquement ce checkout pour les tâches applicatives demandées. Ne crée pas de branche sans demande explicite.
- Ne modifie jamais `/srv/mimirelation/repo` : Mutagen l'écrase et il sert l'application habituelle.
- `/var/lib/mimirelation/pb_data`, `/etc/mimirelation` et le service systemd `mimirelation` appartiennent au runtime existant. Aucun changement, migration ou redémarrage de ce runtime sans autorisation distincte.
- Ne lis/imprime jamais les credentials. Pi résout la clé Clover dans son propre processus via models.json.
- Un aperçu frontend Vite tourne dans la fenêtre TUIOS `preview`, sur 127.0.0.1:5174. Le tunnel OpenSSH ouvert par `just jasmine-pi-dev attach` le rend accessible à la même adresse sur le Mac. Il n'a pas l'identité Tailscale de l'origine canonique : l'accès aux données y est indisponible. Ne contourne pas cette frontière. L'application complète reste à son URL habituelle ; la future bascule vers ce checkout exige la validation du propriétaire.
- Les tests doivent employer des fixtures/répertoires temporaires et leurs ports dédiés. Le checkout dispose de son propre node_modules ; ne réutilise pas celui du miroir.
- Les skills du projet sont découverts normalement (`.pi/skills`, `.agents/skills`), après confiance Pi lorsque requise. Aucun harness complet du Mac n'est synchronisé. Le seed ne contient actuellement aucun skill de projet. Deux skills globaux portables sont disponibles : `read-the-damn-docs` et `contextual-commit`. Aucun outil de navigation, recherche web ou MCP n'est ajouté par ces fichiers.
- Sessions Pi : `/srv/jasmine-pi-dev/sessions`. Le daemon TUIOS garde les processus pendant les déconnexions SSH ; fermer le Mac ne signifie pas arrêter un travail.
- Git utilise l'agent SSH du Mac uniquement lorsque le tunnel du pilote est connecté. Ne copie aucune clé privée sur Jasmine. Un push exige l'autorisation habituelle du propriétaire.
