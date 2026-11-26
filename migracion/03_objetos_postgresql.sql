-- =====================================================================
-- ConectaSucre — Migración MySQL 8 -> PostgreSQL 16
-- 03_objetos_postgresql.sql : vistas, funciones, procedimiento y
-- triggers traducidos a PL/pgSQL. Ejecutar DESPUÉS de cargar los datos.
-- =====================================================================

-- ---------------------------------------------------------------------
-- VISTAS
-- [ADAPTACIÓN 9] DATEDIFF(a, b) -> (a - b) entre fechas;
--                DATE_FORMAT(x, '%Y-%m') -> to_char(x, 'YYYY-MM');
--                SUM(condición) -> SUM(CASE ... THEN 1 ELSE 0 END)
--                (en PostgreSQL un booleano no se suma).
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_pedidos_pendientes_despacho AS
SELECT o.order_id AS id_pedido,
       COALESCE(b.registered_name, ic.first_name || ' ' || ic.last_name) AS nombre_cliente,
       o.destination_municipality AS municipio_destino,
       (SELECT SUM(oi.line_weight_kg) FROM order_item oi WHERE oi.order_id = o.order_id) AS peso_total_kg,
       o.ordered_at AS fecha_pedido,
       o.order_status AS estado_pedido,
       (CURRENT_DATE - o.ordered_at::date) AS dias_transcurridos
FROM orders o
JOIN customer c ON c.customer_id = o.customer_id
LEFT JOIN business b ON b.customer_id = c.customer_id
LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
WHERE o.order_status IN ('PENDIENTE', 'CONFIRMADO', 'EN_PREPARACION');

CREATE OR REPLACE VIEW v_monitoreo_rutas_entregas AS
SELECT d.dispatch_id AS id_despacho, o.order_number AS numero_pedido,
       COALESCE(b.registered_name, ic.first_name || ' ' || ic.last_name) AS cliente,
       r.route_name AS nombre_ruta, v.plate AS placa_vehiculo,
       dr.first_name || ' ' || dr.last_name AS conductor,
       d.departure_at AS fecha_salida, d.dispatch_status AS estado_despacho,
       COALESCE(e.delivery_status, 'SIN ENTREGA REGISTRADA') AS estado_entrega,
       e.delivered_at AS fecha_entrega
FROM dispatch d
JOIN orders o ON o.order_id = d.order_id
JOIN customer c ON c.customer_id = o.customer_id
LEFT JOIN business b ON b.customer_id = c.customer_id
LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
JOIN vehicle v ON v.vehicle_id = d.vehicle_id
JOIN driver dr ON dr.driver_id = d.driver_id
JOIN route r ON r.route_id = d.route_id
LEFT JOIN delivery e ON e.dispatch_id = d.dispatch_id;

CREATE OR REPLACE VIEW v_kpi_cumplimiento_retrasos AS
SELECT t.mes, t.customer_id, t.cliente, t.total_envios, t.envios_a_tiempo,
       t.total_envios - t.envios_a_tiempo AS envios_retrasados,
       ROUND(100.0 * t.envios_a_tiempo / t.total_envios, 2) AS porcentaje_cumplimiento,
       CASE WHEN 100.0 * t.envios_a_tiempo / t.total_envios >= 90 THEN 'EXCELENTE'
            WHEN 100.0 * t.envios_a_tiempo / t.total_envios >= 75 THEN 'ACEPTABLE'
            ELSE 'CRITICO' END AS clasificacion_servicio
FROM (SELECT to_char(e.delivered_at, 'YYYY-MM') AS mes, c.customer_id,
             COALESCE(b.registered_name, ic.first_name || ' ' || ic.last_name) AS cliente,
             COUNT(*) AS total_envios,
             SUM(CASE WHEN e.delivered_at::date <= o.promised_delivery_date THEN 1 ELSE 0 END) AS envios_a_tiempo
        FROM delivery e
        JOIN dispatch d ON d.dispatch_id = e.dispatch_id
        JOIN orders o ON o.order_id = d.order_id
        JOIN customer c ON c.customer_id = o.customer_id
        LEFT JOIN business b ON b.customer_id = c.customer_id
        LEFT JOIN individual_customer ic ON ic.customer_id = c.customer_id
       WHERE e.delivery_status IN ('ENTREGADO', 'PARCIAL')
       GROUP BY 1, 2, 3) t;


