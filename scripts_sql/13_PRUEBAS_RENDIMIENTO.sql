-- =====================================================================
-- ConectaSucre — 13_PRUEBAS_RENDIMIENTO.sql
-- Pruebas de rendimiento, tiempos de respuesta y configuración de
-- almacenamiento (requisito "Pruebas" y "Modelo físico" de la guía).
--
-- Cómo ejecutarlo en MySQL Workbench: sentencia por sentencia con
-- Ctrl+Enter (cursor sobre la sentencia) y capturar el resultado.
-- EXPLAIN ANALYZE requiere MySQL 8.0.18 o superior.
-- Ninguna sentencia de este script modifica datos.
-- =====================================================================
USE conectasucre;

-- ---------------------------------------------------------------------
-- PARTE 1. CONFIGURACIÓN DE ALMACENAMIENTO
-- ---------------------------------------------------------------------
-- 1.1 Motor, tamaño del buffer pool y opciones de InnoDB del servidor.
SELECT @@version                                        AS version_mysql,
       @@default_storage_engine                         AS motor_por_defecto,
       ROUND(@@innodb_buffer_pool_size / 1024 / 1024)   AS buffer_pool_mb,
       @@innodb_file_per_table                          AS archivo_por_tabla,
       @@innodb_flush_log_at_trx_commit                 AS durabilidad_commit,
       @@log_bin                                        AS binlog_activo,
       @@character_set_database                         AS juego_caracteres,
       @@collation_database                             AS intercalacion;

-- 1.2 Motor, filas y espacio ocupado (datos + índices) por tabla.
SELECT table_name                                      AS tabla,
       engine                                          AS motor,
       table_rows                                      AS filas_aprox,
       ROUND(data_length  / 1024, 1)                   AS datos_kb,
       ROUND(index_length / 1024, 1)                   AS indices_kb
FROM information_schema.tables
WHERE table_schema = 'conectasucre' AND table_type = 'BASE TABLE'
ORDER BY data_length + index_length DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- PARTE 2. EL ÍNDICE B-TREE (order_id, dispatch_status) DEL CASO
-- Consulta de rastreo en tiempo real: ¿en qué estado va el despacho de
-- un pedido? Se compara el plan CON el índice y SIN el índice.
-- ---------------------------------------------------------------------
-- 2.1 Plan de ejecución CON el índice compuesto.
--     Esperado: type = ref, key = idx_dispatch_order_status, rows = 1.
EXPLAIN
SELECT dispatch_id, dispatch_status, departure_at
FROM dispatch
WHERE order_id = 221 AND dispatch_status = 'EN_TRANSITO';

-- 2.2 Misma consulta obligando a NO usar índices (simula no tenerlo).
--     Esperado: type = ALL (recorre toda la tabla), rows = total de despachos.
EXPLAIN
SELECT dispatch_id, dispatch_status, departure_at
FROM dispatch IGNORE INDEX (idx_dispatch_order_status)
WHERE order_id = 221 AND dispatch_status = 'EN_TRANSITO';

-- 2.3 Tiempo real medido por el motor (EXPLAIN ANALYZE), con índice.
EXPLAIN ANALYZE
SELECT dispatch_id, dispatch_status, departure_at
FROM dispatch
WHERE order_id = 221 AND dispatch_status = 'EN_TRANSITO';

-- 2.4 Tiempo real sin índice (lectura completa de la tabla).
EXPLAIN ANALYZE
SELECT dispatch_id, dispatch_status, departure_at
FROM dispatch IGNORE INDEX (idx_dispatch_order_status)
WHERE order_id = 221 AND dispatch_status = 'EN_TRANSITO';

-- ---------------------------------------------------------------------
-- PARTE 3. CONSULTA CRÍTICA CON VARIAS TABLAS (OTIF por conductor)
-- Muestra qué índices usa MySQL en cada JOIN y cuánto tarda.
-- ---------------------------------------------------------------------
EXPLAIN ANALYZE
SELECT dr.driver_id,
       CONCAT(dr.first_name, ' ', dr.last_name)                       AS conductor,
       COUNT(*)                                                       AS entregas,
       ROUND(100 * AVG(DATE(de.delivered_at) <= o.promised_delivery_date), 2) AS pct_a_tiempo
FROM delivery de
JOIN dispatch d  ON d.dispatch_id = de.dispatch_id
JOIN orders   o  ON o.order_id    = d.order_id
JOIN driver   dr ON dr.driver_id  = d.driver_id
GROUP BY dr.driver_id, conductor
ORDER BY pct_a_tiempo DESC;

-- ---------------------------------------------------------------------
-- PARTE 4. RESUMEN DE TIEMPOS DE RESPUESTA (performance_schema)
-- Promedio y máximo de las sentencias ejecutadas en esta base, medidos
-- por el propio servidor (en milisegundos).
-- ---------------------------------------------------------------------
SELECT LEFT(digest_text, 70)                             AS consulta,
       count_star                                        AS ejecuciones,
       ROUND(avg_timer_wait / 1000000000, 3)             AS promedio_ms,
       ROUND(max_timer_wait / 1000000000, 3)             AS maximo_ms
FROM performance_schema.events_statements_summary_by_digest
WHERE schema_name = 'conectasucre'
  AND digest_text NOT LIKE 'EXPLAIN%'
  AND digest_text NOT LIKE 'SHOW%'
ORDER BY avg_timer_wait DESC
LIMIT 10;
