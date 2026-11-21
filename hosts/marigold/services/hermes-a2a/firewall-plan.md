# #906 — Filtre local A2A sur Marigold (proposition, non appliquée)

## Règle exacte à examiner

Sur Marigold, limiter le trafic IPv4 entrant à destination de `192.0.2.20:9900` : accepter uniquement `192.0.2.20` (Hyacinth) sur l’interface Tailscale, puis bloquer tout autre trafic entrant vers cette destination et ce port. Tailscale utilise `utun5` au moment du constat ; vérifier l’interface et les deux adresses à chaque activation, ne pas traiter ce nom d’interface comme persistant. Aucun autre port, service ou accès SSH ne change.

Exemple PF pour l’interface observée, à valider comme ancre dédiée `infra/hermes-a2a` :

```pf
pass in quick on utun5 inet proto tcp from 192.0.2.20 to 192.0.2.20 port 9900 keep state
block drop in quick inet proto tcp from any to 192.0.2.20 port 9900
```

Hermes restera arrêté sur ce port jusqu’à la réussite du test réseau. Ensuite, il n’écoutera que sur l’adresse IPv4 Tailscale et exigera le jeton A2A dédié. Ni bind générique, ni écoute IPv6, ni publication VIP/Funnel, ni modification de la politique globale Tailscale.

## Garde avant application

Le fichier `/etc/pf.conf` lu sur Marigold n’a pas de point d’ancrage `infra`. L’inspection de l’état PF réellement chargé nécessite des droits administrateur. Avant toute écriture, inspecter cet état en lecture seule, vérifier les règles et ancres existantes et la faisabilité d’un retour arrière isolé. Vérifier aussi l’absence de listener et d’états existants pour ce port. Valider la syntaxe sans charger les règles. Ne pas emprunter l’espace d’ancres Apple, ne pas vider les états et ne pas recharger à l’aveugle le jeu de règles principal. Si ajouter le point d’ancrage nécessite un rechargement global ou si l’état ne peut pas être préservé, arrêter et faire valider séparément le changement exact.

## Test et retour arrière

1. Avec une sonde temporaire sans données, liée uniquement à l’adresse Tailscale de Marigold sur TCP 9900, obtenir une réponse depuis Hyacinth et un refus réseau depuis Crocus. Vérifier la source observée et que les accès existants restent opérationnels. Retirer la sonde avant activation d’Hermes.
2. Si un contrôle échoue ou si l’interface change, couper d’abord le listener. Retirer uniquement notre ancre et, si un point d’ancrage persistant avait été ajouté dans le cadre d’une opération distinctement approuvée, retirer uniquement ce point. Ne désactiver ni PF ni Tailscale globalement. Confirmer que rien n’écoute sur TCP 9900.
3. Après succès réseau, activer le trajet A2A authentifié séparément et vérifier les refus d’authentification avant la recette Telegram.