-- ---------------------------------------------------------------------
-- FUNCIONES
-- [ADAPTACIÓN 10] DELIMITER $$ ... BEGIN END de MySQL -> CREATE FUNCTION
--   ... AS $$ ... $$ LANGUAGE plpgsql. SELECT ... INTO es igual, pero
--   los "handlers" de MySQL se reemplazan por EXCEPTION WHEN ...
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_calcular_dias_retraso_pedido(p_id_pedido INT)
RETURNS INTEGER LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_prometida DATE; v_estado VARCHAR(20); v_real DATE;
BEGIN
  SELECT promised_delivery_date, order_status INTO v_prometida, v_estado
    FROM orders WHERE order_id = p_id_pedido;
  IF v_prometida IS NULL OR v_estado = 'CANCELADO' THEN
    RETURN 0;
  END IF;
  SELECT MAX(e.delivered_at::date) INTO v_real
    FROM delivery e JOIN dispatch d ON d.dispatch_id = e.dispatch_id
   WHERE d.order_id = p_id_pedido AND e.delivery_status IN ('ENTREGADO', 'PARCIAL');
  RETURN GREATEST(COALESCE(v_real, CURRENT_DATE) - v_prometida, 0);
END $$;

CREATE OR REPLACE FUNCTION fn_tasa_cumplimiento_conductor(p_id_conductor INT)
RETURNS NUMERIC(5,2) LANGUAGE plpgsql STABLE AS $$
DECLARE v_total INT; v_a_tiempo INT;
BEGIN
  SELECT COUNT(*), COALESCE(SUM(CASE WHEN e.delivered_at::date <= o.promised_delivery_date THEN 1 ELSE 0 END), 0)
    INTO v_total, v_a_tiempo
    FROM delivery e
    JOIN dispatch d ON d.dispatch_id = e.dispatch_id
    JOIN orders o ON o.order_id = d.order_id
   WHERE d.driver_id = p_id_conductor AND e.delivery_status IN ('ENTREGADO', 'PARCIAL');
  IF v_total = 0 THEN RETURN 0.00; END IF;
  RETURN ROUND(v_a_tiempo * 100.0 / v_total, 2);
END $$;

-- Aquí se usa exactamente EXCEPTION WHEN OTHERS, como lo plantea el caso.
CREATE OR REPLACE FUNCTION fn_evaluar_penalizacion_flete(p_id_despacho INT)
RETURNS NUMERIC(14,2) LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_flete NUMERIC(14,2); v_prometida DATE; v_entrega TIMESTAMP;
  v_min_novedad INT; v_min_fechas INT; v_minutos INT; v_porcentaje NUMERIC(5,2);
BEGIN
  SELECT d.freight_rate_cop, o.promised_delivery_date INTO STRICT v_flete, v_prometida
    FROM dispatch d JOIN orders o ON o.order_id = d.order_id
   WHERE d.dispatch_id = p_id_despacho;          -- STRICT: falla si no existe

  SELECT COALESCE(SUM(ev.delay_minutes), 0) INTO v_min_novedad
    FROM operational_event ev
   WHERE (ev.dispatch_id = p_id_despacho
          OR ev.delivery_id IN (SELECT delivery_id FROM delivery WHERE dispatch_id = p_id_despacho))
     AND ev.event_type IN ('RETRASO', 'FALLA_MECANICA', 'ACCIDENTE');
  IF v_min_novedad = 0 THEN RETURN 0.00; END IF;

  SELECT MAX(e.delivered_at) INTO v_entrega FROM delivery e
   WHERE e.dispatch_id = p_id_despacho AND e.delivery_status IN ('ENTREGADO', 'PARCIAL');
  -- [ADAPTACIÓN 11] TIMESTAMPDIFF(MINUTE, a, b) -> EXTRACT(EPOCH FROM b - a) / 60
  v_min_fechas := GREATEST(FLOOR(EXTRACT(EPOCH FROM (COALESCE(v_entrega, now()::timestamp)
                    - (v_prometida + TIME '23:59:59'))) / 60)::INT, 0);
  v_minutos := GREATEST(v_min_novedad, v_min_fechas);
  IF v_minutos <= 1440 THEN RETURN 0.00; END IF;
  v_porcentaje := LEAST(10 + 5 * FLOOR((v_minutos - 1440) / 1440.0), 50);
  RETURN ROUND(v_flete * v_porcentaje / 100, 2);
