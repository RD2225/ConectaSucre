-- =====================================================================
-- ConectaSucre — 07_FUNCIONES.sql
-- Tres funciones definidas por el usuario (básica, intermedia, avanzada).
-- Requiere: 01_DDL.sql.
-- Se declaran READS SQL DATA para que MySQL 8 (con binlog activo) las
-- acepte sin cambiar log_bin_trust_function_creators.
-- =====================================================================
USE conectasucre;
SET NAMES utf8mb4;

DROP FUNCTION IF EXISTS fn_calcular_dias_retraso_pedido;
DROP FUNCTION IF EXISTS fn_tasa_cumplimiento_conductor;
DROP FUNCTION IF EXISTS fn_evaluar_penalizacion_flete;

DELIMITER $$

-- ---------------------------------------------------------------------
-- FUNCIÓN 1 (BÁSICA) — Días de retraso de un pedido
-- ---------------------------------------------------------------------
-- Compara la fecha prometida con:
--   * la fecha real de entrega (última entrega ENTREGADO o PARCIAL), o
--   * la fecha actual, si el pedido aún no se entrega.
-- Devuelve 0 si se entregó a tiempo, si todavía no vence, si el pedido
-- está cancelado o si no existe.
CREATE FUNCTION fn_calcular_dias_retraso_pedido(p_id_pedido INT)
RETURNS INT
READS SQL DATA
BEGIN
  DECLARE v_prometida DATE;
  DECLARE v_estado VARCHAR(20);
  DECLARE v_real DATE;
  DECLARE v_dias INT DEFAULT 0;

  SELECT promised_delivery_date, order_status
    INTO v_prometida, v_estado
    FROM orders WHERE order_id = p_id_pedido;

  IF v_prometida IS NULL OR v_estado = 'CANCELADO' THEN
    RETURN 0;                                   -- no existe o cancelado
  END IF;

  SELECT MAX(DATE(e.delivered_at)) INTO v_real
    FROM delivery e
    JOIN dispatch d ON d.dispatch_id = e.dispatch_id
   WHERE d.order_id = p_id_pedido
     AND e.delivery_status IN ('ENTREGADO', 'PARCIAL');

  SET v_dias = DATEDIFF(COALESCE(v_real, CURRENT_DATE()), v_prometida);
  RETURN GREATEST(v_dias, 0);
END$$


-- ---------------------------------------------------------------------
-- FUNCIÓN 2 (INTERMEDIA) — Tasa de cumplimiento de un conductor
-- ---------------------------------------------------------------------
-- Tasa = (entregas a tiempo / entregas totales del conductor) * 100.
-- Entregas totales = entregas ENTREGADO o PARCIAL de sus despachos.
-- Devuelve 0.00 si el conductor no tiene entregas (evita dividir por 0).
CREATE FUNCTION fn_tasa_cumplimiento_conductor(p_id_conductor INT)
RETURNS DECIMAL(5,2)
READS SQL DATA
BEGIN
  DECLARE v_total INT DEFAULT 0;
  DECLARE v_a_tiempo INT DEFAULT 0;

  SELECT COUNT(*),
         COALESCE(SUM(DATE(e.delivered_at) <= o.promised_delivery_date), 0)
    INTO v_total, v_a_tiempo
    FROM delivery e
    JOIN dispatch d ON d.dispatch_id = e.dispatch_id
    JOIN orders o   ON o.order_id = d.order_id
   WHERE d.driver_id = p_id_conductor
     AND e.delivery_status IN ('ENTREGADO', 'PARCIAL');

  IF v_total = 0 THEN
    RETURN 0.00;
  END IF;
  RETURN ROUND(v_a_tiempo * 100 / v_total, 2);
END$$


