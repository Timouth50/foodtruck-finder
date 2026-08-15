-- ============================================================================
-- PLATEFORME FOOD TRUCKS — SCHÉMA POSTGRESQL 15+ / POSTGIS 3+
-- Fichier : schema-foodtruck.sql
-- Convention : snake_case, montants en centimes (integer), timestamps UTC
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS pg_trgm;          -- recherche texte (autocomplétion)
CREATE EXTENSION IF NOT EXISTS citext;           -- emails insensibles à la casse

-- ============================================================================
-- 1. TYPES ÉNUMÉRÉS
-- ============================================================================

CREATE TYPE user_role            AS ENUM ('client', 'pro', 'admin');
CREATE TYPE pro_status           AS ENUM ('pending_verification', 'active', 'suspended', 'closed');
CREATE TYPE subscription_plan    AS ENUM ('free', 'pro', 'premium');
CREATE TYPE subscription_status  AS ENUM ('active', 'past_due', 'grace_period', 'canceled', 'incomplete');
CREATE TYPE schedule_type        AS ENUM ('recurring', 'oneoff');
CREATE TYPE order_status         AS ENUM ('new', 'accepted', 'preparing', 'ready', 'picked_up', 'canceled_by_pro', 'canceled_by_client', 'refunded');
CREATE TYPE reservation_status   AS ENUM ('confirmed', 'honored', 'canceled_by_pro', 'canceled_by_client', 'no_show');
CREATE TYPE ad_status            AS ENUM ('pending_review', 'approved', 'rejected', 'paused', 'archived');
CREATE TYPE report_status        AS ENUM ('open', 'reviewing', 'resolved', 'dismissed');
CREATE TYPE analytics_event_type AS ENUM (
    'search_impression',      -- fiche apparue dans une liste de résultats
    'profile_view',           -- ouverture de la fiche
    'phone_click',
    'website_click',
    'favorite_added',
    'ad_impression',
    'ad_click',
    'order_placed',
    'reservation_placed'
);

-- ============================================================================
-- 2. UTILISATEURS & AUTHENTIFICATION
-- ============================================================================

CREATE TABLE users (
    id                  uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    email               citext UNIQUE NOT NULL,
    password_hash       text,                        -- NULL si connexion Google
    google_sub          text UNIQUE,                 -- identifiant Google Sign-In
    role                user_role NOT NULL DEFAULT 'client',
    email_verified_at   timestamptz,
    first_name          text,
    last_name           text,
    phone               text,
    fcm_tokens          text[] NOT NULL DEFAULT '{}',  -- tokens push Firebase
    last_login_at       timestamptz,
    disabled_at         timestamptz,                 -- soft-disable (RGPD / modération)
    anonymized_at       timestamptz,                 -- RGPD : droit à l'effacement
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_auth_method CHECK (password_hash IS NOT NULL OR google_sub IS NOT NULL)
);


