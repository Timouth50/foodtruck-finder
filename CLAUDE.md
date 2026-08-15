# PROMPT CLAUDE CODE — Plateforme Food Trucks "FoodTruck Finder"

## RÔLE ET MISSION

Tu es un développeur full-stack senior. Tu dois développer une plateforme complète de géolocalisation et de commande auprès de food trucks, composée de :

1. **Une application mobile Android** (déployable sur Google Play Store) — cible : Flutter (pour permettre un portage iOS ultérieur à moindre coût)
2. **Un backend API REST** — Node.js / NestJS + PostgreSQL avec extension PostGIS
3. **Un portail web professionnel** — React (gestion de fiche, planning, abonnement, statistiques)
4. **Un back-office administrateur** — React (modération, paramétrage commission, gestion des abonnements)

Travaille par lots (voir section PLAN DE DÉVELOPPEMENT). À chaque étape, produis du code production-ready, testé, documenté. Pose-moi des questions si une spécification est ambiguë avant d'implémenter.

---

## CONTRAINTE CRITIQUE N°1 — CONTOURNEMENT LÉGAL DE LA COMMISSION GOOGLE PLAY

**Les abonnements professionnels (Pro 15€ HT/mois, Premium 39€ HT/mois) ne doivent JAMAIS être souscrits dans l'application Android.**

- La souscription et la gestion des abonnements se font **exclusivement sur le portail web professionnel** via **Stripe Billing** (abonnements récurrents mensuels).
- L'application Android ne contient **aucun bouton d'achat, aucun lien direct vers la page de paiement, aucune mention de prix des abonnements** (conformité avec les règles Google Play sur les services consommés hors app).
- L'app mobile se contente de refléter le statut d'abonnement de l'utilisateur pro (lecture seule via l'API).
- Gérer les webhooks Stripe : `invoice.paid`, `invoice.payment_failed`, `customer.subscription.deleted`, `customer.subscription.updated` → mise à jour du statut d'abonnement en base avec période de grâce de 7 jours en cas d'échec de paiement avant rétrogradation vers l'offre Gratuite.

## CONTRAINTE CRITIQUE N°2 — COMMISSION SUR COMMANDES PARAMÉTRABLE

Les paiements de commandes clients (réservé aux pros Premium) passent par **Stripe Connect** (comptes Express pour les food trucks, KYC géré par Stripe).

- La plateforme prélève une **commission sur chaque commande payée en ligne**.
- Le taux de commission est **paramétrable depuis le back-office administrateur : de 0,0 % à 5,0 % par pas de 0,1 %**.
- Implémentation : `application_fee_amount` calculé dynamiquement à chaque PaymentIntent, à partir du taux stocké en base (table `platform_settings`, champ `commission_rate` en décimal, valeur par défaut : 0.0).
- Le taux applicable est celui en vigueur **au moment du paiement** (pas rétroactif).
- Historiser chaque changement de taux (table `commission_rate_history` : ancien taux, nouveau taux, admin ayant effectué le changement, timestamp).
- Afficher le taux en vigueur dans le portail pro (transparence contractuelle) et le détail de commission sur chaque commande.

## CONTRAINTE CRITIQUE N°3 — UNICITÉ ET VÉRIFICATION SIRET

