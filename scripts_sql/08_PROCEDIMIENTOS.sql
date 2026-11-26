-- =====================================================================
-- ConectaSucre — 08_PROCEDIMIENTOS.sql
-- Tres procedimientos almacenados (básico, intermedio, avanzado).
-- Requiere: 01_DDL.sql. Funcionan con o sin los triggers de
-- 09_TRIGGERS.sql (si están instalados, además quedan auditados).
-- Errores de validación: SIGNAL SQLSTATE '45000' con mensaje explícito
-- (equivalente en MySQL a RAISE EXCEPTION de PostgreSQL).
-- =====================================================================
USE conectasucre;
SET NAMES utf8mb4;

DROP PROCEDURE IF EXISTS sp_registrar_despacho;
DROP PROCEDURE IF EXISTS sp_asignar_recursos_despacho;
DROP PROCEDURE IF EXISTS sp_procesar_entrega_integral;

DELIMITER $$

-- ---------------------------------------------------------------------
-- PROCEDIMIENTO 1 (BÁSICO) — sp_registrar_despacho
-- ---------------------------------------------------------------------
-- Registra la SALIDA de un pedido asignando vehículo, conductor y ruta.
-- Valida que el pedido exista y esté pendiente de despacho. En este
-- modelo "pendiente de despacho" incluye PENDIENTE, CONFIRMADO y
-- EN_PREPARACION (estados anteriores a la asignación).
CREATE PROCEDURE sp_registrar_despacho(
  IN p_id_pedido    BIGINT UNSIGNED,
  IN p_id_vehiculo  BIGINT UNSIGNED,
  IN p_id_conductor BIGINT UNSIGNED,
  IN p_id_ruta      BIGINT UNSIGNED)
