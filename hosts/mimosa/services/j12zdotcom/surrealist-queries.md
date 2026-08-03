# Requêtes utiles pour le studio Surrealist J12Z

Ces requêtes sont conçues pour `prod/j12z` avec l'identité database-level `surrealist_editor`. Elles ont été validées dans Surrealist Web 3.9.9 contre SurrealDB 3.0.5 le 2026-08-03.

## Garde-fous

- Commencer par des requêtes `SELECT` et `RETURN`.
- Ne pas exécuter `DELETE`, `UPDATE`, `REMOVE`, `DEFINE`, `IMPORT` ou une mutation GraphQL sur la production sans objectif, sauvegarde et validation explicites.
- Ne pas exporter les tables `user`, `order`, `session`, `account` ou les tables de livraison email avec leurs enregistrements : elles contiennent des données personnelles ou opérateur.
- Préférer les agrégats ci-dessous aux listes d'adresses, noms, identifiants Stripe ou tokens.
- Le rôle `EDITOR` peut modifier les données. L'interface ne constitue pas un environnement en lecture seule.

## Tableau de bord rapide

```surql
SELECT emailVerified, count() AS users
FROM user
GROUP BY emailVerified
ORDER BY emailVerified;

SELECT status, count() AS registrations
FROM event_registration
GROUP BY status
ORDER BY registrations DESC;

SELECT payment_status,
       count() AS orders,
       math::sum(amount_cents) AS amount_cents
FROM order
GROUP BY payment_status
ORDER BY orders DESC;

SELECT count() AS wallets,
       math::sum(free_balance) AS free_tickets,
       math::sum(paid_balance) AS paid_tickets
FROM ticket_wallet
GROUP ALL;

SELECT status, count() AS campaigns
FROM email_campaign
GROUP BY status
ORDER BY campaigns DESC;
```

Cette vue donne un aperçu sans PII des comptes vérifiés, inscriptions, commandes, tickets et campagnes.

## Croissance mensuelle

```surql
SELECT time::format(createdAt, '%Y-%m') AS month,
       count() AS new_users
FROM user
GROUP BY month
ORDER BY month;

SELECT time::format(registered_at, '%Y-%m') AS month,
       status,
       count() AS registrations
FROM event_registration
GROUP BY month, status
ORDER BY month, status;
```

## Prochains événements

```surql
SELECT title,
       slug,
       event_start_at,
       event_end_at,
       event_location,
       event_capacity,
       lifecycle_status
FROM content
WHERE kind = 'event'
  AND event_start_at >= time::now()
ORDER BY event_start_at ASC
LIMIT 15;
```

## Inscriptions par événement

```surql
SELECT event_slug,
       status,
       count() AS registrations
FROM event_registration
GROUP BY event_slug, status
ORDER BY registrations DESC;
```

Cette requête reste volontairement agrégée et ne retourne aucun utilisateur.

## Portefeuille éditorial

```surql
SELECT kind,
       editorial_status,
       count() AS items,
       math::sum(views) AS total_views
FROM content
GROUP BY kind, editorial_status
ORDER BY items DESC;
```

## Catalogue des offres

```surql
SELECT title,
       offer_kind,
       status,
       price_type,
       price_cents / 100 AS price,
       currency,
       is_new
FROM offer
ORDER BY status, title;
```

## Parcours graphe : offres achetées

```surql
SELECT title,
       <-purchased<-user AS buyer_ids
FROM offer
WHERE array::len(<-purchased<-user) > 0
ORDER BY title;
```

La requête démontre la traversée du graphe sans retourner les emails ou les noms. Les identifiants techniques restent néanmoins des données opérateur à ne pas publier.

## Santé des comptes rendus de réunion

```surql
SELECT provider,
       status,
       recording_available,
       summary_available,
       transcript_available,
       count() AS meetings
FROM meeting_report
GROUP BY provider,
         status,
         recording_available,
         summary_available,
         transcript_available
ORDER BY meetings DESC;
```

## Campagnes email sans destinataires

```surql
SELECT campaign_key,
       subject,
       status,
       expected_count,
       resolved_count,
       accepted_count,
       failed_count,
       skipped_count,
       created_at,
       completed_at
FROM email_campaign
ORDER BY created_at DESC
LIMIT 20;

SELECT status,
       count() AS deliveries,
       math::sum(attempt_count) AS provider_attempts
FROM email_delivery
GROUP BY status
ORDER BY deliveries DESC;
```

`accepted_count` signifie acceptation par le fournisseur, pas livraison en boîte de réception.

## Modération des témoignages

```surql
SELECT status,
       rating,
       count() AS testimonials
FROM testimonial
GROUP BY status, rating
ORDER BY status, rating DESC;
```

## Vérifier le contexte de connexion

```surql
RETURN {
  namespace: session::ns(),
  database: session::db(),
  tables: object::keys((INFO FOR DATABASE).tables),
  functions: object::keys((INFO FOR DATABASE).functions)
};

SELECT ns, db, exp, user FROM $session;
```

Éviter d'afficher directement `INFO FOR DATABASE` ou la vue Authentication avec SurrealDB 3.0.5 : les versions antérieures à 3.2.2 ne garantissent pas la rédaction des passhash dans toutes les sorties `INFO`.