- **Une seule fiche par numéro SIRET** : contrainte d'unicité en base (index unique sur `siret`) + contrôle applicatif.
- À l'inscription d'un professionnel, appeler l'**API Sirene de l'INSEE** (gratuite, https://api.insee.fr) pour :
  1. Vérifier l'existence et la validité du SIRET (14 chiffres + établissement actif)
  2. Pré-remplir automatiquement : raison sociale, adresse du siège
  3. **Bloquer l'inscription** si le SIRET existe déjà en base (message : "Une fiche existe déjà pour ce SIRET. Contactez le support si vous pensez qu'il s'agit d'une erreur.")
  4. Bloquer si l'établissement est signalé fermé dans Sirene
- Prévoir un fallback si l'API INSEE est indisponible : inscription en statut "en attente de vérification", re-vérification automatique par job asynchrone (retry toutes les heures, max 24h), notification email au pro à la validation.

---

## UTILISATEURS ET RÔLES

### 1. Client (particulier) — GRATUIT
- Inscription facultative pour la simple consultation ; **obligatoire** pour commander/réserver (email + mot de passe, ou Google Sign-In)
- Recherche de food trucks (voir MODULE RECHERCHE)
- Consultation des fiches
- Commande en ligne et réservation de créneau (uniquement auprès des pros Premium)
- Paiement en ligne via Stripe (uniquement pros Premium)
- Historique de commandes/réservations
- Favoris (mettre un food truck en favori)

### 2. Professionnel (food truck) — inscription gratuite
Champs d'inscription **obligatoires** :
- Nom de l'entreprise (pré-rempli via Sirene, modifiable pour le nom commercial)
- Nom et prénom du dirigeant
- Adresse du siège (pré-remplie via Sirene)
- Numéro SIRET (14 chiffres, validé via API Sirene, unique)
- Numéro de téléphone
- Adresse email (avec vérification par lien de confirmation)
- Type(s) de food proposé(s) — sélection dans une liste normalisée (voir RÉFÉRENTIEL TYPES DE FOOD)

Champs **facultatifs** :
- Site web
- Numéro de TVA intracommunautaire (validation du format FR + 11 caractères)

L'inscription crée automatiquement une **fiche établissement** dont le contenu affiché dépend de la formule d'abonnement.

### 3. Administrateur plateforme
- Modération des fiches (validation, suspension, suppression)
- Paramétrage du taux de commission (0–5 %, pas de 0,1 %)
- Vue globale des abonnements, revenus, statistiques plateforme
- Gestion des signalements
- Gestion du référentiel types de food

---

## FORMULES D'ABONNEMENT PROFESSIONNEL

| Fonctionnalité | Gratuite | Pro (15€ HT/mois) | Premium (39€ HT/mois) |
|---|---|---|---|
| Fiche établissement | ✅ | ✅ | ✅ |
| Emplacements + jours/horaires de présence | ✅ | ✅ | ✅ |
| Mode Vacances | ✅ | ✅ | ✅ |
| Publicité affichée sur la fiche | ✅ (pubs des Premium) | ❌ sans pub | ❌ sans pub |
| Carte / menu (photos, plats, prix) | ❌ | ✅ | ✅ |
| Numéro de téléphone affiché | ❌ | ✅ | ✅ |
| Site web affiché (lien cliquable) | ❌ | ✅ | ✅ |
| Affichage en tête de liste des résultats | ❌ | ❌ | ✅ |
| Diffusion de sa publicité sur les fiches Gratuites | ❌ | ❌ | ✅ |
| Réservation en ligne (créneaux) | ❌ | ❌ | ✅ |
| Commande + paiement en ligne (Stripe Connect) | ❌ | ❌ | ✅ |
| Statistiques d'affichage | Basiques | Détaillées | Détaillées + stats pub |

Règles de gestion :
- Changement de formule à tout moment via le portail web (upgrade immédiat avec proration Stripe ; downgrade effectif à la fin de la période en cours).
- En cas de rétrogradation vers Gratuite : les données carte/menu sont **conservées en base mais masquées** (réactivation instantanée en cas de ré-abonnement).
- TVA française 20 % appliquée sur les abonnements (Stripe Tax ou taux fixe), factures générées automatiquement par Stripe et accessibles depuis le portail.

---

## RÉFÉRENTIEL TYPES DE FOOD

Liste normalisée gérée par l'admin, valeurs initiales :
Burger, Pizza, Tacos/Mexicain, Asiatique, Crêpes/Galettes, Kebab, Poulet, Frites/Friterie, Sandwichs, Cuisine du monde, Africain, Antillais/Créole, Italien (hors pizza), Sushi/Japonais, Thaï, Indien, Oriental/Libanais, Végétarien/Vegan, Poisson/Fruits de mer, Rôtisserie, Desserts/Glaces, Café/Boissons, Autre.

Un pro peut sélectionner **1 à 3 types**. Chaque type a un slug, un libellé et une icône.

---

## MODULE PLANNING & EMPLACEMENTS (cœur du produit)

Chaque pro déclare ses **emplacements récurrents et ponctuels** :

- Un emplacement = commune (nom + code postal, autocomplétion via **Base Adresse Nationale** — API gratuite api-adresse.data.gouv.fr) + adresse précise ou point GPS posé sur carte + libellé libre ("Place du marché", "Parking Intermarché")
- Pour chaque emplacement : jours de présence (récurrence hebdomadaire : ex. tous les mardis) OU dates ponctuelles, avec horaires (heure début / heure fin, possibilité de 2 créneaux par jour ex. midi et soir)
- **Modification possible à tout moment** depuis l'app mobile pro ET le portail web, prise en compte immédiate côté recherche client
- Gestion des exceptions : annuler une date précise d'une récurrence ("absent le mardi 12 mars")
- **Mode Vacances** : bouton on/off avec dates de début/fin facultatives. Quand actif, la fiche n'apparaît plus dans les résultats de recherche (mais reste accessible en accès direct/favoris avec bandeau "En congés jusqu'au JJ/MM"). Réactivation automatique à la date de fin si renseignée.

Stockage géographique : coordonnées en `geography(Point, 4326)` PostGIS pour les requêtes de rayon.

---

## MODULE RECHERCHE (app client)

Page de recherche avec :

1. **Localisation** : au choix
   - Saisie d'une commune (autocomplétion nom + code postal via Base Adresse Nationale)
   - OU géolocalisation GPS de l'appareil (avec consentement explicite)
2. **Filtre rayon** : boutons 0 km / 5 km / 10 km / 20 km / +20 km (défaut : 10 km). "0 km" = uniquement la commune exacte. "+20 km" = rayon de 50 km.
3. **Filtre type de food** : multi-sélection dans le référentiel
4. **Filtre date** : par défaut aujourd'hui, sélecteur de date (aujourd'hui / demain / calendrier). La recherche ne remonte que les pros **présents à la date sélectionnée** selon leur planning (récurrences + dates ponctuelles − exceptions − mode Vacances)