BEGIN
  DECLARE v_estado VARCHAR(20);
  DECLARE v_peso DECIMAL(12,3);
  DECLARE v_capacidad DECIMAL(12,2);
  DECLARE v_km DECIMAL(9,2);
  DECLARE v_msg VARCHAR(255);

  SELECT order_status INTO v_estado FROM orders WHERE order_id = p_id_pedido;
  IF v_estado IS NULL THEN
    SET v_msg = CONCAT('El pedido ', p_id_pedido, ' no existe.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  IF v_estado NOT IN ('PENDIENTE', 'CONFIRMADO', 'EN_PREPARACION') THEN
    SET v_msg = CONCAT('El pedido ', p_id_pedido, ' está en estado ', v_estado,
                       ' y no está pendiente de despacho.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  SELECT capacity_kg INTO v_capacidad FROM vehicle WHERE vehicle_id = p_id_vehiculo;
  SELECT distance_km INTO v_km FROM route WHERE route_id = p_id_ruta;
  IF v_capacidad IS NULL OR v_km IS NULL
     OR NOT EXISTS (SELECT 1 FROM driver WHERE driver_id = p_id_conductor) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Vehículo, conductor o ruta inexistente.';
  END IF;

  SELECT SUM(line_weight_kg) INTO v_peso FROM order_item WHERE order_id = p_id_pedido;
  IF v_peso > v_capacidad THEN
    SET v_msg = CONCAT('El peso del pedido (', v_peso, ' kg) supera la capacidad del vehículo (',
                       v_capacidad, ' kg).');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  START TRANSACTION;
    INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, assigned_at,
                          departure_at, dispatch_status, cargo_weight_kg, freight_rate_cop)
    VALUES (p_id_pedido, p_id_vehiculo, p_id_conductor, p_id_ruta, NOW(), NOW(),
            'EN_TRANSITO', v_peso, ROUND(30000 + v_km * 1500 + v_peso * 60, -2));
    UPDATE orders  SET order_status = 'EN_TRANSITO' WHERE order_id = p_id_pedido;
    UPDATE vehicle SET vehicle_status = 'EN_RUTA'   WHERE vehicle_id = p_id_vehiculo;
    UPDATE driver  SET driver_status = 'EN_RUTA'    WHERE driver_id = p_id_conductor;
  COMMIT;

  SELECT LAST_INSERT_ID() AS dispatch_id_creado, 'Salida registrada' AS resultado;
END$$


-- ---------------------------------------------------------------------
-- PROCEDIMIENTO 2 (INTERMEDIO) — sp_asignar_recursos_despacho
-- ---------------------------------------------------------------------
-- Asigna vehículo y conductor a un pedido solo si AMBOS están
-- DISPONIBLES; luego los pasa a EN_RUTA. La ruta se obtiene del
-- municipio destino del pedido.
-- SELECT ... FOR UPDATE bloquea las filas del vehículo y del conductor
-- hasta el COMMIT: si dos operadores intentan asignar el mismo recurso
-- al mismo tiempo, el segundo espera y luego ya lo ve EN_RUTA
-- (regla de negocio 5: no asignar operaciones simultáneas).
CREATE PROCEDURE sp_asignar_recursos_despacho(
  IN p_id_pedido    BIGINT UNSIGNED,
  IN p_id_vehiculo  BIGINT UNSIGNED,
  IN p_id_conductor BIGINT UNSIGNED)
BEGIN
  DECLARE v_estado_pedido VARCHAR(20);
  DECLARE v_estado_vehiculo VARCHAR(20);
  DECLARE v_estado_conductor VARCHAR(20);
  DECLARE v_capacidad DECIMAL(12,2);
  DECLARE v_peso DECIMAL(12,3);
  DECLARE v_ruta BIGINT UNSIGNED;
  DECLARE v_km DECIMAL(9,2);
  DECLARE v_msg VARCHAR(255);

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;            -- devuelve el error original a quien llamó
  END;

  START TRANSACTION;
  SELECT o.order_status, r.route_id, r.distance_km
    INTO v_estado_pedido, v_ruta, v_km
    FROM orders o
    LEFT JOIN route r ON r.destination_municipality = o.destination_municipality
   WHERE o.order_id = p_id_pedido;

  IF v_estado_pedido IS NULL OR v_estado_pedido NOT IN ('PENDIENTE','CONFIRMADO','EN_PREPARACION') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El pedido no existe o no está pendiente de asignación.';
  END IF;

  SELECT vehicle_status, capacity_kg INTO v_estado_vehiculo, v_capacidad
    FROM vehicle WHERE vehicle_id = p_id_vehiculo FOR UPDATE;
  SELECT driver_status INTO v_estado_conductor
    FROM driver WHERE driver_id = p_id_conductor FOR UPDATE;

  IF COALESCE(v_estado_vehiculo, '') <> 'DISPONIBLE' THEN
    SET v_msg = CONCAT('El vehículo ', p_id_vehiculo, ' no está DISPONIBLE (estado: ',
                       COALESCE(v_estado_vehiculo, 'NO EXISTE'), ').');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  IF COALESCE(v_estado_conductor, '') <> 'DISPONIBLE' THEN
    SET v_msg = CONCAT('El conductor ', p_id_conductor, ' no está DISPONIBLE (estado: ',
                       COALESCE(v_estado_conductor, 'NO EXISTE'), ').');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  SELECT SUM(line_weight_kg) INTO v_peso FROM order_item WHERE order_id = p_id_pedido;
  IF v_peso > v_capacidad THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El peso del pedido supera la capacidad del vehículo.';
  END IF;

  INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, dispatch_status,
                        cargo_weight_kg, freight_rate_cop)
  VALUES (p_id_pedido, p_id_vehiculo, p_id_conductor, v_ruta, 'ASIGNADO',
          v_peso, ROUND(30000 + v_km * 1500 + v_peso * 60, -2));
  UPDATE orders  SET order_status = 'ASIGNADO' WHERE order_id = p_id_pedido;
  UPDATE vehicle SET vehicle_status = 'EN_RUTA' WHERE vehicle_id = p_id_vehiculo;
  UPDATE driver  SET driver_status = 'EN_RUTA'  WHERE driver_id = p_id_conductor;
  COMMIT;

  SELECT LAST_INSERT_ID() AS dispatch_id_creado, 'Recursos asignados' AS resultado;
