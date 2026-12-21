-- =============================================================
-- 00_staging_setup.sql  (Phase 3: Staging)
--
-- Shared building blocks for the staging layer:
--   1. the unaccent extension (removes accents: 'são paulo' -> 'sao paulo')
--   2. staging.clean_city(): one function that every table uses to clean
--      city names, so the rule lives in exactly one place
--
-- WHAT STAGING IS FOR
--   raw      = the files exactly as received (all TEXT)
--   staging  = the same data, made trustworthy:
--                * correct types (TEXT -> TIMESTAMP, NUMERIC, INT)
--                * consistent names (purchased_at, not order_purchase_timestamp)
--                * cleaned text, fixed known errors, deduplicated where needed
--                * constraints (PRIMARY KEY, NOT NULL, CHECK) that make the
--                  build FAIL LOUDLY if bad data ever slips through
--   staging does NOT reshape data for analysis. That's Phase 4 (star schema).
--
-- TABLES OR VIEWS?
--   A view stores only the query; it re-runs every time you read it.
--   A table stores the result.
--   dbt builds staging as views by default. We use tables here because:
--     * geolocation is aggregated from 1M rows, so we don't want to redo it on every read
--     * tables can carry PRIMARY KEY / CHECK constraints, and views can't
-- =============================================================

-- Extensions are installed per database. unaccent ships with Postgres
-- (in the "contrib" package that the official Docker image includes).
CREATE EXTENSION IF NOT EXISTS unaccent;

-- -------------------------------------------------------------
-- staging.clean_city(text) -> text
--
-- Phase 2 found city names like:
--   'são paulo'                                -> accents
--   'sao paulo / sao paulo', 'auriflama/sp'    -> state glued on with / or \
--   'novo hamburgo, rio grande do sul, brasil' -> comma-separated extras
--   'arraial d'ajuda (porto seguro)'           -> parenthetical district
--   'lages - sc', 'andira-pr'                  -> state glued on with a hyphen
--   'santa barbara d´oeste'                    -> odd apostrophe characters
--   'florian&oacute;polis'                     -> leftover HTML entities
--
-- Each step is one line, so the rule is easy to read and test:
--   SELECT staging.clean_city('Sao Paulo / SP');   -- 'sao paulo'
--
-- Why PL/pgSQL rather than one long SQL expression? Readability.
-- Six nested regexp_replace() calls are very hard to review.
--
-- IMMUTABLE = same input always gives the same output. That lets Postgres
-- use it in indexes and optimise better. unaccent() itself is only STABLE
-- (its dictionary could change), so we call the 2-argument form with an
-- explicit dictionary, which is the standard way to wrap it as IMMUTABLE.
-- -------------------------------------------------------------
CREATE OR REPLACE FUNCTION staging.clean_city(p_city TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
AS $$
DECLARE
    c TEXT := p_city;
BEGIN
    IF c IS NULL THEN
        RETURN NULL;
    END IF;

    -- 1. Repair encoding leftovers and odd apostrophes
    c := replace(c, '&oacute;', 'o');
    c := replace(c, '%26apos%3b', '''');
    c := translate(c, '´`', '''''');

    -- 2. Lowercase and strip accents
    c := lower(public.unaccent('public.unaccent'::regdictionary, c));

    -- 3. Drop extras that follow the real city name
    c := regexp_replace(c, '\s*\(.*$', '');        -- 'arraial d''ajuda (porto seguro)'
    c := regexp_replace(c, '\s*[/\\,].*$', '');     -- 'auriflama/sp', 'x, rio grande do sul'
    c := regexp_replace(c, '\s+-\s+.*$', '');       -- 'lages - sc'
    c := regexp_replace(c,                          -- 'andira-pr' (but keep 'ceara-mirim')
           '-(ac|al|ap|am|ba|ce|df|es|go|ma|mt|ms|mg|pa|pb|pr|pe|pi|rj|rn|rs|ro|rr|sc|sp|se|to)$', '');

    -- 4. Tidy whitespace and leading junk ('...arraial do cabo', '* cidade')
    c := regexp_replace(c, '^[^a-z0-9]+', '');
    c := btrim(regexp_replace(c, '\s+', ' ', 'g'));

    RETURN NULLIF(c, '');
END;
$$;

-- Unit tests for the function: every row should say PASS.
SELECT input, staging.clean_city(input) AS output, expected,
       CASE WHEN staging.clean_city(input) IS NOT DISTINCT FROM expected
            THEN 'PASS' ELSE 'FAIL' END AS test
FROM (VALUES
    ('são paulo',                                'sao paulo'),
    ('sao paulo / sao paulo',                    'sao paulo'),
    ('auriflama/sp',                             'auriflama'),
    ('rio de janeiro \rio de janeiro',           'rio de janeiro'),
    ('novo hamburgo, rio grande do sul, brasil', 'novo hamburgo'),
    ('arraial d''ajuda (porto seguro)',          'arraial d''ajuda'),
    ('lages - sc',                               'lages'),
    ('andira-pr',                                'andira'),
    ('ceara-mirim',                              'ceara-mirim'),
    ('santa barbara d´oeste',                    'santa barbara d''oeste'),
    ('florian&oacute;polis',                     'florianopolis'),
    ('...arraial do cabo',                       'arraial do cabo'),
    ('   ',                                      NULL),
    (NULL,                                       NULL)
) AS t(input, expected);