**Ordre des résultats :**
1. Pros **Premium** d'abord (entre Premium : tri par distance croissante)
2. Puis Pro et Gratuits confondus, tri par distance croissante

Affichage résultat (carte + liste) :
- Vue liste : nom, type(s) de food, distance, commune, horaires du jour, badge "Réservation" / "Commande en ligne" pour les Premium
- Vue carte : pins géolocalisés (pin distinctif pour les Premium)
- Clic → fiche détaillée

**Chaque affichage de fiche et chaque apparition dans une liste de résultats doit être tracé** (voir MODULE STATISTIQUES).

---

## FICHE ÉTABLISSEMENT (vue client)

Contenu selon formule (cf. tableau) :
- Toujours : nom, type(s) de food, photo de couverture, emplacements/jours/horaires de la semaine, bouton Favori, bouton Signaler
- Gratuite : + **encart publicitaire** en bas de fiche (rotation des pubs des Premium ciblées par proximité géographique ; si aucune pub Premium disponible dans la zone, encart masqué)
- Pro : + carte/menu, téléphone (cliquable tel:), site web (lien)
- Premium : idem Pro + boutons "Réserver" et "Commander"

---

## MODULE COMMANDE & RÉSERVATION (Premium uniquement)

### Réservation
- Le pro définit des créneaux de retrait (ex. toutes les 15 min entre 11h30 et 13h30, capacité max par créneau)
- Le client réserve un créneau (avec ou sans commande associée)
- Confirmation par notification push + email, rappel 1h avant
- Le pro voit ses réservations du jour dans l'app pro, peut les honorer/annuler

### Commande en ligne
- Le client compose son panier à partir de la carte du pro
- Choix du créneau de retrait
- **Paiement Stripe** (CB, Apple Pay/Google Pay) via PaymentIntent avec `application_fee_amount` = montant × taux de commission en vigueur, transfert automatique vers le compte Connect du pro
- Statuts de commande : Nouvelle → Acceptée → En préparation → Prête → Retirée / Annulée (remboursement automatique si annulation par le pro)
- Le pro reçoit une notification push + son à chaque nouvelle commande, écran "commandes en cours" temps réel (WebSocket ou polling 15s)
- Le pro peut activer/désactiver la prise de commande en un tap ("rush : commandes fermées")

---

## MODULE PUBLICITAIRE INTERNE

- Un pro **Premium** peut créer **une publicité** (visuel format bannière 16:5 + titre + lien vers sa fiche)
- Diffusion : en bas des fiches des pros **Gratuits**, ciblage par proximité (pub affichée sur les fiches Gratuites situées dans un rayon de 30 km des emplacements du Premium)
- Rotation équitable si plusieurs Premium éligibles sur une même fiche (round-robin pondéré par impressions déjà servies)
- Validation admin obligatoire avant diffusion (modération)
- Comptage impressions + clics, restitué dans les stats du Premium

---

## MODULE STATISTIQUES

### Pour les pros (justification de l'abonnement)
Tableau de bord (portail web + app pro) avec périodes 7j / 30j / 90j :
- Nombre d'**apparitions en résultats de recherche** (impressions liste)
- Nombre de **vues de fiche**
- Nombre de clics téléphone / site web (Pro et Premium)
- Nombre de mises en favori
- Premium : réservations, commandes, CA encaissé, panier moyen, impressions et clics de sa publicité
- **Teaser pour les Gratuits** : afficher les compteurs bruts (vues, apparitions) avec un message "Passez à l'offre Pro pour voir le détail et convertir ces vues en clients" → levier de conversion

### Pour l'admin
- Utilisateurs actifs, fiches par formule, MRR abonnements, volume de commandes, commissions encaissées, taux de conversion Gratuit→Pro→Premium