-- ---------------------------------------------------------------------
-- FUNCIÓN 3 (AVANZADA) — Penalización del flete por retraso imputable
-- ---------------------------------------------------------------------
-- Si el retraso IMPUTABLE A LA EMPRESA supera 24 horas (1.440 min), se
-- descuenta un porcentaje de freight_rate_cop:
--   10 % por superar 24 h + 5 % por cada día adicional, máximo 50 %.
-- Retraso imputable: minutos de novedades de tipo RETRASO,
-- FALLA_MECANICA o ACCIDENTE (CLIMA y BLOQUEO_VIA se consideran fuerza
-- mayor). Se toma el mayor entre esos minutos y la diferencia real entre
-- la fecha prometida y la entrega, solo si existe al menos una novedad
-- imputable.
-- Manejo de excepciones: en MySQL el equivalente a EXCEPTION WHEN OTHERS
-- (PostgreSQL/Oracle) es DECLARE EXIT HANDLER FOR SQLEXCEPTION. Para un
-- despacho inexistente o un error técnico la función retorna -1.
CREATE FUNCTION fn_evaluar_penalizacion_flete(p_id_despacho INT)
RETURNS DECIMAL(14,2)
READS SQL DATA
BEGIN
  DECLARE v_flete DECIMAL(14,2);
  DECLARE v_prometida DATE;
  DECLARE v_entrega DATETIME;
  DECLARE v_min_novedad INT DEFAULT 0;
  DECLARE v_min_fechas INT DEFAULT 0;
  DECLARE v_minutos INT DEFAULT 0;
  DECLARE v_porcentaje DECIMAL(5,2) DEFAULT 0;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION RETURN -1;   -- "EXCEPTION WHEN OTHERS"
  DECLARE EXIT HANDLER FOR NOT FOUND RETURN -1;      -- despacho inexistente

  SELECT d.freight_rate_cop, o.promised_delivery_date
    INTO v_flete, v_prometida
    FROM dispatch d JOIN orders o ON o.order_id = d.order_id
   WHERE d.dispatch_id = p_id_despacho;

  SELECT COALESCE(SUM(ev.delay_minutes), 0) INTO v_min_novedad
    FROM operational_event ev
   WHERE (ev.dispatch_id = p_id_despacho
          OR ev.delivery_id IN (SELECT delivery_id FROM delivery WHERE dispatch_id = p_id_despacho))
     AND ev.event_type IN ('RETRASO', 'FALLA_MECANICA', 'ACCIDENTE');

  IF v_min_novedad = 0 THEN
    RETURN 0.00;                                     -- sin retraso imputable
  END IF;

  SELECT MAX(e.delivered_at) INTO v_entrega
    FROM delivery e
   WHERE e.dispatch_id = p_id_despacho
     AND e.delivery_status IN ('ENTREGADO', 'PARCIAL');

  -- Minutos desde el fin del día prometido hasta la entrega (o ahora).
  SET v_min_fechas = GREATEST(TIMESTAMPDIFF(MINUTE,
                        TIMESTAMP(v_prometida, '23:59:59'),
                        COALESCE(v_entrega, NOW())), 0);
  SET v_minutos = GREATEST(v_min_novedad, v_min_fechas);

  IF v_minutos <= 1440 THEN
    RETURN 0.00;
  END IF;

  SET v_porcentaje = LEAST(10 + 5 * FLOOR((v_minutos - 1440) / 1440), 50);
  RETURN ROUND(v_flete * v_porcentaje / 100, 2);
END$$

DELIMITER ;


-- ---------------------------------------------------------------------
-- PRUEBAS
-- ---------------------------------------------------------------------
-- F1: pedidos entregados tarde, a tiempo, abiertos e inexistente.
SELECT o.order_id, o.order_status, o.promised_delivery_date,
       fn_calcular_dias_retraso_pedido(o.order_id) AS dias_retraso
FROM orders o
WHERE o.order_status IN ('ENTREGADO', 'EN_TRANSITO')
ORDER BY dias_retraso DESC
LIMIT 8;
SELECT fn_calcular_dias_retraso_pedido(999999) AS pedido_inexistente;   -- 0

-- F2: ranking de conductores por tasa de cumplimiento.
SELECT dr.driver_id, CONCAT(dr.first_name, ' ', dr.last_name) AS conductor,
       fn_tasa_cumplimiento_conductor(dr.driver_id) AS tasa_cumplimiento_pct
FROM driver dr
ORDER BY tasa_cumplimiento_pct DESC, dr.driver_id;

-- F3: despachos con penalización y caso de despacho inexistente.
SELECT d.dispatch_id, d.freight_rate_cop,
       fn_evaluar_penalizacion_flete(d.dispatch_id) AS descuento_cop
FROM dispatch d
WHERE fn_evaluar_penalizacion_flete(d.dispatch_id) > 0
ORDER BY descuento_cop DESC
LIMIT 10;
SELECT fn_evaluar_penalizacion_flete(999999) AS despacho_inexistente;   -- -1