EXCEPTION
  WHEN NO_DATA_FOUND THEN RETURN -1;             -- despacho inexistente
  WHEN OTHERS THEN RETURN -1;                    -- error técnico
END $$;


-- ---------------------------------------------------------------------
-- PROCEDIMIENTO (ejemplo migrado)
-- [ADAPTACIÓN 12] SIGNAL SQLSTATE '45000' -> RAISE EXCEPTION.
--   LAST_INSERT_ID() -> INSERT ... RETURNING dispatch_id INTO ...
--   CONCAT() funciona en ambos; en PostgreSQL también se usa ||.
--   Un procedimiento en PostgreSQL ya corre dentro de la transacción del
--   CALL: si hay RAISE, todo se deshace.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_despacho(
  p_id_pedido BIGINT, p_id_vehiculo BIGINT, p_id_conductor BIGINT, p_id_ruta BIGINT)
LANGUAGE plpgsql AS $$
DECLARE
  v_estado VARCHAR(20); v_peso NUMERIC(12,3); v_capacidad NUMERIC(12,2);
  v_km NUMERIC(9,2); v_id BIGINT;
BEGIN
  SELECT order_status INTO v_estado FROM orders WHERE order_id = p_id_pedido;
  IF v_estado IS NULL THEN
    RAISE EXCEPTION 'El pedido % no existe.', p_id_pedido;
  END IF;
  IF v_estado NOT IN ('PENDIENTE', 'CONFIRMADO', 'EN_PREPARACION') THEN
    RAISE EXCEPTION 'El pedido % está en estado % y no está pendiente de despacho.', p_id_pedido, v_estado;
  END IF;
  SELECT capacity_kg INTO v_capacidad FROM vehicle WHERE vehicle_id = p_id_vehiculo;
  SELECT distance_km INTO v_km FROM route WHERE route_id = p_id_ruta;
  IF v_capacidad IS NULL OR v_km IS NULL
     OR NOT EXISTS (SELECT 1 FROM driver WHERE driver_id = p_id_conductor) THEN
    RAISE EXCEPTION 'Vehículo, conductor o ruta inexistente.';
  END IF;
  SELECT SUM(line_weight_kg) INTO v_peso FROM order_item WHERE order_id = p_id_pedido;
  IF v_peso > v_capacidad THEN
    RAISE EXCEPTION 'El peso del pedido (% kg) supera la capacidad del vehículo (% kg).', v_peso, v_capacidad;
  END IF;

  INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, assigned_at, departure_at,
                        dispatch_status, cargo_weight_kg, freight_rate_cop)
  VALUES (p_id_pedido, p_id_vehiculo, p_id_conductor, p_id_ruta, now(), now(),
          'EN_TRANSITO', v_peso, ROUND(30000 + v_km * 1500 + v_peso * 60, -2))
  RETURNING dispatch_id INTO v_id;
  UPDATE orders  SET order_status = 'EN_TRANSITO' WHERE order_id = p_id_pedido;
  UPDATE vehicle SET vehicle_status = 'EN_RUTA'   WHERE vehicle_id = p_id_vehiculo;
  UPDATE driver  SET driver_status = 'EN_RUTA'    WHERE driver_id = p_id_conductor;
  RAISE NOTICE 'Salida registrada: despacho %', v_id;
END $$;