Implémentation : table d'événements `analytics_events` (event_type, entity_id, user_id nullable, geo, timestamp), agrégations journalières par job cron dans des tables de rollup pour les dashboards.

---

## MODÈLE DE DONNÉES (PostgreSQL + PostGIS)

Tables principales (à affiner) :

- `users` (id, email, password_hash, role: client|pro|admin, email_verified, created_at)
- `pro_profiles` (id, user_id, siret UNIQUE, company_name, commercial_name, director_first_name, director_last_name, head_office_address, phone, website, vat_number, food_types[], sirene_verified_at, status: pending|active|suspended)
- `subscriptions` (id, pro_id, plan: free|pro|premium, stripe_customer_id, stripe_subscription_id, status, current_period_end, grace_period_end)
- `locations` (id, pro_id, label, address, city_name, postal_code, coordinates geography(Point,4326))
- `schedules` (id, location_id, type: recurring|oneoff, weekday, date, start_time, end_time)
- `schedule_exceptions` (id, schedule_id, date, reason)
- `vacation_modes` (pro_id, active, start_date, end_date)
- `menus` / `menu_items` (pro_id, name, description, price_cents, photo_url, available)
- `orders` (id, client_id, pro_id, items jsonb, total_cents, commission_rate_applied, commission_cents, stripe_payment_intent_id, pickup_slot, status)
- `reservations` (id, client_id, pro_id, slot_datetime, party_size, order_id nullable, status)
- `booking_slots` (pro_id, weekday/date, start, end, interval_minutes, capacity)
- `ads` (id, pro_id, image_url, title, status: pending|approved|rejected|paused, impressions, clicks)
- `favorites` (client_id, pro_id)
- `platform_settings` (key, value) — dont `commission_rate`
- `commission_rate_history` (id, old_rate, new_rate, changed_by_admin_id, changed_at)
- `analytics_events` + tables de rollup journalières
- `reports` (signalements)

---

## EXIGENCES NON FONCTIONNELLES

- **RGPD** : consentement géolocalisation explicite, bannière cookies portail web, droit à l'effacement (anonymisation des commandes), registre des traitements documenté, données hébergées en UE (préférence Scaleway/OVH ou AWS eu-west-3)
- **Sécurité** : auth JWT + refresh tokens, rate limiting, validation stricte des entrées, secrets en variables d'environnement, HTTPS partout, webhooks Stripe signés
- **Performances** : recherche géographique < 500 ms (index GIST PostGIS), app fluide sur Android 8+
- **Publication Play Store** : conformité politiques Google (dont l'absence totale d'achat d'abonnement in-app), fiche store, privacy policy hébergée, target API level à jour
- **Tests** : unitaires sur la logique métier critique (calcul commission, tri des résultats, disponibilité planning), tests d'intégration API, tests des webhooks Stripe en mode test
- **CI/CD** : GitHub Actions (lint, tests, build), environnements staging + production
- Emails transactionnels : Brevo ou Resend (vérification email, confirmations commande/réservation, alertes échec paiement abonnement)
- Notifications push : Firebase Cloud Messaging

---

## PLAN DE DÉVELOPPEMENT PAR LOTS

### Lot 1 — Fondations & MVP
1. Setup monorepo (backend NestJS, app Flutter, portail React, back-office React), CI/CD, environnements
2. Auth + rôles, inscription pro avec vérification API Sirene + unicité SIRET + fallback indisponibilité
3. Fiches pro, référentiel types de food, planning/emplacements (récurrences, exceptions, mode Vacances), autocomplétion BAN
4. Recherche client (commune/GPS, rayon, type, date) avec tri Premium en tête, vue liste + carte
5. Abonnements Stripe Billing sur portail web (Gratuite/Pro/Premium), webhooks, période de grâce, gating des fonctionnalités par formule
6. Statistiques basiques (impressions recherche, vues fiche) + teaser conversion
7. Publication Play Store (version consultation + fiches + planning)

### Lot 2 — Monétisation avancée
8. Stripe Connect (onboarding Express des pros Premium)
9. Cartes/menus, commande en ligne, paiement avec commission paramétrable (back-office admin : réglage 0–5 % pas 0,1 % + historisation), workflow de commande temps réel
10. Réservation de créneaux + notifications push
11. Module publicitaire interne (création, modération admin, diffusion ciblée, rotation, stats)
12. Statistiques avancées + dashboard admin complet (MRR, commissions, conversion)

**Commence par le Lot 1, étape 1. Avant d'écrire du code, propose-moi l'arborescence du monorepo et le schéma SQL complet pour validation.**
