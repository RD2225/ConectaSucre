-- =====================================================================
-- ConectaSucre — 03_DML_SUBCONSULTAS.sql
-- Subconsultas básica, intermedia y avanzada del caso, más ejemplos
-- complementarios (no correlacionadas, correlacionadas, en FROM).
-- Requiere: 01_DDL.sql ejecutado.
-- =====================================================================
USE conectasucre;
SET NAMES utf8mb4;


-- ---------------------------------------------------------------------
-- SUBCONSULTA 1 (BÁSICA) — Pedidos confirmados sin asignar
-- ---------------------------------------------------------------------
-- Necesidad: el jefe de despacho necesita saber qué pedidos ya están
-- confirmados (o en preparación) pero todavía no tienen vehículo ni
-- conductor.
-- Estrategia: NOT EXISTS sobre dispatch. Se prefiere a NOT IN porque
-- no falla si la subconsulta devuelve NULL y MySQL lo resuelve como
-- anti-join usando el índice idx_dispatch_order_status.
-- peso_total_kg es un atributo derivado: subconsulta escalar sobre
-- order_item.
SELECT
  o.order_id,
  o.customer_id,
  o.ordered_at AS fecha_pedido,
  (SELECT SUM(oi.line_weight_kg)
     FROM order_item oi
    WHERE oi.order_id = o.order_id) AS peso_total_kg,
  o.order_status
FROM orders o
WHERE o.order_status IN ('CONFIRMADO', 'EN_PREPARACION')
  AND NOT EXISTS (SELECT 1
                    FROM dispatch d
                   WHERE d.order_id = o.order_id)
ORDER BY o.ordered_at;


-- ---------------------------------------------------------------------
-- SUBCONSULTA 2 (INTERMEDIA) — Conductores por encima del promedio
-- ---------------------------------------------------------------------
-- Necesidad: bono de eficiencia para conductores con más entregas
-- completadas que el promedio de la flota.
-- * Entregas completadas = entregas ENTREGADO o PARCIAL.
-- * El promedio se calcula sobre TODOS los conductores (incluso los que
--   tienen 0 entregas), con una subconsulta escalar en el HAVING.
SELECT
  CONCAT(dr.first_name, ' ', dr.last_name) AS conductor,
  COUNT(e.delivery_id)                     AS entregas_completadas
FROM driver dr
JOIN dispatch d ON d.driver_id = dr.driver_id
JOIN delivery e ON e.dispatch_id = d.dispatch_id
               AND e.delivery_status IN ('ENTREGADO', 'PARCIAL')
GROUP BY dr.driver_id, dr.first_name, dr.last_name
HAVING COUNT(e.delivery_id) > (
  SELECT AVG(t.entregas)
  FROM (SELECT dr2.driver_id, COUNT(e2.delivery_id) AS entregas
          FROM driver dr2
          LEFT JOIN dispatch d2 ON d2.driver_id = dr2.driver_id
          LEFT JOIN delivery e2 ON e2.dispatch_id = d2.dispatch_id
                               AND e2.delivery_status IN ('ENTREGADO', 'PARCIAL')
         GROUP BY dr2.driver_id) t
)
ORDER BY entregas_completadas DESC;

-- Valor del promedio de la flota (para validar el resultado anterior).
SELECT ROUND(AVG(t.entregas), 2) AS promedio_entregas_por_conductor
FROM (SELECT dr2.driver_id, COUNT(e2.delivery_id) AS entregas
        FROM driver dr2
        LEFT JOIN dispatch d2 ON d2.driver_id = dr2.driver_id
        LEFT JOIN delivery e2 ON e2.dispatch_id = d2.dispatch_id
                             AND e2.delivery_status IN ('ENTREGADO', 'PARCIAL')
       GROUP BY dr2.driver_id) t;


