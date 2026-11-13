# Tes choix : agents et accès par host

**✅ = à préparer selon tes réponses. ❌ = pas demandé. ? = pas encore choisi.** Ce tableau décrit ta cible, pas les installations actuelles. « ❌ » ne demande jamais de désinstaller un composant existant.

Pour un agent partagé, les ✅ locaux restent absents : son moteur, son workspace et ses accès seront déclarés une seule fois sur le host qui l’exécute. Les services qu’il accompagne restent indiqués dans cette matrice.

| Host / usage | Pi | Hermes | Agent partagé | TUIOS | Git | API Gitea | Telegram | Actions métier |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| [acacia](../../hosts/acacia/) — VM de développement Ubuntu | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [anemone](../../hosts/anemone/) — MimiFit : sport, données et assistant | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [aster](../../hosts/aster/) — Agent de tâches et automatisation navigateur | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [azalea](../../hosts/azalea/) — Ancien serveur Content retiré | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [bellflower](../../hosts/bellflower/) — Passerelle Matrix pour Google Messages | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [bluebell](../../hosts/bluebell/) — MimiContent et KiwiFS | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [browallia](../../hosts/browallia/) — Navigateur partagé et automatisation | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [buttercup](../../hosts/buttercup/) — MimiBook : livres et documents | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [calendula](../../hosts/calendula/) — MimiRemind : rappels | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [camellia](../../hosts/camellia/) — Administration privée du site J12Z | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [carnation](../../hosts/carnation/) — Passerelle Matrix pour Instagram | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [clover](../../hosts/clover/) — Proxy des modèles IA | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [cosmos](../../hosts/cosmos/) — OSS Observatory : suivi de projets open source | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [crocus](../../hosts/crocus/) — Serveur Proxmox qui héberge des machines | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [dahlia](../../hosts/dahlia/) — Imagia : bibliothèque de prompts et images | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [daisy](../../hosts/daisy/) — Serveur Proxmox principal des applications | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [dandelion](../../hosts/dandelion/) — Serveur Gitea et base de données | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [edelweiss](../../hosts/edelweiss/) — Modèle de machine virtuelle NixOS | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [foxglove](../../hosts/foxglove/) — Ancien test SurrealDB retiré | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [freesia](../../hosts/freesia/) — Tableau de bord Homarr personnalisé | ? | ? | ❌ | ? | ? | ? | ? | ? |
| [fuchsia](../../hosts/fuchsia/) — Passerelle Matrix pour Meta | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [gardenia](../../hosts/gardenia/) — CRM Twenty actuellement arrêté | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [hawthorn](../../hosts/hawthorn/) — Passerelle publique et tunnels | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [heather](../../hosts/heather/) — MimiHome : recherche de logement | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [hyacinth](../../hosts/hyacinth/) — Passerelle et agent Hermes | ❌ | ✅ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [iris](../../hosts/iris/) — Serveur Proxmox hébergeant Mimosa | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [jasmine](../../hosts/jasmine/) — MimiRelation : application et workspace | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [jonquil](../../hosts/jonquil/) — MimiJob : offres et candidatures | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [larkspur](../../hosts/larkspur/) — Serveur et outils Matrix | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [lavender](../../hosts/lavender/) — Serveur de compilation Android | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [lily](../../hosts/lily/) — Documents Generator : génération de documents | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [lotus](../../hosts/lotus/) — Stockage Garage compatible S3 | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [magnolia](../../hosts/magnolia/) — Serveur de build et cache Nix | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [marigold](../../hosts/marigold/) — Mac principal et miroirs Git | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [mimosa](../../hosts/mimosa/) — Site J12Z et services web | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [muscari](../../hosts/muscari/) — Serveur Proxmox hébergeant plusieurs machines | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [myosotis](../../hosts/myosotis/) — Surveillance et alertes de l’infrastructure | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [orchid](../../hosts/orchid/) — Téléphone Android et Termux | ? | ? | ❌ | ? | ? | ? | ? | ? |
| [peony](../../hosts/peony/) — Brand : identité de marque | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [petunia](../../hosts/petunia/) — MimiMacro : automatisations | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [poppy](../../hosts/poppy/) — Ancien serveur retiré | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [primrose](../../hosts/primrose/) — Automatisations Google Calendar | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [seedling](../../hosts/seedling/) — Modèle de conteneur Debian | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [snowdrop](../../hosts/snowdrop/) — Sandbox pour expérimenter les dotfiles | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [tulip](../../hosts/tulip/) — Runner Gitea Actions | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ? | ? |
| [verbena](../../hosts/verbena/) — Modèle de machine virtuelle NixOS | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [violet](../../hosts/violet/) — Memos : notes personnelles | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |
| [whitelily](../../hosts/whitelily/) — Ancienne VM n8n retirée | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [wisteria](../../hosts/wisteria/) — Ancien test observabilité retiré | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| [zinnia](../../hosts/zinnia/) — Inspiration : tableaux et idées visuelles | ✅ | ❌ | ❌ | ✅ | ✅ | ✅ | ? | ? |

Les colonnes TUIOS, Git et API Gitea traduisent ton choix de développement distant. Les dépôts et droits exacts restent à préciser. Le Git existant d’un runner ou d’un service peut être conservé même si aucun nouvel accès agent local n’est demandé.

**Telegram** : tu le souhaites pour certaines applications seulement ; je n’ai donc sélectionné aucune application à ta place. **Actions métier** : tu as validé le principe (lecture, création, modification, suppression selon l’application), mais les outils et opérations exacts restent à définir. Les « ? » rendent ces précisions visibles.

## Tes remarques et la suite proposée

- **Matrix** : un agent partagé pour Bellflower, Carnation, Fuchsia et Larkspur. Je propose d’abord de concevoir cet accès commun aux services existants. Regrouper les conteneurs peut ensuite être étudié séparément ; un agent commun n’exige pas de déplacer les services.
- **Infrastructure** : un agent partagé pour Crocus, Daisy, Dandelion, Hawthorn, Iris, Lotus, Magnolia, Muscari, Myosotis, Lavender et Tulip. Il aurait le contexte du dépôt infra et des outils précis par service ; son moteur, son host et ses droits restent à concevoir. Hawthorn serait ainsi accompagné depuis cet agent, sans imposer un agent sur la gateway publique.
- **Orchid** : tu souhaites explorer un agent sur le téléphone pour le piloter. Je conserve cette intention ; il faut examiner la compatibilité Pi/Hermes et les actions Android possibles avant de choisir le moteur.
- **Azalea et autres hosts retirés** : je recommande de les masquer par défaut dans la future vue courante, en conservant leur inventaire et leur historique. Aucune suppression effectuée.
- **Freesia** reste à décider, comme tu l’as indiqué.
- **Marigold** : pas de nouvel agent dédié demandé ; les agents et outils existants sont conservés.

## Déclaration et installation

Les [réponses conservées](../../ops/remote-workspace/host-preferences.json) servent de base de travail à #862. Ce fichier ne configure pas les machines et aucun installateur ne l’applique. La déclaration finale devra relier host, projet, moteur, canaux et permissions ; l’installateur préparera ensuite les outils, le workspace, les accès et la sauvegarde, avec vérifications. Le socle Pi dispose déjà de [son mécanisme d’installation](../../ops/pi/README.md), mais l’installation générique de toutes ces capacités reste à construire.

La prochaine clarification peut se limiter aux applications que tu veux joindre par Telegram, puis aux actions métier attendues. Les choix déjà exprimés ne sont pas à refaire.
