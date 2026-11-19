# Origine publique MimiBrand

Cible de livraison : `https://brand.jeremiealcaraz.com`. La préparation du proxy ne publie pas cette adresse : le connecteur Cloudflare dédié et la route DNS sont nécessaires. Ne pas ajouter cette adresse au tunnel J12Z existant.

- L’application reste sur `https://host.tailnet.example/`. Aucun endpoint applicatif ou S3 n’est exposé par l’origine publique.
- `lotus/services/garage/ensure-mimibrand-public.sh` prépare le bucket `mimibrand-public`. L’application utilise son accès Garage existant `brand-app`, sans droit owner sur le nouveau bucket. Aucune copie automatique des images privées.
- Le connecteur dédié transmet à Caddy sur `127.0.0.1:8086` avec `Host: brand.jeremiealcaraz.com`. Caddy ne sert que les chemins `/images/<sha256>.(png|jpg|webp)` en GET/HEAD, depuis le bucket website dédié. Les réponses portent `Cache-Control: no-store` pour faciliter la dépublication ; vérifier que la zone Cloudflare n’écrase pas cette directive.
- Le secret du connecteur est sauvegardé dans 1Password (`Personal`, item `mimibrand-cloudflare-tunnel`) puis chargé sur Hawthorn à partir de SOPS. Le certificat d’administration reste sur le contrôleur.

## Activation et recette

1. Préparer et vérifier le bucket sans y écrire d’image existante. Déployer Caddy et son connecteur, puis confirmer le listener local et les connexions Cloudflare. Créer la route DNS seulement après ces vérifications, sans écrasement d’un enregistrement existant.
2. Vérifier depuis Internet qu’un chemin non publié, une route d’administration et une méthode autre que GET/HEAD ne donnent aucun contenu d’image. Vérifier que l’origine J12Z et la lecture Brand via Tailscale répondent toujours.
3. Seulement après validation de l’origine publique, activer `BRAND_ENABLE_PUBLIC_SHARING=true` pour le service Brand de Peony. Publier puis dépublier une image synthétique ; vérifier visibilité publique, contenu identique, cache et retour à 404. Ne pas utiliser une image privée réelle comme sonde publique.
4. Ajouter l’origine à `docs/reference/garage-endpoint-policy.md` dès son activation vérifiée.

## Retour arrière

Désactiver le connecteur dédié pour stopper la diffusion ; ne pas arrêter le service Cloudflare J12Z. La désactivation de `BRAND_ENABLE_PUBLIC_SHARING` retire les actions privées mais ne retire pas les images déjà publiées. Conserver le bucket et le secret de récupération, sans suppression compensatoire. Les copies téléchargées par des tiers ne peuvent pas être rappelées.
