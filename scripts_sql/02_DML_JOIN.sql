-- =====================================================================
-- ConectaSucre — 02_DML_JOIN.sql
-- Consultas con JOIN (básica, intermedia y avanzada del caso), consultas
-- complementarias (LEFT JOIN, GROUP BY/HAVING, funciones de ventana) y
-- UPDATE/DELETE con condiciones dentro de transacciones.
-- Requiere: 01_DDL.sql ejecutado.
-- =====================================================================
USE conectasucre;

-- Fecha de referencia para los filtros "último mes" y "último trimestre".
-- Por defecto es la fecha actual. Si ejecuta el script mucho después de
-- noviembre de 2026, cámbiela por '2026-11-27' para que los datos de
-- prueba sigan apareciendo.
SET @fecha_ref = CURRENT_DATE();


-- ---------------------------------------------------------------------
-- JOIN 1 (BÁSICA) — Ubicación y fecha estimada de los pedidos
-- ---------------------------------------------------------------------
-- Necesidad: servicio al cliente informa a las tiendas dónde va su pedido.
-- Tablas: customer, business / individual_customer, orders, dispatch.
-- * "Nombre comercial": para empresas es registered_name; para personas
--   naturales se arma con nombre y apellido (COALESCE).
-- * LEFT JOIN con dispatch: los pedidos que aún no tienen despacho
--   también aparecen, con el estado 'SIN DESPACHO'.
SELECT
  COALESCE(b.registered_name,
           CONCAT(ic.first_name, ' ', ic.last_name)) AS `Nombre Comercial del Cliente`,
  o.destination_municipality                        AS `Municipio`,
  o.order_number                                    AS `Número de Pedido`,
  DATE(o.ordered_at)                                AS `Fecha de Pedido`,
  o.promised_delivery_date                          AS `Fecha Prometida`,
  COALESCE(d.dispatch_status, 'SIN DESPACHO')       AS `Estado del Despacho`
FROM customer c
JOIN orders o                    ON o.customer_id = c.customer_id
LEFT JOIN business b             ON b.customer_id = c.customer_id
LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
LEFT JOIN dispatch d             ON d.order_id = o.order_id
WHERE o.order_status NOT IN ('ENTREGADO', 'CANCELADO')
ORDER BY o.promised_delivery_date, o.order_number;


-- ---------------------------------------------------------------------
-- JOIN 2 (INTERMEDIA) — Carga transportada por conductor en el último mes
-- ---------------------------------------------------------------------
-- Necesidad: balancear los turnos de entrega según la carga física.
-- Tablas: driver, dispatch, orders.
-- peso_total_kg = suma del peso cargado en cada despacho.
-- Solo cuentan despachos que salieron (EN_TRANSITO o ENTREGADO).
SELECT
  YEAR(d.departure_at)                         AS `Año`,
  MONTH(d.departure_at)                        AS `Mes`,
  CONCAT(dr.first_name, ' ', dr.last_name)     AS `Conductor`,
  COUNT(DISTINCT o.order_id)                   AS `Pedidos Despachados`,
  ROUND(SUM(d.cargo_weight_kg), 2)             AS peso_total_kg,
  ROUND(AVG(d.cargo_weight_kg), 2)             AS `Peso Promedio por Viaje (kg)`
FROM driver dr
JOIN dispatch d ON d.driver_id = dr.driver_id
JOIN orders o   ON o.order_id = d.order_id
WHERE d.dispatch_status IN ('EN_TRANSITO', 'ENTREGADO')
  AND d.departure_at >= @fecha_ref - INTERVAL 1 MONTH
GROUP BY YEAR(d.departure_at), MONTH(d.departure_at),
         dr.driver_id, dr.first_name, dr.last_name
ORDER BY peso_total_kg DESC;


