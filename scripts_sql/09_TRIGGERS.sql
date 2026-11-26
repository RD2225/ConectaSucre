-- =====================================================================
-- ConectaSucre — 09_TRIGGERS.sql
-- Triggers de actualización automática, integridad y auditoría.
--   T1 trg_actualizar_estado_pedido_despacho   (caso, básico)
--   T2 trg_prevenir_doble_asignacion_vehiculo  (caso, intermedio)
--   T3 trg_auditar_cambios_despacho            (caso, avanzado)
--   T4 trg_validar_secuencia_estado_pedido     (regla de negocio 8)
--   T5 trg_historial_estado_pedido             (regla de negocio 9)
-- Requiere: 01_DDL.sql.
-- =====================================================================
USE conectasucre;
SET NAMES utf8mb4;

DROP TRIGGER IF EXISTS trg_actualizar_estado_pedido_despacho;
DROP TRIGGER IF EXISTS trg_prevenir_doble_asignacion_vehiculo;
DROP TRIGGER IF EXISTS trg_auditar_cambios_despacho;
DROP TRIGGER IF EXISTS trg_validar_secuencia_estado_pedido;
DROP TRIGGER IF EXISTS trg_historial_estado_pedido;

DELIMITER $$

-- ---------------------------------------------------------------------
-- T1 (BÁSICO) — AFTER INSERT en dispatch: actualizar estado del pedido
-- ---------------------------------------------------------------------
-- Al registrar un despacho, el pedido cambia automáticamente:
--   * despacho EN_TRANSITO (ya salió) -> pedido EN_TRANSITO (caso)
--   * despacho ASIGNADO (aún en bodega) -> pedido ASIGNADO
-- Se distingue el estado del despacho para no marcar como "en tránsito"
-- un pedido que todavía no ha salido de la bodega.
CREATE TRIGGER trg_actualizar_estado_pedido_despacho
AFTER INSERT ON dispatch
FOR EACH ROW
BEGIN
  IF NEW.dispatch_status = 'EN_TRANSITO' THEN
    UPDATE orders SET order_status = 'EN_TRANSITO'
     WHERE order_id = NEW.order_id AND order_status <> 'EN_TRANSITO';
  ELSEIF NEW.dispatch_status = 'ASIGNADO' THEN
    UPDATE orders SET order_status = 'ASIGNADO'
     WHERE order_id = NEW.order_id
       AND order_status IN ('PENDIENTE', 'CONFIRMADO', 'EN_PREPARACION');
  END IF;
END$$


-- ---------------------------------------------------------------------
-- T2 (INTERMEDIO) — BEFORE INSERT en dispatch: impedir doble asignación
-- ---------------------------------------------------------------------
-- Cancela la inserción si el vehículo ya está en un despacho
-- EN_TRANSITO (lo que pide el caso). Además, por la regla de negocio 5,
-- también lo impide si el vehículo o el conductor tienen un despacho
-- ASIGNADO o EN_TRANSITO (operaciones incompatibles).
CREATE TRIGGER trg_prevenir_doble_asignacion_vehiculo
BEFORE INSERT ON dispatch
FOR EACH ROW
BEGIN
  DECLARE v_msg VARCHAR(255);

  IF EXISTS (SELECT 1 FROM dispatch
              WHERE vehicle_id = NEW.vehicle_id
                AND dispatch_status IN ('ASIGNADO', 'EN_TRANSITO')) THEN
    SET v_msg = CONCAT('Asignación rechazada: el vehículo ', NEW.vehicle_id,
                       ' ya tiene un despacho activo (ASIGNADO o EN_TRANSITO).');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  IF EXISTS (SELECT 1 FROM dispatch
              WHERE driver_id = NEW.driver_id
                AND dispatch_status IN ('ASIGNADO', 'EN_TRANSITO')) THEN
    SET v_msg = CONCAT('Asignación rechazada: el conductor ', NEW.driver_id,
                       ' ya tiene un despacho activo (ASIGNADO o EN_TRANSITO).');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
END$$


-- ---------------------------------------------------------------------
-- T3 (AVANZADO) — AFTER UPDATE en dispatch: auditoría de estados
-- ---------------------------------------------------------------------
-- Solo registra cuando dispatch_status cambia. usuario_bd = USER()
-- (usuario que hizo el cambio). Las cancelaciones quedan marcadas en la
-- observación para evaluar la responsabilidad de la transportadora.
CREATE TRIGGER trg_auditar_cambios_despacho
AFTER UPDATE ON dispatch
FOR EACH ROW
BEGIN
  IF NOT (OLD.dispatch_status <=> NEW.dispatch_status) THEN
    INSERT INTO dispatch_audit (dispatch_id, modified_at, db_user,
                                previous_status, new_status, observation)
    VALUES (NEW.dispatch_id, NOW(), USER(), OLD.dispatch_status, NEW.dispatch_status,
            CASE WHEN NEW.dispatch_status = 'CANCELADO'
                 THEN CONCAT('CANCELACIÓN del despacho del pedido ', NEW.order_id,
                             ' (vehículo ', NEW.vehicle_id, ', conductor ', NEW.driver_id, ')')
                 ELSE CONCAT('Cambio de estado del despacho del pedido ', NEW.order_id)
            END);
  END IF;
END$$


