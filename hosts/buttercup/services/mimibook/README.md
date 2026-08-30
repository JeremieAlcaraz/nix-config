# Mimibook sur Buttercup

Cette déclaration déploie le dépôt `jeremiealcaraz/mimibook` comme runtime Node.js natif supervisé par `mimibook.service`.

## Frontière applicative

- entrée commune : `/` ;
- PDF Review : `/review` ;
- Book Cover : `/cover` ;
- santé read-only : `/__health` ;
- backend local : `127.0.0.1:8765` ;
- publication prévue : `svc:mimibook` sur HTTPS 443, gérée séparément par `just ts-service-add` ;
- état Review Core : `/var/lib/mimibook` ;
- source et versions : `release.conf` ;
- secrets : aucun ; le chat IA est désactivé dans l’unité.

`install-runtime.sh` vérifie les téléchargements Node.js et Typst avec des SHA-256 épinglés. Le build réutilise `scripts/prepare_mimibook_runtime.py` du produit : il découvre les seuls livres déclaratifs sous `books/`, compile leurs registres, prépare les PDFs et contextes de couverture, puis construit les deux interfaces.

`process-compose.yml` est intentionnellement vide : systemd est l’unique superviseur. `.env.template` documente l’absence actuelle de secret ou d’environnement runtime externe.
