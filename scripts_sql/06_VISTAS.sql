-- =====================================================================
-- ConectaSucre — 06_VISTAS.sql
-- Tres vistas orientadas al negocio (básica, intermedia y avanzada).
-- Requiere: 01_DDL.sql.
-- =====================================================================
USE conectasucre;
SET NAMES utf8mb4;


-- ---------------------------------------------------------------------
-- VISTA 1 (BÁSICA) — v_pedidos_pendientes_despacho
-- ---------------------------------------------------------------------
-- Monitor del coordinador de transporte: pedidos que aún no salen.
-- El caso pide PENDIENTE y EN_PREPARACION; se incluye también
-- CONFIRMADO porque en este modelo es el paso intermedio entre ambos y
-- esos pedidos también están pendientes por enviar.
-- Peso total = atributo derivado (suma de order_item).
CREATE OR REPLACE VIEW v_pedidos_pendientes_despacho AS
SELECT
  o.order_id                                                     AS id_pedido,
  COALESCE(b.registered_name, CONCAT(ic.first_name, ' ', ic.last_name)) AS nombre_cliente,
  o.destination_municipality                                     AS municipio_destino,
  (SELECT SUM(oi.line_weight_kg) FROM order_item oi
    WHERE oi.order_id = o.order_id)                              AS peso_total_kg,
  o.ordered_at                                                   AS fecha_pedido,
  o.order_status                                                 AS estado_pedido,
  DATEDIFF(CURRENT_DATE(), DATE(o.ordered_at))                   AS dias_transcurridos
FROM orders o
JOIN customer c                  ON c.customer_id = o.customer_id
LEFT JOIN business b             ON b.customer_id = c.customer_id
LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
WHERE o.order_status IN ('PENDIENTE', 'CONFIRMADO', 'EN_PREPARACION');


-- ---------------------------------------------------------------------
-- VISTA 2 (INTERMEDIA) — v_monitoreo_rutas_entregas
-- ---------------------------------------------------------------------
-- Central de operaciones: une pedido, despacho, vehículo, conductor,
-- ruta y entrega para rastrear un envío de punta a punta (requisito de
-- trazabilidad del caso). LEFT JOIN con delivery para mostrar también
-- los despachos que todavía no tienen entrega registrada.
CREATE OR REPLACE VIEW v_monitoreo_rutas_entregas AS
SELECT
  d.dispatch_id                                                  AS id_despacho,
  o.order_number                                                 AS numero_pedido,
  COALESCE(b.registered_name, CONCAT(ic.first_name, ' ', ic.last_name)) AS cliente,
  r.route_name                                                   AS nombre_ruta,
  v.plate                                                        AS placa_vehiculo,
  CONCAT(dr.first_name, ' ', dr.last_name)                       AS conductor,
  d.departure_at                                                 AS fecha_salida,
  d.dispatch_status                                              AS estado_despacho,
  COALESCE(e.delivery_status, 'SIN ENTREGA REGISTRADA')          AS estado_entrega,
  e.delivered_at                                                 AS fecha_entrega
FROM dispatch d
JOIN orders o                    ON o.order_id = d.order_id
JOIN customer c                  ON c.customer_id = o.customer_id
LEFT JOIN business b             ON b.customer_id = c.customer_id
LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
JOIN vehicle v                   ON v.vehicle_id = d.vehicle_id
JOIN driver dr                   ON dr.driver_id = d.driver_id
JOIN route r                     ON r.route_id = d.route_id
LEFT JOIN delivery e             ON e.dispatch_id = d.dispatch_id;


-- ---------------------------------------------------------------------
-- VISTA 3 (AVANZADA) — v_kpi_cumplimiento_retrasos
-- ---------------------------------------------------------------------
-- KPI mensual por cliente: total de envíos, a tiempo, retrasados,
-- porcentaje de cumplimiento y clasificación del servicio.
-- * Envío = entrega exitosa (ENTREGADO o PARCIAL).
-- * A tiempo = fecha real de entrega <= fecha prometida.
-- * clasificacion_servicio: EXCELENTE (>= 90 %), ACEPTABLE (75 % a
--   89,99 %), CRITICO (< 75 %).
CREATE OR REPLACE VIEW v_kpi_cumplimiento_retrasos AS
SELECT
  t.mes,
  t.customer_id,
  t.cliente,
  t.total_envios,
  t.envios_a_tiempo,
  t.total_envios - t.envios_a_tiempo                          AS envios_retrasados,
  ROUND(100 * t.envios_a_tiempo / t.total_envios, 2)          AS porcentaje_cumplimiento,
  CASE
    WHEN 100 * t.envios_a_tiempo / t.total_envios >= 90 THEN 'EXCELENTE'
    WHEN 100 * t.envios_a_tiempo / t.total_envios >= 75 THEN 'ACEPTABLE'
    ELSE 'CRITICO'
  END                                                         AS clasificacion_servicio
FROM (
  SELECT
    DATE_FORMAT(e.delivered_at, '%Y-%m')                      AS mes,
    c.customer_id,
    COALESCE(b.registered_name, CONCAT(ic.first_name, ' ', ic.last_name)) AS cliente,
    COUNT(*)                                                  AS total_envios,
    SUM(DATE(e.delivered_at) <= o.promised_delivery_date)     AS envios_a_tiempo
  FROM delivery e
  JOIN dispatch d                  ON d.dispatch_id = e.dispatch_id
  JOIN orders o                    ON o.order_id = d.order_id
  JOIN customer c                  ON c.customer_id = o.customer_id
  LEFT JOIN business b             ON b.customer_id = c.customer_id
  LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
  WHERE e.delivery_status IN ('ENTREGADO', 'PARCIAL')
  GROUP BY DATE_FORMAT(e.delivered_at, '%Y-%m'), c.customer_id, cliente
) t;


-- ---------------------------------------------------------------------
-- USO DE LAS VISTAS (consultas de demostración)
-- ---------------------------------------------------------------------
SELECT * FROM v_pedidos_pendientes_despacho ORDER BY dias_transcurridos DESC;

-- Rastreo de los envíos que están en la vía.
SELECT * FROM v_monitoreo_rutas_entregas
WHERE estado_despacho IN ('ASIGNADO', 'EN_TRANSITO')
ORDER BY fecha_salida;

-- Clientes en estado CRITICO en los últimos meses.
SELECT * FROM v_kpi_cumplimiento_retrasos
WHERE clasificacion_servicio = 'CRITICO'
ORDER BY mes DESC, porcentaje_cumplimiento;

-- KPI global por mes (a partir de la misma vista).
SELECT mes, SUM(total_envios) AS envios, SUM(envios_a_tiempo) AS a_tiempo,
       ROUND(100 * SUM(envios_a_tiempo) / SUM(total_envios), 2) AS pct_cumplimiento
FROM v_kpi_cumplimiento_retrasos
GROUP BY mes ORDER BY mes;