END$$


-- ---------------------------------------------------------------------
-- PROCEDIMIENTO 3 (AVANZADO) — sp_procesar_entrega_integral
-- ---------------------------------------------------------------------
-- Verifica el despacho, registra la entrega, marca el pedido ENTREGADO
-- y libera vehículo y conductor, todo en una sola transacción.
-- Parámetros:
--   p_peso_entregado: kg entregados (NULL = todo lo cargado). Si es
--                     menor que lo cargado, la entrega queda PARCIAL.
--   p_codigo_respuesta (OUT): 0 = éxito, -1 = despacho inexistente o
--                     inactivo, -2 = error técnico (se hace ROLLBACK).
CREATE PROCEDURE sp_procesar_entrega_integral(
  IN  p_id_despacho      BIGINT UNSIGNED,
  IN  p_peso_entregado   DECIMAL(12,3),
  IN  p_recibido_por     VARCHAR(160),
  OUT p_codigo_respuesta INT)
proc: BEGIN
  DECLARE v_estado VARCHAR(20);
  DECLARE v_pedido BIGINT UNSIGNED;
  DECLARE v_vehiculo BIGINT UNSIGNED;
  DECLARE v_conductor BIGINT UNSIGNED;
  DECLARE v_cargado DECIMAL(12,3);
  DECLARE v_peso DECIMAL(12,3);

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET p_codigo_respuesta = -2;
  END;

  START TRANSACTION;
  SELECT dispatch_status, order_id, vehicle_id, driver_id, cargo_weight_kg
    INTO v_estado, v_pedido, v_vehiculo, v_conductor, v_cargado
    FROM dispatch WHERE dispatch_id = p_id_despacho FOR UPDATE;

  IF v_estado IS NULL OR v_estado NOT IN ('ASIGNADO', 'EN_TRANSITO') THEN
    ROLLBACK;
    SET p_codigo_respuesta = -1;
    LEAVE proc;
  END IF;

  SET v_peso = LEAST(COALESCE(p_peso_entregado, v_cargado), v_cargado);

  -- Si el despacho no había salido, primero se registra el tránsito para
  -- respetar la secuencia de estados del pedido.
  IF v_estado = 'ASIGNADO' THEN
    UPDATE dispatch SET dispatch_status = 'EN_TRANSITO',
                        departure_at = COALESCE(departure_at, NOW())
     WHERE dispatch_id = p_id_despacho;
    UPDATE orders SET order_status = 'EN_TRANSITO' WHERE order_id = v_pedido;
  END IF;

  INSERT INTO delivery (dispatch_id, delivered_at, delivered_weight_kg,
                        delivery_status, received_by)
  VALUES (p_id_despacho, NOW(), v_peso,
          IF(v_peso < v_cargado, 'PARCIAL', 'ENTREGADO'), p_recibido_por);

  UPDATE dispatch SET dispatch_status = 'ENTREGADO' WHERE dispatch_id = p_id_despacho;
  UPDATE orders   SET order_status = 'ENTREGADO'    WHERE order_id = v_pedido;
  UPDATE vehicle  SET vehicle_status = 'DISPONIBLE' WHERE vehicle_id = v_vehiculo;
  UPDATE driver   SET driver_status = 'DISPONIBLE'  WHERE driver_id = v_conductor;
  COMMIT;
  SET p_codigo_respuesta = 0;
END$$

DELIMITER ;


-- =====================================================================
-- PRUEBAS (ejecutar después de crear los procedimientos)
-- =====================================================================
-- Las pruebas que deben FALLAR están comentadas: ejecútelas una por una
-- (Ctrl+Enter) para capturar el mensaje de error.

-- Datos de apoyo: un pedido pendiente y recursos disponibles.
SET @p_ok := (SELECT o.order_id FROM orders o
               WHERE o.order_status IN ('PENDIENTE','CONFIRMADO','EN_PREPARACION')
                 AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id)
               ORDER BY (SELECT SUM(line_weight_kg) FROM order_item oi WHERE oi.order_id = o.order_id)
               LIMIT 1);