-- ---------------------------------------------------------------------
-- TRIGGERS
-- [ADAPTACIÓN 13] En MySQL el cuerpo va dentro de CREATE TRIGGER. En
--   PostgreSQL se crea primero una FUNCIÓN que RETURNS trigger y luego el
--   trigger la ejecuta (EXECUTE FUNCTION). USER() -> session_user;
--   <=> -> IS NOT DISTINCT FROM; FIELD() -> array_position().
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION tf_actualizar_estado_pedido_despacho() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.dispatch_status = 'EN_TRANSITO' THEN
    UPDATE orders SET order_status = 'EN_TRANSITO'
     WHERE order_id = NEW.order_id AND order_status <> 'EN_TRANSITO';
  ELSIF NEW.dispatch_status = 'ASIGNADO' THEN
    UPDATE orders SET order_status = 'ASIGNADO'
     WHERE order_id = NEW.order_id AND order_status IN ('PENDIENTE','CONFIRMADO','EN_PREPARACION');
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_actualizar_estado_pedido_despacho
AFTER INSERT ON dispatch FOR EACH ROW EXECUTE FUNCTION tf_actualizar_estado_pedido_despacho();

CREATE OR REPLACE FUNCTION tf_prevenir_doble_asignacion() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM dispatch WHERE vehicle_id = NEW.vehicle_id
                AND dispatch_status IN ('ASIGNADO', 'EN_TRANSITO')) THEN
    RAISE EXCEPTION 'Asignación rechazada: el vehículo % ya tiene un despacho activo.', NEW.vehicle_id;
  END IF;
  IF EXISTS (SELECT 1 FROM dispatch WHERE driver_id = NEW.driver_id
                AND dispatch_status IN ('ASIGNADO', 'EN_TRANSITO')) THEN
    RAISE EXCEPTION 'Asignación rechazada: el conductor % ya tiene un despacho activo.', NEW.driver_id;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_prevenir_doble_asignacion_vehiculo
BEFORE INSERT ON dispatch FOR EACH ROW EXECUTE FUNCTION tf_prevenir_doble_asignacion();

CREATE OR REPLACE FUNCTION tf_auditar_cambios_despacho() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO dispatch_audit (dispatch_id, modified_at, db_user, previous_status, new_status, observation)
  VALUES (NEW.dispatch_id, now(), session_user, OLD.dispatch_status, NEW.dispatch_status,
          CASE WHEN NEW.dispatch_status = 'CANCELADO'
               THEN 'CANCELACIÓN del despacho del pedido ' || NEW.order_id
               ELSE 'Cambio de estado del despacho del pedido ' || NEW.order_id END);
  RETURN NEW;
END $$;
-- En PostgreSQL la condición puede ir en el propio trigger (cláusula WHEN).
CREATE TRIGGER trg_auditar_cambios_despacho
AFTER UPDATE ON dispatch FOR EACH ROW
WHEN (OLD.dispatch_status IS DISTINCT FROM NEW.dispatch_status)
EXECUTE FUNCTION tf_auditar_cambios_despacho();

CREATE OR REPLACE FUNCTION tf_validar_secuencia_estado_pedido() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  orden TEXT[] := ARRAY['PENDIENTE','CONFIRMADO','EN_PREPARACION','ASIGNADO','EN_TRANSITO','ENTREGADO'];
BEGIN
  IF OLD.order_status IN ('ENTREGADO', 'CANCELADO')
     OR (NEW.order_status <> 'CANCELADO'
         AND array_position(orden, NEW.order_status::text) <= array_position(orden, OLD.order_status::text)) THEN
    RAISE EXCEPTION 'Transición de estado no permitida para el pedido %: % -> %',
      OLD.order_id, OLD.order_status, NEW.order_status;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_validar_secuencia_estado_pedido
BEFORE UPDATE ON orders FOR EACH ROW
WHEN (OLD.order_status IS DISTINCT FROM NEW.order_status)
EXECUTE FUNCTION tf_validar_secuencia_estado_pedido();

CREATE OR REPLACE FUNCTION tf_historial_estado_pedido() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO order_status_history (order_id, changed_by_user_id, previous_status, new_status, changed_at, reason)
  VALUES (NEW.order_id, NULL, OLD.order_status, NEW.order_status, now(),
          'Registrado por trigger (usuario BD: ' || session_user || ')');
  RETURN NEW;
END $$;
CREATE TRIGGER trg_historial_estado_pedido
AFTER UPDATE ON orders FOR EACH ROW
WHEN (OLD.order_status IS DISTINCT FROM NEW.order_status)
EXECUTE FUNCTION tf_historial_estado_pedido();
