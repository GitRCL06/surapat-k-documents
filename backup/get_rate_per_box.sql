-- DROP FUNCTION public.get_rate_per_box(text, text, text, text, date, text, text, text, text);

CREATE OR REPLACE FUNCTION public.get_rate_per_box(p_pol text, p_pod text, p_por text, p_del text, p_effective_date date, p_shipment_term text, p_service text, p_vessel text, p_voyage text)
 RETURNS TABLE(eq_size smallint, eq_type text, rate_per_box double precision)
 LANGUAGE plpgsql
AS $function$
begin
    ---
    -- Earth 29 april 2026 v1
    ---
    return QUERY
    with best_prices_per_combo as (
-- First CTE: Finds the single best price (Spot > Validity) for each unique
        -- combination of container size and equipment type.
        SELECT
            ranked.eq_size,
            ranked.eq_type,
            ranked.rate_per_box
        FROM (
            SELECT
                all_rates.eq_size,
                all_rates.eq_type,
                all_rates.rate_per_box,
                ROW_NUMBER() OVER (
                    PARTITION BY all_rates.eq_size, all_rates.eq_type
                    ORDER BY
                        all_rates.priority ASC,
                        all_rates.expiry_date ASC
                ) as rn
            FROM (
                -- Find SPOT rates (Priority 1)
                SELECT
                    hdr.fk_eq_size AS eq_size,
                    COALESCE(hdr.fk_eq_type, 'ALL') AS eq_type,
                      hdr.rate_all_in as rate_per_box,
                    hdr.expiry_date,
                    1 AS priority
                FROM vasapps.qtn_rate_hdr hdr
                WHERE
                    hdr.fk_pol = p_pol AND hdr.fk_pod = p_pod
                    AND hdr.fk_eq_size IN (20, 40) AND hdr.record_status = 'A'
                    AND hdr.effective_date <= p_effective_date AND hdr.expiry_date >= p_effective_date
                    -- FIX (29 Apr 2026): p_por/p_del can be NULL when schedule has no por/del set,
                    -- but rate may have explicit fk_por/fk_del. Adding OR p_por IS NULL / OR p_del IS NULL
                    -- ensures we match rates even when the schedule side has no por/del.
                    AND (hdr.fk_por = p_por OR hdr.fk_por IS NULL OR p_por IS NULL)
                    AND (hdr.fk_del = p_del OR hdr.fk_del IS NULL OR p_del IS NULL)
                    AND (hdr.fk_shipment_term IS NULL OR hdr.fk_shipment_term = p_shipment_term)
                    AND hdr.fk_service = p_service AND hdr.fk_vessel = p_vessel AND hdr.fk_voyage = p_voyage
                UNION ALL
                -- Find VALIDITY rates (Priority 2)
                SELECT
                    hdr.fk_eq_size AS eq_size,
                    COALESCE(hdr.fk_eq_type, 'ALL') AS eq_type,
                     hdr.rate_all_in as rate_per_box,
                    hdr.expiry_date,
                    2 AS priority
                FROM vasapps.qtn_rate_hdr hdr
                WHERE
                    hdr.fk_pol = p_pol AND hdr.fk_pod = p_pod
                    AND hdr.fk_eq_size IN (20, 40) AND hdr.record_status = 'A'
                    AND hdr.effective_date <= p_effective_date AND hdr.expiry_date >= p_effective_date
                    AND (hdr.fk_por = p_por OR hdr.fk_por IS NULL OR p_por IS NULL)
                    AND (hdr.fk_del = p_del OR hdr.fk_del IS NULL OR p_del IS NULL)
                    AND (hdr.fk_shipment_term IS NULL OR hdr.fk_shipment_term = p_shipment_term)
                    AND hdr.fk_service IS NULL AND hdr.fk_vessel IS NULL AND hdr.fk_voyage IS NULL
            ) AS all_rates
        ) AS ranked
        WHERE ranked.rn = 1
    ),
    filtered_results AS (
        -- Second CTE: Determines if a generic 'ALL' rate should be excluded.
        SELECT
            bpc.eq_size,
            bpc.eq_type,
            bpc.rate_per_box,
            -- This window function checks if any *specific* type (not 'ALL') exists for the given container size.
            MAX(CASE WHEN bpc.eq_type != 'ALL' THEN 1 ELSE 0 END) OVER (PARTITION BY bpc.eq_size) as has_specific_type_for_size
        FROM best_prices_per_combo bpc
    )
    -- Final SELECT: Apply the rule to exclude 'ALL' if a specific type is present.
    SELECT
        fr.eq_size,
        fr.eq_type::text, -- Explicitly cast to TEXT to match the function's return definition
        fr.rate_per_box
    FROM filtered_results fr ;
--    WHERE
--        -- Condition 1: Keep the row if its type is specific (not 'ALL').
--        fr.eq_type != 'ALL'
--        OR
--        -- Condition 2: OR, keep the row if its type IS 'ALL' AND no other specific types were found for its size.
--        (fr.eq_type = 'ALL' AND fr.has_specific_type_for_size = 0);

END;
$function$
;
