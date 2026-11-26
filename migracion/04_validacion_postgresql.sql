-- =====================================================================
-- ConectaSucre — Migración MySQL 8 -> PostgreSQL 16
-- 04_validacion_postgresql.sql : pruebas después de migrar.
--   1. Conteo de registros (comparar con la sección 5 de 01_DDL.sql en MySQL)
--   2. Integridad referencial (huérfanos = 0)
--   3. Consultas críticas (OTIF y monitoreo)
--   4. Objetos programables (funciones, procedimiento y triggers)
-- =====================================================================

-- 1. CONTEO DE REGISTROS ----------------------------------------------
SELECT 'customer' AS tabla, COUNT(*) AS filas FROM customer
UNION ALL SELECT 'business', COUNT(*) FROM business
UNION ALL SELECT 'individual_customer', COUNT(*) FROM individual_customer
UNION ALL SELECT 'product', COUNT(*) FROM product
UNION ALL SELECT 'orders', COUNT(*) FROM orders
UNION ALL SELECT 'order_item', COUNT(*) FROM order_item
UNION ALL SELECT 'order_status_history', COUNT(*) FROM order_status_history
UNION ALL SELECT 'vehicle', COUNT(*) FROM vehicle
UNION ALL SELECT 'driver', COUNT(*) FROM driver
UNION ALL SELECT 'route', COUNT(*) FROM route
UNION ALL SELECT 'dispatch', COUNT(*) FROM dispatch
UNION ALL SELECT 'delivery', COUNT(*) FROM delivery
UNION ALL SELECT 'operational_event', COUNT(*) FROM operational_event;

-- Objetos en el catálogo de PostgreSQL.
SELECT
  (SELECT COUNT(*) FROM information_schema.tables
    WHERE table_schema = 'public' AND table_type = 'BASE TABLE')                 AS tablas,
  (SELECT COUNT(*) FROM information_schema.table_constraints
    WHERE table_schema = 'public' AND constraint_type = 'FOREIGN KEY')           AS llaves_foraneas,
  (SELECT COUNT(*) FROM information_schema.views WHERE table_schema = 'public')  AS vistas,
  (SELECT COUNT(DISTINCT trigger_name) FROM information_schema.triggers
    WHERE trigger_schema = 'public')                                             AS triggers;

-- 2. INTEGRIDAD REFERENCIAL (todas deben dar 0) ------------------------
SELECT 'order_item sin pedido' AS prueba, COUNT(*) AS huerfanos
  FROM order_item oi LEFT JOIN orders o ON o.order_id = oi.order_id WHERE o.order_id IS NULL
UNION ALL SELECT 'dispatch sin pedido', COUNT(*)
  FROM dispatch d LEFT JOIN orders o ON o.order_id = d.order_id WHERE o.order_id IS NULL
UNION ALL SELECT 'delivery sin despacho', COUNT(*)
  FROM delivery e LEFT JOIN dispatch d ON d.dispatch_id = e.dispatch_id WHERE d.dispatch_id IS NULL
UNION ALL SELECT 'return_item sin línea de pedido', COUNT(*)
  FROM return_item ri LEFT JOIN order_item oi
    ON oi.order_id = ri.order_id AND oi.product_id = ri.product_id WHERE oi.order_id IS NULL
UNION ALL SELECT 'evento con más de un padre', COUNT(*)
  FROM operational_event
 WHERE (dispatch_id IS NOT NULL)::int + (route_id IS NOT NULL)::int + (delivery_id IS NOT NULL)::int <> 1;

-- Una FK sigue protegiendo: borrar un pedido con despacho debe fallar.
DO $$
BEGIN
  DELETE FROM orders WHERE order_id = (SELECT MIN(order_id) FROM dispatch);
  RAISE NOTICE 'ERROR: se permitió borrar';
EXCEPTION WHEN foreign_key_violation OR restrict_violation THEN  -- PG 18 reporta RESTRICT como 23001
  RAISE NOTICE 'OK: la integridad referencial impidió borrar el pedido (%)', SQLERRM;
END $$;

-- 3. CONSULTAS CRÍTICAS ----------------------------------------------
-- OTIF global (mismo cálculo que 02_DML_JOIN.sql en MySQL).
SELECT COUNT(*) AS entregas,
       ROUND(100.0 * AVG(CASE WHEN e.delivered_at::date <= o.promised_delivery_date THEN 1 ELSE 0 END), 2) AS pct_a_tiempo,
       ROUND(100.0 * AVG(CASE WHEN e.delivered_weight_kg >= ps.peso THEN 1 ELSE 0 END), 2) AS pct_completo
FROM orders o
JOIN (SELECT order_id, SUM(line_weight_kg) AS peso FROM order_item GROUP BY order_id) ps ON ps.order_id = o.order_id
JOIN dispatch d ON d.order_id = o.order_id
JOIN delivery e ON e.dispatch_id = d.dispatch_id
WHERE e.delivery_status IN ('ENTREGADO', 'PARCIAL');

SELECT mes, SUM(total_envios) AS envios,
       ROUND(100.0 * SUM(envios_a_tiempo) / SUM(total_envios), 2) AS pct_cumplimiento
FROM v_kpi_cumplimiento_retrasos GROUP BY mes ORDER BY mes;

SELECT * FROM v_monitoreo_rutas_entregas WHERE estado_despacho = 'EN_TRANSITO' LIMIT 5;

-- 4. OBJETOS PROGRAMABLES ---------------------------------------------
SELECT fn_calcular_dias_retraso_pedido(1) AS dias_pedido_1,
       fn_tasa_cumplimiento_conductor(1)   AS tasa_conductor_1,
       fn_evaluar_penalizacion_flete(999999) AS penalizacion_inexistente;   -- -1

-- Despachos con penalización (comparar con 07_FUNCIONES.sql en MySQL).
SELECT dispatch_id, freight_rate_cop, fn_evaluar_penalizacion_flete(dispatch_id::int) AS descuento
FROM dispatch WHERE fn_evaluar_penalizacion_flete(dispatch_id::int) > 0
ORDER BY descuento DESC LIMIT 5;

-- Trigger de secuencia de estados: debe rechazar ENTREGADO -> PENDIENTE.
DO $$
BEGIN
  UPDATE orders SET order_status = 'PENDIENTE'
   WHERE order_id = (SELECT MIN(order_id) FROM orders WHERE order_status = 'ENTREGADO');
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'OK trigger: %', SQLERRM;
END $$;

-- Procedimiento: falla controlada con pedido inexistente.
DO $$
BEGIN
  CALL sp_registrar_despacho(999999, 1, 1, 1);
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'OK procedimiento: %', SQLERRM;
END $$;

-- Las secuencias quedaron bien: un INSERT sin id no choca con los migrados.
BEGIN;
INSERT INTO route (route_name, destination_municipality, distance_km)
VALUES ('Ruta de prueba post-migración', 'Sincelejo', 5) RETURNING route_id;
ROLLBACK;