SET @v_ok := (SELECT vehicle_id FROM vehicle WHERE vehicle_status = 'DISPONIBLE'
               ORDER BY capacity_kg DESC LIMIT 1);
SET @c_ok := (SELECT driver_id FROM driver WHERE driver_status = 'DISPONIBLE'
               ORDER BY driver_id LIMIT 1);
SET @r_ok := (SELECT r.route_id FROM route r JOIN orders o
                ON o.destination_municipality = r.destination_municipality WHERE o.order_id = @p_ok);

-- P1 éxito
CALL sp_registrar_despacho(@p_ok, @v_ok, @c_ok, @r_ok);
SELECT order_id, order_status FROM orders WHERE order_id = @p_ok;

-- P1 fallas esperadas:
-- CALL sp_registrar_despacho(999999, 1, 1, 1);
--   -> ERROR 1644 (45000): El pedido 999999 no existe.
-- CALL sp_registrar_despacho(1, 1, 1, 1);
--   -> ERROR 1644 (45000): El pedido 1 está en estado ENTREGADO y no está pendiente de despacho.

-- P2 éxito
SET @p2 := (SELECT o.order_id FROM orders o
             WHERE o.order_status IN ('PENDIENTE','CONFIRMADO','EN_PREPARACION')
               AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id)
             ORDER BY (SELECT SUM(line_weight_kg) FROM order_item oi WHERE oi.order_id = o.order_id)
             LIMIT 1);
SET @v2 := (SELECT vehicle_id FROM vehicle WHERE vehicle_status = 'DISPONIBLE'
             ORDER BY capacity_kg DESC LIMIT 1);
SET @c2 := (SELECT driver_id FROM driver WHERE driver_status = 'DISPONIBLE'
             ORDER BY driver_id LIMIT 1);
CALL sp_asignar_recursos_despacho(@p2, @v2, @c2);
SELECT v.plate, v.vehicle_status, dr.driver_status
FROM vehicle v, driver dr WHERE v.vehicle_id = @v2 AND dr.driver_id = @c2;

-- P2 falla esperada (vehículo ocupado, el mismo de la prueba anterior):
-- CALL sp_asignar_recursos_despacho(@p_ok, @v2, @c2);
--   -> ERROR 1644 (45000): El pedido no existe o no está pendiente de asignación.
-- SET @p3 := (SELECT order_id FROM orders WHERE order_status = 'PENDIENTE' LIMIT 1);
-- CALL sp_asignar_recursos_despacho(@p3, @v2, 1);
--   -> ERROR 1644 (45000): El vehículo ... no está DISPONIBLE (estado: EN_RUTA).

-- P3 éxito: entregar el despacho creado por P1 (todo el peso).
SET @d_ok := (SELECT dispatch_id FROM dispatch WHERE order_id = @p_ok);
CALL sp_procesar_entrega_integral(@d_ok, NULL, 'Recibido por el administrador de la tienda', @codigo);
SELECT @codigo AS codigo_respuesta;                 -- 0
SELECT d.dispatch_status, o.order_status, v.vehicle_status, dr.driver_status, e.delivery_status
FROM dispatch d
JOIN orders o   ON o.order_id = d.order_id
JOIN vehicle v  ON v.vehicle_id = d.vehicle_id
JOIN driver dr  ON dr.driver_id = d.driver_id
JOIN delivery e ON e.dispatch_id = d.dispatch_id
WHERE d.dispatch_id = @d_ok;

-- P3 despacho inexistente o ya entregado -> -1
CALL sp_procesar_entrega_integral(999999, NULL, 'Nadie', @codigo);
SELECT @codigo AS codigo_respuesta_inexistente;     -- -1
CALL sp_procesar_entrega_integral(@d_ok, NULL, 'Otra vez', @codigo);
SELECT @codigo AS codigo_respuesta_ya_entregado;    -- -1