-- ---------------------------------------------------------------------
-- JOIN 3 (AVANZADA) — Indicador OTIF (On-Time In-Full), último trimestre
-- ---------------------------------------------------------------------
-- Integra 6 tablas: orders, order_item, dispatch, route, driver, delivery.
-- * Peso solicitado = suma de order_item.line_weight_kg (lo que pidió el
--   cliente). Se usa este y no el peso cargado para que el indicador
--   detecte si se despachó menos de lo pedido ("In Full").
-- * Cumplimiento de carga = (peso entregado / peso solicitado) * 100.
-- * Desviación de tiempo = días entre la fecha real y la prometida
--   (positivo = retraso; negativo o cero = a tiempo).
-- * Solo se toman entregas exitosas (ENTREGADO o PARCIAL).
SELECT
  CONCAT(dr.first_name, ' ', dr.last_name)                   AS `Conductor`,
  r.route_name                                               AS `Ruta`,
  ps.peso_solicitado_kg                                      AS `Peso Solicitado (kg)`,
  e.delivered_weight_kg                                      AS `Peso Entregado (kg)`,
  o.promised_delivery_date                                   AS `Fecha Prometida`,
  e.delivered_at                                             AS `Fecha Real de Entrega`,
  ROUND(e.delivered_weight_kg / ps.peso_solicitado_kg * 100, 2) AS `Cumplimiento Carga (%)`,
  DATEDIFF(DATE(e.delivered_at), o.promised_delivery_date)   AS `Desviación (días)`,
  CASE WHEN DATE(e.delivered_at) <= o.promised_delivery_date
       THEN 'SI' ELSE 'NO' END                               AS `A Tiempo`,
  CASE WHEN e.delivered_weight_kg >= ps.peso_solicitado_kg
       THEN 'SI' ELSE 'NO' END                               AS `Completo`,
  CASE WHEN DATE(e.delivered_at) <= o.promised_delivery_date
        AND e.delivered_weight_kg >= ps.peso_solicitado_kg
       THEN 'CUMPLE' ELSE 'NO CUMPLE' END                    AS `OTIF`
FROM orders o
JOIN (SELECT order_id, SUM(line_weight_kg) AS peso_solicitado_kg
        FROM order_item GROUP BY order_id) ps ON ps.order_id = o.order_id
JOIN dispatch d  ON d.order_id = o.order_id
JOIN route r     ON r.route_id = d.route_id
JOIN driver dr   ON dr.driver_id = d.driver_id
JOIN delivery e  ON e.dispatch_id = d.dispatch_id
WHERE e.delivery_status IN ('ENTREGADO', 'PARCIAL')
  AND e.delivered_at >= @fecha_ref - INTERVAL 3 MONTH
ORDER BY `Desviación (días)` DESC, e.delivered_at;

-- Resumen OTIF del trimestre (porcentaje global).
SELECT
  COUNT(*)                                                     AS entregas,
  ROUND(100 * AVG(DATE(e.delivered_at) <= o.promised_delivery_date), 2) AS pct_a_tiempo,
  ROUND(100 * AVG(e.delivered_weight_kg >= ps.peso_solicitado_kg), 2)   AS pct_completo,
  ROUND(100 * AVG(DATE(e.delivered_at) <= o.promised_delivery_date
                  AND e.delivered_weight_kg >= ps.peso_solicitado_kg), 2) AS pct_otif
FROM orders o
JOIN (SELECT order_id, SUM(line_weight_kg) AS peso_solicitado_kg
        FROM order_item GROUP BY order_id) ps ON ps.order_id = o.order_id
JOIN dispatch d ON d.order_id = o.order_id
JOIN delivery e ON e.dispatch_id = d.dispatch_id
WHERE e.delivery_status IN ('ENTREGADO', 'PARCIAL')
  AND e.delivered_at >= @fecha_ref - INTERVAL 3 MONTH;


-- ---------------------------------------------------------------------
-- COMPLEMENTARIAS (exigidas por la guía del parcial)
-- ---------------------------------------------------------------------

-- C1. LEFT JOIN — Disponibilidad: vehículos sin despachos en los últimos
-- 30 días (candidatos para asignar o revisar si están subutilizados).
SELECT v.plate AS placa, v.vehicle_type AS tipo, v.capacity_kg AS capacidad_kg,
       v.vehicle_status AS estado
FROM vehicle v
LEFT JOIN dispatch d
       ON d.vehicle_id = v.vehicle_id
      AND d.assigned_at >= @fecha_ref - INTERVAL 30 DAY
WHERE d.dispatch_id IS NULL
ORDER BY v.vehicle_type, v.plate;

-- C2. GROUP BY + HAVING — Municipios con más de 8 pedidos entregados y
-- su retraso promedio (para detectar zonas problemáticas).
SELECT o.destination_municipality AS municipio,
       COUNT(*) AS entregas,
       ROUND(AVG(GREATEST(DATEDIFF(DATE(e.delivered_at), o.promised_delivery_date), 0)), 2) AS retraso_promedio_dias,
       SUM(DATE(e.delivered_at) > o.promised_delivery_date) AS entregas_tarde