CREATE TABLE refresh_tokens (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id         uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash      text NOT NULL,
    expires_at      timestamptz NOT NULL,
    revoked_at      timestamptz,
    created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_refresh_tokens_user ON refresh_tokens(user_id);

CREATE TABLE email_verification_tokens (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id         uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash      text NOT NULL,
    expires_at      timestamptz NOT NULL,
    used_at         timestamptz,
    created_at      timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 3. RÉFÉRENTIEL TYPES DE FOOD
-- ============================================================================

CREATE TABLE food_types (
    id              serial PRIMARY KEY,
    slug            text UNIQUE NOT NULL,            -- ex. 'burger'
    label           text NOT NULL,                   -- ex. 'Burger'
    icon            text,                            -- nom d'icône ou URL
    display_order   int NOT NULL DEFAULT 0,
    active          boolean NOT NULL DEFAULT true
);

INSERT INTO food_types (slug, label, display_order) VALUES
    ('burger',            'Burger',                 1),
    ('pizza',             'Pizza',                  2),
    ('tacos-mexicain',    'Tacos / Mexicain',       3),
    ('asiatique',         'Asiatique',              4),
    ('crepes-galettes',   'Crêpes / Galettes',      5),
    ('kebab',             'Kebab',                  6),
    ('poulet',            'Poulet',                 7),
    ('frites-friterie',   'Frites / Friterie',      8),
    ('sandwichs',         'Sandwichs',              9),
    ('cuisine-du-monde',  'Cuisine du monde',      10),
    ('africain',          'Africain',              11),
    ('antillais-creole',  'Antillais / Créole',    12),
    ('italien',           'Italien (hors pizza)',  13),
    ('sushi-japonais',    'Sushi / Japonais',      14),
    ('thai',              'Thaï',                  15),
    ('indien',            'Indien',                16),
    ('oriental-libanais', 'Oriental / Libanais',   17),
    ('vegetarien-vegan',  'Végétarien / Vegan',    18),
    ('poisson-fruits-mer','Poisson / Fruits de mer',19),
    ('rotisserie',        'Rôtisserie',            20),
    ('desserts-glaces',   'Desserts / Glaces',     21),
    ('cafe-boissons',     'Café / Boissons',       22),
    ('autre',             'Autre',                 99);

-- ============================================================================
-- 4. PROFILS PROFESSIONNELS
-- ============================================================================

CREATE TABLE pro_profiles (
    id                      uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id                 uuid UNIQUE NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    -- CONTRAINTE CRITIQUE N°3 : une seule fiche par SIRET
    siret                   char(14) UNIQUE NOT NULL,
    company_name            text NOT NULL,           -- raison sociale (Sirene)
    commercial_name         text,                    -- nom commercial affiché (défaut = company_name)
    director_first_name     text NOT NULL,
    director_last_name      text NOT NULL,
    head_office_address     text NOT NULL,
    phone                   text NOT NULL,
    website                 text,
    vat_number              text,                    -- format FR + 11 caractères, validé côté applicatif
    status                  pro_status NOT NULL DEFAULT 'pending_verification',
    -- Vérification API Sirene
    sirene_verified_at      timestamptz,
    sirene_check_attempts   int NOT NULL DEFAULT 0,  -- fallback : retry max 24 fois (1/h)
    sirene_last_error       text,
    sirene_raw_payload      jsonb,                   -- réponse brute Sirene (audit)
    -- Contenu fiche
    cover_photo_url         text,
    description             text,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_siret_digits CHECK (siret ~ '^[0-9]{14}$'),
    CONSTRAINT chk_vat_format   CHECK (vat_number IS NULL OR vat_number ~ '^FR[0-9A-Z]{11}$')
);
CREATE INDEX idx_pro_profiles_status ON pro_profiles(status);

-- Types de food du pro : 1 à 3 (contrôle applicatif + trigger)
CREATE TABLE pro_food_types (
    pro_id          uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    food_type_id    int  NOT NULL REFERENCES food_types(id),
    PRIMARY KEY (pro_id, food_type_id)
);

CREATE OR REPLACE FUNCTION check_max_food_types() RETURNS trigger AS $$
BEGIN
    IF (SELECT count(*) FROM pro_food_types WHERE pro_id = NEW.pro_id) >= 3 THEN
        RAISE EXCEPTION 'Un professionnel ne peut pas avoir plus de 3 types de food';
    END IF;
    RETURN NEW;
END; $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_max_food_types BEFORE INSERT ON pro_food_types
    FOR EACH ROW EXECUTE FUNCTION check_max_food_types();

-- ============================================================================
-- 5. ABONNEMENTS (CONTRAINTE CRITIQUE N°1 : Stripe Billing, portail web only)
-- ============================================================================

CREATE TABLE subscriptions (
    id                      uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    pro_id                  uuid UNIQUE NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    plan                    subscription_plan NOT NULL DEFAULT 'free',
    status                  subscription_status NOT NULL DEFAULT 'active',
    stripe_customer_id      text UNIQUE,
    stripe_subscription_id  text UNIQUE,
    current_period_start    timestamptz,
    current_period_end      timestamptz,
    grace_period_end        timestamptz,             -- +7 jours après échec de paiement
    downgrade_to            subscription_plan,       -- downgrade programmé fin de période
    canceled_at             timestamptz,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_subscriptions_plan ON subscriptions(plan);
CREATE INDEX idx_subscriptions_grace ON subscriptions(grace_period_end)
    WHERE grace_period_end IS NOT NULL;

-- Journal des événements webhook Stripe (idempotence + audit)
CREATE TABLE stripe_webhook_events (
    id                  text PRIMARY KEY,            -- event.id Stripe (idempotence)
    type                text NOT NULL,
    payload             jsonb NOT NULL,
    processed_at        timestamptz,
    error               text,
    received_at         timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 6. PARAMÈTRES PLATEFORME & COMMISSION (CONTRAINTE CRITIQUE N°2)
-- ============================================================================

CREATE TABLE platform_settings (
    key             text PRIMARY KEY,
    value           jsonb NOT NULL,
    updated_at      timestamptz NOT NULL DEFAULT now(),
    updated_by      uuid REFERENCES users(id)
);

-- Taux de commission : 0.0 à 5.0 %, pas de 0.1 (validé par trigger)
INSERT INTO platform_settings (key, value) VALUES ('commission_rate', '0.0');

CREATE OR REPLACE FUNCTION check_commission_rate() RETURNS trigger AS $$
DECLARE r numeric;
BEGIN
    IF NEW.key = 'commission_rate' THEN
        r := (NEW.value #>> '{}')::numeric;
        IF r < 0.0 OR r > 5.0 OR (r * 10) % 1 <> 0 THEN
            RAISE EXCEPTION 'commission_rate doit être entre 0.0 et 5.0 avec un pas de 0.1 (reçu : %)', r;
        END IF;
    END IF;
    RETURN NEW;
END; $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_commission_rate BEFORE INSERT OR UPDATE ON platform_settings
    FOR EACH ROW EXECUTE FUNCTION check_commission_rate();

-- Historisation des changements de taux
CREATE TABLE commission_rate_history (
    id              bigserial PRIMARY KEY,
    old_rate        numeric(3,1) NOT NULL,
    new_rate        numeric(3,1) NOT NULL,
    changed_by      uuid NOT NULL REFERENCES users(id),
    changed_at      timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION log_commission_rate_change() RETURNS trigger AS $$
BEGIN
    IF NEW.key = 'commission_rate' AND (OLD.value #>> '{}') <> (NEW.value #>> '{}') THEN
        INSERT INTO commission_rate_history (old_rate, new_rate, changed_by)
        VALUES ((OLD.value #>> '{}')::numeric, (NEW.value #>> '{}')::numeric,
                COALESCE(NEW.updated_by, '00000000-0000-0000-0000-000000000000'));
    END IF;
    RETURN NEW;
END; $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_log_commission_change AFTER UPDATE ON platform_settings
    FOR EACH ROW EXECUTE FUNCTION log_commission_rate_change();

-- ============================================================================
-- 7. STRIPE CONNECT (comptes des pros Premium)
-- ============================================================================

CREATE TABLE stripe_connect_accounts (
    pro_id                  uuid PRIMARY KEY REFERENCES pro_profiles(id) ON DELETE CASCADE,
    stripe_account_id       text UNIQUE NOT NULL,    -- acct_xxx
    onboarding_completed    boolean NOT NULL DEFAULT false,
    charges_enabled         boolean NOT NULL DEFAULT false,
    payouts_enabled         boolean NOT NULL DEFAULT false,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 8. EMPLACEMENTS & PLANNING
-- ============================================================================

CREATE TABLE locations (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    pro_id          uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    label           text,                            -- "Place du marché"
    address         text,
    city_name       text NOT NULL,
    postal_code     char(5) NOT NULL,
    insee_code      char(5),                         -- code commune INSEE (via BAN)
    coordinates     geography(Point, 4326) NOT NULL,
    active          boolean NOT NULL DEFAULT true,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_postal_code CHECK (postal_code ~ '^[0-9]{5}$')
);
-- INDEX CLEF DU PRODUIT : recherche par rayon
CREATE INDEX idx_locations_geo ON locations USING GIST (coordinates);
CREATE INDEX idx_locations_pro ON locations(pro_id);
CREATE INDEX idx_locations_city_trgm ON locations USING GIN (city_name gin_trgm_ops);
CREATE INDEX idx_locations_postal ON locations(postal_code);

CREATE TABLE schedules (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    location_id     uuid NOT NULL REFERENCES locations(id) ON DELETE CASCADE,
    type            schedule_type NOT NULL,
    weekday         smallint,                        -- 1=lundi … 7=dimanche (récurrent)
    oneoff_date     date,                            -- date ponctuelle
    start_time      time NOT NULL,
    end_time        time NOT NULL,
    valid_from      date,                            -- optionnel : bornes de validité d'une récurrence
    valid_until     date,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_schedule_kind CHECK (
        (type = 'recurring' AND weekday BETWEEN 1 AND 7 AND oneoff_date IS NULL) OR
        (type = 'oneoff'    AND oneoff_date IS NOT NULL AND weekday IS NULL)
    ),
    CONSTRAINT chk_times CHECK (end_time > start_time)
);
CREATE INDEX idx_schedules_location ON schedules(location_id);
CREATE INDEX idx_schedules_weekday ON schedules(weekday) WHERE type = 'recurring';
CREATE INDEX idx_schedules_oneoff ON schedules(oneoff_date) WHERE type = 'oneoff';

-- Exceptions : "absent le mardi 12 mars" sur une récurrence
CREATE TABLE schedule_exceptions (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    schedule_id     uuid NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
    exception_date  date NOT NULL,
    reason          text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (schedule_id, exception_date)
);

-- Mode Vacances
CREATE TABLE vacation_modes (
    pro_id          uuid PRIMARY KEY REFERENCES pro_profiles(id) ON DELETE CASCADE,
    active          boolean NOT NULL DEFAULT false,
    start_date      date,
    end_date        date,                            -- réactivation auto à cette date (job cron)
    updated_at      timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 9. CARTE / MENU (Pro et Premium — données conservées si downgrade)
-- ============================================================================

CREATE TABLE menu_categories (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    pro_id          uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    name            text NOT NULL,                   -- "Burgers", "Boissons", "Desserts"
    display_order   int NOT NULL DEFAULT 0
);

CREATE TABLE menu_items (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    pro_id          uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    category_id     uuid REFERENCES menu_categories(id) ON DELETE SET NULL,
    name            text NOT NULL,
    description     text,
    price_cents     int NOT NULL CHECK (price_cents >= 0),
    photo_url       text,
    available       boolean NOT NULL DEFAULT true,   -- rupture ponctuelle
    display_order   int NOT NULL DEFAULT 0,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_menu_items_pro ON menu_items(pro_id);

-- ============================================================================
-- 10. RÉSERVATIONS (Premium uniquement)
-- ============================================================================

-- Modèles de créneaux définis par le pro
CREATE TABLE booking_slot_templates (
    id                  uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    pro_id              uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    location_id         uuid REFERENCES locations(id) ON DELETE CASCADE,
    weekday             smallint CHECK (weekday BETWEEN 1 AND 7),  -- NULL = tous les jours travaillés
    start_time          time NOT NULL,
    end_time            time NOT NULL,
    interval_minutes    smallint NOT NULL DEFAULT 15 CHECK (interval_minutes IN (5,10,15,20,30,60)),
    capacity_per_slot   smallint NOT NULL DEFAULT 5 CHECK (capacity_per_slot > 0),
    active              boolean NOT NULL DEFAULT true,
    CONSTRAINT chk_slot_times CHECK (end_time > start_time)
);

CREATE TABLE reservations (
    id                  uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    client_id           uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    pro_id              uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE RESTRICT,
    location_id         uuid REFERENCES locations(id) ON DELETE SET NULL,
    slot_datetime       timestamptz NOT NULL,
    party_size          smallint NOT NULL DEFAULT 1 CHECK (party_size BETWEEN 1 AND 20),
    order_id            uuid,                        -- FK ajoutée après création de orders
    status              reservation_status NOT NULL DEFAULT 'confirmed',
    reminder_sent_at    timestamptz,                 -- rappel 1h avant
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_reservations_pro_slot ON reservations(pro_id, slot_datetime);
CREATE INDEX idx_reservations_client ON reservations(client_id);

-- ============================================================================
-- 11. COMMANDES & PAIEMENTS (Premium uniquement, Stripe Connect)
-- ============================================================================

CREATE TABLE orders (
    id                          uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    order_number                text UNIQUE NOT NULL,  -- lisible : "FT-2026-000123"
    client_id                   uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    pro_id                      uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE RESTRICT,
    location_id                 uuid REFERENCES locations(id) ON DELETE SET NULL,
    -- Snapshot du panier (immuable même si le menu change ensuite)
    items                       jsonb NOT NULL,        -- [{item_id, name, unit_price_cents, qty}]
    subtotal_cents              int NOT NULL CHECK (subtotal_cents > 0),
    total_cents                 int NOT NULL CHECK (total_cents > 0),
    -- CONTRAINTE CRITIQUE N°2 : commission figée au moment du paiement
    commission_rate_applied     numeric(3,1) NOT NULL, -- taux en vigueur (ex. 2.5)
    commission_cents            int NOT NULL DEFAULT 0,-- application_fee_amount Stripe
    stripe_payment_intent_id    text UNIQUE,
    stripe_transfer_destination text,                  -- acct_xxx du pro
    pickup_slot                 timestamptz NOT NULL,
    status                      order_status NOT NULL DEFAULT 'new',
    canceled_reason             text,
    refunded_at                 timestamptz,
    stripe_refund_id            text,
    created_at                  timestamptz NOT NULL DEFAULT now(),
    updated_at                  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_orders_pro_status ON orders(pro_id, status);
CREATE INDEX idx_orders_pro_created ON orders(pro_id, created_at DESC);
CREATE INDEX idx_orders_client ON orders(client_id, created_at DESC);

ALTER TABLE reservations
    ADD CONSTRAINT fk_reservations_order FOREIGN KEY (order_id)
    REFERENCES orders(id) ON DELETE SET NULL;

-- Le pro peut fermer la prise de commande en un tap ("rush")
CREATE TABLE ordering_status (
    pro_id          uuid PRIMARY KEY REFERENCES pro_profiles(id) ON DELETE CASCADE,
    accepting       boolean NOT NULL DEFAULT true,
    updated_at      timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 12. FAVORIS
-- ============================================================================

CREATE TABLE favorites (
    client_id       uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    pro_id          uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    created_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (client_id, pro_id)
);
CREATE INDEX idx_favorites_pro ON favorites(pro_id);

-- ============================================================================
-- 13. MODULE PUBLICITAIRE INTERNE (Premium → fiches Gratuites)
-- ============================================================================

CREATE TABLE ads (
    id                  uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    pro_id              uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    image_url           text NOT NULL,               -- bannière 16:5
    title               text NOT NULL,
    status              ad_status NOT NULL DEFAULT 'pending_review',
    rejection_reason    text,
    reviewed_by         uuid REFERENCES users(id),
    reviewed_at         timestamptz,
    impressions_served  bigint NOT NULL DEFAULT 0,   -- compteur pour round-robin pondéré
    clicks              bigint NOT NULL DEFAULT 0,
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    -- une seule pub active par Premium
    CONSTRAINT one_active_ad_per_pro EXCLUDE (pro_id WITH =) WHERE (status = 'approved')
);

-- ============================================================================
-- 14. SIGNALEMENTS & MODÉRATION
-- ============================================================================

CREATE TABLE reports (
    id              uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
    reporter_id     uuid REFERENCES users(id) ON DELETE SET NULL,
    pro_id          uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    reason          text NOT NULL,
    details         text,
    status          report_status NOT NULL DEFAULT 'open',
    handled_by      uuid REFERENCES users(id),
    handled_at      timestamptz,
    created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_reports_status ON reports(status) WHERE status IN ('open','reviewing');

-- ============================================================================
-- 15. ANALYTICS (événements bruts + rollups journaliers)
-- ============================================================================

-- Table à fort volume : partitionnement mensuel par range sur occurred_at
CREATE TABLE analytics_events (
    id              bigserial,
    event_type      analytics_event_type NOT NULL,
    pro_id          uuid,                            -- fiche concernée
    ad_id           uuid,                            -- pour ad_impression / ad_click
    user_id         uuid,                            -- NULL si visiteur anonyme
    session_id      text,                            -- déduplication côté applicatif
    geo             geography(Point, 4326),          -- position de la recherche (si consentie)
    metadata        jsonb,                           -- filtres de recherche, rang dans la liste…
    occurred_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);

-- Exemple de partitions (à automatiser par job mensuel ou pg_partman)
CREATE TABLE analytics_events_2026_08 PARTITION OF analytics_events
    FOR VALUES FROM ('2026-08-01') TO ('2026-09-01');
CREATE TABLE analytics_events_2026_09 PARTITION OF analytics_events
    FOR VALUES FROM ('2026-09-01') TO ('2026-10-01');

CREATE INDEX idx_analytics_pro_time ON analytics_events (pro_id, event_type, occurred_at);

-- Rollup journalier par pro (alimenté par job cron nocturne)
CREATE TABLE analytics_daily_pro (
    pro_id              uuid NOT NULL REFERENCES pro_profiles(id) ON DELETE CASCADE,
    day                 date NOT NULL,
    search_impressions  int NOT NULL DEFAULT 0,
    profile_views       int NOT NULL DEFAULT 0,
    phone_clicks        int NOT NULL DEFAULT 0,
    website_clicks      int NOT NULL DEFAULT 0,
    favorites_added     int NOT NULL DEFAULT 0,
    orders_count        int NOT NULL DEFAULT 0,
    orders_revenue_cents bigint NOT NULL DEFAULT 0,
    reservations_count  int NOT NULL DEFAULT 0,
    ad_impressions      int NOT NULL DEFAULT 0,
    ad_clicks           int NOT NULL DEFAULT 0,
    PRIMARY KEY (pro_id, day)
);

-- Rollup plateforme (dashboard admin)
CREATE TABLE analytics_daily_platform (
    day                     date PRIMARY KEY,
    active_clients          int NOT NULL DEFAULT 0,
    total_searches          int NOT NULL DEFAULT 0,
    total_orders            int NOT NULL DEFAULT 0,
    total_order_cents       bigint NOT NULL DEFAULT 0,
    total_commission_cents  bigint NOT NULL DEFAULT 0,
    pros_free               int NOT NULL DEFAULT 0,
    pros_pro                int NOT NULL DEFAULT 0,
    pros_premium            int NOT NULL DEFAULT 0,
    mrr_cents               bigint NOT NULL DEFAULT 0
);

-- ============================================================================
-- 16. VUE MÉTIER : RECHERCHE DE FOOD TRUCKS DISPONIBLES
-- Requête de référence pour l'API /search — à implémenter côté backend
-- Paramètres : :lat, :lng, :radius_m, :search_date, :weekday, :food_type_ids
-- ============================================================================

-- Exemple de requête (documentation, pas un objet du schéma) :
--
-- SELECT DISTINCT ON (pp.id)
--     pp.id, pp.commercial_name, s2.plan,
--     l.city_name, l.postal_code,
--     ST_Distance(l.coordinates, ST_MakePoint(:lng, :lat)::geography) AS distance_m,
--     sch.start_time, sch.end_time
-- FROM pro_profiles pp
-- JOIN subscriptions s2      ON s2.pro_id = pp.id
-- JOIN locations l           ON l.pro_id = pp.id AND l.active
-- JOIN schedules sch         ON sch.location_id = l.id
-- LEFT JOIN vacation_modes v ON v.pro_id = pp.id
-- WHERE pp.status = 'active'
--   AND COALESCE(v.active, false) = false
--   AND ST_DWithin(l.coordinates, ST_MakePoint(:lng, :lat)::geography, :radius_m)
--   AND (
--         (sch.type = 'recurring' AND sch.weekday = :weekday
--           AND (sch.valid_from  IS NULL OR sch.valid_from  <= :search_date)
--           AND (sch.valid_until IS NULL OR sch.valid_until >= :search_date)
--           AND NOT EXISTS (SELECT 1 FROM schedule_exceptions e
--                           WHERE e.schedule_id = sch.id AND e.exception_date = :search_date))
--      OR (sch.type = 'oneoff' AND sch.oneoff_date = :search_date)
--   )
--   AND (:food_type_ids IS NULL OR EXISTS (
--         SELECT 1 FROM pro_food_types pft
--         WHERE pft.pro_id = pp.id AND pft.food_type_id = ANY(:food_type_ids)))
-- ORDER BY pp.id, distance_m
-- ;
-- Tri final côté requête englobante :
--   ORDER BY (plan = 'premium') DESC, distance_m ASC

-- ============================================================================
-- 17. TRIGGER GÉNÉRIQUE updated_at
-- ============================================================================

CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END; $$ LANGUAGE plpgsql;

DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'users','pro_profiles','subscriptions','locations','schedules',
        'menu_items','reservations','orders','ads','stripe_connect_accounts'
    ] LOOP
        EXECUTE format(
            'CREATE TRIGGER trg_%I_updated_at BEFORE UPDATE ON %I
             FOR EACH ROW EXECUTE FUNCTION set_updated_at()', t, t);
    END LOOP;
END $$;

-- ============================================================================
-- FIN DU SCHÉMA
-- Notes d'implémentation :
-- 1. Les extensions (postgis, citext, pg_trgm) sont déclarées en tête de fichier.
-- 2. Générer order_number via séquence dédiée + préfixe année (côté applicatif
--    ou trigger BEFORE INSERT).
-- 3. Partitions analytics_events : automatiser avec pg_partman ou job mensuel.
-- 4. RGPD : l'anonymisation remplace email/nom par des valeurs hashées dans
--    users (anonymized_at) ; les orders sont conservées (obligation comptable)
--    mais détachées de toute donnée personnelle identifiante.
-- 5. Migrations : découper ce schéma en migrations TypeORM/Prisma numérotées,
--    ne pas exécuter ce fichier tel quel en production.
-- ============================================================================