-- ---------------------------------------------------------------------
-- SUBCONSULTA 3 (AVANZADA) — Despachos sobre el promedio de su tipo de vehículo
-- ---------------------------------------------------------------------
-- Necesidad: un CAMION_TURBO no se compara con una CAMIONETA_ESTACAS.
-- Se buscan despachos cuyo peso supera el promedio de SU MISMO TIPO.
-- Por qué correlacionada: el promedio cambia según el tipo de vehículo
-- de cada fila externa (v.vehicle_type); la subconsulta se evalúa
-- "por cada despacho" usando ese valor. Un promedio general (no
-- correlacionado) mezclaría tipos con capacidades muy distintas.
SELECT
  d.dispatch_id,
  d.vehicle_id,
  v.vehicle_type,
  d.cargo_weight_kg AS peso_cargado_kg,
  ROUND((SELECT AVG(d2.cargo_weight_kg)
           FROM dispatch d2
           JOIN vehicle v2 ON v2.vehicle_id = d2.vehicle_id
          WHERE v2.vehicle_type = v.vehicle_type), 2) AS promedio_tipo_kg
FROM dispatch d
JOIN vehicle v ON v.vehicle_id = d.vehicle_id
WHERE d.cargo_weight_kg > (SELECT AVG(d2.cargo_weight_kg)
                             FROM dispatch d2
                             JOIN vehicle v2 ON v2.vehicle_id = d2.vehicle_id
                            WHERE v2.vehicle_type = v.vehicle_type)
ORDER BY v.vehicle_type, d.cargo_weight_kg DESC;


-- ---------------------------------------------------------------------
-- COMPLEMENTARIAS
-- ---------------------------------------------------------------------

-- C1. No correlacionada con IN — Clientes que compraron productos de la
-- Asociación de Ñameros de Betulia.
SELECT c.customer_id, COALESCE(b.registered_name, CONCAT(ic.first_name, ' ', ic.last_name)) AS cliente,
       c.municipality
FROM customer c
LEFT JOIN business b ON b.customer_id = c.customer_id
LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
WHERE c.customer_id IN (
  SELECT o.customer_id
  FROM orders o
  JOIN order_item oi ON oi.order_id = o.order_id
  WHERE oi.product_id IN (SELECT p.product_id
                            FROM product p
                            JOIN producer pr ON pr.producer_id = p.producer_id
                            JOIN business bp ON bp.business_id = pr.business_id
                           WHERE bp.registered_name = 'Asociación de Ñameros de Betulia'))
ORDER BY cliente;

-- C2. Subconsulta en FROM (tabla derivada) — Pedidos atrasados abiertos:
-- ya pasó la fecha prometida y todavía no se entregan.
SELECT t.order_number, t.destino, t.order_status, t.fecha_prometida, t.dias_atraso
FROM (SELECT o.order_number, o.destination_municipality AS destino, o.order_status,
             o.promised_delivery_date AS fecha_prometida,
             DATEDIFF(CURRENT_DATE(), o.promised_delivery_date) AS dias_atraso
        FROM orders o
       WHERE o.order_status NOT IN ('ENTREGADO', 'CANCELADO')) t
WHERE t.dias_atraso > 0
ORDER BY t.dias_atraso DESC;

-- C3. Correlacionada con EXISTS — Rutas que tuvieron novedades de
-- bloqueo o clima registradas directamente sobre la ruta.
SELECT r.route_name, r.distance_km
FROM route r
WHERE EXISTS (SELECT 1 FROM operational_event ev
               WHERE ev.route_id = r.route_id
                 AND ev.event_type IN ('BLOQUEO_VIA', 'CLIMA'))
ORDER BY r.distance_km DESC;

-- C4. Subconsulta con ALL — Productos más pesados que cualquier producto
-- de Lácteos El Rodeo (comparación contra todo un conjunto).
SELECT product_name, unit_weight_kg
FROM product
WHERE unit_weight_kg > ALL (SELECT p.unit_weight_kg
                              FROM product p
                              JOIN producer pr ON pr.producer_id = p.producer_id
                              JOIN business b ON b.business_id = pr.business_id
                             WHERE b.registered_name = 'Lácteos El Rodeo S.A.S.')
ORDER BY unit_weight_kg DESC;