FROM orders o
JOIN dispatch d ON d.order_id = o.order_id
JOIN delivery e ON e.dispatch_id = d.dispatch_id
WHERE e.delivery_status IN ('ENTREGADO', 'PARCIAL')
GROUP BY o.destination_municipality
HAVING COUNT(*) > 8
ORDER BY retraso_promedio_dias DESC;

-- C3. Causas más frecuentes de novedades y minutos de retraso que generan
-- (requisito del caso: "causas frecuentes de novedades").
SELECT event_type AS tipo_novedad, COUNT(*) AS cantidad,
       SUM(delay_minutes) AS minutos_retraso_total,
       ROUND(AVG(delay_minutes), 0) AS minutos_promedio
FROM operational_event
GROUP BY event_type
ORDER BY cantidad DESC;

-- C4. Funciones de ventana (OVER) — Ranking mensual de conductores por
-- peso transportado y acumulado del mes.
SELECT
  DATE_FORMAT(d.departure_at, '%Y-%m')               AS mes,
  CONCAT(dr.first_name, ' ', dr.last_name)           AS conductor,
  ROUND(SUM(d.cargo_weight_kg), 2)                   AS peso_kg,
  RANK() OVER (PARTITION BY DATE_FORMAT(d.departure_at, '%Y-%m')
               ORDER BY SUM(d.cargo_weight_kg) DESC) AS puesto_en_el_mes,
  ROUND(SUM(SUM(d.cargo_weight_kg)) OVER (
          PARTITION BY DATE_FORMAT(d.departure_at, '%Y-%m')
          ORDER BY SUM(d.cargo_weight_kg) DESC
          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 2) AS acumulado_mes_kg
FROM dispatch d
JOIN driver dr ON dr.driver_id = d.driver_id
WHERE d.dispatch_status IN ('EN_TRANSITO', 'ENTREGADO')
GROUP BY mes, dr.driver_id, dr.first_name, dr.last_name
ORDER BY mes DESC, puesto_en_el_mes
LIMIT 30;


-- ---------------------------------------------------------------------
-- UPDATE y DELETE con condiciones y transacciones
-- ---------------------------------------------------------------------
-- Se terminan con ROLLBACK para que la demostración NO altere los datos
-- de prueba. En operación real se usaría COMMIT.

-- MySQL Workbench trae activado "Safe Updates", que bloquea UPDATE/DELETE
-- cuyo WHERE no usa una columna llave (Error 1175). Se desactiva solo para
-- esta sesión y se vuelve a activar al final de la sección.
SET SQL_SAFE_UPDATES = 0;

-- U1. Inactivar las rutas que no han tenido despachos en 60 días.
START TRANSACTION;
UPDATE route r
SET r.status = 'INACTIVO'
WHERE r.status = 'ACTIVO'
  AND NOT EXISTS (SELECT 1 FROM dispatch d
                  WHERE d.route_id = r.route_id
                    AND d.assigned_at >= @fecha_ref - INTERVAL 60 DAY);
SELECT route_name, status FROM route WHERE status = 'INACTIVO';
ROLLBACK;

-- U2. Reajustar 5 % el precio de los productos de un productor.
START TRANSACTION;
UPDATE product
SET unit_price_cop = ROUND(unit_price_cop * 1.05, 2)
WHERE producer_id = 1 AND status = 'ACTIVO';
SELECT product_name, unit_price_cop FROM product WHERE producer_id = 1;
ROLLBACK;

-- D1. Borrar pedidos cancelados que nunca tuvieron despacho.
-- Su detalle (order_item) se borra en cascada; el historial de estados
-- tiene ON DELETE RESTRICT, por eso se borra primero.
START TRANSACTION;
DELETE h FROM order_status_history h
JOIN orders o ON o.order_id = h.order_id
WHERE o.order_status = 'CANCELADO'
  AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id);
DELETE FROM orders
WHERE order_status = 'CANCELADO'
  AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = orders.order_id);
SELECT ROW_COUNT() AS pedidos_borrados;
ROLLBACK;

SET SQL_SAFE_UPDATES = 1;   -- se restablece la protección de Workbench

-- D2. PRUEBA DE INTEGRIDAD (debe FALLAR): borrar un pedido que ya tiene
-- despacho. La FK fk_dispatch_order (ON DELETE RESTRICT) lo impide con
-- el error 1451. Seleccione la línea y ejecútela sola (Ctrl+Enter):
-- DELETE FROM orders WHERE order_id = (SELECT order_id FROM (SELECT MIN(order_id) AS order_id FROM dispatch) x);