-- ---------------------------------------------------------------------
-- T4 — BEFORE UPDATE en orders: secuencia válida de estados (regla 8)
-- ---------------------------------------------------------------------
-- Orden: PENDIENTE(1) CONFIRMADO(2) EN_PREPARACION(3) ASIGNADO(4)
--        EN_TRANSITO(5) ENTREGADO(6).
-- Solo se permite avanzar (puede saltar pasos) o CANCELAR un pedido no
-- entregado. ENTREGADO y CANCELADO son estados finales.
CREATE TRIGGER trg_validar_secuencia_estado_pedido
BEFORE UPDATE ON orders
FOR EACH ROW
BEGIN
  DECLARE v_old INT;
  DECLARE v_new INT;
  DECLARE v_msg VARCHAR(255);

  IF NOT (OLD.order_status <=> NEW.order_status) THEN
    SET v_old = FIELD(OLD.order_status, 'PENDIENTE','CONFIRMADO','EN_PREPARACION',
                      'ASIGNADO','EN_TRANSITO','ENTREGADO');
    SET v_new = FIELD(NEW.order_status, 'PENDIENTE','CONFIRMADO','EN_PREPARACION',
                      'ASIGNADO','EN_TRANSITO','ENTREGADO');
    IF OLD.order_status IN ('ENTREGADO', 'CANCELADO')
       OR (NEW.order_status <> 'CANCELADO' AND v_new <= v_old) THEN
      SET v_msg = CONCAT('Transición de estado no permitida para el pedido ', OLD.order_id,
                         ': ', OLD.order_status, ' -> ', NEW.order_status);
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
  END IF;
END$$


-- ---------------------------------------------------------------------
-- T5 — AFTER UPDATE en orders: historial automático (regla 9)
-- ---------------------------------------------------------------------
-- Cada cambio de estado del pedido queda en order_status_history sin
-- depender de que la aplicación lo registre.
CREATE TRIGGER trg_historial_estado_pedido
AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
  IF NOT (OLD.order_status <=> NEW.order_status) THEN
    INSERT INTO order_status_history (order_id, changed_by_user_id, previous_status,
                                      new_status, changed_at, reason)
    VALUES (NEW.order_id, NULL, OLD.order_status, NEW.order_status, NOW(),
            CONCAT('Registrado por trigger (usuario BD: ', USER(), ')'));
  END IF;
END$$

DELIMITER ;


-- =====================================================================
-- PRUEBAS
-- =====================================================================
SHOW TRIGGERS FROM conectasucre;

-- Datos de apoyo: pedido pendiente sin despacho y recursos disponibles.
SET @p := (SELECT o.order_id FROM orders o
            WHERE o.order_status IN ('PENDIENTE','CONFIRMADO','EN_PREPARACION')
              AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id)
            ORDER BY (SELECT SUM(line_weight_kg) FROM order_item oi WHERE oi.order_id = o.order_id)
            LIMIT 1);
SET @v := (SELECT vehicle_id FROM vehicle WHERE vehicle_status = 'DISPONIBLE'
            ORDER BY capacity_kg DESC LIMIT 1);
SET @c := (SELECT driver_id FROM driver WHERE driver_status = 'DISPONIBLE'
            ORDER BY driver_id LIMIT 1);
SET @r := (SELECT r.route_id FROM route r JOIN orders o
             ON o.destination_municipality = r.destination_municipality WHERE o.order_id = @p);
SELECT @p AS pedido, (SELECT order_status FROM orders WHERE order_id = @p) AS estado_antes;

-- T1: insertar un despacho EN_TRANSITO -> el pedido cambia solo.
INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, departure_at,
                      dispatch_status, cargo_weight_kg, freight_rate_cop)
VALUES (@p, @v, @c, @r, NOW(), 'EN_TRANSITO',
        (SELECT SUM(line_weight_kg) FROM order_item WHERE order_id = @p), 90000);
SET @d := LAST_INSERT_ID();
SELECT order_id, order_status AS estado_despues FROM orders WHERE order_id = @p;

-- T5: el historial se llenó automáticamente.
SELECT order_id, previous_status, new_status, changed_at, reason
FROM order_status_history WHERE order_id = @p ORDER BY history_id DESC LIMIT 2;

-- T2 (debe FALLAR): mismo vehículo en otro despacho mientras está EN_TRANSITO.
-- INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, dispatch_status, cargo_weight_kg)
-- VALUES (1, @v, 1, 1, 'ASIGNADO', 10);
--   -> ERROR 1644 (45000): Asignación rechazada: el vehículo ... ya tiene un despacho activo

-- T3: cancelar el despacho -> queda auditado.
UPDATE dispatch SET dispatch_status = 'CANCELADO' WHERE dispatch_id = @d;
SELECT * FROM dispatch_audit WHERE dispatch_id = @d;
-- Por coherencia el pedido también se cancela (transición permitida;
-- T5 la registra en el historial).
UPDATE orders SET order_status = 'CANCELADO' WHERE order_id = @p;
SELECT previous_status, new_status, reason FROM order_status_history
WHERE order_id = @p ORDER BY history_id DESC LIMIT 1;

-- T4 (debe FALLAR): devolver un pedido ENTREGADO a PENDIENTE.
-- UPDATE orders SET order_status = 'PENDIENTE' WHERE order_id = 1;
--   -> ERROR 1644 (45000): Transición de estado no permitida para el pedido 1: ENTREGADO -> PENDIENTE
